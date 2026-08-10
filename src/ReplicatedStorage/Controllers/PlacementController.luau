--!strict
--[[
	PlacementController
	역할: 유닛 배치 미리보기(고스트) 및 배치 입력 연출을 담당합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local UIController = require(Controllers:WaitForChild("UIController"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local Data = Shared:WaitForChild("Data")
local UnitData = require(Data:WaitForChild("UnitData"))

local PlacementController = {}

PlacementController.IsPlacing = false
PlacementController.PreviewModel = nil :: Model?

function PlacementController.init()
	local player = Players.LocalPlayer
	Localization.preloadAsync(player)
	PlacementController.bindInput(player)
end

function PlacementController.startPlacement(unitId: string)
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return
	end

	PlacementController.IsPlacing = true
	local player = Players.LocalPlayer
	local _cancelHint = Localization.getTextAsync(LocalizationKeys.UI.Placement.Cancel, player)
	-- TODO: 고스트 유닛 모델 생성 및 사거리 표시
end

function PlacementController.cancelPlacement()
	PlacementController.IsPlacing = false

	if PlacementController.PreviewModel then
		PlacementController.PreviewModel:Destroy()
		PlacementController.PreviewModel = nil
	end
end

function PlacementController.getPlacementPosition(player: Player): Vector3?
	if not PlacementController.IsPlacing then
		return nil
	end

	local mouse = player:GetMouse()
	local hit = mouse.Hit
	if hit then
		return hit.Position
	end

	return nil
end

function PlacementController.confirmPlacement(unitId: string, position: Vector3)
	-- TODO: RemoteEvent로 서버 PlacementManager에 배치 요청
	PlacementController.cancelPlacement()
end

function PlacementController.bindInput(player: Player)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or not PlacementController.IsPlacing then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			local position = PlacementController.getPlacementPosition(player)
			if position then
				PlacementController.confirmPlacement(UIController.SelectedUnitId, position)
			end
		elseif input.KeyCode == Enum.KeyCode.Escape then
			PlacementController.cancelPlacement()
		end
	end)
end

return PlacementController
