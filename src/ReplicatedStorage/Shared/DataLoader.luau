--!strict
--[[
	DataLoader
	역할: ReplicatedStorage.Shared.Table의 StringValue(.txt, CSV 형식)를 읽어 Config 모듈에서 사용할 테이블로 변환합니다.
]]

local CsvParser = require(script.Parent:WaitForChild("CsvParser"))
local Constants = require(script.Parent:WaitForChild("Constants"))
local Enums = require(script.Parent:WaitForChild("Enums"))
local ProjectileEnums = require(script.Parent:WaitForChild("ProjectileEnums"))
local AreaSignStyle = require(script.Parent:WaitForChild("AreaSignStyle"))
local AreaEntranceStyle = require(script.Parent:WaitForChild("AreaEntranceStyle"))
local RgbColor = require(script.Parent:WaitForChild("Util"):WaitForChild("RgbColor"))

local DataLoader = {}

local TableFolder = script.Parent:WaitForChild("Table")

local DATA_INSTANCES = {
	Unit = "UnitDataSheet",
	UnitModel = "UnitModelDataSheet",
	UnitLevel = "UnitLevelDataSheet",
	Grade = "GradeDataSheet",
	Area = "AreaDataSheet",
	AreaStage = "AreaStageDataSheet",
	BossGrade = "BossGradeDataSheet",
	AreaSummon = "AreaSummonDataSheet",
	TowerTier = "TowerTierDataSheet",
	Item = "ItemDataSheet",
	Achievement = "AchievementDataSheet",
	Pass = "PassDataSheet",
	PassMain = "PassMainDataSheet",
	Reward = "RewardDataSheet",
	Shop = "ShopDataSheet",
	Aura = "AuraDataSheet",
	AuraPower = "AuraPowerDataSheet",
	Projectile = "ProjectileDataSheet",
	Sound = "SoundDataSheet",
	Const = "Const",
	DialogueGroup = "DialogueGroupDataSheet",
	DialogueLine = "DialogueLineDataSheet",
	Notification = "Notification",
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

local function parseFiniteNumber(value: string, fieldName: string, rowId: string): number
	local numberValue = parseNumber(value, fieldName, rowId)
	if numberValue ~= numberValue or numberValue == math.huge or numberValue == -math.huge then
		error(`[DataLoader] Invalid finite number for {fieldName} in row '{rowId}': {value}`)
	end

	return numberValue
end

-- 빈 칸은 0. 속성 강도처럼 아직 비어 있을 수 있는 숫자 열에 사용합니다.
local function parseNonNegativeOrZero(value: string?, fieldName: string, rowId: string): number
	if value == nil then
		return 0
	end

	local trimmed = trimField(value)
	if trimmed == "" then
		return 0
	end

	local parsed = parseNumber(trimmed, fieldName, rowId)
	if parsed < 0 then
		error(`[DataLoader] Invalid {fieldName} in row '{rowId}': {value} (expected >= 0)`)
	end

	return parsed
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

local function parsePositiveNumber(value: string, fieldName: string, rowId: string): number
	local numberValue = parseNumber(value, fieldName, rowId)
	if numberValue <= 0 then
		error(`[DataLoader] Invalid {fieldName} in row '{rowId}': {value} (expected > 0)`)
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

-- Enums.parse* 반환값은 모듈 경계에서 string? 으로 넓어지므로, 호출부에서 유니온으로 되돌립니다.
local function requireParsedEnum<T>(parsed: any, message: string): T
	if parsed == nil then
		error(message)
	end

	return parsed
end

local function parseAttackType(value: string, rowId: string): Enums.AttackType
	return requireParsedEnum(Enums.parseAttackType(value), `[DataLoader] Invalid AttackType in row '{rowId}': {value} (expected All | Ground | Tower)`) :: Enums.AttackType
end

local function parseMoveType(value: string, rowId: string): Enums.MoveType
	return requireParsedEnum(Enums.parseMoveType(value), `[DataLoader] Invalid MoveType in row '{rowId}': {value} (expected Base | Fix | Walk | Fly | Fire | Collision)`) :: Enums.MoveType
end

local function parseRangeType(value: string, rowId: string): Enums.RangeType
	return requireParsedEnum(Enums.parseRangeType(value), `[DataLoader] Invalid RangeType in row '{rowId}': {value} (expected Melee | Ranged)`) :: Enums.RangeType
end

local function parseHitTime(value: string, rowId: string): number
	local hitTime = parseNumber(value, "HitTime", rowId)
	if hitTime < 0 or hitTime > 1 then
		error(`[DataLoader] Invalid HitTime in row '{rowId}': {value} (expected 0 ~ 1)`)
	end

	return hitTime
end

-- 빈 칸은 임팩트 없음. 양수는 근거리 타격 임팩트 크기 배율입니다.
local function parseHitImpact(value: string?, rowId: string): number?
	if value == nil then
		return nil
	end
	local normalized = trimField(value)
	if normalized == "" then
		return nil
	end
	local scale = parseNumber(normalized, "HitImpact", rowId)
	if scale ~= scale or scale < 0 or scale == math.huge then
		error(`[DataLoader] Invalid HitImpact in row '{rowId}': {value} (expected an empty cell or a number >= 0)`)
	end
	return scale
end

local function parseAnimWalkSpeed(value: string, rowId: string): number
	local walkSpeed = parseNumber(value, "Anim_Walk_Speed", rowId)
	if walkSpeed <= 0 then
		error(`[DataLoader] Invalid Anim_Walk_Speed in row '{rowId}': {value} (expected > 0)`)
	end

	return walkSpeed
end

local function parseAttackIdleTime(value: string, rowId: string): number
	local idleTime = parseNumber(value, "AttackIdleTime", rowId)
	if idleTime < 0 then
		error(`[DataLoader] Invalid AttackIdleTime in row '{rowId}': {value} (expected >= 0)`)
	end

	return idleTime
end

local function parseDamageType(value: string, rowId: string): Enums.DamageType
	local damageType = Enums.parseDamageType(value)
	if damageType == nil then
		error(`[DataLoader] Invalid DamageType in row '{rowId}': {value} (expected Single | Multi | TargetMulti)`)
	end

	return damageType
end

local function parseGrade(value: string, rowId: string): Enums.Grade
	return requireParsedEnum(Enums.parseGrade(value), `[DataLoader] Invalid Grade in row '{rowId}': {value} (expected Common | Rare | Epic | Legendary | Champion)`) :: Enums.Grade
end

local function parseAreaType(value: string, rowId: string): Enums.AreaType
	return requireParsedEnum(Enums.parseAreaType(value), `[DataLoader] Invalid AreaType in row '{rowId}': {value} (expected Normal | Event | Night | Element | Raid)`) :: Enums.AreaType
end

local function parseRewardType(value: string, rowId: string): Enums.RewardType
	return requireParsedEnum(Enums.parseRewardType(value), `[DataLoader] Invalid RewardType in row '{rowId}': {value} (expected Item | Unit)`) :: Enums.RewardType
end

local function parseUnitAcquisitionType(value: string, rowId: string): Enums.UnitAcquisitionType
	return requireParsedEnum(Enums.parseUnitAcquisitionType(value), `[DataLoader] Invalid UnitAcquisitionType in row '{rowId}': {value} (expected Default | StageReward | GoldPurchase | RobuxPurchase | Gacha)`) :: Enums.UnitAcquisitionType
end

local function parseGachaCondition(value: string, rowId: string): Enums.GachaCondition
	return requireParsedEnum(
		Enums.parseGachaCondition(value),
		`[DataLoader] Invalid GachaCondition in row '{rowId}': {value} (expected Never | Always | OwnedOnly)`
	) :: Enums.GachaCondition
end

local function parseProjectileDamageRange(
	value: string,
	rowId: string,
	damageType: string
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

	if damageType == Enums.DamageType.TargetMulti and projectileDamageRange <= 0 then
		error(
			`[DataLoader] ProjectileDamageRange must be > 0 when DamageType is TargetMulti in row '{rowId}' (got {value})`
		)
	end

	return projectileDamageRange
end

local function parseShapeType(value: string, rowId: string): ProjectileEnums.ProjectileShapeType
	return requireParsedEnum(ProjectileEnums.parseShapeType(value), `[DataLoader] Invalid ShapeType in row '{rowId}': {value} (expected None | Arrow | Orb | Bolt)`) :: ProjectileEnums.ProjectileShapeType
end

-- Legacy workbook compatibility belongs only at the input boundary.
local LEGACY_ELEMENTS: { [string]: Enums.ElementType } = {
	Normal = Enums.ElementTypes.None,
	Poison = Enums.ElementTypes.Nature,
	Ice = Enums.ElementTypes.Water,
}

local function parseElementType(value: string, rowId: string): Enums.ElementType
	return requireParsedEnum(Enums.parseElementType(LEGACY_ELEMENTS[value] or value), `[DataLoader] Invalid ElementType in row '{rowId}': {value}`) :: Enums.ElementType
end

local function parseProjectileMoveType(value: string, rowId: string): ProjectileEnums.ProjectileMoveType
	return requireParsedEnum(ProjectileEnums.parseMoveType(value), `[DataLoader] Invalid Projectile MoveType in row '{rowId}': {value} (expected Linear | Arc | Homing)`) :: ProjectileEnums.ProjectileMoveType
end

local function parseImpactMode(value: string, rowId: string): ProjectileEnums.ProjectileImpactMode
	return requireParsedEnum(ProjectileEnums.parseImpactMode(value), `[DataLoader] Invalid ImpactMode in row '{rowId}': {value} (expected Target | Position | Raycast)`) :: ProjectileEnums.ProjectileImpactMode
end

local function parseRotationMode(value: string, rowId: string): ProjectileEnums.ProjectileRotationMode
	return requireParsedEnum(ProjectileEnums.parseRotationMode(value), `[DataLoader] Invalid RotationMode in row '{rowId}': {value} (expected FaceVelocity | FaceTarget | Fixed | Spin)`) :: ProjectileEnums.ProjectileRotationMode
end

local function parseOptionalElementType(value: string, rowId: string): Enums.ElementType
	local normalizedValue = string.gsub(value, "^[%s]+", ""):gsub("[%s]+$", "")
	if normalizedValue == "" then
		return Enums.ElementTypes.None
	end

	local upperValue = string.upper(normalizedValue)
	if upperValue == "NULL" or upperValue == "NONE" then
		return Enums.ElementTypes.None
	end

	return parseElementType(normalizedValue, rowId)
end

export type ConstValueType = "Number" | "String" | "Boolean"

export type ConstEntry = {
	Type: ConstValueType,
	Value: number | string | boolean,
	Desc: string,
}

local function parseConstValueType(value: string, rowId: string): ConstValueType
	if value == "Number" or value == "String" or value == "Boolean" then
		return value
	end

	error(`[DataLoader] Invalid Type in row '{rowId}': {value} (expected Number | String | Boolean)`)
end

local function parseConstBoolean(value: string, rowId: string): boolean
	local normalized = string.lower(trimField(value))
	if normalized == "true" or normalized == "1" then
		return true
	end
	if normalized == "false" or normalized == "0" then
		return false
	end

	error(`[DataLoader] Invalid Boolean Value in row '{rowId}': {value} (expected true | false | 1 | 0)`)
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

-- UnitModelDataSheet.Material. 빈 칸/None 이면 모델 원본 Material 을 유지합니다.
local function parseOptionalMaterial(value: string?, rowId: string): Enum.Material?
	local optional = parseOptionalString(if value == nil then "" else value)
	if optional == nil then
		return nil
	end

	local direct = (Enum.Material :: any)[optional]
	if typeof(direct) == "EnumItem" then
		return direct :: Enum.Material
	end

	local lower = string.lower(optional)
	for _, item in Enum.Material:GetEnumItems() do
		if string.lower(item.Name) == lower then
			return item
		end
	end

	warn(
		`[DataLoader] Invalid Material in row '{rowId}': {optional}. The unit keeps its original material.`
	)
	return nil
end

-- UnitModelDataSheet.MaterialColor. 빈 칸이면 색을 바꾸지 않습니다. 형식은 0~255 r;g;b 입니다.
local function parseOptionalColor3(value: string?, rowId: string, fieldName: string): Color3?
	local optional = parseOptionalString(if value == nil then "" else value)
	if optional == nil then
		return nil
	end

	local channels = {}
	for token in string.gmatch(optional, "[^;,]+") do
		local trimmed = string.gsub(token, "^%s+", ""):gsub("%s+$", "")
		local channel = tonumber(trimmed)
		if channel == nil or channel < 0 or channel > 255 then
			warn(
				`[DataLoader] Invalid {fieldName} in row '{rowId}': {optional}. Expected 0-255 r;g;b. The unit keeps its original color.`
			)
			return nil
		end
		table.insert(channels, channel)
	end

	if #channels ~= 3 then
		warn(
			`[DataLoader] Invalid {fieldName} in row '{rowId}': {optional}. Expected 0-255 r;g;b. The unit keeps its original color.`
		)
		return nil
	end

	return Color3.fromRGB(channels[1], channels[2], channels[3])
end

-- UnitModelDataSheet.MaterialMesh. ';' 로 여러 MeshPart 이름을 적습니다.
-- Head 같은 R15 부위뿐 아니라 Sword 모델 안의 Sword MeshPart 도 이름으로 찾습니다. All 이면 유닛 전체입니다.
local function parseMaterialMesh(value: string?, rowId: string): { All: boolean, Parts: { [string]: boolean } }?
	local optional = parseOptionalString(if value == nil then "" else value)
	if optional == nil then
		return nil
	end

	local all = false
	local parts: { [string]: boolean } = {}
	for token in string.gmatch(optional, "[^;]+") do
		local name = string.gsub(token, "^%s+", ""):gsub("%s+$", "")
		if name ~= "" then
			local key = string.lower(name)
			if key == "all" then
				all = true
			else
				parts[key] = true
			end
		end
	end

	if all then
		return { All = true, Parts = {} }
	end
	if next(parts) == nil then
		return nil
	end
	return { All = false, Parts = parts }
end

local function parseUnitAsset(value: string?): string
	return string.gsub(if value == nil then "" else value, "^%s*(.-)%s*$", "%1")
end

-- UnitDataSheet.ProjectileID -> ProjectileDataSheet.Id. 0/None/빈 값이면 발사체 없음.
local function parseOptionalProjectileSheetId(value: string, rowId: string): number?
	local optional = parseOptionalString(value)
	if optional == nil then
		return nil
	end

	local projectileId = parseId(optional, "ProjectileID", rowId)
	if projectileId < 1 then
		return nil
	end

	return projectileId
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
	return requireParsedEnum(Enums.parseTeamType(value), `[DataLoader] Invalid TeamType in row '{rowId}': {value} (expected Blue | Red)`) :: Enums.TeamType
end

local function parseBaseTowerType(value: string, rowId: string): Enums.BaseTowerType
	return requireParsedEnum(Enums.parseBaseTowerType(value), `[DataLoader] Invalid BaseTowerType in row '{rowId}': {value} (expected MainTower | Unit | NormalTower)`) :: Enums.BaseTowerType
end

local function parseOptionalSummonPositionType(value: string, rowId: string): Enums.SummonPositionType?
	local trimmed = string.gsub(value, "^%s*(.-)%s*$", "%1")
	if trimmed == "" or trimmed == "None" or trimmed == "NULL" then
		return nil
	end

	return requireParsedEnum(Enums.parseSummonPositionType(trimmed), `[DataLoader] Invalid SummonPositionType in row '{rowId}': {value} (expected RedPosition | BluePosition)`) :: Enums.SummonPositionType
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
	AttackSpeed: number,
	AttackIdleTime: number,
	AttackType: Enums.AttackType,
	MoveType: Enums.MoveType,
	Speed: number,
	RangeType: Enums.RangeType,
	DamageType: string,
	ProjectileDamageRange: number,
	ProjectileID: number?,
	UnitAcquisitionType: Enums.UnitAcquisitionType,
	Price: number,
	ProjectileSpawnAttachment: string?,
	ProjectileFireDelay: number,
	ElementType: Enums.ElementType,
	StatusEffectId: string?,
	BattleRole: number,
	-- ServerStorage.UnitAssets 의 모델 이름. User 면 유저 캐릭터를 복사합니다.
	UnitAsset: string,
	GachaCondition: Enums.GachaCondition,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Unit)
	local parsedRows = CsvParser.parse(csvContent)
	local units = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		local damageType = parseDamageType(requireField(row, "DamageType", rowId), rowId)
		local rangeType = parseRangeType(requireField(row, "RangeType", rowId), rowId)
		if damageType == Enums.DamageType.TargetMulti and rangeType ~= Enums.RangeType.Melee then
			error(`[DataLoader] DamageType TargetMulti requires RangeType Melee in row '{rowId}'`)
		end
		local attackSpeed = parseNumber(requireField(row, "AttackSpeed", rowId), "AttackSpeed", rowId)
		local attackIdleTime = parseAttackIdleTime(requireField(row, "AttackIdleTime", rowId), rowId)
		if attackIdleTime > attackSpeed then
			error(
				`[DataLoader] Invalid AttackIdleTime in row '{rowId}': {attackIdleTime} (expected <= AttackSpeed {attackSpeed})`
			)
		end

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
			AttackSpeed = attackSpeed,
			AttackIdleTime = attackIdleTime,
			AttackType = parseAttackType(requireField(row, "AttackType", rowId), rowId),
			MoveType = parseMoveType(requireField(row, "MoveType", rowId), rowId),
			Speed = parseNumber(requireField(row, "Speed", rowId), "Speed", rowId),
			RangeType = rangeType,
			DamageType = damageType,
			ProjectileDamageRange = parseProjectileDamageRange(
				requireField(row, "ProjectileDamageRange", rowId),
				rowId,
				damageType
			),
			ProjectileID = parseOptionalProjectileSheetId(row.ProjectileID or "", rowId),
			UnitAcquisitionType = parseUnitAcquisitionType(requireField(row, "UnitAcquisitionType", rowId), rowId),
			Price = parseNonNegative(requireField(row, "Price", rowId), "Price", rowId),
			ProjectileSpawnAttachment = parseOptionalString(row.ProjectileSpawnAttachment or ""),
			ProjectileFireDelay = parseNonNegative(row.ProjectileFireDelay or "0", "ProjectileFireDelay", rowId),
			ElementType = parseOptionalElementType(row.ElementType or row.DamageElement or "", rowId),
			StatusEffectId = parseOptionalString(row.StatusEffectId or ""),
			-- 전투 역할. 빈 칸은 0.
			BattleRole = parseNonNegativeOrZero(row.BattleRole, "BattleRole", rowId),
			UnitAsset = parseUnitAsset(row.UnitAsset),
			GachaCondition = parseGachaCondition(requireField(row, "GachaCondition", rowId), rowId),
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
	Height: number,
	Anim_Idle: number,
	Anim_Walk: number,
	Anim_Walk_Speed: number,
	Anim_Attack: number,
	-- 공격 애니 Y 값. 애셋 아이디가 아니며 0 이거나 음수일 수 있습니다.
	Anim_AttackY: number,
	HitTime: number,
	HitImpact: number?,
	Material: Enum.Material?,
	MaterialColor: Color3?,
	MaterialMesh: { All: boolean, Parts: { [string]: boolean } }?,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.UnitModel)
	local parsedRows = CsvParser.parse(csvContent)
	local models = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		local material = parseOptionalMaterial(row.Material, rowId)
		local materialMesh = parseMaterialMesh(row.MaterialMesh, rowId)
		if material ~= nil and materialMesh == nil then
			warn(
				`[DataLoader] UnitModel row '{rowId}' has Material but MaterialMesh is empty. The unit keeps its original surface.`
			)
		elseif material == nil and materialMesh ~= nil then
			warn(
				`[DataLoader] UnitModel row '{rowId}' has MaterialMesh but Material is empty. The unit keeps its original surface.`
			)
		end

		models[id] = {
			ShirtID = parseOptionalAssetId(row.ShirtID, "ShirtID", rowId),
			PantsID = parseOptionalAssetId(row.PantsID, "PantsID", rowId),
			FaceID = parseOptionalAssetId(row.FaceID, "FaceID", rowId),
			AccessoryIDs = parsePipeSeparatedNumbers(row.AccessoryIDs or "", "AccessoryIDs", rowId),
			Scale = parseNumber(requireField(row, "Scale", rowId), "Scale", rowId),
			Height = parsePositiveNumber(requireField(row, "Height", rowId), "Height", rowId),
			Anim_Idle = parseAssetId(requireField(row, "Anim_Idle", rowId), "Anim_Idle", rowId),
			Anim_Walk = parseAssetId(requireField(row, "Anim_Walk", rowId), "Anim_Walk", rowId),
			Anim_Walk_Speed = parseAnimWalkSpeed(requireField(row, "Anim_Walk_Speed", rowId), rowId),
			Anim_Attack = parseAssetId(requireField(row, "Anim_Attack", rowId), "Anim_Attack", rowId),
			Anim_AttackY = parseFiniteNumber(requireField(row, "Anim_AttackY", rowId), "Anim_AttackY", rowId),
			HitTime = parseHitTime(requireField(row, "HitTime", rowId), rowId),
			HitImpact = parseHitImpact(row.HitImpact, rowId),
			Material = material,
			MaterialColor = parseOptionalColor3(row.MaterialColor, rowId, "MaterialColor"),
			MaterialMesh = materialMesh,
		}
	end

	return models
