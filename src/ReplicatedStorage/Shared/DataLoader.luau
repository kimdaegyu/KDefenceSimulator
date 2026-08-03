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
	Tower = "TowerDataSheet",
	TowerModel = "TowerModelDataSheet",
	TowerLevel = "TowerLevelDataSheet",
	Enemy = "EnemyDataSheet",
	Grade = "GradeDataSheet",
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
		error(`[DataLoader] Invalid AttackType in row '{rowId}': {value} (expected All | Ground)`)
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

local function parsePositionXZ(value: string, rowId: string): Vector3
	local xValue: string? = nil
	local zValue: string? = nil

	for token in string.gmatch(value, "([^|]+)") do
		local trimmedToken = string.gsub(token, "^[%s]+", ""):gsub("[%s]+$", "")
		if trimmedToken == "" then
			continue
		end

		if xValue == nil then
			xValue = trimmedToken
		elseif zValue == nil then
			zValue = trimmedToken
		else
			error(`[DataLoader] Invalid Position in row '{rowId}': {value} (expected x|z)`)
		end
	end

	if xValue == nil or zValue == nil then
		error(`[DataLoader] Invalid Position in row '{rowId}': {value} (expected x|z)`)
	end

	local x = parseNumber(xValue, "PositionX", rowId)
	local z = parseNumber(zValue, "PositionZ", rowId)

	return Vector3.new(x, 0, z)
end

function DataLoader.loadTowerRows(): { [string]: {
	NameKey: string,
	Cost: number,
	Range: number,
	AggroRadius: number,
	Damage: number,
	Hp: number,
	FireRate: number,
	AttackType: Enums.AttackType,
	MoveType: Enums.MoveType,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Tower)
	local parsedRows = CsvParser.parse(csvContent)
	local towers = {}

	for _, row in parsedRows do
		local id = requireField(row, "Id", "unknown")

		towers[id] = {
			NameKey = requireField(row, "NameKey", id),
			Cost = parseNumber(requireField(row, "Cost", id), "Cost", id),
			Range = parseNumber(requireField(row, "Range", id), "Range", id),
			AggroRadius = parseNumber(requireField(row, "AggroRadius", id), "AggroRadius", id),
			Damage = parseNumber(requireField(row, "Damage", id), "Damage", id),
			Hp = parseNumber(requireField(row, "Hp", id), "Hp", id),
			FireRate = parseNumber(requireField(row, "FireRate", id), "FireRate", id),
			AttackType = parseAttackType(requireField(row, "AttackType", id), id),
			MoveType = parseMoveType(requireField(row, "MoveType", id), id),
		}
	end

	return towers
end

function DataLoader.loadTowerModelRows(): { [string]: {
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
	local csvContent = getCsvContent(DATA_INSTANCES.TowerModel)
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

function DataLoader.loadTowerLevelRows(): { [number]: {
	StatValue: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.TowerLevel)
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

function DataLoader.loadEnemyRows(): { [string]: {
	NameKey: string,
	MaxHealth: number,
	Speed: number,
	Reward: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Enemy)
	local parsedRows = CsvParser.parse(csvContent)
	local enemies = {}

	for _, row in parsedRows do
		local id = requireField(row, "Id", "unknown")

		enemies[id] = {
			NameKey = requireField(row, "NameKey", id),
			MaxHealth = parseNumber(requireField(row, "MaxHealth", id), "MaxHealth", id),
			Speed = parseNumber(requireField(row, "Speed", id), "Speed", id),
			Reward = parseNumber(requireField(row, "Reward", id), "Reward", id),
		}
	end

	return enemies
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

function DataLoader.loadStageSummonRows(): { [string]: {
	{
		SummonSec: number,
		TeamType: Enums.TeamType,
		Position: Vector3,
		ReqLevel: number,
	}
} }
	local csvContent = getCsvContent(DATA_INSTANCES.StageSummon)
	local parsedRows = CsvParser.parse(csvContent)
	local stages: { [string]: {
		{
			SummonSec: number,
			TeamType: Enums.TeamType,
			Position: Vector3,
			ReqLevel: number,
		}
	} } = {}

	for _, row in parsedRows do
		local stageId = requireField(row, "Id", "unknown")
		local rowId = `{stageId}@{row.SummonSec or "?"}`

		local entry = {
			SummonSec = parseNumber(requireField(row, "SummonSec", rowId), "SummonSec", rowId),
			TeamType = parseTeamType(requireField(row, "TeamType", rowId), rowId),
			Position = parsePositionXZ(requireField(row, "Position", rowId), rowId),
			ReqLevel = parseNumber(requireField(row, "ReqLevel", rowId), "ReqLevel", rowId),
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
