--!strict
--[[
	TutorialRules
	역할: 튜토리얼 후보를 고릅니다.
	      EligibilityRule 문자열은 아래 함수로만 해석하고, 임의 코드로 실행하지 않습니다.
	      대화 우선순위와는 비교하지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local TutorialData = require(Shared:WaitForChild("TutorialData"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

export type Group = TutorialData.Group

export type RecordView = {
	Seen: boolean,
	ActionDone: boolean,
	Dismissed: boolean,
}

export type SelectContext = {
	Place: string,
	Records: { [string]: RecordView },
	-- 실제로 화면에 올라와 있는 튜토리얼. 대기 중 후보는 포함하지 않습니다.
	ActiveTutorialKey: string?,
	LobbyReady: boolean,
	StageReady: boolean,
	RelevantUiReady: boolean,
	InputUnlocked: boolean,
	HasAffordableCard: boolean,
	EnergyUpgradeReady: boolean,
	SummonEntryReady: boolean,
	GachaBusy: boolean,
	MatchAreaId: number,
	MatchStage: number,
	TowerTier: number,
	DamageReductionAvailable: boolean,
	NormalTicketCount: number,
}

local TutorialRules = {}

local function recordFor(context: SelectContext, tutorialKey: string): RecordView
	local record = context.Records[tutorialKey]
	if record == nil then
		return {
			Seen = false,
			ActionDone = false,
			Dismissed = false,
		}
	end
	return record
end

local function dependencyResolved(group: Group, context: SelectContext): boolean
	if group.ResolvedDependencyId <= 0 then
		return true
	end

	local dependency = TutorialData.getGroup(group.ResolvedDependencyId)
	if dependency == nil then
		return false
	end
	if context.ActiveTutorialKey == dependency.TutorialKey then
		return false
	end

	local record = recordFor(context, dependency.TutorialKey)
	return record.Seen == true or record.ActionDone == true
end

local function gateOpen(group: Group, context: SelectContext): boolean
	if group.PresentationGate == "LobbyReady" then
		return context.LobbyReady
	end
	if group.PresentationGate == "StageReady" then
		return context.StageReady
	end
	if group.PresentationGate == "RelevantUIReady" then
		return context.RelevantUiReady
	end
	return false
end

local function commonPass(group: Group, context: SelectContext): boolean
	if group.Place ~= "Any" and group.Place ~= context.Place then
		return false
	end
	if not gateOpen(group, context) then
		return false
	end

	local record = recordFor(context, group.TutorialKey)
	if group.OncePerPlayer and record.Seen then
		return false
	end
	if group.SuppressIfActionDone and record.ActionDone then
		return false
	end
	if not dependencyResolved(group, context) then
		return false
	end
	return true
end

local function firstAreaNotEntered(context: SelectContext): boolean
	return context.Place == "Lobby" and context.LobbyReady and not context.GachaBusy
end

local function firstBattleDeployAvailable(context: SelectContext): boolean
	return context.Place == "Game"
		and context.MatchAreaId == 1
		and context.MatchStage == 1
		and context.StageReady
		and context.InputUnlocked
		and context.HasAffordableCard
end

local function energyUpgradeAffordable(context: SelectContext): boolean
	return context.Place == "Game" and context.StageReady and context.EnergyUpgradeReady
end

local function damageReductionUnlocked(group: Group, context: SelectContext): boolean
	if not context.RelevantUiReady or context.GachaBusy then
		return false
	end
	if context.TowerTier < group.MinTowerTier then
		return false
	end
	if group.RequiredAuraType ~= "" and group.RequiredAuraType ~= Enums.AuraType.DamageReduction then
		return false
	end
	return context.DamageReductionAvailable
end

local function normalSummonTicketAvailable(group: Group, context: SelectContext): boolean
	if context.Place ~= "Lobby" or not context.LobbyReady or context.GachaBusy or not context.SummonEntryReady then
		return false
	end
	if group.RequiredItemId ~= Constants.ItemId.NormalSummonTicket then
		return false
	end
	local needed = math.max(group.RequiredItemCount, 1)
	return context.NormalTicketCount >= needed
end

local RULES: { [string]: (Group, SelectContext) -> boolean } = {
	FirstAreaNotEntered = function(_group, context)
		return firstAreaNotEntered(context)
	end,
	FirstBattleDeployAvailable = function(_group, context)
		return firstBattleDeployAvailable(context)
	end,
	EnergyUpgradeAffordable = function(_group, context)
		return energyUpgradeAffordable(context)
	end,
	DamageReductionUnlocked = function(group, context)
		return damageReductionUnlocked(group, context)
	end,
	NormalSummonTicketAvailable = function(group, context)
		return normalSummonTicketAvailable(group, context)
	end,
}

function TutorialRules.isEligible(group: Group, context: SelectContext): boolean
	if not commonPass(group, context) then
		return false
	end

	local rule = RULES[group.EligibilityRule]
	if rule == nil then
		return false
	end
	return rule(group, context)
end

function TutorialRules.select(groups: { Group }, context: SelectContext): Group?
	local best: Group? = nil
	for _, group in groups do
		if not TutorialRules.isEligible(group, context) then
			continue
		end
		if best == nil or group.Priority > best.Priority or (group.Priority == best.Priority and group.Id < best.Id) then
			best = group
		end
	end
	return best
end

function TutorialRules.recordsFromData(playerData: PlayerDataSchema.PlayerData?): { [string]: RecordView }
	local records: { [string]: RecordView } = {}
	for _, group in TutorialData.getGroups() do
		local record = PlayerDataSchema.getTutorialRecord(playerData, group.TutorialKey)
		records[group.TutorialKey] = {
			Seen = record.Seen,
			ActionDone = record.ActionDone,
			Dismissed = record.Dismissed,
		}
	end
	return records
end

return TutorialRules
