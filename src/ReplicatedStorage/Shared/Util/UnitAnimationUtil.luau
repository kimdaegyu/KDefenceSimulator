--!strict
--[[
	UnitAnimationUtil
	역할: 유닛 모델의 UnitState에 맞는 애니메이션 재생.
	      매치 시작 전 Anim_Walk/Anim_Attack 을 PreloadAsync 로 받아 첫 재생이 비지 않게 합니다.
]]

local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local ProjectileEnums = require(Shared:WaitForChild("ProjectileEnums"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local ProjectileData = require(Data:WaitForChild("ProjectileData"))

local UnitAnimationUtil = {}

local activeTracks: { [Model]: AnimationTrack? } = {}
local activeTrackStates: { [Model]: Enums.UnitState } = {}
type PistolPose = {
	Shoulder: Motor6D,
	Elbow: Motor6D?,
	ShoulderC0: CFrame,
	ElbowC0: CFrame?,
	Token: number,
}
local activePistolPoses: { [Model]: PistolPose } = {}
local nextPoseToken = 0

local PISTOL_POSE_DURATION = 0.58
local PISTOL_RAISE_TIME = 0.25
local PISTOL_KICK_TIME = 0.42

-- Stunned 는 전용 클립이 없어 Idle 을 유지합니다.
local STATE_ANIMATION_ATTRIBUTES: { [Enums.UnitState]: string } = {
	Idle = "Anim_Idle",
	Moving = "Anim_Walk",
	Attacking = "Anim_Attack",
	Dead = "Anim_Death",
	Stunned = "Anim_Idle",
}

local failedAnimationIds: { [number]: boolean } = {}
local loadingModels: { [Model]: boolean } = {}
local playGeneration: { [Model]: number } = {}
local desiredState: { [Model]: Enums.UnitState } = {}
local preloadedAnimationIds: { [number]: boolean } = {}
local lastAttackSwing: { [Model]: number } = {}
local attackHoldActive: { [Model]: boolean } = {}
local warmedTracks: { [Model]: { [string]: AnimationTrack } } = {}
local warmPending: { [Model]: { [string]: boolean } } = {}
local attackStoppedConnections: { [Model]: RBXScriptConnection } = {}
local TRACK_READY_TIMEOUT_SECONDS = 1.5
local COMBAT_ANIMATION_ATTRIBUTES = { "Anim_Walk", "Anim_Attack" }
local DEFAULT_ATTACK_DURATION = 0.7

local animationAssets: { [number]: Animation } = {}
local nextEnsureAt: { [Model]: number } = {}
local poseRetries: { [Model]: number } = {}
local ENSURE_RETRY_SECONDS = 0.25
local MAX_POSE_RETRIES = 8
-- 걷기·대기 클립을 받지 못하면(비공개 애니메이션 등) 트랙 길이가 0 으로 남아 T-Pose 로 미끄러집니다.
-- 그때는 이 게임 타워·Imp 가 쓰는 기본 클립으로 대체합니다.
local CLIENT_CLIP_TIMEOUT_SECONDS = 3
local FALLBACK_CLIPS: { [string]: number } = {
	Moving = 507767714,
	Idle = 507766388,
	Stunned = 507766388,
}
local warnedClips: { [number]: boolean } = {}

-- 클라이언트 표시 모델은 Workspace 에 들어온 뒤에만 클립을 재생합니다.
-- 풀 폴더에서 재생하면 트랙은 재생 중으로 남지만 관절을 움직이지 않아 T-Pose 가 됩니다.
local function canPose(unitModel: Model): boolean
	if unitModel.Parent == nil then
		return false
	end
	if unitModel:GetAttribute("ClientVisual") == true then
		return unitModel:IsDescendantOf(Workspace)
	end
	return true
end

local function getAnimator(unitModel: Model): Animator?
	local humanoid = unitModel:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return nil
	end

	return humanoid:FindFirstChildOfClass("Animator")
end

local function getAnimationAsset(animationId: number): Animation
	local cached = animationAssets[animationId]
	if cached ~= nil then
		return cached
	end

	local animation = Instance.new("Animation")
	animation.Name = `UnitAnim_{animationId}`
	animation.AnimationId = `rbxassetid://{animationId}`
	animationAssets[animationId] = animation
	return animation
end

local function getWalkAnimSpeed(unitModel: Model): number
	local walkSpeed = unitModel:GetAttribute("Anim_Walk_Speed")
	if typeof(walkSpeed) == "string" then
		local parsed = tonumber(walkSpeed)
		if parsed ~= nil and parsed > 0 then
			return parsed
		end
	end
	if typeof(walkSpeed) == "number" and walkSpeed > 0 then
		return walkSpeed
	end

	return 1
end

local function getAttackSwing(unitModel: Model): number
	local swing = unitModel:GetAttribute("AttackSwing")
	if typeof(swing) == "number" then
		return swing
	end

	return 0
end

local function getAttackDuration(unitModel: Model): number
	local duration = unitModel:GetAttribute("AttackDuration")
	if typeof(duration) == "number" and duration > 0 then
		return duration
	end

	return DEFAULT_ATTACK_DURATION
end

local function applyAttackAnimSpeed(track: AnimationTrack, unitModel: Model)
	local duration = getAttackDuration(unitModel)
	if track.Length > 0 and duration > 0 then
		track:AdjustSpeed(track.Length / duration)
	end
end

local function attackServerElapsed(unitModel: Model): number
	local startedAt = unitModel:GetAttribute("AttackSwingAt")
	if typeof(startedAt) ~= "number" then
		return 0
	end
	return math.max(0, Workspace:GetServerTimeNow() - startedAt)
end

-- 피해는 스윙 시작 후 AttackDuration * HitTime 에 들어갑니다. 클립도 그 경과에 맞춥니다.
local function seekAttackTrack(track: AnimationTrack, unitModel: Model)
	local duration = getAttackDuration(unitModel)
	if track.Length <= 0 or duration <= 0 then
		return
	end
	applyAttackAnimSpeed(track, unitModel)
	local elapsed = attackServerElapsed(unitModel)
	local clipTime = math.clamp(elapsed * track.Length / duration, 0, math.max(track.Length - 0.001, 0))
	pcall(function()
		track.TimePosition = clipTime
	end)
end

local function addUniqueAnimationId(animationIds: { number }, seen: { [number]: boolean }, animationId: number)
	if animationId <= 0 or seen[animationId] then
		return
	end

	seen[animationId] = true
	table.insert(animationIds, animationId)
end

local function waitForTrackLength(track: AnimationTrack, timeoutSeconds: number): boolean
	if track.Length > 0 then
		return true
	end

	local deadline = os.clock() + timeoutSeconds
	while track.Length <= 0 and track.Parent ~= nil and os.clock() < deadline do
		task.wait()
	end

	return track.Length > 0
end

function UnitAnimationUtil.collectCombatAnimationIds(unitIds: { number }): { number }
	local animationIds: { number } = {}
	local seen: { [number]: boolean } = {}

	for _, unitId in unitIds do
		local modelStats = UnitModelData.getModel(unitId)
		if modelStats ~= nil then
			addUniqueAnimationId(animationIds, seen, modelStats.Anim_Walk)
			addUniqueAnimationId(animationIds, seen, modelStats.Anim_Attack)
		end
	end

	return animationIds
end

function UnitAnimationUtil.collectModelCombatAnimationIds(unitModel: Model): { number }
	local animationIds: { number } = {}
	local seen: { [number]: boolean } = {}

	for _, attributeName in COMBAT_ANIMATION_ATTRIBUTES do
		local animationId = unitModel:GetAttribute(attributeName)
		if typeof(animationId) == "number" then
			addUniqueAnimationId(animationIds, seen, animationId)
		end
	end

	return animationIds
end

function UnitAnimationUtil.preloadAnimationIds(animationIds: { number }, timeoutSeconds: number?): boolean
	local assets: { Animation } = {}
	local pendingIds: { number } = {}

	for _, animationId in animationIds do
		if animationId > 0 and not preloadedAnimationIds[animationId] and not failedAnimationIds[animationId] then
			local animation = Instance.new("Animation")
			animation.Name = `Preload_{animationId}`
			animation.AnimationId = `rbxassetid://{animationId}`
			table.insert(assets, animation)
			table.insert(pendingIds, animationId)
		end
	end

	if #assets == 0 then
		return true
	end

	local completed = false
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(assets)
		end)
		completed = true
	end)

	local timeout = timeoutSeconds or 8
	local deadline = os.clock() + math.max(0.1, timeout)
	while not completed and os.clock() < deadline do
		task.wait()
	end

	for _, animation in assets do
		animation:Destroy()
	end

	if completed then
		for _, animationId in pendingIds do
			preloadedAnimationIds[animationId] = true
		end
	end

	return completed
