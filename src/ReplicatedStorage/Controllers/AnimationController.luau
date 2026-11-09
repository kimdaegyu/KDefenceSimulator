--!strict
--[[
	AnimationController
	역할: 유닛·타워 애니메이션 재생 등 클라이언트 연출을 담당합니다.

	최적화:
	  - R15 리그(Motor6D) 구성은 서버에서 1회만 수행하고 클라이언트는 복제 결과만 사용합니다.
	  - Humanoid는 R15 AnimationTrack 재생에 필요하지만, 클라이언트에서는 Animator 재생만 담당합니다.
	  - 매치 시작 전 초반 유닛의 Anim_Walk/Anim_Attack 을 PreloadAsync 로 받아 첫 공격이 비지 않게 합니다.
	  - 서버가 복제한 유닛 모델의 메시·의상·액세서리를 PreloadAsync 로 받아 첫 소환이 비지 않게 합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
-- AreaSummonDataSheet 시간표 유닛 소환이 보류되어 해당 프리로드는 사용하지 않습니다.
-- local AreaSummonData = require(Data:WaitForChild("AreaSummonData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local UnitAnimationUtil = require(Util:WaitForChild("UnitAnimationUtil"))
local UnitModelBuilder = require(Util:WaitForChild("UnitModelBuilder"))
local UnitFaceUtil = require(Util:WaitForChild("UnitFaceUtil"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local AnimationController = {}

local trackedModels: { [Model]: boolean } = {}
local poseHidden: { [Model]: boolean } = {}
local UNIT_READY_TIMEOUT = 10
local MATCH_STATE_NAME = "MatchState"
local ANIM_PRELOAD_READY_REMOTE_NAME = "AnimationPreloadReady"
local UNIT_MODEL_PRELOAD_FOLDER_NAME = "UnitModelPreload"
local UNIT_MODEL_PRELOAD_READY_ATTRIBUTE = "UnitModelPreloadReady"
local UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE = "UnitModelPreloadCount"
local READY_SIGNAL_INTERVAL = 0.2
local MODEL_PRELOAD_STABLE_SECONDS = 0.25

local PRELOAD_INSTANCE_CLASSES: { [string]: boolean } = {
	MeshPart = true,
	SpecialMesh = true,
	Decal = true,
	Texture = true,
	Shirt = true,
	Pants = true,
	ShirtGraphic = true,
	SurfaceAppearance = true,
	ParticleEmitter = true,
	Beam = true,
	Trail = true,
	Animation = true,
}

-- 서버 Animator 트랙이 복제되기 전 빈 포즈를 가립니다.
-- 타워는 Idle, 그 외 유닛은 Walk. 서버 트랙이 실제로 보이기 전에는 멈추지 않습니다.

local function hasReplicatedAnimation(animator: Animator, ignored: AnimationTrack?): boolean
	for _, track in animator:GetPlayingAnimationTracks() do
		if track ~= ignored then
			local ok, playing = pcall(function()
				return track.IsPlaying and track.Length > 0
			end)
			if ok and playing == true then
				return true
			end
		end
	end
	return false
end

local function readAnimationId(unitModel: Model, attributeName: string): number?
	local attribute = unitModel:GetAttribute(attributeName)
	if typeof(attribute) == "number" and attribute > 0 then
		return attribute
	end
	return nil
end

-- 시트는 클라이언트에 있습니다. 서버가 재생 속도를 보낼 필요는 없습니다.
local function readWalkAnimSpeed(unitModel: Model): number?
	local unitType = unitModel:GetAttribute("UnitType")
	if typeof(unitType) == "number" then
		local modelStats = UnitModelData.getModel(unitType)
		if modelStats ~= nil and modelStats.Anim_Walk_Speed > 0 then
			return modelStats.Anim_Walk_Speed
		end
	end

	local speed = unitModel:GetAttribute("Anim_Walk_Speed")
	if typeof(speed) == "string" then
		speed = tonumber(speed)
	end
	if typeof(speed) == "number" and speed > 0 then
		return speed
	end
	return nil
end

local function animationAssetNumber(animationId: string): number?
	local fromQuery = string.match(animationId, "[%?&]id=(%d+)")
	if fromQuery ~= nil then
		return tonumber(fromQuery)
	end
	local fromScheme = string.match(animationId, "rbxassetid://(%d+)")
	if fromScheme ~= nil then
		return tonumber(fromScheme)
	end
	local trailing = string.match(animationId, "(%d+)%s*$")
	if trailing ~= nil then
		return tonumber(trailing)
	end
	return nil
end

local function isWalkClip(animation: Animation, walkId: number): boolean
	if animation.Name == `UnitAnim_{walkId}` then
		return true
	end
	return animationAssetNumber(animation.AnimationId) == walkId
end

-- 서버가 재생한 트랙은 Animation 이 비어 있는 경우가 있습니다. 걷기만 Movement 우선순위입니다.
local function isWalkTrack(track: AnimationTrack, walkId: number?): boolean
	if track.Priority == Enum.AnimationPriority.Movement then
		return true
	end
	if walkId == nil then
		return false
	end
	local animation = track.Animation
	if animation == nil then
		return false
	end
	return isWalkClip(animation, walkId)
end

local function setWalkTrackSpeed(track: AnimationTrack, speed: number)
	pcall(function()
		if math.abs(track.Speed - speed) <= 0.01 then
			return
		end
		track:AdjustSpeed(speed)
	end)
end

-- 서버 Play 는 항상 1배라, 새 트랙이 나오면 배율이 풀립니다. 재생 중인 걷기 클립마다 다시 넣습니다.
local function applyWalkAnimSpeed(unitModel: Model, animator: Animator)
	local speed = readWalkAnimSpeed(unitModel)
	if speed == nil then
		return
	end

	local walkId = readAnimationId(unitModel, "Anim_Walk")
	for _, track in animator:GetPlayingAnimationTracks() do
		if isWalkTrack(track, walkId) then
			setWalkTrackSpeed(track, speed)
		end
	end
end

local function isTowerMoveType(moveType: unknown): boolean
	return moveType == "Base" or moveType == "Fix"
end

local function loadCoverTrack(animator: Animator, animationId: number, speed: number?): (AnimationTrack?, Animation?)
	local animation = Instance.new("Animation")
	animation.AnimationId = `rbxassetid://{animationId}`
	local loadedOk, loadedTrack = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	if not loadedOk or loadedTrack == nil then
		animation:Destroy()
		return nil, nil
	end

	local track = loadedTrack :: AnimationTrack
	local readyDeadline = os.clock() + 1.5
	while track.Length <= 0 and os.clock() < readyDeadline do
		task.wait()
	end
	if track.Length <= 0 then
		track:Destroy()
		animation:Destroy()
		return nil, nil
	end

	track.Looped = true
	track.Priority = Enum.AnimationPriority.Core
	track:Play(0, 1, speed or 1)
	return track, animation
end

local function stopCover(track: AnimationTrack?, animation: Animation?)
	if track ~= nil then
		track:Stop(0.1)
	end
	if animation ~= nil then
		animation:Destroy()
	end
end

local function setPoseHidden(unitModel: Model, hidden: boolean)
	if hidden and unitModel:GetAttribute("ClientVisual") == true then
		hidden = false
	end
	poseHidden[unitModel] = hidden
	for _, descendant in unitModel:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.LocalTransparencyModifier = if hidden then 1 else 0
		end
	end
end

local function revealIfPosing(unitModel: Model, animator: Animator, coverTrack: AnimationTrack?)
	if poseHidden[unitModel] ~= true then
		return
	end

	local posing = false
	if coverTrack ~= nil then
		local ok, playing = pcall(function()
			return coverTrack.IsPlaying and coverTrack.Length > 0
		end)
		posing = ok and playing == true
	end
	if not posing then
		posing = hasReplicatedAnimation(animator, nil)
	end
	if posing then
		setPoseHidden(unitModel, false)
	end
end

local function playCoverUntilServerAnimation(unitModel: Model, animator: Animator)
	local coverTrack: AnimationTrack? = nil
	local coverAnimation: Animation? = nil
	local coverId: number? = nil

	local playedConnection = animator.AnimationPlayed:Connect(function(track)
		local speed = readWalkAnimSpeed(unitModel)
		local walkId = readAnimationId(unitModel, "Anim_Walk")
		if speed ~= nil and isWalkTrack(track, walkId) then
			setWalkTrackSpeed(track, speed)
		end
	end)

	local hiddenAt = os.clock()
	while unitModel.Parent ~= nil do
		if unitModel:GetAttribute("ClientVisual") == true then
			setPoseHidden(unitModel, false)
			break
		end
		applyWalkAnimSpeed(unitModel, animator)
		revealIfPosing(unitModel, animator, coverTrack)
		if poseHidden[unitModel] == true and os.clock() - hiddenAt > 2.5 then
			setPoseHidden(unitModel, false)
		end
		if hasReplicatedAnimation(animator, coverTrack) then
			if coverTrack ~= nil then
				stopCover(coverTrack, coverAnimation)
				coverTrack = nil
				coverAnimation = nil
				coverId = nil
			end
			task.wait()
			continue
		end

		local moveType = unitModel:GetAttribute("MoveType")
		local unitState = unitModel:GetAttribute("UnitState")
		if unitState == "Dead" or unitState == "Attacking" then
			task.wait(0.05)
			continue
		end

		local idleId = readAnimationId(unitModel, "Anim_Idle")
		local walkId = readAnimationId(unitModel, "Anim_Walk")
		local wantWalk = not isTowerMoveType(moveType) and unitState ~= "Idle"
		local primaryId = if wantWalk then walkId else idleId
		local fallbackId = if wantWalk then idleId else walkId
		local desiredId = primaryId or fallbackId
		if desiredId == nil then
			task.wait(0.05)
			continue
		end
		if coverTrack ~= nil and coverId == desiredId then
			task.wait(0.1)
			continue
		end

		local coverSpeed = if desiredId == walkId then readWalkAnimSpeed(unitModel) else nil
		stopCover(coverTrack, coverAnimation)
		coverTrack, coverAnimation = loadCoverTrack(animator, desiredId, coverSpeed)
		if coverTrack == nil and fallbackId ~= nil and fallbackId ~= desiredId then
			coverTrack, coverAnimation = loadCoverTrack(animator, fallbackId, if fallbackId == walkId then readWalkAnimSpeed(unitModel) else nil)
			desiredId = fallbackId
		end
		coverId = if coverTrack ~= nil then desiredId else nil
		task.wait()
	end

	playedConnection:Disconnect()
	stopCover(coverTrack, coverAnimation)
end

local function waitForUnitHumanoid(unitModel: Model): Humanoid?
	local humanoidInstance = unitModel:WaitForChild("Humanoid", UNIT_READY_TIMEOUT)
	if humanoidInstance ~= nil and humanoidInstance:IsA("Humanoid") then
		return humanoidInstance
	end

	return unitModel:FindFirstChildOfClass("Humanoid")
end

local CLIENT_RECOIL_PITCH = math.rad(-16)
local CLIENT_RECOIL_DURATION = 0.12

local function bindClientVisual(unitModel: Model)
	local function play()
		if unitModel.Parent == nil then
			return
		end
		local state = unitModel:GetAttribute("UnitState")
		if typeof(state) == "string" then
			UnitAnimationUtil.ensureStateAnimation(unitModel, state :: any)
			if state == "Moving" or state == "Idle" then
				UnitAnimationUtil.warmStateAnimation(unitModel, "Attacking" :: any)
			end
		end
	end
	play()
	unitModel:GetAttributeChangedSignal("UnitState"):Connect(play)
	unitModel:GetAttributeChangedSignal("AttackSwing"):Connect(play)
	unitModel:GetAttributeChangedSignal("HandRecoilSerial"):Connect(function()
		local motor = UnitModelBuilder.getHandGrip(unitModel)
		if motor == nil then
			return
		end
		motor.C0 = UnitModelBuilder.getRestGripC0(motor) * CFrame.Angles(CLIENT_RECOIL_PITCH, 0, 0)
		task.delay(CLIENT_RECOIL_DURATION, function()
			if motor.Parent == nil then
				return
			end
			motor.C0 = UnitModelBuilder.getRestGripC0(motor)
		end)
	end)
	unitModel.Destroying:Connect(function()
		trackedModels[unitModel] = nil
		poseHidden[unitModel] = nil
		UnitAnimationUtil.stopUnitAnimation(unitModel)
	end)
end

local function trackUnitModel(unitModel: Model)
	if unitModel:GetAttribute("ClientVisual") == true then
		setPoseHidden(unitModel, false)
		if trackedModels[unitModel] then
			return
		end
		trackedModels[unitModel] = true
		bindClientVisual(unitModel)
		return
	end
	if trackedModels[unitModel] then
		return
	end

	trackedModels[unitModel] = true
	-- 첫 소환은 클립이 로드되기 전에 T-Pose 가 보입니다. 포즈가 잡히기 전까지 숨깁니다.
	setPoseHidden(unitModel, true)
	local descendantConnection = unitModel.DescendantAdded:Connect(function(descendant)
		if unitModel:GetAttribute("ClientVisual") == true then
			if descendant:IsA("BasePart") then
				descendant.LocalTransparencyModifier = 0
			end
			return
		end
		if poseHidden[unitModel] == true and descendant:IsA("BasePart") then
			descendant.LocalTransparencyModifier = 1
		end
	end)

	task.spawn(function()
		if unitModel.Parent == nil then
			descendantConnection:Disconnect()
			poseHidden[unitModel] = nil
			trackedModels[unitModel] = nil
			return
		end

		local humanoid = waitForUnitHumanoid(unitModel)
		if humanoid == nil then
			descendantConnection:Disconnect()
			setPoseHidden(unitModel, false)
			poseHidden[unitModel] = nil
			trackedModels[unitModel] = nil
			return
		end

		-- Animator가 확실히 준비되도록 대기
		local animator = humanoid:FindFirstChildOfClass("Animator")
		if animator == nil then
			animator = humanoid:WaitForChild("Animator", 3) :: any
		end

		UnitFaceUtil.applySmileExpression(unitModel)

		unitModel.Destroying:Connect(function()
			descendantConnection:Disconnect()
			poseHidden[unitModel] = nil
			UnitFaceUtil.stopSmileExpression(unitModel)
			trackedModels[unitModel] = nil
		end)

		if animator ~= nil and animator:IsA("Animator") then
			playCoverUntilServerAnimation(unitModel, animator)
		else
			setPoseHidden(unitModel, false)
		end
		descendantConnection:Disconnect()
	end)
end

local function watchUnitsFolder(unitsFolder: Folder)
	for _, child in unitsFolder:GetChildren() do
		if child:IsA("Model") then
			trackUnitModel(child)
		end
	end

	unitsFolder.ChildAdded:Connect(function(child)
		if child:IsA("Model") then
			trackUnitModel(child)
		end
	end)
end

local function addUniqueUnitId(unitIds: { number }, seen: { [number]: boolean }, unitId: number)
	if unitId <= 0 or seen[unitId] then
		return
	end

	seen[unitId] = true
	table.insert(unitIds, unitId)
end

local function collectSpawnedCombatAnimationIds(): { number }
	local animationIds: { number } = {}
	local seen: { [number]: boolean } = {}
	local unitsFolder = Workspace:FindFirstChild("Units")
	if unitsFolder == nil or not unitsFolder:IsA("Folder") then
		return animationIds
	end

	for _, child in unitsFolder:GetChildren() do
		if child:IsA("Model") then
			for _, animationId in UnitAnimationUtil.collectModelCombatAnimationIds(child) do
				if not seen[animationId] then
					seen[animationId] = true
					table.insert(animationIds, animationId)
				end
			end
		end
	end

	return animationIds
end

local function appendStageSummonIds(unitIds: { number }, seen: { [number]: boolean }, areaId: number)
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState == nil or not matchState:IsA("Folder") then
		return
	end
	local stage = matchState:GetAttribute("Stage")
	if typeof(stage) ~= "number" or stage <= 0 then
		return
	end
	local entry = AreaStageData.getStage(areaId, stage)
	if entry == nil then
		return
	end
	addUniqueUnitId(unitIds, seen, entry.RedTower)
	for _, summon in entry.SummonUnits do
		addUniqueUnitId(unitIds, seen, summon.UnitId)
	end
	addUniqueUnitId(unitIds, seen, entry.BossId)
end

local function collectEarlyMatchUnitIds(areaId: number): { number }
	local unitIds: { number } = {}
	local seen: { [number]: boolean } = {}

	-- AreaSummonDataSheet 초반 시간표 유닛 프리로드는 보류합니다.
	--[[
	for _, unitId in AreaSummonData.getEarlyUnitIds(areaId, Constants.Match.EarlySummonPreloadSeconds) do
		addUniqueUnitId(unitIds, seen, unitId)
	end
	]]
	appendStageSummonIds(unitIds, seen, areaId)
	addUniqueUnitId(unitIds, seen, Constants.Unit.BluePlayerTowerUnitId)

	return unitIds
end

local function collectDeckAndSpawnedUnitIds(earlyUnitIds: { number }): { number }
	local unitIds: { number } = {}
	local seen: { [number]: boolean } = {}
	for _, unitId in earlyUnitIds do
		seen[unitId] = true
	end

	local playerData = PlayerDataController.get()
	if playerData ~= nil and playerData.Deck ~= nil then
		for _, unitId in DeckDataUtil.getDeckUnitIds(playerData.Deck) do
			addUniqueUnitId(unitIds, seen, unitId)
		end
	end

	local unitsFolder = Workspace:FindFirstChild("Units")
	if unitsFolder ~= nil and unitsFolder:IsA("Folder") then
		for _, child in unitsFolder:GetChildren() do
			if child:IsA("Model") then
				local unitType = child:GetAttribute("UnitType")
				if typeof(unitType) == "number" then
					addUniqueUnitId(unitIds, seen, unitType)
				end
			end
		end
	end

	return unitIds
end

local function signalAnimationPreloadReady(matchState: Folder)
	local remote = matchState:FindFirstChild(ANIM_PRELOAD_READY_REMOTE_NAME)
	if remote == nil or not remote:IsA("RemoteEvent") then
		remote = matchState:WaitForChild(ANIM_PRELOAD_READY_REMOTE_NAME, 5)
	end
	if remote == nil or not remote:IsA("RemoteEvent") then
		warn("[AnimationController] AnimationPreloadReady RemoteEvent 를 찾지 못했습니다.")
		return
	end

	if matchState:GetAttribute("AnimPreloadReady") == true then
		return
	end

	remote:FireServer()
	local deadline = os.clock() + 2
	while matchState:GetAttribute("AnimPreloadReady") ~= true and os.clock() < deadline do
		remote:FireServer()
		task.wait(READY_SIGNAL_INTERVAL)
	end
end

local function remainingTimeout(deadline: number): number
	return math.max(0.1, deadline - os.clock())
end

local function waitForReplicatedUnitModels(matchState: Folder, deadline: number): Folder?
	local lastCount = -1
	local stableSince = os.clock()

	while os.clock() < deadline do
		local ready = matchState:GetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE) == true
		local expected = matchState:GetAttribute(UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE)
		local folder = ReplicatedStorage:FindFirstChild(UNIT_MODEL_PRELOAD_FOLDER_NAME)
		local preloadFolder = if folder ~= nil and folder:IsA("Folder") then folder else nil

		if ready and typeof(expected) == "number" then
			if expected <= 0 then
				return preloadFolder
			end

			if preloadFolder ~= nil and #preloadFolder:GetChildren() >= expected then
				local count = #preloadFolder:GetDescendants()
				if count ~= lastCount then
					lastCount = count
					stableSince = os.clock()
				elseif os.clock() - stableSince >= MODEL_PRELOAD_STABLE_SECONDS then
					return preloadFolder
				end
			end
		end
		task.wait(0.05)
	end

	local folder = ReplicatedStorage:FindFirstChild(UNIT_MODEL_PRELOAD_FOLDER_NAME)
	if folder ~= nil and folder:IsA("Folder") then
		return folder
	end
	return nil
end

local function preloadReplicatedUnitModels(matchState: Folder, deadline: number)
	local folder = waitForReplicatedUnitModels(matchState, deadline)
	if folder == nil then
		local expected = matchState:GetAttribute(UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE)
		if matchState:GetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE) == true and expected == 0 then
			return
		end
		warn("[AnimationController] 유닛 모델 프리로드 폴더가 준비되지 않았습니다.")
		return
	end

	local assets: { Instance } = {}
	for _, descendant in folder:GetDescendants() do
		if PRELOAD_INSTANCE_CLASSES[descendant.ClassName] == true then
			table.insert(assets, descendant)
		end
	end

	if #assets == 0 then
		return
	end

	local startedAt = os.clock()
	UnitAnimationUtil.preloadInstances(assets, remainingTimeout(deadline))
	print(
		`[AnimationController] Preloaded {#assets} unit model assets in {string.format("%.2f", os.clock() - startedAt)}s`
	)
end

local function preloadMatchCombatAnimations()
	local matchState = ReplicatedStorage:WaitForChild(MATCH_STATE_NAME, 15)
	if matchState == nil or not matchState:IsA("Folder") then
		return
	end

	local areaId = matchState:GetAttribute("AreaId")
	while typeof(areaId) ~= "number" or areaId <= 0 do
		matchState:GetAttributeChangedSignal("AreaId"):Wait()
		areaId = matchState:GetAttribute("AreaId")
	end

	local timeout = Constants.Match.AnimPreloadTimeoutSeconds
	local deadline = os.clock() + timeout
	local modelPreloadDone = false
	task.spawn(function()
		preloadReplicatedUnitModels(matchState, deadline)
		modelPreloadDone = true
	end)

	local earlyUnitIds = collectEarlyMatchUnitIds(areaId :: number)
	UnitAnimationUtil.preloadCombatAnimations(earlyUnitIds, remainingTimeout(deadline))
	PlayerDataController.waitFor(math.min(2, remainingTimeout(deadline)))
	UnitAnimationUtil.preloadCombatAnimations(collectDeckAndSpawnedUnitIds(earlyUnitIds), remainingTimeout(deadline))
	UnitAnimationUtil.preloadAnimationIds(collectSpawnedCombatAnimationIds(), remainingTimeout(deadline))

	while not modelPreloadDone and os.clock() < deadline do
		task.wait()
	end

	signalAnimationPreloadReady(matchState)

	task.spawn(function()
		-- AreaSummonDataSheet 전체 시간표 유닛 프리로드는 보류합니다.
		--[[
		local unitIds = AreaSummonData.getAllUnitIds(areaId :: number)
		local seen: { [number]: boolean } = {}
		for _, unitId in unitIds do
			seen[unitId] = true
		end
		]]
		local unitIds: { number } = {}
		local seen: { [number]: boolean } = {}
		appendStageSummonIds(unitIds, seen, areaId :: number)
		UnitAnimationUtil.preloadCombatAnimations(unitIds, timeout)
	end)
end

function AnimationController.init()
	local existingFolder = Workspace:FindFirstChild("Units")
	if existingFolder and existingFolder:IsA("Folder") then
		watchUnitsFolder(existingFolder)
	end

	Workspace.ChildAdded:Connect(function(child: Instance)
		if not child:IsA("Folder") then
			return
		end
		if child.Name ~= "Units" then
			return
		end

		watchUnitsFolder(child)
	end)

	task.spawn(preloadMatchCombatAnimations)
end

function AnimationController.playUnitAnimation(unitModel: Model, animationId: string)
	local humanoid = unitModel:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return
	end

	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator == nil then
		return
	end

	UnitAnimationUtil.stopUnitAnimation(unitModel)

	local animation = Instance.new("Animation")
	animation.AnimationId = animationId

	local success, loadedTrack = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	animation:Destroy()

	if not success then
		return
	end

	local track = loadedTrack :: AnimationTrack
	track:Play()
end

return AnimationController
