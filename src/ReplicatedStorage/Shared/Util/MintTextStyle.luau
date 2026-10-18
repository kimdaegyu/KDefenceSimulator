--!strict
--[[
	MintTextStyle
	역할: 민트 배경 위 어두운 글자에서 글자 외곽선만 끕니다.
	      버튼·패널의 Border UIStroke 와, 어두운 배경의 밝은 글자 외곽선은 건드리지 않습니다.
]]

export type TextGui = TextLabel | TextButton | TextBox

local TEXT_STROKE_NAME = "TextStroke"
local BASE_STROKE_ATTRIBUTE = "MintTextBaseStroke"

local MintTextStyle = {}

MintTextStyle.Ink = Color3.fromRGB(33, 26, 48)

local function textOutline(gui: TextGui): UIStroke?
	local stroke = gui:FindFirstChild(TEXT_STROKE_NAME)
	if stroke == nil or not stroke:IsA("UIStroke") then
		return nil
	end
	if stroke.ApplyStrokeMode ~= Enum.ApplyStrokeMode.Contextual then
		return nil
	end
	return stroke
end

-- 민트 배경이 켜진 상태. 글자색은 #211A30, 글자 외곽선은 숨깁니다.
function MintTextStyle.apply(gui: TextGui)
	if gui:GetAttribute(BASE_STROKE_ATTRIBUTE) == nil then
		gui:SetAttribute(BASE_STROKE_ATTRIBUTE, gui.TextStrokeTransparency)
	end
	gui.TextColor3 = MintTextStyle.Ink
	gui.TextTransparency = 0
	gui.TextStrokeTransparency = 1
	local stroke = textOutline(gui)
	if stroke ~= nil then
		stroke.Enabled = false
	end
end

-- 민트 배경이 꺼진 상태. 호출자가 정한 글자색은 유지하고, 원래 글자 외곽선만 되돌립니다.
function MintTextStyle.showOnDark(gui: TextGui)
	local base = gui:GetAttribute(BASE_STROKE_ATTRIBUTE)
	if typeof(base) == "number" then
		gui.TextStrokeTransparency = base
	end
	local stroke = textOutline(gui)
	if stroke ~= nil then
		stroke.Enabled = true
	end
end

return MintTextStyle
