--!strict
--[[
	RaidLayout
	역할: AreaDataSheet.Distance 로 레이드 보스·유저 타워·소환 좌표를 계산합니다.
	      12시는 -Z, 3시는 +X 입니다. 시계 방향 1시간은 30도입니다.
	      User1 1시 30분, User2 10시 30분, User3 7시 30분, User4 4시 30분.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))

local RaidLayout = {}

-- 슬롯 순서의 시침. 1.5 는 1시 30분이고, 시계 방향 각도는 시침 × 30도입니다.
local SLOT_HOURS = { 1.5, 10.5, 7.5, 4.5 }

local function clockPosition(hour: number, distance: number, y: number): Vector3
	local theta = math.rad(hour * 30)
	return Vector3.new(math.sin(theta) * distance, y, -math.cos(theta) * distance)
end

function RaidLayout.slotHour(slot: number): number?
	return SLOT_HOURS[slot]
end

function RaidLayout.bossPosition(_distance: number): Vector3
	return Vector3.new(0, IngameConstants.Raid.BossY, 0)
end

function RaidLayout.towerPosition(slot: number, distance: number): Vector3?
	local hour = SLOT_HOURS[slot]
	if hour == nil then
		return nil
	end
	return clockPosition(hour, distance, IngameConstants.Raid.TowerY)
end

function RaidLayout.summonPosition(slot: number, distance: number): Vector3?
	local hour = SLOT_HOURS[slot]
	if hour == nil then
		return nil
	end
	local radius = math.max(0, distance - IngameConstants.Raid.SummonInset)
	return clockPosition(hour, radius, IngameConstants.Raid.SummonY)
end

-- CFrame.fromEulerAnglesYXZ(0, yaw, 0) 의 LookVector 가 원점을 향하는 각도입니다.
function RaidLayout.yawDegreesTowardOrigin(position: Vector3): number
	return math.deg(math.atan2(position.X, position.Z))
end

function RaidLayout.facingOriginCFrame(position: Vector3): CFrame
	local yaw = RaidLayout.yawDegreesTowardOrigin(position)
	return CFrame.new(position) * CFrame.fromEulerAnglesYXZ(0, math.rad(yaw), 0)
end

-- 바닥을 못 찾으면 CharacterSummonY, 찾으면 그 표면 바로 위입니다. 허용 높이는 10입니다.
function RaidLayout.characterFeetY(groundSurfaceY: number?): number
	local ceiling = IngameConstants.Raid.CharacterSummonY
	if typeof(groundSurfaceY) ~= "number" or groundSurfaceY ~= groundSurfaceY then
		return ceiling
	end
	return math.min(ceiling, groundSurfaceY + 0.25)
end

-- HipHeight 가 0이면 뿌리 파트가 바닥 안에 들어갑니다. 스케일 적용 전에는 파트 높이로 띄웁니다.
function RaidLayout.rootLift(hipHeight: number, rootHeight: number): number
	if hipHeight == hipHeight and hipHeight > 0.05 then
		return hipHeight
	end
	return math.max(rootHeight * 0.5, 2)
end

-- 소환 위치에서 보스를 바라보는 캐릭터 위치. hipHeight 는 발 기준 뿌리 높이입니다.
-- feetY 를 주면 마커 Y 대신 그 높이를 발로 씁니다.
function RaidLayout.characterCFrame(
	summonPosition: Vector3,
	bossPosition: Vector3,
	hipHeight: number,
	feetY: number?
): CFrame
	local feet = if typeof(feetY) == "number" then feetY else summonPosition.Y
	local stand = Vector3.new(summonPosition.X, feet + hipHeight, summonPosition.Z)
	local look = Vector3.new(bossPosition.X, stand.Y, bossPosition.Z)
	if (look - stand).Magnitude < 0.05 then
		look = stand + Vector3.new(0, 0, -1)
	end
	return CFrame.lookAt(stand, look)
end

-- 궤도 카메라가 캐릭터 등 뒤에 서도록 하는 Yaw. 가로 오프셋은 (sin yaw, cos yaw) 입니다.
function RaidLayout.cameraYawBehind(fromPosition: Vector3, toPosition: Vector3): number?
	local dx = toPosition.X - fromPosition.X
	local dz = toPosition.Z - fromPosition.Z
	local length = math.sqrt(dx * dx + dz * dz)
	if length < 1e-4 then
		return nil
	end
	return math.deg(math.atan2(-dx / length, -dz / length))
end

-- User MainTower. Y 는 원점을 보고 Z 는 TowerRollDegrees 로 고정합니다.
function RaidLayout.towerCFrame(position: Vector3): CFrame
	local yaw = RaidLayout.yawDegreesTowardOrigin(position)
	local roll = math.rad(IngameConstants.Raid.TowerRollDegrees)
	return CFrame.new(position) * CFrame.fromEulerAnglesYXZ(0, math.rad(yaw), roll)
end

return RaidLayout
