--!strict
--[[
	엘리멘탈 돌진의 거리·이동·축소.
	Roblox 인스턴스 없이 판정만 담당합니다.
]]

local CollisionRules = {}

CollisionRules.ApproachDistance = 2
CollisionRules.HitDistance = 0.1
CollisionRules.MinScaleRatio = 0.05

export type Vec3 = {
	X: number,
	Y: number,
	Z: number,
}

local function isFinite(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

function CollisionRules.distance(from: Vec3, to: Vec3): number
	local dx = to.X - from.X
	local dy = to.Y - from.Y
	local dz = to.Z - from.Z
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function CollisionRules.xzDistance(from: Vec3, to: Vec3): number
	local dx = to.X - from.X
	local dz = to.Z - from.Z
	return math.sqrt(dx * dx + dz * dz)
end

function CollisionRules.shouldDive(from: Vec3, to: Vec3): boolean
	return CollisionRules.xzDistance(from, to) <= CollisionRules.ApproachDistance
end

function CollisionRules.reached(from: Vec3, to: Vec3): boolean
	return CollisionRules.distance(from, to) <= CollisionRules.HitDistance
end

-- 한 프레임 이동은 남은 거리를 넘지 않습니다. 낮은 FPS에서도 목표를 지나치지 않습니다.
function CollisionRules.advance(from: Vec3, to: Vec3, speed: number, deltaTime: number): Vec3
	local dx = to.X - from.X
	local dy = to.Y - from.Y
	local dz = to.Z - from.Z
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
	if distance <= CollisionRules.HitDistance or distance <= 1e-6 then
		return { X = to.X, Y = to.Y, Z = to.Z }
	end
	local step = 0
	if isFinite(speed) and isFinite(deltaTime) then
		step = math.max(0, speed) * math.max(0, deltaTime)
	end
	if step >= distance then
		return { X = to.X, Y = to.Y, Z = to.Z }
	end
	local scale = step / distance
	return {
		X = from.X + dx * scale,
		Y = from.Y + dy * scale,
		Z = from.Z + dz * scale,
	}
end

-- 돌진 시작 거리 1, 도착 0 이면 원래 스케일의 5%까지 줄어듭니다.
function CollisionRules.scaleRatio(startDistance: number, remaining: number): number
	local span = math.max(startDistance, CollisionRules.HitDistance)
	local progress = 1 - math.clamp(remaining / span, 0, 1)
	return math.max(CollisionRules.MinScaleRatio, 1 - (1 - CollisionRules.MinScaleRatio) * progress)
end

-- 엘리멘탈은 유닛 간격·점유에서만 빠집니다. 돌진 도달과 피해는 이 함수와 무관합니다.
function CollisionRules.ignoresUnitSpacing(moverElemental: boolean, otherElemental: boolean): boolean
	return moverElemental or otherElemental
end

return CollisionRules