end

function UnitAnimationUtil.preloadInstances(instances: { Instance }, timeoutSeconds: number?): boolean
	if #instances == 0 then
		return true
	end

	local completed = false
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(instances)
		end)
		completed = true
	end)

	local timeout = timeoutSeconds or 8
	local deadline = os.clock() + math.max(0.1, timeout)
	while not completed and os.clock() < deadline do
		task.wait()
	end

	return completed
end

function UnitAnimationUtil.preloadCombatAnimations(unitIds: { number }, timeoutSeconds: number?): boolean
	return UnitAnimationUtil.preloadAnimationIds(
		UnitAnimationUtil.collectCombatAnimationIds(unitIds),
		timeoutSeconds
	)
end

local function restorePistolPose(unitModel: Model)
	local pose = activePistolPoses[unitModel]
	if pose == nil then
		return
	end

	activePistolPoses[unitModel] = nil
	if pose.Shoulder.Parent ~= nil then
		pose.Shoulder.C0 = pose.ShoulderC0
	end
	if pose.Elbow ~= nil and pose.Elbow.Parent ~= nil and pose.ElbowC0 ~= nil then
		pose.Elbow.C0 = pose.ElbowC0
	end
end

local function playPistolShotPose(unitModel: Model)
	local projectileStats = ProjectileData.resolveFromAttribute(unitModel:GetAttribute("ProjectileID"))
	local isBolt = projectileStats ~= nil and projectileStats.ShapeType == ProjectileEnums.ShapeType.Bolt
	if not isBolt then
		return
	end

	restorePistolPose(unitModel)

	local shoulderInstance = unitModel:FindFirstChild("RightShoulder", true)
	if shoulderInstance == nil or not shoulderInstance:IsA("Motor6D") then
		return
	end
	local shoulder = shoulderInstance :: Motor6D

	local elbowInstance = unitModel:FindFirstChild("RightElbow", true)
	local elbow = if elbowInstance ~= nil and elbowInstance:IsA("Motor6D")
		then elbowInstance :: Motor6D
		else nil

	nextPoseToken += 1
	local pose: PistolPose = {
		Shoulder = shoulder,
		Elbow = elbow,
		ShoulderC0 = shoulder.C0,
		ElbowC0 = if elbow ~= nil then elbow.C0 else nil,
		Token = nextPoseToken,
	}
	activePistolPoses[unitModel] = pose

	local aimOffset = CFrame.Angles(math.rad(82), 0, math.rad(-6))
	local kickOffset = CFrame.Angles(math.rad(65), 0, math.rad(-9))
	local elbowAim = CFrame.Angles(math.rad(-8), 0, 0)
	local elbowKick = CFrame.Angles(math.rad(-20), 0, 0)
	local startedAt = os.clock()

	task.spawn(function()
		while activePistolPoses[unitModel] == pose do
			local elapsed = os.clock() - startedAt
			if elapsed >= PISTOL_POSE_DURATION then
				break
			end

			local shoulderOffset: CFrame
			local elbowOffset: CFrame
			if elapsed < PISTOL_RAISE_TIME then
				local alpha = elapsed / PISTOL_RAISE_TIME
				shoulderOffset = CFrame.new():Lerp(aimOffset, alpha)
				elbowOffset = CFrame.new():Lerp(elbowAim, alpha)
			elseif elapsed < PISTOL_KICK_TIME then
				local alpha = (elapsed - PISTOL_RAISE_TIME) / (PISTOL_KICK_TIME - PISTOL_RAISE_TIME)
				shoulderOffset = aimOffset:Lerp(kickOffset, alpha)
				elbowOffset = elbowAim:Lerp(elbowKick, alpha)
			else
				local alpha = (elapsed - PISTOL_KICK_TIME) / (PISTOL_POSE_DURATION - PISTOL_KICK_TIME)
				shoulderOffset = kickOffset:Lerp(CFrame.new(), alpha)
				elbowOffset = elbowKick:Lerp(CFrame.new(), alpha)
			end

			shoulder.C0 = pose.ShoulderC0 * shoulderOffset
			if elbow ~= nil and pose.ElbowC0 ~= nil then
				elbow.C0 = pose.ElbowC0 * elbowOffset
			end
			task.wait()
		end

		if activePistolPoses[unitModel] == pose then
			restorePistolPose(unitModel)
		end
	end)
