--!strict
--[[
	RgbColor
	역할: "r;g;b" (각 성분 0~255) 문자열을 Color3 로 읽습니다.
	      GroundColor 와 지역 간판 색이 같은 형식을 씁니다.
]]

local RgbColor = {}

function RgbColor.parse(value: string?): Color3?
	if value == nil then
		return nil
	end

	local trimmed = string.gsub(value, "^%s+", ""):gsub("%s+$", "")
	if trimmed == "" then
		return nil
	end

	local channels = {}
	for token in string.gmatch(trimmed, "[^;]+") do
		local channel = string.gsub(token, "^%s+", ""):gsub("%s+$", "")
		local numberValue = tonumber(channel)
		if numberValue == nil or numberValue < 0 or numberValue > 255 then
			return nil
		end
		table.insert(channels, numberValue)
	end

	if #channels ~= 3 then
		return nil
	end

	return Color3.fromRGB(channels[1], channels[2], channels[3])
end

return RgbColor
