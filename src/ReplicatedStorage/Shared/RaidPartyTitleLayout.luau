--!strict
--[[
	RaidPartyTitleLayout
	역할: 레이드 파티 제목의 배치 숫자만 계산합니다. 화면 배율과 무관하게
	      글자 크기와 터치 영역이 너무 작아지지 않도록, 본문 칸을 줄여 자리를 만듭니다.
]]

local RaidPartyTitleLayout = {}

RaidPartyTitleLayout.TouchTarget = 44
RaidPartyTitleLayout.TitleMaxWidth = 640
RaidPartyTitleLayout.SectionGap = 10
RaidPartyTitleLayout.RoomGap = 10
RaidPartyTitleLayout.RoomTitleDesign = 26
RaidPartyTitleLayout.TitleLabelDesign = 20
RaidPartyTitleLayout.TitleInputDesign = 22
RaidPartyTitleLayout.TitleCountDesign = 16

local function safeScale(scale: number): number
	if scale < 0.05 then
		return 1
	end
	return scale
end

function RaidPartyTitleLayout.readable(design: number, scale: number, minScreen: number): number
	local applied = safeScale(scale)
	if design * applied >= minScreen then
		return design
	end
	return math.ceil(minScreen / applied)
end

function RaidPartyTitleLayout.touch(scale: number): number
	local applied = safeScale(scale)
	return math.max(RaidPartyTitleLayout.TouchTarget, math.ceil(RaidPartyTitleLayout.TouchTarget / applied))
end

export type CreateChrome = {
	ShowTitle: boolean,
	FooterHeight: number,
	TitleWidth: number,
	LabelHeight: number,
	FieldHeight: number,
	LabelSize: number,
	InputSize: number,
	CountSize: number,
	CountWidth: number,
	ButtonHeight: number,
	VisibilityHeight: number,
	CreateHeight: number,
	CardsHeight: number,
	SlotSize: number,
}

function RaidPartyTitleLayout.createChrome(
	showTitle: boolean,
	scale: number,
	designWidth: number,
	fullWidth: boolean,
	designHeight: number,
	headerHeight: number,
	bottomMargin: number,
	noticeHeight: number,
	slotMax: number,
	slotPad: number,
	scrollbar: number
): CreateChrome
	local buttonHeight = math.max(52, RaidPartyTitleLayout.touch(scale))
	local labelSize = RaidPartyTitleLayout.readable(RaidPartyTitleLayout.TitleLabelDesign, scale, 15)
	local inputSize = RaidPartyTitleLayout.readable(RaidPartyTitleLayout.TitleInputDesign, scale, 16)
	local countSize = RaidPartyTitleLayout.readable(RaidPartyTitleLayout.TitleCountDesign, scale, 14)
	local labelHeight = math.max(24, labelSize + 6)
	local fieldHeight = math.max(52, inputSize + 26)
	local visibilityHeight = math.max(48, RaidPartyTitleLayout.touch(scale))
	local gap = RaidPartyTitleLayout.SectionGap
	local footerHeight = buttonHeight
	if showTitle then
		footerHeight = visibilityHeight + gap + labelHeight + 4 + fieldHeight + gap + buttonHeight
	end
	local createHeight = math.max(120, designHeight - headerHeight - footerHeight - bottomMargin)
	local cardsHeight = math.max(120, createHeight - noticeHeight)
	local slotRoom = cardsHeight - slotPad * 2 - scrollbar
	local slotSize = math.min(slotMax, math.max(120, slotRoom))
	local innerWidth = math.max(160, designWidth - 40)
	local titleWidth = if fullWidth then innerWidth else math.min(RaidPartyTitleLayout.TitleMaxWidth, innerWidth)
	return {
		ShowTitle = showTitle,
		FooterHeight = footerHeight,
		TitleWidth = titleWidth,
		LabelHeight = labelHeight,
		FieldHeight = fieldHeight,
		LabelSize = labelSize,
		InputSize = inputSize,
		CountSize = countSize,
		CountWidth = math.max(84, countSize * 5),
		ButtonHeight = buttonHeight,
		VisibilityHeight = visibilityHeight,
		CreateHeight = createHeight,
		CardsHeight = cardsHeight,
		SlotSize = slotSize,
	}
