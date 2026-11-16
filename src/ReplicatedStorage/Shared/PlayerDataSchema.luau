--!strict
--[[
	PlayerDataSchema
	역할: 유저 PlayerData 의 스키마 정의. 기본값 생성, 저장 데이터 보정, 검증을 제공합니다.

	DataStore 는 JSON 만 저장할 수 있어 정수 키가 문자열로 되돌아오므로,
	Id 를 키로 쓰는 맵은 모두 문자열 키로 정의합니다.
]]

local Enums = require(script.Parent.Enums)
local Constants = require(script.Parent.Constants)
local UnitData = require(script.Parent.Data.UnitData)
local AdminOperationRules = require(script.Parent.AdminOperationRules)
local ReceiptAuditRules = require(script.Parent.ReceiptAuditRules)

export type AuraType = Enums.AuraType

export type SweepBonus = {
	Id: number,
	-- "Clear" | "Star" | "Title"
	Kind: string,
}

export type SweepReceipt = {
	RequestId: number,
	AreaId: number,
	Stage: number,
	Count: number,
	Gold: number,
	PassXp: number,
	OrbSpent: number,
	Remaining: number,
	Limit: number,
	DailyRewardIds: { number },
	Bonus: { SweepBonus },
}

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
	LastRaidDailyReset: number,
	RaidDailyClaimedCount: number,
	-- 처리 완료된 영수증. ProcessedReceipts[receiptId] = true
	ProcessedReceipts: FlagMap,
	FirstJoinDate: number,
	LastLoginDate: number,
	-- 보유한 무료 구슬. 스테이지 입장 시 Items.Orb 보다 먼저 소모됩니다.
	FreeOrb: number,
	-- 무료 구슬 자연 충전 시작 Unix 시각. 0 이면 충전 중이 아닙니다.
	FreeOrbChargeStartUnix: number,
	-- 구슬 차감·클리어 골드·패스 경험치를 마지막으로 처리한 경기 ID. 같은 경기를 두 번 처리하지 않습니다.
	LastStageClearMatchId: string,
	-- 1지역 1스테이지에 한 번이라도 입장했는지. 로비 화살표는 이 전에만 나옵니다.
	EnteredArea1Stage1: boolean,
	-- 일반 매치에서 유닛 소환에 한 번이라도 성공했는지. 첫 소환 안내는 이 전에만 나옵니다.
	FirstUnitSummoned: boolean,
	-- 로비 가차를 한 번이라도 성공했는지. HUD 가차 화살표는 이 전에만 나옵니다.
	FirstGachaSummoned: boolean,
	-- 로비에서 상승 알림을 끝까지 보여 준 타워 티어. 0 이면 아직 기준이 없습니다.
	-- 재화·유닛·티어를 바꾸지 않는 표시 기록입니다.
	AcknowledgedTowerTier: number,
	-- 장착 5종 이상 전투의 카드 순환 안내를 확인했는지. 확인 전까지만 보여 줍니다.
	SeenCardCycleGuide: boolean,
	-- 키보드·마우스 전투 단축키 안내를 실제로 보여 줬는지. 보기 전에는 false 입니다.
	SeenKeyboardGuide: boolean,
	-- 자동 장착 안내를 아직 보여 주지 않은 유닛. 확인하면 비웁니다.
	PendingAutoEquipUnitIds: { number },
	-- 오늘 소탕한 횟수. SweepDate 가 UTC 날짜와 같으면 유효합니다. 일반·나이트 합산입니다.
	SweepCount: number,
	-- 소탕 횟수를 센 UTC 날짜(YYYYMMDD). 0 이면 아직 소탕하지 않았습니다.
	SweepDate: number,
	-- 처리가 끝난 소탕 요청. 응답을 못 받은 재전송은 같은 RequestId 의 결과를 다시 돌려줍니다.
	SweepReceipts: { SweepReceipt },
	-- 조회 이력으로 아직 보내지 않은 결제 지급 상세. ProcessedReceipts 와 별개이며 원장을 지우지 않습니다.
	ReceiptOutbox: { any },
	-- TotalData 를 보낸 UTC 날짜(YYYYMMDD). 0 이면 아직 보내지 않았습니다. 성장 수치를 바꾸지 않습니다.
	AnalyticsTotalDate: number,
	-- 자동 팝업으로 내용을 보여 준 공지 Id. 키는 tostring(Id), 값은 true.
	-- 수동으로 연 공지는 넣지 않습니다. 없는 옛 계정은 빈 맵입니다.
	AutoShownNotificationIds: FlagMap,
	-- 타워 티어 레벨 지원 대상. 0 이면 없음. 저장 레벨은 바꾸지 않습니다.
	LevelSupportUnitId: number,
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
	-- ClearIds[achievementId] = 달성 시각(Unix Timestamp). 타이틀 보유 기록입니다.
	ClearIds: CountMap,
	-- RewardGranted[achievementId] = 그 타이틀의 최초 보상 지급이 끝났는지.
	-- RewardId 가 같아도 타이틀마다 따로 기록합니다.
	RewardGranted: FlagMap,
	-- Unseen[achievementId] = 팝업에서 아직 직접 확인하지 않은 보유 타이틀.
	Unseen: FlagMap,
	-- Pending[achievementId] = 첫 클리어 정산에서 보상이 끝나지 않아 다음 정산에서 다시 시도.
	Pending: FlagMap,
	-- BadgeGranted[achievementId] = 연결된 로블록스 배지 지급이 확인됐는지.
	BadgeGranted: FlagMap,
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

