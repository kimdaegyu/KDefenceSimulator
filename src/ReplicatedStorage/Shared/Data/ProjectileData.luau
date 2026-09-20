--!strict
--[[
	ProjectileData
	역할: 투사체 Visual Config. ProjectileDataSheet에서 로드합니다.
	      공용 ElementType 사용. 전투 속성은 UnitData.ElementType 에서 별도로 결정합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))
local ProjectileEnums = require(Shared:WaitForChild("ProjectileEnums"))

export type ProjectileStats = {
	Id: number,
	Key: string,
	ShapeType: ProjectileEnums.ProjectileShapeType,
	ElementType: Enums.ElementType,
	MoveType: ProjectileEnums.ProjectileMoveType,
	ImpactMode: ProjectileEnums.ProjectileImpactMode,
	DefaultSpeed: number,
	ArcHeight: number,
	Scale: number,
	RotationMode: ProjectileEnums.ProjectileRotationMode,
	MaxLifeTime: number,
}

local LEGACY_KEY_MAP: { [string]: string } = {
	Arrow = "Arrow_Normal",
	Fireball = "Orb_Fire",
	Bomb = "Orb_AoE",
	Bullet = "Bolt_Normal",
}

local ProjectileData = {}

ProjectileData.ById = {} :: { [number]: ProjectileStats }
ProjectileData.ByKey = {} :: { [string]: ProjectileStats }

local function buildIndex()
	local rows = DataLoader.loadProjectileRows()
	for id, row in rows do
		local stats: ProjectileStats = {
			Id = id,
			Key = row.Key,
			ShapeType = row.ShapeType,
			ElementType = row.ElementType,
			MoveType = row.MoveType,
			ImpactMode = row.ImpactMode,
			DefaultSpeed = row.DefaultSpeed,
			ArcHeight = row.ArcHeight,
			Scale = row.Scale,
			RotationMode = row.RotationMode,
			MaxLifeTime = row.MaxLifeTime,
		}
		ProjectileData.ById[id] = stats
		ProjectileData.ByKey[row.Key] = stats
	end
end

buildIndex()

function ProjectileData.getById(id: number): ProjectileStats?
	return ProjectileData.ById[id]
end

function ProjectileData.getByKey(key: string): ProjectileStats?
	return ProjectileData.ByKey[key]
end

function ProjectileData.resolveFromAttribute(value: any): ProjectileStats?
	if typeof(value) == "number" then
		return ProjectileData.getById(value)
	end
	if typeof(value) ~= "string" then
		return nil
	end

	local byKey = ProjectileData.resolveKey(value)
	if byKey ~= nil then
		return ProjectileData.getByKey(byKey)
	end

	local asId = tonumber(value)
	if asId ~= nil then
		return ProjectileData.getById(asId)
	end

	return nil
end

function ProjectileData.resolveKey(rawKey: string?): string?
	if rawKey == nil then
		return nil
	end

	if ProjectileData.ByKey[rawKey] ~= nil then
		return rawKey
	end

	return LEGACY_KEY_MAP[rawKey]
end

return ProjectileData
