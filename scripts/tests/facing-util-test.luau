-- Prepended with FacingUtil.luau (return removed) so local FacingUtil is in scope.
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed = passed + 1
		return
	end
	failures = failures + 1
	print("FAIL " .. message)
end

local function near(actual: number, expected: number, epsilon: number): boolean
	return math.abs(actual - expected) <= epsilon
end

local threshold = FacingUtil.deadzoneCosine(7)
check(near(threshold, math.cos(math.rad(7)), 1e-9), "deadzone cosine")

local function dotOfDegrees(degrees: number): number
	local radians = math.rad(degrees)
	return math.cos(radians)
end

check(FacingUtil.shouldReplaceFacing(dotOfDegrees(0), threshold) == false, "0 deg stays")
check(FacingUtil.shouldReplaceFacing(dotOfDegrees(7), threshold) == false, "7 deg stays")
check(FacingUtil.shouldReplaceFacing(dotOfDegrees(7.01), threshold) == true, "over 7 deg updates")
check(FacingUtil.shouldReplaceFacing(dotOfDegrees(26), threshold) == true, "steer offset updates")
check(FacingUtil.shouldReplaceFacing(-1, threshold) == true, "opposite heading updates")

check(FacingUtil.smoothAlpha(10, 0) == 0, "zero dt")
check(FacingUtil.smoothAlpha(0, 0.016) == 0, "zero speed")
local alpha60 = FacingUtil.smoothAlpha(10, 1 / 60)
check(near(alpha60, 1 - math.exp(-10 / 60), 1e-9), "alpha formula")
check(alpha60 > 0.1 and alpha60 < 0.2, "60fps alpha band")
check(FacingUtil.smoothAlpha(10, 1 / 30) > alpha60, "larger dt turns more")

local nx, nz = FacingUtil.normalizeXZ(0, 0)
check(nx == nil and nz == nil, "tiny move ignored")
local ux, uz = FacingUtil.normalizeXZ(3, 4)
check(ux ~= nil and uz ~= nil and near(ux, 0.6, 1e-9) and near(uz, 0.8, 1e-9), "xz normalize")
local yx, yz = FacingUtil.normalizeXZ(0.001, 0)
check(yx ~= nil and yz ~= nil and near(yx :: number, 1, 1e-6), "y is not part of direction")

local function yawOf(x: number, z: number): number
	return math.atan2(z, x)
end

local halfA, halfB = 1, 0
local step = 1 / 120
for _ = 1, 2 do
	halfA, halfB = FacingUtil.blendYaw(halfA, halfB, 0, 1, FacingUtil.smoothAlpha(10, step))
end
local fullA, fullB = FacingUtil.blendYaw(1, 0, 0, 1, FacingUtil.smoothAlpha(10, step * 2))
check(near(yawOf(halfA, halfB), yawOf(fullA, fullB), 1e-6), "two half steps match one full step")

local turnX, turnZ = FacingUtil.blendYaw(1, 0, -1, 0, 0.5)
check(near(turnX, 0, 1e-6) and turnZ > 0.9, "180 turn stays unit length")

local stayX, stayZ = FacingUtil.blendYaw(1, 0, 0, 1, 0)
check(near(stayX, 1, 1e-9) and near(stayZ, 0, 1e-9), "zero alpha holds")

local heldX, heldZ, heldDirX, heldDirZ = FacingUtil.accumulateMove(0, 0, 0.05, 0, 0.2)
check(heldDirX == nil and heldDirZ == nil and near(heldX, 0.05, 1e-9) and near(heldZ, 0, 1e-9), "short step is held")
local slowX, slowZ, slowDirX, slowDirZ = FacingUtil.accumulateMove(heldX, heldZ, 0.05, 0, 0.2)
check(slowDirX == nil and near(slowX, 0.1, 1e-9) and near(slowZ, 0, 1e-9), "slow steps accumulate")
local commitX, commitZ, commitDirX, commitDirZ = FacingUtil.accumulateMove(slowX, slowZ, 0.1, 0, 0.2)
check(commitX == 0 and commitZ == 0 and commitDirX ~= nil and commitDirZ ~= nil and near(commitDirX, 1, 1e-6) and near(commitDirZ, 0, 1e-6), "slow walk commits forward")
local cancelX, cancelZ, cancelDirX, cancelDirZ = FacingUtil.accumulateMove(0.12, 0, -0.12, 0, 0.2)
check(cancelDirX == nil and cancelDirZ == nil and near(cancelX, 0, 1e-9) and near(cancelZ, 0, 1e-9), "opposite nudge cancels")
local diagX, diagZ, diagDirX, diagDirZ = FacingUtil.accumulateMove(0, 0, 0.15, 0.15, 0.2)
check(diagX == 0 and diagZ == 0 and diagDirX ~= nil and diagDirZ ~= nil and near(diagDirX, math.sqrt(0.5), 1e-6) and near(diagDirZ, math.sqrt(0.5), 1e-6), "diagonal commits")

if failures > 0 then
	print("FAILED " .. tostring(failures) .. " / passed " .. tostring(passed))
	os.exit(1)
end
print("OK " .. tostring(passed) .. " facing checks")
