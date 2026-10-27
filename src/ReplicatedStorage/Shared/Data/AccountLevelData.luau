--!strict
--[[
	AccountLevelData
	역할: 계정 레벨 Config. TowerTierDataSheet.xlsx에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type AccountLevelRow = {
	MinLevel: number,
	MaxLevel: number,
	-- 인게임에서 에너지 1을 얻는 데 필요한 초.
	EnergyGetSec: number,
	-- WalkSpeed 기본값 16에 곱하는 배율입니다. 로비와 전투가 같은 값을 씁니다.
	Speed: number,
}

export type ExpProgress = {
	CurrentExp: number,
	RequiredExp: number,
	Ratio: number,
	IsMaxLevel: boolean,
}

local AccountLevelData = {}

AccountLevelData.Levels = DataLoader.loadAccountLevelRows() :: { [number]: AccountLevelRow }

function AccountLevelData.getLevel(levelId: number): AccountLevelRow?
	return AccountLevelData.Levels[levelId]
end

function AccountLevelData.getAllLevelIds(): { number }
	local levelIds = {}
	for levelId in AccountLevelData.Levels do
		table.insert(levelIds, levelId)
	end
	table.sort(levelIds)
	return levelIds
end

function AccountLevelData.getLevelByExp(exp: number): number?
	for _, levelId in AccountLevelData.getAllLevelIds() do
		local row = AccountLevelData.Levels[levelId]
		if row ~= nil and exp >= row.MinLevel and exp <= row.MaxLevel then
			return levelId
		end
	end

	return nil
end

function AccountLevelData.getExpProgress(level: number, totalExp: number): ExpProgress
	local row = AccountLevelData.getLevel(level)
	if row == nil then
		return {
			CurrentExp = 0,
			RequiredExp = 1,
			Ratio = 0,
			IsMaxLevel = false,
		}
	end

	local levelIds = AccountLevelData.getAllLevelIds()
	local isMaxLevel = levelIds[#levelIds] == level
	local clampedExp = math.clamp(totalExp, row.MinLevel, row.MaxLevel)
	local currentExp = clampedExp - row.MinLevel
	local requiredExp = math.max(row.MaxLevel - row.MinLevel + 1, 1)
	local ratio = if isMaxLevel then 1 else math.clamp(currentExp / requiredExp, 0, 1)

	return {
		CurrentExp = currentExp,
		RequiredExp = requiredExp,
		Ratio = ratio,
		IsMaxLevel = isMaxLevel,
	}
end

return AccountLevelData
