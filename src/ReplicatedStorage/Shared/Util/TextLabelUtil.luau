--!strict
--[[
	TextLabelUtil
	역할: 코드로 만드는 TextLabel 은 자동 번역을 켜지 않습니다.
	      문구는 Localization 으로 넣은 뒤에 다시 번역되지 않습니다.
]]

local TextLabelUtil = {}

function TextLabelUtil.create(): TextLabel
	local label = Instance.new("TextLabel")
	label.AutoLocalize = false
	return label
end

return TextLabelUtil