-- 패스 하나의 진행 기록. 새 패스가 시작되거나 패스가 끝나도 지우지 않습니다.
export type PassRecord = {
	-- 누적 경험치. 보상을 받아도 차감하지 않습니다.
	XP: number,
	-- ClaimedFree["1"] = true (1단계 무료 보상 수령 완료)
	ClaimedFree: FlagMap,
	ClaimedPaid: FlagMap,
	-- 마지막 일반 단계 이후 반복 보상을 받은 횟수
	ClaimedRepeat: number,
	ClaimedRepeatPaid: number,
	-- 이 패스의 프리미엄 구매 권한
	Premium: boolean,
	-- 종료 후 미수령 보상 정산을 마쳤는지
	Settled: boolean,
}

export type PassNoticeEntry = {
	-- "Free" | "Paid" | "Repeat" | "RepeatPaid"
	Source: string,
	-- "Item" | "Unit" | "Fragment"
	Kind: string,
	-- Item: ItemDataSheet.Id, Unit/Fragment: UnitDataSheet.Id
	Id: number,
	Amount: number,
	IsNew: boolean,
}

-- 서버가 지급을 확정했지만 클라이언트가 아직 확인하지 않은 획득 창. 확인하면 지웁니다.
export type PassNotice = {
	Id: string,
	PassId: number,
	Reason: string,
	Entries: { PassNoticeEntry },
}

export type PassState = {
	-- 키는 PassDataSheet.Id 문자열. 예) Records["1"]
	Records: { [string]: PassRecord },
	Notices: { PassNotice },
}

-- 상점 구매 지급이 확정됐지만 클라이언트가 아직 확인하지 않은 획득 창. 확인하면 지웁니다.
export type ShopNotice = {
	Id: string,
	-- ShopDataSheet.Id
	ShopId: number,
	Reason: string,
	Entries: { PassNoticeEntry },
}

export type ShopState = {
	Notices: { ShopNotice },
}

-- 서버가 확정한 골드·구슬·패스 XP 중 로비 HUD 연출을 아직 하지 않은 건입니다.
-- 지급 자체는 Items·Pass 에 이미 반영되어 있고, 이 기록은 연출 대기열일 뿐입니다.
export type RewardFlyGrant = {
	Id: string,
	Gold: number,
	Orb: number,
	PassXp: number,
	-- 이 건의 갱신 직전·직후 잔액. 0 미만이면 숫자 증가에 쓸 수 없습니다.
	GoldBefore: number,
	GoldAfter: number,
	OrbBefore: number,
	OrbAfter: number,
}

export type RewardFlyState = {
	Pending: { RewardFlyGrant },
	-- 대기열에 넣었거나 이미 합산한 지급 건 ID. 연출을 지운 뒤에도 남아 같은 건을 다시 더하지 않습니다.
	SeenIds: { string },
}

-- 레이드 클리어 정산을 끝낸 매치 한 건입니다. 보상과 같은 저장에 남아 같은 매치를 두 번 지급하지 않습니다.
export type RaidSettledEntry = {
	MatchId: string,
	SettledAt: number,
}

-- Game Place에서 유닛 보상 지급이 끝난 뒤, Lobby에서 소환 연출로 보여줄 한 줄입니다.
-- 지급은 이미 Units에 반영되어 있고, 이 기록은 연출 대기열일 뿐입니다.
export type RewardRevealEntry = {
	Id: string,
	UnitId: number,
	-- "Unit" | "Fragment"
	Kind: string,
	-- 지급 당시 확정 수량. 신규 유닛은 1, 중복은 전환된 조각 수입니다.
	Amount: number,
	IsNew: boolean,
}

