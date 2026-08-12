--!strict
--[[
	DataLoader
	역할: ReplicatedStorage.Shared.Table의 StringValue(.txt, CSV 형식)를 읽어 Config 모듈에서 사용할 테이블로 변환합니다.
]]

local CsvParser = require(script.Parent:WaitForChild("CsvParser"))
local Enums = require(script.Parent:WaitForChild("Enums"))

local DataLoader = {}

local TableFolder = script.Parent:WaitForChild("Table")

local DATA_INSTANCES = {
	Unit = "UnitDataSheet",
	UnitModel = "UnitModelDataSheet",
	UnitLevel = "UnitLevelDataSheet",
	Grade = "GradeDataSheet",
	Stage = "StageDataSheet",
	StageSummon = "StageSummonDataSheet",
}

local LOAD_TIMEOUT = 10

local function getCsvContent(instanceName: string): string
	local dataInstance = TableFolder:WaitForChild(instanceName, LOAD_TIMEOUT)

	if dataInstance == nil then
		error(
			`[DataLoader] '{instanceName}' StringValue not found under Shared.Table. `
				.. "Check Rojo sync and run scripts/sync-data.ps1."
		)
	end

	if not dataInstance:IsA("StringValue") then
		error(`[DataLoader] {instanceName} must be a StringValue. Got {dataInstance.ClassName}.`)
	end

	return dataInstance.Value
end

local function parseNumber(value: string, fieldName: string, rowId: string): number
	local numberValue = tonumber(value)
	if numberValue == nil then
		error(`[DataLoader] Invalid number for {fieldName} in row '{rowId}': {value}`)
	end

	return numberValue
end

local function requireField(row: { [string]: string }, fieldName: string, rowId: string): string
	local value = row[fieldName]
	if value == nil or value == "" then
		error(`[DataLoader] Missing required field '{fieldName}' in row '{rowId}'.`)
	end

	return value
end

local function parseAttackType(value: string, rowId: string): Enums.AttackType
	local attackType = Enums.parseAttackType(value)
	if attackType == nil then
		error(`[DataLoader] Invalid AttackType in row '{rowId}': {value} (expected All | Ground | Tower)`)
	end

	return attackType
end

local function parseMoveType(value: string, rowId: string): Enums.MoveType
	local moveType = Enums.parseMoveType(value)
	if moveType == nil then
		error(`[DataLoader] Invalid MoveType in row '{rowId}': {value} (expected Base | Fix | Walk | Fly | Fire)`)
	end

	return moveType
end

local function parseRangeType(value: string, rowId: string): Enums.RangeType
	local rangeType = Enums.parseRangeType(value)
	if rangeType == nil then
		error(`[DataLoader] Invalid RangeType in row '{rowId}': {value} (expected Melee | Ranged)`)
	end

	return rangeType
end

local function parseDamageRate(value: string, rowId: string): number
	local damageRate = parseNumber(value, "DamageRate", rowId)
	if damageRate < 0 or damageRate > 1 then
		error(`[DataLoader] Invalid DamageRate in row '{rowId}': {value} (expected 0 ~ 1)`)
	end

	return damageRate
end

local function parseDamageType(value: string, rowId: string): Enums.DamageType
	local damageType = Enums.parseDamageType(value)
	if damageType == nil then
		error(`[DataLoader] Invalid DamageType in row '{rowId}': {value} (expected Single | Multi)`)
	end

	return damageType
end

local function parseProjectileDamageRange(
	value: string,
	rowId: string,
	damageType: Enums.DamageType
): number
	local projectileDamageRange = parseNumber(value, "ProjectileDamageRange", rowId)
	if projectileDamageRange < 0 then
		error(`[DataLoader] Invalid ProjectileDamageRange in row '{rowId}': {value} (expected >= 0)`)
	end

	if damageType == Enums.DamageType.Single and projectileDamageRange ~= 0 then
		error(
			`[DataLoader] ProjectileDamageRange must be 0 when DamageType is Single in row '{rowId}' (got {value})`
		)
	end

	return projectileDamageRange
end

local function parseOptionalString(value: string): string?
	local normalizedValue = string.gsub(value, "^[%s]+", ""):gsub("[%s]+$", "")
	if normalizedValue == "" then
		return nil
	end

	local upperValue = string.upper(normalizedValue)
	if upperValue == "NULL" or upperValue == "NONE" then
		return nil
	end

	return normalizedValue
