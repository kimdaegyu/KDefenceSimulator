--!strict
--[[
	ShopPurchase
	역할: 상점 상품 1회 구매분을 RewardDataSheet 보상으로 지급하고, 획득 창용 Shop.Notices 를 남깁니다.
	      재화 상품의 지급 아이템·수량은 ShopData.getGrant 와 같은 보상 행(RewardGrantUtil)에서만 나옵니다.
	      골드는 Items.Gold, 구슬은 Items.Orb(보유 구슬)로 들어가며 FreeOrb·충전 상태는 건드리지 않습니다.
	      보유량 + 지급량이 ItemDataSheet.MaxCount 를 넘으면 구매할 수 없고, 영수증도 지급하지 않고 보류합니다.
	      Unit 상품은 그 보상 행의 유닛을 지급하고 덱에 자동 장착하지 않습니다.
	      이미 보유한 유닛의 별도 영수증은 조각으로 바꾸며, 보유를 이유로 영수증을 버리지 않습니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local ItemData = require(Data:WaitForChild("ItemData"))
local ShopData = require(Data:WaitForChild("ShopData"))
local RewardGrantUtil = require(Shared:WaitForChild("Util"):WaitForChild("RewardGrantUtil"))

type PlayerData = PlayerDataSchema.PlayerData
type ShopProduct = ShopData.ShopProduct
export type GrantEntry = RewardGrantUtil.GrantEntry

local ShopPurchase = {}

ShopPurchase.SOURCE = "Shop"
ShopPurchase.NOTICE_REASON = "ShopPurchase"

-- 지급량 전부가 보유 상한 안에 들어가는지 확인합니다. 넘는 양을 버리지 않기 위해 상한을 넘으면 false.
-- 유닛 구매는 중복이 조각이 되므로 재화 상한을 적용하지 않습니다.
function ShopPurchase.fitsCap(data: PlayerData, product: ShopProduct): boolean
	if product.Category == "Unit" then
		return ShopData.getUnitId(product) ~= nil
	end
	local grant = ShopData.getGrant(product)
	if grant == nil then
		return false
	end
	local current = RewardGrantUtil.getItemCount(data, grant.ItemId)
	if current == nil then
		return false
	end
	local item = ItemData.getItem(grant.ItemId)
	if item == nil then
		return true
	end
	return current + grant.Amount <= item.MaxCount
end

-- 지급할 수 없거나 보유 상한을 넘는 상품이면 data 를 바꾸지 않고 false 를 돌려줍니다.
function ShopPurchase.apply(data: PlayerData, product: ShopProduct, noticeId: string): (boolean, { GrantEntry })
	local entries: { GrantEntry } = {}
	if product.Category == "Unit" then
		if ShopData.getUnitId(product) == nil or not RewardGrantUtil.canGrant(product.RewardId) then
			return false, entries
		end
	else
		if ShopData.getGrant(product) == nil or not RewardGrantUtil.canGrant(product.RewardId) then
			return false, entries
		end
		if not ShopPurchase.fitsCap(data, product) then
			return false, entries
		end
	end

	-- 로벅스 유닛 구매는 장착 버튼을 기존 규칙으로 켜고, 빈 칸에 넣지 않습니다.
	local equipNewUnit = product.Category ~= "Unit"
	RewardGrantUtil.grantWithResult(data, product.RewardId, 1, ShopPurchase.SOURCE, entries, equipNewUnit)

	local noticeEntries: { PlayerDataSchema.PassNoticeEntry } = {}
	for _, entry in entries do
		if entry.Amount > 0 then
			table.insert(noticeEntries, {
				Source = entry.Source,
				Kind = entry.Kind,
				Id = entry.Id,
				Amount = entry.Amount,
				IsNew = entry.IsNew,
			})
		end
	end
	if #noticeEntries > 0 then
		table.insert(data.Shop.Notices, {
			Id = noticeId,
			ShopId = product.Id,
			Reason = ShopPurchase.NOTICE_REASON,
			Entries = noticeEntries,
		})
	end
	return true, entries
end

return ShopPurchase
