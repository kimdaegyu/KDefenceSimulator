--!strict
--[[
	MapTilingTextureController (Client)
	역할: Game Place MatchState.AreaId 에 맞춰 Map 타일링 텍스처를 적용합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local MapTilingTextureUtil = require(Util:WaitForChild("MapTilingTextureUtil"))

local MATCH_STATE_NAME = "MatchState"
local MAP_NAME = "Map"

local MapTilingTextureController = {}

local isInitialized = false
local appliedAreaId: number? = nil

local function readAreaId(matchState: Instance): number?
	local areaId = matchState:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" or areaId <= 0 then
		return nil
	end

	return math.floor(areaId)
end

local function applyArea(areaId: number)
	if appliedAreaId == areaId then
		return
	end

	MapTilingTextureUtil.apply(areaId)
	appliedAreaId = areaId
end

local function bindMatchState(matchState: Instance)
	local function onAreaIdChanged()
		local areaId = readAreaId(matchState)
		if areaId ~= nil then
			applyArea(areaId)
		end
	end

	onAreaIdChanged()
	matchState:GetAttributeChangedSignal("AreaId"):Connect(onAreaIdChanged)
end

function MapTilingTextureController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	task.spawn(function()
		local mapTimeout = Constants.Match.MapLoadTimeoutSeconds
		local map = Workspace:FindFirstChild(MAP_NAME)
		if map == nil then
			map = Workspace:WaitForChild(MAP_NAME, mapTimeout)
		end
		if map == nil then
			warn("[MapTilingTextureController] Workspace.Map 을 찾지 못해 타일링 텍스처를 적용하지 않습니다.")
			return
		end

		map:WaitForChild("Ground", mapTimeout)
		map:WaitForChild("Environment", mapTimeout)
		map:WaitForChild("OutGround", mapTimeout)

		local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
		if matchState == nil then
			matchState = ReplicatedStorage:WaitForChild(MATCH_STATE_NAME, 15)
		end
		if matchState == nil or not matchState:IsA("Folder") then
			warn("[MapTilingTextureController] MatchState 를 찾지 못해 타일링 텍스처를 적용하지 않습니다.")
			return
		end

		bindMatchState(matchState)
	end)
end

return MapTilingTextureController
