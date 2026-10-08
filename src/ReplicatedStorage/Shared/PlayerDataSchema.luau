--!strict
--[[
	PlayerDataSchema
	역할: 유저 PlayerData 의 스키마 정의. 기본값 생성, 저장 데이터 보정, 검증을 제공합니다.

	DataStore 는 JSON 만 저장할 수 있어 정수 키가 문자열로 되돌아오므로,
	Id 를 키로 쓰는 맵은 모두 문자열 키로 정의합니다.
]]

local Enums = require(script.Parent.Enums)

export type AuraType = Enums.AuraType

-- Id 를 문자열 키로 쓰는 맵. 예) RewardIds["10101"] = 2 (10101 보상 2개 보유)
export type CountMap = { [string]: number }
export type FlagMap = { [string]: boolean }

export type AccountData = {
	-- 장착한 타이틀 ID. 0 이면 미장착
	EquippedTitle: number,
	-- 오오라 파워. 0 이면 미설정(Lobby 최초 진입 시 1 로 보정)
	AuraPower: number,
	-- 활성화된 오오라 타입
	AuraType: AuraType,
	-- 아직 수령하지 않은 보상들
	RewardIds: CountMap,
	-- 오늘 수령한 일일 보상. 키는 RewardDataSheet.Id. LastDailyReset 이 UTC 날짜와 다를 때 비워집니다
	DailyClaimedRewards: CountMap,
	-- 마지막 일일 초기화 날짜(UTC)를 YYYYMMDD 정수로 저장. 예) 20260823
	LastDailyReset: number,
	-- 처리 완료된 영수증. ProcessedReceipts[receiptId] = true
	ProcessedReceipts: FlagMap,
	FirstJoinDate: number,
	LastLoginDate: number,
	-- 보유한 무료 구슬. 스테이지 입장 시 Items.Orb 보다 먼저 소모됩니다.
	FreeOrb: number,
	-- 무료 구슬 자연 충전 시작 Unix 시각. 0 이면 충전 중이 아닙니다.
	FreeOrbChargeStartUnix: number,
}

export type ItemsData = {
	Gold: number,
	Ruby: number,
	AuraShard: number,
	CommonShardTicket: number,
	RareShardTicket: number,
	EpicShardTicket: number,
	LegendaryShardTicket: number,
	ChampionShardTicket: number,
	Orb: number,
	NormalSummonTicket: number,
	SpecialSummonTicket: number,
}

export type AchievementsData = {
	-- ClearIds[achievementId] = 달성 시각(Unix Timestamp)
	ClearIds: CountMap,
}

export type UnitRecord = {
	Level: number,
	-- 지금까지 획득한 누적 조각 수
	TotalFragments: number,
	-- 레벨업에 사용하고 남은 조각 수
	RemainingFragments: number,
}

-- 키는 PlayerDataSchema.unitKey(unitId) 형식입니다. 예) Units["Unit_101"]
export type UnitsData = { [string]: UnitRecord }

-- 별 획득 맵. 예) Stages["1"]["3"] = true (1스테이지 3별 획득). 미획득은 키 없음.
export type StarMap = FlagMap

-- 스테이지별 별 획득. 예) Stages["1"] = { ["1"] = true, ["2"] = true }
export type StagesMap = { [string]: StarMap }

-- 도전/수령 기록이 있는 항목만 존재합니다. 빈 테이블은 저장하지 않습니다.
export type AreaRecord = {
	-- Rewards["1"] = true (1번 보상 수령 완료). 미수령은 키 없음.
	Rewards: FlagMap?,
	Stages: StagesMap?,
}

-- 키는 PlayerDataSchema.areaKey(areaId) 형식입니다. 예) Areas["Area_1"]
export type AreasData = { [string]: AreaRecord }

export type PassProgress = {
	-- 시즌 ID. 년+월 형식. 예) 202608
	CurrentSeasonId: number,
	-- PassDataSheet.Id
	PassId: number,
	PassXP: number,
	-- ClaimedFree["1"] = true (1단계 무료 보상 수령 완료)
	ClaimedFree: FlagMap,
	ClaimedPaid: FlagMap,
	-- 최종 단계 이후 반복 보상을 받은 횟수
	ClaimedRepeat: number,
}

export type SettingsData = {
	BGMVolume: number,
	SFXVolume: number,
	ShowDamageText: boolean,
	ShowHealthNumbers: boolean,
	ReducedVFX: boolean,
}

