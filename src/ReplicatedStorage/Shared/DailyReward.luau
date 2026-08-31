--!strict
--[[
	DailyReward
	역할: UTC 0 기준 일일 보상(RewardDataSheet.Id 1~4) 수령 상태를 계산합니다.
	      실제 지급은 서버 DailyRewardService, 슬롯 표시는 AreaEntryUIController 가 담당합니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local RewardData = require(Data:WaitForChild("RewardData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local GradeData = require(Data:WaitForChild("GradeData"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UnitPortraitUtil = require(Util:WaitForChild("UnitPortraitUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

-- RewardDataSheet.Id. StageClear 회차와 1:1 로 지급됩니다.
local DAILY_REWARD_IDS: { number } = { 1, 2, 3, 4 }

-- ItemDataSheet.Id
local ITEM_ID_GOLD = 1
local ITEM_ID_AURA_POWER = 10009
local ITEM_ID_CLAIMED = 10013

local DailyReward = {}

DailyReward.Ids = DAILY_REWARD_IDS
DailyReward.ItemIdGold = ITEM_ID_GOLD
DailyReward.ItemIdAuraPower = ITEM_ID_AURA_POWER
DailyReward.ItemIdClaimed = ITEM_ID_CLAIMED

local function rewardKey(rewardId: number): string
	return tostring(math.floor(rewardId))
end

function DailyReward.getRewardIds(): { number }
	return table.clone(DAILY_REWARD_IDS)
end

--[[
	LastDailyReset 이 오늘(UTC)이 아니면 DailyClaimedRewards 를 비웁니다.
	서버 지급·로그인 스탬프에서 호출합니다. 클라이언트 표시용 사본은 고치지 마세요.
]]
function DailyReward.resetIfNeeded(playerData: PlayerData): boolean
	local today = TimeUtil.getUtcDateStamp()
	if playerData.Account.LastDailyReset == today then
		return false
	end

	playerData.Account.LastDailyReset = today
	playerData.Account.DailyClaimedRewards = {}
	return true
end

function DailyReward.isClaimed(playerData: PlayerData?, rewardId: number): boolean
	if playerData == nil then
		return false
	end

	if playerData.Account.LastDailyReset ~= TimeUtil.getUtcDateStamp() then
		return false
	end

	local count = playerData.Account.DailyClaimedRewards[rewardKey(rewardId)]
	return typeof(count) == "number" and count > 0
end

--[[
	오늘 아직 받지 않은 다음 일일 보상 Id. 4회 모두 수령했으면 nil.
]]
function DailyReward.getNextRewardId(playerData: PlayerData?): number?
	for _, rewardId in DAILY_REWARD_IDS do
		if not DailyReward.isClaimed(playerData, rewardId) then
			return rewardId
		end
	end

	return nil
end

function DailyReward.markClaimed(playerData: PlayerData, rewardId: number)
	playerData.Account.DailyClaimedRewards[rewardKey(rewardId)] = 1
end

local function getUnitGradeColor(unitId: number): Color3?
	local unitStats = UnitData.getUnit(unitId)
	if unitStats == nil then
		return nil
	end

	local gradeStats = GradeData.getGrade(unitStats.Grade)
	if gradeStats == nil then
		return nil
	end

	return gradeStats.Color
end

local function applyStroke(stroke: UIStroke?, defaultStrokeColor: Color3?, rewardId: number, claimed: boolean)
	if stroke == nil then
		return
	end

	if defaultStrokeColor ~= nil then
		stroke.Color = defaultStrokeColor
	end

	if claimed then
		return
	end

	local reward = RewardData.getReward(rewardId)
	if reward == nil or reward.RewardType ~= Enums.RewardType.Unit then
		return
	end

	local gradeColor = getUnitGradeColor(reward.RewardValue)
	if gradeColor ~= nil then
		stroke.Color = gradeColor
	end
end

function DailyReward.applySlot(
	icon: ImageLabel,
	countLabel: TextLabel,
	rewardId: number,
	claimed: boolean,
	stroke: UIStroke?,
	defaultStrokeColor: Color3?
)
	applyStroke(stroke, defaultStrokeColor, rewardId, claimed)

	if claimed then
		countLabel.Visible = false
		countLabel.Text = ""
		local applied = ItemIconUtil.apply(icon, ITEM_ID_CLAIMED)
		icon.ImageTransparency = if applied then 0 else 1
		return
	end

	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		countLabel.Visible = false
		countLabel.Text = ""
		ItemIconUtil.clear(icon)
		icon.ImageTransparency = 1
		return
	end

	if reward.RewardType == Enums.RewardType.Gold then
		countLabel.Visible = true
		countLabel.Text = `x{math.floor(reward.RewardValue)}`
		local applied = ItemIconUtil.apply(icon, ITEM_ID_GOLD)
		icon.ImageTransparency = if applied then 0 else 1
		return
	end

	countLabel.Visible = false
	countLabel.Text = ""

	if reward.RewardType == Enums.RewardType.Unit then
		local applied = UnitPortraitUtil.apply(icon, reward.RewardValue)
		icon.ImageTransparency = if applied then 0 else 1
		return
	end

	if reward.RewardType == Enums.RewardType.AuraPower then
		local applied = ItemIconUtil.apply(icon, ITEM_ID_AURA_POWER)
		icon.ImageTransparency = if applied then 0 else 1
		return
	end

	ItemIconUtil.clear(icon)
	icon.ImageTransparency = 1
end

return DailyReward
