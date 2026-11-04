--!strict
--[[
	Enums
	역할: 데이터시트(CSV) 문자열 값과 1:1로 대응하는 Enum 정의 및 파싱 함수 모음.
	      CSV에 새 타입 값을 추가할 때 이 모듈의 정의·파서도 함께 갱신하세요.
]]

export type AttackType = "All" | "Ground" | "Tower"
export type MoveType = "Base" | "Fix" | "Walk" | "Fly" | "Fire" | "Collision"
export type TeamType = "Blue" | "Red"
export type UnitState = "Idle" | "Moving" | "Attacking" | "Dead" | "Stunned"
export type BaseTowerType = "MainTower" | "Unit" | "NormalTower"
export type SummonPositionType = "RedPosition" | "BluePosition"
export type RangeType = "Melee" | "Ranged"
export type DamageType = "Single" | "Multi" | "TargetMulti"
export type Grade = "Common" | "Rare" | "Epic" | "Legendary" | "Champion"
export type MatchPhase = "Preparation" | "Playing" | "Ended"
export type AreaType = "Normal" | "Event" | "Night" | "Element" | "Raid"
export type UnitAcquisitionType = "Default" | "StageReward" | "GoldPurchase" | "RobuxPurchase" | "Gacha"
export type GachaCondition = "Never" | "Always" | "OwnedOnly"
export type RewardType = "Item" | "Unit"
export type AuraType = "AttackBonus" | "AttackSpeedBonus" | "DamageReduction" | "HealthRegen"
export type ElementType = "None" | "Fire" | "Water" | "Lightning" | "Nature" | "Earth" | "Light" | "Dark"
export type VFXQuality = "Low" | "Medium" | "High"
export type SoundCategory = "BGM" | "UI" | "System" | "Combat" | "BossSpawned"
export type SoundSpatialMode = "Global2D" | "World3D"
export type SoundKey =
	"BgmLobby"
	| "BgmMatch"
	| "BgmFever"
	| "UIClick"
	| "UIOpen"
	| "UIClose"
	| "UIConfirm"
	| "UIError"
	| "Reward"
	| "Upgrade"
	| "MatchReady"
	| "MatchStart"
	| "FeverStart"
	| "MatchVictory"
	| "MatchDefeat"
	| "TowerDanger"
	| "UnitSummon"
	| "UnitAttackMelee"
	| "UnitAttackRanged"
	| "UnitHit"
	| "UnitDeath"
	| "TowerHit"
	| "TowerDestroy"
	| "ImpactFire"
	| "ImpactWater"
	| "ImpactLightning"
	| "ImpactNature"
	| "ImpactEarth"
	| "ImpactLight"
	| "ImpactDark"
	| "GachaGather"
	| "GachaParticles"
	| "GachaRain"
	| "GachaBurst"
	| "GachaPortrait"
	| "TowerTierUp"
	| "BossSpawned2"
	| "BossSpawned1"
	| "BossSpawned"
	| "RaidFocusSoon"
	| "RaidFocusWatch"

local Enums = {}

-- 공격 타입: 타겟팅 가능한 대상 범위
Enums.AttackType = {
	All = "All" :: AttackType, -- 모두 타겟팅 가능
	Ground = "Ground" :: AttackType, -- Fly 제외 타겟팅 가능
	Tower = "Tower" :: AttackType, -- Base, Fix 만 타겟팅 가능
}

-- 이동 타입: 배치·이동 AI 동작 방식
Enums.MoveType = {
	Base = "Base" :: MoveType, -- 지정된 본진(BasePoints) 중 한 곳에 배치
	Fix = "Fix" :: MoveType, -- 소환 위치에 고정 (이동 없음)
	Walk = "Walk" :: MoveType, -- 상대 MainTower 좌표를 향해 지상 이동
	Fly = "Fly" :: MoveType, -- 경로 무시, Y=5 공중 고도 유지 직선 이동
	Fire = "Fire" :: MoveType, -- 경로 무시, 목표를 향해 포물선 이동
	Collision = "Collision" :: MoveType, -- 지상 접근 후 타겟 몸통으로 돌진하고 한 번 충돌한다
}