export type DeckData = {
	MainTower: number,
	SubTower: number,
	UnitSlot1: number,
	UnitSlot2: number,
	UnitSlot3: number,
	UnitSlot4: number,
	UnitSlot5: number,
	UnitSlot6: number,
	UnitSlot7: number,
	UnitSlot8: number,
}

export type PlayerData = {
	Version: number,
	Account: AccountData,
	Items: ItemsData,
	Achievements: AchievementsData,
	Units: UnitsData,
	-- 도전 기록이 없는 지역은 키가 없습니다.
	Areas: AreasData,
	Pass: PassProgress,
	Settings: SettingsData,
	Deck: DeckData,
}

local UNIT_KEY_PREFIX = "Unit_"
local AREA_KEY_PREFIX = "Area_"

local PlayerDataSchema = {}

--[[
	스키마 버전. 필드를 추가하는 것만으로는 올릴 필요가 없습니다(reconcile 이 채워줌).
	기존 필드의 의미나 형식을 바꿀 때만 올리고 PlayerDataService 의 migrations 에
	변환 함수를 함께 추가하세요.
]]
PlayerDataSchema.VERSION = 2

local STARTER_UNIT_IDS = { 101, 102, 103, 104, 105, 106, 107, 108 }

local DEFAULT_UNIT_RECORD: UnitRecord = {
	Level = 1,
	TotalFragments = 0,
	RemainingFragments = 0,
}

local DEFAULT_STARTER_DECK: DeckData = {
	MainTower = 1,
	SubTower = 2,
	UnitSlot1 = 101,
	UnitSlot2 = 102,
	UnitSlot3 = 103,
	UnitSlot4 = 104,
	UnitSlot5 = 105,
	UnitSlot6 = 106,
	UnitSlot7 = 107,
	UnitSlot8 = 108,
}

function PlayerDataSchema.hasAnyUnits(data: PlayerData): boolean
	return next(data.Units) ~= nil
end

function PlayerDataSchema.grantStarterContent(data: PlayerData)
	for _, unitId in STARTER_UNIT_IDS do
		data.Units[PlayerDataSchema.unitKey(unitId)] = {
			Level = DEFAULT_UNIT_RECORD.Level,
			TotalFragments = DEFAULT_UNIT_RECORD.TotalFragments,
			RemainingFragments = DEFAULT_UNIT_RECORD.RemainingFragments,
		}
	end

	data.Deck = {
		MainTower = DEFAULT_STARTER_DECK.MainTower,
		SubTower = DEFAULT_STARTER_DECK.SubTower,
		UnitSlot1 = DEFAULT_STARTER_DECK.UnitSlot1,
		UnitSlot2 = DEFAULT_STARTER_DECK.UnitSlot2,
		UnitSlot3 = DEFAULT_STARTER_DECK.UnitSlot3,
		UnitSlot4 = DEFAULT_STARTER_DECK.UnitSlot4,
		UnitSlot5 = DEFAULT_STARTER_DECK.UnitSlot5,
		UnitSlot6 = DEFAULT_STARTER_DECK.UnitSlot6,
		UnitSlot7 = DEFAULT_STARTER_DECK.UnitSlot7,
		UnitSlot8 = DEFAULT_STARTER_DECK.UnitSlot8,
	}
end

function PlayerDataSchema.unitKey(unitId: number): string
	return UNIT_KEY_PREFIX .. tostring(unitId)
end

function PlayerDataSchema.areaKey(areaId: number): string
	return AREA_KEY_PREFIX .. tostring(areaId)
end

local function isFiniteNumber(value: any): boolean
	-- value ~= value 는 NaN 판정입니다. DataStore 는 NaN/무한대를 저장하지 못합니다.
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isNonEmptyString(value: any): boolean
	return typeof(value) == "string" and value ~= ""
end

local function toIndexKey(index: number): string?
	if not isFiniteNumber(index) then
		return nil
	end

	return tostring(math.floor(index))
end

local function getAreaRecord(playerData: PlayerData?, areaId: string): AreaRecord?
	if playerData == nil or not isNonEmptyString(areaId) then
		return nil
	end

	if typeof(playerData.Areas) ~= "table" then
		return nil
	end

	local record = playerData.Areas[areaId]
	if typeof(record) ~= "table" then
		return nil
	end

	return record
end

local function ensureAreas(playerData: PlayerData): AreasData
	if typeof(playerData.Areas) ~= "table" then
		playerData.Areas = {}
	end

	return playerData.Areas
end