end

function UnitAnimationUtil.stopUnitAnimation(unitModel: Model)
	restorePistolPose(unitModel)
	playGeneration[unitModel] = (playGeneration[unitModel] or 0) + 1
	desiredState[unitModel] = nil
	nextEnsureAt[unitModel] = nil
	poseRetries[unitModel] = nil
	attackHoldActive[unitModel] = nil
	lastAttackSwing[unitModel] = nil
	warmPending[unitModel] = nil
	local stopped = attackStoppedConnections[unitModel]
	attackStoppedConnections[unitModel] = nil
	if stopped ~= nil then
		stopped:Disconnect()
	end

	local track = activeTracks[unitModel]
	activeTracks[unitModel] = nil
	activeTrackStates[unitModel] = nil
	if track ~= nil then
		track:Stop()
	end

	local warmed = warmedTracks[unitModel]
	warmedTracks[unitModel] = nil
	if warmed ~= nil then
		for _, warmedTrack in warmed do
			warmedTrack:Stop(0)
			warmedTrack:Destroy()
		end
	end
end

local function stopActiveTrackOnly(unitModel: Model)
	restorePistolPose(unitModel)
	local track = activeTracks[unitModel]
	activeTracks[unitModel] = nil
	if track ~= nil then
		track:Stop()
	end
