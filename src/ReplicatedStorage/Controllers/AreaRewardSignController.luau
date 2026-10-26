--!strict
--[[
	AreaRewardSignController (Client)
	역할: 일반 지역 마지막 스테이지의 FirstClearReward 를 획득했으면
	      Workspace.Areas.AreaN.Reward 를 이 클라이언트에서만 제거합니다.
	      그 보상이 없는 지역은 별 보상의 첫 유닛 수령 때만 제거합니다.
	      다른 유저의 표지판은 그대로입니다.
]]

local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")

local AreaData = require(Data:WaitForChild("AreaData"))
local AreaReward = require(Shared:WaitForChild("AreaReward"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local AREAS_FOLDER_NAME = "Areas"
local AREA_NAME_PATTERN = "^Area(%d+)$"
local REWARD_PART_NAME = "Reward"
local BASE_NAMES = { "AreaBase", "Base" }
local VALUE_NAME = "Value"
local WAIT_SECONDS = 15

local AreaRewardSignController = {}

local isInitialized = false

local function readValueNumber(valueObject: Instance): number?
	if valueObject:IsA("IntValue") or valueObject:IsA("NumberValue") then
		local value = valueObject.Value
		if value > 0 then
			return math.floor(value)
		end
	elseif valueObject:IsA("StringValue") then
		local parsed = tonumber(valueObject.Value)
		if parsed ~= nil and parsed > 0 then
			return math.floor(parsed)
		end
	end

	return nil
end

local function areaIdFromFolder(folder: Instance): number?
	for _, baseName in BASE_NAMES do
		local base = folder:FindFirstChild(baseName)
		if base == nil then
			continue
		end

		local valueObject = base:FindFirstChild(VALUE_NAME)
		if valueObject ~= nil then
			local fromValue = readValueNumber(valueObject)
			if fromValue ~= nil and AreaData.getArea(fromValue) ~= nil then
				return fromValue
			end
		end
	end

	local digits = string.match(folder.Name, AREA_NAME_PATTERN)
	local namedId = if digits ~= nil then tonumber(digits) else nil
	if namedId ~= nil and AreaData.getArea(namedId) ~= nil then
		return namedId
	end

	return nil
end

local function removeClaimedReward(folder: Instance, playerData: PlayerDataSchema.PlayerData?)
	if string.match(folder.Name, AREA_NAME_PATTERN) == nil or playerData == nil then
		return
	end

	local areaId = areaIdFromFolder(folder)
	if areaId == nil then
		return
	end

	local area = AreaData.getArea(areaId)
	local areaKey = PlayerDataSchema.areaKey(areaId)
	local maxStage = AreaStageData.getMaxStage(areaId)
	local finale = if maxStage > 0 then AreaStageData.getStage(areaId, maxStage) else nil
	local finaleReward = if finale ~= nil then finale.FirstClearReward else 0
	local obtained = false
	if area ~= nil and area.AreaType == "Normal" and finaleReward > 0 then
		obtained = PlayerDataSchema.IsStageCleared(playerData, areaKey, maxStage)
	else
		local rewardIndex = AreaReward.getFirstUnitReward(areaId)
		obtained = rewardIndex ~= nil and PlayerDataSchema.IsRewardClaimed(playerData, areaKey, rewardIndex)
	end
	if not obtained then
		return
	end

	local rewardPart = folder:FindFirstChild(REWARD_PART_NAME)
	if rewardPart ~= nil then
		rewardPart:Destroy()
	end
end

local hookedFolders: { [Instance]: boolean } = {}

local function watchAreaFolder(folder: Instance)
	if hookedFolders[folder] then
		return
	end
	hookedFolders[folder] = true
	folder.ChildAdded:Connect(function(child)
		if child.Name ~= REWARD_PART_NAME then
			return
		end
		removeClaimedReward(folder, PlayerDataController.get())
	end)
end

local function syncAreas(playerData: PlayerDataSchema.PlayerData?)
	local areasFolder = Workspace:FindFirstChild(AREAS_FOLDER_NAME)
	if areasFolder == nil or playerData == nil then
		return
	end

	for _, child in areasFolder:GetChildren() do
		watchAreaFolder(child)
		removeClaimedReward(child, playerData)
	end
end

function AreaRewardSignController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	PlayerDataController.onChanged(syncAreas)

	task.spawn(function()
		local areasFolder = Workspace:WaitForChild(AREAS_FOLDER_NAME, WAIT_SECONDS)
		if areasFolder == nil then
			return
		end

		syncAreas(PlayerDataController.get())
		areasFolder.ChildAdded:Connect(function(child)
			watchAreaFolder(child)
			removeClaimedReward(child, PlayerDataController.get())
		end)
	end)
end

return AreaRewardSignController
