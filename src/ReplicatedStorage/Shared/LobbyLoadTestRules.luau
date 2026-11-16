--!strict
--[[
	LobbyLoadTestRules
	역할: Studio 로비 가상 캐릭터 부하 테스트의 설정 검증, 시드 추첨, 배치 선택, 세대 관리.
	      인스턴스를 만들지 않아 scripts/tests 에서 그대로 검증합니다.
	      라이브 서버 실행 금지도 이 판정만 따릅니다.
]]

export type Config = {
	Enabled: boolean,
	Count: number,
	TowerTierMin: number,
	TowerTierMax: number,
	AuraPowerMin: number,
	AuraPowerMax: number,
	AuraType: string,
	Seed: number,
	PlacementMode: string,
	MovementEnabled: boolean,
	MoveRadius: number,
	SpawnInterval: number,
}

export type Catalog = {
	TowerTiers: { number },
	AuraPowers: { number },
	AuraTypes: { string },
}

export type Roll = {
	Index: number,
	Name: string,
	TowerTier: number,
	AuraPower: number,
	AuraType: string,
}

export type Cell = {
	X: number,
	Z: number,
	Y: number,
}

export type Box = {
	MinX: number,
	MaxX: number,
	MinZ: number,
	MaxZ: number,
}

export type Session = {
	Generation: number,
	Spawned: { [number]: boolean },
}

local LobbyLoadTestRules = {}

LobbyLoadTestRules.FolderName = "LobbyLoadTestBots"
LobbyLoadTestRules.TagName = "LobbyLoadTestBot"
LobbyLoadTestRules.AttributeBot = "LobbyTestBot"
LobbyLoadTestRules.AttributeIndex = "LobbyTestIndex"
LobbyLoadTestRules.AttributeTowerTier = "TowerTier"
LobbyLoadTestRules.AttributeAuraType = "AuraType"
LobbyLoadTestRules.AttributeAuraPower = "AuraPower"
LobbyLoadTestRules.RandomAuraType = "Random"
LobbyLoadTestRules.PlacementDispersed = "Dispersed"
LobbyLoadTestRules.PlacementCrowded = "Crowded"
-- 실수로 수백 명을 만들지 않도록 막는 상한입니다. 요청한 45명은 이 안에 있습니다.
LobbyLoadTestRules.MaxCount = 80
LobbyLoadTestRules.MoveRetryLimit = 2
-- Park-Miller 계수. 같은 시드는 항상 같은 순서를 만듭니다.
local RNG_MODULUS = 2147483647
local RNG_MULTIPLIER = 48271

local function isInteger(value: number): boolean
	return value == math.floor(value)
end

local function bounds(ids: { number }): (number?, number?)
	local minId: number? = nil
	local maxId: number? = nil
	for _, id in ids do
		if minId == nil or id < minId then
			minId = id
		end
		if maxId == nil or id > maxId then
			maxId = id
		end
	end
	return minId, maxId
end

local function appendRangeErrors(errors: { string }, field: string, ids: { number }, minValue: number, maxValue: number)
	local available: { [number]: boolean } = {}
	for _, id in ids do
		available[id] = true
	end

	local minId, maxId = bounds(ids)
	local rangeText = if minId ~= nil and maxId ~= nil then `{minId}~{maxId}` else "없음"

	if not available[minValue] then
		table.insert(errors, `{field}Min {minValue} 는 데이터 테이블에 없습니다. 유효 범위는 {rangeText} 입니다.`)
	end
	if not available[maxValue] then
		table.insert(errors, `{field}Max {maxValue} 는 데이터 테이블에 없습니다. 유효 범위는 {rangeText} 입니다.`)
	end
	if minValue > maxValue then
		table.insert(errors, `{field}Min {minValue} 가 {field}Max {maxValue} 보다 큽니다.`)
		return
	end

	local missing = {}
	for value = minValue, maxValue do
		if not available[value] then
			table.insert(missing, tostring(value))
		end
	end
	if #missing > 0 then
		table.insert(errors, `{field} 범위 {minValue}~{maxValue} 에 데이터 테이블에 없는 값이 있습니다: {table.concat(missing, ", ")}`)
	end