-- 팀 타입: Blue(아군), Red(적군)
Enums.TeamType = {
	Blue = "Blue" :: TeamType,
	Red = "Red" :: TeamType,
}

-- 유닛 상태: 대기, 이동, 공격, 사망, 기절
Enums.UnitState = {
	Idle = "Idle" :: UnitState,
	Moving = "Moving" :: UnitState,
	Attacking = "Attacking" :: UnitState,
	Dead = "Dead" :: UnitState,
	Stunned = "Stunned" :: UnitState,
}

-- 타워/소환 배치 타입
Enums.BaseTowerType = {
	MainTower = "MainTower" :: BaseTowerType, -- Phase 별 Main 타워 위치
	Unit = "Unit" :: BaseTowerType, -- SummonPosition 기준 유닛 소환
	NormalTower = "NormalTower" :: BaseTowerType, -- 인게임 시작 후 배치되는 타워
}

-- 소환 위치 타입: Phase 별 팀 Position
Enums.SummonPositionType = {
	RedPosition = "RedPosition" :: SummonPositionType,
	BluePosition = "BluePosition" :: SummonPositionType,
}

-- 사거리 타입: 근거리 / 원거리
Enums.RangeType = {
	Melee = "Melee" :: RangeType, -- 근거리
	Ranged = "Ranged" :: RangeType, -- 원거리
}

-- 데미지 타입: 단일 / 공격자 중심 광역 / 피격 대상 중심 광역
Enums.DamageType = {
	Single = "Single" :: DamageType, -- 단일 데미지
	Multi = "Multi" :: DamageType, -- 공격자 중심 광역 데미지
	TargetMulti = "TargetMulti" :: DamageType, -- 피격 대상 중심 광역. RangeType=Melee 만 설정
}

-- 매치 진행 단계: 준비(3분 타이머 시작 전) → 진행 → 종료
Enums.MatchPhase = {
	Preparation = "Preparation" :: MatchPhase,
	Playing = "Playing" :: MatchPhase,
	Ended = "Ended" :: MatchPhase,
}

-- 유닛 등급: GradeDataSheet.Id
Enums.Grade = {
	Common = "Common" :: Grade,
	Rare = "Rare" :: Grade,
	Epic = "Epic" :: Grade,
	Legendary = "Legendary" :: Grade,
	Champion = "Champion" :: Grade,
}

-- 지역 타입: 일반 / 이벤트 / 나이트 / 속성 던전 / 레이드 던전
Enums.AreaType = {
	Normal = "Normal" :: AreaType,
	Event = "Event" :: AreaType,
	Night = "Night" :: AreaType,
	Element = "Element" :: AreaType,
	Raid = "Raid" :: AreaType,
}

-- 유닛 획득 타입
Enums.UnitAcquisitionType = {
	Default = "Default" :: UnitAcquisitionType, -- 기본 지급
	StageReward = "StageReward" :: UnitAcquisitionType, -- 스테이지 별 획득 보상
	GoldPurchase = "GoldPurchase" :: UnitAcquisitionType, -- 골드 구매
	RobuxPurchase = "RobuxPurchase" :: UnitAcquisitionType, -- 로벅스 구매
	Gacha = "Gacha" :: UnitAcquisitionType, -- 가챠 획득
}

-- 가차 포함 조건. UnitDataSheet.GachaCondition
-- Never: 풀에서 제외. 예) 139 로벅스 유닛, 기본 지급 유닛
-- Always: 보유 여부와 관계없이 포함. 예) 125, 일반 가차 대상, 신규 Epic
-- OwnedOnly: 이미 보유한 경우에만 포함. 예) 103, 132
Enums.GachaCondition = {
	Never = "Never" :: GachaCondition,
	Always = "Always" :: GachaCondition,
	OwnedOnly = "OwnedOnly" :: GachaCondition,
}

-- 보상 타입
Enums.RewardType = {
	Item = "Item" :: RewardType, -- 아이템. RewardId = ItemDataSheet.Id, RewardValue = 수량
	Unit = "Unit" :: RewardType, -- 유닛. RewardValue = UnitDataSheet.Id
}