end

local function loadAnimationTrack(unitModel: Model, animationId: number, attributeName: string, waitForLength: boolean?): AnimationTrack?
	local animator = getAnimator(unitModel)
	if animator == nil then
		return nil
	end

	local animation = getAnimationAsset(animationId)
	local success, loadedTrack = pcall(function()
		return animator:LoadAnimation(animation)
	end)

	if not success then
		warn(`[UnitAnimationUtil] Failed to load '{attributeName}' for '{unitModel.Name}'.`)
		return nil
	end

	local track = loadedTrack :: AnimationTrack
	if waitForLength ~= false then
		local loaded = waitForTrackLength(track, TRACK_READY_TIMEOUT_SECONDS)
		if not loaded then
			track:Stop(0)
			track:Destroy()
			return nil
		end
	end

	if not canPose(unitModel) then
		track:Stop(0)
		track:Destroy()
		return nil
	end

	preloadedAnimationIds[animationId] = true
	local bucket = warmedTracks[unitModel]
	if bucket == nil then
		bucket = {}
		warmedTracks[unitModel] = bucket
	end
	local previous = bucket[attributeName]
	if previous ~= nil and previous ~= track then
		if activeTracks[unitModel] ~= previous then
			previous:Destroy()
		end
	end
	bucket[attributeName] = track
	return track
end

local function discardTrack(track: AnimationTrack)
	track:Stop(0)
	track:Destroy()
end

