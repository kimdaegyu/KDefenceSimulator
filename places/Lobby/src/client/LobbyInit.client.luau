--!strict
--[[
	LobbyInit (Client)
	역할: Lobby Place 클라이언트 초기화. 공통 TimeUtil로 현재 시간을 조회합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local Controllers = ReplicatedStorage:WaitForChild("Controllers")
require(Controllers:WaitForChild("VersionLabelController")).init()
require(Controllers:WaitForChild("GuiController")).init()
require(Controllers:WaitForChild("OperationConfigController")).init({
	Place = "Lobby",
})
require(Controllers:WaitForChild("ServerUpdateController")).init()
require(Controllers:WaitForChild("AdminUIController")).init({
	Place = "Lobby",
})
require(Controllers:WaitForChild("PlayerDataController")).init()
require(Controllers:WaitForChild("LobbyArrivalController")).init()
require(Controllers:WaitForChild("SettingsController")).init()
require(Controllers:WaitForChild("SettingsUIController")).init()
require(Controllers:WaitForChild("FreeOrbController")).init()
require(Controllers:WaitForChild("PlayerDataDebugController")).init()
require(Controllers:WaitForChild("StudioCheatUIController")).init()
if game:GetService("RunService"):IsStudio() then
	require(Controllers:WaitForChild("UILocalizationAuditController")).init()
end
require(Controllers:WaitForChild("AreaEntryUIController")).init()
require(Controllers:WaitForChild("ElementDungeonEntryUIController")).init()
require(Controllers:WaitForChild("RaidPartyUIController")).init()
require(Controllers:WaitForChild("GachaSummonUIController")).init()
require(Controllers:WaitForChild("AreaPadController")).init()
require(Controllers:WaitForChild("AreaRewardSignController")).init()
require(Controllers:WaitForChild("AreaNameSignController")).init()
require(Controllers:WaitForChild("ElementDungeonStageSignController")).init()
require(Controllers:WaitForChild("AreaEntrancePadController")).init()
require(Controllers:WaitForChild("MainDeckUIController")).init()
require(Controllers:WaitForChild("DeckNoticeController")).init()
require(Controllers:WaitForChild("LobbySprintController")).init()
require(Controllers:WaitForChild("LeftMenuUIController")).init()
require(Controllers:WaitForChild("TitlePopupController")).init()
require(Controllers:WaitForChild("TitleOverheadController")).init()
require(Controllers:WaitForChild("FirstGachaPointerController")).init()
local function initOptionalPassController(name: string)
	local ok, err = pcall(function()
		local module = Controllers:WaitForChild(name, 10)
		assert(module ~= nil, `Missing {name}`)
		require(module).init()
	end)
	if not ok then
		warn(`[Lobby] {name} 초기화 실패; 접속 초기화 계속: {err}`)
	end
end
initOptionalPassController("SeasonPassUIController")
require(Controllers:WaitForChild("CurrencyShopUIController")).init()
initOptionalPassController("PassRewardPopupController")
require(Controllers:WaitForChild("LobbyHudController")).init()
require(Controllers:WaitForChild("LobbyPlayerDirectoryController")).init()
require(Controllers:WaitForChild("LobbyPlayerListUIController")).init()
require(Controllers:WaitForChild("LobbyCharacterHoverController")).init()
require(Controllers:WaitForChild("DialoguePresenterController")).init({
	Place = "Lobby",
})
require(Controllers:WaitForChild("LobbyArrowController")).init()
require(Controllers:WaitForChild("RewardFlyController")).init()
require(Controllers:WaitForChild("TowerTierHudController")).init()
require(Controllers:WaitForChild("NotificationUIController")).init()
require(Controllers:WaitForChild("UnitDeckScreenController")).init()
require(Controllers:WaitForChild("ElementInfoPopupController")).init()
require(Controllers:WaitForChild("AuraUIController")).init()
require(Controllers:WaitForChild("AuraGuiUIController")).init()
require(Controllers:WaitForChild("AuraEffectController")).init()
do
	local soundOk, soundErr = pcall(function()
		require(Controllers:WaitForChild("SoundManager")).init({
			Place = "Lobby",
		})
	end)
	if not soundOk then
		warn(`[Lobby] SoundManager init failed: {soundErr}`)
	end
end

require(Controllers:WaitForChild("LoadingSessionController")).beginLobby()

local currentTime = TimeUtil.getCurrentTimeKst()
print(`[Lobby]^_^ Client loaded at {currentTime.iso} (unix: {currentTime.unix})`)
