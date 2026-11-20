--!strict
--[[
	ElementDungeonStageSignController (Client)
	역할: Workspace.Areas.Area1001~Area1005.Element.SurfaceGui.Frame.StageLabel 에
	      이번 주 해당 속성 던전의 최고 클리어 스테이지를 언어별 문구로 표시합니다.
	      스테이지 1을 포함해 아직 클리어한 단계가 없으면 0입니다.
	      문구는 이 클라이언트에만 있고, 다른 플레이어의 입구는 바꾸지 않습니다.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")

local ElementDungeonProgress = require(Shared:WaitForChild("ElementDungeonProgress"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local AREAS_FOLDER_NAME = "Areas"
local ELEMENT_NAME = "Element"
local SURFACE_GUI_NAME = "SurfaceGui"
local FRAME_NAME = "Frame"
local STAGE_LABEL_NAME = "StageLabel"
local WAIT_SECONDS = 15
local STAGE_KEY = LocalizationKeys.UI.ElementDungeon.ClearedStage

type BoundLabel = {
	areaId: number,
	label: TextLabel,
}

local ElementDungeonStageSignController = {}

local isInitialized = false
local boundLabels: { BoundLabel } = {}
local boundSet: { [TextLabel]: boolean } = {}
local watchedElements: { [Instance]: boolean } = {}
local resetThread: thread? = nil

local function areaIdFromFolderName(name: string): number?
	local digits = string.match(name, "^Area(%d+)$")
	local areaId = if digits ~= nil then tonumber(digits) else nil
	if areaId ~= nil and ElementDungeonProgress.isGuideArea(areaId) then
		return areaId
	end
	return nil
end

local function findStageLabel(element: Instance): TextLabel?
	local surface = element:FindFirstChild(SURFACE_GUI_NAME, true)
	if surface == nil then
		return nil
	end
	local frame = surface:FindFirstChild(FRAME_NAME)
	if frame == nil then
		return nil
	end
	local label = frame:FindFirstChild(STAGE_LABEL_NAME)
	if label ~= nil and label:IsA("TextLabel") then
		return label
	end
	return nil
end

local function applyLabel(entry: BoundLabel)
	local player = Players.LocalPlayer
	local stage = ElementDungeonProgress.getClearedStage(
		PlayerDataController.get(),
		entry.areaId,
		TimeUtil.getCurrentUnixTime()
	)
	entry.label.AutoLocalize = false
	local phrase = Localization.getTextAsync(STAGE_KEY, player)
	entry.label.Text = `{phrase} {stage}`
end

local function syncLabels()
	for _, entry in boundLabels do
		if entry.label.Parent ~= nil then
			applyLabel(entry)
		end
	end
end

local function bindLabel(areaId: number, label: TextLabel)
	if boundSet[label] then
		return
	end
	boundSet[label] = true
	local entry: BoundLabel = { areaId = areaId, label = label }
	table.insert(boundLabels, entry)
	applyLabel(entry)
end

local function watchElement(areaId: number, element: Instance)
	if watchedElements[element] then
		local existing = findStageLabel(element)
		if existing ~= nil then
			bindLabel(areaId, existing)
		end
		return
	end
	watchedElements[element] = true
	local function tryBind()
		local label = findStageLabel(element)
		if label ~= nil then
			bindLabel(areaId, label)
		end
	end
	tryBind()
	element.DescendantAdded:Connect(function(descendant)
		if descendant.Name == STAGE_LABEL_NAME or descendant.Name == SURFACE_GUI_NAME or descendant.Name == FRAME_NAME then
			tryBind()
		end
	end)
end

local function watchAreaFolder(folder: Instance)
	local areaId = areaIdFromFolderName(folder.Name)
	if areaId == nil then
		return
	end
	local element = folder:FindFirstChild(ELEMENT_NAME)
	if element ~= nil then
		watchElement(areaId, element)
	end
	if folder:GetAttribute("ElementSignWatch") == true then
		return
	end
	folder:SetAttribute("ElementSignWatch", true)
	folder.ChildAdded:Connect(function(child)
		if child.Name == ELEMENT_NAME then
			watchElement(areaId, child)
		end
	end)
end

local function scheduleWeekReset()
	if resetThread ~= nil then
		task.cancel(resetThread)
		resetThread = nil
	end
	local now = TimeUtil.getCurrentUnixTime()
	local waitSeconds = math.max(1, TimeUtil.getNextUtcWeekResetUnix(now) - now + 1)
	resetThread = task.delay(waitSeconds, function()
		resetThread = nil
		syncLabels()
		scheduleWeekReset()
	end)
end

function ElementDungeonStageSignController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	PlayerDataController.onChanged(function()
		syncLabels()
	end)
	Localization.onChanged(syncLabels)
	scheduleWeekReset()

	task.spawn(function()
		local areasFolder = Workspace:WaitForChild(AREAS_FOLDER_NAME, WAIT_SECONDS)
		if areasFolder == nil then
			return
		end
		for _, child in areasFolder:GetChildren() do
			watchAreaFolder(child)
		end
		areasFolder.ChildAdded:Connect(watchAreaFolder)
	end)
end

return ElementDungeonStageSignController
