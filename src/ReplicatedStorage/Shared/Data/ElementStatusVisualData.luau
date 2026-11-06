--!strict
--[[
	ElementStatusVisualData
	역할: 속성 상태 띠의 단계, 슬롯, 타워/일반 유닛 기준.
	      상태 줄 크기 8px 는 기존 규격이다. 64×32 셀을 그 높이에 맞추면 문양은 약 2px 가 된다.
	      화면 가독성과 모바일 성능은 측정 전이다.
]]

export type StatusKind = "Fire" | "Water" | "Nature" | "Dark"

export type VisualSnapshot = {
	Fire: number,
	Dark: number,
	WaterUntil: number,
	NatureUntil: number,
}

export type StageSnapshot = {
	Fire: number,
	Water: number,
	Nature: number,
	Dark: number,
}

export type RibbonProfile = {
	Width: number,
	BillboardHeight: number,
	ContentShift: number,
	RowHeight: number,
	RowGap: number,
}

export type SlotFrame = {
	Kind: StatusKind,
	X: number,
	Width: number,
}

local ElementStatusVisualData = {}

ElementStatusVisualData.AssetStages = 5
ElementStatusVisualData.FlushInterval = 0.1
ElementStatusVisualData.ExpireInterval = 0.1
ElementStatusVisualData.DecorateCooldown = 0.3
ElementStatusVisualData.PulseSeconds = 0.16
-- 보조 입자 상한의 초깃값입니다. 측정된 모바일 예산이 아닙니다.
ElementStatusVisualData.MediumDecorateUnits = 8
ElementStatusVisualData.HighDecorateUnits = 12
ElementStatusVisualData.TowerBoundsHeight = 8
ElementStatusVisualData.TowerAnchorPadding = 0.4
ElementStatusVisualData.AnchorMoveThreshold = 0.4

ElementStatusVisualData.AttributeNames = {
	Fire = "ElementFireStacks",
	Dark = "ElementDarkStacks",
	Water = "ElementWaterUntil",
	Nature = "ElementNatureUntil",
}

local SLOT_ORDER: { StatusKind } = { "Fire", "Water", "Nature", "Dark" }
local DEBUFF_ORDER: { StatusKind } = { "Fire", "Water", "Nature" }
ElementStatusVisualData.SlotOrder = SLOT_ORDER
ElementStatusVisualData.DebuffOrder = DEBUFF_ORDER
ElementStatusVisualData.DarkRotation = -90

ElementStatusVisualData.Glyph = {
	Fire = "Pips",
	Water = "Wave",
	Nature = "Bend",
	Dark = "Diamonds",
}

ElementStatusVisualData.PersistentEffectIds = {
	ElementFire = true,
	ElementWater = true,
	ElementNature = true,
	ElementDark = true,
}

-- 임시 전경색. Nature 는 모래와 떨어지도록 밝은 황록이고, 형태는 물결과 다릅니다.
ElementStatusVisualData.Colors = {
	Fire = { 255, 107, 40 },
	Water = { 69, 207, 255 },
	Nature = { 214, 230, 92 },
	Dark = { 169, 121, 219 },
}

ElementStatusVisualData.Backing = { 28, 26, 22 }

ElementStatusVisualData.BurstPreset = {
	Fire = "Fire_Burst",
	Water = "Water_Burst",
	Nature = "Nature_Burst",
	Dark = "Dark_Burst",
}

-- 세로 16px 체력 표시의 중심을 유지한 채 아래에 상태 행을 예약합니다.
local UNIT_PROFILE: RibbonProfile = {
	Width = 72,
	BillboardHeight = 32,
	ContentShift = 8,
	RowHeight = 8,
	RowGap = 2,
}

local TOWER_PROFILE: RibbonProfile = {
	Width = 96,
	BillboardHeight = 32,
	ContentShift = 8,
	RowHeight = 8,
	RowGap = 2,
}

ElementStatusVisualData.UnitProfile = UNIT_PROFILE
ElementStatusVisualData.TowerProfile = TOWER_PROFILE

-- 업로드한 ElementStatusRibbonAtlas.png. 0 이면 이미지를 넣지 않는다.
ElementStatusVisualData.AtlasImageId = 71776537005214

local ATLAS_CELLS: { [string]: { number } } = {
	Fire1 = { 0, 0, 64, 32 },
	Fire2 = { 64, 0, 64, 32 },
	Fire3 = { 128, 0, 64, 32 },
	Fire4 = { 192, 0, 64, 32 },
	Fire5 = { 256, 0, 64, 32 },
	Water = { 320, 0, 64, 32 },
	Dark1 = { 0, 32, 64, 32 },
	Dark2 = { 64, 32, 64, 32 },
	Dark3 = { 128, 32, 64, 32 },
	Dark4 = { 192, 32, 64, 32 },
	Dark5 = { 256, 32, 64, 32 },
	Nature = { 320, 32, 64, 32 },
}

