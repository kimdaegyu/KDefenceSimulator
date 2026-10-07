--!strict
--[[
	ElementStatusVisualController
	역할: 서버 속성 네 개를 체력바 아래 상태 띠에 함께 표시합니다.
	      상시 신체 파트는 움직이지 않습니다. 변경된 유닛과 만료 예정 유닛만 갱신합니다.
	      아틀라스 셀을 8px 행에 비율 유지로 넣습니다. 모바일 가독성과 성능은 확인하지 않았습니다.
]]

local ContentProvider = game:GetService("ContentProvider")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local ConstData = require(Data:WaitForChild("ConstData"))
local ElementStatusVisualData = require(Data:WaitForChild("ElementStatusVisualData"))
local ElementStatusVisualUtil = require(Util:WaitForChild("ElementStatusVisualUtil"))
local HealthBarController = require(script.Parent:WaitForChild("HealthBarController"))

type StatusKind = ElementStatusVisualData.StatusKind
type StageSnapshot = ElementStatusVisualData.StageSnapshot
type View = {
	Model: Model,
	InstanceId: any,
	Connections: { RBXScriptConnection },
	Stages: StageSnapshot,
	PulseUntil: number?,
}

local KINDS: { StatusKind } = { "Fire", "Water", "Nature", "Dark" }
local EMPTY_STAGES: StageSnapshot = { Fire = 0, Water = 0, Nature = 0, Dark = 0 }
local ElementStatusVisualController = {}

local views: { [Model]: View } = {}
local dirty: { [Model]: boolean } = {}
local expiring: { [Model]: boolean } = {}
local pulsing: { [Model]: boolean } = {}
local unitsConnection: RBXScriptConnection? = nil
local addedConnection: RBXScriptConnection? = nil
local removedConnection: RBXScriptConnection? = nil
local expireAccum = 0
local started = false
local cleared = false
local fireMax = 5
local darkMax = 5

local function copyStages(stages: StageSnapshot): StageSnapshot
	return {
		Fire = stages.Fire,
		Water = stages.Water,
		Nature = stages.Nature,
		Dark = stages.Dark,
	}
end

local function readCount(model: Model, name: string): number
	local value = model:GetAttribute(name)
	if typeof(value) ~= "number" or value <= 0 then
		return 0
	end
	return value
end

local function readStages(model: Model, now: number): StageSnapshot
	local names = ElementStatusVisualData.AttributeNames
	local waterUntil = readCount(model, names.Water)
	local natureUntil = readCount(model, names.Nature)
	return ElementStatusVisualData.desiredStages(
		readCount(model, names.Fire),
		readCount(model, names.Dark),
		waterUntil > now,
		natureUntil > now,
		fireMax,
		darkMax
	)
end

local function hideRibbon(model: Model)
	local ribbon = HealthBarController.getStatusRibbon(model)
	if ribbon ~= nil then
		ElementStatusVisualUtil.applyRibbon(ribbon, EMPTY_STAGES)
		ElementStatusVisualUtil.setRibbonPulse(ribbon, false)
	end
	HealthBarController.setElementStatusActive(model, false)
end

local function untrack(model: Model)
	local view = views[model]
	if view ~= nil then
		for _, connection in view.Connections do
			connection:Disconnect()
		end
	end
	views[model] = nil
	dirty[model] = nil
	expiring[model] = nil
	pulsing[model] = nil
	hideRibbon(model)
end

local function flush(model: Model, now: number, forceRibbon: boolean?)
	local view = views[model]
	if view == nil or model.Parent == nil then
		untrack(model)
		return
	end
	local instanceId = model:GetAttribute("InstanceId")
	if view.InstanceId ~= instanceId then
		view.InstanceId = instanceId
		view.Stages = copyStages(EMPTY_STAGES)
		view.PulseUntil = nil
		hideRibbon(model)
	end
	ElementStatusVisualUtil.warnIfApproximate(math.max(fireMax, darkMax))
	local stages = readStages(model, now)
	local unchanged = view.Stages.Fire == stages.Fire
		and view.Stages.Water == stages.Water
		and view.Stages.Nature == stages.Nature
		and view.Stages.Dark == stages.Dark
	local ribbon = HealthBarController.getStatusRibbon(model)
	if ribbon == nil then
		HealthBarController.setElementStatusActive(model, ElementStatusVisualData.ribbonVisible(stages))
		dirty[model] = nil
		return
	end
	if unchanged and not forceRibbon then
		dirty[model] = nil
		return
	end
	local clock = os.clock()
	local increased = false
	for _, kind in KINDS do
		if not forceRibbon and ElementStatusVisualData.shouldDecorate(view.Stages[kind], stages[kind]) then
			increased = true
		end
	end
	if increased and view.PulseUntil == nil then
		view.PulseUntil = clock + ElementStatusVisualData.PulseSeconds
		pulsing[model] = true
	end
	ElementStatusVisualUtil.applyRibbon(ribbon, stages)
	ElementStatusVisualUtil.setRibbonPulse(ribbon, view.PulseUntil ~= nil and clock < view.PulseUntil)
	ribbon:SetAttribute("DiagInstanceId", instanceId)
	HealthBarController.setElementStatusActive(model, ElementStatusVisualData.ribbonVisible(stages))
	view.Stages = stages
	local names = ElementStatusVisualData.AttributeNames
	local timed = readCount(model, names.Water) > now or readCount(model, names.Nature) > now
	if timed then
		expiring[model] = true
	else
		expiring[model] = nil
	end
	dirty[model] = nil
