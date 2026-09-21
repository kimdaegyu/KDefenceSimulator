--!strict
--[[
	MapTilingTextureController (Client)
	역할: Game Place MatchState.AreaId 에 맞춰 GameplayCore 바닥 타일링 텍스처를 적용합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local MapTilingTextureUtil = require(Util:WaitForChild("MapTilingTextureUtil"))

local MATCH_STATE_NAME = "MatchState"
local MAP_NAME = "Map"
local GAMEPLAY_CORE_NAME = "GameplayCore"

local MapTilingTextureController = {}
local isInitialized = false
local appliedAreaId: number? = nil

local function readAreaId(matchState: Instance): number?
	local areaId = matchState:GetAttribute("AreaId")
	return if typeof(areaId) == "number" and areaId > 0 then math.floor(areaId) else nil
end

local function applyArea(areaId: number)
	if appliedAreaId == areaId then return end
	MapTilingTextureUtil.apply(areaId)
	appliedAreaId = areaId
end

local function bindMatchState(matchState: Instance)
	local function onAreaIdChanged()
		local areaId = readAreaId(matchState)
		if areaId ~= nil then applyArea(areaId) end
	end
	onAreaIdChanged()
	matchState:GetAttributeChangedSignal("AreaId"):Connect(onAreaIdChanged)
end

function MapTilingTextureController.init()
	if isInitialized then return end
	isInitialized = true
	task.spawn(function()
		local timeout = Constants.Match.MapLoadTimeoutSeconds
		local map = Workspace:FindFirstChild(MAP_NAME) or Workspace:WaitForChild(MAP_NAME, timeout)
		if map == nil then
			warn("[MapTilingTextureController] Workspace.Map 을 찾지 못했습니다.")
			return
		end
		if map:WaitForChild(GAMEPLAY_CORE_NAME, timeout) == nil then
			warn(`[MapTilingTextureController] Workspace.Map.{GAMEPLAY_CORE_NAME} 을 찾지 못했습니다.`)
			return
		end
		local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME) or ReplicatedStorage:WaitForChild(MATCH_STATE_NAME, 15)
		if matchState == nil or not matchState:IsA("Folder") then
			warn("[MapTilingTextureController] MatchState 를 찾지 못했습니다.")
			return
		end
		bindMatchState(matchState)
	end)
end

return MapTilingTextureController