function ElementStatusVisualData.atlasUrl(): string?
	local imageId = ElementStatusVisualData.AtlasImageId
	if typeof(imageId) ~= "number" or imageId <= 0 then
		return nil
	end
	return `rbxassetid://{imageId}`
end

function ElementStatusVisualData.atlasRect(kind: StatusKind, stage: number): (number?, number?, number?, number?)
	if stage <= 0 then
		return nil
	end
	local name = if kind == "Water" or kind == "Nature" then kind else `{kind}{stage}`
	local rect = ATLAS_CELLS[name]
	if rect == nil then
		return nil
	end
	return rect[1], rect[2], rect[3], rect[4]
end

-- 셀 전체를 행 높이에 비율 유지로 넣을 때 8×8 문양의 화면 높이. 행 높이를 바꾸지 않는다.
function ElementStatusVisualData.fittedMarkHeight(rowHeight: number): number
	return rowHeight * (8 / 32)
end

function ElementStatusVisualData.isPersistentStatusEffect(effectInstanceId: string): boolean
	return ElementStatusVisualData.PersistentEffectIds[effectInstanceId] == true
end

function ElementStatusVisualData.visualStage(count: number, maxStack: number, assetStages: number): number
	if count <= 0 or maxStack <= 0 or assetStages <= 0 then
		return 0
	end
	if maxStack <= assetStages then
		return math.min(count, assetStages)
	end
	return math.clamp(math.ceil(assetStages * count / maxStack), 1, assetStages)
end

function ElementStatusVisualData.sameSnapshot(previous: VisualSnapshot?, next: VisualSnapshot): boolean
	if previous == nil then
		return false
	end
	return previous.Fire == next.Fire
		and previous.Dark == next.Dark
		and previous.WaterUntil == next.WaterUntil
		and previous.NatureUntil == next.NatureUntil
end

function ElementStatusVisualData.desiredStages(
	fireCount: number,
	darkCount: number,
	waterActive: boolean,
	natureActive: boolean,
	fireMax: number,
	darkMax: number
): StageSnapshot
	local stages = ElementStatusVisualData.AssetStages
	return {
		Fire = ElementStatusVisualData.visualStage(fireCount, fireMax, stages),
		Water = if waterActive then 1 else 0,
		Nature = if natureActive then 1 else 0,
		Dark = ElementStatusVisualData.visualStage(darkCount, darkMax, stages),
	}
end

function ElementStatusVisualData.ribbonVisible(stages: StageSnapshot): boolean
	return stages.Fire > 0 or stages.Water > 0 or stages.Nature > 0 or stages.Dark > 0
end

function ElementStatusVisualData.pipState(stage: number, index: number): string
	if stage <= 0 or index <= 0 or index > ElementStatusVisualData.AssetStages then
		return "hidden"
	end
	if index <= stage then
		return "lit"
	end
	return "dim"
end

function ElementStatusVisualData.shouldDecorate(previousStage: number, nextStage: number): boolean
	return nextStage > previousStage
end

function ElementStatusVisualData.profile(isTower: boolean): RibbonProfile
	if isTower then
		return TOWER_PROFILE
	end
	return UNIT_PROFILE
end

function ElementStatusVisualData.useTowerProfile(moveType: string?, hasHead: boolean, boundsHeight: number): boolean
	if moveType == "Base" then
		return true
	end
	if hasHead then
		return false
	end
	return boundsHeight >= ElementStatusVisualData.TowerBoundsHeight
end

-- 픽셀 크기를 키우는 대상은 본진과 보스뿐입니다. 키 큰 전투 유닛은 위치만 바운드를 따릅니다.
function ElementStatusVisualData.useLargeGauge(moveType: string?, isBoss: boolean): boolean
	return isBoss or moveType == "Base"
end

-- 풀에 남은 보스·돌진 스케일은 바운드만 키웁니다. 게이지 프로필은 제작 스케일 기준으로 고릅니다.
function ElementStatusVisualData.gaugeBoundsHeight(rawHeight: number, liveScale: number, authoredScale: number): number
	if rawHeight ~= rawHeight or liveScale ~= liveScale or authoredScale ~= authoredScale then
		return 0
	end
	if rawHeight <= 0 or liveScale <= 0 or authoredScale <= 0 then
		return math.max(rawHeight, 0)
	end
	return rawHeight * authoredScale / liveScale
end

export type WidgetLayout = {
	BillboardWidth: number,
	BillboardHeight: number,
	BarX: number,
	BarY: number,
	BarW: number,
	BarH: number,
	BadgeX: number,
	BadgeY: number,
	BadgeW: number,
	BadgeH: number,
	DarkX: number,
	DarkY: number,
	DarkW: number,
	DarkH: number,
	RowX: number,
	RowY: number,
	RowW: number,
	RowH: number,
	LabelX: number,
	LabelY: number,
	LabelW: number,
}

