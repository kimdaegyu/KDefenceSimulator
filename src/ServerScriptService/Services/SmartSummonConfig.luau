--!strict
--[[
	SmartSummonConfig
	Red SmartSummon의 공통 상수, 1~10단계 프로필, 현재 유닛 역할 오버라이드.
	ControlAbility는 판단만 바꾸며 HP, Damage, 에너지 수급, 소환 비용을 바꾸지 않습니다.
	Legacy는 Mode를 명시적으로 "Legacy"로 둔 경우에만 사용합니다.
]]

export type SummonMode = "Smart" | "Legacy"

export type AbilityProfile = {
	Ability: number,
	DecisionInterval: number,
	ReactionDelay: number,
	ExploreChance: number,
	PlanLength: number,
	ReserveEnergy: number,
}

export type AbilityFeatures = {
	UseRoles: boolean,
	PreferFrontline: boolean,
	ComboSave: boolean,
	CounterScore: boolean,
	ReserveEnergy: boolean,
	CounterPush: boolean,
	SpacingAndElement: boolean,
	Lookahead: boolean,
	UniformLegal: boolean,
	WaveBundle: boolean,
}

local SmartSummonConfig = {}

SmartSummonConfig.Mode = "Smart" :: SummonMode
SmartSummonConfig.RedMaxEnergy = 30
SmartSummonConfig.SchedulerInterval = 0.25
SmartSummonConfig.MinSummonGap = 0.5
SmartSummonConfig.BundleInterval = 0.2
SmartSummonConfig.ForecastHorizon = 8
SmartSummonConfig.DecisionBudgetMs = 8
SmartSummonConfig.MaxRedAliveUnits = 40
SmartSummonConfig.MaxCandidateOrders = 32
SmartSummonConfig.MaxPendingPlanOrders = 6
SmartSummonConfig.SnapshotHistorySeconds = 4
SmartSummonConfig.FailedCandidateRetrySeconds = 2
SmartSummonConfig.EnableFinalMinuteDefenseBias = true
SmartSummonConfig.FinalMinuteSeconds = 60
SmartSummonConfig.FinalMinuteMinAbility = 7
SmartSummonConfig.DefaultAdvantageDamageRate = 20
SmartSummonConfig.DefaultLightDarkDamageRate = 30
SmartSummonConfig.FormationGapMin = 4
SmartSummonConfig.FormationGapMax = 8
SmartSummonConfig.FormationDelayMin = 0.75
SmartSummonConfig.FormationDelayMax = 3
SmartSummonConfig.DefaultFormationDelay = 1
SmartSummonConfig.MaxFormationHorizon = 3
SmartSummonConfig.SaveDeadlineCap = 15
SmartSummonConfig.StateHoldSeconds = 1
SmartSummonConfig.DefendClearSeconds = 1
SmartSummonConfig.CounterPushWindow = 5
SmartSummonConfig.EmergencyEtaSeconds = 3
SmartSummonConfig.EmergencyTowerHpRatio = 0.4
SmartSummonConfig.DefenseProgressMax = 0.35
SmartSummonConfig.MidProgressMax = 0.65
SmartSummonConfig.DefensePowerRatio = 1.25
SmartSummonConfig.FrontlineHpRatio = 0.5
SmartSummonConfig.DensityCellSize = 8
SmartSummonConfig.WaveBundleMinAbility = 10
SmartSummonConfig.WaveBodyMin = 2
SmartSummonConfig.WaveBodyMax = 4
SmartSummonConfig.WaveOrderGap = 0.5
SmartSummonConfig.WaveLaunchWindow = 2
SmartSummonConfig.WaveSearchLimit = 16
SmartSummonConfig.WaveFinishTowerHpRatio = 0.15
SmartSummonConfig.ElementalReserveSeconds = 4
SmartSummonConfig.ElementalSpawnWindowSeconds = 5
SmartSummonConfig.ElementalSpawnMaxBodiesPerWindow = 3
SmartSummonConfig.TowerProximityRatio = 0.25
SmartSummonConfig.TacticalStateHold = 0.75
SmartSummonConfig.OpeningSiegeBodies = 3
SmartSummonConfig.PreferredRangedBodies = 2
SmartSummonConfig.MinimumRangedBodies = 1
SmartSummonConfig.SiegePerSupport = 3
SmartSummonConfig.SupportJoinSeconds = 6
SmartSummonConfig.FocusEnergyMin = 20
SmartSummonConfig.FocusEnergyMax = 30
SmartSummonConfig.OpeningEnergyTargetMin = 20
SmartSummonConfig.OpeningEnergyTargetMax = 30
SmartSummonConfig.EmergencyClearHpRatio = 0.60
SmartSummonConfig.EmergencyClearRadiusStuds = 10
SmartSummonConfig.EmergencyClearEnemyCount = 3
SmartSummonConfig.EmergencyClearReleaseSeconds = 0.5
SmartSummonConfig.InterceptMaxAttackers = 1
SmartSummonConfig.InterceptJoinSeconds = 4
SmartSummonConfig.InterceptHitSeconds = 1
SmartSummonConfig.FocusOrderCap = 10
SmartSummonConfig.FocusBodyCap = 12
SmartSummonConfig.FocusSaveMax = 30
SmartSummonConfig.JoinLeadSeconds = 0.35
SmartSummonConfig.DefenseSafetyMargin = 1

