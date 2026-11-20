local isServer = false
local cloudCalls = 0
local failCloud = false
local removingCallbacks = {}
local players = {
	LocalPlayer = nil,
	PlayerRemoving = { Connect = function(_, callback) table.insert(removingCallbacks, callback) end },
}
local function makeTable(prefix, suppliedEntries)
	local values = {}
	for _, language in { "ko", "ja", "id", "vi", "th", "hi", "es", "pt" } do
		values[language] = (if prefix then prefix .. "-" else "") .. language .. " {count}"
	end
	local entries = suppliedEntries or {
		{ Key = "Sample.Text", Source = "Source {count}", Values = values },
		{ Key = "Sample.Partial", Source = "Partial source", Values = { ja = "manual-ja", vi = "" } },
	}
	local object = { SourceLocaleId = "en-us" }
	function object:IsA(name) return name == "LocalizationTable" end
	function object:GetEntries() return entries end
	function object:GetTranslator(locale)
		return {
			FormatByKey = function(_, key, args)
				for _, entry in entries do
					if entry.Key == key then
						local text = if locale == "en-us" then entry.Source else entry.Values[locale]
						assert(text, "missing local value")
						return (string.gsub(text, "{([^{}]+)}", function(name)
							return if args and args[name] then args[name] else "{" .. name .. "}"
						end))
					end
				end
				error("unknown key")
			end,
		}
	end
	return object
end
local activeTable = makeTable(nil)
local service = {}
function service:FindFirstChild(name)
	assert(name == "KDefenceSimulator")
	return activeTable
end
function service:GetTranslatorForPlayerAsync(player)
	cloudCalls += 1
	if failCloud then error("offline") end
	local locale = player.LocaleId
	return { FormatByKey = function(_, key)
		if key == "Unknown.Key" then error("unknown key") end
		return "cloud-" .. locale
	end }
end
function service:GetTranslatorForLocaleAsync(_)
	return { FormatByKey = function() error("no cloud source") end }
end
local game = { GetService = function(_, name)
	if name == "LocalizationService" then return service end
	if name == "Players" then return players end
	if name == "RunService" then return { IsServer = function() return isServer end } end
	error(name)
end }
local warn = function(...) end
