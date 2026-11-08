--!strict
--[[
	ShopData
	역할: 상점 상품 Config. ShopDataSheet.xlsx에서 로드합니다.
	      Gold/Orb 는 통합 재화 상점입니다. RewardId 의 지급 아이템·수량은 보상 행에서만 읽습니다.
	      Unit 은 유닛 구매입니다. 보상 행은 RewardType Unit 이고 RewardValue 가 UnitDataSheet.Id 입니다.
	      DeveloperProductID 가 비어 있거나 보상 행이 지급할 수 없는 상품은 구매할 수 없습니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))
local Constants = require(Shared:WaitForChild("Constants"))
local RewardData = require(script.Parent:WaitForChild("RewardData"))
local UnitData = require(script.Parent:WaitForChild("UnitData"))

export type ShopCategory = DataLoader.ShopCategory
export type ShopProduct = DataLoader.ShopProductRow

-- 상품 카드와 서버 지급이 함께 쓰는 보상 내용
export type ShopGrant = {
	ItemId: number,
	Amount: number,
}

local ShopData = {}

ShopData.Products = DataLoader.loadShopRows()
-- 재화 상점(CurrencyShopGui) 행. Unit(유닛 구매)은 이 목록에 넣지 않습니다.
ShopData.CATEGORIES = { "Gold", "Orb" } :: { ShopCategory }

local CATEGORY_ITEM_ID: { [string]: number } = {
	Gold = Constants.ItemId.Gold,
	Orb = Constants.ItemId.Orb,
}

local productsByDeveloperProductId: { [number]: ShopProduct } = {}
local productsById: { [number]: ShopProduct } = {}
for _, product in ShopData.Products do
	productsById[product.Id] = product
	if product.DeveloperProductId > 0 then
		productsByDeveloperProductId[product.DeveloperProductId] = product
	end
end

function ShopData.getById(id: number): ShopProduct?
	return productsById[id]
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

-- Unit 상품을 지급 유닛으로 찾습니다. ShopDataSheet.Id 와 UnitId 가 같다고 보지 않습니다.
-- 같은 유닛을 주는 행이 여러 개면 DeveloperProductID 가 있는 행을 고릅니다.
function ShopData.getUnitProduct(unitId: number): ShopProduct?
	if typeof(unitId) ~= "number" then
		return nil
	end
	local resolved = math.floor(unitId)
	local found: ShopProduct? = nil
	for _, product in ShopData.Products do
		if ShopData.getUnitId(product) ~= resolved then
			continue
		end
		if found == nil or (found.DeveloperProductId <= 0 and product.DeveloperProductId > 0) then
			found = product
		end
	end
	return found
end

function ShopData.getByDeveloperProductId(developerProductId: number): ShopProduct?
	return productsByDeveloperProductId[developerProductId]
end

-- Unit 상품이 지급하는 UnitDataSheet.Id. 유닛 구매가 아니거나 보상 행을 지급할 수 없으면 nil.
function ShopData.getUnitId(product: ShopProduct): number?
	if product.Category ~= "Unit" then
		return nil
	end
	local reward = RewardData.getReward(product.RewardId)
	if reward == nil or reward.RewardType ~= Enums.RewardType.Unit then
		return nil
	end
	local unitId = math.floor(reward.RewardValue)
	if unitId <= 0 or UnitData.getUnit(unitId) == nil then
		return nil
	end
	return unitId
end

-- 재화 상점은 PlayerData.Items 로 들어가는 Item 보상만 판매합니다. 아니면 nil.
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
	if product.DeveloperProductId <= 0 then
		return false
	end
	if product.Category == "Unit" then
		return ShopData.getUnitId(product) ~= nil
	end
	return ShopData.getGrant(product) ~= nil
end

--[[
	설정 점검 결과를 문장 목록으로 돌려줍니다. 비어 있으면 문제 없음.
	재화 행 수(카테고리당 4개), 보상 행 존재·형식, 카테고리와 지급 내용 일치, 상품 ID 연결을 확인합니다.
	Unit 은 개수 제한 없이 유닛 보상인지만 확인합니다.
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
		if product.Category == "Unit" then
			if ShopData.getUnitId(product) == nil then
				table.insert(problems, `{label}: RewardId {product.RewardId} 가 없거나 지급 가능한 Unit 보상이 아닙니다.`)
			end
		else
			local grant = ShopData.getGrant(product)
			if grant == nil then
				table.insert(problems, `{label}: RewardId {product.RewardId} 가 없거나 지급 가능한 Item 보상이 아닙니다.`)
			elseif grant.ItemId ~= CATEGORY_ITEM_ID[product.Category] then
				table.insert(problems, `{label}: RewardId {product.RewardId} 의 지급 아이템({grant.ItemId})이 {product.Category} 와 다릅니다.`)
			end
		end
		if product.DeveloperProductId <= 0 then
			table.insert(problems, `{label}: DeveloperProductID 가 비어 있어 구매할 수 없습니다.`)
		end
	end
	return problems
end

return ShopData
