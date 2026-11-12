--!strict
-- 레이드 소환 직후 표시만 고칩니다. 서버 이동·공격 방향은 바꾸지 않습니다.
-- 타워에서 유닛으로 나가는 수평 방향이 타워를 등진 이동 방향입니다.
local RaidSpawnFacing = {}

local function flat(x: number, z: number): (number?, number?)
	local length = math.sqrt(x * x + z * z)
	if length < 1e-4 then
		return nil, nil
	end
	return x / length, z / length
end

local function facingCFrame(position: Vector3, look: Vector3): CFrame
	local lx, ly, lz = look.X, look.Y, look.Z
	local rx, ry, rz = lz, 0, -lx
	local length = math.sqrt(rx * rx + ry * ry + rz * rz)
	if length < 1e-6 then
		return CFrame.new(position.X, position.Y, position.Z)
	end
	rx, ry, rz = rx / length, ry / length, rz / length
	local ux = ly * rz - lz * ry
	local uy = lz * rx - lx * rz
	local uz = lx * ry - ly * rx
	return CFrame.new(
		position.X, position.Y, position.Z,
		rx, ux, -lx,
		ry, uy, -ly,
		rz, uz, -lz
	)
end

-- 서버 시선이 이동 방향에 붙거나, 실제로 타워 쪽으로 걷기 시작하면 원본 포즈를 그대로 둡니다.
function RaidSpawnFacing.correct(
	pose: CFrame,
	previousPosition: Vector3?,
	towerPosition: Vector3,
	alignDot: number
): (CFrame, boolean)
	local awayX, awayZ = flat(pose.Position.X - towerPosition.X, pose.Position.Z - towerPosition.Z)
	if awayX == nil or awayZ == nil then
		return pose, true
	end
	local look = pose.LookVector
	local lookX, lookZ = flat(look.X, look.Z)
	if lookX == nil or lookZ == nil then
		return pose, true
	end
	if lookX * awayX + lookZ * awayZ >= alignDot then
		return pose, true
	end
	if previousPosition ~= nil then
		local stepX = pose.Position.X - previousPosition.X
		local stepZ = pose.Position.Z - previousPosition.Z
		local step = math.sqrt(stepX * stepX + stepZ * stepZ)
		local moveX, moveZ = flat(stepX, stepZ)
		if moveX ~= nil and moveZ ~= nil and step > 0.05 and moveX * awayX + moveZ * awayZ < -0.35 then
			return pose, true
		end
	end
	local horizontal = math.sqrt(look.X * look.X + look.Z * look.Z)
	local scale = if horizontal > 1e-4 then horizontal else 1
	local pitched = Vector3.new(awayX * scale, look.Y, awayZ * scale)
	local length = pitched.Magnitude
	if length < 1e-4 then
		return pose, true
	end
	return facingCFrame(pose.Position, Vector3.new(pitched.X / length, pitched.Y / length, pitched.Z / length)), false
end

return RaidSpawnFacing
