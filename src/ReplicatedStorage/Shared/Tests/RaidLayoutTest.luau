--!strict
-- Studio: require(game.ReplicatedStorage.Shared.Tests.RaidLayoutTest).run()
local Shared = script.Parent.Parent

local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local BossRules = require(Shared:WaitForChild("Util"):WaitForChild("BossRules"))
local RaidLayout = require(Shared:WaitForChild("Util"):WaitForChild("RaidLayout"))
local RaidFocusOrder = require(Shared:WaitForChild("Util"):WaitForChild("RaidFocusOrder"))
local RaidDamageBoard = require(Shared:WaitForChild("Util"):WaitForChild("RaidDamageBoard"))

local RaidLayoutTest = {}

function RaidLayoutTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	local function near(actual: number, expected: number): boolean
		return math.abs(actual - expected) < 1e-4
	end

	check(IngameConstants.Raid.DurationSeconds == 180, "raid duration is 180")
	check(IngameConstants.Raid.FocusIntervalSeconds == 20, "raid focus interval is 20")
	check(IngameConstants.Raid.FocusWarningSeconds == 5, "raid focus warning is 5")
	check(IngameConstants.Raid.StartingEnergy == 10, "raid starting energy is 10")
	check(
		IngameConstants.Raid.FocusArrowColor == Color3.fromRGB(255, 30, 30),
		"raid focus arrow color"
	)
	check(IngameConstants.Raid.FocusArrowBobSeconds == 0.3, "raid focus arrow bob is 0.3")
	check(IngameConstants.Raid.CircleYawDegreesPerSecond == 3, "raid circle spins at 3 degrees per second")
	check(typeof(IngameConstants.StudioTest.RaidMember) == "boolean", "studio raid member flag")
	check(
		IngameConstants.StudioTest.RaidBotCount >= 1 and IngameConstants.StudioTest.RaidBotCount <= 3,
		"studio raid bot count is 1 to 3"
	)
	check(Constants.getMatchDurationSeconds("Raid") == 180, "raid match duration")
	check(Constants.getMatchDurationSeconds("Normal") == Constants.Match.DurationSeconds, "normal duration unchanged")
	check(Constants.getMatchDurationSeconds("Night") == Constants.Match.NightDurationSeconds, "night duration unchanged")
	check(IngameConstants.AreaLighting.Raid == IngameConstants.AreaLighting.Element, "raid uses element lighting")
	check(BossRules.shouldArm("Raid", 139) == true, "raid boss arms")
	check(BossRules.shouldArm("Raid", 0) == false, "raid without boss does not arm")
	check(BossRules.shouldArm("Normal", 1) == true, "normal boss still arms")

	local boss = RaidLayout.bossPosition(50)
	check(boss.X == 0 and boss.Y == 0 and boss.Z == 0, "boss summons at origin")

	local hours = { 1.5, 10.5, 7.5, 4.5 }
	for slot, hour in hours do
		check(RaidLayout.slotHour(slot) == hour, `slot {slot} hour`)
		local theta = math.rad(hour * 30)
		local tower = RaidLayout.towerPosition(slot, 50)
		local summon = RaidLayout.summonPosition(slot, 50)
		check(tower ~= nil and summon ~= nil, `slot {slot} positions`)
		if tower ~= nil and summon ~= nil then
			check(near(tower.X, math.sin(theta) * 50) and near(tower.Z, -math.cos(theta) * 50), `slot {slot} tower xz`)
			check(tower.Y == 1.5, `slot {slot} tower y`)
			check(near(summon.X, math.sin(theta) * 42) and near(summon.Z, -math.cos(theta) * 42), `slot {slot} summon xz`)
			check(summon.Y == 0.5, `slot {slot} summon y`)
			local towerFrame = RaidLayout.towerCFrame(tower)
			local look = towerFrame.LookVector
			local toOrigin = Vector3.new(-tower.X, 0, -tower.Z).Unit
			check(near(look.X, toOrigin.X) and near(look.Z, toOrigin.Z), `slot {slot} faces origin`)
			local _, _, roll = towerFrame:ToOrientation()
			check(near(math.deg(roll), IngameConstants.Raid.TowerRollDegrees), `slot {slot} roll`)
			local boss = RaidLayout.bossPosition(50)
			local behind = RaidLayout.cameraYawBehind(summon, boss)
			check(behind ~= nil, `slot {slot} camera yaw`)
			if behind ~= nil then
				local yaw = math.rad(behind)
				local flat = Vector3.new(boss.X - summon.X, 0, boss.Z - summon.Z).Unit
				check(near(math.sin(yaw), -flat.X) and near(math.cos(yaw), -flat.Z), `slot {slot} camera behind`)
			end
		end
	end

	check(IngameConstants.Raid.CharacterSummonY == 10, "character hold height is 10")
	check(IngameConstants.Raid.AuraParticleSizeScale == 2, "raid aura particle size scale is 2")
	check(IngameConstants.Raid.AuraMoteSizeScale == 5, "raid aura mote size scale is 5")
	check(IngameConstants.Raid.AuraMoteMoveSpeedScale == 2, "raid aura mote move speed scale is 2")
	check(IngameConstants.Raid.RaidBonus.AttackBonus == 20, "raid attack aura bonus is 20")
	check(IngameConstants.Raid.RaidBonus.AttackSpeedBonus == 20, "raid attack speed aura bonus is 20")
	check(IngameConstants.Raid.RaidBonus.DamageReduction == 20, "raid damage reduction aura bonus is 20")
	check(IngameConstants.Raid.RaidBonus.HealthRegen == 1500, "raid health regen aura bonus is 1500")
	check(RaidLayout.characterFeetY(nil) == 10, "missing ground keeps the character at 10")
	check(near(RaidLayout.characterFeetY(0), 0.25), "character stands just above the ground")
	check(RaidLayout.characterFeetY(20) == 10, "character feet stay within the allowed height")
	local stand = RaidLayout.characterCFrame(Vector3.new(4, 0.5, 0), Vector3.zero, 2, 0.25)
	check(near(stand.Position.Y, 2.25) and near(stand.Position.X, 4), "root height is feet plus hip at the summon x")

	local solo = RaidFocusOrder.record(RaidFocusOrder.empty(), 11)
	check(solo.current == 11 and solo.rotating == false and #solo.sequence == 1, "solo focus stays")

	local order = RaidFocusOrder.empty()
	for _, userId in { 3, 4, 2, 1 } do
		order = RaidFocusOrder.record(order, userId)
	end
	check(order.current == 3 and order.rotating == true, "first damager stays the focus")
	check(order.sequence[1] == 3 and order.sequence[2] == 4 and order.sequence[3] == 2 and order.sequence[4] == 1, "damage order is kept")
	local repeated = RaidFocusOrder.record(order, 4)
	check(repeated.current == 3 and #repeated.sequence == 4, "later damage does not reorder")

	local seen: { number } = {}
	local cursor = order
	for _ = 1, 4 do
		if cursor.current ~= nil then
			table.insert(seen, cursor.current)
		end
		cursor = RaidFocusOrder.advance(cursor, { 3, 4, 2, 1 })
	end
	check(seen[1] == 3 and seen[2] == 4 and seen[3] == 2 and seen[4] == 1, "focus cycles in damage order")
	check(cursor.current == 3, "the cycle returns to the first damager")

	local dropped = RaidFocusOrder.without(order, 4, { 3, 2, 1 })
	check(dropped.current == 3 and dropped.sequence[1] == 3 and dropped.sequence[2] == 2 and dropped.sequence[3] == 1, "removing a later user keeps the order")
	local focusedFour = RaidFocusOrder.advance(order, { 3, 4, 2, 1 })
	local killed = RaidFocusOrder.without(focusedFour, 4, { 3, 2, 1 })
	check(killed.current == 2 and killed.rotating == true, "destroyed focus moves to the next user")

	local only = RaidFocusOrder.advance(dropped, { 3 })
	check(only.current == 3 and only.rotating == false, "one living user stops rotation")

	check(RaidDamageBoard.format(2160000) == "2,160,000", "boss health grouping")
	check(RaidDamageBoard.format(3000000) == "3,000,000", "boss max health grouping")
	check(RaidDamageBoard.lostHealth(100, 0) == 100, "overkill records only remaining health")
	local bossHealth = 10000
	local damageA = 0
	local damageB = 0
	local function strike(owner: string, amount: number)
		local healthAfter = math.max(0, bossHealth - amount)
		local lost = RaidDamageBoard.lostHealth(bossHealth, healthAfter)
		bossHealth -= lost
		if owner == "A" then
			damageA += lost
		else
			damageB += lost
		end
	end
	strike("A", 1200)
	strike("B", 800)
	check(damageA == 1200 and damageB == 800 and bossHealth == 8000, "two summon owners split real boss damage")
	local ranked = RaidDamageBoard.rank({
		{ Slot = 1, UserId = 11, Name = "A", Damage = damageA },
		{ Slot = 2, UserId = 22, Name = "B", Damage = damageB },
	})
	check(ranked[1].Name == "A" and ranked[2].Name == "B", "higher damage is rank 1")
	strike("B", 500)
	ranked = RaidDamageBoard.rank({
		{ Slot = 1, UserId = 11, Name = "A", Damage = damageA },
		{ Slot = 2, UserId = 22, Name = "B", Damage = damageB },
	})
	check(ranked[1].Name == "B" and ranked[1].Damage == 1300 and ranked[2].Damage == 1200, "later damage takes rank 1")
	local tied = RaidDamageBoard.rank({
		{ Slot = 2, UserId = 22, Name = "B", Damage = 100 },
		{ Slot = 1, UserId = 11, Name = "A", Damage = 100 },
	})
	check(tied[1].Slot == 1 and tied[2].Slot == 2, "equal damage keeps slot order")

	if #failures > 0 then
		error(table.concat(failures, "\n"))
	end
	print("[RaidLayoutTest] ok")
end

return RaidLayoutTest
