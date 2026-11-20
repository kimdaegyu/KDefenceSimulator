--!strict
--[[
	TowerTierLabelLayout
	역할: 로비 하단 타워티어 문구와 숫자 배지의 가로 폭만 계산합니다.
	      문구 칸은 번역 길이에 맞춰 늘고, 숫자 배지와 경험치 게이지의 최소 폭은 유지합니다.
	      글자 크기는 바꾸지 않습니다.
]]

local TowerTierLabelLayout = {
	TextSize = 20,
	Height = math.floor(22 * 1.2 + 0.5),
	-- 분리 전 LevelLabel 고정 폭. floor(floor(148 * 0.6 + 0.5) * 1.2 + 0.5) = 107.
	LegacyWidth = math.floor(math.floor(148 * 0.6 + 0.5) * 1.2 + 0.5),
	Left = 8,
	CaptionGap = 6,
	GaugeGap = 8,
	BadgeWidth = 40,
	MinGauge = 140,
	HorizontalPadding = 16,
	MinCaption = 107,
	BarHeight = 22,
	SlotCount = 8,
	SlotSize = 74,
	SlotGap = 8,
	SidePadding = 14,
}

export type Placement = {
	CaptionWidth: number,
	BadgeWidth: number,
	BadgeX: number,
	GaugeX: number,
	Height: number,
	TextSize: number,
	MaxCaption: number,
	Fits: boolean,
}

function TowerTierLabelLayout.deckPanelWidth(slotCount: number, slotSize: number, slotGap: number, sidePadding: number): number
	local gaps = math.max(slotCount - 1, 0) * slotGap
	return slotCount * slotSize + gaps + sidePadding * 2
end

function TowerTierLabelLayout.defaultPanelWidth(): number
	return TowerTierLabelLayout.deckPanelWidth(
		TowerTierLabelLayout.SlotCount,
		TowerTierLabelLayout.SlotSize,
		TowerTierLabelLayout.SlotGap,
		TowerTierLabelLayout.SidePadding
	)
end

function TowerTierLabelLayout.maxCaption(panelWidth: number): number
	local chrome = TowerTierLabelLayout.Left
		+ TowerTierLabelLayout.CaptionGap
		+ TowerTierLabelLayout.BadgeWidth
		+ TowerTierLabelLayout.GaugeGap
		+ TowerTierLabelLayout.MinGauge
	return math.max(TowerTierLabelLayout.MinCaption, panelWidth - chrome)
end

local function emWidth(code: number): number
	if code == 32 or code == 160 then
		return 0.33
	end
	if code >= 48 and code <= 57 then
		return 0.55
	end
	if (code >= 65 and code <= 90) or (code >= 97 and code <= 122) then
		return 0.62
	end
	if code < 128 then
		return 0.4
	end
	if code >= 0xAC00 and code <= 0xD7AF then
		return 1
	end
	if code >= 0x1100 and code <= 0x11FF then
		return 1
	end
	if code >= 0x3040 and code <= 0x30FF then
		return 1
	end
	if code >= 0x4E00 and code <= 0x9FFF then
		return 1
	end
	if code >= 0x0E00 and code <= 0x0E7F or code >= 0x0900 and code <= 0x097F then
		return 0.62
	end
	if code >= 0x00C0 and code <= 0x024F then
		return 0.58
	end
	return 0.62
end

-- 글자 크기는 바꾸지 않고, 배지를 놓기 전에 문구 칸을 이 폭 이상으로 잡습니다.
function TowerTierLabelLayout.estimateWidth(text: string, textSize: number): number
	local width = 0
	for _, code in utf8.codes(text) do
		width += emWidth(code) * textSize
	end
	return width
end

function TowerTierLabelLayout.fitsText(textWidth: number, panelWidth: number): boolean
	local desired = math.max(TowerTierLabelLayout.MinCaption, math.ceil(textWidth + TowerTierLabelLayout.HorizontalPadding))
	return desired <= TowerTierLabelLayout.maxCaption(panelWidth)
end

function TowerTierLabelLayout.place(captionBoxWidth: number, panelWidth: number): Placement
	local maxCaption = TowerTierLabelLayout.maxCaption(panelWidth)
	local caption = math.clamp(captionBoxWidth, TowerTierLabelLayout.MinCaption, maxCaption)
	local badgeX = TowerTierLabelLayout.Left + caption + TowerTierLabelLayout.CaptionGap
	local gaugeX = badgeX + TowerTierLabelLayout.BadgeWidth + TowerTierLabelLayout.GaugeGap
	local gaugeFits = gaugeX + TowerTierLabelLayout.MinGauge <= panelWidth + 0.5
	return {
		CaptionWidth = caption,
		BadgeWidth = TowerTierLabelLayout.BadgeWidth,
		BadgeX = badgeX,
		GaugeX = gaugeX,
		Height = TowerTierLabelLayout.Height,
		TextSize = TowerTierLabelLayout.TextSize,
		MaxCaption = maxCaption,
		Fits = captionBoxWidth <= maxCaption + 0.5 and gaugeFits,
	}
end

return TowerTierLabelLayout