end

function DataLoader.loadUnitLevelRows(): { [number]: {
	StatValue: number,
	ReqGold: number,
	ReqCommon: number,
	ReqRare: number,
	ReqEpic: number,
	ReqLegendary: number,
	ReqChampion: number,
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
			ReqCommon = parseNonNegative(requireField(row, "ReqCommon", rowId), "ReqCommon", rowId),
			ReqRare = parseNonNegative(requireField(row, "ReqRare", rowId), "ReqRare", rowId),
			ReqEpic = parseNonNegative(requireField(row, "ReqEpic", rowId), "ReqEpic", rowId),
			ReqLegendary = parseNonNegative(requireField(row, "ReqLegendary", rowId), "ReqLegendary", rowId),
			ReqChampion = parseNonNegative(requireField(row, "ReqChampion", rowId), "ReqChampion", rowId),
		}
	end

	return levels
end

function DataLoader.loadGradeRows(): { [string]: {
	NameKey: string,
	ColorHex: string,
	MinLevel: number,
	MaxLevel: number,
	ElementValues: { [Enums.ElementType]: number },
	AbilityValue: number,
	-- 등급 선택 가중치. 0 이면 해당 소환권에서 이 등급을 뽑지 않습니다.
	NormalGachaRate: number,
	PremiumGachaRate: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Grade)
	local parsedRows = CsvParser.parse(csvContent)
	local grades = {}

	for _, row in parsedRows do
		local id = requireField(row, "Id", "unknown")
		-- 20 = 20%. Lightning 은 초, Earth 는 studs. 빈 칸은 0.
		local elementValues: { [Enums.ElementType]: number } = {
			[Enums.ElementTypes.Fire] = parseNonNegativeOrZero(row.FireElementValue, "FireElementValue", id),
			[Enums.ElementTypes.Water] = parseNonNegativeOrZero(row.WaterElementValue, "WaterElementValue", id),
			[Enums.ElementTypes.Lightning] = parseNonNegativeOrZero(row.LightningElementValue, "LightningElementValue", id),
			[Enums.ElementTypes.Nature] = parseNonNegativeOrZero(row.NatureElementValue, "NatureElementValue", id),
			[Enums.ElementTypes.Earth] = parseNonNegativeOrZero(row.EarthElementValue, "EarthElementValue", id),
			[Enums.ElementTypes.Light] = parseNonNegativeOrZero(row.LightElementValue, "LightElementValue", id),
			[Enums.ElementTypes.Dark] = parseNonNegativeOrZero(row.DarkElementValue, "DarkElementValue", id),
		}

		grades[id] = {
			NameKey = requireField(row, "NameKey", id),
			ColorHex = requireField(row, "ColorHex", id),
			MinLevel = parseNumber(requireField(row, "MinLevel", id), "MinLevel", id),
			MaxLevel = parseNumber(requireField(row, "MaxLevel", id), "MaxLevel", id),
			ElementValues = elementValues,
			-- 등급별 능력 수치. 빈 칸은 0.
			AbilityValue = parseNonNegativeOrZero(row.AbilityValue, "AbilityValue", id),
			NormalGachaRate = parseNonNegative(requireField(row, "NormalGachaRate", id), "NormalGachaRate", id),
			PremiumGachaRate = parseNonNegative(requireField(row, "PremiumGachaRate", id), "PremiumGachaRate", id),
		}
	end

	return grades
end

export type AreaRewardEntry = {
	ReqStar: number,
	RewardId: number,
}

-- AreaDataSheet.Distance. 빈 칸은 0, 음수는 데이터 오류로 보고 0으로 맞춥니다.
local function parseAreaDistance(value: string?, rowId: string): number
	if value == nil then
		return 0
	end

	local trimmed = trimField(value)
	if trimmed == "" then
		return 0
	end

	local parsed = parseNumber(trimmed, "Distance", rowId)
	if parsed < 0 then
		warn(`[DataLoader] Invalid Distance in row '{rowId}': {value} (expected >= 0). Using 0.`)
		return 0
	end

	return parsed
end

local function parseAreaText(value: string?): string
	if value == nil then
		return ""
	end

	return trimField(value)
end

-- AreaDataSheet.Background. 빈 칸과 0 은 배경 이미지를 바꾸지 않습니다.
local function parseAreaBackground(value: string, rowId: string): string
	local normalized = normalizeAssetIdText(value)
	if normalized == "" or normalized == "0" then
		return ""
	end

	if string.match(normalized, "^[%+%-]?%d+%.?%d*[eE][%+%-]?%d+$") then
		error(
			`[DataLoader] Background in row '{rowId}' is scientific notation '{value}'. `
				.. "Excel corrupted this ID. Re-enter the full digits and run scripts/sync-data.ps1."
		)
	end

	if string.match(normalized, "^%d+$") == nil then
		error(`[DataLoader] Invalid Background in row '{rowId}': {value}`)
	end

	return `rbxassetid://{normalized}`
end

-- AreaDataSheet.Bgm. 빈 칸과 0 은 이 지역 전용곡이 없습니다.
local function parseAreaBgm(value: string?, rowId: string): string
	if value == nil then
		return ""
	end

	local normalized = normalizeAssetIdText(value)
	if normalized == "" or normalized == "0" then
		return ""
	end

	if string.match(normalized, "^[%+%-]?%d+%.?%d*[eE][%+%-]?%d+$") then
		error(
			`[DataLoader] Bgm in row '{rowId}' is scientific notation '{value}'. `
				.. "Excel corrupted this ID. Re-enter the full digits and run scripts/sync-data.ps1."
		)
	end

	if string.match(normalized, "^%d+$") == nil then
		error(`[DataLoader] Invalid Bgm in row '{rowId}': {value}`)
	end

	return `rbxassetid://{normalized}`
end

-- NameColor / ClearedNameColor / LiberationColor. 빈 칸은 공통 기본색. r;g;b 가 아니면 경고 후 기본색.
local function parseSignColor(value: string?, fieldName: string, rowId: string, fallback: Color3): Color3
	if value == nil or trimField(value) == "" then
		return fallback
	end

	local parsed = RgbColor.parse(value)
	if parsed ~= nil then
		return parsed
	end

	warn(
		`[DataLoader] Invalid {fieldName} in row '{rowId}': '{value}' (expected r;g;b 0~255). Using the shared default.`
	)
	return fallback
end

-- AreaDataSheet.Element. 빈 칸은 속성이 없습니다. AreaType=Element 는 필수입니다.
local function parseAreaElement(value: string?, areaType: Enums.AreaType, rowId: string): Enums.ElementType?
	local trimmed = if value == nil then "" else trimField(value)
	if trimmed == "" then
		if areaType == Enums.AreaType.Element then
			error(`[DataLoader] Missing required field 'Element' in row '{rowId}'.`)
		end
		return nil
	end

	return parseElementType(trimmed, rowId)
end

local function parseAreaRewardCount(value: string?, fieldName: string, rowId: string): number
	if value == nil or trimField(value) == "" then
		return 0
	end

	return parseNonNegative(value, fieldName, rowId)
end

function DataLoader.loadAreaRows(): { [number]: {
	NameKey: string,
	AreaType: Enums.AreaType,
	-- AreaDataSheet.Element. 속성 던전과 레이드에 값이 있습니다.
	Element: Enums.ElementType?,
	Distance: number,
	GroundColor: string,
	GroundMaterial: string,
	Background: string,
	-- AreaDataSheet.Bgm. 빈 칸이면 경기 기본곡을 유지합니다.
	Bgm: string,
	NameColor: Color3,
	ClearedNameColor: Color3,
	LiberationColor: Color3,
	EntranceLockedColor: Color3,
	EntranceAvailableColor: Color3,
	EntranceClearedColor: Color3,
	Rewards: { AreaRewardEntry },
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Area)
	local parsedRows = CsvParser.parse(csvContent)
	local areas = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		local rewards: { AreaRewardEntry } = {}

		for rewardIndex = 1, 3 do
			local reqStarField = `Reward{rewardIndex}ReqStar`
			local rewardField = `Reward{rewardIndex}`

			table.insert(rewards, {
				ReqStar = parseAreaRewardCount(row[reqStarField], reqStarField, rowId),
				RewardId = parseAreaRewardCount(row[rewardField], rewardField, rowId),
			})
		end

		local areaType = parseAreaType(requireField(row, "AreaType", rowId), rowId)
		areas[id] = {
			NameKey = requireField(row, "NameKey", rowId),
			AreaType = areaType,
			Element = parseAreaElement(row.Element, areaType, rowId),
			Distance = parseAreaDistance(row.Distance, rowId),
			GroundColor = parseAreaText(row.GroundColor),
			GroundMaterial = parseAreaText(row.GroundMaterial),
			Background = parseAreaBackground(row.Background or "", rowId),
			Bgm = parseAreaBgm(row.Bgm, rowId),
			NameColor = parseSignColor(row.NameColor, "NameColor", rowId, AreaSignStyle.DefaultNameColor),
			ClearedNameColor = parseSignColor(
				row.ClearedNameColor,
				"ClearedNameColor",
				rowId,
				AreaSignStyle.DefaultClearedNameColor
			),
			LiberationColor = parseSignColor(
				row.LiberationColor,
				"LiberationColor",
				rowId,
				AreaSignStyle.DefaultLiberationColor
			),
			EntranceLockedColor = parseSignColor(
				row.EntranceLockedColor,
				"EntranceLockedColor",
				rowId,
				AreaEntranceStyle.DefaultLockedColor
			),
			EntranceAvailableColor = parseSignColor(
				row.EntranceAvailableColor,
				"EntranceAvailableColor",
				rowId,
				AreaEntranceStyle.DefaultAvailableColor
			),
			EntranceClearedColor = parseSignColor(
				row.EntranceClearedColor,
				"EntranceClearedColor",
				rowId,
				AreaEntranceStyle.DefaultClearedColor
			),
			Rewards = rewards,
		}
	end

	return areas
end

export type SummonUnitEntry = {
	UnitId: number,
	Level: number,
}

export type AreaStageEntry = {
	Id: number,
	AreaId: number,
	StageId: number,
	TowerTier: number,
	RewardGold: number,
	ReqOrb: number,
	RedTower: number,
	-- 등장 순서. 소환 레벨은 여기의 Level 이고 TowerTier 를 쓰지 않습니다.
	SummonUnits: { SummonUnitEntry },
	RedStartEnergy: number,
	ControlAbility: number,
	-- 0 이면 이 스테이지에는 보스가 없습니다.
	BossGrade: number,
	BossId: number,
	-- Red 에너지 1 획득 시간에 곱합니다. Blue 에는 적용하지 않습니다. 1 이면 기존 EnergyGetSec 그대로입니다.
	EnergyGetRate: number,
	-- 이 스테이지를 처음 클리어할 때 지급하는 RewardDataSheet.Id. 0 이면 없습니다.
	FirstClearReward: number,
}

local function parseNonNegativeInteger(value: string, fieldName: string, rowId: string): number
	local numberValue = parseId(value, fieldName, rowId)
	if numberValue < 0 then
		error(`[DataLoader] Invalid {fieldName} in row '{rowId}': {value} (expected >= 0)`)
	end

	return numberValue
end

-- SummonUnits: "(101:1);(111:1);(102:2)". 빈 칸은 소환 유닛이 없는 스테이지입니다.
local function parseSummonUnits(value: string, rowId: string): { SummonUnitEntry }
	local entries: { SummonUnitEntry } = {}
	local seen: { [number]: boolean } = {}
	local trimmedValue = trimField(value)
	if trimmedValue == "" then
		return entries
	end

	for token in string.gmatch(trimmedValue, "[^;]+") do
		local trimmed = trimField(token)
		if trimmed ~= "" then
			local unitText, levelText = string.match(trimmed, "^%((%d+):(%d+)%)$")
			if unitText == nil or levelText == nil then
				error(
					`[DataLoader] Invalid SummonUnits in row '{rowId}': {value} (expected (UnitId:Level);(UnitId:Level))`
				)
			end
			local unitId = parsePositiveInteger(unitText, "SummonUnits", rowId)
			local level = parsePositiveInteger(levelText, "SummonUnits", rowId)
			if seen[unitId] then
				error(`[DataLoader] Duplicate SummonUnits UnitId '{unitId}' in row '{rowId}'`)
			end
			seen[unitId] = true
			table.insert(entries, {
				UnitId = unitId,
				Level = level,
			})
		end
	end

	if #entries < 1 then
		error(`[DataLoader] Invalid SummonUnits in row '{rowId}': {value} (expected (UnitId:Level);(UnitId:Level))`)
	end

	return entries
end

local function parseOptionalNonNegativeInteger(row: { [string]: string }, fieldName: string, rowId: string): number
	local value = row[fieldName]
	if value == nil then
		return 0
	end

	local trimmed = trimField(value)
	if trimmed == "" then
		return 0
	end

	return parseNonNegativeInteger(trimmed, fieldName, rowId)
end

local function parseControlAbility(value: string, rowId: string): number
	local ability = parsePositiveInteger(value, "ControlAbility", rowId)
	if ability > 10 then
		error(`[DataLoader] Invalid ControlAbility in row '{rowId}': {value} (expected 1-10)`)
	end

	return ability
end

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
			RewardGold = parseNonNegative(requireField(row, "RewardGold", rowId), "RewardGold", rowId),
			ReqOrb = parseNonNegative(requireField(row, "ReqOrb", rowId), "ReqOrb", rowId),
			RedTower = parsePositiveInteger(requireField(row, "RedTower", rowId), "RedTower", rowId),
			SummonUnits = parseSummonUnits(row.SummonUnits or "", rowId),
			RedStartEnergy = parseNonNegativeInteger(requireField(row, "RedStartEnergy", rowId), "RedStartEnergy", rowId),
			ControlAbility = parseControlAbility(requireField(row, "ControlAbility", rowId), rowId),
			BossGrade = parseOptionalNonNegativeInteger(row, "BossGrade", rowId),
			BossId = parseOptionalNonNegativeInteger(row, "BossId", rowId),
			EnergyGetRate = parsePositiveNumber(requireField(row, "EnergyGetRate", rowId), "EnergyGetRate", rowId),
			FirstClearReward = parseOptionalNonNegativeInteger(row, "FirstClearReward", rowId),
		}
		if stages[id].BossId > 0 and stages[id].BossGrade < 1 then
			error(`[DataLoader] BossId '{stages[id].BossId}' in row '{rowId}' requires BossGrade`)
		end
	end

	return stages
end

export type BossGradeEntry = {
	Id: number,
	Scale: number,
	HpRate: number,
	DamageRate: number,
	SpeedRate: number,
	AttackSpeedRate: number,
	GaugeColor: Color3,
	-- 보스 HP 게이지를 일반 유닛 높이에서 이 값만큼 더 올립니다.
	Height: number,
	AttackRangeBonus: number,
	AreaDamageRange: number,
	AggroRadius: number,
}

function DataLoader.loadBossGradeRows(): { [number]: BossGradeEntry }
	local csvContent = getCsvContent(DATA_INSTANCES.BossGrade)
	local parsedRows = CsvParser.parse(csvContent)
	local grades: { [number]: BossGradeEntry } = {}

	for _, row in parsedRows do
		local id = parsePositiveInteger(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		if grades[id] ~= nil then
			error(`[DataLoader] Duplicate BossGrade Id '{rowId}'`)
		end

		local parsedColor = RgbColor.parse(requireField(row, "GauageColor", rowId))
		if parsedColor == nil then
			error(`[DataLoader] Invalid GauageColor in row '{rowId}': {row.GauageColor} (expected r;g;b)`)
		end
		local color = parsedColor :: Color3

		grades[id] = {
			Id = id,
			Scale = parsePositiveNumber(requireField(row, "Scale", rowId), "Scale", rowId),
			HpRate = parsePositiveNumber(requireField(row, "HpRate", rowId), "HpRate", rowId),
			DamageRate = parsePositiveNumber(requireField(row, "DamageRate", rowId), "DamageRate", rowId),
			SpeedRate = parsePositiveNumber(requireField(row, "SpeedRate", rowId), "SpeedRate", rowId),
			AttackSpeedRate = parsePositiveNumber(requireField(row, "AttackSpeedRate", rowId), "AttackSpeedRate", rowId),
			GaugeColor = color,
			Height = parseNonNegative(requireField(row, "Height", rowId), "Height", rowId),
			AttackRangeBonus = parseNonNegative(requireField(row, "AttackRangeBonus", rowId), "AttackRangeBonus", rowId),
			AreaDamageRange = parseNonNegative(requireField(row, "AreaDamageRange", rowId), "AreaDamageRange", rowId),
			AggroRadius = parseNonNegative(requireField(row, "AggroRadius", rowId), "AggroRadius", rowId),
		}
	end

	return grades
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
	EnergyGetSec: number,
	Speed: number,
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
			-- 인게임에서 에너지 1을 얻는 데 필요한 초.
			EnergyGetSec = parsePositiveNumber(requireField(row, "EnergyGetSec", rowId), "EnergyGetSec", rowId),
			Speed = parsePositiveNumber(requireField(row, "Speed", rowId), "Speed", rowId),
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
	TitleKey: string,
	Stage: number,
	RewardId: number,
	Desc: string,
	-- 0 이면 로블록스 배지를 지급하지 않습니다.
	RobloxBadgeId: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Achievement)
	local parsedRows = CsvParser.parse(csvContent)
	local achievements = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		if achievements[id] ~= nil then
			error(`[DataLoader] Duplicate Achievement Id '{rowId}'.`)
		end

		local badgeText = row.RobloxBadgeId
		local badgeId = 0
		if badgeText ~= nil and badgeText ~= "" then
			badgeId = parseAssetId(badgeText, "RobloxBadgeId", rowId)
		end
		achievements[id] = {
			TitleKey = parseOptionalString(row.TitleKey or "") or "",
			Stage = parsePositiveInteger(requireField(row, "Stage", rowId), "Stage", rowId),
			RewardId = parsePositiveInteger(requireField(row, "RewardId", rowId), "RewardId", rowId),
			Desc = parseOptionalString(row.Desc or "") or "",
			RobloxBadgeId = badgeId,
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

export type PassSchedule = {
	Id: number,
	-- YYYYMMDD 정수
	StartDate: number,
	EndDate: number,
	-- 프리미엄 구매 Developer Product ID. 0 이면 미설정이라 구매를 열지 않습니다.
	PremiumProductId: number,
}

-- YYYYMMDD 정수만 허용합니다. 날짜형 셀이 숫자 일련번호로 저장된 경우를 잡아냅니다.
local function parseDateStamp(value: string, fieldName: string, rowId: string): number
	local stamp = parseId(value, fieldName, rowId)
	local year = math.floor(stamp / 10000)
	local month = math.floor(stamp / 100) % 100
	local day = stamp % 100
	if year < 2000 or year > 2999 or month < 1 or month > 12 or day < 1 or day > 31 then
		error(`[DataLoader] Invalid {fieldName} in row '{rowId}': {value} (expected YYYYMMDD)`)
	end
	return stamp
end

function DataLoader.loadPassMainRows(): { [number]: PassSchedule }
	local csvContent = getCsvContent(DATA_INSTANCES.PassMain)
	local parsedRows = CsvParser.parse(csvContent)
	local schedules: { [number]: PassSchedule } = {}
	local premiumOwners: { [number]: number } = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		if schedules[id] ~= nil then
			error(`[DataLoader] Duplicate PassMainDataSheet Id '{rowId}'.`)
		end

		local premiumProductId = parseOptionalAssetId(row.PremiumProductID, "PremiumProductID", rowId)
		if premiumProductId > 0 then
			local owner = premiumOwners[premiumProductId]
			if owner ~= nil then
				error(`[DataLoader] PassMainDataSheet PremiumProductID {premiumProductId} is used by both '{owner}' and '{rowId}'.`)
			end
			premiumOwners[premiumProductId] = id
		end

		local startDate = parseDateStamp(requireField(row, "StartDate", rowId), "StartDate", rowId)
		local endDate = parseDateStamp(requireField(row, "EndDate", rowId), "EndDate", rowId)
		if endDate < startDate then
			error(`[DataLoader] PassMainDataSheet row '{rowId}' EndDate({endDate}) is before StartDate({startDate}).`)
		end

		schedules[id] = {
			Id = id,
			StartDate = startDate,
			EndDate = endDate,
			PremiumProductId = premiumProductId,
		}
	end

	return schedules
end

-- Gold/Orb 는 재화 상점, Unit 은 유닛 구매입니다.
export type ShopCategory = "Gold" | "Orb" | "Unit"

export type ShopProductRow = {
	Id: number,
	Category: ShopCategory,
	-- 같은 Category 행 안에서 왼쪽부터의 순서
	SortOrder: number,
	-- RewardDataSheet.Id. Developer Product ID 가 아닙니다.
	-- Unit 이면 RewardType 이 Unit 이고 RewardValue 가 UnitDataSheet.Id 입니다.
	RewardId: number,
	-- Roblox Developer Product ID. 0 이면 아직 연결되지 않은 상품입니다.
	DeveloperProductId: number,
	-- Unit 상품은 비어 있을 수 있습니다. 표시 이름은 유닛 NameKey 를 씁니다.
	NameKey: string,
	-- UIImageAtlasData 키(상품 일러스트). Unit 상품은 0 일 수 있습니다.
	ImageId: number,
}

function DataLoader.loadShopRows(): { ShopProductRow }
	local csvContent = getCsvContent(DATA_INSTANCES.Shop)
	local parsedRows = CsvParser.parse(csvContent)
	local products: { ShopProductRow } = {}
	local seenIds: { [number]: boolean } = {}
	local seenSlots: { [string]: boolean } = {}
	local seenProductIds: { [number]: number } = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		if seenIds[id] then
			error(`[DataLoader] Duplicate ShopDataSheet Id '{rowId}'.`)
		end
		seenIds[id] = true

		local category = requireField(row, "Category", rowId)
		if category ~= "Gold" and category ~= "Orb" and category ~= "Unit" then
			error(`[DataLoader] Invalid Category in ShopDataSheet row '{rowId}': {category} (expected Gold | Orb | Unit)`)
		end
		local sortOrder = parseId(requireField(row, "SortOrder", rowId), "SortOrder", rowId)
		local slotKey = `{category}:{sortOrder}`
		if seenSlots[slotKey] then
			error(`[DataLoader] Duplicate ShopDataSheet {category} SortOrder {sortOrder} in row '{rowId}'.`)
		end
		seenSlots[slotKey] = true

		local developerProductId = parseOptionalAssetId(row.DeveloperProductID, "DeveloperProductID", rowId)
		if developerProductId > 0 then
			local other = seenProductIds[developerProductId]
			if other ~= nil then
				error(`[DataLoader] ShopDataSheet rows '{other}' and '{rowId}' share DeveloperProductID {developerProductId}.`)
			end
			seenProductIds[developerProductId] = id
		end

		local nameKey = row.NameKey or ""
		local imageText = row.ImageId or ""
		local imageId = 0
		if category == "Unit" then
			if imageText ~= "" then
				imageId = parseId(imageText, "ImageId", rowId)
			end
		else
			nameKey = requireField(row, "NameKey", rowId)
			imageId = parseId(requireField(row, "ImageId", rowId), "ImageId", rowId)
		end

		table.insert(products, {
			Id = id,
			Category = category :: ShopCategory,
			SortOrder = sortOrder,
			RewardId = parseId(requireField(row, "RewardId", rowId), "RewardId", rowId),
			DeveloperProductId = developerProductId,
			NameKey = nameKey,
			ImageId = imageId,
		})
	end

	local categoryOrder: { [string]: number } = {
		Gold = 1,
		Orb = 2,
		Unit = 3,
	}
	table.sort(products, function(left, right)
		if left.Category ~= right.Category then
			return (categoryOrder[left.Category] or 9) < (categoryOrder[right.Category] or 9)
		end
		return left.SortOrder < right.SortOrder
	end)
	return products
end

function DataLoader.loadRewardRows(): { [number]: {
	RewardType: Enums.RewardType,
	RewardId: number,
	RewardValue: number,
	desc: string,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Reward)
	local parsedRows = CsvParser.parse(csvContent)
	local rewards = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		local rewardType = parseRewardType(requireField(row, "RewardType", rowId), rowId)
		local rewardId = parseId(requireField(row, "RewardId", rowId), "RewardId", rowId)
		if rewardId < 0 then
			error(`[DataLoader] Invalid RewardId in row '{rowId}': {rewardId} (expected >= 0)`)
		end
		if rewardType == Enums.RewardType.Item and not Constants.isStoredItemId(rewardId) then
			error(
				`[DataLoader] Invalid RewardId in row '{rowId}': {rewardId} `
					.. "(Item rewards must use a PlayerData.Items ItemDataSheet.Id)"
			)
		end

		rewards[id] = {
			RewardType = rewardType,
			RewardId = rewardId,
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
	RaidBonus: number,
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
			RaidBonus = parseNonNegative(requireField(row, "RaidBonus", id), "RaidBonus", id),
		}
	end

	return auras
end

function DataLoader.loadAuraPowerRows(): { [number]: {
	ReqShard: number,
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

function DataLoader.loadProjectileRows(): { [number]: {
	Key: string,
	ShapeType: ProjectileEnums.ProjectileShapeType,
	ElementType: Enums.ElementType,
	MoveType: ProjectileEnums.ProjectileMoveType,
	ImpactMode: ProjectileEnums.ProjectileImpactMode,
	Speed: number,
	ArcHeight: number,
	Scale: number,
	RotationMode: ProjectileEnums.ProjectileRotationMode,
	MaxLifeTime: number,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Projectile)
	local parsedRows = CsvParser.parse(csvContent)
	local projectiles = {}

	for _, row in parsedRows do
		local id = parseId(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		local key = requireField(row, "Key", rowId)
		local speed = parseNumber(requireField(row, "Speed", rowId), "Speed", rowId)
		if speed <= 0 then
			error(`[DataLoader] Invalid Speed in row '{rowId}': {speed} (expected > 0)`)
		end

		local maxLifeTime = parseNumber(requireField(row, "MaxLifeTime", rowId), "MaxLifeTime", rowId)
		if maxLifeTime <= 0 then
			error(`[DataLoader] Invalid MaxLifeTime in row '{rowId}': {maxLifeTime} (expected > 0)`)
		end

		projectiles[id] = {
			Key = key,
			ShapeType = parseShapeType(requireField(row, "ShapeType", rowId), rowId),
			ElementType = parseElementType(requireField(row, "ElementType", rowId), rowId),
			MoveType = parseProjectileMoveType(requireField(row, "MoveType", rowId), rowId),
			ImpactMode = parseImpactMode(requireField(row, "ImpactMode", rowId), rowId),
			Speed = speed,
			ArcHeight = parseNonNegative(requireField(row, "ArcHeight", rowId), "ArcHeight", rowId),
			Scale = parseNumber(requireField(row, "Scale", rowId), "Scale", rowId),
			RotationMode = parseRotationMode(requireField(row, "RotationMode", rowId), rowId),
			MaxLifeTime = maxLifeTime,
		}
	end

	return projectiles
end

function DataLoader.loadConstRows(): { [string]: ConstEntry }
	local csvContent = getCsvContent(DATA_INSTANCES.Const)
	local parsedRows = CsvParser.parse(csvContent)
	local constants: { [string]: ConstEntry } = {}

	for _, row in parsedRows do
		local id = requireField(row, "Id", "unknown")
		if constants[id] ~= nil then
			error(`[DataLoader] Duplicate Const Id '{id}'.`)
		end

		local valueType = parseConstValueType(requireField(row, "Type", id), id)
		local rawValue = requireField(row, "Value", id)
		local parsedValue: number | string | boolean = rawValue
		if valueType == "Number" then
			parsedValue = parseNumber(rawValue, "Value", id)
		elseif valueType == "Boolean" then
			parsedValue = parseConstBoolean(rawValue, id)
		end

		constants[id] = {
			Type = valueType,
			Value = parsedValue,
			Desc = parseOptionalString(row.Desc or "") or "",
		}
	end

	return constants
end

local function parseZeroOneFlag(value: string, fieldName: string, rowId: string): boolean
	local numberValue = parseFiniteNumber(value, fieldName, rowId)
	if numberValue ~= 0 and numberValue ~= 1 then
		error(`[DataLoader] Invalid {fieldName} in row '{rowId}': {value} (expected 0 or 1)`)
	end

	return numberValue == 1
end

local function parseSoundAssetId(value: string, fieldName: string, rowId: string): string
	local normalized = normalizeAssetIdText(value)
	if normalized == "" or normalized == "0" then
		return ""
	end

	if string.match(normalized, "^[%+%-]?%d+%.?%d*[eE][%+%-]?%d+$") then
		error(
			`[DataLoader] {fieldName} in row '{rowId}' is scientific notation '{value}'. `
				.. "Excel corrupted this ID. Re-enter the full digits and run scripts/sync-data.ps1."
		)
	end

	if string.match(normalized, "^%d+$") == nil then
		error(`[DataLoader] Invalid asset id for {fieldName} in row '{rowId}': {value}`)
	end

	return `rbxassetid://{normalized}`
end

-- UnitId: "106;116". 빈 칸과 0은 공용 행입니다.
local function parseSoundUnitIds(value: string?, rowId: string, units: { [number]: any }): { number }
	if value == nil or trimField(value) == "" then
		return { 0 }
	end

	local unitIds: { number } = {}
	local seen: { [number]: boolean } = {}
	for token in string.gmatch(value, "[^;]+") do
		local trimmed = trimField(token)
		if trimmed ~= "" then
			local unitId = parseId(trimmed, "UnitId", rowId)
			if unitId < 0 then
				error(`[DataLoader] Invalid UnitId in row '{rowId}' field 'UnitId': {trimmed} (expected >= 0)`)
			end
			if seen[unitId] == true then
				error(`[DataLoader] Duplicate UnitId in row '{rowId}' field 'UnitId': {unitId}`)
			end
			seen[unitId] = true
			table.insert(unitIds, unitId)
		end
	end

	if #unitIds == 0 or (seen[0] == true and #unitIds == 1) then
		return { 0 }
	end
	if seen[0] == true then
		error(`[DataLoader] Invalid UnitId in row '{rowId}' field 'UnitId': {value} (0 cannot be combined with unit ids)`)
	end
	for _, unitId in unitIds do
		if units[unitId] == nil then
			error(`[DataLoader] Unknown UnitId in row '{rowId}' field 'UnitId': {unitId}`)
		end
	end

	return unitIds
end

function DataLoader.loadSoundRows(): { [number]: {
	Id: number,
	SoundKey: Enums.SoundKey,
	UnitIds: { number },
	Category: Enums.SoundCategory,
	SpatialMode: Enums.SoundSpatialMode,
	AssetId: string,
	Volume: number,
	PlaybackSpeedMin: number,
	PlaybackSpeedMax: number,
	Looped: boolean,
	Cooldown: number,
	MaxConcurrent: number,
	Priority: number,
	RollOffMinDistance: number,
	RollOffMaxDistance: number,
	FadeIn: number,
	FadeOut: number,
	MaxDuration: number,
	Enabled: boolean,
} }
	local csvContent = getCsvContent(DATA_INSTANCES.Sound)
	local parsedRows = CsvParser.parse(csvContent)
	local units = DataLoader.loadUnitRows()
	local sounds = {}
	local seenPairs: { [string]: boolean } = {}

	for _, row in parsedRows do
		local id = parsePositiveInteger(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		if sounds[id] ~= nil then
			error(`[DataLoader] Duplicate Id in row '{rowId}' field 'Id'.`)
		end

		local soundKey = requireParsedEnum(
			Enums.parseSoundKey(requireField(row, "SoundKey", rowId)),
			`[DataLoader] Invalid SoundKey in row '{rowId}' field 'SoundKey': {row.SoundKey}`
		) :: Enums.SoundKey
		local unitIds = parseSoundUnitIds(row.UnitId, rowId, units)
		for _, unitId in unitIds do
			local pairKey = `{soundKey}:{unitId}`
			if seenPairs[pairKey] == true then
				error(`[DataLoader] Duplicate SoundKey+UnitId in row '{rowId}' field 'UnitId': {pairKey}`)
			end
			seenPairs[pairKey] = true
		end

		local category = requireParsedEnum(
			Enums.parseSoundCategory(requireField(row, "Category", rowId)),
			`[DataLoader] Invalid Category in row '{rowId}' field 'Category': {row.Category}`
		) :: Enums.SoundCategory
		local spatialMode = requireParsedEnum(
			Enums.parseSoundSpatialMode(requireField(row, "SpatialMode", rowId)),
			`[DataLoader] Invalid SpatialMode in row '{rowId}' field 'SpatialMode': {row.SpatialMode}`
		) :: Enums.SoundSpatialMode

		local volume = parseFiniteNumber(requireField(row, "Volume", rowId), "Volume", rowId)
		if volume < 0 or volume > 1 then
			error(`[DataLoader] Invalid Volume in row '{rowId}' field 'Volume': {volume} (expected 0..1)`)
		end

		local playbackSpeedMin = parseFiniteNumber(requireField(row, "PlaybackSpeedMin", rowId), "PlaybackSpeedMin", rowId)
		local playbackSpeedMax = parseFiniteNumber(requireField(row, "PlaybackSpeedMax", rowId), "PlaybackSpeedMax", rowId)
		if playbackSpeedMin <= 0 or playbackSpeedMax <= 0 or playbackSpeedMin > playbackSpeedMax then
			error(
				`[DataLoader] Invalid PlaybackSpeedMin/PlaybackSpeedMax in row '{rowId}': {playbackSpeedMin}..{playbackSpeedMax}`
			)
		end

		local priority = parseId(requireField(row, "Priority", rowId), "Priority", rowId)
		if priority < 0 or priority > 100 then
			error(`[DataLoader] Invalid Priority in row '{rowId}' field 'Priority': {priority} (expected 0..100)`)
		end

		local rollOffMin = parseFiniteNumber(requireField(row, "RollOffMinDistance", rowId), "RollOffMinDistance", rowId)
		local rollOffMax = parseFiniteNumber(requireField(row, "RollOffMaxDistance", rowId), "RollOffMaxDistance", rowId)
		if spatialMode == Enums.SoundSpatialMode.Global2D then
			if rollOffMin ~= 0 or rollOffMax ~= 0 then
				error(`[DataLoader] Invalid RollOff distances in row '{rowId}' field 'RollOffMinDistance': Global2D requires 0`)
			end
		elseif rollOffMin <= 0 or rollOffMax <= rollOffMin then
			error(
				`[DataLoader] Invalid RollOff distances in row '{rowId}' field 'RollOffMinDistance': {rollOffMin}..{rollOffMax}`
			)
		end

		local fadeIn = parseFiniteNumber(requireField(row, "FadeIn", rowId), "FadeIn", rowId)
		local fadeOut = parseFiniteNumber(requireField(row, "FadeOut", rowId), "FadeOut", rowId)
		if fadeIn < 0 or fadeOut < 0 then
			error(`[DataLoader] Invalid FadeIn/FadeOut in row '{rowId}': {fadeIn}, {fadeOut}`)
		end

		local maxDuration = parseFiniteNumber(requireField(row, "MaxDuration", rowId), "MaxDuration", rowId)
		if category == Enums.SoundCategory.BGM then
			if maxDuration < 0 then
				error(`[DataLoader] Invalid MaxDuration in row '{rowId}' field 'MaxDuration': {maxDuration}`)
			end
		elseif maxDuration <= 0 then
			error(`[DataLoader] Invalid MaxDuration in row '{rowId}' field 'MaxDuration': {maxDuration} (SFX expected > 0)`)
		end

		sounds[id] = {
			Id = id,
			SoundKey = soundKey,
			UnitIds = unitIds,
			Category = category,
			SpatialMode = spatialMode,
			AssetId = parseSoundAssetId(row.AssetId or "", "AssetId", rowId),
			Volume = volume,
			PlaybackSpeedMin = playbackSpeedMin,
			PlaybackSpeedMax = playbackSpeedMax,
			Looped = parseZeroOneFlag(requireField(row, "Looped", rowId), "Looped", rowId),
			Cooldown = parseFiniteNumber(requireField(row, "Cooldown", rowId), "Cooldown", rowId),
			MaxConcurrent = parsePositiveInteger(requireField(row, "MaxConcurrent", rowId), "MaxConcurrent", rowId),
			Priority = priority,
			RollOffMinDistance = rollOffMin,
			RollOffMaxDistance = rollOffMax,
			FadeIn = fadeIn,
			FadeOut = fadeOut,
			MaxDuration = maxDuration,
			Enabled = parseZeroOneFlag(requireField(row, "Enabled", rowId), "Enabled", rowId),
		}

		if sounds[id].Cooldown < 0 then
			error(`[DataLoader] Invalid Cooldown in row '{rowId}' field 'Cooldown': {sounds[id].Cooldown}`)
		end
	end

	return sounds
end

export type DialogueGroupRow = {
	Id: number,
	LastClearedAreaId: number,
	LastClearedStageId: number,
	Place: string,
	TriggerTiming: string,
	TriggerAreaId: number,
	TriggerStageId: number,
	PresentationGate: string,
	DisplayMode: string,
	MilestoneType: string,
	OncePerPlayer: boolean,
	AllowSkip: boolean,
	BlockInput: boolean,
	ReplayOnReconnect: boolean,
	Priority: number,
	StartDelaySec: number,
}

export type DialogueLineRow = {
	Id: number,
	GroupId: number,
	Sequence: number,
	Speaker: string,
	SpeakerNameKey: string,
	Expression: string,
	TextKey: string,
	AutoAdvanceSec: number,
}

local function parseDialogueToken(value: string, fieldName: string, rowId: string, allowed: { string }): string
	for _, option in allowed do
		if value == option then
			return value
		end
	end

	error(
		`[DataLoader] Invalid {fieldName} in row '{rowId}': {value} (expected {table.concat(allowed, " | ")})`
	)
end

function DataLoader.loadDialogueGroupRows(): { DialogueGroupRow }
	local csvContent = getCsvContent(DATA_INSTANCES.DialogueGroup)
	local parsedRows = CsvParser.parse(csvContent)
	local groups: { DialogueGroupRow } = {}
	local seenIds: { [number]: boolean } = {}

	for _, row in parsedRows do
		local id = parsePositiveInteger(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		if seenIds[id] == true then
			error(`[DataLoader] Duplicate Id in row '{rowId}' field 'Id'.`)
		end
		seenIds[id] = true

		local startDelay = parseFiniteNumber(requireField(row, "StartDelaySec", rowId), "StartDelaySec", rowId)
		if startDelay < 0 then
			error(`[DataLoader] Invalid StartDelaySec in row '{rowId}': {startDelay} (expected >= 0)`)
		end

		table.insert(groups, {
			Id = id,
			LastClearedAreaId = parseNonNegativeInteger(
				requireField(row, "LastClearedAreaId", rowId),
				"LastClearedAreaId",
				rowId
			),
			LastClearedStageId = parseNonNegativeInteger(
				requireField(row, "LastClearedStageId", rowId),
				"LastClearedStageId",
				rowId
			),
			Place = parseDialogueToken(requireField(row, "Place", rowId), "Place", rowId, { "Lobby", "Game" }),
			TriggerTiming = parseDialogueToken(
				requireField(row, "TriggerTiming", rowId),
				"TriggerTiming",
				rowId,
				{ "PlaceEntered", "StageCleared" }
			),
			TriggerAreaId = parseNonNegativeInteger(requireField(row, "TriggerAreaId", rowId), "TriggerAreaId", rowId),
			TriggerStageId = parseNonNegativeInteger(
				requireField(row, "TriggerStageId", rowId),
				"TriggerStageId",
				rowId
			),
			PresentationGate = parseDialogueToken(
				requireField(row, "PresentationGate", rowId),
				"PresentationGate",
				rowId,
				{ "LobbyReady", "StageReady", "RewardPresented" }
			),
			DisplayMode = parseDialogueToken(
				requireField(row, "DisplayMode", rowId),
				"DisplayMode",
				rowId,
				{ "Toast", "Dialogue" }
			),
			MilestoneType = parseDialogueToken(
				requireField(row, "MilestoneType", rowId),
				"MilestoneType",
				rowId,
				{ "None", "Liberation", "Arrival" }
			),
			OncePerPlayer = parseZeroOneFlag(requireField(row, "OncePerPlayer", rowId), "OncePerPlayer", rowId),
			AllowSkip = parseZeroOneFlag(requireField(row, "AllowSkip", rowId), "AllowSkip", rowId),
			BlockInput = parseZeroOneFlag(requireField(row, "BlockInput", rowId), "BlockInput", rowId),
			ReplayOnReconnect = parseZeroOneFlag(
				requireField(row, "ReplayOnReconnect", rowId),
				"ReplayOnReconnect",
				rowId
			),
			Priority = parseNonNegativeInteger(requireField(row, "Priority", rowId), "Priority", rowId),
			StartDelaySec = startDelay,
		})
	end

	table.sort(groups, function(left, right)
		return left.Id < right.Id
	end)
	return groups
end

function DataLoader.loadDialogueLineRows(): { DialogueLineRow }
	local csvContent = getCsvContent(DATA_INSTANCES.DialogueLine)
	local parsedRows = CsvParser.parse(csvContent)
	local lines: { DialogueLineRow } = {}
	local seenIds: { [number]: boolean } = {}

	for _, row in parsedRows do
		local id = parsePositiveInteger(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		if seenIds[id] == true then
			error(`[DataLoader] Duplicate Id in row '{rowId}' field 'Id'.`)
		end
		seenIds[id] = true

		local groupId = parsePositiveInteger(requireField(row, "GroupId", rowId), "GroupId", rowId)
		local sequence = parsePositiveInteger(requireField(row, "Sequence", rowId), "Sequence", rowId)
		if id ~= groupId * 1000 + sequence then
			error(`[DataLoader] Dialogue line '{rowId}' must equal GroupId * 1000 + Sequence.`)
		end

		local autoAdvance = parseFiniteNumber(requireField(row, "AutoAdvanceSec", rowId), "AutoAdvanceSec", rowId)
		if autoAdvance < 0 then
			error(`[DataLoader] Invalid AutoAdvanceSec in row '{rowId}': {autoAdvance} (expected >= 0)`)
		end

		local expression = trimField(row.Expression or "")
		table.insert(lines, {
			Id = id,
			GroupId = groupId,
			Sequence = sequence,
			Speaker = requireField(row, "Speaker", rowId),
			SpeakerNameKey = requireField(row, "SpeakerNameKey", rowId),
			Expression = expression,
			TextKey = requireField(row, "TextKey", rowId),
			AutoAdvanceSec = math.min(autoAdvance, 10),
		})
	end

	table.sort(lines, function(left, right)
		if left.GroupId == right.GroupId then
			return left.Sequence < right.Sequence
		end
		return left.GroupId < right.GroupId
	end)
	return lines
end

export type NotificationRow = {
	Id: number,
	Version: string,
	Date: string,
	TitleKey: string,
	BodyKey: string,
	Enabled: boolean,
	SortOrder: number,
	AutoPopup: boolean,
	MinTowerTier: number,
}

function DataLoader.loadNotificationRows(): { NotificationRow }
	local csvContent = getCsvContent(DATA_INSTANCES.Notification)
	local parsedRows = CsvParser.parse(csvContent)
	local notices: { NotificationRow } = {}
	local seenIds: { [number]: boolean } = {}

	for _, row in parsedRows do
		local id = parsePositiveInteger(requireField(row, "Id", "unknown"), "Id", "unknown")
		local rowId = tostring(id)
		if seenIds[id] == true then
			error(`[DataLoader] Duplicate Notification Id '{rowId}'.`)
		end
		seenIds[id] = true

		-- Version 은 화면에 그대로 쓰는 문자열입니다. 숫자로 바꾸지 않습니다.
		local version = trimField(requireField(row, "Version", rowId))
		if version == "" then
			error(`[DataLoader] Invalid Version in row '{rowId}'.`)
		end

		local date = trimField(requireField(row, "Date", rowId))
		if string.match(date, "^%d%d%d%d%-%d%d%-%d%d$") == nil then
			error(`[DataLoader] Invalid Date in row '{rowId}': {date} (expected YYYY-MM-DD)`)
		end

		local sortOrder = parseFiniteNumber(requireField(row, "SortOrder", rowId), "SortOrder", rowId)
		if sortOrder ~= math.floor(sortOrder) then
			error(`[DataLoader] Invalid SortOrder in row '{rowId}': {sortOrder} (expected an integer)`)
		end
		local minTowerTier = parseNonNegative(requireField(row, "MinTowerTier", rowId), "MinTowerTier", rowId)
		if minTowerTier ~= math.floor(minTowerTier) then
			error(`[DataLoader] Invalid MinTowerTier in row '{rowId}': {minTowerTier} (expected an integer)`)
		end

		table.insert(notices, {
			Id = id,
			Version = version,
			Date = date,
			TitleKey = requireField(row, "TitleKey", rowId),
			BodyKey = requireField(row, "BodyKey", rowId),
			Enabled = parseZeroOneFlag(requireField(row, "Enabled", rowId), "Enabled", rowId),
			SortOrder = sortOrder,
			AutoPopup = parseZeroOneFlag(requireField(row, "AutoPopup", rowId), "AutoPopup", rowId),
			MinTowerTier = minTowerTier,
		})
	end

	return notices
end

return DataLoader