local function playAttackHoldIdle(unitModel: Model, swing: number): AnimationTrack?
	if unitModel:GetAttribute("UnitState") ~= Enums.UnitState.Attacking then
		return nil
	end
	if getAttackSwing(unitModel) ~= swing then
		return nil
	end

	local currentTrack = activeTracks[unitModel]
	if currentTrack ~= nil and currentTrack.IsPlaying and attackHoldActive[unitModel] then
		return currentTrack
	end

	local animationId = unitModel:GetAttribute("Anim_Idle")
	if typeof(animationId) ~= "number" or animationId <= 0 or failedAnimationIds[animationId] then
		attackHoldActive[unitModel] = true
		lastAttackSwing[unitModel] = swing
		activeTrackStates[unitModel] = "Attacking"
		return currentTrack
	end

	if loadingModels[unitModel] then
		return activeTracks[unitModel]
	end

	local generation = (playGeneration[unitModel] or 0) + 1
	playGeneration[unitModel] = generation
	loadingModels[unitModel] = true
	local track = loadAnimationTrack(unitModel, animationId, "Anim_Idle")
	loadingModels[unitModel] = nil
	if track == nil then
		attackHoldActive[unitModel] = true
		lastAttackSwing[unitModel] = swing
		activeTrackStates[unitModel] = "Attacking"
		return nil
	end

	if
		playGeneration[unitModel] ~= generation
		or desiredState[unitModel] ~= Enums.UnitState.Attacking
		or unitModel:GetAttribute("UnitState") ~= Enums.UnitState.Attacking
		or getAttackSwing(unitModel) ~= swing
	then
		discardTrack(track)
		local latest = desiredState[unitModel]
		if latest ~= nil and latest ~= Enums.UnitState.Attacking and unitModel.Parent ~= nil then
			return UnitAnimationUtil.playStateAnimation(unitModel, latest)
		end
		return nil
	end

	stopActiveTrackOnly(unitModel)
	track.Looped = true
	track.Priority = Enum.AnimationPriority.Idle
	track:Play()
	activeTracks[unitModel] = track
	activeTrackStates[unitModel] = "Attacking"
	attackHoldActive[unitModel] = true
	lastAttackSwing[unitModel] = swing
	return track
end

local function trackIsVisible(track: AnimationTrack?): boolean
	if track == nil then
		return false
	end

	local ok, visible = pcall(function()
		return track.IsPlaying and track.Length > 0
	end)
	return ok and visible == true
end

function UnitAnimationUtil.isPlaying(unitModel: Model): boolean
	return trackIsVisible(activeTracks[unitModel])
end

local function schedulePoseRetry(unitModel: Model, unitState: Enums.UnitState)
	local tries = (poseRetries[unitModel] or 0) + 1
	poseRetries[unitModel] = tries
	if tries > MAX_POSE_RETRIES then
		return
	end
	task.delay(ENSURE_RETRY_SECONDS, function()
		if not canPose(unitModel) or desiredState[unitModel] ~= unitState then
			return
		end
		if activeTrackStates[unitModel] == unitState and UnitAnimationUtil.isPlaying(unitModel) then
			poseRetries[unitModel] = nil
			return
		end
		UnitAnimationUtil.ensureStateAnimation(unitModel, unitState)
	end)
end

function UnitAnimationUtil.ensureStateAnimation(unitModel: Model, unitState: Enums.UnitState)
	desiredState[unitModel] = unitState
	if unitState ~= "Attacking" then
		attackHoldActive[unitModel] = false
	end
	if loadingModels[unitModel] or not canPose(unitModel) then
		-- 풀에 있는 동안 들어온 이동 상태는 화면에 나온 뒤 다시 겁니다. 로드 중이면 끝나며 최신 상태로 이어갑니다.
		if not loadingModels[unitModel] then
			schedulePoseRetry(unitModel, unitState)
		end
		return
	end

	local playingMatches = activeTrackStates[unitModel] == unitState and UnitAnimationUtil.isPlaying(unitModel)
	if playingMatches then
		if unitState ~= "Attacking" or lastAttackSwing[unitModel] == getAttackSwing(unitModel) then
			return
		end
	end

	-- 같은 상태를 다시 시도할 때만 간격을 둡니다. Idle→Walk, Walk→Attack 은 바로 바꿉니다.
	local now = os.clock()
	if playingMatches == false and activeTrackStates[unitModel] == unitState and now < (nextEnsureAt[unitModel] or 0) then
		return
	end
	nextEnsureAt[unitModel] = now + ENSURE_RETRY_SECONDS

	-- 미리 받은 공격 클립은 이 프레임에 재생합니다. 로드 대기로 첫 타격보다 늦지 않습니다.
	if unitState == "Attacking" then
		local bucket = warmedTracks[unitModel]
		local attackTrack = if bucket ~= nil then bucket.Anim_Attack else nil
		if attackTrack ~= nil and attackTrack.Length > 0 then
			UnitAnimationUtil.playStateAnimation(unitModel, unitState)
			return
		end
	end

	task.spawn(function()
		if not canPose(unitModel) or desiredState[unitModel] ~= unitState then
			return
		end
		UnitAnimationUtil.playStateAnimation(unitModel, unitState)
	end)
end

