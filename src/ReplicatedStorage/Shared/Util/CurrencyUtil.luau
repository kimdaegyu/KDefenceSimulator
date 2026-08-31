--!strict
--[[
	CurrencyUtil
	역할: 재화 수치를 UI 표시용 문자열로 변환합니다.
]]

local CurrencyUtil = {}

local function formatInteger(value: number): string
	local negative = value < 0
	local digits = tostring(math.abs(math.floor(value)))
	local parts: { string } = {}

	while #digits > 3 do
		table.insert(parts, 1, string.sub(digits, -3))
		digits = string.sub(digits, 1, -4)
	end

	table.insert(parts, 1, digits)

	local formatted = table.concat(parts, ",")
	if negative then
		return "-" .. formatted
	end

	return formatted
end

-- 재화 수치를 천 단위 구분자가 포함된 문자열로 반환합니다. 예) 99999999 -> "99,999,999"
function CurrencyUtil.format(amount: number): string
	if typeof(amount) ~= "number" or amount ~= amount then
		return "0"
	end

	return formatInteger(amount)
end

return CurrencyUtil
