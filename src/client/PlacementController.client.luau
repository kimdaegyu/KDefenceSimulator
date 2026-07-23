--!strict
--[[
	PlacementController (Client)
	역할: 마우스/터치 입력으로 타워 배치 미리보기(고스트)를 표시하고,
	      배치 확정 시 서버에 요청을 전송합니다. UIController의 선택 타워를 참조합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local TowerData = require(Shared:WaitForChild("TowerData"))

local player = Players.LocalPlayer
local mouse = player:GetMouse()

local PlacementController = {}

PlacementController.IsPlacing = false
PlacementController.PreviewModel = nil :: Model?

function PlacementController.startPlacement(towerId: string)
	local stats = TowerData.getTower(towerId)
	if stats == nil then
		return
	end

	PlacementController.IsPlacing = true
	-- TODO: 고스트 타워 모델 생성 및 사거리 표시
	local cancelHint = Localization.getTextAsync(LocalizationKeys.UI.Placement.Cancel, player)
	-- TODO: cancelHint를 배치 안내 UI에 표시
end

function PlacementController.cancelPlacement()
	PlacementController.IsPlacing = false

	if PlacementController.PreviewModel then
		PlacementController.PreviewModel:Destroy()
		PlacementController.PreviewModel = nil
	end
end

function PlacementController.getPlacementPosition(): Vector3?
	if not PlacementController.IsPlacing then
		return nil
	end

	local hit = mouse.Hit
	if hit then
		return hit.Position
	end

	return nil
end

function PlacementController.confirmPlacement(towerId: string, position: Vector3)
	-- TODO: RemoteEvent로 서버 TowerManager에 배치 요청
	PlacementController.cancelPlacement()
end

function PlacementController.bindInput()
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or not PlacementController.IsPlacing then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			local position = PlacementController.getPlacementPosition()
			if position then
				-- TODO: UIController.SelectedTowerId 참조
				PlacementController.confirmPlacement("Basic", position)
			end
		elseif input.KeyCode == Enum.KeyCode.Escape then
			PlacementController.cancelPlacement()
		end
	end)
end

function PlacementController.init()
	Localization.preloadAsync(player)
	PlacementController.bindInput()
end

PlacementController.init()
