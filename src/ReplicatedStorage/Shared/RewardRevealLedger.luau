-- 유닛 보상 연출 대기열.
-- 지급 자체는 RewardGrantUtil이 끝내고, 여기에는 Lobby에서 보여줄 확정 결과만 남깁니다.
-- 확인 처리는 표시한 ID만 지우며, 유닛이나 조각을 다시 지급하지 않습니다.

local HttpService = game:GetService("HttpService")

local PlayerDataSchema = require(script.Parent:WaitForChild("PlayerDataSchema"))
local Enums = require(script.Parent:WaitForChild("Enums"))
local RewardData = require(script.Parent:WaitForChild("Data"):WaitForChild("RewardData"))
local RewardGrantUtil = require(script.Parent:WaitForChild("Util"):WaitForChild("RewardGrantUtil"))

local RewardRevealLedger = {}

local MAX_PENDING = PlayerDataSchema.MAX_REWARD_REVEAL

local function ensureState(data: PlayerDataSchema.PlayerData)
	if data.RewardReveal == nil or typeof(data.RewardReveal.Pending) ~= "table" then
		data.RewardReveal = {
			Pending = {},
		}
	end
end

-- Game Place 보상 한 건을 지급하고, 유닛·조각만 연출 대기열에 남깁니다.
-- 지급이 비면 false이며 대기열에도 넣지 않습니다.
function RewardRevealLedger.grantReward(data: PlayerDataSchema.PlayerData, rewardId: number, source: string): boolean
	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		return false
	end
	if reward.RewardType == Enums.RewardType.Item then
		return RewardGrantUtil.apply(data, rewardId)
	end
	if reward.RewardType ~= Enums.RewardType.Unit or not RewardGrantUtil.canGrant(rewardId) then
		return false
	end
	local granted: { RewardGrantUtil.GrantEntry } = {}
	RewardGrantUtil.grantWithResult(data, rewardId, 1, source, granted)
	if #granted == 0 then
		return false
	end
	RewardRevealLedger.appendGrants(data, granted)
	return true
end

-- 같은 update 안에서 지급이 끝난 GrantEntry만 기록합니다. 아이템은 연출 대상이 아닙니다.
function RewardRevealLedger.appendGrants(data: PlayerDataSchema.PlayerData, grants: { RewardGrantUtil.GrantEntry })
	ensureState(data)
	local pending = data.RewardReveal.Pending
	for _, grant in ipairs(grants) do
		if grant.Kind ~= "Unit" and grant.Kind ~= "Fragment" then
			continue
		end
		if grant.Id <= 0 or grant.Amount <= 0 then
			continue
		end
		table.insert(pending, {
			Id = HttpService:GenerateGUID(false),
			UnitId = grant.Id,
			Kind = grant.Kind,
			Amount = grant.Amount,
			IsNew = grant.Kind == "Unit",
		})
	end
	local overflow = #pending - MAX_PENDING
	if overflow > 0 then
		warn(`[RewardRevealLedger] 미표시 보상이 {MAX_PENDING}건을 넘어 오래된 기록 {overflow}건을 유지하지 못했습니다.`)
		for _ = 1, overflow do
			table.remove(pending, 1)
		end
	end
end

-- 전달된 ID만 제거합니다. 없는 ID와 이후 추가된 기록은 그대로 둡니다.
function RewardRevealLedger.ack(data: PlayerDataSchema.PlayerData, ids: { string }): number
	ensureState(data)
	local wanted: { [string]: boolean } = {}
	for _, id in ipairs(ids) do
		if typeof(id) == "string" and id ~= "" then
			wanted[id] = true
		end
	end
	local kept: { PlayerDataSchema.RewardRevealEntry } = {}
	local removed = 0
	for _, entry in ipairs(data.RewardReveal.Pending) do
		if wanted[entry.Id] == true then
			removed += 1
			wanted[entry.Id] = nil
		else
			table.insert(kept, entry)
		end
	end
	data.RewardReveal.Pending = kept
	return removed
end

return RewardRevealLedger
