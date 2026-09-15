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
	Area = "AreaDataSheet",
	AreaStage = "AreaStageDataSheet",
	AreaSummon = "AreaSummonDataSheet",
	TowerTier = "TowerTierDataSheet",
	Item = "ItemDataSheet",
	Achievement = "AchievementDataSheet",
	Pass = "PassDataSheet",
	Reward = "RewardDataSheet",
	Aura = "AuraDataSheet",
	AuraPower = "AuraPowerDataSheet",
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

local function trimField(value: string): string
	return (string.gsub(value, "^[%s]+", ""):gsub("[%s]+$", ""))
end

-- Excel CSV 보호 형식(id:123, ="123")을 제거해 순수 숫자 문자열로 만듭니다.
local function normalizeAssetIdText(value: string): string
	local normalized = trimField(value)
	local formulaMatch = string.match(normalized, '^="(.*)"$')
	if formulaMatch ~= nil then
		normalized = trimField(formulaMatch)
	elseif string.sub(normalized, 1, 1) == "=" then
		normalized = trimField(string.sub(normalized, 2))
		if #normalized >= 2 and string.sub(normalized, 1, 1) == '"' and string.sub(normalized, -1) == '"' then
			normalized = trimField(string.sub(normalized, 2, -2))
		end
	end

	local function stripIdPrefix(token: string): string
		local trimmed = trimField(token)
		local lowerPrefix = string.lower(string.sub(trimmed, 1, 3))
		if lowerPrefix == "id:" then
			return trimField(string.sub(trimmed, 4))
		end
		return trimmed
	end

	if string.find(normalized, "|", 1, true) ~= nil then
		local parts = {}
		for token in string.gmatch(normalized, "[^|]+") do
			table.insert(parts, stripIdPrefix(token))
		end
		return table.concat(parts, "|")
	end

	return stripIdPrefix(normalized)
end

local function parseNumber(value: string, fieldName: string, rowId: string): number
	local numberValue = tonumber(value)
	if numberValue == nil then
		error(`[DataLoader] Invalid number for {fieldName} in row '{rowId}': {value}`)
	end

	return numberValue
end

local function parseId(value: string, fieldName: string, rowId: string): number
	local id = parseNumber(value, fieldName, rowId)
	if id ~= math.floor(id) then
		error(`[DataLoader] Invalid integer for {fieldName} in row '{rowId}': {value}`)
	end

	return id
end

-- Asset/Anim ID 는 지수표기(1.01787E+14)를 허용하지 않습니다. Excel 정밀도 손실을 숨기지 않기 위함입니다.
local function parseAssetId(value: string, fieldName: string, rowId: string): number
	local normalized = normalizeAssetIdText(value)
	if normalized == "" then
		error(`[DataLoader] Missing required field '{fieldName}' in row '{rowId}'.`)
	end

	if string.match(normalized, "^[%+%-]?%d+%.?%d*[eE][%+%-]?%d+$") then
				error(
					`[DataLoader] {fieldName} in row '{rowId}' is scientific notation '{value}'. `
						.. "Excel corrupted this ID. Re-enter the full digits and run scripts/sync-data.ps1 "
						.. "(CSV stores IDs as id:123... so Excel keeps them as text)."
				)
	end

	if string.match(normalized, "^%d+$") == nil then
		error(`[DataLoader] Invalid asset id for {fieldName} in row '{rowId}': {value}`)
	end

	return parseId(normalized, fieldName, rowId)
end

local function parsePositiveInteger(value: string, fieldName: string, rowId: string): number
	local numberValue = parseId(value, fieldName, rowId)
	if numberValue < 1 then
		error(`[DataLoader] Invalid {fieldName} in row '{rowId}': {value} (expected >= 1)`)
	end

	return numberValue
end

local function parseNonNegative(value: string, fieldName: string, rowId: string): number
	local numberValue = parseNumber(value, fieldName, rowId)
	if numberValue < 0 then
		error(`[DataLoader] Invalid {fieldName} in row '{rowId}': {value} (expected >= 0)`)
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

local function parseHitTime(value: string, rowId: string): number
	local hitTime = parseNumber(value, "HitTime", rowId)
	if hitTime < 0 or hitTime > 1 then
		error(`[DataLoader] Invalid HitTime in row '{rowId}': {value} (expected 0 ~ 1)`)
	end

	return hitTime
end

local function parseDamageType(value: string, rowId: string): Enums.DamageType
	local damageType = Enums.parseDamageType(value)
	if damageType == nil then
		error(`[DataLoader] Invalid DamageType in row '{rowId}': {value} (expected Single | Multi)`)
	end

	return damageType
