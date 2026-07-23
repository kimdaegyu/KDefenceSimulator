--!strict
--[[
	UIController (Client)
	역할: 게임 HUD(골드, 웨이브, HP), 타워 선택 UI, 웨이브 시작 버튼 등
	      클라이언트 화면 요소를 초기화하고 갱신합니다.
	      모든 표시 텍스트는 LocalizationTable 키(LocalizationKeys)로 조회합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local TowerData = require(Shared:WaitForChild("TowerData"))

local player = Players.LocalPlayer
local _playerGui = player:WaitForChild("PlayerGui") -- TODO: HUD ScreenGui 참조

local UIController = {}

UIController.SelectedTowerId = "Basic"

function UIController.setSelectedTower(towerId: string)
	if TowerData.getTower(towerId) == nil then
		warn(`[UIController] Invalid tower id: {towerId}`)
		return
	end

	UIController.SelectedTowerId = towerId
	-- TODO: TowerData.getLocalizedName(towerId, player) 로 선택 UI 라벨 갱신
end

function UIController.updateGold(amount: number)
	local label = Localization.getTextAsync(LocalizationKeys.UI.HUD.Gold, player)
	-- TODO: HUD 골드 텍스트를 `{label}: {amount}` 형태로 갱신
end

function UIController.updateWave(waveNumber: number)
	local label = Localization.getTextAsync(LocalizationKeys.UI.HUD.Wave, player)
	-- TODO: HUD 웨이브 텍스트를 `{label}: {waveNumber}` 형태로 갱신
end

function UIController.bindTowerButtons()
	for _, towerId in TowerData.getAllTowerIds() do
		local displayName = TowerData.getLocalizedName(towerId, player)
		-- TODO: ScreenGui 버튼 라벨을 displayName으로 설정하고 setSelectedTower 연결
	end
end

function UIController.init()
	Localization.preloadAsync(player)
	-- TODO: ScreenGui 생성 또는 기존 GUI 참조
	UIController.bindTowerButtons()
end

UIController.init()
