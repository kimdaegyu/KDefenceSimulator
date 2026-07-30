--!strict
--[[
	UIController
	역할: HUD, 타워 선택 UI 등 클라이언트 화면 연출을 담당합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local TowerData = require(Shared:WaitForChild("TowerData"))

local UIController = {}

UIController.SelectedTowerId = "Basic"

function UIController.init()
	local player = Players.LocalPlayer
	local _playerGui = player:WaitForChild("PlayerGui")

	Localization.preloadAsync(player)
	UIController.bindTowerButtons(player)
end

function UIController.setSelectedTower(towerId: string)
	if TowerData.getTower(towerId) == nil then
		warn(`[UIController] Invalid tower id: {towerId}`)
		return
	end

	UIController.SelectedTowerId = towerId
end

function UIController.updateGold(amount: number)
	local player = Players.LocalPlayer
	local label = Localization.getTextAsync(LocalizationKeys.UI.HUD.Gold, player)
	-- TODO: HUD 골드 텍스트를 `{label}: {amount}` 형태로 갱신
end

function UIController.updateWave(waveNumber: number)
	local player = Players.LocalPlayer
	local label = Localization.getTextAsync(LocalizationKeys.UI.HUD.Wave, player)
	-- TODO: HUD 웨이브 텍스트를 `{label}: {waveNumber}` 형태로 갱신
end

function UIController.bindTowerButtons(player: Player)
	for _, towerId in TowerData.getAllTowerIds() do
		local _displayName = TowerData.getLocalizedName(towerId, player)
		-- TODO: ScreenGui 버튼 라벨 설정 및 setSelectedTower 연결
	end
end

return UIController
