--!strict
--[[
	AreaStageStars
	역할: Area 스테이지 클리어 시 별(1~5) 획득 조건을 평가하고 PlayerData 에 반영합니다.
]]

local PlayerDataSchema = require(script.Parent:WaitForChild("PlayerDataSchema"))

export type PlayerData = PlayerDataSchema.PlayerData

export type MatchStarSnapshot = {
	ElapsedSeconds: number,
	RedTowersRemaining: number,
	BlueTowersAtFullHealth: boolean,
}

local AreaStageStars = {}

AreaStageStars.StarCount = 5

AreaStageStars.StarIndex = {
	Clear = 1,
	DestroyAllRedTowers = 2,
	BlueTowersFullHealth = 3,
	WinWithin150Seconds = 4,
	WinWithin120Seconds = 5,
} :: {
	Clear: number,
	DestroyAllRedTowers: number,
	BlueTowersFullHealth: number,
	WinWithin150Seconds: number,
	WinWithin120Seconds: number,
}

AreaStageStars.TimeLimitSeconds = {
	Star4 = 150,
	Star5 = 120,
} :: {
	Star4: number,
	Star5: number,
}

function AreaStageStars.evaluateEarnedStars(snapshot: MatchStarSnapshot): { number }
	local earned: { number } = {}
	local star = AreaStageStars.StarIndex
	local limits = AreaStageStars.TimeLimitSeconds

	table.insert(earned, star.Clear)

	if snapshot.RedTowersRemaining <= 0 then
		table.insert(earned, star.DestroyAllRedTowers)
	end

	if snapshot.BlueTowersAtFullHealth then
		table.insert(earned, star.BlueTowersFullHealth)
	end

	if snapshot.ElapsedSeconds <= limits.Star4 then
		table.insert(earned, star.WinWithin150Seconds)
	end

	if snapshot.ElapsedSeconds <= limits.Star5 then
		table.insert(earned, star.WinWithin120Seconds)
	end

	return earned
end

--[[
	Stages[stageKey][starKey] 에 병합 저장합니다. 기존 별 기록은 유지됩니다.
]]
function AreaStageStars.grantEarnedStars(
	playerData: PlayerData,
	areaKey: string,
	stage: number,
	earnedStars: { number }
)
	for _, starIndex in earnedStars do
		if not PlayerDataSchema.IsStarEarned(playerData, areaKey, stage, starIndex) then
			PlayerDataSchema.EarnStar(playerData, areaKey, stage, starIndex)
		end
	end
end

function AreaStageStars.formatEarnedStarsAttribute(earnedStars: { number }): string
	if #earnedStars == 0 then
		return ""
	end

	return table.concat(earnedStars, ",")
end

return AreaStageStars
