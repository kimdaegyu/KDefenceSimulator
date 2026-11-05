--!strict
--[[
	DailyReward
	역할: UTC 0 기준 일일 보상 수령 상태를 계산합니다.
	      단계별 RewardDataSheet.Id 는 Const.xlsx DAILY_REWARD_STEP_1~4 입니다.
	      실제 지급은 서버 DailyRewardService, 슬롯 표시는 AreaEntryUIController 가 담당합니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local ConstData = require(Data:WaitForChild("ConstData"))
local RewardData = require(Data:WaitForChild("RewardData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local GradeData = require(Data:WaitForChild("GradeData"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

-- Const.xlsx Id. Value 는 해당 단계의 RewardDataSheet.Id 입니다.
local DAILY_REWARD_CONST_IDS = {
	"DAILY_REWARD_STEP_1",
	"DAILY_REWARD_STEP_2",
	"DAILY_REWARD_STEP_3",
	"DAILY_REWARD_STEP_4",
}

local function requireDailyRewardId(constId: string): number
	local rewardId = ConstData.getNumber(constId)
	if rewardId == nil or rewardId ~= math.floor(rewardId) or rewardId <= 0 then
		error(`[DailyReward] Const '{constId}' Value 는 RewardDataSheet.Id 여야 합니다.`)
	end

	local resolvedRewardId = math.floor(rewardId)
	if RewardData.getReward(resolvedRewardId) == nil then
		error(`[DailyReward] Const '{constId}' RewardDataSheet.Id({resolvedRewardId}) 를 찾지 못했습니다.`)
	end

	return resolvedRewardId
end

local DAILY_REWARD_IDS: { number } = {}
for _, constId in DAILY_REWARD_CONST_IDS do
	table.insert(DAILY_REWARD_IDS, requireDailyRewardId(constId))
end

-- ItemDataSheet.Id. 수령 완료 체크 아이콘
local ITEM_ID_CLAIMED = 10013

local DailyReward = {}

DailyReward.Ids = DAILY_REWARD_IDS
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

-- dateStamp 기준으로 아직 받지 않은 일일 보상. 날짜가 다르면 전부 남은 것으로 보고, 데이터는 바꾸지 않습니다.
function DailyReward.unclaimedIds(playerData: PlayerData?, dateStamp: number): { number }
	local claimed: { [string]: number } = {}
	if playerData ~= nil and playerData.Account.LastDailyReset == dateStamp then
		claimed = playerData.Account.DailyClaimedRewards
	end

	local left: { number } = {}
	for _, rewardId in DAILY_REWARD_IDS do
		local count = claimed[rewardKey(rewardId)]
		if typeof(count) ~= "number" or count <= 0 then
			table.insert(left, rewardId)
		end
	end
	return left
end

-- 소탕처럼 시각을 고정할 때 UTC 날짜를 맞춥니다. 같은 날짜면 수령 기록을 유지합니다.
function DailyReward.prepareDate(playerData: PlayerData, dateStamp: number)
	if playerData.Account.LastDailyReset == dateStamp then
		return
	end

	playerData.Account.LastDailyReset = dateStamp
	playerData.Account.DailyClaimedRewards = {}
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

local function placeUnitIconInsideSlot(icon: ImageLabel, stroke: UIStroke?)
	local parent = icon.Parent
	local slot: GuiObject? = nil
	if parent ~= nil and parent.Name == "UnitIconClip" and parent.Parent ~= nil and parent.Parent:IsA("GuiObject") then
		slot = parent.Parent
	elseif parent ~= nil and parent:IsA("GuiObject") then
		slot = parent
	end
	if slot == nil then
		return
	end

	slot.ClipsDescendants = false
	if stroke ~= nil then
		stroke.ZIndex = math.max(stroke.ZIndex, 5)
	end

	local thickness = if stroke ~= nil then stroke.Thickness else 2
	local inset = math.max(2, math.ceil(thickness))
	local slotCorner = slot:FindFirstChildOfClass("UICorner")
	local outerRadius = if slotCorner ~= nil and slotCorner.CornerRadius.Offset > 0 then slotCorner.CornerRadius.Offset else 10
	local clip: Frame
	local existingClip = slot:FindFirstChild("UnitIconClip")
	if existingClip ~= nil and existingClip:IsA("Frame") then
		clip = existingClip
	else
		local created = Instance.new("Frame")
		created.Name = "UnitIconClip"
		created.BackgroundTransparency = 1
		created.BorderSizePixel = 0
		created.Active = false
		created.ZIndex = 2
		local corner = Instance.new("UICorner")
		corner.Parent = created
		created.Parent = slot
		clip = created
	end

	clip.ClipsDescendants = true
	clip.Position = UDim2.fromOffset(inset, inset)
	clip.Size = UDim2.new(1, -inset * 2, 1, -inset * 2)
	local innerCorner = clip:FindFirstChildOfClass("UICorner")
	if innerCorner ~= nil then
		innerCorner.CornerRadius = UDim.new(0, math.max(0, outerRadius - inset))
	end
	icon.Parent = clip
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Position = UDim2.fromScale(0.5, 0.5)
	icon.Size = UDim2.fromScale(1, 1)
	icon.ZIndex = 1
end

local function ensureIconCorner(icon: ImageLabel)
	local corner = icon:FindFirstChild("IconCorner")
	if corner == nil or not corner:IsA("UICorner") then
		local created = Instance.new("UICorner")
		created.Name = "IconCorner"
		created.Parent = icon
		corner = created
	end
	corner.CornerRadius = UDim.new(0, 10)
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
		icon.ScaleType = Enum.ScaleType.Fit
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

	if reward.RewardType == Enums.RewardType.Item then
		countLabel.Visible = true
		countLabel.Text = `x{math.floor(reward.RewardValue)}`
		local applied = ItemIconUtil.apply(icon, reward.RewardId)
		icon.ScaleType = Enum.ScaleType.Fit
		icon.ImageTransparency = if applied then 0 else 1
		return
	end

	countLabel.Visible = false
	countLabel.Text = ""

	if reward.RewardType == Enums.RewardType.Unit then
		local unitId = math.floor(reward.RewardValue)
		local applied = UnitIconUtil.apply(icon, unitId)
		if applied then
			UnitIconUtil.useContentRect(icon)
		end
		placeUnitIconInsideSlot(icon, stroke)
		ensureIconCorner(icon)
		if stroke ~= nil then
			local gradeColor = getUnitGradeColor(unitId)
			if gradeColor ~= nil then
				stroke.Color = gradeColor
			end
		end
		icon.ScaleType = Enum.ScaleType.Crop
		icon.ImageTransparency = if applied then 0 else 1
		return
	end

	ItemIconUtil.clear(icon)
	icon.ImageTransparency = 1
end

return DailyReward
