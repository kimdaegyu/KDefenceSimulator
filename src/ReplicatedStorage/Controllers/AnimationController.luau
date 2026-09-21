--!strict
--[[
	AnimationController
	역할: 유닛·타워 애니메이션 재생 등 클라이언트 연출을 담당합니다.

	최적화:
	  - R15 리그(Motor6D) 구성은 서버에서 1회만 수행하고 클라이언트는 복제 결과만 사용합니다.
	  - Humanoid는 R15 AnimationTrack 재생에 필요하지만, 클라이언트에서는 Animator 재생만 담당합니다.
	  - 매치 시작 전 초반 유닛의 Anim_Walk/Anim_Attack 을 PreloadAsync 로 받아 첫 공격이 비지 않게 합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local AreaSummonData = require(Data:WaitForChild("AreaSummonData"))
local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local UnitAnimationUtil = require(Util:WaitForChild("UnitAnimationUtil"))
local UnitFaceUtil = require(Util:WaitForChild("UnitFaceUtil"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local AnimationController = {}

local trackedModels: { [Model]: boolean } = {}
local UNIT_READY_TIMEOUT = 10
local MATCH_STATE_NAME = "MatchState"
local ANIM_PRELOAD_READY_REMOTE_NAME = "AnimationPreloadReady"
local READY_SIGNAL_INTERVAL = 0.2

local function onUnitStateChanged(unitModel: Model)
	local unitStateValue = unitModel:GetAttribute("UnitState")
	if typeof(unitStateValue) ~= "string" then
		return
	end

	local parsedState = Enums.parseUnitState(unitStateValue)
	if parsedState == nil then
		return
	end

	UnitAnimationUtil.playStateAnimation(unitModel, parsedState :: Enums.UnitState)
end

-- AttackSpeed 주기마다 서버가 AttackSwing 을 올려 공격 애니를 재시작합니다.
-- 같은 스윙의 Anim_Attack 이 끝나면 AttackIdleTime 동안 Idle 포즈를 유지합니다.
local function onAttackSwingChanged(unitModel: Model)
	local unitStateValue = unitModel:GetAttribute("UnitState")
	if unitStateValue ~= Enums.UnitState.Attacking then
		return
	end

	UnitAnimationUtil.playStateAnimation(unitModel, Enums.UnitState.Attacking)
end

local function waitForUnitHumanoid(unitModel: Model): Humanoid?
	local humanoidInstance = unitModel:WaitForChild("Humanoid", UNIT_READY_TIMEOUT)
	if humanoidInstance ~= nil and humanoidInstance:IsA("Humanoid") then
		return humanoidInstance
	end

	return unitModel:FindFirstChildOfClass("Humanoid")
end

local function trackUnitModel(unitModel: Model)
	if trackedModels[unitModel] then
		return
	end

	trackedModels[unitModel] = true

	task.spawn(function()
		if unitModel.Parent == nil then
			trackedModels[unitModel] = nil
			return
		end

		local humanoid = waitForUnitHumanoid(unitModel)
		if humanoid == nil then
			trackedModels[unitModel] = nil
			return
		end

		-- Animator가 확실히 준비되도록 대기
		local animator = humanoid:FindFirstChildOfClass("Animator")
		if animator == nil then
			animator = humanoid:WaitForChild("Animator", 3) :: any
		end

		UnitFaceUtil.applySmileExpression(unitModel)

		unitModel:GetAttributeChangedSignal("UnitState"):Connect(function()
			onUnitStateChanged(unitModel)
		end)

		unitModel:GetAttributeChangedSignal("AttackSwing"):Connect(function()
			onAttackSwingChanged(unitModel)
		end)

		-- 애니메이션 속성이 네트워크 지연으로 나중에 복제될 경우 즉시 재생 시도
		for _, animAttr in { "Anim_Walk", "Anim_Idle", "Anim_Attack" } do
			unitModel:GetAttributeChangedSignal(animAttr):Connect(function()
				local targetState = unitModel:GetAttribute("UnitState")
				local activeState = UnitAnimationUtil.getActiveState(unitModel)
				if targetState ~= activeState or not UnitAnimationUtil.isPlaying(unitModel) then
					onUnitStateChanged(unitModel)
				end
			end)
		end

		unitModel:GetAttributeChangedSignal("Anim_Walk_Speed"):Connect(function()
			onUnitStateChanged(unitModel)
		end)

		local isDestroyed = false
		unitModel.Destroying:Connect(function()
			isDestroyed = true
			UnitFaceUtil.stopSmileExpression(unitModel)
			UnitAnimationUtil.stopUnitAnimation(unitModel)
			trackedModels[unitModel] = nil
		end)

		-- 최초 1회 재생
		onUnitStateChanged(unitModel)

		-- 지속적인 자가 치유(Self-Correction) 감시 루프
		-- 랙, 복제 지연 등으로 애니메이션이 누락되거나 T-포즈로 굳는 현상을 100% 방지합니다.
		local unitInstance: Instance = unitModel
		while not isDestroyed and unitInstance.Parent ~= nil do
			task.wait(0.2)
			if isDestroyed then
				break
			end

			local stateValue = unitModel:GetAttribute("UnitState")
			if typeof(stateValue) == "string" and stateValue ~= "Dead" then
				local activeState = UnitAnimationUtil.getActiveState(unitModel)
				local isPlaying = UnitAnimationUtil.isPlaying(unitModel)

				if stateValue ~= activeState or not isPlaying then
					onUnitStateChanged(unitModel)
				end
			end
		end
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

local function collectEarlyMatchUnitIds(areaId: number): { number }
	local unitIds: { number } = {}
	local seen: { [number]: boolean } = {}

	for _, unitId in AreaSummonData.getEarlyUnitIds(areaId, Constants.Match.EarlySummonPreloadSeconds) do
		addUniqueUnitId(unitIds, seen, unitId)
	end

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
	local earlyUnitIds = collectEarlyMatchUnitIds(areaId :: number)
	UnitAnimationUtil.preloadCombatAnimations(earlyUnitIds, remainingTimeout(deadline))
	PlayerDataController.waitFor(math.min(2, remainingTimeout(deadline)))
	UnitAnimationUtil.preloadCombatAnimations(collectDeckAndSpawnedUnitIds(earlyUnitIds), remainingTimeout(deadline))
	UnitAnimationUtil.preloadAnimationIds(collectSpawnedCombatAnimationIds(), remainingTimeout(deadline))
	signalAnimationPreloadReady(matchState)

	task.spawn(function()
		UnitAnimationUtil.preloadCombatAnimations(AreaSummonData.getAllUnitIds(areaId :: number), timeout)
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