-- 오오라 타입
Enums.AuraType = {
	AttackBonus = "AttackBonus" :: AuraType, -- 추가 공격력 n% 증가
	AttackSpeedBonus = "AttackSpeedBonus" :: AuraType, -- 공격 속도 n% 증가
	DamageReduction = "DamageReduction" :: AuraType, -- 데미지 감소 n%
	HealthRegen = "HealthRegen" :: AuraType, -- 1초마다 시트 HealthRegen 만큼 HP 회복
}

-- 속성 타입: 전투 속성 및 VFX 표현에 공통 사용
Enums.ElementTypes = {
	None = "None" :: ElementType,
	Fire = "Fire" :: ElementType,
	Water = "Water" :: ElementType,
	Lightning = "Lightning" :: ElementType,
	Nature = "Nature" :: ElementType,
	Earth = "Earth" :: ElementType,
	Light = "Light" :: ElementType,
	Dark = "Dark" :: ElementType,
} :: { [string]: ElementType }

Enums.AllElementTypes = {
	"None" :: ElementType,
	"Fire" :: ElementType,
	"Water" :: ElementType,
	"Lightning" :: ElementType,
	"Nature" :: ElementType,
	"Earth" :: ElementType,
	"Light" :: ElementType,
	"Dark" :: ElementType,
} :: { ElementType }

-- VFX 품질
Enums.VFXQualities = {
	Low = "Low" :: VFXQuality,
	Medium = "Medium" :: VFXQuality,
	High = "High" :: VFXQuality,
}

Enums.AllVFXQualities = {
	"Low" :: VFXQuality,
	"Medium" :: VFXQuality,
	"High" :: VFXQuality,
} :: { VFXQuality }

Enums.SoundCategory = {
	BGM = "BGM" :: SoundCategory,
	UI = "UI" :: SoundCategory,
	System = "System" :: SoundCategory,
	Combat = "Combat" :: SoundCategory,
	BossSpawned = "BossSpawned" :: SoundCategory,
}

Enums.SoundSpatialMode = {
	Global2D = "Global2D" :: SoundSpatialMode,
	World3D = "World3D" :: SoundSpatialMode,
}

Enums.SoundKey = {
	BgmLobby = "BgmLobby" :: SoundKey,
	BgmMatch = "BgmMatch" :: SoundKey,
	BgmFever = "BgmFever" :: SoundKey,
	UIClick = "UIClick" :: SoundKey,
	UIOpen = "UIOpen" :: SoundKey,
	UIClose = "UIClose" :: SoundKey,
	UIConfirm = "UIConfirm" :: SoundKey,
	UIError = "UIError" :: SoundKey,
	Reward = "Reward" :: SoundKey,
	Upgrade = "Upgrade" :: SoundKey,
	MatchReady = "MatchReady" :: SoundKey,
	MatchStart = "MatchStart" :: SoundKey,
	FeverStart = "FeverStart" :: SoundKey,
	MatchVictory = "MatchVictory" :: SoundKey,
	MatchDefeat = "MatchDefeat" :: SoundKey,
	TowerDanger = "TowerDanger" :: SoundKey,
	UnitSummon = "UnitSummon" :: SoundKey,
	UnitAttackMelee = "UnitAttackMelee" :: SoundKey,
	UnitAttackRanged = "UnitAttackRanged" :: SoundKey,
	UnitHit = "UnitHit" :: SoundKey,
	UnitDeath = "UnitDeath" :: SoundKey,
	TowerHit = "TowerHit" :: SoundKey,
	TowerDestroy = "TowerDestroy" :: SoundKey,
	ImpactFire = "ImpactFire" :: SoundKey,
	ImpactWater = "ImpactWater" :: SoundKey,
	ImpactLightning = "ImpactLightning" :: SoundKey,
	ImpactNature = "ImpactNature" :: SoundKey,
	ImpactEarth = "ImpactEarth" :: SoundKey,
	ImpactLight = "ImpactLight" :: SoundKey,
	ImpactDark = "ImpactDark" :: SoundKey,
	GachaGather = "GachaGather" :: SoundKey,
	GachaParticles = "GachaParticles" :: SoundKey,
	GachaRain = "GachaRain" :: SoundKey,
	GachaBurst = "GachaBurst" :: SoundKey,
	GachaPortrait = "GachaPortrait" :: SoundKey,
	TowerTierUp = "TowerTierUp" :: SoundKey,
	BossSpawned2 = "BossSpawned2" :: SoundKey,
	BossSpawned1 = "BossSpawned1" :: SoundKey,
	BossSpawned = "BossSpawned" :: SoundKey,
	RaidFocusSoon = "RaidFocusSoon" :: SoundKey,
	RaidFocusWatch = "RaidFocusWatch" :: SoundKey,
}

