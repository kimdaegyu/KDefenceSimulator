--!strict
--[[
	DialogueRules
	역할: 저장된 진행도와 이번 플레이의 신호로 재생할 대화 그룹을 고릅니다.
	      로비 지역 완료는 진행 체크포인트만으로 재생하지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local AreaLiberation = require(Shared:WaitForChild("AreaLiberation"))
local DialogueData = require(Shared:WaitForChild("DialogueData"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

export type Group = DialogueData.Group

export type PlaceName = "Lobby" | "Game"
export type TimingName = "PlaceEntered" | "StageCleared"
export type GateName = "LobbyReady" | "StageReady" | "RewardPresented"

export type PlayContext = {
	Place: PlaceName,
	Timing: TimingName,
	Gate: GateName,
	TriggerAreaId: number,
	TriggerStageId: number,
	CheckpointAreaId: number,
	CheckpointStageId: number,
	Seen: { [number]: boolean },
	PendingLobbyAreaId: number?,
	AreaHasAnyClear: boolean,
	IsFirstClear: boolean,
	IsNormalArea: boolean,
}

local DialogueRules = {}

-- 일반 모드에서 가장 멀리 클리어한 지역과 그 안의 마지막 스테이지. 없으면 0, 0.
function DialogueRules.getCheckpoint(playerData: PlayerDataSchema.PlayerData?): (number, number)
	local bestArea = 0
	local bestStage = 0
	for _, areaId in AreaData.getAreaIdsByType(Enums.AreaType.Normal) do
		if not AreaLiberation.isLobbySignArea(areaId) then
			continue
		end
		local maxStage = AreaStageData.getMaxStage(areaId)
		for stage = maxStage, 1, -1 do
			if PlayerDataSchema.IsStageCleared(playerData, PlayerDataSchema.areaKey(areaId), stage) then
				if areaId > bestArea or (areaId == bestArea and stage > bestStage) then
					bestArea = areaId
					bestStage = stage
				end
				break
			end
		end
	end
	return bestArea, bestStage
end

function DialogueRules.areaHasClear(playerData: PlayerDataSchema.PlayerData?, areaId: number): boolean
	local maxStage = AreaStageData.getMaxStage(areaId)
	for stage = 1, maxStage do
		if PlayerDataSchema.IsStageCleared(playerData, PlayerDataSchema.areaKey(areaId), stage) then
			return true
		end
	end
	return false
end

local function seenBlocks(group: Group, seen: { [number]: boolean }): boolean
	if seen[group.Id] ~= true then
		return false
	end
	return group.OncePerPlayer or not group.ReplayOnReconnect
end

function DialogueRules.select(groups: { Group }, context: PlayContext): Group?
	if context.Place == "Game" and not context.IsNormalArea then
		return nil
	end

	local best: Group? = nil
	for _, group in groups do
		if group.Place ~= context.Place or group.TriggerTiming ~= context.Timing or group.PresentationGate ~= context.Gate then
			continue
		end
		if group.TriggerAreaId ~= context.TriggerAreaId or group.TriggerStageId ~= context.TriggerStageId then
			continue
		end
		if group.LastClearedAreaId ~= context.CheckpointAreaId or group.LastClearedStageId ~= context.CheckpointStageId then
			continue
		end
		if seenBlocks(group, context.Seen) then
			continue
		end
		if context.Place == "Lobby" and group.TriggerAreaId > 0 and context.PendingLobbyAreaId ~= group.TriggerAreaId then
			continue
		end
		if context.Place == "Game" and context.Timing == "PlaceEntered" and context.AreaHasAnyClear then
			continue
		end
		if context.Place == "Game" and context.Timing == "StageCleared" and not context.IsFirstClear then
			continue
		end
		if best == nil or group.Priority > best.Priority or (group.Priority == best.Priority and group.Id > best.Id) then
			best = group
		end
	end
	return best
end

return DialogueRules
