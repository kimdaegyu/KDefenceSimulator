--!strict
--[[
	Orb
	역할: 무료 구슬 + 아이템 구슬 합산, 자연 충전, 소모 규칙을 계산합니다.

	실제 PlayerData 변경은 서버에서만 수행하세요. 클라이언트는 표시·요청 시점 계산에만 씁니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local ConstData = require(Data:WaitForChild("ConstData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local CHARGE_INTERVAL_SECONDS = 60

local Orb = {}

Orb.ChargeIntervalSeconds = CHARGE_INTERVAL_SECONDS

local function toNonNegativeInt(value: number?): number
	if typeof(value) ~= "number" or value ~= value or value < 0 then
		return 0
	end

	return math.floor(value)
end

function Orb.getNowUnix(): number
	return TimeUtil.getCurrentUnixTime()
end

function Orb.getCap(): number
	return toNonNegativeInt(ConstData.getNumber("DefaultFreeOrb"))
end

function Orb.getAddPerMinute(): number
	return toNonNegativeInt(ConstData.getNumber("AddFreeOrbPerMinute"))
end

function Orb.getReqOrb(areaId: number, stage: number): number
	local entry = AreaStageData.getStage(areaId, stage)
	if entry == nil then
		return 0
	end

	return toNonNegativeInt(entry.ReqOrb)
end

function Orb.getFree(playerData: PlayerData): number
	return toNonNegativeInt(playerData.Account.FreeOrb)
end

function Orb.getPaid(playerData: PlayerData): number
	return toNonNegativeInt(playerData.Items.Orb)
end

function Orb.getStoredTotal(playerData: PlayerData): number
	return Orb.getFree(playerData) + Orb.getPaid(playerData)
end

local function computePendingGrant(playerData: PlayerData, nowUnix: number): (number, number, boolean)
	local cap = Orb.getCap()
	local perMinute = Orb.getAddPerMinute()
	local free = Orb.getFree(playerData)
	local startUnix = toNonNegativeInt(playerData.Account.FreeOrbChargeStartUnix)

	if free >= cap then
		return 0, 0, true
	end

	if startUnix <= 0 or perMinute <= 0 then
		return 0, startUnix, false
	end

	local elapsed = nowUnix - startUnix
	if elapsed < CHARGE_INTERVAL_SECONDS then
		return 0, startUnix, false
	end

	local minutes = math.floor(elapsed / CHARGE_INTERVAL_SECONDS)
	local room = cap - free
	local fullMinutes = math.min(minutes, math.floor(room / perMinute))
	local grant = fullMinutes * perMinute
	local minutesUsed = fullMinutes
	local remainingRoom = room - grant

	if remainingRoom > 0 and minutesUsed < minutes then
		grant += remainingRoom
		minutesUsed += 1
	end

	if grant <= 0 then
		return 0, startUnix, false
	end

	local nextFree = free + grant
	if nextFree >= cap then
		return grant, 0, true
	end

	return grant, startUnix + minutesUsed * CHARGE_INTERVAL_SECONDS, false
end

function Orb.getPendingAmount(playerData: PlayerData?, nowUnix: number?): number
	if playerData == nil then
		return 0
	end

	local now = nowUnix or Orb.getNowUnix()
	local grant = computePendingGrant(playerData, now)
	return grant
end

function Orb.getAvailable(playerData: PlayerData?, nowUnix: number?): number
	if playerData == nil then
		return 0
	end

	return Orb.getStoredTotal(playerData) + Orb.getPendingAmount(playerData, nowUnix)
end

-- trySpend 가 대기 충전을 반영한 뒤 실제로 쓸 수 있는 무료·보유 구슬. 데이터를 바꾸지 않습니다.
function Orb.peekSpendable(playerData: PlayerData?, nowUnix: number?): (number, number)
	if playerData == nil then
		return 0, 0
	end

	local now = nowUnix or Orb.getNowUnix()
	local grant, _, atCap = computePendingGrant(playerData, now)
	local free = Orb.getFree(playerData) + grant
	if atCap then
		free = math.min(free, Orb.getCap())
	end
	return free, Orb.getPaid(playerData)
end

function Orb.canAfford(playerData: PlayerData?, amount: number, nowUnix: number?): boolean
	return Orb.getAvailable(playerData, nowUnix) >= toNonNegativeInt(amount)
end

function Orb.applyPending(playerData: PlayerData, nowUnix: number?): number
	local now = nowUnix or Orb.getNowUnix()
	local grant, nextStart, atCap = computePendingGrant(playerData, now)
	if grant > 0 then
		playerData.Account.FreeOrb = Orb.getFree(playerData) + grant
	end

	if atCap then
		playerData.Account.FreeOrb = math.min(Orb.getFree(playerData), Orb.getCap())
		playerData.Account.FreeOrbChargeStartUnix = 0
	elseif grant > 0 then
		playerData.Account.FreeOrbChargeStartUnix = nextStart
	end

	return grant
end

local function syncChargeState(playerData: PlayerData, nowUnix: number)
	local cap = Orb.getCap()
	local free = Orb.getFree(playerData)
	if free >= cap then
		playerData.Account.FreeOrb = cap
		playerData.Account.FreeOrbChargeStartUnix = 0
		return
	end

	if toNonNegativeInt(playerData.Account.FreeOrbChargeStartUnix) <= 0 then
		playerData.Account.FreeOrbChargeStartUnix = nowUnix
	end
end

function Orb.trySpend(playerData: PlayerData, amount: number, nowUnix: number?): boolean
	local now = nowUnix or Orb.getNowUnix()
	local cost = toNonNegativeInt(amount)
	Orb.applyPending(playerData, now)
	if cost <= 0 then
		syncChargeState(playerData, now)
		return true
	end

	if Orb.getStoredTotal(playerData) < cost then
		return false
	end

	local free = Orb.getFree(playerData)
	local fromFree = math.min(free, cost)
	playerData.Account.FreeOrb = free - fromFree

	local remain = cost - fromFree
	if remain > 0 then
		playerData.Items.Orb = Orb.getPaid(playerData) - remain
	end

	syncChargeState(playerData, now)
	return true
end

function Orb.grantDefaultFreeOrb(playerData: PlayerData)
	playerData.Account.FreeOrb = Orb.getCap()
	playerData.Account.FreeOrbChargeStartUnix = 0
end

--[[
	로드/정산 요청 시 호출합니다.
	- 무료 구슬을 한 번도 받지 않은 계정(0 / 충전 시작 없음)에는 DefaultFreeOrb 를 지급합니다.
	- 상한 미만인데 충전 시작 시각이 없으면 지금 시각부터 자연 충전을 시작합니다.
]]
function Orb.reconcileChargeOnLoad(playerData: PlayerData, nowUnix: number?)
	local now = nowUnix or Orb.getNowUnix()
	local cap = Orb.getCap()
	local free = Orb.getFree(playerData)
	local startUnix = toNonNegativeInt(playerData.Account.FreeOrbChargeStartUnix)

	if cap <= 0 then
		return
	end

	if free == 0 and startUnix <= 0 then
		Orb.grantDefaultFreeOrb(playerData)
		return
	end

	syncChargeState(playerData, now)
end

--[[
	다음 무료 구슬을 요청할 때까지 남은 초. 충전 중이 아니면 nil, 지금 요청 가능하면 0.
]]
function Orb.getSecondsUntilNextClaim(playerData: PlayerData?, nowUnix: number?): number?
	if playerData == nil then
		return nil
	end

	local now = nowUnix or Orb.getNowUnix()
	if Orb.getPendingAmount(playerData, now) > 0 then
		return 0
	end

	if Orb.getFree(playerData) >= Orb.getCap() then
		return nil
	end

	if Orb.getAddPerMinute() <= 0 then
		return nil
	end

	local startUnix = toNonNegativeInt(playerData.Account.FreeOrbChargeStartUnix)
	if startUnix <= 0 then
		return 0
	end

	local elapsed = now - startUnix
	if elapsed < CHARGE_INTERVAL_SECONDS then
		if elapsed <= 0 then
			return CHARGE_INTERVAL_SECONDS
		end

		return CHARGE_INTERVAL_SECONDS - elapsed
	end

	return 0
end

return Orb
