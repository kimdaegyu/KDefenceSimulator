--!strict
--[[
	CommonUtil
	역할: 공통 유틸리티 함수 모음.
]]

local CommonUtil = {}

function CommonUtil.hexToColor3(hexCode: string): Color3
	local normalizedHex = string.upper((string.gsub(hexCode, "^#", "")))

	if #normalizedHex ~= 6 or not string.match(normalizedHex, "^[%x][%x][%x][%x][%x][%x]$") then
		error(`[CommonUtil] Invalid hex color code: {hexCode}`)
	end

	local red = tonumber(string.sub(normalizedHex, 1, 2), 16)
	local green = tonumber(string.sub(normalizedHex, 3, 4), 16)
	local blue = tonumber(string.sub(normalizedHex, 5, 6), 16)

	if red == nil or green == nil or blue == nil then
		error(`[CommonUtil] Failed to parse hex color code: {hexCode}`)
	end

	return Color3.fromRGB(red, green, blue)
end

return CommonUtil