function UnitAnimationUtil.getActiveState(unitModel: Model): Enums.UnitState?
	return activeTrackStates[unitModel]
end

local function resolveAnimationId(unitModel: Model, unitState: Enums.UnitState): number?
	local attributeName = STATE_ANIMATION_ATTRIBUTES[unitState]
	local animationId = if attributeName ~= nil then unitModel:GetAttribute(attributeName) else nil
	if typeof(animationId) == "number" and animationId > 0 and not failedAnimationIds[animationId] then
		return animationId
	end
	if unitModel:GetAttribute("ClientVisual") ~= true then
		return nil
	end
	local fallback = FALLBACK_CLIPS[unitState]
	if fallback ~= nil and fallback ~= animationId and not failedAnimationIds[fallback] then
		return fallback
	end
	return nil
end

local function trackAnimationId(track: AnimationTrack): number?
	local animation = track.Animation
	if animation == nil then
		return nil
	end
	return tonumber(string.match(animation.AnimationId, "(%d+)%s*$"))
end

local function markClipFailed(unitModel: Model, unitState: Enums.UnitState, animationId: number?)
	if animationId == nil then
		return
	end
	failedAnimationIds[animationId] = true
	if warnedClips[animationId] then
		return
	end
	warnedClips[animationId] = true
	warn(
		`[UnitAnimationUtil] {unitState} 클립 {animationId} 을(를) 받지 못했습니다 (UnitType={unitModel:GetAttribute("UnitType")}). 기본 클립 {FALLBACK_CLIPS[unitState] or 0} 으로 대체합니다.`
	)
end

-- 보스 T-Pose 진단용 한 줄 요약입니다. 원인을 확인하면 지웁니다.
function UnitAnimationUtil.describePose(unitModel: Model): string
	local track = activeTracks[unitModel]
	local trackText = "없음"
	if track ~= nil then
		local ok, text = pcall(function()
			return `id={trackAnimationId(track)} 재생={track.IsPlaying} 길이={string.format("%.2f", track.Length)} 가중치={string.format("%.2f", track.WeightCurrent)} 우선순위={track.Priority.Name}`
		end)
		trackText = if ok then text else "읽기 실패"
	end
	local animator = getAnimator(unitModel)
	local playingCount = 0
	if animator ~= nil then
		pcall(function()
			playingCount = #animator:GetPlayingAnimationTracks()
		end)
	end
	local walkId = unitModel:GetAttribute("Anim_Walk")
	return `UnitType={unitModel:GetAttribute("UnitType")} 상태={unitModel:GetAttribute("UnitState")} 재생상태={activeTrackStates[unitModel]} 원하는상태={desiredState[unitModel]} 걷기ID={walkId} 걷기실패={if typeof(walkId) == "number" then failedAnimationIds[walkId] == true else false} 로딩중={loadingModels[unitModel] == true} Animator={animator ~= nil} 재생트랙수={playingCount} 현재트랙=[{trackText}] 크기={string.format("%.2f", unitModel:GetScale())} 화면={unitModel:IsDescendantOf(Workspace)}`
end

