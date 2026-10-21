--!strict
--[[
	AreaStageStars
	역할: Area 스테이지 클리어 시 별(1~5) 획득 조건을 평가하고 PlayerData 에 반영합니다.

	별1: 스테이지 클리어
	별2: 타워에 데미지 없이 클리어
	별3: 3분 이상 남기고 클리어
	별4: 3분 30초 이상 남기고 클리어
	별5: 4분 이상 남기고 클리어
]]

local PlayerDataSchema = require(script.Parent:WaitForChild("PlayerDataSchema"))

export type PlayerData = PlayerDataSchema.PlayerData

export type MatchStarSnapshot = {
	RemainingSeconds: number,
	TowerUndamaged: boolean,
}

local AreaStageStars = {}

AreaStageStars.StarCount = 5

AreaStageStars.StarIndex = {
	Clear = 1,
	TowerUndamaged = 2,
	Remaining180Seconds = 3,
	Remaining210Seconds = 4,
	Remaining240Seconds = 5,
} :: {
	Clear: number,
	TowerUndamaged: number,
	Remaining180Seconds: number,
	Remaining210Seconds: number,
	Remaining240Seconds: number,
}

AreaStageStars.RemainingSeconds = {
	Star3 = 180,
	Star4 = 210,
	Star5 = 240,
} :: {
	Star3: number,
	Star4: number,
	Star5: number,
}

function AreaStageStars.evaluateEarnedStars(snapshot: MatchStarSnapshot): { number }
	local earned: { number } = {}
	local star = AreaStageStars.StarIndex
	local required = AreaStageStars.RemainingSeconds

	table.insert(earned, star.Clear)

	if snapshot.TowerUndamaged then
		table.insert(earned, star.TowerUndamaged)
	end

	if snapshot.RemainingSeconds >= required.Star3 then
		table.insert(earned, star.Remaining180Seconds)
	end

	if snapshot.RemainingSeconds >= required.Star4 then
		table.insert(earned, star.Remaining210Seconds)
	end

	if snapshot.RemainingSeconds >= required.Star5 then
		table.insert(earned, star.Remaining240Seconds)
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
