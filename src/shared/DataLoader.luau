--!strict
--[[
	DataLoader
	역할: ReplicatedStorage.Shared의 StringValue(.txt, CSV 형식)를 읽어
	      TowerData / EnemyData 모듈에서 사용할 테이블로 변환합니다.

	데이터 인스턴스:
	  - TowerDataSheet (StringValue) ← src/shared/TowerDataSheet.txt
	  - EnemyDataSheet (StringValue) ← src/shared/EnemyDataSheet.txt

	편집용 CSV: TowerDataSheet.csv, EnemyDataSheet.csv (sync-data.ps1 실행 필요)
]]

local CsvParser = require(script.Parent:WaitForChild("CsvParser"))

local DataLoader = {}

local DATA_INSTANCES = {
	Tower = "TowerDataSheet",
	Enemy = "EnemyDataSheet",
}

local LOAD_TIMEOUT = 10

local function getCsvContent(instanceName: string): string
	local dataInstance = script.Parent:WaitForChild(instanceName, LOAD_TIMEOUT)

	if dataInstance == nil then
		error(
			`[DataLoader] '{instanceName}' StringValue not found under Shared. `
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

function DataLoader.loadTowerRows(): { [string]: {
	NameKey: string,
	Cost: number,
	Range: number,
	Damage: number,
	FireRate: number,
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
			FireRate = parseNumber(requireField(row, "FireRate", id), "FireRate", id),
		}
	end

	return towers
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

return DataLoader