local function playLoadedTrack(unitModel: Model, unitState: Enums.UnitState, track: AnimationTrack)
	stopActiveTrackOnly(unitModel)
	-- 공격 클립은 한 번만 재생하고, 창이 끝나면 Idle 대기로 전환합니다.
	-- Lunge 계열 클립을 반복시키면 마지막 키프레임 비중이 커져 고정 포즈처럼 보입니다.
	-- 클라이언트 걷기·대기는 공격과 같은 Action4 입니다. 더 낮은 우선순위는 보스에서 기본 자세로 남습니다.
	local clientPose = unitModel:GetAttribute("ClientVisual") == true
		and (unitState == "Moving" or unitState == "Idle")
	track.Looped = unitState ~= "Dead" and unitState ~= "Attacking"
	track.Priority = if unitState == "Attacking" or clientPose
		then Enum.AnimationPriority.Action4
		elseif unitState == "Moving" then Enum.AnimationPriority.Movement
		else Enum.AnimationPriority.Idle

	-- 서버가 1배로 재생하면 복제된 시간이 클라이언트의 배율을 끌어내립니다. 걷기 클립은 시트 배율로 재생합니다.
	-- 공격과 클라이언트 걷기·대기는 페이드 없이 바로 재생합니다.
	local fadeTime = if unitState == "Attacking" or clientPose then 0 else 0.1
	local playSpeed = if unitState == "Moving" then getWalkAnimSpeed(unitModel) else 1
	poseRetries[unitModel] = nil
	track:Play(fadeTime, 1, playSpeed)
	if clientPose then
		pcall(function()
			track:AdjustWeight(1, 0)
		end)
		if track.Length <= 0 then
			task.spawn(function()
				local ready = waitForTrackLength(track, CLIENT_CLIP_TIMEOUT_SECONDS)
				if activeTracks[unitModel] ~= track or desiredState[unitModel] ~= unitState or not canPose(unitModel) then
					return
				end
				if ready then
					track:Play(0, 1, playSpeed)
					pcall(function()
						track:AdjustWeight(1, 0)
					end)
					return
				end
				markClipFailed(unitModel, unitState, trackAnimationId(track))
				activeTracks[unitModel] = nil
				activeTrackStates[unitModel] = nil
				local attributeName = STATE_ANIMATION_ATTRIBUTES[unitState]
				local bucket = warmedTracks[unitModel]
				if bucket ~= nil and attributeName ~= nil and bucket[attributeName] == track then
					bucket[attributeName] = nil
				end
				track:Stop(0)
				track:Destroy()
				UnitAnimationUtil.ensureStateAnimation(unitModel, unitState)
			end)
		end
	end
	if unitState == "Attacking" then
		if track.Length > 0 then
			seekAttackTrack(track, unitModel)
		end
		task.defer(function()
			if activeTracks[unitModel] == track and unitModel.Parent ~= nil then
				if track.Length > 0 then
					seekAttackTrack(track, unitModel)
				elseif waitForTrackLength(track, TRACK_READY_TIMEOUT_SECONDS) and activeTracks[unitModel] == track then
					seekAttackTrack(track, unitModel)
				end
			end
		end)
	end
	activeTracks[unitModel] = track
	activeTrackStates[unitModel] = unitState
	if unitState == "Attacking" then
		local swing = getAttackSwing(unitModel)
		lastAttackSwing[unitModel] = swing
		attackHoldActive[unitModel] = false
		playPistolShotPose(unitModel)
		local previousStopped = attackStoppedConnections[unitModel]
		if previousStopped ~= nil then
			previousStopped:Disconnect()
		end
		attackStoppedConnections[unitModel] = track.Stopped:Connect(function()
			if activeTracks[unitModel] ~= track then
				return
			end
			if unitModel:GetAttribute("UnitState") ~= Enums.UnitState.Attacking then
				return
			end
			if getAttackSwing(unitModel) ~= swing then
				return
			end
			playAttackHoldIdle(unitModel, swing)
		end)
	end
end

