--!strict
--[[
	ShopData
	역할: 통합 재화 상점 상품 Config. ShopDataSheet.xlsx에서 로드합니다.
	      RewardId 는 RewardDataSheet.Id 이고, 지급 아이템·수량은 그 보상 행에서만 읽습니다.
	      DeveloperProductID 가 비어 있거나 보상 행이 지급할 수 없는 상품은 구매할 수 없습니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))
local Constants = require(Shared:WaitForChild("Constants"))
local RewardData = require(script.Parent:WaitForChild("RewardData"))

export type ShopCategory = DataLoader.ShopCategory
export type ShopProduct = DataLoader.ShopProductRow

-- 상품 카드와 서버 지급이 함께 쓰는 보상 내용
export type ShopGrant = {
	ItemId: number,
	Amount: number,
}

local ShopData = {}

ShopData.Products = DataLoader.loadShopRows()
ShopData.CATEGORIES = { "Gold", "Orb" } :: { ShopCategory }

local CATEGORY_ITEM_ID: { [string]: number } = {
	Gold = Constants.ItemId.Gold,
	Orb = Constants.ItemId.Orb,
}

local productsByDeveloperProductId: { [number]: ShopProduct } = {}
for _, product in ShopData.Products do
	if product.DeveloperProductId > 0 then
		productsByDeveloperProductId[product.DeveloperProductId] = product
	end
end

function ShopData.getByCategory(category: ShopCategory): { ShopProduct }
	local result: { ShopProduct } = {}
	for _, product in ShopData.Products do
		if product.Category == category then
			table.insert(result, product)
		end
	end
	return result
end

function ShopData.getByDeveloperProductId(developerProductId: number): ShopProduct?
	return productsByDeveloperProductId[developerProductId]
end

-- 상점 상품은 PlayerData.Items 로 들어가는 Item 보상만 판매합니다. 아니면 nil.
function ShopData.getGrant(product: ShopProduct): ShopGrant?
	local reward = RewardData.getReward(product.RewardId)
	if reward == nil or reward.RewardType ~= Enums.RewardType.Item then
		return nil
	end
	if not Constants.isStoredItemId(reward.RewardId) or reward.RewardValue <= 0 then
		return nil
	end
	return {
		ItemId = reward.RewardId,
		Amount = math.floor(reward.RewardValue),
	}
end

function ShopData.isPurchasable(product: ShopProduct): boolean
	return product.DeveloperProductId > 0 and ShopData.getGrant(product) ~= nil
end

--[[
	설정 점검 결과를 문장 목록으로 돌려줍니다. 비어 있으면 문제 없음.
	행 수(카테고리당 4개), 보상 행 존재·형식, 카테고리와 지급 아이템 일치, 상품 ID 연결을 확인합니다.
]]
function ShopData.validate(): { string }
	local problems: { string } = {}
	for _, category in ShopData.CATEGORIES do
		local count = #ShopData.getByCategory(category)
		if count ~= 4 then
			table.insert(problems, `{category} 상품이 {count}개입니다(4개 필요).`)
		end
	end
	for _, product in ShopData.Products do
		local label = `ShopDataSheet {product.Id}({product.Category} {product.SortOrder})`
		local grant = ShopData.getGrant(product)
		if grant == nil then
			table.insert(problems, `{label}: RewardId {product.RewardId} 가 없거나 지급 가능한 Item 보상이 아닙니다.`)
		elseif grant.ItemId ~= CATEGORY_ITEM_ID[product.Category] then
			table.insert(problems, `{label}: RewardId {product.RewardId} 의 지급 아이템({grant.ItemId})이 {product.Category} 와 다릅니다.`)
		end
		if product.DeveloperProductId <= 0 then
			table.insert(problems, `{label}: DeveloperProductID 가 비어 있어 구매할 수 없습니다.`)
		end
	end
	return problems
end

return ShopData
