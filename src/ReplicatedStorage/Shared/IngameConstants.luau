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

export type VFXConstants = {
	TowerDestroy: string,
	UnitDestroy: string,
}

export type StudioTestConstants = {
	Enabled: boolean,
	AreaId: number,
	Stage: number,
}

local IngameConstants = {}

IngameConstants.Energy = {
	Starting = 1,
} :: EnergyConstants

IngameConstants.TeamYawDegrees = {
	Blue = 0,
	Red = 180,
} :: TeamYawDegrees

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

return IngameConstants