end

local function parseGrade(value: string, rowId: string): Enums.Grade
	local grade = Enums.parseGrade(value)
	if grade == nil then
		error(
			`[DataLoader] Invalid Grade in row '{rowId}': {value} (expected Common | Rare | Epic | Legendary | Champion)`
		)
	end

	return grade
end

local function parseAreaType(value: string, rowId: string): Enums.AreaType
	local areaType = Enums.parseAreaType(value)
	if areaType == nil then
		error(`[DataLoader] Invalid AreaType in row '{rowId}': {value} (expected Normal | Event)`)
	end

	return areaType
end

local function parseRewardType(value: string, rowId: string): Enums.RewardType
	local rewardType = Enums.parseRewardType(value)
	if rewardType == nil then
		error(`[DataLoader] Invalid RewardType in row '{rowId}': {value} (expected Gold | Unit | AuraPower)`)
	end

	return rewardType
end

local function parseUnitAcquisitionType(value: string, rowId: string): Enums.UnitAcquisitionType
	local unitAcquisitionType = Enums.parseUnitAcquisitionType(value)
	if unitAcquisitionType == nil then
		error(
			`[DataLoader] Invalid UnitAcquisitionType in row '{rowId}': {value} (expected Default | StageReward | GoldPurchase | RobuxPurchase)`
		)
	end

	return unitAcquisitionType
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

-- UnitAssets 기반 유닛은 ShirtID/PantsID 를 비워둘 수 있습니다 (의상은 Asset 원본 유지).
-- FaceID/AccessoryIDs 는 UnitAssets 여부와 관계없이 데이터시트 값을 사용합니다.
local function parseOptionalAssetId(value: string?, fieldName: string, rowId: string): number
	local normalizedValue = if value == nil then "" else normalizeAssetIdText(value)
	if normalizedValue == "" then
		return 0
	end

	local upperValue = string.upper(normalizedValue)
	if upperValue == "NULL" or upperValue == "NONE" then
		return 0
	end

	return parseAssetId(normalizedValue, fieldName, rowId)
end

local function parsePipeSeparatedNumbers(value: string, fieldName: string, rowId: string): { number }
	local accessoryIds: { number } = {}
	local normalizedValue = normalizeAssetIdText(value)

	if normalizedValue == "" then
		return accessoryIds
	end

	for token in string.gmatch(normalizedValue, "[^|]+") do
		local trimmedToken = trimField(token)
		if trimmedToken ~= "" then
			local assetId = parseAssetId(trimmedToken, fieldName, rowId)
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

