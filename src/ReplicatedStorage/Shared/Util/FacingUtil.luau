--!strict
--[[
	FacingUtil
	역할: 이동 방향과 시각적 몸 방향을 나눕니다.
	      데드존은 dot 으로 판정하고, 회전은 dt 에 독립적인 각 보간입니다.
]]

local FacingUtil = {}

local ALIGNED_DOT = 0.9999

function FacingUtil.deadzoneCosine(degrees: number): number
	return math.cos(math.rad(degrees))
end

function FacingUtil.smoothAlpha(speed: number, deltaTime: number): number
	if speed <= 0 or deltaTime <= 0 then
		return 0
	end
	return 1 - math.exp(-speed * deltaTime)
end

-- 둘 다 XZ 단위 벡터일 때, 사이각이 데드존보다 크면 true.
-- thresholdCos = cos(deadzone). dot 이 그보다 작으면 각이 더 큽니다.
function FacingUtil.shouldReplaceFacing(dot: number, thresholdCos: number): boolean
	return dot < thresholdCos
end

function FacingUtil.normalizeXZ(x: number, z: number): (number?, number?)
	local lengthSquared = x * x + z * z
	if lengthSquared <= 1e-8 then
		return nil, nil
	end
	local inverse = 1 / math.sqrt(lengthSquared)
	return x * inverse, z * inverse
end

-- 짧은 좌우 보정은 벡터가 상쇄됩니다. 같은 방향으로 minDistance 이상 이동하면 그 방향을 반환합니다.
function FacingUtil.accumulateMove(
	pendingX: number,
	pendingZ: number,
	deltaX: number,
	deltaZ: number,
	minDistance: number
): (number, number, number?, number?)
	local nextX = pendingX + deltaX
	local nextZ = pendingZ + deltaZ
	local lengthSquared = nextX * nextX + nextZ * nextZ
	if lengthSquared < minDistance * minDistance then
		return nextX, nextZ, nil, nil
	end
	local inverse = 1 / math.sqrt(lengthSquared)
	return 0, 0, nextX * inverse, nextZ * inverse
end

-- 현재 yaw 에서 목표 yaw 로 짧은 각을 alpha 만큼 돌립니다.
function FacingUtil.blendYaw(currentX: number, currentZ: number, targetX: number, targetZ: number, alpha: number): (number, number)
	local dot = currentX * targetX + currentZ * targetZ
	if dot > ALIGNED_DOT or alpha >= 1 then
		return targetX, targetZ
	end
	if alpha <= 0 then
		return currentX, currentZ
	end

	local cross = currentX * targetZ - currentZ * targetX
	local delta = math.atan2(cross, dot) * alpha
	local yaw = math.atan2(currentZ, currentX) + delta
	return math.cos(yaw), math.sin(yaw)
end

return FacingUtil