local VALID_ATTACK_TYPES: { [string]: AttackType } = {
	All = "All",
	Ground = "Ground",
	Tower = "Tower",
}

local VALID_MOVE_TYPES: { [string]: MoveType } = {
	Base = "Base",
	Fix = "Fix",
	Walk = "Walk",
	Fly = "Fly",
	Fire = "Fire",
	Collision = "Collision",
}

local VALID_TEAM_TYPES: { [string]: TeamType } = {
	Blue = "Blue",
	Red = "Red",
}

local VALID_UNIT_STATES: { [string]: UnitState } = {
	Idle = "Idle",
	Moving = "Moving",
	Attacking = "Attacking",
	Dead = "Dead",
	Stunned = "Stunned",
}

local VALID_BASE_TOWER_TYPES: { [string]: BaseTowerType } = {
	MainTower = "MainTower",
	Unit = "Unit",
	NormalTower = "NormalTower",
}

local VALID_SUMMON_POSITION_TYPES: { [string]: SummonPositionType } = {
	RedPosition = "RedPosition",
	BluePosition = "BluePosition",
}

local VALID_RANGE_TYPES: { [string]: RangeType } = {
	Melee = "Melee",
	Ranged = "Ranged",
}

local VALID_DAMAGE_TYPES: { [string]: DamageType } = {
	Single = "Single",
	Multi = "Multi",
	TargetMulti = "TargetMulti",
}

local VALID_GRADES: { [string]: Grade } = {
	Common = "Common",
	Rare = "Rare",
	Epic = "Epic",
	Legendary = "Legendary",
	Champion = "Champion",
}

local VALID_AREA_TYPES: { [string]: AreaType } = {
	Normal = "Normal",
	Event = "Event",
	Night = "Night",
	Element = "Element",
	Raid = "Raid",
}

local VALID_UNIT_ACQUISITION_TYPES: { [string]: UnitAcquisitionType } = {
	Default = "Default",
	StageReward = "StageReward",
	GoldPurchase = "GoldPurchase",
	RobuxPurchase = "RobuxPurchase",
	Gacha = "Gacha",
}

local VALID_GACHA_CONDITIONS: { [string]: GachaCondition } = {
	Never = "Never",
	Always = "Always",
	OwnedOnly = "OwnedOnly",
}

local VALID_REWARD_TYPES: { [string]: RewardType } = {
	Item = "Item",
	Unit = "Unit",
}

local VALID_AURA_TYPES: { [string]: AuraType } = {
	AttackBonus = "AttackBonus",
	AttackSpeedBonus = "AttackSpeedBonus",
	DamageReduction = "DamageReduction",
	HealthRegen = "HealthRegen",
}

local VALID_ELEMENT_TYPES: { [string]: ElementType } = {
	None = "None",
	Fire = "Fire",
	Water = "Water",
	Lightning = "Lightning",
	Nature = "Nature",
	Earth = "Earth",
	Light = "Light",
	Dark = "Dark",
}

local VALID_VFX_QUALITIES: { [string]: VFXQuality } = {
	Low = "Low",
	Medium = "Medium",
	High = "High",
}

local VALID_SOUND_CATEGORIES: { [string]: SoundCategory } = {
	BGM = "BGM",
	UI = "UI",
	System = "System",
	Combat = "Combat",
	BossSpawned = "BossSpawned",
}

local VALID_SOUND_SPATIAL_MODES: { [string]: SoundSpatialMode } = {
	Global2D = "Global2D",
	World3D = "World3D",
}

