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
	TowerLevel = "TowerLevelDataSheet",
	Enemy = "EnemyDataSheet",
	Grade = "GradeDataSheet",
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

function DataLoader.loadTowerRows(): { [string]: {
	NameKey: string,
	Cost: number,
	Range: number,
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
			Damage = parseNumber(requireField(row, "Damage", id), "Damage", id),
			Hp = parseNumber(requireField(row, "Hp", id), "Hp", id),
			FireRate = parseNumber(requireField(row, "FireRate", id), "FireRate", id),
			AttackType = parseAttackType(requireField(row, "AttackType", id), id),
			MoveType = parseMoveType(requireField(row, "MoveType", id), id),
		}
	end

	return towers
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

return DataLoader