local function ensureAreaRecord(playerData: PlayerData, areaId: string): AreaRecord
	local areas = ensureAreas(playerData)
	local record = areas[areaId]
	if typeof(record) ~= "table" then
		record = {}
		areas[areaId] = record
	end

	return record
end

local function countTrueFlags(map: FlagMap?): number
	if typeof(map) ~= "table" then
		return 0
	end

	local count = 0
	for _, flag in map do
		if flag == true then
			count += 1
		end
	end

	return count
end

-- 특정 보상 수령 여부. 키가 없으면 false.
function PlayerDataSchema.IsRewardClaimed(playerData: PlayerData?, areaId: string, rewardIndex: number): boolean
	local record = getAreaRecord(playerData, areaId)
	if record == nil then
		return false
	end

	local rewards = record.Rewards
	if typeof(rewards) ~= "table" then
		return false
	end

	local key = toIndexKey(rewardIndex)
	if key == nil then
		return false
	end

	return rewards[key] == true
end

-- 보상 수령. 필요 시 Areas / AreaRecord / Rewards 를 생성합니다.
function PlayerDataSchema.ClaimReward(playerData: PlayerData?, areaId: string, rewardIndex: number)
	if playerData == nil or not isNonEmptyString(areaId) then
		return
	end

	local key = toIndexKey(rewardIndex)
	if key == nil then
		return
	end

	local record = ensureAreaRecord(playerData, areaId)
	local rewards: FlagMap
	if typeof(record.Rewards) == "table" then
		rewards = record.Rewards
	else
		rewards = {}
		record.Rewards = rewards
	end

	rewards[key] = true
end

-- 특정 스테이지의 별 획득 여부. 키가 없으면 false.
function PlayerDataSchema.IsStarEarned(
	playerData: PlayerData?,
	areaId: string,
	stageIndex: number,
	starIndex: number
): boolean
	local record = getAreaRecord(playerData, areaId)
	if record == nil then
		return false
	end

	local stages = record.Stages
	if typeof(stages) ~= "table" then
		return false
	end

	local stageKey = toIndexKey(stageIndex)
	local starKey = toIndexKey(starIndex)
	if stageKey == nil or starKey == nil then
		return false
	end

	local stars = stages[stageKey]
	if typeof(stars) ~= "table" then
		return false
	end

	return stars[starKey] == true
end

-- 해당 스테이지에 별 기록이 하나라도 있으면 클리어로 봅니다. 키가 없으면 false.
function PlayerDataSchema.IsStageCleared(playerData: PlayerData?, areaId: string, stageIndex: number): boolean
	local record = getAreaRecord(playerData, areaId)
	if record == nil then
		return false
	end

	local stages = record.Stages
	if typeof(stages) ~= "table" then
		return false
	end

	local stageKey = toIndexKey(stageIndex)
	if stageKey == nil then
		return false
	end

	return countTrueFlags(stages[stageKey]) > 0
end

-- 별 획득. 필요 시 상위 테이블들을 자동 생성합니다.
function PlayerDataSchema.EarnStar(
	playerData: PlayerData?,
	areaId: string,
	stageIndex: number,
	starIndex: number
)
	if playerData == nil or not isNonEmptyString(areaId) then
		return
	end

	local stageKey = toIndexKey(stageIndex)
	local starKey = toIndexKey(starIndex)
	if stageKey == nil or starKey == nil then
		return
	end

	local record = ensureAreaRecord(playerData, areaId)
	local stages: StagesMap
	if typeof(record.Stages) == "table" then
		stages = record.Stages
	else
		stages = {}
		record.Stages = stages
	end

	local stars: StarMap
	if typeof(stages[stageKey]) == "table" then
		stars = stages[stageKey]
	else
		stars = {}
		stages[stageKey] = stars
	end

	stars[starKey] = true
end

-- 수령한 보상 개수, 획득한 별 개수. 기록이 없으면 0, 0.
function PlayerDataSchema.GetAreaProgress(playerData: PlayerData?, areaId: string): (number, number)
	local record = getAreaRecord(playerData, areaId)
	if record == nil then
		return 0, 0
	end

	local claimedRewardCount = countTrueFlags(record.Rewards)
	local earnedStarCount = 0
	local stages = record.Stages
	if typeof(stages) == "table" then
		for _, stars in stages do
			earnedStarCount += countTrueFlags(stars)
		end
	end

	return claimedRewardCount, earnedStarCount
end