end

function LobbyLoadTestRules.canRun(isStudio: boolean, place: string, enabled: boolean): (boolean, string?)
	if place ~= "Lobby" then
		return false, "place"
	end
	if not isStudio then
		return false, "studio"
	end
	if enabled ~= true then
		return false, "disabled"
	end
	return true, nil
end

function LobbyLoadTestRules.validate(config: Config, catalog: Catalog): { string }
	local errors = {}

	if typeof(config.Enabled) ~= "boolean" then
		table.insert(errors, "Enabled 는 true 또는 false 여야 합니다.")
	end
	if typeof(config.Count) ~= "number" or not isInteger(config.Count) then
		table.insert(errors, "Count 는 0 이상의 정수여야 합니다.")
	elseif config.Count < 0 or config.Count > LobbyLoadTestRules.MaxCount then
		table.insert(errors, `Count {config.Count} 는 0~{LobbyLoadTestRules.MaxCount} 범위를 벗어납니다.`)
	end

	if typeof(config.TowerTierMin) ~= "number" or typeof(config.TowerTierMax) ~= "number" or not isInteger(config.TowerTierMin) or not isInteger(config.TowerTierMax) then
		table.insert(errors, "TowerTierMin 과 TowerTierMax 는 정수여야 합니다.")
	else
		appendRangeErrors(errors, "TowerTier", catalog.TowerTiers, config.TowerTierMin, config.TowerTierMax)
	end

	if typeof(config.AuraPowerMin) ~= "number" or typeof(config.AuraPowerMax) ~= "number" or not isInteger(config.AuraPowerMin) or not isInteger(config.AuraPowerMax) then
		table.insert(errors, "AuraPowerMin 과 AuraPowerMax 는 정수여야 합니다.")
	else
		appendRangeErrors(errors, "AuraPower", catalog.AuraPowers, config.AuraPowerMin, config.AuraPowerMax)
	end

	if typeof(config.AuraType) ~= "string" or config.AuraType == "" then
		table.insert(errors, "AuraType 이 비어 있습니다. Random 또는 데이터에 있는 오오라 타입이어야 합니다.")
	elseif config.AuraType ~= LobbyLoadTestRules.RandomAuraType then
		local known = false
		for _, auraType in catalog.AuraTypes do
			if auraType == config.AuraType then
				known = true
				break
			end
		end
		if not known then
			local listed = if #catalog.AuraTypes > 0 then table.concat(catalog.AuraTypes, ", ") else "없음"
			table.insert(errors, `AuraType '{config.AuraType}' 는 지원하는 오오라가 아닙니다. 유효한 값: Random, {listed}`)
		end
	elseif #catalog.AuraTypes == 0 then
		table.insert(errors, "AuraType 을 Random 으로 둘 유효한 오오라 타입이 없습니다.")
	end

	if typeof(config.Seed) ~= "number" or not isInteger(config.Seed) then
		table.insert(errors, "Seed 는 정수여야 합니다. 같은 시드는 같은 추첨을 반복합니다.")
	end

	if config.PlacementMode ~= LobbyLoadTestRules.PlacementDispersed and config.PlacementMode ~= LobbyLoadTestRules.PlacementCrowded then
		table.insert(errors, `PlacementMode '{tostring(config.PlacementMode)}' 는 Dispersed 또는 Crowded 여야 합니다.`)
	end

	if typeof(config.MovementEnabled) ~= "boolean" then
		table.insert(errors, "MovementEnabled 는 true 또는 false 여야 합니다.")
	end

	if typeof(config.MoveRadius) ~= "number" or config.MoveRadius ~= config.MoveRadius or config.MoveRadius <= 0 then
		table.insert(errors, "MoveRadius 는 0보다 큰 숫자여야 합니다.")
	elseif config.MoveRadius > 80 then
		table.insert(errors, `MoveRadius {config.MoveRadius} 가 너무 큽니다. 배치 지점 주변 80 이하로 지정하세요.`)
	end

	if typeof(config.SpawnInterval) ~= "number" or config.SpawnInterval ~= config.SpawnInterval or config.SpawnInterval < 0 then
		table.insert(errors, "SpawnInterval 은 0 이상의 초여야 합니다.")
	elseif config.SpawnInterval > 1 then
		table.insert(errors, `SpawnInterval {config.SpawnInterval} 는 생성 부하를 나누는 짧은 간격이 아닙니다. 0~1초로 지정하세요.`)
	end

	return errors
