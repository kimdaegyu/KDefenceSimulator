--!strict
--[[
	AreaRewardService (Server)
	역할: StageClear(Blue 승리) 시 지역 누적 별 획득 보상을 자동 지급합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AreaReward = require(Shared:WaitForChild("AreaReward"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local RewardFlyLedger = require(Shared:WaitForChild("RewardFlyLedger"))
local StageFirstClearReward = require(Shared:WaitForChild("StageFirstClearReward"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local STAGE_CLEAR_AREA_REWARD_ATTRIBUTE = "StageClearAreaRewardIds"
local STAGE_CLEAR_FIRST_REWARD_ATTRIBUTE = "StageClearFirstRewardIds"
local STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE = "StageClearLobbyOnly"

local AreaRewardService = {}

function AreaRewardService.grantAfterStageClear(
	player: Player,
	areaId: number,
	stage: number,
	earnedStars: { number }
): { number }
	local areaKey = PlayerDataSchema.areaKey(areaId)
	local grantedRewardIds: { number } = {}
	local firstClearRewardIds: { number } = {}
	local lobbyOnly = false
	player:SetAttribute(STAGE_CLEAR_FIRST_REWARD_ATTRIBUTE, "")
	player:SetAttribute(STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE, false)

	local updated = PlayerDataService.update(player, function(data)
		local goldBefore, orbBefore = RewardFlyLedger.capture(data)
		-- 별 기록 전에 판단해야 이번 클리어를 최초로 봅니다.
		lobbyOnly = AreaProgress.isFirstNormalAreaFinaleClear(data, areaId, stage)
		firstClearRewardIds = StageFirstClearReward.grant(data, areaId, stage)
		AreaStageStars.grantEarnedStars(data, areaKey, stage, earnedStars)
		grantedRewardIds = AreaReward.grantEligibleRewards(data, areaId)
		if #grantedRewardIds > 0 then
			local parts: { string } = {}
			for _, rewardId in grantedRewardIds do
				table.insert(parts, tostring(rewardId))
			end
			RewardFlyLedger.commit(data, `area:{areaId}:{table.concat(parts, "-")}`, 0, goldBefore, orbBefore)
		end
	end)

	if updated == nil then
		warn(`[AreaRewardService] {player.Name} 지역 별 보상 지급을 건너뜁니다. 데이터가 로드되지 않았습니다.`)
		return {}
	end

	player:SetAttribute(STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE, lobbyOnly)

	if #grantedRewardIds > 0 then
		print(
			`[AreaRewardService] {player.Name} Area {areaId} 누적 별 보상 지급: `
				.. table.concat(grantedRewardIds, ", ")
		)
		player:SetAttribute(
			STAGE_CLEAR_AREA_REWARD_ATTRIBUTE,
			AreaReward.formatGrantedRewardIdsAttribute(grantedRewardIds)
		)
	end

	if #firstClearRewardIds > 0 then
		print(
			`[AreaRewardService] {player.Name} Area {areaId} Stage {stage} 최초 클리어 보상 지급: `
				.. table.concat(firstClearRewardIds, ", ")
		)
		player:SetAttribute(
			STAGE_CLEAR_FIRST_REWARD_ATTRIBUTE,
			AreaReward.formatGrantedRewardIdsAttribute(firstClearRewardIds)
		)
	end

	return grantedRewardIds
end

return AreaRewardService