end

local function parsePipeSeparatedNumbers(value: string, fieldName: string, rowId: string): { number }
	local accessoryIds: { number } = {}
	local normalizedValue = string.gsub(value, "^[%s]+", ""):gsub("[%s]+$", "")

	if normalizedValue == "" then
		return accessoryIds
	end

	for token in string.gmatch(normalizedValue, "[^|]+") do
		local trimmedToken = string.gsub(token, "^[%s]+", ""):gsub("[%s]+$", "")
		if trimmedToken ~= "" then
			local assetId = parseNumber(trimmedToken, fieldName, rowId)
			table.insert(accessoryIds, assetId)
		end
	end

	return accessoryIds
end

local function parseTeamType(value: string, rowId: string): Enums.TeamType
	local teamType = Enums.parseTeamType(value)
	if teamType == nil then
		error(`[DataLoader] Invalid TeamType in row '{rowId}': {value} (expected Blue | Red)`)
	end

	return teamType
end

local function parseBaseTowerType(value: string, rowId: string): Enums.BaseTowerType
	local baseTowerType = Enums.parseBaseTowerType(value)
	if baseTowerType == nil then
		error(`[DataLoader] Invalid BaseTowerType in row '{rowId}': {value} (expected MainTower | LeftTower | RightTower | Unit | NormalTower)`)
	end

	return baseTowerType
end

local function parseOptionalSummonPositionType(value: string, rowId: string): Enums.SummonPositionType?
	local trimmed = string.gsub(value, "^%s*(.-)%s*$", "%1")
	if trimmed == "" or trimmed == "None" or trimmed == "NULL" then
		return nil
	end

	local summonPositionType = Enums.parseSummonPositionType(trimmed)
	if summonPositionType == nil then
		error(`[DataLoader] Invalid SummonPositionType in row '{rowId}': {value} (expected Left | Right)`)
	end

	return summonPositionType
end

