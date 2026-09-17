--!strict
--[[
	UnitAnimationUtil
	역할: 유닛 모델의 UnitState에 맞는 애니메이션 재생.
	      매치 시작 전 Anim_Walk/Anim_Attack 을 PreloadAsync 로 받아 첫 재생이 비지 않게 합니다.
]]

local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local ProjectileEnums = require(Shared:WaitForChild("ProjectileEnums"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local ProjectileData = require(Data:WaitForChild("ProjectileData"))

local UnitAnimationUtil = {}

local activeTracks: { [Model]: AnimationTrack } = {}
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

local DEFAULT_WALK_ANIM_SPEED = 1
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
local preloadedAnimationIds: { [number]: boolean } = {}
local lastAttackSwing: { [Model]: number } = {}
local attackHoldActive: { [Model]: boolean } = {}
local TRACK_READY_TIMEOUT_SECONDS = 1.5
local COMBAT_ANIMATION_ATTRIBUTES = { "Anim_Walk", "Anim_Attack" }
local DEFAULT_ATTACK_DURATION = 0.7

local function getAnimator(unitModel: Model): Animator?
	local humanoid = unitModel:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return nil
	end

	local animators: { Animator } = {}
	for _, child in humanoid:GetChildren() do
		if child:IsA("Animator") then
			table.insert(animators, child)
		end
	end

	if #animators > 0 then
		for i = 2, #animators do
			animators[i]:Destroy()
		end
		return animators[1]
	end

	local animator = Instance.new("Animator")
	animator.Parent = humanoid
	return animator
end

local function getWalkAnimSpeed(unitModel: Model): number
	local walkSpeed = unitModel:GetAttribute("Anim_Walk_Speed")
	if typeof(walkSpeed) == "number" and walkSpeed > 0 then
		return walkSpeed
	end

	return DEFAULT_WALK_ANIM_SPEED
end

local function applyWalkAnimSpeed(track: AnimationTrack, unitModel: Model)
	track:AdjustSpeed(getWalkAnimSpeed(unitModel))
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
	loadingModels[unitModel] = nil
	attackHoldActive[unitModel] = nil
	lastAttackSwing[unitModel] = nil

	local track = activeTracks[unitModel]
	activeTracks[unitModel] = nil
	activeTrackStates[unitModel] = nil
	if track ~= nil then
		track:Stop()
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

local function loadAnimationTrack(unitModel: Model, animationId: number, attributeName: string): AnimationTrack?
	if loadingModels[unitModel] then
		return nil
	end

	local animator = getAnimator(unitModel)
	if animator == nil then
		return nil
	end

	loadingModels[unitModel] = true
	local animation = Instance.new("Animation")
	animation.AnimationId = `rbxassetid://{animationId}`

	local success, loadedTrack = pcall(function()
		return animator:LoadAnimation(animation)
	end)

	if not success or loadedTrack == nil then
		animation:Destroy()
		loadingModels[unitModel] = nil
		failedAnimationIds[animationId] = true
		warn(`[UnitAnimationUtil] Failed to load '{attributeName}' for '{unitModel.Name}'.`)
		return nil
	end

	local track = loadedTrack :: AnimationTrack
	waitForTrackLength(track, TRACK_READY_TIMEOUT_SECONDS)
	animation:Destroy()
	loadingModels[unitModel] = nil

	if unitModel.Parent == nil then
		track:Stop()
		return nil
	end

	preloadedAnimationIds[animationId] = true
	return track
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

	stopActiveTrackOnly(unitModel)
	local track = loadAnimationTrack(unitModel, animationId, "Anim_Idle")
	if track == nil then
		attackHoldActive[unitModel] = true
		lastAttackSwing[unitModel] = swing
		activeTrackStates[unitModel] = "Attacking"
		return nil
	end

	track.Looped = true
	track.Priority = Enum.AnimationPriority.Idle
	track:Play()
	activeTracks[unitModel] = track
	activeTrackStates[unitModel] = "Attacking"
	attackHoldActive[unitModel] = true
	lastAttackSwing[unitModel] = swing
	return track
end

function UnitAnimationUtil.isPlaying(unitModel: Model): boolean
	if attackHoldActive[unitModel] then
		local holdTrack = activeTracks[unitModel]
		if holdTrack == nil then
			return true
		end
		return holdTrack.IsPlaying
	end

	local track = activeTracks[unitModel]
	return track ~= nil and track.IsPlaying
end

function UnitAnimationUtil.getActiveState(unitModel: Model): Enums.UnitState?
	return activeTrackStates[unitModel]
end

function UnitAnimationUtil.playStateAnimation(unitModel: Model, unitState: Enums.UnitState): AnimationTrack?
	local attributeName = STATE_ANIMATION_ATTRIBUTES[unitState]
	if attributeName == nil then
		return nil
	end

	local animationId = unitModel:GetAttribute(attributeName)
	if typeof(animationId) ~= "number" or animationId <= 0 or failedAnimationIds[animationId] then
		return nil
	end

	local currentTrack = activeTracks[unitModel]
	local currentState = activeTrackStates[unitModel]
	if unitState == "Attacking" then
		local swing = getAttackSwing(unitModel)
		if attackHoldActive[unitModel] and lastAttackSwing[unitModel] == swing then
			return playAttackHoldIdle(unitModel, swing)
		end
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
	elseif currentTrack ~= nil and currentTrack.IsPlaying and currentState == unitState then
		-- 같은 Looped 상태(Moving, Idle)이고 이미 재생 중이면 불필요한 재로드를 방지합니다.
		if unitState == "Moving" then
			applyWalkAnimSpeed(currentTrack, unitModel)
		end
		return currentTrack
	end

	UnitAnimationUtil.stopUnitAnimation(unitModel)
	local track = loadAnimationTrack(unitModel, animationId, attributeName)
	if track == nil then
		return nil
	end

	-- 공격 클립은 한 번만 재생하고, 창이 끝나면 Idle 대기로 전환합니다.
	-- Lunge 계열 클립을 반복시키면 마지막 키프레임 비중이 커져 고정 포즈처럼 보입니다.
	track.Looped = unitState ~= "Dead" and unitState ~= "Attacking"
	track.Priority = if unitState == "Attacking" then Enum.AnimationPriority.Action4 else Enum.AnimationPriority.Idle

	-- Play() 기본 speed=1 이라, 배율은 재생 시작 후에 적용합니다.
	local startSpeed = if unitState == "Moving" then getWalkAnimSpeed(unitModel) else 1
	track:Play(0.1, 1, startSpeed)
	if unitState == "Attacking" then
		applyAttackAnimSpeed(track, unitModel)
	elseif unitState == "Moving" then
		applyWalkAnimSpeed(track, unitModel)
	end
	activeTracks[unitModel] = track
	activeTrackStates[unitModel] = unitState
	if unitState == "Attacking" then
		local swing = getAttackSwing(unitModel)
		lastAttackSwing[unitModel] = swing
		attackHoldActive[unitModel] = false
		playPistolShotPose(unitModel)
		track.Stopped:Connect(function()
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

	return track
end

function UnitAnimationUtil.playIdleAnimation(unitModel: Model): AnimationTrack?
	return UnitAnimationUtil.playStateAnimation(unitModel, "Idle")
end

return UnitAnimationUtil