local VALID_SOUND_KEYS: { [string]: SoundKey } = {
	BgmLobby = "BgmLobby",
	BgmMatch = "BgmMatch",
	BgmFever = "BgmFever",
	UIClick = "UIClick",
	UIOpen = "UIOpen",
	UIClose = "UIClose",
	UIConfirm = "UIConfirm",
	UIError = "UIError",
	Reward = "Reward",
	Upgrade = "Upgrade",
	MatchReady = "MatchReady",
	MatchStart = "MatchStart",
	FeverStart = "FeverStart",
	MatchVictory = "MatchVictory",
	MatchDefeat = "MatchDefeat",
	TowerDanger = "TowerDanger",
	UnitSummon = "UnitSummon",
	UnitAttackMelee = "UnitAttackMelee",
	UnitAttackRanged = "UnitAttackRanged",
	UnitHit = "UnitHit",
	UnitDeath = "UnitDeath",
	TowerHit = "TowerHit",
	TowerDestroy = "TowerDestroy",
	ImpactFire = "ImpactFire",
	ImpactWater = "ImpactWater",
	ImpactLightning = "ImpactLightning",
	ImpactNature = "ImpactNature",
	ImpactEarth = "ImpactEarth",
	ImpactLight = "ImpactLight",
	ImpactDark = "ImpactDark",
	GachaGather = "GachaGather",
	GachaParticles = "GachaParticles",
	GachaRain = "GachaRain",
	GachaBurst = "GachaBurst",
	GachaPortrait = "GachaPortrait",
	TowerTierUp = "TowerTierUp",
	BossSpawned2 = "BossSpawned2",
	BossSpawned1 = "BossSpawned1",
	BossSpawned = "BossSpawned",
	RaidFocusSoon = "RaidFocusSoon",
	RaidFocusWatch = "RaidFocusWatch",
}

function Enums.parseAttackType(value: string): AttackType?
	return VALID_ATTACK_TYPES[value]
end

function Enums.parseMoveType(value: string): MoveType?
	return VALID_MOVE_TYPES[value]
end

function Enums.parseTeamType(value: string): TeamType?
	return VALID_TEAM_TYPES[value]
end

function Enums.parseUnitState(value: string): UnitState?
	return VALID_UNIT_STATES[value]
end

function Enums.parseBaseTowerType(value: string): BaseTowerType?
	return VALID_BASE_TOWER_TYPES[value]
end

function Enums.parseSummonPositionType(value: string): SummonPositionType?
	return VALID_SUMMON_POSITION_TYPES[value]
end

function Enums.parseRangeType(value: string): RangeType?
	return VALID_RANGE_TYPES[value]
end

function Enums.parseDamageType(value: string): DamageType?
	return VALID_DAMAGE_TYPES[value]
end

function Enums.parseGrade(value: string): Grade?
	return VALID_GRADES[value]
end

function Enums.parseAreaType(value: string): AreaType?
	return VALID_AREA_TYPES[value]
end

function Enums.parseUnitAcquisitionType(value: string): UnitAcquisitionType?
	return VALID_UNIT_ACQUISITION_TYPES[value]
end

function Enums.parseGachaCondition(value: string): GachaCondition?
	return VALID_GACHA_CONDITIONS[value]
end

function Enums.parseRewardType(value: string): RewardType?
	return VALID_REWARD_TYPES[value]
end

function Enums.parseAuraType(value: string): AuraType?
	return VALID_AURA_TYPES[value]
end

function Enums.parseElementType(value: string): ElementType?
	return VALID_ELEMENT_TYPES[value]
end

function Enums.parseVFXQuality(value: string): VFXQuality?
	return VALID_VFX_QUALITIES[value]
end

function Enums.parseSoundCategory(value: string): SoundCategory?
	return VALID_SOUND_CATEGORIES[value]
end

function Enums.parseSoundSpatialMode(value: string): SoundSpatialMode?
	return VALID_SOUND_SPATIAL_MODES[value]
end

function Enums.parseSoundKey(value: string): SoundKey?
	return VALID_SOUND_KEYS[value]
end

function Enums.getOpposingTeamType(teamType: TeamType): TeamType
	if teamType == "Blue" then
		return "Red"
	end

	return "Blue"
end

return Enums
