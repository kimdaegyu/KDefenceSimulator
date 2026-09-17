--!strict
--[[
	IngameConstants
	역할: 인게임 매치에서만 쓰는 상수. 계정/로비 데이터와 분리합니다.
]]

export type EnergyConstants = {
	-- 인게임 시작 시 유저에게 최초 지급하는 에너지
	Starting: number,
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

local IngameConstants = {}

IngameConstants.Energy = {
	Starting = 1,
} :: EnergyConstants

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

return IngameConstants
