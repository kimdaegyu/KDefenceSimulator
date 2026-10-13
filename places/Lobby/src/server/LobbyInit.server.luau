--!strict
--[[
	LobbyInit (Server)
	역할: Lobby Place 서버 초기화. 공통 TimeUtil로 현재 시간을 조회합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local FreeOrbService = require(Services:WaitForChild("FreeOrbService"))
local AreaTeleportService = require(Services:WaitForChild("AreaTeleportService"))
local AuraAttributeService = require(Services:WaitForChild("AuraAttributeService"))
local AuraService = require(Services:WaitForChild("AuraService"))
local StudioCheatService = require(Services:WaitForChild("StudioCheatService"))

local DeckService = require(Services:WaitForChild("DeckService"))
local GachaService = require(Services:WaitForChild("GachaService"))

PlayerDataService.setApplyDefaultAuraOnLoad(true)
PlayerDataService.init()
require(Services:WaitForChild("SettingsService")).init()
StudioCheatService.init()
DeckService.init()
GachaService.init()
-- Lobby 에는 버프 대상 유닛이 없어 AuraService 대신 Attribute 동기화만 켭니다.
AuraAttributeService.init()
AuraService.initRequestHandling()
FreeOrbService.init()
AreaTeleportService.init()

local currentTime = TimeUtil.getCurrentTimeKst()
print(`[Lobby]^_^ Server started at {currentTime.iso} (unix: {currentTime.unix})`)
