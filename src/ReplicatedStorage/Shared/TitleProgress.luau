--!strict
--[[
	TitleProgress
	역할: 스테이지 첫 클리어로 타이틀과 연결된 보상을 한 번만 지급합니다.
	      결과 속성·팝업·머리 위 표시가 같은 보유 기록을 읽습니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local AchievementData = require(Data:WaitForChild("AchievementData"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local ItemData = require(Data:WaitForChild("ItemData"))
local RewardData = require(Data:WaitForChild("RewardData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local RewardRevealLedger = require(Shared:WaitForChild("RewardRevealLedger"))
local TitleRules = require(Shared:WaitForChild("TitleRules"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

export type PlayerData = PlayerDataSchema.PlayerData
export type GrantLine = TitleRules.GrantLine
export type TitleRecord = TitleRules.TitleRecord

local TitleProgress = {}

function TitleProgress.read(data: PlayerData): TitleRecord
	return {
		ClearIds = data.Achievements.ClearIds,
		RewardGranted = data.Achievements.RewardGranted,
		Unseen = data.Achievements.Unseen,
		Pending = data.Achievements.Pending,
		BadgeGranted = data.Achievements.BadgeGranted or {},
		EquippedTitle = data.Account.EquippedTitle,
	}
end

function TitleProgress.commit(data: PlayerData, record: TitleRecord)
	data.Account.EquippedTitle = record.EquippedTitle
end

function TitleProgress.owns(data: PlayerData, titleId: number): boolean
	return TitleRules.owns(TitleProgress.read(data), titleId)
end

function TitleProgress.unseenCount(data: PlayerData): number
	return TitleRules.unseenCount(TitleProgress.read(data))
end

function TitleProgress.rewardGranted(data: PlayerData, titleId: number): boolean
	return TitleRules.rewardGranted(TitleProgress.read(data), titleId)
end

function TitleProgress.catalogHas(titleId: number): boolean
	return AchievementData.getAchievement(titleId) ~= nil
end

function TitleProgress.badgesToAward(data: PlayerData): { TitleRules.BadgeLink }
	local links = {}
	for _, titleId in AchievementData.getAllAchievementIds() do
		local achievement = AchievementData.getAchievement(titleId)
		if achievement ~= nil and achievement.RobloxBadgeId > 0 then
			table.insert(links, {
				TitleId = titleId,
				BadgeId = achievement.RobloxBadgeId,
			})
		end
	end
	return TitleRules.badgesToAward(TitleProgress.read(data), links)
end

local function catalogRows(): { TitleRules.CatalogRow }
	local rows = {}
	for _, titleId in AchievementData.getAllAchievementIds() do
		local achievement = AchievementData.getAchievement(titleId)
		if achievement ~= nil then
			table.insert(rows, {
				Id = titleId,
				TitleKey = achievement.TitleKey,
				Stage = achievement.Stage,
				RewardId = achievement.RewardId,
			})
		end
	end
	return rows
end

local function grantReward(data: PlayerData, titleId: number, rewardId: number): { GrantLine }?
	if not RewardGrantUtil.canGrant(rewardId) then
		warn(`[TitleProgress] 타이틀 Id {titleId} RewardId {rewardId} 를 지급할 수 없습니다.`)
		return nil
	end

	local entries = {}
	RewardGrantUtil.grantWithResult(data, rewardId, 1, `Title:{titleId}`, entries)
	if #entries == 0 then
		warn(`[TitleProgress] 타이틀 Id {titleId} RewardId {rewardId} 지급량이 0이라 획득으로 기록하지 않습니다.`)
		return nil
	end
	RewardRevealLedger.appendGrants(data, entries)

	local lines: { GrantLine } = {}
	for _, entry in entries do
		table.insert(lines, {
			TitleId = titleId,
			RewardId = rewardId,
			Kind = entry.Kind,
			Id = entry.Id,
			Amount = entry.Amount,
		})
	end
	return lines
end

--[[
	방금 클리어가 확정된 AreaStageDataSheet.Id 에 연결된 타이틀만 처리합니다.
	호출 전에 승패와 모드를 가려 올바른 시트 Id 를 넘기세요.
]]
-- 스테이지 별이 생기기 전에 호출해야 이번 클리어가 최초인지 알 수 있습니다.
-- 이미 클리어한 스테이지는 지급이 끝나지 않은 Pending 만 다시 시도합니다.
function TitleProgress.shouldGrantForClear(data: PlayerData, areaId: number, stage: number, stageSheetId: number): boolean
	local areaKey = PlayerDataSchema.areaKey(areaId)
	if not PlayerDataSchema.IsStageCleared(data, areaKey, stage) then
		return true
	end
	return TitleRules.hasPendingForStage(TitleProgress.read(data), stageSheetId, catalogRows())
end

-- 별은 있는데 타이틀 지급이 끝나지 않은 레이드 스테이지 시트 Id 입니다. 데이터를 바꾸지 않습니다.
function TitleProgress.missedRaidStageIds(data: PlayerData): { number }
	local stageIds: { number } = {}
	for _, row in catalogRows() do
		local entry = AreaStageData.getById(row.Stage)
		if entry == nil then
			continue
		end
		local area = AreaData.getArea(entry.AreaId)
		if area == nil or area.AreaType ~= Enums.AreaType.Raid then
			continue
		end
		if not PlayerDataSchema.IsStageCleared(data, PlayerDataSchema.areaKey(entry.AreaId), entry.StageId) then
			continue
		end
		if TitleProgress.owns(data, row.Id) and TitleProgress.rewardGranted(data, row.Id) then
			continue
		end
		table.insert(stageIds, entry.Id)
	end
	return stageIds
end

-- 예전 레이드 정산이 타이틀을 건너뛴 클리어를 메웁니다. 이미 별이 있어도 지급합니다.
function TitleProgress.grantMissedRaidClears(data: PlayerData): boolean
	local stageIds = TitleProgress.missedRaidStageIds(data)
	if #stageIds == 0 then
		return false
	end
	for _, stageSheetId in stageIds do
		TitleProgress.grantForClearedStage(data, stageSheetId)
	end
	return true
end

function TitleProgress.grantForClearedStage(data: PlayerData, stageSheetId: number): { GrantLine }
	local record = TitleProgress.read(data)
	local rows = catalogRows()
	local now = math.floor(TimeUtil.getCurrentUnixTime())
	return TitleRules.applyStageClear(record, stageSheetId, now, rows, function(stageId: number): boolean
		if AreaStageData.getById(stageId) == nil then
			for _, row in rows do
				if row.Stage == stageId then
					warn(
						`[TitleProgress] 타이틀 Id {row.Id} Stage {stageId} 참조가 잘못되어 지급 완료로 기록하지 않습니다.`
					)
				end
			end
			return false
		end
		return true
	end, function(rewardId: number): boolean
		if RewardData.getReward(rewardId) == nil or not RewardGrantUtil.canGrant(rewardId) then
			for _, row in rows do
				if row.RewardId == rewardId and row.Stage == stageSheetId then
					warn(
						`[TitleProgress] 타이틀 Id {row.Id} RewardId {rewardId} 참조가 잘못되어 지급 완료로 기록하지 않습니다.`
					)
				end
			end
			return false
		end
		return true
	end, function(titleId: number, rewardId: number): { GrantLine }?
		return grantReward(data, titleId, rewardId)
	end)
end

function TitleProgress.sanitizeEquipped(data: PlayerData): boolean
	local record = TitleProgress.read(data)
	local changed = TitleRules.sanitizeEquipped(record, TitleProgress.catalogHas)
	if changed then
		TitleProgress.commit(data, record)
	end
	return changed
end

function TitleProgress.publicEquippedId(data: PlayerData): number
	local record = TitleProgress.read(data)
	if TitleRules.sanitizeEquipped(record, TitleProgress.catalogHas) then
		return 0
	end
	return record.EquippedTitle
end

function TitleProgress.defaultSelection(data: PlayerData, sortedIds: { number }): number?
	return TitleRules.defaultSelection(sortedIds, TitleProgress.read(data))
end

-- AreaDataSheet.Id 의 언어별 지역명. 이름이 없으면 지역 번호를 그대로 둡니다.
local function areaConditionLabel(areaId: number, player: Player?): string
	local name = AreaData.getLocalizedName(areaId, player)
	if name == nil or name == "" then
		return tostring(areaId)
	end
	return name
end

function TitleProgress.conditionText(stageSheetId: number, player: Player?): (string, boolean)
	local entry = AreaStageData.getById(stageSheetId)
	if entry == nil then
		return Localization.getTextAsync(LocalizationKeys.UI.Title.ConditionUnknown, player), false
	end
	return Localization.getTextAsync(LocalizationKeys.UI.Title.FirstClear, player, {
		area = areaConditionLabel(entry.AreaId, player),
		stage = tostring(entry.StageId),
	}), true
end

function TitleProgress.unlockHint(stageSheetId: number, player: Player?): string
	local entry = AreaStageData.getById(stageSheetId)
	if entry == nil then
		return Localization.getTextAsync(LocalizationKeys.UI.Title.ConditionUnknown, player)
	end
	return Localization.getTextAsync(LocalizationKeys.UI.Title.UnlockHint, player, {
		area = areaConditionLabel(entry.AreaId, player),
		stage = tostring(entry.StageId),
	})
end

export type RewardPreview = {
	Kind: string,
	Id: number,
	Amount: number,
}

function TitleProgress.describeReward(rewardId: number): RewardPreview?
	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		return nil
	end
	if reward.RewardType == Enums.RewardType.Item and reward.RewardValue > 0 then
		return {
			Kind = "Item",
			Id = math.floor(reward.RewardId),
			Amount = math.floor(reward.RewardValue),
		}
	end
	if reward.RewardType == Enums.RewardType.Unit and reward.RewardValue > 0 then
		return {
			Kind = "Unit",
			Id = math.floor(reward.RewardValue),
			Amount = RewardGrantUtil.unitRewardAmount(),
		}
	end
	return nil
end

function TitleProgress.rewardLabel(kind: string, entryId: number, amount: number, player: Player?): string
	local name = ""
	if kind == "Item" then
		name = ItemData.getLocalizedName(entryId, player) or ""
	elseif kind == "Unit" then
		name = UnitData.getLocalizedName(entryId, player) or ""
	elseif kind == "Fragment" then
		local unitName = UnitData.getLocalizedName(entryId, player) or ""
		if unitName ~= "" then
			name = Localization.getTextAsync(LocalizationKeys.UI.Pass.UnitFragmentName, player, {
				unit = unitName,
			})
		end
	end
	if name == "" or name == LocalizationKeys.UI.Title.NameUnset then
		name = Localization.getTextAsync(LocalizationKeys.UI.Title.NameUnset, player)
	end
	return Localization.getTextAsync(LocalizationKeys.UI.Title.RewardLine, player, {
		name = name,
		count = tostring(math.max(0, math.floor(amount))),
	})
end

return TitleProgress
