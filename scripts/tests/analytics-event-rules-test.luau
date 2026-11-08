-- Analytics event rules. Concatenated after AnalyticsEventConfig.luau and AnalyticsEventRules.luau.

local passed = 0
local failed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
	else
		failed += 1
		print("FAIL " .. message)
	end
end

local function cents(value: number): number
	return math.floor(value * 100 + 0.5)
end

local sent = {}
local function mockSend(body)
	table.insert(sent, body)
end

local function deliver(body): boolean
	local accepted = AnalyticsEventRules.validate(body)
	check(accepted == true, body.Name .. " payload is valid")
	check(typeof(body.Field1) == "string" and typeof(body.Field2) == "string" and typeof(body.Field3) == "string", body.Name .. " fields are strings")
	check(typeof(body.Value) == "number", body.Name .. " value stays a number")
	check(body.Field1 ~= "42" and body.Field2 ~= "42" and body.Field3 ~= "42", body.Name .. " does not carry a user id")
	return AnalyticsEventRules.emit(mockSend, body)
end

local total = AnalyticsEventRules.totalPayload(4, "12", AnalyticsEventRules.auraPowerBand(23), 1500)
local level = AnalyticsEventRules.levelUpPayload(101, 7, 12, 40)
local aura = AnalyticsEventRules.auraPayload(11, 4, 8, 5.8)
local stageShot = AnalyticsEventRules.captureStage("match-1", "101", "4", 5.8)
local stageState, stage = AnalyticsEventRules.stageResult(stageShot, "match-1", "Win")
check(total ~= nil and total.Name == "TotalData" and total.Field1 == "4" and total.Field2 == "12" and total.Field3 == "20-29" and total.Value == 1500, "TotalData field order")
check(level ~= nil and level.Name == "LevelUpData" and level.Field1 == "101" and level.Field2 == "7" and level.Field3 == "10-49" and level.Value == 40, "LevelUpData field order")
check(aura ~= nil and aura.Name == "AuraPowerUpData" and aura.Field1 == "11" and aura.Field2 == "4" and aura.Field3 == "1-9" and aura.Value == 5.8, "AuraPowerUpData field order")
check(stage ~= nil and stage.Name == "StageData" and stage.Field1 == "101" and stage.Field2 == "4" and stage.Field3 == "Win" and stage.Value == 5.8, "StageData field order")
check(deliver(total :: any) and deliver(level :: any) and deliver(aura :: any) and deliver(stage :: any), "mock sender receives four events")
check(#sent == 4, "four events were delivered")

local function band(value: number, kind: string): string?
	if kind == "unit" then
		return AnalyticsEventRules.unitFragmentBand(value)
	elseif kind == "auraShard" then
		return AnalyticsEventRules.auraShardBand(value)
	end
	return AnalyticsEventRules.auraPowerBand(value)
end

local fragmentEdges = { [0] = "0", [1] = "1-9", [9] = "1-9", [10] = "10-49", [49] = "10-49", [50] = "50-99", [99] = "50-99", [100] = "100-499", [499] = "100-499", [500] = "500+" }
for value, label in fragmentEdges do
	check(band(value, "unit") == label, "unit fragment band " .. tostring(value))
	check(band(value, "auraShard") == label, "aura shard band " .. tostring(value))
end
local powerEdges = { [0] = "0", [1] = "1-9", [9] = "1-9", [10] = "10-19", [19] = "10-19", [90] = "90-99", [99] = "90-99", [100] = "100+", [101] = "100+" }
for value, label in powerEdges do
	check(band(value, "power") == label, "aura power band " .. tostring(value))
end
check(AnalyticsEventRules.unitFragmentBand(-1) == nil and AnalyticsEventRules.auraPowerBand(0 / 0) == nil, "invalid balances have no band")

local reached7 = AnalyticsEventRules.levelUpPayload(101, 7, 0, 10)
local stayed6 = AnalyticsEventRules.levelUpPayload(101, 6, 0, 10)
check(reached7 ~= nil and stayed6 == nil, "level 6 to 7 is recorded and 5 to 6 is not")

local function spendLevel(gold: number, fragments: number, goldCost: number, fragmentCost: number, fromLevel: number)
	if gold < goldCost or fragments < fragmentCost then
		return nil
	end
	return AnalyticsEventRules.levelUpPayload(101, fromLevel + 1, fragments - fragmentCost, gold - goldCost)
end
check(spendLevel(30, 4, 50, 1, 8) == nil, "a level up without enough gold is not recorded")
local spent = spendLevel(90, 20, 50, 8, 6)
check(spent ~= nil and spent.Value == 40 and spent.Field3 == "10-49", "the event uses the balance after the spend")

local weighted, weightedReason = AnalyticsEventRules.weightedAverage({
	{ Level = 10, Energy = 2 },
	{ Level = 7, Energy = 5 },
	{ Level = 4, Energy = 8 },
})
check(weightedReason == nil and weighted ~= nil and cents(weighted :: number) == 580, "weighted average of 10, 7, 4 with energy 2, 5, 8 is 5.80")
local equalEnergy = AnalyticsEventRules.weightedAverage({
	{ Level = 10, Energy = 2 },
	{ Level = 7, Energy = 2 },
	{ Level = 4, Energy = 2 },
})
local mean = AnalyticsEventRules.arithmeticMean({ 10, 7, 4 })
check(equalEnergy == mean, "equal energy matches the arithmetic mean")
local ignoredZero = AnalyticsEventRules.weightedAverage({
	{ Level = 10, Energy = 2 },
	{ Level = 99, Energy = 0 },
})
check(ignoredZero == 10, "zero energy does not change the average")
local emptyAverage, emptyReason = AnalyticsEventRules.weightedAverage({})
local zeroAverage, zeroReason = AnalyticsEventRules.weightedAverage({ { Level = 3, Energy = 0 } })
local badAverage, badReason = AnalyticsEventRules.weightedAverage({
	{ Level = 3, Energy = 2 },
	{ Level = 4, Energy = -1 },
})
local nanAverage, nanReason = AnalyticsEventRules.weightedAverage({ { Level = 0 / 0, Energy = 2 } })
local infiniteAverage, infiniteReason = AnalyticsEventRules.weightedAverage({ { Level = math.huge, Energy = 2 } })
check(emptyAverage == nil and emptyReason == "Empty", "an empty deck is omitted")
check(zeroAverage == nil and zeroReason == "ZeroEnergy", "zero total energy is omitted")
check(badAverage == nil and badReason == "Invalid", "negative energy omits the event")
check(nanAverage == nil and nanReason == "Invalid" and infiniteAverage == nil and infiniteReason == "Invalid", "NaN and infinity omit the event")

local steps = {
	{ AreaId = 20, Stage = 1 },
	{ AreaId = 20, Stage = 2 },
	{ AreaId = 3, Stage = 1 },
	{ AreaId = 3, Stage = 2 },
}
local cleared = { ["3:1"] = true }
local function isCleared(areaId: number, stage: number): boolean
	return cleared[tostring(areaId) .. ":" .. tostring(stage)] == true
end
check(AnalyticsEventRules.highestProgress(steps, isCleared) == "3", "progress follows area order, not the larger stage id")
cleared["20:1"] = true
check(AnalyticsEventRules.highestProgress(steps, isCleared) == "3", "replaying an earlier stage does not lower progress")
cleared = {}
check(AnalyticsEventRules.highestProgress(steps, isCleared) == "0", "no clear is recorded as 0")

local today = 20261108
check(AnalyticsEventRules.claimDaily(0, today) == true, "the first lobby join of the UTC day can send TotalData")
check(AnalyticsEventRules.claimDaily(today, today) == false, "the same UTC day does not send TotalData again")
check(AnalyticsEventRules.claimDaily(today, 20261109) == true, "the next UTC day can send a new TotalData")
check(AnalyticsEventRules.allowGrowth(true) == false and AnalyticsEventRules.allowGrowth(false) == true, "a test profile is excluded and a normal profile is not")

local startAverage = AnalyticsEventRules.weightedAverage({
	{ Level = 10, Energy = 2 },
	{ Level = 7, Energy = 5 },
	{ Level = 4, Energy = 8 },
})
local shot = AnalyticsEventRules.captureStage("battle-7", "203", "6", startAverage :: number)
local changedAverage = AnalyticsEventRules.weightedAverage({ { Level = 20, Energy = 1 } })
local afterWin, winPayload = AnalyticsEventRules.stageResult(shot, "battle-7", "Win")
check(winPayload ~= nil and winPayload.Value == startAverage and winPayload.Value ~= changedAverage, "a later deck change does not replace the start snapshot")
check(winPayload.Field1 == "203" and winPayload.Field3 == "Win", "StageData keeps the sheet id and Win")
local afterLobby, abandonPayload = AnalyticsEventRules.stageResult(afterWin, "battle-7", "Abandon")
check(abandonPayload == nil and afterLobby.Reported == true, "returning to the lobby after Win does not add Abandon")
local _, duplicatePayload = AnalyticsEventRules.stageResult(afterWin, "battle-7", "Win")
check(duplicatePayload == nil, "a duplicate result callback is ignored")
local openShot = AnalyticsEventRules.captureStage("battle-8", "101", "2", 4)
check(openShot.Reported == false, "a disconnect is not classified as Abandon")
local afterLose, losePayload = AnalyticsEventRules.stageResult(openShot, "battle-8", "Lose")
check(losePayload ~= nil and losePayload.Field3 == "Lose", "a confirmed defeat is Lose")
local _, unknownPayload = AnalyticsEventRules.stageResult(afterLose, "battle-9", "Abandon")
check(unknownPayload == nil, "a different battle id cannot reuse the previous result")

local continued = true
local apiOk = AnalyticsEventRules.emit(function()
	error("analytics down")
end, total :: any)
check(apiOk == false and continued == true, "an analytics error does not stop the caller")
local invalidValue = {
	Name = "TotalData",
	Field1 = "1",
	Field2 = "0",
	Field3 = "0",
	Value = 0 / 0,
}
local valueOk = AnalyticsEventRules.validate(invalidValue)
check(valueOk == false, "NaN value is rejected")

print(string.format("analytics-event-rules: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("analytics-event-rules failed")
end
