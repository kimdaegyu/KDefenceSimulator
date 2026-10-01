--!strict
--[[
	ClientBootstrap (Client)
	역할: ReplicatedStorage.Controllers 모듈을 초기화합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")

require(Shared:WaitForChild("Util"):WaitForChild("StatUtil")).init()

require(Controllers:WaitForChild("PlayerDataController")).init()
require(Controllers:WaitForChild("FreeOrbController")).init()
require(Controllers:WaitForChild("PlayerDataDebugController")).init()
require(Controllers:WaitForChild("StudioCheatUIController")).init()
require(Controllers:WaitForChild("MainDeckUIController")).init()
require(Controllers:WaitForChild("LeftMenuUIController")).init()
require(Controllers:WaitForChild("AuraUIController")).init()
require(Controllers:WaitForChild("AuraSwitchUIController")).init()
require(Controllers:WaitForChild("PlayerCharacterController")).init()
require(Controllers:WaitForChild("AuraEffectController")).init()
require(Controllers:WaitForChild("CameraController")).init()
require(Controllers:WaitForChild("UIController")).init()
require(Controllers:WaitForChild("BottomHudScaleController")).init()
require(Controllers:WaitForChild("HudDeckUIController")).init()
require(Controllers:WaitForChild("PlacementController")).init()
require(Controllers:WaitForChild("AnimationController")).init()
require(Controllers:WaitForChild("HealthBarController")).init()
require(Controllers:WaitForChild("AuraIndicatorController")).init()
require(Controllers:WaitForChild("SoundManager")).init()
require(Controllers:WaitForChild("VFXController")).init()
require(Controllers:WaitForChild("ProjectileVisualController")).init()
require(Controllers:WaitForChild("MapTilingTextureController")).init()
-- GroundFogController 코드는 보존하되, Game Place에서는 실행하지 않습니다.