end

function LobbyLoadTestRules.formatName(index: number): string
	return string.format("LobbyTest_%03d", index)
end

function LobbyLoadTestRules.rngState(seed: number): number
	local state = math.floor(seed) % RNG_MODULUS
	if state <= 0 then
		state += RNG_MODULUS - 1
	end
	return state
end

function LobbyLoadTestRules.nextInt(state: number, minValue: number, maxValue: number): (number, number)
	local nextState = (state * RNG_MULTIPLIER) % RNG_MODULUS
	local span = maxValue - minValue + 1
	if span <= 1 then
		return minValue, nextState
	end
	return minValue + (nextState % span), nextState
end

function LobbyLoadTestRules.rollAll(
	seed: number,
	count: number,
	tierMin: number,
	tierMax: number,
	powerMin: number,
	powerMax: number,
	auraMode: string,
	auraTypes: { string }
): { Roll }
	local rolls = {}
	if count <= 0 then
		return rolls
	end

	local state = LobbyLoadTestRules.rngState(seed)
	local specific = if auraMode ~= LobbyLoadTestRules.RandomAuraType then auraMode else nil
	for index = 1, count do
		local tier: number
		local power: number
		tier, state = LobbyLoadTestRules.nextInt(state, tierMin, tierMax)
		power, state = LobbyLoadTestRules.nextInt(state, powerMin, powerMax)
		local auraType = specific
		if auraType == nil then
			local auraIndex: number
			auraIndex, state = LobbyLoadTestRules.nextInt(state, 1, #auraTypes)
			auraType = auraTypes[auraIndex]
		end
		rolls[index] = {
			Index = index,
			Name = LobbyLoadTestRules.formatName(index),
			TowerTier = tier,
			AuraPower = power,
			AuraType = auraType :: string,
		}
	end
	return rolls
end

function LobbyLoadTestRules.isBlocked(x: number, z: number, boxes: { Box }): boolean
	for _, box in boxes do
		if x >= box.MinX and x <= box.MaxX and z >= box.MinZ and z <= box.MaxZ then
			return true
		end
	end
	return false
end

-- 네 방향 이웃이 있고, 그 바닥이 중심보다 maxDrop 이상 낮지 않아야 가장자리가 아닙니다.
function LobbyLoadTestRules.neighborsSupport(floorY: number, neighborYs: { number }, maxDrop: number): boolean
	if #neighborYs < 4 then
		return false
	end
	for _, neighborY in neighborYs do
		if floorY - neighborY > maxDrop then
			return false
		end
	end
	return true
end

local function copyCell(cell: Cell): Cell
	return {
		X = cell.X,
		Z = cell.Z,
		Y = cell.Y,
	}
end

local function distanceSquared(x: number, z: number, otherX: number, otherZ: number): number
	local dx = x - otherX
	local dz = z - otherZ
	return dx * dx + dz * dz
end

local function greedyNear(
	cells: { Cell },
	count: number,
	centerX: number,
	centerZ: number,
	radius: number,
	spacing: number
): { Cell }
	local sorted = {}
	local radiusSquared = radius * radius
	for _, cell in cells do
		if distanceSquared(cell.X, cell.Z, centerX, centerZ) <= radiusSquared then
			table.insert(sorted, cell)
		end
	end
	table.sort(sorted, function(a: Cell, b: Cell)
		local left = distanceSquared(a.X, a.Z, centerX, centerZ)
		local right = distanceSquared(b.X, b.Z, centerX, centerZ)
		if left ~= right then
			return left < right
		end
		if a.X ~= b.X then
			return a.X < b.X
		end
		return a.Z < b.Z
	end)

	local picked = {}
	local spacingSquared = spacing * spacing
	for _, cell in sorted do
		local separated = true
		if spacing > 0 then
			for _, chosen in picked do
				if distanceSquared(cell.X, cell.Z, chosen.X, chosen.Z) < spacingSquared then
					separated = false
					break
				end
			end
		end
		if separated then
			table.insert(picked, copyCell(cell))
			if #picked >= count then
				break
			end
		end
	end
	return picked
end

local function farthest(cells: { Cell }, count: number): { Cell }
	local picked = {}
	if #cells == 0 or count <= 0 then
		return picked
	end

	local used: { [number]: boolean } = {}
	local startIndex = 1
	for index = 2, #cells do
		local cell = cells[index]
		local start = cells[startIndex]
		if cell.X < start.X or (cell.X == start.X and cell.Z < start.Z) then
			startIndex = index
		end
	end
	used[startIndex] = true
	table.insert(picked, copyCell(cells[startIndex]))

	while #picked < count and #picked < #cells do
		local bestIndex: number? = nil
		local bestDistance = -1
		for index, cell in cells do
			if not used[index] then
				local nearest = math.huge
				for _, chosen in picked do
					local gap = distanceSquared(cell.X, cell.Z, chosen.X, chosen.Z)
					if gap < nearest then
						nearest = gap
					end
				end
				if bestIndex == nil or nearest > bestDistance then
					bestDistance = nearest
					bestIndex = index
				end
			end
		end
		if bestIndex == nil then
			break
		end
		used[bestIndex] = true
		table.insert(picked, copyCell(cells[bestIndex]))
	end
	return picked
end

function LobbyLoadTestRules.pickPlacement(
	cells: { Cell },
	count: number,
	mode: string,
	centerX: number,
	centerZ: number
): { Cell }
	if count <= 0 or #cells == 0 then
		return {}
	end
	if mode == LobbyLoadTestRules.PlacementCrowded then
		local radii = { 12, 18, 26, 40, 80 }
		local spacings = { 2, 0 }
		local best = {}
		for _, spacing in spacings do
			for _, radius in radii do
				local picked = greedyNear(cells, count, centerX, centerZ, radius, spacing)
				if #picked > #best then
					best = picked
				end
				if #picked >= count then
					return picked
				end
			end
		end
		return best
	end
	return farthest(cells, count)
end

function LobbyLoadTestRules.newSession(): Session
	return {
		Generation = 0,
		Spawned = {},
	}
end

function LobbyLoadTestRules.begin(session: Session): number
	session.Generation += 1
	session.Spawned = {}
	return session.Generation
end

function LobbyLoadTestRules.isActive(session: Session, token: number): boolean
	return token ~= 0 and session.Generation == token
end

function LobbyLoadTestRules.trySpawn(session: Session, token: number, index: number): boolean
	if not LobbyLoadTestRules.isActive(session, token) then
		return false
	end
	if session.Spawned[index] == true then
		return false
	end
	session.Spawned[index] = true
	return true
end

function LobbyLoadTestRules.spawnedCount(session: Session, token: number): number
	if not LobbyLoadTestRules.isActive(session, token) then
		return 0
	end
	local count = 0
	for _ in session.Spawned do
		count += 1
	end
	return count
end

return LobbyLoadTestRules