export type RewardRevealState = {
	Pending: { RewardRevealEntry },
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

-- 시작한 대화 그룹. 값은 DialogueGroupDataSheet.Id 문자열입니다.
export type DialogueState = {
	SeenGroupIds: { string },
}

-- 속성 던전 한 지역의 이번 주 기록. 직접 클리어와 첫 클리어 보상 수령은 따로 둡니다.
export type ElementDungeonAreaRecord = {
	-- 이 기록이 속한 월요일 UTC 날짜(YYYYMMDD). 다르면 지난 주 기록입니다.
	WeekId: number,
	Cleared: FlagMap,
	Claimed: FlagMap,
	-- 이 지역에서 플레이를 시작한 적 있는지. 실패와 주간 초기화 뒤에도 남습니다.
	Played: boolean,
}

-- 같은 매치 정산을 다시 실행할 때 보상을 재지급하지 않고 결과 속성만 되돌립니다.
export type ElementDungeonSettlement = {
	MatchId: string,
	WeekId: number,
	RepeatGold: number,
	PassXp: number,
	OrbShortage: number,
	DailyRewardId: number,
	-- 이번에 지급한 FirstClearReward Id. 같은 Id 가 여러 스테이지여도 빼지 않습니다.
	FirstRewardIds: string,
}

export type ElementDungeonsData = {
	Areas: { [string]: ElementDungeonAreaRecord },
	LastSettlement: ElementDungeonSettlement,
}

export type AdminOpsData = AdminOperationRules.AdminOps

export type PlayerData = {
	Version: number,
	Account: AccountData,
	Items: ItemsData,
	Achievements: AchievementsData,
	Units: UnitsData,
	-- 도전 기록이 없는 지역은 키가 없습니다.
	Areas: AreasData,
	Pass: PassState,
	Shop: ShopState,
	RewardFly: RewardFlyState,
	RewardReveal: RewardRevealState,
	Settings: SettingsData,
	Deck: DeckData,
	Dialogue: DialogueState,
	-- 속성 던전 주간 기록. 일반·나이트 Areas 별 기록과 분리합니다.
	ElementDungeons: ElementDungeonsData,
	-- 속성 던전별 8칸 덱. 키는 areaKey. 주간 초기화와 일반 덱과 분리합니다.
	ElementDungeonDecks: { [string]: DeckData },
	-- 레이드 파티 전용 8칸 덱. 일반 덱과 분리합니다. AttackType.Tower 유닛도 편성할 수 있습니다.
	RaidDeck: DeckData,
	-- 정산을 끝낸 레이드 매치 ID 목록(최근 순, 개수 제한). matchId + userId 기준 1회 지급에 씁니다.
	RaidSettled: { RaidSettledEntry },
	-- 운영 지급의 적용 ID 와 아직 확인하지 않은 알림. 영수증 원장과 분리합니다.
	AdminOps: AdminOpsData,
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
PlayerDataSchema.MAX_REWARD_REVEAL = 128
PlayerDataSchema.MAX_SWEEP_RECEIPTS = 8

local STARTER_DECK_SLOT_COUNT = Constants.Deck.SlotCount

local function getDefaultStarterUnitIds(): { number }
	local unitIds: { number } = {}
	for _, unitId in UnitData.getAllUnitIds() do
		local stats = UnitData.getUnit(unitId)
		if stats == nil or stats.MoveType == Enums.MoveType.Base then
			continue
		end
		if stats.UnitAcquisitionType ~= Enums.UnitAcquisitionType.Default then
			continue
		end
		table.insert(unitIds, unitId)
	end
	return unitIds
end

function PlayerDataSchema.hasAnyUnits(data: PlayerData): boolean
	return next(data.Units) ~= nil
end

function PlayerDataSchema.grantStarterContent(data: PlayerData)
	local starterUnitIds = getDefaultStarterUnitIds()
	for _, unitId in starterUnitIds do
		data.Units[PlayerDataSchema.unitKey(unitId)] = {
			Level = UnitData.getStartLevel(unitId),
			TotalFragments = 0,
			RemainingFragments = 0,
		}
	end

	local function slotUnitId(slotIndex: number): number
		return starterUnitIds[slotIndex] or 0
	end

	data.Deck = {
		MainTower = 1,
		SubTower = 2,
		UnitSlot1 = slotUnitId(1),
		UnitSlot2 = slotUnitId(2),
		UnitSlot3 = slotUnitId(3),
		UnitSlot4 = slotUnitId(4),
		UnitSlot5 = slotUnitId(5),
		UnitSlot6 = 0,
		UnitSlot7 = 0,
		UnitSlot8 = 0,
	}

	if #starterUnitIds > STARTER_DECK_SLOT_COUNT then
		warn(
			`[PlayerDataSchema] Default 유닛이 {#starterUnitIds}종이라 덱 슬롯 {STARTER_DECK_SLOT_COUNT}개에 다 넣지 못했습니다.`
		)
	end

	local notices: { number } = {}
	for slotIndex = 1, math.min(#starterUnitIds, STARTER_DECK_SLOT_COUNT) do
		table.insert(notices, starterUnitIds[slotIndex])
	end
	data.Account.PendingAutoEquipUnitIds = notices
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

function PlayerDataSchema.isDialogueGroupSeen(playerData: PlayerData?, groupId: number): boolean
	if playerData == nil or playerData.Dialogue == nil or groupId ~= math.floor(groupId) or groupId <= 0 then
		return false
	end

	local key = tostring(groupId)
	for _, seenId in playerData.Dialogue.SeenGroupIds do
		if seenId == key then
			return true
		end
	end

	return false
end

function PlayerDataSchema.markDialogueGroupSeen(playerData: PlayerData, groupId: number)
	if groupId ~= math.floor(groupId) or groupId <= 0 then
		return
	end

	local key = tostring(groupId)
	for _, seenId in playerData.Dialogue.SeenGroupIds do
		if seenId == key then
			return
		end
	end

	table.insert(playerData.Dialogue.SeenGroupIds, key)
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
			LastRaidDailyReset = 0,
			RaidDailyClaimedCount = 0,
			ProcessedReceipts = {},
			FirstJoinDate = 0,
			LastLoginDate = 0,
			FreeOrb = 0,
			FreeOrbChargeStartUnix = 0,
			LastStageClearMatchId = "",
			EnteredArea1Stage1 = false,
			FirstUnitSummoned = false,
			FirstGachaSummoned = false,
			AcknowledgedTowerTier = 0,
			SeenCardCycleGuide = false,
			SeenKeyboardGuide = false,
			PendingAutoEquipUnitIds = {},
			SweepCount = 0,
			SweepDate = 0,
			SweepReceipts = {},
			ReceiptOutbox = {},
			AnalyticsTotalDate = 0,
			AutoShownNotificationIds = {},
			LevelSupportUnitId = 0,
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
			RewardGranted = {},
			Unseen = {},
			Pending = {},
			BadgeGranted = {},
		},
		Units = {},
		Areas = {},
		Pass = {
			Records = {},
			Notices = {},
		},
		Shop = {
			Notices = {},
		},
		RewardFly = {
			Pending = {},
			SeenIds = {},
		},
		RewardReveal = {
			Pending = {},
		},
		Settings = PlayerDataSchema.defaultSettings(),
		Dialogue = {
			SeenGroupIds = {},
		},
		ElementDungeonDecks = {},
		RaidDeck = {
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
		RaidSettled = {},
		ElementDungeons = {
			Areas = {},
			LastSettlement = {
				MatchId = "",
				WeekId = 0,
				RepeatGold = 0,
				PassXp = 0,
				OrbShortage = 0,
				DailyRewardId = 0,
				FirstRewardIds = "",
			},
		},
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
		AdminOps = AdminOperationRules.emptyOps(),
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

local MAX_AUTO_SHOWN_NOTIFICATIONS = 128

-- 공지 Id 집합만 남깁니다. true 가 아닌 값과 정수가 아닌 키는 버립니다.
local function toAutoShownNotificationIds(value: any): FlagMap
	local result: FlagMap = {}
	local count = 0
	for key, flag in toTable(value) do
		if flag ~= true then
			continue
		end
		local keyType = typeof(key)
		if keyType ~= "string" and keyType ~= "number" then
			continue
		end
		local id = tonumber(key)
		if id == nil or id ~= math.floor(id) or id < 1 then
			continue
		end
		local idKey = tostring(id)
		if result[idKey] == true then
			continue
		end
		result[idKey] = true
		count += 1
		if count >= MAX_AUTO_SHOWN_NOTIFICATIONS then
			break
		end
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

local MAX_PASS_NOTICES = 20

local function toPassRecord(value: any): PassRecord
	local source = toTable(value)
	return {
		XP = math.max(toInteger(source.XP, 0), 0),
		ClaimedFree = toFlagMap(source.ClaimedFree),
		ClaimedPaid = toFlagMap(source.ClaimedPaid),
		ClaimedRepeat = math.max(toInteger(source.ClaimedRepeat, 0), 0),
		ClaimedRepeatPaid = math.max(toInteger(source.ClaimedRepeatPaid, 0), 0),
		Premium = toBoolean(source.Premium, false),
		Settled = toBoolean(source.Settled, false),
	}
end

local function toPassNoticeEntry(value: any): PassNoticeEntry?
	if typeof(value) ~= "table" then
		return nil
	end
	if not isNonEmptyString(value.Source) or not isNonEmptyString(value.Kind) then
		return nil
	end
	if not isFiniteNumber(value.Id) or not isFiniteNumber(value.Amount) or value.Amount <= 0 then
		return nil
	end
	return {
		Source = value.Source,
		Kind = value.Kind,
		Id = math.floor(value.Id),
		Amount = math.floor(value.Amount),
		IsNew = value.IsNew == true,
	}
end

local function toPassNotices(value: any): { PassNotice }
	local result: { PassNotice } = {}
	if typeof(value) ~= "table" then
		return result
	end
	for _, notice in ipairs(value) do
		if typeof(notice) ~= "table" or not isNonEmptyString(notice.Id) then
			continue
		end
		local entries: { PassNoticeEntry } = {}
		if typeof(notice.Entries) == "table" then
			for _, entry in ipairs(notice.Entries) do
				local parsed = toPassNoticeEntry(entry)
				if parsed ~= nil then
					table.insert(entries, parsed)
				end
			end
		end
		if #entries == 0 then
			continue
		end
		table.insert(result, {
			Id = notice.Id,
			PassId = math.max(toInteger(notice.PassId, 0), 0),
			Reason = if isNonEmptyString(notice.Reason) then notice.Reason else "Settlement",
			Entries = entries,
		})
	end
	while #result > MAX_PASS_NOTICES do
		table.remove(result, 1)
	end
	return result
end

-- 이전 형식(Pass.PassId / PassXP / ClaimedFree ...)은 해당 PassId 의 기록으로 옮깁니다.
local function toPassState(value: any): PassState
	local source = toTable(value)
	local records: { [string]: PassRecord } = {}
	for key, record in toTable(source.Records) do
		local keyType = typeof(key)
		if (keyType ~= "string" and keyType ~= "number") or tonumber(key) == nil then
			continue
		end
		records[tostring(math.floor(tonumber(key) :: number))] = toPassRecord(record)
	end

	local legacyPassId = toInteger(source.PassId, 0)
	if legacyPassId > 0 and records[tostring(legacyPassId)] == nil then
		records[tostring(legacyPassId)] = toPassRecord({
			XP = source.PassXP,
			ClaimedFree = source.ClaimedFree,
			ClaimedPaid = source.ClaimedPaid,
			ClaimedRepeat = source.ClaimedRepeat,
		})
	end

	return {
		Records = records,
		Notices = toPassNotices(source.Notices),
	}
end

PlayerDataSchema.MAX_PASS_NOTICES = MAX_PASS_NOTICES

local function toShopState(value: any): ShopState
	local source = toTable(value)
	local notices: { ShopNotice } = {}
	for _, notice in ipairs(toTable(source.Notices)) do
		if typeof(notice) ~= "table" or not isNonEmptyString(notice.Id) then
			continue
		end
		local entries: { PassNoticeEntry } = {}
		for _, entry in ipairs(toTable(notice.Entries)) do
			local parsed = toPassNoticeEntry(entry)
			if parsed ~= nil then
				table.insert(entries, parsed)
			end
		end
		if #entries == 0 then
			continue
		end
		table.insert(notices, {
			Id = notice.Id,
			ShopId = math.max(toInteger(notice.ShopId, 0), 0),
			Reason = if isNonEmptyString(notice.Reason) then notice.Reason else "ShopPurchase",
			Entries = entries,
		})
	end
	while #notices > MAX_PASS_NOTICES do
		table.remove(notices, 1)
	end
	return {
		Notices = notices,
	}
end

local MAX_DIALOGUE_SEEN = 64

local function toDialogueState(value: any): DialogueState
	local source = toTable(value)
	local seenIds: { string } = {}
	local used: { [string]: boolean } = {}
	for _, entry in ipairs(toTable(source.SeenGroupIds)) do
		local key: string? = nil
		if typeof(entry) == "string" and string.match(entry, "^%d+$") ~= nil then
			key = entry
		elseif isFiniteNumber(entry) and entry == math.floor(entry) and entry > 0 then
			key = tostring(math.floor(entry))
		end
		if key ~= nil and used[key] ~= true then
			used[key] = true
			table.insert(seenIds, key)
		end
	end
	while #seenIds > MAX_DIALOGUE_SEEN do
		table.remove(seenIds, 1)
	end
	return {
		SeenGroupIds = seenIds,
	}
end

local function emptyElementSettlement(): ElementDungeonSettlement
	return {
		MatchId = "",
		WeekId = 0,
		RepeatGold = 0,
		PassXp = 0,
		OrbShortage = 0,
		DailyRewardId = 0,
		FirstRewardIds = "",
	}
end

local function toElementAreaRecord(value: any): ElementDungeonAreaRecord
	local source = toTable(value)
	local cleared = toFlagMap(source.Cleared)
	local claimed = toFlagMap(source.Claimed)
	-- 예전 저장본에는 Played 가 없습니다. 남아 있는 클리어·수령 기록으로 한 번 복원합니다.
	local played = source.Played == true or next(cleared) ~= nil or next(claimed) ~= nil
	return {
		WeekId = math.max(toInteger(source.WeekId, 0), 0),
		Cleared = cleared,
		Claimed = claimed,
		Played = played,
	}
end

local function toElementDungeons(value: any): ElementDungeonsData
	local source = toTable(value)
	local areas: { [string]: ElementDungeonAreaRecord } = {}
	for key, record in toTable(source.Areas) do
		if typeof(key) == "string" and typeof(record) == "table" then
			areas[key] = toElementAreaRecord(record)
		end
	end

	local settlement = toTable(source.LastSettlement)
	local defaults = emptyElementSettlement()
	return {
		Areas = areas,
		LastSettlement = {
			MatchId = if typeof(settlement.MatchId) == "string" then settlement.MatchId else defaults.MatchId,
			WeekId = math.max(toInteger(settlement.WeekId, defaults.WeekId), 0),
			RepeatGold = math.max(toInteger(settlement.RepeatGold, defaults.RepeatGold), 0),
			PassXp = math.max(toInteger(settlement.PassXp, defaults.PassXp), 0),
			OrbShortage = math.max(toInteger(settlement.OrbShortage, defaults.OrbShortage), 0),
			DailyRewardId = math.max(toInteger(settlement.DailyRewardId, defaults.DailyRewardId), 0),
			FirstRewardIds = if typeof(settlement.FirstRewardIds) == "string"
				then settlement.FirstRewardIds
				else defaults.FirstRewardIds,
		},
	}
end

local function legacyEnteredArea1Stage1(value: any): boolean
	local records = toTable(toTable(value).Records)
	local firstArea = records.FirstArea
	if typeof(firstArea) ~= "table" then
		return false
	end
	return (firstArea :: any).ActionDone == true
end

-- 예전 DeployUnit 안내의 완료 기록. Seen 이나 닫기만으로는 완료로 보지 않습니다.
local function legacyFirstUnitSummoned(value: any): boolean
	local records = toTable(toTable(value).Records)
	local deployUnit = records.DeployUnit
	if typeof(deployUnit) ~= "table" then
		return false
	end
	return (deployUnit :: any).ActionDone == true
end

local function unitIdFromKey(key: any): number?
	if typeof(key) ~= "string" or string.sub(key, 1, #UNIT_KEY_PREFIX) ~= UNIT_KEY_PREFIX then
		return nil
	end

	local unitId = tonumber(string.sub(key, #UNIT_KEY_PREFIX + 1))
	if unitId == nil or unitId ~= math.floor(unitId) or unitId <= 0 then
		return nil
	end

	return unitId
end

-- 필드가 없는 예전 저장은 가차로만 얻는 유닛을 가지고 있으면 이미 소환한 것으로 봅니다.
local function legacyFirstGachaSummoned(accountValue: any, unitsValue: any): boolean
	if accountValue == true then
		return true
	end
	if accountValue == false then
		return false
	end

	for key in toTable(unitsValue) do
		local unitId = unitIdFromKey(key)
		if unitId == nil then
			continue
		end
		local unit = UnitData.getUnit(unitId)
		if unit ~= nil and unit.UnitAcquisitionType == Enums.UnitAcquisitionType.Gacha then
			return true
		end
	end

	return false
end

local MAX_REWARD_FLY_PENDING = 8
local MAX_REWARD_FLY_SEEN = 32

local function toRewardFlyGrant(value: any): RewardFlyGrant?
	if typeof(value) ~= "table" or not isNonEmptyString(value.Id) then
		return nil
	end
	return {
		Id = value.Id,
		Gold = math.max(toInteger(value.Gold, 0), 0),
		Orb = math.max(toInteger(value.Orb, 0), 0),
		PassXp = math.max(toInteger(value.PassXp, 0), 0),
		GoldBefore = toInteger(value.GoldBefore, -1),
		GoldAfter = toInteger(value.GoldAfter, -1),
		OrbBefore = toInteger(value.OrbBefore, -1),
		OrbAfter = toInteger(value.OrbAfter, -1),
	}
end

local function toRewardFlyState(value: any): RewardFlyState
	local source = toTable(value)
	local pending: { RewardFlyGrant } = {}
	for _, entry in ipairs(toTable(source.Pending)) do
		local grant = toRewardFlyGrant(entry)
		if grant ~= nil and (grant.Gold > 0 or grant.Orb > 0 or grant.PassXp > 0) then
			table.insert(pending, grant)
		end
	end
	while #pending > MAX_REWARD_FLY_PENDING do
		table.remove(pending, 1)
	end
	local seenIds: { string } = {}
	for _, id in ipairs(toTable(source.SeenIds)) do
		if isNonEmptyString(id) then
			table.insert(seenIds, id)
		end
	end
	while #seenIds > MAX_REWARD_FLY_SEEN do
		table.remove(seenIds, 1)
	end
	return {
		Pending = pending,
		SeenIds = seenIds,
	}
end

local function toRewardRevealEntry(value: any): RewardRevealEntry?
	if typeof(value) ~= "table" or not isNonEmptyString(value.Id) then
		return nil
	end
	local kind = value.Kind
	if kind ~= "Unit" and kind ~= "Fragment" then
		return nil
	end
	local unitId = toInteger(value.UnitId, 0)
	local amount = toInteger(value.Amount, 0)
	if unitId <= 0 or amount <= 0 then
		return nil
	end
	return {
		Id = value.Id,
		UnitId = unitId,
		Kind = kind,
		Amount = amount,
		IsNew = kind == "Unit",
	}
end

local function toRewardRevealState(value: any): RewardRevealState
	local source = toTable(value)
	local pending: { RewardRevealEntry } = {}
	local seen: { [string]: boolean } = {}
	for _, entry in ipairs(toTable(source.Pending)) do
		local parsed = toRewardRevealEntry(entry)
		if parsed ~= nil and seen[parsed.Id] ~= true then
			seen[parsed.Id] = true
			table.insert(pending, parsed)
		end
	end
	while #pending > PlayerDataSchema.MAX_REWARD_REVEAL do
		table.remove(pending, 1)
	end
	return {
		Pending = pending,
	}
end

local function toSweepBonusList(value: any): { SweepBonus }
	local bonus: { SweepBonus } = {}
	if typeof(value) ~= "table" then
		return bonus
	end
	for _, entry in value do
		if typeof(entry) ~= "table" then
			continue
		end
		local rewardId = toInteger(entry.Id, 0)
		local kind = entry.Kind
		if rewardId > 0 and (kind == "Clear" or kind == "Star" or kind == "Title") then
			table.insert(bonus, {
				Id = rewardId,
				Kind = kind,
			})
		end
	end
	return bonus
end

local function toSweepIdList(value: any): { number }
	local ids: { number } = {}
	if typeof(value) ~= "table" then
		return ids
	end
	for _, entry in value do
		local rewardId = toInteger(entry, 0)
		if rewardId > 0 then
			table.insert(ids, rewardId)
		end
	end
	return ids
end

local function toSweepReceipts(value: any): { SweepReceipt }
	local receipts: { SweepReceipt } = {}
	local seen: { [number]: boolean } = {}
	if typeof(value) ~= "table" then
		return receipts
	end
	for _, entry in value do
		if typeof(entry) ~= "table" then
			continue
		end
		local requestId = toInteger(entry.RequestId, 0)
		if requestId <= 0 or seen[requestId] then
			continue
		end
		seen[requestId] = true
		table.insert(receipts, {
			RequestId = requestId,
			AreaId = math.max(toInteger(entry.AreaId, 0), 0),
			Stage = math.max(toInteger(entry.Stage, 0), 0),
			Count = math.max(toInteger(entry.Count, 0), 0),
			Gold = math.max(toInteger(entry.Gold, 0), 0),
			PassXp = math.max(toInteger(entry.PassXp, 0), 0),
			OrbSpent = math.max(toInteger(entry.OrbSpent, 0), 0),
			Remaining = math.max(toInteger(entry.Remaining, 0), 0),
			Limit = math.max(toInteger(entry.Limit, 0), 0),
			DailyRewardIds = toSweepIdList(entry.DailyRewardIds),
			Bonus = toSweepBonusList(entry.Bonus),
		})
	end
	while #receipts > PlayerDataSchema.MAX_SWEEP_RECEIPTS do
		table.remove(receipts, 1)
	end
	return receipts
end

local function toPendingAutoEquipUnitIds(value: any): { number }
	local pending: { number } = {}
	local seen: { [number]: boolean } = {}
	if typeof(value) ~= "table" then
		return pending
	end
	for _, entry in ipairs(value) do
		if typeof(entry) ~= "number" then
			continue
		end
		local unitId = math.floor(entry)
		if unitId <= 0 or seen[unitId] == true then
			continue
		end
		seen[unitId] = true
		table.insert(pending, unitId)
		if #pending >= 8 then
			break
		end
	end
	return pending
end

local EMPTY_DECK: DeckData = {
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
}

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

-- 저장된 던전 덱만 남깁니다. 없는 지역은 빈 덱이며, 일반 덱을 복사하지 않습니다.
local function toElementDungeonDecks(value: any): { [string]: DeckData }
	local decks: { [string]: DeckData } = {}
	for key, record in toTable(value) do
		if typeof(key) == "string" and string.match(key, "^Area_%d+$") ~= nil then
			decks[key] = toDeckData(record, EMPTY_DECK)
		end
	end
	return decks
end

local MAX_RAID_SETTLED = 64

local function toRaidSettled(value: any): { RaidSettledEntry }
	local entries: { RaidSettledEntry } = {}
	local seen: { [string]: boolean } = {}
	for _, record in ipairs(toTable(value)) do
		if #entries >= MAX_RAID_SETTLED then
			break
		end
		if typeof(record) == "table" and isNonEmptyString(record.MatchId) and seen[record.MatchId] ~= true then
			seen[record.MatchId] = true
			table.insert(entries, {
				MatchId = record.MatchId,
				SettledAt = math.max(0, toInteger(record.SettledAt, 0)),
			})
		end
	end
	return entries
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

	local reconciled = {
		Version = PlayerDataSchema.VERSION,
		Account = {
			EquippedTitle = math.max(toInteger(account.EquippedTitle, defaults.Account.EquippedTitle), 0),
			AuraPower = math.max(toInteger(account.AuraPower, defaults.Account.AuraPower), 0),
			AuraType = toAuraType(account.AuraType, defaults.Account.AuraType),
			RewardIds = toCountMap(account.RewardIds),
			DailyClaimedRewards = toCountMap(account.DailyClaimedRewards),
			LastDailyReset = math.max(toInteger(account.LastDailyReset, defaults.Account.LastDailyReset), 0),
			LastRaidDailyReset = math.max(toInteger(account.LastRaidDailyReset, 0), 0),
			RaidDailyClaimedCount = math.clamp(toInteger(account.RaidDailyClaimedCount, 0), 0, 3),
			ProcessedReceipts = toFlagMap(account.ProcessedReceipts),
			FirstJoinDate = math.max(toInteger(account.FirstJoinDate, defaults.Account.FirstJoinDate), 0),
			LastLoginDate = math.max(toInteger(account.LastLoginDate, defaults.Account.LastLoginDate), 0),
			FreeOrb = math.max(toInteger(account.FreeOrb, defaults.Account.FreeOrb), 0),
			FreeOrbChargeStartUnix = math.max(
				toInteger(account.FreeOrbChargeStartUnix, defaults.Account.FreeOrbChargeStartUnix),
				0
			),
			LastStageClearMatchId = if typeof(account.LastStageClearMatchId) == "string"
				then account.LastStageClearMatchId
				else defaults.Account.LastStageClearMatchId,
			EnteredArea1Stage1 = account.EnteredArea1Stage1 == true or legacyEnteredArea1Stage1(source.Tutorial),
			FirstUnitSummoned = account.FirstUnitSummoned == true or legacyFirstUnitSummoned(source.Tutorial),
			FirstGachaSummoned = legacyFirstGachaSummoned(account.FirstGachaSummoned, source.Units),
			AcknowledgedTowerTier = math.max(
				toInteger(account.AcknowledgedTowerTier, defaults.Account.AcknowledgedTowerTier),
				0
			),
			SeenCardCycleGuide = account.SeenCardCycleGuide == true,
			SeenKeyboardGuide = account.SeenKeyboardGuide == true,
			PendingAutoEquipUnitIds = toPendingAutoEquipUnitIds(account.PendingAutoEquipUnitIds),
			SweepCount = math.max(toInteger(account.SweepCount, defaults.Account.SweepCount), 0),
			SweepDate = math.max(toInteger(account.SweepDate, defaults.Account.SweepDate), 0),
			SweepReceipts = toSweepReceipts(account.SweepReceipts),
			ReceiptOutbox = ReceiptAuditRules.reconcileOutbox(account.ReceiptOutbox),
			AnalyticsTotalDate = math.max(toInteger(account.AnalyticsTotalDate, defaults.Account.AnalyticsTotalDate), 0),
			AutoShownNotificationIds = toAutoShownNotificationIds(account.AutoShownNotificationIds),
			LevelSupportUnitId = math.max(toInteger(account.LevelSupportUnitId, 0), 0),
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
			RewardGranted = toFlagMap(achievements.RewardGranted),
			Unseen = toFlagMap(achievements.Unseen),
			Pending = toFlagMap(achievements.Pending),
			BadgeGranted = toFlagMap(achievements.BadgeGranted),
		},
		Units = toUnitsData(source.Units),
		Areas = toAreasData(normalizeAreasSource(source)),
		Pass = toPassState(pass),
		Shop = toShopState(source.Shop),
		RewardFly = toRewardFlyState(source.RewardFly),
		RewardReveal = toRewardRevealState(source.RewardReveal),
		Dialogue = toDialogueState(source.Dialogue),
		ElementDungeons = toElementDungeons(source.ElementDungeons),
		ElementDungeonDecks = toElementDungeonDecks(source.ElementDungeonDecks),
		Settings = {
			BGMVolume = math.clamp(toNumber(settings.BGMVolume, defaults.Settings.BGMVolume), 0, 1),
			SFXVolume = math.clamp(toNumber(settings.SFXVolume, defaults.Settings.SFXVolume), 0, 1),
			ShowDamageText = toBoolean(settings.ShowDamageText, defaults.Settings.ShowDamageText),
			ShowHealthNumbers = toBoolean(settings.ShowHealthNumbers, defaults.Settings.ShowHealthNumbers),
			ReducedVFX = toBoolean(settings.ReducedVFX, defaults.Settings.ReducedVFX),
		},
		Deck = toDeckData(source.Deck, defaults.Deck),
		RaidDeck = toDeckData(source.RaidDeck, EMPTY_DECK),
		RaidSettled = toRaidSettled(source.RaidSettled),
		AdminOps = AdminOperationRules.reconcileOps(source.AdminOps),
	}
	local supportId = reconciled.Account.LevelSupportUnitId
	if supportId > 0 and reconciled.Units[PlayerDataSchema.unitKey(supportId)] == nil then
		reconciled.Account.LevelSupportUnitId = 0
	end
	return reconciled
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
