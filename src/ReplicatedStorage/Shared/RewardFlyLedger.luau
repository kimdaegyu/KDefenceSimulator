--!strict
--[[
	RewardFlyLedger
	역할: 서버가 확정한 골드·구슬·패스 XP 를 로비 HUD 연출 대기열에 넣습니다.
	      재화 지급은 Items·Pass 에 이미 반영된 뒤의 기록일 뿐이며, 이 모듈은 수량을 다시 지급하지 않습니다.
	      대기열 ID 는 같은 지급 건을 두 번 더하지 않기 위한 것이고, 연출을 지워도 SeenIds 에 남습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Orb = require(Shared:WaitForChild("Orb"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

export type PlayerData = PlayerDataSchema.PlayerData
export type Grant = PlayerDataSchema.RewardFlyGrant

export type Sum = {
	Gold: number,
	Orb: number,
	PassXp: number,
	Ids: { string },
	-- 연속된 잔액일 때만 숫자 증가에 씁니다. 아니면 nil 입니다.
	GoldFrom: number?,
	GoldTo: number?,
	OrbFrom: number?,
	OrbTo: number?,
}

local MAX_PENDING = 8
local MAX_SEEN = 32

local RewardFlyLedger = {}

local function ensure(data: PlayerData)
	if typeof(data.RewardFly) ~= "table" then
		data.RewardFly = {
			Pending = {},
			SeenIds = {},
		}
	end
	if typeof(data.RewardFly.Pending) ~= "table" then
		data.RewardFly.Pending = {}
	end
	if typeof(data.RewardFly.SeenIds) ~= "table" then
		data.RewardFly.SeenIds = {}
	end
end

local function seenContains(data: PlayerData, id: string): boolean
	for _, seen in data.RewardFly.SeenIds do
		if seen == id then
			return true
		end
	end
	return false
end

local function hasSeen(data: PlayerData, id: string): boolean
	if seenContains(data, id) then
		return true
	end
	for _, grant in data.RewardFly.Pending do
		if grant.Id == id then
			return true
		end
	end
	return false
end

local function remember(data: PlayerData, id: string)
	if not seenContains(data, id) then
		table.insert(data.RewardFly.SeenIds, id)
	end
	while #data.RewardFly.SeenIds > MAX_SEEN do
		table.remove(data.RewardFly.SeenIds, 1)
	end
end

local function mergePair(older: Grant, newer: Grant): Grant
	local goldChain = older.GoldBefore >= 0
		and older.GoldAfter >= 0
		and newer.GoldBefore >= 0
		and older.GoldAfter == newer.GoldBefore
	local orbChain = older.OrbBefore >= 0
		and older.OrbAfter >= 0
		and newer.OrbBefore >= 0
		and older.OrbAfter == newer.OrbBefore
	return {
		Id = `merged:{older.Id}:{newer.Id}`,
		Gold = older.Gold + newer.Gold,
		Orb = older.Orb + newer.Orb,
		PassXp = older.PassXp + newer.PassXp,
		GoldBefore = if goldChain then older.GoldBefore else -1,
		GoldAfter = if goldChain then newer.GoldAfter else -1,
		OrbBefore = if orbChain then older.OrbBefore else -1,
		OrbAfter = if orbChain then newer.OrbAfter else -1,
	}
end

local function trimPending(data: PlayerData)
	while #data.RewardFly.Pending > MAX_PENDING do
		local first = data.RewardFly.Pending[1]
		local second = data.RewardFly.Pending[2]
		if second == nil then
			table.remove(data.RewardFly.Pending, 1)
			break
		end
		local merged = mergePair(first, second)
		table.remove(data.RewardFly.Pending, 1)
		table.remove(data.RewardFly.Pending, 1)
		table.insert(data.RewardFly.Pending, 1, merged)
		remember(data, first.Id)
		remember(data, second.Id)
		remember(data, merged.Id)
	end
end

function RewardFlyLedger.capture(data: PlayerData): (number, number)
	return math.max(math.floor(data.Items.Gold), 0), Orb.getStoredTotal(data)
end

-- 이 갱신에서 실제로 늘어난 골드·구슬과 넘긴 패스 XP 만 대기열에 넣습니다.
-- 구슬은 획득량만 기록하고, 잔액은 차감이 함께 반영된 직전·직후 값입니다.
function RewardFlyLedger.commit(
	data: PlayerData,
	id: string,
	passXp: number,
	goldBefore: number,
	orbBefore: number
)
	if id == "" then
		return
	end
	ensure(data)
	if hasSeen(data, id) then
		return
	end

	local goldAfter = math.max(math.floor(data.Items.Gold), 0)
	local orbAfter = Orb.getStoredTotal(data)
	local goldGain = math.max(0, goldAfter - math.floor(goldBefore))
	local orbGain = math.max(0, orbAfter - math.floor(orbBefore))
	local xp = math.max(0, math.floor(passXp))
	if goldGain <= 0 and orbGain <= 0 and xp <= 0 then
		remember(data, id)
		return
	end

	table.insert(data.RewardFly.Pending, {
		Id = id,
		Gold = goldGain,
		Orb = orbGain,
		PassXp = xp,
		GoldBefore = math.floor(goldBefore),
		GoldAfter = goldAfter,
		OrbBefore = math.floor(orbBefore),
		OrbAfter = orbAfter,
	})
	remember(data, id)
	trimPending(data)
end

function RewardFlyLedger.sum(data: PlayerData): Sum
	ensure(data)
	local sum: Sum = {
		Gold = 0,
		Orb = 0,
		PassXp = 0,
		Ids = {},
		GoldFrom = nil,
		GoldTo = nil,
		OrbFrom = nil,
		OrbTo = nil,
	}
	local goldChain = true
	local orbChain = true
	local previous: Grant? = nil
	for _, grant in data.RewardFly.Pending do
		sum.Gold += grant.Gold
		sum.Orb += grant.Orb
		sum.PassXp += grant.PassXp
		table.insert(sum.Ids, grant.Id)
		if previous == nil then
			if grant.GoldBefore < 0 or grant.GoldAfter < 0 then
				goldChain = false
			end
			if grant.OrbBefore < 0 or grant.OrbAfter < 0 then
				orbChain = false
			end
		else
			if grant.GoldBefore < 0 or previous.GoldAfter ~= grant.GoldBefore then
				goldChain = false
			end
			if grant.OrbBefore < 0 or previous.OrbAfter ~= grant.OrbBefore then
				orbChain = false
			end
		end
		previous = grant
	end
	local first = data.RewardFly.Pending[1]
	local last = data.RewardFly.Pending[#data.RewardFly.Pending]
	if goldChain and first ~= nil and last ~= nil and sum.Gold > 0 then
		sum.GoldFrom = first.GoldBefore
		sum.GoldTo = last.GoldAfter
	end
	if orbChain and first ~= nil and last ~= nil and sum.Orb > 0 then
		sum.OrbFrom = first.OrbBefore
		sum.OrbTo = last.OrbAfter
	end
	return sum
end

function RewardFlyLedger.acknowledge(data: PlayerData, ids: { string })
	ensure(data)
	local remove: { [string]: boolean } = {}
	for _, id in ids do
		if id ~= "" then
			remove[id] = true
			remember(data, id)
		end
	end
	local kept: { Grant } = {}
	for _, grant in data.RewardFly.Pending do
		if remove[grant.Id] ~= true then
			table.insert(kept, grant)
		end
	end
	data.RewardFly.Pending = kept
end

return RewardFlyLedger
