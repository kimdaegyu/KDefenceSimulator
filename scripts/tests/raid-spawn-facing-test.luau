local failures = 0
local function check(ok, message)
	if not ok then
		failures += 1
		print("FAIL " .. message)
	end
end

local function lookZ(pose)
	return pose.LookVector.Z
end

-- 유닛이 타워보다 원점에 가깝습니다. 등진 방향은 +Z 입니다.
local position = CFrame.new(0, 5, -10)
local tower = Vector3.new(0, 0, -20)
local corrected, done = RaidSpawnFacing.correct(position, nil, tower, 0.95)
check(done == false, "tower-facing spawn is still open")
check(lookZ(corrected) > 0.9, "spawn faces away from the tower")
check(math.abs(corrected.LookVector.X) < 0.05, "departure stays on the tower axis")

local already = CFrame.new(0, 5, -10, 1, 0, 0, 0, 1, 0, 0, 0, -1)
local kept, aligned = RaidSpawnFacing.correct(already, nil, tower, 0.95)
check(aligned == true, "movement facing is left unchanged")
check(kept == already, "aligned pose is the server pose")

local toward = CFrame.new(0, 5, -12)
local released, walkingBack = RaidSpawnFacing.correct(toward, Vector3.new(0, 5, -10), tower, 0.95)
check(walkingBack == true, "walking toward the tower ends the correction")
check(released == toward, "tower approach keeps the server pose")

if failures > 0 then
	error(tostring(failures) .. " raid spawn facing checks failed")
end
print("OK raid spawn facing")