end

local function track(model: Model)
	if views[model] ~= nil then
		dirty[model] = true
		return
	end
	local connections: { RBXScriptConnection } = {}
	local view: View = {
		Model = model,
		InstanceId = model:GetAttribute("InstanceId"),
		Connections = connections,
		Stages = copyStages(EMPTY_STAGES),
		PulseUntil = nil,
	}
	views[model] = view
	local function mark()
		if cleared or views[model] == nil then
			return
		end
		dirty[model] = true
	end
	for _, name in ElementStatusVisualData.AttributeNames do
		table.insert(connections, model:GetAttributeChangedSignal(name):Connect(mark))
	end
	table.insert(connections, model:GetAttributeChangedSignal("InstanceId"):Connect(mark))
	dirty[model] = true
end

local function bindFolder(units: Folder)
	if addedConnection ~= nil then
		addedConnection:Disconnect()
	end
	if removedConnection ~= nil then
		removedConnection:Disconnect()
	end
	for _, child in units:GetChildren() do
		if child:IsA("Model") then
			track(child)
		end
	end
	addedConnection = units.ChildAdded:Connect(function(child)
		if child:IsA("Model") then
			track(child)
		end
	end)
	removedConnection = units.ChildRemoved:Connect(function(child)
		if child:IsA("Model") then
			untrack(child)
		end
	end)
end

function ElementStatusVisualController.start()
	if started then
		return
	end
	started = true
	cleared = false
	local atlasUrl = ElementStatusVisualData.atlasUrl()
	if atlasUrl ~= nil then
		task.spawn(function()
			pcall(function()
				ContentProvider:PreloadAsync({ atlasUrl })
			end)
		end)
	end
	local configuredFire = ConstData.getNumber("ElementFireMaxStack")
	local configuredDark = ConstData.getNumber("ElementDarkMaxStack")
	fireMax = if configuredFire ~= nil then configuredFire else 5
	darkMax = if configuredDark ~= nil then configuredDark else 5
	ElementStatusVisualUtil.dismissPersistentParts()
	HealthBarController.setBarReadyListener(function(model: Model)
		if started and not cleared and views[model] ~= nil then
			flush(model, Workspace:GetServerTimeNow(), true)
		end
	end)
	local function watch()
		local units = Workspace:FindFirstChild("Units")
		if units ~= nil and units:IsA("Folder") then
			bindFolder(units)
		end
	end
	watch()
	unitsConnection = Workspace.ChildAdded:Connect(function(child)
		if child.Name == "Units" and child:IsA("Folder") then
			bindFolder(child)
		end
	end)
end

function ElementStatusVisualController.update(deltaTime: number)
	if not started or cleared then
		return
	end
	expireAccum += deltaTime
	local now = Workspace:GetServerTimeNow()
	if expireAccum >= ElementStatusVisualData.ExpireInterval then
		expireAccum = 0
		for model in expiring do
			dirty[model] = true
		end
	end
	local clock = os.clock()
	for model in pulsing do
		local view = views[model]
		if view == nil or view.PulseUntil == nil or clock >= view.PulseUntil then
			pulsing[model] = nil
			if view ~= nil then
				view.PulseUntil = nil
			end
			local ribbon = HealthBarController.getStatusRibbon(model)
			if ribbon ~= nil then
				ElementStatusVisualUtil.setRibbonPulse(ribbon, false)
			end
		end
	end
	local pending: { Model } = {}
	for model in dirty do
		table.insert(pending, model)
	end
	for _, model in pending do
		flush(model, now)
	end
end

function ElementStatusVisualController.clear()
	cleared = true
	for model in views do
		untrack(model)
	end
	table.clear(dirty)
	table.clear(expiring)
	table.clear(pulsing)
	expireAccum = 0
	ElementStatusVisualUtil.dismissPersistentParts()
	cleared = false
end

return ElementStatusVisualController