-- 옵션 기본값의 유일한 원본입니다. 기본값 복원과 reconcile 이 이 표를 사용합니다.
local DEFAULT_SETTINGS: SettingsData = {
	BGMVolume = 1.0,
	SFXVolume = 1.0,
	ShowDamageText = true,
	ShowHealthNumbers = true,
	ReducedVFX = false,
}

function PlayerDataSchema.defaultSettings(): SettingsData
	return {
		BGMVolume = DEFAULT_SETTINGS.BGMVolume,
		SFXVolume = DEFAULT_SETTINGS.SFXVolume,
		ShowDamageText = DEFAULT_SETTINGS.ShowDamageText,
		ShowHealthNumbers = DEFAULT_SETTINGS.ShowHealthNumbers,
		ReducedVFX = DEFAULT_SETTINGS.ReducedVFX,
	}
end

function PlayerDataSchema.createDefault(): PlayerData
	return {
		Version = PlayerDataSchema.VERSION,
		Account = {
			EquippedTitle = 0,
			AuraPower = 0,
			AuraType = Enums.AuraType.HealthRegen,
			RewardIds = {},
			DailyClaimedRewards = {},
			LastDailyReset = 0,
			ProcessedReceipts = {},
			FirstJoinDate = 0,
			LastLoginDate = 0,
			FreeOrb = 0,
			FreeOrbChargeStartUnix = 0,
		},
		Items = {
			Gold = 0,
			Ruby = 0,
			AuraShard = 0,
			CommonShardTicket = 0,
			RareShardTicket = 0,
			EpicShardTicket = 0,
			LegendaryShardTicket = 0,
			ChampionShardTicket = 0,
			Orb = 0,
			NormalSummonTicket = 0,
			SpecialSummonTicket = 0,
		},
		Achievements = {
			ClearIds = {},
		},
		Units = {},
		Areas = {},
		Pass = {
			CurrentSeasonId = 0,
			PassId = 0,
			PassXP = 0,
			ClaimedFree = {},
			ClaimedPaid = {},
			ClaimedRepeat = 0,
		},
		Settings = PlayerDataSchema.defaultSettings(),
		Deck = {
			MainTower = 0,
			SubTower = 0,
			UnitSlot1 = 0,
			UnitSlot2 = 0,
			UnitSlot3 = 0,
			UnitSlot4 = 0,
			UnitSlot5 = 0,
			UnitSlot6 = 0,
			UnitSlot7 = 0,
			UnitSlot8 = 0,
		},
	}
end

local function toNumber(value: any, fallback: number): number
	if not isFiniteNumber(value) then
		return fallback
	end

	return value
end

local function toInteger(value: any, fallback: number): number
	if not isFiniteNumber(value) then
		return fallback
	end

	return math.floor(value)
end

local function toBoolean(value: any, fallback: boolean): boolean
	if typeof(value) ~= "boolean" then
		return fallback
	end

	return value
end

local function toAuraType(value: any, fallback: AuraType): AuraType
	if typeof(value) ~= "string" then
		return fallback
	end

	return Enums.parseAuraType(value) or fallback
end

local function toTable(value: any): { [any]: any }
	if typeof(value) ~= "table" then
		return {}
	end

	return value
end

local function toCountMap(value: any): CountMap
	local result: CountMap = {}

	for key, count in toTable(value) do
		if not isFiniteNumber(count) then
			continue
		end

		local keyType = typeof(key)
		if keyType ~= "string" and keyType ~= "number" then
			continue
		end

		result[tostring(key)] = math.floor(count)
	end

	return result
end

local function toFlagMap(value: any): FlagMap
	local result: FlagMap = {}

	for key, flag in toTable(value) do
		if flag ~= true then
			continue
		end

		local keyType = typeof(key)
		if keyType ~= "string" and keyType ~= "number" then
			continue
		end

		result[tostring(key)] = true
	end

	return result
end

local function toUnitsData(value: any): UnitsData
	local result: UnitsData = {}

	for key, record in toTable(value) do
		if typeof(key) ~= "string" or typeof(record) ~= "table" then
			continue
		end

		result[key] = {
			Level = math.max(toInteger(record.Level, 1), 1),
			TotalFragments = math.max(toInteger(record.TotalFragments, 0), 0),
			RemainingFragments = math.max(toInteger(record.RemainingFragments, 0), 0),
		}
	end

	return result
end

