--!strict
--[[
	AccountLevelData
	역할: 계정 레벨 Config. AccountLevelDataSheet.csv에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type AccountLevelRow = {
	MinExp: number,
	MaxExp: number,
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
		if row ~= nil and exp >= row.MinExp and exp <= row.MaxExp then
			return levelId
		end
	end

	return nil
end

return AccountLevelData
