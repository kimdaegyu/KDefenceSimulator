--!strict
--[[
	IngameConstants
	역할: 인게임 매치에서만 쓰는 상수. 계정/로비 데이터와 분리합니다.
]]

export type EnergyConstants = {
	-- 인게임 시작 시 유저에게 최초 지급하는 에너지
	Starting: number,
	-- AreaType=Normal 스테이지: 해당 초마다 에너지 1 충전
	NormalPhase1EnergyGetSec: number,
	NormalPhase2EnergyGetSec: number,
	NormalPhase3EnergyGetSec: number,
}

export type MapPhaseConstants = {
	Count: number,
}

export type PhaseCameraConstants = {
	FieldOfView: number,
	CameraX: number,
	CameraY: number,
	FocusX: number,
	FocusY: number,
	-- Phase 가운데 X. 캐릭터 자동 이동 목표와 동일합니다.
	CenterX: number,
	-- Phase1, Phase2, Phase3 의 기준 Camera/Focus Z 이자 가운데 Z.
	PhaseZ: { number },
	-- 기준 Z 에서 이 거리 안에서는 카메라를 따라가지 않습니다.
	DeadZone: number,
}

export type TeamYawDegrees = {
	Blue: number,
	Red: number,
}

export type FlyConstants = {
	-- Fly 유닛 월드 Y. 지형 높이와 무관하게 고정합니다.
	Height: number,
	-- 이동/대기 시 Orientation.X. 하늘에서 약간 아래를 내려 봅니다.
	MovePitchDegrees: number,
}

export type TowerCollapseConstants = {
	DurationSeconds: number,
	TargetY: number,
	ShakeStuds: number,
	ShakeCycles: number,
}

export type VFXConstants = {
	TowerDestroy: string,
	UnitDestroy: string,
}

export type StudioTestConstants = {
	Enabled: boolean,
	AreaId: number,
	Stage: number,
}

export type ProjectileConstants = {
	FallbackSpeed: number,
	UseUnreliableRemote: boolean,
	RemoteName: string,
	MinFlightTime: number,
	TargetHeightOffset: number,
	-- Trail 길이 ≈ Lifetime * 속도. 짧게 하려면 이 값을 줄입니다.
	TrailLifetime: number,
	TrailMaxLength: number,
}

export type OrbConstants = {
	-- StageClear 시 구슬 1개 소모 시 AreaStageDataSheet.RewardGold 에 곱하는 배율
	ClearGoldMultiplier: number,
}

local IngameConstants = {}

IngameConstants.Energy = {
	Starting = 1,
	NormalPhase1EnergyGetSec = 3,
	NormalPhase2EnergyGetSec = 2,
	NormalPhase3EnergyGetSec = 1,
} :: EnergyConstants

IngameConstants.MapPhase = {
	Count = 3,
} :: MapPhaseConstants

IngameConstants.PhaseCamera = {
	FieldOfView = 72,
	CameraX = -28,
	CameraY = 25,
	FocusX = -13,
	FocusY = 15,
	CenterX = 0,
	PhaseZ = { 15, -187, -389 },
	DeadZone = 15,
} :: PhaseCameraConstants

IngameConstants.TeamYawDegrees = {
	Blue = 0,
	Red = 180,
} :: TeamYawDegrees

IngameConstants.Fly = {
	Height = 5,
	MovePitchDegrees = -30,
} :: FlyConstants

IngameConstants.VFX = {
	TowerDestroy = "TowerDestroy",
	UnitDestroy = "UnitDestroy",
} :: VFXConstants

IngameConstants.TowerCollapse = {
	DurationSeconds = 1,
	TargetY = -4.0,
	ShakeStuds = 1.25,
	ShakeCycles = 12,
} :: TowerCollapseConstants

-- Studio 단독 실행 시 Lobby TeleportData 대신 사용합니다.
IngameConstants.StudioTest = {
	Enabled = true,
	AreaId = 1,
	Stage = 1,
} :: StudioTestConstants

IngameConstants.Projectile = {
	FallbackSpeed = 20,
	UseUnreliableRemote = false,
	RemoteName = "ProjectileVisualEvent",
	MinFlightTime = 0.05,
	TargetHeightOffset = 2,
	TrailLifetime = 0.03,
	TrailMaxLength = 2,
} :: ProjectileConstants

IngameConstants.Orb = {
	ClearGoldMultiplier = 10,
} :: OrbConstants

return IngameConstants