local function toStagesMap(value: any): StagesMap?
	local result: StagesMap = {}

	for key, stars in toTable(value) do
		local keyType = typeof(key)
		if keyType ~= "string" and keyType ~= "number" then
			continue
		end

		local starMap = toFlagMap(stars)
		if next(starMap) == nil then
			continue
		end

		result[tostring(key)] = starMap
	end

	if next(result) == nil then
		return nil
	end

	return result
end

local function toAreaRecord(value: any): AreaRecord?
	if typeof(value) ~= "table" then
		return nil
	end

	local rewards = toFlagMap(value.Rewards)
	local stages = toStagesMap(value.Stages) or toStagesMap(value.SubStages)

	if next(rewards) == nil and stages == nil then
		return nil
	end

	local record: AreaRecord = {}
	if next(rewards) ~= nil then
		record.Rewards = rewards
	end
	if stages ~= nil then
		record.Stages = stages
	end

	return record
end

local function migrateLegacyAreaKey(key: string): string
	if string.sub(key, 1, 6) == "Stage_" then
		return "Area_" .. string.sub(key, 7)
	end

	return key
end

local function toAreasData(value: any): AreasData
	local result: AreasData = {}

	for key, record in toTable(value) do
		if typeof(key) ~= "string" and typeof(key) ~= "number" then
			continue
		end

		local areaRecord = toAreaRecord(record)
		if areaRecord == nil then
			continue
		end

		result[migrateLegacyAreaKey(tostring(key))] = areaRecord
	end

	return result
end

local function normalizeAreasSource(source: any): any
	if typeof(source.Areas) == "table" then
		return source.Areas
	end

	if typeof(source.Stages) == "table" then
		return source.Stages
	end

	return {}
end

local function toDeckData(value: any, defaults: DeckData): DeckData
	local source = toTable(value)

	return {
		MainTower = math.max(toInteger(source.MainTower, defaults.MainTower), 0),
		SubTower = math.max(toInteger(source.SubTower, defaults.SubTower), 0),
		UnitSlot1 = math.max(toInteger(source.UnitSlot1, defaults.UnitSlot1), 0),
		UnitSlot2 = math.max(toInteger(source.UnitSlot2, defaults.UnitSlot2), 0),
		UnitSlot3 = math.max(toInteger(source.UnitSlot3, defaults.UnitSlot3), 0),
		UnitSlot4 = math.max(toInteger(source.UnitSlot4, defaults.UnitSlot4), 0),
		UnitSlot5 = math.max(toInteger(source.UnitSlot5, defaults.UnitSlot5), 0),
		UnitSlot6 = math.max(toInteger(source.UnitSlot6, defaults.UnitSlot6), 0),
		UnitSlot7 = math.max(toInteger(source.UnitSlot7, defaults.UnitSlot7), 0),
		UnitSlot8 = math.max(toInteger(source.UnitSlot8, defaults.UnitSlot8), 0),
	}
end

