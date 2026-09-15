--!strict
--[[
	PassData
	역할: 패스 Config. PassDataSheet.xlsx에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type PassStep = DataLoader.PassStep

local PassData = {}

PassData.Passes = DataLoader.loadPassRows()

function PassData.getPassSteps(passId: number): { PassStep }?
	return PassData.Passes[passId]
end

function PassData.getAllPassIds(): { number }
	local passIds = {}
	for passId in PassData.Passes do
		table.insert(passIds, passId)
	end
	table.sort(passIds)
	return passIds
end

return PassData
