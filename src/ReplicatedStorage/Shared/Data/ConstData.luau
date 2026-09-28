--!strict
--[[
	ConstData
	역할: 게임 상수 Config. Const.xlsx에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type ConstValueType = DataLoader.ConstValueType
export type ConstEntry = DataLoader.ConstEntry

local ConstData = {}

ConstData.Constants = DataLoader.loadConstRows() :: { [string]: ConstEntry }

function ConstData.getConst(constId: string): ConstEntry?
	return ConstData.Constants[constId]
end

function ConstData.getNumber(constId: string): number?
	local entry = ConstData.Constants[constId]
	if entry == nil or entry.Type ~= "Number" then
		return nil
	end

	return entry.Value :: number
end

function ConstData.getString(constId: string): string?
	local entry = ConstData.Constants[constId]
	if entry == nil or entry.Type ~= "String" then
		return nil
	end

	return entry.Value :: string
end

function ConstData.getBoolean(constId: string): boolean?
	local entry = ConstData.Constants[constId]
	if entry == nil or entry.Type ~= "Boolean" then
		return nil
	end

	return entry.Value :: boolean
end

function ConstData.getAllIds(): { string }
	local ids: { string } = {}
	for constId in ConstData.Constants do
		table.insert(ids, constId)
	end
	table.sort(ids)
	return ids
end

return ConstData