--[[
	저장되어 있던 값을 현재 스키마에 맞는 완전한 PlayerData 로 보정합니다.

	누락된 필드는 기본값으로 채우고, 스키마에 없는 필드는 버리며, 형식이 깨진 값은
	기본값으로 되돌립니다. 어떤 입력에도 에러를 던지지 않으므로 문서를 열 때
	그대로 통과시켜도 안전합니다.

	새 필드를 스키마에 추가할 때 마이그레이션을 따로 쓰지 않아도 되는 이유가 이 함수입니다.
]]
function PlayerDataSchema.reconcile(value: any): PlayerData
	local source = toTable(value)
	local defaults = PlayerDataSchema.createDefault()

	local account = toTable(source.Account)
	local items = toTable(source.Items)
	local achievements = toTable(source.Achievements)
	local pass = toTable(source.Pass)
	local settings = toTable(source.Settings)

	return {
		Version = PlayerDataSchema.VERSION,
		Account = {
			EquippedTitle = math.max(toInteger(account.EquippedTitle, defaults.Account.EquippedTitle), 0),
			AuraPower = math.max(toInteger(account.AuraPower, defaults.Account.AuraPower), 0),
			AuraType = toAuraType(account.AuraType, defaults.Account.AuraType),
			RewardIds = toCountMap(account.RewardIds),
			DailyClaimedRewards = toCountMap(account.DailyClaimedRewards),
			LastDailyReset = math.max(toInteger(account.LastDailyReset, defaults.Account.LastDailyReset), 0),
			ProcessedReceipts = toFlagMap(account.ProcessedReceipts),
			FirstJoinDate = math.max(toInteger(account.FirstJoinDate, defaults.Account.FirstJoinDate), 0),
			LastLoginDate = math.max(toInteger(account.LastLoginDate, defaults.Account.LastLoginDate), 0),
			FreeOrb = math.max(toInteger(account.FreeOrb, defaults.Account.FreeOrb), 0),
			FreeOrbChargeStartUnix = math.max(
				toInteger(account.FreeOrbChargeStartUnix, defaults.Account.FreeOrbChargeStartUnix),
				0
			),
		},
		Items = {
			Gold = math.max(toInteger(items.Gold, defaults.Items.Gold), 0),
			Ruby = math.max(toInteger(items.Ruby, defaults.Items.Ruby), 0),
			AuraShard = math.max(toInteger(items.AuraShard, defaults.Items.AuraShard), 0),
			CommonShardTicket = math.max(toInteger(items.CommonShardTicket, defaults.Items.CommonShardTicket), 0),
			RareShardTicket = math.max(toInteger(items.RareShardTicket, defaults.Items.RareShardTicket), 0),
			EpicShardTicket = math.max(toInteger(items.EpicShardTicket, defaults.Items.EpicShardTicket), 0),
			LegendaryShardTicket = math.max(
				toInteger(items.LegendaryShardTicket, defaults.Items.LegendaryShardTicket),
				0
			),
			ChampionShardTicket = math.max(
				toInteger(items.ChampionShardTicket, defaults.Items.ChampionShardTicket),
				0
			),
			Orb = math.max(toInteger(items.Orb, defaults.Items.Orb), 0),
			NormalSummonTicket = math.max(
				toInteger(items.NormalSummonTicket, defaults.Items.NormalSummonTicket),
				0
			),
			SpecialSummonTicket = math.max(
				toInteger(items.SpecialSummonTicket, defaults.Items.SpecialSummonTicket),
				0
			),
		},
		Achievements = {
			ClearIds = toCountMap(achievements.ClearIds),
		},
		Units = toUnitsData(source.Units),
		Areas = toAreasData(normalizeAreasSource(source)),
		Pass = {
			CurrentSeasonId = math.max(toInteger(pass.CurrentSeasonId, defaults.Pass.CurrentSeasonId), 0),
			PassId = math.max(toInteger(pass.PassId, defaults.Pass.PassId), 0),
			PassXP = math.max(toInteger(pass.PassXP, defaults.Pass.PassXP), 0),
			ClaimedFree = toFlagMap(pass.ClaimedFree),
			ClaimedPaid = toFlagMap(pass.ClaimedPaid),
			ClaimedRepeat = math.max(toInteger(pass.ClaimedRepeat, defaults.Pass.ClaimedRepeat), 0),
		},
		Settings = {
			BGMVolume = math.clamp(toNumber(settings.BGMVolume, defaults.Settings.BGMVolume), 0, 1),
			SFXVolume = math.clamp(toNumber(settings.SFXVolume, defaults.Settings.SFXVolume), 0, 1),
			ShowDamageText = toBoolean(settings.ShowDamageText, defaults.Settings.ShowDamageText),
			ShowHealthNumbers = toBoolean(settings.ShowHealthNumbers, defaults.Settings.ShowHealthNumbers),
			ReducedVFX = toBoolean(settings.ReducedVFX, defaults.Settings.ReducedVFX),
		},
		Deck = toDeckData(source.Deck, defaults.Deck),
	}
end

--[[
	Account.AuraPower 가 0 이거나 reconcile 이후 값이 없을 때 기본 오오라를 부여합니다.
	Lobby·Game Place 진입 후 데이터 로드 직후 PlayerDataService 에서 호출합니다.
]]
function PlayerDataSchema.applyDefaultAuraIfUnset(data: PlayerData): boolean
	if data.Account.AuraPower > 0 then
		return false
	end

	data.Account.AuraPower = 1
	data.Account.AuraType = Enums.AuraType.HealthRegen
	return true
end

--[[
	DocumentService 가 문서를 열고 저장할 때마다 호출하는 검증 함수입니다.

	DocumentService 는 반환된 boolean 만 사용하고 두 번째 값은 버리므로, 이 함수는
	값을 고치지 않고 판정만 합니다. 실제 보정은 문서를 열 때 reconcile 이 담당합니다.
]]
function PlayerDataSchema.check(value: unknown): (boolean, PlayerData)
	if typeof(value) ~= "table" then
		return false, PlayerDataSchema.createDefault()
	end

	return true, PlayerDataSchema.reconcile(value)
end

return PlayerDataSchema