end

export type RoomChrome = {
	ShowEdit: boolean,
	Wrapped: boolean,
	FontSize: number,
	TextWidth: number,
	TextHeight: number,
	Hit: number,
	Gap: number,
	ClusterWidth: number,
	RowHeight: number,
	BodyOffset: number,
}

-- 한글은 대체 글꼴에서 거의 정사각형입니다. 공백이 있어도 첫 단어에서 끊지 않도록 문장 전체 폭을 추정합니다.
function RaidPartyTitleLayout.estimateUnwrappedWidth(source: string, fontSize: number): number
	local hangul = 0
	local narrow = 0
	local spaces = 0
	for _, code in utf8.codes(source) do
		if code <= 32 then
			spaces += 1
		elseif code > 127 then
			hangul += 1
		else
			narrow += 1
		end
	end
	return math.ceil(hangul * fontSize * 1.05 + narrow * fontSize * 0.56 + spaces * fontSize * 0.33)
end

-- 측정값이 첫 단어 폭에 그치면 문장 전체 추정값을 씁니다. 측정이 문장 전체를 담으면 그 폭을 유지합니다.
function RaidPartyTitleLayout.resolvedTitleWidth(measuredX: number, estimate: number): number
	local width = math.max(0, measuredX)
	if estimate > width * 1.333 then
		return math.ceil(estimate)
	end
	return math.ceil(width)
end

function RaidPartyTitleLayout.roomMeasure(contentWidth: number, scale: number, showEdit: boolean): (number, number)
	local hit = if showEdit then RaidPartyTitleLayout.touch(scale) else 0
	local gap = if showEdit then RaidPartyTitleLayout.RoomGap else 0
	local fontSize = RaidPartyTitleLayout.readable(RaidPartyTitleLayout.RoomTitleDesign, scale, 18)
	local maxText = math.max(fontSize * 2, contentWidth - hit - gap)
	return maxText, fontSize
end

function RaidPartyTitleLayout.roomChrome(
	contentWidth: number,
	scale: number,
	showEdit: boolean,
	measuredWidth: number,
	measuredHeight: number
): RoomChrome
	local hit = if showEdit then RaidPartyTitleLayout.touch(scale) else 0
	local gap = if showEdit then RaidPartyTitleLayout.RoomGap else 0
	local fontSize = RaidPartyTitleLayout.readable(RaidPartyTitleLayout.RoomTitleDesign, scale, 18)
	local maxText = math.max(fontSize * 2, contentWidth - hit - gap)
	local unwrapped = math.max(fontSize, math.ceil(measuredWidth))
	local fits = unwrapped <= maxText
	local textWidth = if fits then unwrapped else maxText
	local lineHeight = math.max(fontSize + 6, math.ceil(measuredHeight))
	local lines = if fits then 1 else math.max(2, math.ceil(unwrapped / math.max(1, maxText)))
	local textHeight = lineHeight * lines
	local clusterWidth = textWidth + gap + hit
	local rowHeight = math.max(textHeight, hit)
	return {
		ShowEdit = showEdit,
		Wrapped = not fits,
		FontSize = fontSize,
		TextWidth = textWidth,
		TextHeight = textHeight,
		Hit = hit,
		Gap = gap,
		ClusterWidth = clusterWidth,
		RowHeight = rowHeight,
		BodyOffset = rowHeight + 12,
	}
end

-- 키보드가 하단을 가릴 때 패널을 올릴 픽셀입니다. 제목 입력란의 위쪽이 화면 안에 남게 줄입니다.
function RaidPartyTitleLayout.keyboardLift(
	footerBottom: number,
	titleTop: number,
	hostHeight: number,
	titleHeight: number
): number
	if hostHeight <= 0 then
		return 0
	end
	local limit = math.max(titleHeight + 12, math.floor(hostHeight * 0.42))
	local delta = math.max(0, footerBottom - limit)
	local nextTop = titleTop - delta
	if nextTop < 8 then
		delta = math.max(0, delta - (8 - nextTop))
	end
	return delta
end

return RaidPartyTitleLayout
