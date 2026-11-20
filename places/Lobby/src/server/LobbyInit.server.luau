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
local EnvironmentConfig = require(Shared:WaitForChild("EnvironmentConfig"))

EnvironmentConfig.logServerIdentity()

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local FreeOrbService = require(Services:WaitForChild("FreeOrbService"))
local AreaTeleportService = require(Services:WaitForChild("AreaTeleportService"))
local AuraAttributeService = require(Services:WaitForChild("AuraAttributeService"))
local AuraService = require(Services:WaitForChild("AuraService"))
local StudioCheatService = require(Services:WaitForChild("StudioCheatService"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))

local DeckService = require(Services:WaitForChild("DeckService"))
local GachaService = require(Services:WaitForChild("GachaService"))

PlayerDataService.setApplyDefaultAuraOnLoad(true)
-- 레이드 보상 수령 기한은 로비 접속 순간 기준입니다. 첫 유저 PlayerAdded 보다 먼저 등록합니다.
require(Services:WaitForChild("RaidSettlementService")).init("Lobby")
-- 로드 직후 종료 패스 정산이 빠지지 않도록 PlayerDataService 보다 먼저 콜백을 등록합니다.
local passOk, passError = pcall(function()
	local module = Services:WaitForChild("PassService", 10)
	assert(module ~= nil, "PassService missing")
	require(module).init()
end)
if not passOk then
	warn(`[Lobby] 패스 초기화 실패; 접속 초기화 계속: {passError}`)
end
-- 데이터 로드 콜백이 첫 유저보다 먼저 등록되어야 스폰이 빠지지 않습니다.
require(Services:WaitForChild("LobbySpawnService")).init()
require(Services:WaitForChild("PlayerMoveSpeedService")).init()
require(Services:WaitForChild("AdminService")).init()
PlayerDataService.init()
OperationConfigService.init("Lobby")
require(Services:WaitForChild("TitleService")).init()
require(Services:WaitForChild("DialogueCueService")).init("Lobby")
-- 상품 처리기를 먼저 등록한 뒤 ProcessReceipt 를 지정합니다.
require(Services:WaitForChild("ShopService")).init()
require(Services:WaitForChild("ReceiptService")).init()
require(Services:WaitForChild("SettingsService")).init()
require(Services:WaitForChild("SweepService")).init()
StudioCheatService.init()
DeckService.init()
GachaService.init()
-- Lobby 에는 버프 대상 유닛이 없어 AuraService 대신 Attribute 동기화만 켭니다.
AuraAttributeService.init()
AuraService.initRequestHandling()
-- 같은 서버 접속자 공개 정보(유저리스트·프로필)입니다. Lobby 에서만 켭니다.
require(Services:WaitForChild("LobbyPlayerDirectoryService")).init()
FreeOrbService.init()
AreaTeleportService.init()
-- 레이드 파티 모집·대기실·초대·출발. AreaTeleportService 개인 입장 차단을 여기서 등록합니다.
require(Services:WaitForChild("RaidPartyService")).init()
require(Services:WaitForChild("ServerUpdateService")).init("Lobby")
require(Services:WaitForChild("RewardFlyService")).init()
require(Services:WaitForChild("RewardRevealService")).init()
require(Services:WaitForChild("TowerTierNoticeService")).init()
require(Services:WaitForChild("NotificationService")).init()
-- Studio 로비 전용. 플레이어 데이터·파티는 건드리지 않고, 유저리스트에는 더미 행만 올립니다.
require(Services:WaitForChild("LobbyLoadTestService")).init("Lobby")

local currentTime = TimeUtil.getCurrentTimeKst()
print(`[Lobby]^_^ Server started at {currentTime.iso} (unix: {currentTime.unix})`)
