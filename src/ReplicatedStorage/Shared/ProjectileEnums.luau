--!strict
--[[
	ProjectileEnums
	역할: 투사체 시각/이동/판정 관련 Enum. 문자열 리터럴 비교 대신 이 모듈을 사용합니다.
]]

export type ProjectileShapeType = "None" | "Arrow" | "Orb" | "Bolt"
export type ProjectileMoveType = "Linear" | "Arc" | "Homing"
export type ProjectileImpactMode = "Target" | "Position" | "Raycast"
export type ProjectileRotationMode = "FaceVelocity" | "FaceTarget" | "Fixed" | "Spin"

local ProjectileEnums = {}

ProjectileEnums.ShapeType = {
	None = "None" :: ProjectileShapeType,
	Arrow = "Arrow" :: ProjectileShapeType,
	Orb = "Orb" :: ProjectileShapeType,
	Bolt = "Bolt" :: ProjectileShapeType,
}

ProjectileEnums.MoveType = {
	Linear = "Linear" :: ProjectileMoveType,
	Arc = "Arc" :: ProjectileMoveType,
	Homing = "Homing" :: ProjectileMoveType,
}

ProjectileEnums.ImpactMode = {
	Target = "Target" :: ProjectileImpactMode,
	Position = "Position" :: ProjectileImpactMode,
	Raycast = "Raycast" :: ProjectileImpactMode,
}

ProjectileEnums.RotationMode = {
	FaceVelocity = "FaceVelocity" :: ProjectileRotationMode,
	FaceTarget = "FaceTarget" :: ProjectileRotationMode,
	Fixed = "Fixed" :: ProjectileRotationMode,
	Spin = "Spin" :: ProjectileRotationMode,
}

local VALID_SHAPE: { [string]: ProjectileShapeType } = {
	None = "None",
	Arrow = "Arrow",
	Orb = "Orb",
	Bolt = "Bolt",
}

local VALID_MOVE: { [string]: ProjectileMoveType } = {
	Linear = "Linear",
	Arc = "Arc",
	Homing = "Homing",
}

local VALID_IMPACT: { [string]: ProjectileImpactMode } = {
	Target = "Target",
	Position = "Position",
	Raycast = "Raycast",
}

local VALID_ROTATION: { [string]: ProjectileRotationMode } = {
	FaceVelocity = "FaceVelocity",
	FaceTarget = "FaceTarget",
	Fixed = "Fixed",
	Spin = "Spin",
}

function ProjectileEnums.parseShapeType(value: string): ProjectileShapeType?
	return VALID_SHAPE[value]
end

function ProjectileEnums.parseMoveType(value: string): ProjectileMoveType?
	return VALID_MOVE[value]
end

function ProjectileEnums.parseImpactMode(value: string): ProjectileImpactMode?
	return VALID_IMPACT[value]
end

function ProjectileEnums.parseRotationMode(value: string): ProjectileRotationMode?
	return VALID_ROTATION[value]
end

return ProjectileEnums
