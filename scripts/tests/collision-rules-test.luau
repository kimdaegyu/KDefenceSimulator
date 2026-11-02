-- Prepended with CollisionRules.luau (return removed) so local CollisionRules is in scope.
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
		return
	end
	failures += 1
	print("FAIL " .. message)
end

local function vec(x: number, y: number, z: number): CollisionRules.Vec3
	return { X = x, Y = y, Z = z }
end

check(CollisionRules.shouldDive(vec(0, 0, 0), vec(2, 5, 0)), "xz distance 2 starts the dive")
check(not CollisionRules.shouldDive(vec(0, 0, 0), vec(2.01, 0, 0)), "xz beyond 2 stays on the ground")
check(CollisionRules.reached(vec(0, 0, 0), vec(0.05, 0.05, 0)), "3d distance 0.1 is a hit")
check(not CollisionRules.reached(vec(0, 0, 0), vec(0.2, 0, 0)), "3d distance above 0.1 is not a hit")

local snapped = CollisionRules.advance(vec(0, 0, 0), vec(10, 4, 0), 25, 1)
check(snapped.X == 10 and snapped.Y == 4 and snapped.Z == 0, "large delta snaps to the aim point")

local step = CollisionRules.advance(vec(0, 0, 0), vec(10, 0, 0), 25, 1 / 30)
local moved = CollisionRules.distance(vec(0, 0, 0), step)
check(math.abs(moved - 25 / 30) < 1e-6, "small delta moves one speed step")
check(step.X < 10, "small delta does not pass the aim point")

check(CollisionRules.scaleRatio(8, 8) == 1, "dive starts at full scale")
check(math.abs(CollisionRules.scaleRatio(8, 0) - 0.05) < 1e-6, "dive end uses the 5 percent floor")
local mid = CollisionRules.scaleRatio(8, 4)
check(mid < 1 and mid > 0.05, "dive shrinks while closing")
check(CollisionRules.ignoresUnitSpacing(true, false), "an elemental does not keep unit spacing")
check(CollisionRules.ignoresUnitSpacing(false, true), "a normal does not keep spacing from an elemental")
check(CollisionRules.ignoresUnitSpacing(true, true), "elementals do not keep spacing from each other")
check(not CollisionRules.ignoresUnitSpacing(false, false), "two normal units still keep spacing")
check(CollisionRules.reached(vec(0, 0, 0), vec(0.05, 0, 0)), "elemental spacing does not change the hit distance")

if failures > 0 then
	error(tostring(failures) .. " collision rule checks failed")
end
print("OK " .. tostring(passed) .. " collision rule checks")