local DEFENSIVE_ELEMENTAL_IDS: { [number]: boolean } = {
	[1001] = true,
	[1002] = true,
	[1003] = true,
	[1004] = true,
	[1005] = true,
}

local PROFILES: { AbilityProfile } = {
	{ Ability = 1, DecisionInterval = 2.0, ReactionDelay = 2.0, ExploreChance = 1, PlanLength = 1, ReserveEnergy = 0 },
	{ Ability = 2, DecisionInterval = 1.75, ReactionDelay = 1.75, ExploreChance = 0.45, PlanLength = 1, ReserveEnergy = 0 },
	{ Ability = 3, DecisionInterval = 1.5, ReactionDelay = 1.5, ExploreChance = 0.35, PlanLength = 2, ReserveEnergy = 0 },
	{ Ability = 4, DecisionInterval = 1.25, ReactionDelay = 1.25, ExploreChance = 0.28, PlanLength = 2, ReserveEnergy = 0 },
	{ Ability = 5, DecisionInterval = 1.0, ReactionDelay = 1.0, ExploreChance = 0.22, PlanLength = 2, ReserveEnergy = 0 },
	{ Ability = 6, DecisionInterval = 1.0, ReactionDelay = 0.75, ExploreChance = 0.16, PlanLength = 2, ReserveEnergy = 2 },
	{ Ability = 7, DecisionInterval = 0.75, ReactionDelay = 0.75, ExploreChance = 0.12, PlanLength = 4, ReserveEnergy = 3 },
	{ Ability = 8, DecisionInterval = 0.75, ReactionDelay = 0.5, ExploreChance = 0.08, PlanLength = 4, ReserveEnergy = 3 },
	{ Ability = 9, DecisionInterval = 0.5, ReactionDelay = 0.5, ExploreChance = 0.05, PlanLength = 5, ReserveEnergy = 3 },
	{ Ability = 10, DecisionInterval = 0.5, ReactionDelay = 0.25, ExploreChance = 0, PlanLength = 6, ReserveEnergy = 3 },
}

-- 현재 10종의 주 역할. 새 유닛은 자동 분류를 사용합니다.
local PRIMARY_ROLE_OVERRIDES: { [number]: string } = {
	[101] = "Frontline",
	[102] = "FireSupport",
	[103] = "Frontline",
	[104] = "Swarm",
	[105] = "RangedDamage",
	[106] = "Siege",
	[107] = "FireSupport",
}

function SmartSummonConfig.getProfile(ability: number): AbilityProfile?
	return PROFILES[ability]
end

function SmartSummonConfig.getProfiles(): { AbilityProfile }
	return PROFILES
end

function SmartSummonConfig.getPrimaryRoleOverride(unitId: number): string?
	return PRIMARY_ROLE_OVERRIDES[unitId]
end

function SmartSummonConfig.isDefensiveElemental(unitId: number): boolean
	return DEFENSIVE_ELEMENTAL_IDS[unitId] == true
end

function SmartSummonConfig.getFeatures(ability: number): AbilityFeatures
	return {
		UseRoles = ability >= 2,
		PreferFrontline = ability >= 3,
		ComboSave = ability >= 3,
		CounterScore = ability >= 5,
		ReserveEnergy = ability >= 6,
		CounterPush = ability >= 7,
		SpacingAndElement = ability >= 8,
		Lookahead = ability >= 9,
		UniformLegal = ability <= 1,
		WaveBundle = ability >= SmartSummonConfig.WaveBundleMinAbility,
	}
end

return SmartSummonConfig
