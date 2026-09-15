--!strict
--[[
	ItemData
	역할: 아이템 Config. ItemDataSheet.xlsx에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Localization = require(Shared:WaitForChild("Localization"))

export type ItemStats = {
	NameKey: string,
	DescKey: string,
	IconDesc: string,
	MinCount: number,
	MaxCount: number,
}

local ItemData = {}

ItemData.Items = DataLoader.loadItemRows() :: { [number]: ItemStats }

function ItemData.getItem(itemId: number): ItemStats?
	return ItemData.Items[itemId]
end

function ItemData.getAllItemIds(): { number }
	local itemIds = {}
	for itemId in ItemData.Items do
		table.insert(itemIds, itemId)
	end
	table.sort(itemIds)
	return itemIds
end

function ItemData.getLocalizedName(itemId: number, player: Player?): string?
	local item = ItemData.getItem(itemId)
	if item == nil then
		return nil
	end

	return Localization.getTextAsync(item.NameKey, player)
end

function ItemData.getLocalizedDesc(itemId: number, player: Player?): string?
	local item = ItemData.getItem(itemId)
	if item == nil then
		return nil
	end

	return Localization.getTextAsync(item.DescKey, player)
end

return ItemData
