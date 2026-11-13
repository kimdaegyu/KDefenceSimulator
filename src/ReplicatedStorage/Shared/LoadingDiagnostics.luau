--!strict
--[[
	LoadingDiagnostics
	역할: 로딩 상태 전환 한 줄을 클라이언트·서버 출력에 남깁니다.
	매 프레임 로그는 쓰지 않고, 유저 저장 데이터 본문은 받지 않습니다.
]]

local MAX_FAILED_IDS = 8

local LoadingDiagnostics = {}
-- Shared source revision: PlaceVersion alone cannot show whether both places received this code.
LoadingDiagnostics.Revision = "raid-return-20261113-r3"

local REDACTED_KEYS: { [string]: boolean } = {
	Data = true,
	PlayerData = true,
	Document = true,
	Payload = true,
	Draft = true,
	AccessCode = true,
	ReservedServerAccessCode = true,
}

local function appendField(parts: { string }, key: string, value: string)
	if value == "" then
		return
	end
	table.insert(parts, `{key}={value}`)
end

function LoadingDiagnostics.record(side: string, fields: { [string]: any })
	local parts = { "[Loading]", `side={side}`, `CodeRevision={LoadingDiagnostics.Revision}` }
	local keys: { string } = {}
	for key, value in fields do
		if not REDACTED_KEYS[key] and value ~= nil then
			table.insert(keys, key)
		end
	end
	table.sort(keys)

	for _, key in keys do
		local value = fields[key]
		local valueType = typeof(value)
		if valueType == "string" or valueType == "number" or valueType == "boolean" then
			appendField(parts, key, tostring(value))
		elseif valueType == "table" then
			local list = value :: { string }
			local shown = math.min(#list, MAX_FAILED_IDS)
			local text = table.concat(list, ",", 1, shown)
			if #list > MAX_FAILED_IDS then
				text ..= `,+{#list - MAX_FAILED_IDS}`
			end
			appendField(parts, key, text)
		end
	end

	print(table.concat(parts, " "))
end

return LoadingDiagnostics