function UnitAnimationUtil.playStateAnimation(unitModel: Model, unitState: Enums.UnitState): AnimationTrack?
	desiredState[unitModel] = unitState
	-- 클립 길이 대기로 양보하는 동안 들어온 상태는 로드가 끝난 뒤 최신 값만 재생합니다.
	if loadingModels[unitModel] then
		return activeTracks[unitModel]
	end

	while canPose(unitModel) do
		local requested = desiredState[unitModel]
		if requested == nil then
			return nil
		end

		local attributeName = STATE_ANIMATION_ATTRIBUTES[requested]
		if attributeName == nil then
			return nil
		end

		local animationId = resolveAnimationId(unitModel, requested)
		if animationId == nil then
			return nil
		end

		local currentTrack = activeTracks[unitModel]
		local currentState = activeTrackStates[unitModel]
		if requested == "Attacking" then
			local swing = getAttackSwing(unitModel)
			-- 이전 공격의 대기 Idle 은 그 공격이 끝난 뒤에만 유지합니다. 이동 후 새 공격은 클립을 다시 재생합니다.
			if
				attackHoldActive[unitModel]
				and lastAttackSwing[unitModel] == swing
				and activeTrackStates[unitModel] == "Attacking"
			then
				return playAttackHoldIdle(unitModel, swing)
			end
			attackHoldActive[unitModel] = false
			if
				currentTrack ~= nil
				and currentTrack.IsPlaying
				and currentState == "Attacking"
				and lastAttackSwing[unitModel] == swing
				and not attackHoldActive[unitModel]
			then
				applyAttackAnimSpeed(currentTrack, unitModel)
				return currentTrack
			end
		elseif currentTrack ~= nil and currentTrack.IsPlaying and currentState == requested then
			-- 같은 Looped 상태(Moving, Idle)이고 이미 재생 중이면 불필요한 재로드를 방지합니다.
			return currentTrack
		end

		if activeTrackStates[unitModel] ~= requested then
			-- 로드를 기다리는 동안 이전 Idle 이 이동을 가리지 않게 먼저 멈춥니다.
			stopActiveTrackOnly(unitModel)
			activeTrackStates[unitModel] = nil
		end

		local warmedBucket = warmedTracks[unitModel]
		local warmedTrack = if warmedBucket ~= nil then warmedBucket[attributeName] else nil
		if warmedTrack ~= nil and warmedTrack.Length > 0 then
			playLoadedTrack(unitModel, requested, warmedTrack)
			return warmedTrack
		end

		local generation = (playGeneration[unitModel] or 0) + 1
		playGeneration[unitModel] = generation
		loadingModels[unitModel] = true
		-- 공격과 같이 길이가 아직 0이어도 트랙을 유지합니다. 버리고 기다리면 보스 걷기가 T-Pose 로 남습니다.
		local track = loadAnimationTrack(unitModel, animationId, attributeName, false)
		loadingModels[unitModel] = nil

		if track == nil then
			local latest = desiredState[unitModel]
			if latest ~= nil and latest ~= requested and canPose(unitModel) then
				continue
			end
			schedulePoseRetry(unitModel, if latest ~= nil then latest else requested)
			return nil
		end

		if playGeneration[unitModel] ~= generation or desiredState[unitModel] ~= requested or not canPose(unitModel) then
			discardTrack(track)
			local latest = desiredState[unitModel]
			if latest ~= nil and latest ~= requested and canPose(unitModel) then
				continue
			end
			if latest ~= nil and latest ~= requested then
				schedulePoseRetry(unitModel, latest)
			end
			return nil
		end

		playLoadedTrack(unitModel, requested, track)
		return track
	end

	return nil
end

-- 소환 직후 공격 클립을 받아 둡니다. 첫 공격이 로드를 기다리지 않게 합니다.
function UnitAnimationUtil.warmStateAnimation(unitModel: Model, unitState: Enums.UnitState)
	local attributeName = STATE_ANIMATION_ATTRIBUTES[unitState]
	if attributeName == nil or not canPose(unitModel) then
		return
	end

	local bucket = warmedTracks[unitModel]
	local existing = if bucket ~= nil then bucket[attributeName] else nil
	if existing ~= nil and existing.Length > 0 then
		return
	end

	local pending = warmPending[unitModel]
	if pending ~= nil and pending[attributeName] == true then
		return
	end
	if pending == nil then
		pending = {}
		warmPending[unitModel] = pending
	end
	pending[attributeName] = true

	local animationId = unitModel:GetAttribute(attributeName)
	if typeof(animationId) ~= "number" or animationId <= 0 or failedAnimationIds[animationId] then
		pending[attributeName] = nil
		return
	end

	task.spawn(function()
		local track = loadAnimationTrack(unitModel, animationId, attributeName, true)
		local stillPending = warmPending[unitModel]
		if stillPending ~= nil then
			stillPending[attributeName] = nil
		end
		if track == nil or not canPose(unitModel) or desiredState[unitModel] == nil then
			return
		end
		if desiredState[unitModel] ~= unitState then
			return
		end
		if unitState == "Attacking" and lastAttackSwing[unitModel] == getAttackSwing(unitModel) and activeTrackStates[unitModel] == "Attacking" then
			return
		end
		if activeTrackStates[unitModel] ~= unitState or (unitState == "Attacking" and lastAttackSwing[unitModel] ~= getAttackSwing(unitModel)) then
			playLoadedTrack(unitModel, unitState, track)
		end
	end)
end

function UnitAnimationUtil.playIdleAnimation(unitModel: Model): AnimationTrack?
	return UnitAnimationUtil.playStateAnimation(unitModel, "Idle")
end

return UnitAnimationUtil
