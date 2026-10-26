--!strict
-- Studio Client Command Bar: require(game.ReplicatedStorage.Shared.Tests.GachaTest).run()
local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")

local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local Gacha = require(Shared:WaitForChild("Gacha"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local GradeData = require(Data:WaitForChild("GradeData"))
local UnitData = require(Data:WaitForChild("UnitData"))

local GachaTest = {}

local function contains(unitIds: { number }, unitId: number): boolean
	for _, id in unitIds do
		if id == unitId then
			return true
		end
	end

	return false
end

local function own(data: PlayerDataSchema.PlayerData, unitId: number)
	data.Units[PlayerDataSchema.unitKey(unitId)] = {
		Level = 1,
		TotalFragments = 0,
		RemainingFragments = 0,
	}
end

local function alwaysZero(): number
	return 0
end

function GachaTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	local function conditionOf(unitId: number): string?
		local unit = UnitData.getUnit(unitId)
		if unit == nil then
			return nil
		end

		return unit.GachaCondition
	end

	check(conditionOf(139) == Enums.GachaCondition.Never, "139 is Never")
	check(conditionOf(125) == Enums.GachaCondition.Always, "125 is Always")
	check(conditionOf(104) == Enums.GachaCondition.Always, "gacha unit 104 is Always")
	check(conditionOf(103) == Enums.GachaCondition.OwnedOnly, "103 is OwnedOnly")
	check(conditionOf(132) == Enums.GachaCondition.OwnedOnly, "132 is OwnedOnly")
	check(conditionOf(101) == Enums.GachaCondition.Never, "default unit 101 is Never")

	local mixed = {
		{ UnitId = 104, Kind = "Fragment" :: "Fragment", RemainingFragments = 2 },
		{ UnitId = 110, Kind = "Unit" :: "Unit", RemainingFragments = 0 },
		{ UnitId = 125, Kind = "Fragment" :: "Fragment", RemainingFragments = 1 },
		{ UnitId = 104, Kind = "Unit" :: "Unit", RemainingFragments = 0 },
	}
	local revealed = Gacha.newUnitResults(mixed)
	check(#revealed == 2 and revealed[1].UnitId == 110 and revealed[2].UnitId == 104, "new units keep server order and skip fragments")

	local common = GradeData.getGrade(Enums.Grade.Common)
	local rare = GradeData.getGrade(Enums.Grade.Rare)
	local epic = GradeData.getGrade(Enums.Grade.Epic)
	local legendary = GradeData.getGrade(Enums.Grade.Legendary)
	local champion = GradeData.getGrade(Enums.Grade.Champion)
	check(common ~= nil and rare ~= nil and epic ~= nil and legendary ~= nil and champion ~= nil, "grades load")
	if common ~= nil and rare ~= nil and epic ~= nil and legendary ~= nil and champion ~= nil then
		check(common.NormalGachaRate > 0 and rare.NormalGachaRate > 0 and epic.NormalGachaRate > 0, "normal ticket rolls Common Rare Epic")
		check(legendary.NormalGachaRate == 0 and champion.NormalGachaRate == 0, "normal ticket skips Legendary and Champion")
		check(common.PremiumGachaRate == 0 and champion.PremiumGachaRate == 0, "premium ticket skips Common and Champion")
		check(rare.PremiumGachaRate > 0 and epic.PremiumGachaRate > 0 and legendary.PremiumGachaRate > 0, "premium ticket rolls Rare Epic Legendary")
	end

	local empty = PlayerDataSchema.createDefault()
	local normalPool = Gacha.getEligibleUnitIds(empty, Constants.ItemId.NormalSummonTicket)
	check(not contains(normalPool, 139), "139 stays out of the normal pool")
	check(not contains(normalPool, 101), "unowned default unit stays out")
	check(not contains(normalPool, 103) and not contains(normalPool, 132), "unowned OwnedOnly units stay out")
	check(contains(normalPool, 125) and contains(normalPool, 104), "Always units stay in")

	own(empty, 103)
	local ownedPool = Gacha.getEligibleUnitIds(empty, Constants.ItemId.NormalSummonTicket)
	check(contains(ownedPool, 103), "owned 103 enters the pool")
	check(not contains(ownedPool, 132), "unowned 132 stays out")
	check(not contains(ownedPool, 139), "owned check does not add 139")

	local broke = PlayerDataSchema.createDefault()
	broke.Items.NormalSummonTicket = 1
	local rejected = Gacha.tryPull(broke, Constants.ItemId.Gold, 1, alwaysZero)
	check(rejected.Success == false and rejected.Reason == Gacha.Reason.InvalidTicket, "gold is not a summon ticket")
	check(broke.Items.NormalSummonTicket == 1 and next(broke.Units) == nil, "invalid ticket does not spend or grant")

	local short = PlayerDataSchema.createDefault()
	short.Items.NormalSummonTicket = 1
	local tooMany = Gacha.tryPull(short, Constants.ItemId.NormalSummonTicket, 2, alwaysZero)
	check(tooMany.Success == false and tooMany.Reason == Gacha.Reason.NotEnoughTickets, "short ticket stack is rejected")
	check(short.Items.NormalSummonTicket == 1 and next(short.Units) == nil, "failed pull keeps the ticket")
	check(short.Account.FirstGachaSummoned == false, "a failed pull does not record the first gacha summon")

	local first = PlayerDataSchema.createDefault()
	first.Items.NormalSummonTicket = 2
	local opened = Gacha.tryPull(first, Constants.ItemId.NormalSummonTicket, 2, alwaysZero)
	check(opened.Success == true and #opened.Results == 2, "two tickets grant two results")
	check(opened.Results[1].UnitId == 104 and opened.Results[1].Kind == "Unit", "first copy is the unit")
	check(opened.Results[2].UnitId == 104 and opened.Results[2].Kind == "Fragment", "second copy is one fragment")
	check(opened.Results[2].RemainingFragments == 1, "fragment count is 1")
	check(first.Items.NormalSummonTicket == 0, "both tickets are spent")
	check(first.Account.FirstGachaSummoned == true, "a successful pull records the first gacha summon")
	local doppel = first.Units[PlayerDataSchema.unitKey(104)]
	check(doppel ~= nil and doppel.Level == UnitData.getStartLevel(104) and doppel.TotalFragments == 1 and doppel.RemainingFragments == 1, "unit record keeps one fragment")

	local epicRoll = PlayerDataSchema.createDefault()
	epicRoll.Items.NormalSummonTicket = 1
	local epicResult = Gacha.tryPull(epicRoll, Constants.ItemId.NormalSummonTicket, 1, function()
		return 0.99
	end)
	check(epicResult.Success and epicResult.Results[1].UnitId == 125 and epicResult.Results[1].Kind == "Unit", "high normal roll grants unowned 125")
	local epicUnit = UnitData.getUnit(125)
	local epicGrade = if epicUnit ~= nil then GradeData.getGrade(epicUnit.Grade) else nil
	local epicRecord = epicRoll.Units[PlayerDataSchema.unitKey(125)]
	check(
		epicGrade ~= nil and epicRecord ~= nil and epicRecord.Level == epicGrade.MinLevel,
		"new unit starts at its grade MinLevel"
	)

	own(epicRoll, 103)
	epicRoll.Items.NormalSummonTicket = 1
	local rollIndex = 0
	local ownedEpic = Gacha.tryPull(epicRoll, Constants.ItemId.NormalSummonTicket, 1, function()
		rollIndex += 1
		if rollIndex % 2 == 1 then
			return 0.99
		end

		return 0
	end)
	check(ownedEpic.Success and ownedEpic.Results[1].UnitId == 103 and ownedEpic.Results[1].Kind == "Fragment", "owned 103 is the first epic candidate")

	local premium = PlayerDataSchema.createDefault()
	premium.Items.SpecialSummonTicket = 1
	local premiumResult = Gacha.tryPull(premium, Constants.ItemId.SpecialSummonTicket, 1, alwaysZero)
	check(premiumResult.Success and premiumResult.Results[1].UnitId == 110 and premiumResult.Results[1].Kind == "Unit", "premium starts at the first rare unit")
	check(premium.Items.SpecialSummonTicket == 0 and premium.Items.NormalSummonTicket == 0, "premium pull spends only the special ticket")

	local oddsData = PlayerDataSchema.createDefault()
	local odds = Gacha.getCurrentOdds(oddsData, Constants.ItemId.NormalSummonTicket)
	local chanceTotal = 0
	local commonChance = 0
	local rareChance = 0
	local epicChance = 0
	for _, row in odds do
		chanceTotal += row.Chance
		check(row.GradeId ~= Enums.Grade.Legendary and row.GradeId ~= Enums.Grade.Champion, "normal odds omit zero-rate grades")
		check(#row.UnitIds > 0 and row.Weight > 0, "odds rows keep a real bucket")
		if row.GradeId == Enums.Grade.Common then
			commonChance = row.Chance
		elseif row.GradeId == Enums.Grade.Rare then
			rareChance = row.Chance
		elseif row.GradeId == Enums.Grade.Epic then
			epicChance = row.Chance
		end
	end
	check(math.abs(chanceTotal - 1) < 0.000001, "normal odds renormalize to 1")
	if common ~= nil and rare ~= nil and epic ~= nil then
		local normalWeight = common.NormalGachaRate + rare.NormalGachaRate + epic.NormalGachaRate
		check(math.abs(commonChance - common.NormalGachaRate / normalWeight) < 0.000001, "common chance matches the remaining weight")
		check(math.abs(rareChance - rare.NormalGachaRate / normalWeight) < 0.000001, "rare chance matches the remaining weight")
		check(math.abs(epicChance - epic.NormalGachaRate / normalWeight) < 0.000001, "epic chance matches the remaining weight")
	end
	check(#Gacha.getCurrentOdds(oddsData, Constants.ItemId.Gold) == 0, "gold has no summon odds")

	local fresh = PlayerDataSchema.reconcile({})
	check(fresh.Account.FirstGachaSummoned == false, "a new account has not used the gacha")
	local alreadySummoned = PlayerDataSchema.reconcile({
		Units = {
			[PlayerDataSchema.unitKey(118)] = { Level = 1, TotalFragments = 0, RemainingFragments = 0 },
		},
	})
	check(alreadySummoned.Account.FirstGachaSummoned == true, "an owned gacha unit counts as already summoned")
	local explicit = PlayerDataSchema.reconcile({
		Account = { FirstGachaSummoned = false },
		Units = {
			[PlayerDataSchema.unitKey(118)] = { Level = 1, TotalFragments = 0, RemainingFragments = 0 },
		},
	})
	check(explicit.Account.FirstGachaSummoned == false, "an explicit false stays false")

	if #failures > 0 then
		error(`[GachaTest] {#failures} failed: {table.concat(failures, " | ")}`)
	end

	print("[GachaTest] passed")
end

return GachaTest
