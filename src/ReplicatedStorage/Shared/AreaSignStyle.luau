--!strict
--[[
	AreaSignStyle
	역할: 로비 지역 간판의 공통 글꼴, 크기, 윤곽.
	      지역별 색은 AreaDataSheet 의 NameColor / ClearedNameColor / LiberationColor 를 씁니다.
]]

local AreaSignStyle = {}

-- 시트 값이 비었거나 형식이 잘못됐을 때의 공통 색.
AreaSignStyle.DefaultNameColor = Color3.fromRGB(170, 160, 196)
AreaSignStyle.DefaultClearedNameColor = Color3.fromRGB(236, 230, 246)
AreaSignStyle.DefaultLiberationColor = Color3.fromRGB(190, 170, 255)

AreaSignStyle.Font = Enum.Font.GothamBold
-- 좌우 각 9%. 글자 묶음이 쓰는 너비는 간판의 82%이고 가운데에 둔다.
AreaSignStyle.ContentWidthScale = 0.82
-- 클리어 전 이름 대비 장소 이름 크기.
AreaSignStyle.ClearedScale = 0.86
AreaSignStyle.MinTextSize = 14
-- 짧은 이름 상한. 직전 91px / 높이 71.5% 의 120% 입니다.
AreaSignStyle.MaxTextSize = 109
AreaSignStyle.MaxHeightRatio = 0.858
-- 이 비율보다 작아지면 간판 폭을 조금 늘린다.
AreaSignStyle.ComfortRatio = 0.8
-- 번호와 구분자가 붙어도 긴 영문 이름이 82% 너비 안에 한 줄로 남도록 허용하는 최대 폭.
AreaSignStyle.MaxWidthScale = 2.36
-- 지역 번호는 이름보다 조금 작고, 이름 색을 차분한 색으로 섞습니다.
AreaSignStyle.NumberScale = 0.78
AreaSignStyle.TitleGapRatio = 0.28
AreaSignStyle.NumberCalmTarget = Color3.fromRGB(198, 190, 214)
AreaSignStyle.NumberCalmMix = 0.5
AreaSignStyle.NumberOutlineTransparency = 0.45

-- 밝은 하늘에서도 읽히되, 굵은 테두리로 글자가 거칠어지지 않게 한다.
AreaSignStyle.OutlineColor = Color3.fromRGB(42, 24, 72)
AreaSignStyle.OutlineThickness = 1
AreaSignStyle.OutlineTransparency = 0.15
-- 글자를 덮지 않는 얇은 후광.
AreaSignStyle.GlowThickness = 1.25
AreaSignStyle.GlowTransparency = 0.72
-- 배경과 글자의 명도 차이가 이 배율보다 작으면 색상은 유지한 채 밝기만 살짝 맞춘다.
AreaSignStyle.MinContrastRatio = 3.2

AreaSignStyle.IconItemId = 10070
-- 장소 이름 높이 대비 문양 크기. 번호·구분자·이름·문양의 간격은 TitleGapRatio 를 씁니다.
AreaSignStyle.IconScale = 0.78
-- 이미 이보다 선명하면 올리지 않는다.
AreaSignStyle.PixelsPerStud = 80
AreaSignStyle.MinCanvasSize = 480

local function linearize(channel: number): number
	if channel <= 0.04045 then
		return channel / 12.92
	end
	return ((channel + 0.055) / 1.055) ^ 2.4
end

local function luminance(color: Color3): number
	return linearize(color.R) * 0.2126 + linearize(color.G) * 0.7152 + linearize(color.B) * 0.0722
end

local function contrastRatio(first: Color3, second: Color3): number
	local lighter = math.max(luminance(first), luminance(second))
	local darker = math.min(luminance(first), luminance(second))
	return (lighter + 0.05) / (darker + 0.05)
end

-- 시트 색의 색조는 두고, 배경과 너무 가까우면 밝기만 벌린다.
function AreaSignStyle.withContrast(color: Color3, background: Color3): Color3
	if contrastRatio(color, background) >= AreaSignStyle.MinContrastRatio then
		return color
	end

	local toward = if luminance(background) > 0.5 then Color3.new(0, 0, 0) else Color3.new(1, 1, 1)
	local adjusted = color
	for step = 1, 7 do
		adjusted = color:Lerp(toward, step * 0.06)
		if contrastRatio(adjusted, background) >= AreaSignStyle.MinContrastRatio then
			return adjusted
		end
	end

	return adjusted
end

function AreaSignStyle.numberSize(textSize: number): number
	return math.max(10, math.floor(textSize * AreaSignStyle.NumberScale))
end

function AreaSignStyle.pieceGap(textSize: number): number
	return math.max(3, math.floor(AreaSignStyle.numberSize(textSize) * AreaSignStyle.TitleGapRatio))
end

-- 지역 색의 색조를 남기되, 이름보다 옅게 둡니다.
function AreaSignStyle.numberColor(nameColor: Color3): Color3
	return nameColor:Lerp(AreaSignStyle.NumberCalmTarget, AreaSignStyle.NumberCalmMix)
end

return AreaSignStyle