function DataLoader.loadUnitRows(): { [string]: {
	NameKey: string,
	Cost: number,
	Range: number,
	AggroRadius: number,
	Damage: number,
	Hp: number,
	FireRate: number,
	AttackType: Enums.AttackType,
	MoveType: Enums.MoveType,
	Speed: number,
	RangeType: Enums.RangeType,
	DamageRate: number,
	ProjectileSpeed: number,
	DamageType: Enums.DamageType,
	ProjectileDamageRange: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Unit)
	local parsedRows = CsvParser.parse(csvContent)
	local units = {}

	for _, row in parsedRows do
		local id = requireField(row, "Id", "unknown")
		local damageType = parseDamageType(requireField(row, "DamageType", id), id)

		units[id] = {
			NameKey = requireField(row, "NameKey", id),
			Cost = parseNumber(requireField(row, "Cost", id), "Cost", id),
			Range = parseNumber(requireField(row, "Range", id), "Range", id),
			AggroRadius = parseNumber(requireField(row, "AggroRadius", id), "AggroRadius", id),
			Damage = parseNumber(requireField(row, "Damage", id), "Damage", id),
			Hp = parseNumber(requireField(row, "Hp", id), "Hp", id),
			FireRate = parseNumber(requireField(row, "FireRate", id), "FireRate", id),
			AttackType = parseAttackType(requireField(row, "AttackType", id), id),
			MoveType = parseMoveType(requireField(row, "MoveType", id), id),
			Speed = parseNumber(requireField(row, "Speed", id), "Speed", id),
			RangeType = parseRangeType(requireField(row, "RangeType", id), id),
			DamageRate = parseDamageRate(requireField(row, "DamageRate", id), id),
			ProjectileSpeed = parseNumber(requireField(row, "ProjectileSpeed", id), "ProjectileSpeed", id),
			DamageType = damageType,
			ProjectileDamageRange = parseProjectileDamageRange(
				requireField(row, "ProjectileDamageRange", id),
				id,
				damageType
			),
		}
	end

	return units
end

function DataLoader.loadUnitModelRows(): { [string]: {
	ShirtID: number,
	PantsID: number,
	FaceID: number,
	AccessoryIDs: { number },
	Scale: number,
	Anim_Idle: number,
	Anim_Walk: number,
	Anim_Attack: number,
	Anim_Death: number,
	ProjectileID: string?,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.UnitModel)
	local parsedRows = CsvParser.parse(csvContent)
	local models = {}

	for _, row in parsedRows do
		local id = requireField(row, "Id", "unknown")

		models[id] = {
			ShirtID = parseNumber(requireField(row, "ShirtID", id), "ShirtID", id),
			PantsID = parseNumber(requireField(row, "PantsID", id), "PantsID", id),
			FaceID = parseNumber(requireField(row, "FaceID", id), "FaceID", id),
			AccessoryIDs = parsePipeSeparatedNumbers(row.AccessoryIDs or "", "AccessoryIDs", id),
			Scale = parseNumber(requireField(row, "Scale", id), "Scale", id),
			Anim_Idle = parseNumber(requireField(row, "Anim_Idle", id), "Anim_Idle", id),
			Anim_Walk = parseNumber(requireField(row, "Anim_Walk", id), "Anim_Walk", id),
			Anim_Attack = parseNumber(requireField(row, "Anim_Attack", id), "Anim_Attack", id),
			Anim_Death = parseNumber(requireField(row, "Anim_Death", id), "Anim_Death", id),
			ProjectileID = parseOptionalString(row.ProjectileID or ""),
		}
	end

	return models
end

function DataLoader.loadUnitLevelRows(): { [number]: {
	StatValue: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.UnitLevel)
	local parsedRows = CsvParser.parse(csvContent)
	local levels = {}

	for _, row in parsedRows do
		local level = parseNumber(requireField(row, "Level", "unknown"), "Level", "unknown")

		levels[level] = {
			StatValue = parseNumber(requireField(row, "StatValue", tostring(level)), "StatValue", tostring(level)),
		}
	end

	return levels
end

function DataLoader.loadGradeRows(): { [string]: {
	NameKey: string,
	ColorHex: string,
	MinLevel: number,
	MaxLevel: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Grade)
	local parsedRows = CsvParser.parse(csvContent)
	local grades = {}

	for _, row in parsedRows do
		local id = requireField(row, "Id", "unknown")

		grades[id] = {
			NameKey = requireField(row, "NameKey", id),
			ColorHex = requireField(row, "ColorHex", id),
			MinLevel = parseNumber(requireField(row, "MinLevel", id), "MinLevel", id),
			MaxLevel = parseNumber(requireField(row, "MaxLevel", id), "MaxLevel", id),
		}
	end

	return grades
end

function DataLoader.loadStageRows(): { [string]: {
	NameKey: string,
	ReqLevel: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Stage)
	local parsedRows = CsvParser.parse(csvContent)
	local stages = {}

	for _, row in parsedRows do
		local id = requireField(row, "Id", "unknown")

		stages[id] = {
			NameKey = requireField(row, "NameKey", id),
			ReqLevel = parseNumber(requireField(row, "ReqLevel", id), "ReqLevel", id),
		}
	end

	return stages
end

function DataLoader.loadStageSummonRows(): { [string]: {
	{
		SummonSec: number,
		TeamType: Enums.TeamType,
		BaseTowerType: Enums.BaseTowerType,
		UnitId: string,
		SummonPositionType: Enums.SummonPositionType?,
	}
} }
	local csvContent = getCsvContent(DATA_INSTANCES.StageSummon)
	local parsedRows = CsvParser.parse(csvContent)
	local stages: { [string]: {
		{
			SummonSec: number,
			TeamType: Enums.TeamType,
			BaseTowerType: Enums.BaseTowerType,
			UnitId: string,
			SummonPositionType: Enums.SummonPositionType?,
		}
	} } = {}

	for _, row in parsedRows do
		local stageId = requireField(row, "Id", "unknown")
		local rowId = `{stageId}@{row.SummonSec or "?"}`

		local entry = {
			SummonSec = parseNumber(requireField(row, "SummonSec", rowId), "SummonSec", rowId),
			TeamType = parseTeamType(requireField(row, "TeamType", rowId), rowId),
			BaseTowerType = parseBaseTowerType(requireField(row, "BaseTowerType", rowId), rowId),
			UnitId = requireField(row, "UnitId", rowId),
			SummonPositionType = parseOptionalSummonPositionType(row.SummonPositionType or "", rowId),
		}

		if stages[stageId] == nil then
			stages[stageId] = {}
		end

		table.insert(stages[stageId], entry)
	end

	for _, summons in stages do
		table.sort(summons, function(left, right)
			return left.SummonSec < right.SummonSec
		end)
	end

	return stages
end

return DataLoader