-- 모듈 테이블에 넣은 순서와 그 반복값은 리터럴 합집합이 string 으로 넓어집니다.
function ElementStatusVisualData.statusKind(value: string): StatusKind?
	if value == "Fire" or value == "Water" or value == "Nature" or value == "Dark" then
		return value
	end
	return nil
end

-- Fire/Water/Nature 는 HP 게이지와 같은 길이의 고정 칸. Dark 는 이 줄에 넣지 않습니다.
function ElementStatusVisualData.slotFrames(width: number): { SlotFrame }
	local gap = 1
	local count = #DEBUFF_ORDER
	local inner = math.max(width - gap * (count - 1), count)
	local slotWidth = math.floor(inner / count)
	local extra = inner - slotWidth * count
	local frames: { SlotFrame } = {}
	local x = 0
	for index, rawKind in DEBUFF_ORDER do
		local widthForSlot = slotWidth
		if index > count - extra then
			widthForSlot += 1
		end
		local kind = ElementStatusVisualData.statusKind(rawKind)
		if kind ~= nil then
			local frame: SlotFrame = { Kind = kind, X = x, Width = widthForSlot }
			table.insert(frames, frame)
		end
		x += widthForSlot + gap
	end
	return frames
end

export type GaugeMetrics = {
	BarH: number,
	BadgeW: number,
	BadgeH: number,
	LabelH: number,
	DarkW: number,
	DarkH: number,
	RowH: number,
	RowGap: number,
	DarkGap: number,
}

-- 게이지 중심은 빌보드 중심에서 가로 7.5px 를 유지합니다. Dark 칸이 생겨도 게이지는 밀리지 않습니다.
function ElementStatusVisualData.widgetLayout(gaugeWidth: number, metrics: GaugeMetrics?): WidgetLayout
	local badgeW = if metrics ~= nil then metrics.BadgeW else 15
	local badgeH = if metrics ~= nil then metrics.BadgeH else 14
	local barH = if metrics ~= nil then metrics.BarH else 8
	local darkW = if metrics ~= nil then metrics.DarkW else 16
	local darkH = if metrics ~= nil then metrics.DarkH else 32
	local darkGap = if metrics ~= nil then metrics.DarkGap else 2
	local rowH = if metrics ~= nil then metrics.RowH else 16
	local rowGap = if metrics ~= nil then metrics.RowGap else 2
	local labelH = if metrics ~= nil then metrics.LabelH else 16
	local rowW = gaugeWidth

	local barX0 = darkW + darkGap + badgeW
	local badgeX0 = barX0 - badgeW
	local rowX0 = barX0
	local barCenter0 = barH / 2
	local labelTop = 1 - labelH
	local darkTop = barCenter0 - darkH / 2
	local minY = math.min(labelTop, darkTop, -3)
	local maxY = math.max(barH + rowGap + rowH, barCenter0 + darkH / 2)
	local above = barCenter0 - minY
	local below = maxY - barCenter0
	local height = math.max(above, below) * 2
	local yShift = height / 2 - barCenter0

	local contentRight = math.max(barX0 + gaugeWidth, rowX0 + rowW)
	local barCenterX0 = barX0 + gaugeWidth / 2
	local width = 2 * (barCenterX0 - 7.5)
	local leftPad = 0
	if width < contentRight then
		leftPad = contentRight - width
		width = 2 * (leftPad + barCenterX0 - 7.5)
	end

	local barX = leftPad + barX0
	local barY = yShift
	return {
		BillboardWidth = width,
		BillboardHeight = height,
		BarX = barX,
		BarY = barY,
		BarW = gaugeWidth,
		BarH = barH,
		BadgeX = leftPad + badgeX0,
		BadgeY = barY - 3,
		BadgeW = badgeW,
		BadgeH = badgeH,
		DarkX = leftPad,
		DarkY = barY + barCenter0 - darkH / 2,
		DarkW = darkW,
		DarkH = darkH,
		RowX = leftPad + rowX0,
		RowY = barY + barH + rowGap,
		RowW = rowW,
		RowH = rowH,
		LabelX = barX + gaugeWidth / 2,
		LabelY = barY + 1,
		LabelW = gaugeWidth,
	}
end

function ElementStatusVisualData.towerAnchorY(boundsCenterY: number, boundsHeight: number): number
	return boundsCenterY + boundsHeight * 0.5 + ElementStatusVisualData.TowerAnchorPadding
end

function ElementStatusVisualData.intersectsViewport(
	minX: number,
	minY: number,
	maxX: number,
	maxY: number,
	viewWidth: number,
	viewHeight: number
): boolean
	if maxX < minX or maxY < minY then
		return false
	end
	return maxX >= 0 and minX <= viewWidth and maxY >= 0 and minY <= viewHeight
end

return ElementStatusVisualData