function DataLoader.loadUnitRows(): { [number]: {
	NameKey: string,
	Concept: string,
	Grade: Enums.Grade,
	ReqEnergy: number,
	SummonUnitCount: number,
	Range: number,
	AggroRadius: number,
	Damage: number,
	Hp: number,
	FireRate: number,
	AttackType: Enums.AttackType,
	MoveType: Enums.MoveType,
	Speed: number,
	RangeType: Enums.RangeType,
	ProjectileSpeed: number,
	DamageType: Enums.DamageType,
	ProjectileDamageRange: number,
	UnitAcquisitionType: Enums.UnitAcquisitionType,
	Price: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Unit)
	local parsedRows = CsvParser.parse(csvContent)
	local units = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		local damageType = parseDamageType(requireField(row, "DamageType", rowId), rowId)

		units[id] = {
			NameKey = requireField(row, "NameKey", rowId),
			Concept = requireField(row, "Concept", rowId),
			Grade = parseGrade(requireField(row, "Grade", rowId), rowId),
			ReqEnergy = parseNumber(requireField(row, "ReqEnergy", rowId), "ReqEnergy", rowId),
			SummonUnitCount = parsePositiveInteger(requireField(row, "SummonUnitCount", rowId), "SummonUnitCount", rowId),
			Range = parseNumber(requireField(row, "Range", rowId), "Range", rowId),
			AggroRadius = parseNumber(requireField(row, "AggroRadius", rowId), "AggroRadius", rowId),
			Damage = parseNumber(requireField(row, "Damage", rowId), "Damage", rowId),
			Hp = parseNumber(requireField(row, "Hp", rowId), "Hp", rowId),
			FireRate = parseNumber(requireField(row, "FireRate", rowId), "FireRate", rowId),
			AttackType = parseAttackType(requireField(row, "AttackType", rowId), rowId),
			MoveType = parseMoveType(requireField(row, "MoveType", rowId), rowId),
			Speed = parseNumber(requireField(row, "Speed", rowId), "Speed", rowId),
			RangeType = parseRangeType(requireField(row, "RangeType", rowId), rowId),
			ProjectileSpeed = parseNumber(requireField(row, "ProjectileSpeed", rowId), "ProjectileSpeed", rowId),
			DamageType = damageType,
			ProjectileDamageRange = parseProjectileDamageRange(
				requireField(row, "ProjectileDamageRange", rowId),
				rowId,
				damageType
			),
			UnitAcquisitionType = parseUnitAcquisitionType(requireField(row, "UnitAcquisitionType", rowId), rowId),
			Price = parseNonNegative(requireField(row, "Price", rowId), "Price", rowId),
		}
	end

	return units
end

function DataLoader.loadUnitModelRows(): { [number]: {
	ShirtID: number,
	PantsID: number,
	FaceID: number,
	AccessoryIDs: { number },
	Scale: number,
	Anim_Idle: number,
	Anim_Walk: number,
	Anim_Attack: number,
	Anim_Death: number,
	HitTime: number,
	ProjectileID: string?,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.UnitModel)
	local parsedRows = CsvParser.parse(csvContent)
	local models = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)

		models[id] = {
			ShirtID = parseOptionalAssetId(row.ShirtID, "ShirtID", rowId),
			PantsID = parseOptionalAssetId(row.PantsID, "PantsID", rowId),
			FaceID = parseOptionalAssetId(row.FaceID, "FaceID", rowId),
			AccessoryIDs = parsePipeSeparatedNumbers(row.AccessoryIDs or "", "AccessoryIDs", rowId),
			Scale = parseNumber(requireField(row, "Scale", rowId), "Scale", rowId),
			Anim_Idle = parseAssetId(requireField(row, "Anim_Idle", rowId), "Anim_Idle", rowId),
			Anim_Walk = parseAssetId(requireField(row, "Anim_Walk", rowId), "Anim_Walk", rowId),
			Anim_Attack = parseAssetId(requireField(row, "Anim_Attack", rowId), "Anim_Attack", rowId),
			Anim_Death = parseAssetId(requireField(row, "Anim_Death", rowId), "Anim_Death", rowId),
			HitTime = parseHitTime(requireField(row, "HitTime", rowId), rowId),
			ProjectileID = parseOptionalString(row.ProjectileID or ""),
		}
	end

	return models
end

function DataLoader.loadUnitLevelRows(): { [number]: {
	StatValue: number,
	ReqGold: number,
	GetAuraShard: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.UnitLevel)
	local parsedRows = CsvParser.parse(csvContent)
	local levels = {}

	for _, row in parsedRows do
		local level = parseNumber(requireField(row, "Level", "unknown"), "Level", "unknown")
		local rowId = tostring(level)

		levels[level] = {
			StatValue = parseNumber(requireField(row, "StatValue", rowId), "StatValue", rowId),
			ReqGold = parseNonNegative(requireField(row, "ReqGold", rowId), "ReqGold", rowId),
			GetAuraShard = parseNonNegative(requireField(row, "GetAuraShard", rowId), "GetAuraShard", rowId),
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

export type AreaRewardEntry = {
	ReqStar: number,
	RewardId: number,
	AchievementId: number,
}

function DataLoader.loadAreaRows(): { [number]: {
	NameKey: string,
	AreaType: Enums.AreaType,
	Rewards: { AreaRewardEntry },
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Area)
	local parsedRows = CsvParser.parse(csvContent)
	local areas = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		local rewards: { AreaRewardEntry } = {}

		for rewardIndex = 1, 5 do
			local reqStarField = `Reward{rewardIndex}ReqStar`
			local rewardField = `Reward{rewardIndex}`
			local achievementField = `Reward{rewardIndex}Achievement`

			table.insert(rewards, {
				ReqStar = parseNonNegative(requireField(row, reqStarField, rowId), reqStarField, rowId),
				RewardId = parseNonNegative(requireField(row, rewardField, rowId), rewardField, rowId),
				AchievementId = parseNonNegative(requireField(row, achievementField, rowId), achievementField, rowId),
			})
		end

		areas[id] = {
			NameKey = requireField(row, "NameKey", rowId),
			AreaType = parseAreaType(requireField(row, "AreaType", rowId), rowId),
			Rewards = rewards,
		}
	end

	return areas
end

export type AreaStageEntry = {
	Id: number,
	AreaId: number,
	StageId: number,
	TowerTier: number,
	UnitLevel: number,
}

function DataLoader.loadAreaStageRows(): { [number]: AreaStageEntry }
	local csvContent = getCsvContent(DATA_INSTANCES.AreaStage)
	local parsedRows = CsvParser.parse(csvContent)
	local stages: { [number]: AreaStageEntry } = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		local areaId = parsePositiveInteger(requireField(row, "AreaId", rowId), "AreaId", rowId)
		local stageId = parsePositiveInteger(requireField(row, "StageId", rowId), "StageId", rowId)
		local expectedId = areaId * 100 + stageId
		if id ~= expectedId then
			error(`[DataLoader] Id must equal AreaId*100+StageId in row '{rowId}': got {id}, expected {expectedId}`)
		end

		if stages[id] ~= nil then
			error(`[DataLoader] Duplicate AreaStage Id '{rowId}'`)
		end

		stages[id] = {
			Id = id,
			AreaId = areaId,
			StageId = stageId,
			TowerTier = parsePositiveInteger(requireField(row, "TowerTier", rowId), "TowerTier", rowId),
			UnitLevel = parsePositiveInteger(requireField(row, "UnitLevel", rowId), "UnitLevel", rowId),
		}
	end

	return stages
end

export type AreaSummonEntry = {
	SummonSec: number,
	TeamType: Enums.TeamType,
	BaseTowerType: Enums.BaseTowerType,
	UnitId: number,
	SummonPositionType: Enums.SummonPositionType?,
}

function DataLoader.loadAreaSummonRows(): { [number]: { AreaSummonEntry } }
	local csvContent = getCsvContent(DATA_INSTANCES.AreaSummon)
	local parsedRows = CsvParser.parse(csvContent)
	local areas: { [number]: { AreaSummonEntry } } = {}

	for _, row in parsedRows do
		local areaId = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = `{areaId}@{row.SummonSec or "?"}`

		local entry = {
			SummonSec = parseNumber(requireField(row, "SummonSec", rowId), "SummonSec", rowId),
			TeamType = parseTeamType(requireField(row, "TeamType", rowId), rowId),
			BaseTowerType = parseBaseTowerType(requireField(row, "BaseTowerType", rowId), rowId),
			UnitId = parseId(requireField(row, "UnitId", rowId), "UnitId", rowId),
			SummonPositionType = parseOptionalSummonPositionType(row.SummonPositionType or "", rowId),
		}

		if areas[areaId] == nil then
			areas[areaId] = {}
		end

		table.insert(areas[areaId], entry)
	end

	for _, summons in areas do
		table.sort(summons, function(left, right)
			return left.SummonSec < right.SummonSec
		end)
	end

	return areas
end

function DataLoader.loadAccountLevelRows(): { [number]: {
	MinLevel: number,
	MaxLevel: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.TowerTier)
	local parsedRows = CsvParser.parse(csvContent)
	local levels = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		local minLevel = parseNonNegative(requireField(row, "MinLevel", rowId), "MinLevel", rowId)
		local maxLevel = parseNonNegative(requireField(row, "MaxLevel", rowId), "MaxLevel", rowId)
		if minLevel > maxLevel then
			error(`[DataLoader] MinLevel must be <= MaxLevel in row '{rowId}'`)
		end

		levels[id] = {
			MinLevel = minLevel,
			MaxLevel = maxLevel,
		}
	end

	return levels
end

function DataLoader.loadItemRows(): { [number]: {
	NameKey: string,
	DescKey: string,
	IconDesc: string,
	MinCount: number,
	MaxCount: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Item)
	local parsedRows = CsvParser.parse(csvContent)
	local items = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		local minCount = parseNonNegative(requireField(row, "MinCount", rowId), "MinCount", rowId)
		local maxCount = parseNonNegative(requireField(row, "MaxCount", rowId), "MaxCount", rowId)
		if minCount > maxCount then
			error(`[DataLoader] MinCount must be <= MaxCount in row '{rowId}'`)
		end

		items[id] = {
			NameKey = parseOptionalString(row.NameKey or "") or "",
			DescKey = parseOptionalString(row.DescKey or "") or "",
			IconDesc = parseOptionalString(row.IconDesc or "") or "",
			MinCount = minCount,
			MaxCount = maxCount,
		}
	end

	return items
end

function DataLoader.loadAchievementRows(): { [number]: {
	NameKey: string,
	DescKey: string,
	TitleKey: string,
	AreaId: number,
	Stage: number,
	ClearRemainSec: number,
	RewardId: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Achievement)
	local parsedRows = CsvParser.parse(csvContent)
	local achievements = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)

		achievements[id] = {
			NameKey = requireField(row, "NameKey", rowId),
			DescKey = requireField(row, "DescKey", rowId),
			TitleKey = requireField(row, "TitleKey", rowId),
			AreaId = parseId(requireField(row, "AreaId", rowId), "AreaId", rowId),
			Stage = parseNonNegative(requireField(row, "Stage", rowId), "Stage", rowId),
			ClearRemainSec = parseNonNegative(requireField(row, "ClearRemainSec", rowId), "ClearRemainSec", rowId),
			RewardId = parseId(requireField(row, "RewardId", rowId), "RewardId", rowId),
		}
	end

	return achievements
end

export type PassStep = {
	StepId: number,
	StepExp: number,
	StepRewardId: number,
	StepPaidRewardId: number,
}

function DataLoader.loadPassRows(): { [number]: { PassStep } }
	local csvContent = getCsvContent(DATA_INSTANCES.Pass)
	local parsedRows = CsvParser.parse(csvContent)
	local passes: { [number]: { PassStep } } = {}

	for _, row in parsedRows do
		local passId = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = `{passId}@{row.StepId or "?"}`

		local entry: PassStep = {
			StepId = parseId(requireField(row, "StepId", rowId), "StepId", rowId),
			StepExp = parseNonNegative(requireField(row, "StepExp", rowId), "StepExp", rowId),
			StepRewardId = parseId(requireField(row, "StepRewardId", rowId), "StepRewardId", rowId),
			StepPaidRewardId = parseId(requireField(row, "StepPaidRewardId", rowId), "StepPaidRewardId", rowId),
		}

		if passes[passId] == nil then
			passes[passId] = {}
		end

		table.insert(passes[passId], entry)
	end

	for _, steps in passes do
		table.sort(steps, function(left, right)
			return left.StepId < right.StepId
		end)
	end

	return passes
end

function DataLoader.loadRewardRows(): { [number]: {
	RewardType: Enums.RewardType,
	RewardValue: number,
	desc: string,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Reward)
	local parsedRows = CsvParser.parse(csvContent)
	local rewards = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)

		rewards[id] = {
			RewardType = parseRewardType(requireField(row, "RewardType", rowId), rowId),
			RewardValue = parseNumber(requireField(row, "RewardValue", rowId), "RewardValue", rowId),
			desc = row.desc or "",
		}
	end

	return rewards
end

function DataLoader.loadAuraRows(): { [string]: {
	NameKey: string,
	ColorHex: string,
	OpenPower: number,
	DescKey: string,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Aura)
	local parsedRows = CsvParser.parse(csvContent)
	local auras = {}

	for _, row in parsedRows do
		local id = requireField(row, "Id", "unknown")

		auras[id] = {
			NameKey = requireField(row, "NameKey", id),
			ColorHex = requireField(row, "ColorHex", id),
			OpenPower = parsePositiveInteger(requireField(row, "OpenPower", id), "OpenPower", id),
			DescKey = requireField(row, "DescKey", id),
		}
	end

	return auras
end

function DataLoader.loadAuraPowerRows(): { [number]: {
	ReqShard: number,
	PowerUpGold: number,
	Radius: number,
	AttackBonus: number,
	AttackSpeedBonus: number,
	DamageReduction: number,
	HealthRegen: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.AuraPower)
	local parsedRows = CsvParser.parse(csvContent)
	local auraPowers = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)

		auraPowers[id] = {
			ReqShard = parseNonNegative(requireField(row, "ReqShard", rowId), "ReqShard", rowId),
			PowerUpGold = parseNonNegative(requireField(row, "PowerUpGold", rowId), "PowerUpGold", rowId),
			Radius = parseNonNegative(requireField(row, "Radius", rowId), "Radius", rowId),
			AttackBonus = parseNonNegative(requireField(row, "AttackBonus", rowId), "AttackBonus", rowId),
			AttackSpeedBonus = parseNonNegative(
				requireField(row, "AttackSpeedBonus", rowId),
				"AttackSpeedBonus",
				rowId
			),
			DamageReduction = parseNonNegative(requireField(row, "DamageReduction", rowId), "DamageReduction", rowId),
			HealthRegen = parseNonNegative(requireField(row, "HealthRegen", rowId), "HealthRegen", rowId),
		}
	end

	return auraPowers
end

return DataLoader
