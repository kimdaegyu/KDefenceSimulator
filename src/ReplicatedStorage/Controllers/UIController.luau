--!strict
--[[
	UIController
	역할: HUD, 유닛 선택 UI 등 클라이언트 화면 연출을 담당합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local Data = Shared:WaitForChild("Data")
local UnitData = require(Data:WaitForChild("UnitData"))

local UIController = {}

-- Basic (UnitDataSheet.Id = 101)
UIController.SelectedUnitId = 101

function UIController.init()
	local player = Players.LocalPlayer
	local _playerGui = player:WaitForChild("PlayerGui")

	Localization.preloadAsync(player)
	UIController.bindUnitButtons(player)
end

function UIController.setSelectedUnit(unitId: number)
	if UnitData.getUnit(unitId) == nil then
		warn(`[UIController] Invalid unit id: {unitId}`)
		return
	end

	UIController.SelectedUnitId = unitId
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

function UIController.bindUnitButtons(player: Player)
	for _, unitId in UnitData.getAllUnitIds() do
		local _displayName = UnitData.getLocalizedName(unitId, player)
		-- TODO: ScreenGui 버튼 라벨 설정 및 setSelectedUnit 연결
	end
end

return UIController
