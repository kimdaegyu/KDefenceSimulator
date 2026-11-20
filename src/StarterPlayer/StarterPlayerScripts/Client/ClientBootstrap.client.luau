--!strict
--[[
	ClientBootstrap (Client)
	역할: ReplicatedStorage.Controllers 모듈을 초기화합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")

task.spawn(function()
	require(Controllers:WaitForChild("ProjectileVisualController")).init()
end)
require(Controllers:WaitForChild("VersionLabelController")).init()
require(Controllers:WaitForChild("LoadingSessionController")).beginGame()
require(Controllers:WaitForChild("UnitMotionController")).init()
require(Controllers:WaitForChild("UnitVisualController")).init()
require(Shared:WaitForChild("Util"):WaitForChild("StatUtil")).init()

require(Controllers:WaitForChild("PlayerDataController")).init()
require(Controllers:WaitForChild("AdminUIController")).init({
	Place = "Game",
})
require(Controllers:WaitForChild("OperationConfigController")).init({
	Place = "Game",
})
require(Controllers:WaitForChild("ServerUpdateController")).init()
require(Controllers:WaitForChild("SettingsController")).init()
local settingsUi = require(Controllers:WaitForChild("SettingsUIController"))
settingsUi.init()
settingsUi.setLeaveEnabled(true)
require(Controllers:WaitForChild("FreeOrbController")).init()
require(Controllers:WaitForChild("PlayerDataDebugController")).init()
require(Controllers:WaitForChild("StudioCheatUIController")).init()
if game:GetService("RunService"):IsStudio() then
	require(Controllers:WaitForChild("UILocalizationAuditController")).init()
end
require(Controllers:WaitForChild("MainDeckUIController")).init()
require(Controllers:WaitForChild("DeckNoticeController")).init()
require(Controllers:WaitForChild("LeftMenuUIController")).init()
require(Controllers:WaitForChild("TitlePopupController")).init()
require(Controllers:WaitForChild("AuraUIController")).init()
require(Controllers:WaitForChild("AuraSwitchUIController")).init()
require(Controllers:WaitForChild("PlayerCharacterController")).init()
require(Controllers:WaitForChild("AuraEffectController")).init()
require(Controllers:WaitForChild("CameraController")).init()
require(Controllers:WaitForChild("RaidFocusNoticeController")).init()
require(Controllers:WaitForChild("RaidFocusArrowController")).init()
require(Controllers:WaitForChild("RaidBossHudController")).init()
require(Controllers:WaitForChild("DialoguePresenterController")).init({
	Place = "Game",
})
require(Controllers:WaitForChild("UIController")).init()
require(Controllers:WaitForChild("FirstSummonPointerController")).init()
require(Controllers:WaitForChild("BottomHudScaleController")).init()
require(Controllers:WaitForChild("HudDeckUIController")).init()
require(Controllers:WaitForChild("PlacementController")).init()
require(Controllers:WaitForChild("KeyboardGuideController")).init()
require(Controllers:WaitForChild("AnimationController")).init()
require(Controllers:WaitForChild("HealthBarController")).init()
require(Controllers:WaitForChild("AuraIndicatorController")).init()
do
	local soundOk, soundErr = pcall(function()
		require(Controllers:WaitForChild("SoundManager")).init({
			Place = "Game",
		})
	end)
	if not soundOk then
		warn(`[ClientBootstrap] SoundManager init failed: {soundErr}`)
	end
end
require(Controllers:WaitForChild("VFXController")).init()
require(Controllers:WaitForChild("DamageTextController")).init()
require(Controllers:WaitForChild("MapTilingTextureController")).init()
require(Controllers:WaitForChild("LoadingSessionController")).markClientSystemsReady()
-- GroundFogController 코드는 보존하되, Game Place에서는 실행하지 않습니다.
