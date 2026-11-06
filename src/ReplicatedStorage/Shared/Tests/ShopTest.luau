--!strict
-- Studio Command Bar: require(game.ReplicatedStorage.Shared.Tests.ShopTest).run()
-- 실제 ShopDataSheet / RewardDataSheet 값과 메모리 안의 새 PlayerData 만 사용합니다(구매·저장 없음).
local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")

local Constants = require(Shared:WaitForChild("Constants"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local ReceiptLedger = require(Shared:WaitForChild("ReceiptLedger"))
local ShopPurchase = require(Shared:WaitForChild("ShopPurchase"))
local ItemData = require(Data:WaitForChild("ItemData"))
local RewardData = require(Data:WaitForChild("RewardData"))
local ShopData = require(Data:WaitForChild("ShopData"))
local DeckDataUtil = require(Shared:WaitForChild("Util"):WaitForChild("DeckDataUtil"))
local RewardGrantUtil = require(Shared:WaitForChild("Util"):WaitForChild("RewardGrantUtil"))

type PlayerData = PlayerDataSchema.PlayerData

local EXPECTED_REWARD_IDS: { [string]: { number } } = {
	Gold = { 100101, 100102, 100103, 100104 },
	Orb = { 101701, 101702, 101703, 101704 },
}
local EXPECTED_IMAGE_IDS: { [string]: { number } } = {
	Gold = { 10042, 10043, 10044, 10045 },
	Orb = { 10046, 10047, 10048, 10049 },
}
local EXPECTED_ITEM_ID: { [string]: number } = {
	Gold = Constants.ItemId.Gold,
	Orb = Constants.ItemId.Orb,
}

local ShopTest = {}

function ShopTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	-- 행 순서·보상 ID·일러스트·보상 데이터 일치
	for _, category in ShopData.CATEGORIES do
		local products = ShopData.getByCategory(category)
		check(#products == 4, `{category} 상품 4개`)
		for index, product in products do
			check(product.SortOrder == index, `{category} {index}번째 SortOrder`)
			check(product.RewardId == EXPECTED_REWARD_IDS[category][index], `{category} {index}번째 RewardId {product.RewardId}`)
			check(product.ImageId == EXPECTED_IMAGE_IDS[category][index], `{category} {index}번째 ImageId {product.ImageId}`)
			local reward = RewardData.getReward(product.RewardId)
			local grant = ShopData.getGrant(product)
			check(reward ~= nil and grant ~= nil, `{category} {index}번째 보상 행 존재`)
			if reward ~= nil and grant ~= nil then
				check(grant.ItemId == reward.RewardId and grant.Amount == reward.RewardValue, `{category} {index}번째 표시 수량 = 보상 행`)
				check(grant.ItemId == EXPECTED_ITEM_ID[category], `{category} {index}번째 지급 아이템`)
			end
			check(ShopData.isPurchasable(product) == (product.DeveloperProductId > 0), `{category} {index}번째 구매 가능 여부`)
			if product.DeveloperProductId > 0 then
				check(ShopData.getByDeveloperProductId(product.DeveloperProductId) == product, `{category} {index}번째 상품 ID 역참조`)
			end
		end
	end

	local goldProduct = ShopData.getByCategory("Gold")[1]
	local orbProduct = ShopData.getByCategory("Orb")[1]
	local goldGrant = ShopData.getGrant(goldProduct)
	local orbGrant = ShopData.getGrant(orbProduct)
	assert(goldGrant ~= nil and orbGrant ~= nil, "첫 골드·구슬 상품 보상이 필요합니다.")

	-- 구슬 구매: 보유 구슬(Items.Orb)만 늘고 무료 구슬·충전 상태는 그대로
	do
		local data = PlayerDataSchema.createDefault()
		data.Account.FreeOrb = 7
		data.Account.FreeOrbChargeStartUnix = 1234
		data.Items.Orb = 3
		local outcome = ReceiptLedger.process(data, "test-orb-1", function(target: PlayerData)
			return (ShopPurchase.apply(target, orbProduct, "test-orb-1"))
		end)
		check(outcome == "Granted", "구슬 영수증 지급")
		check(data.Items.Orb == 3 + orbGrant.Amount, "보유 구슬 증가량 = 보상 행")
		check(data.Account.FreeOrb == 7 and data.Account.FreeOrbChargeStartUnix == 1234, "무료 구슬·충전 상태 유지")
		check(#data.Shop.Notices == 1 and data.Shop.Notices[1].Id == "test-orb-1", "획득 창 기록 1개")
		local entry = data.Shop.Notices[1] and data.Shop.Notices[1].Entries[1]
		check(entry ~= nil and entry.Id == Constants.ItemId.Orb and entry.Amount == orbGrant.Amount, "획득 창 내용 = 실제 지급")
		check(#data.Pass.Notices == 0, "패스 기록에 섞이지 않음")

		-- 같은 영수증 재처리
		local again = ReceiptLedger.process(data, "test-orb-1", function(target: PlayerData)
			return (ShopPurchase.apply(target, orbProduct, "test-orb-1"))
		end)
		check(again == "AlreadyProcessed", "같은 영수증 재처리 거부")
		check(data.Items.Orb == 3 + orbGrant.Amount and #data.Shop.Notices == 1, "재처리 시 중복 지급 없음")

		-- 저장 형식 왕복(재접속)
		local reloaded = PlayerDataSchema.reconcile(data)
		check(ReceiptLedger.isProcessed(reloaded, "test-orb-1"), "처리 영수증 저장 유지")
		check(#reloaded.Shop.Notices == 1 and reloaded.Shop.Notices[1].ShopId == orbProduct.Id, "획득 창 기록 저장 유지")
		check(reloaded.Items.Orb == data.Items.Orb, "보유 구슬 저장 유지")
	end

	-- 골드 구매
	do
		local data = PlayerDataSchema.createDefault()
		data.Items.Gold = 50
		local outcome = ReceiptLedger.process(data, "test-gold-1", function(target: PlayerData)
			return (ShopPurchase.apply(target, goldProduct, "test-gold-1"))
		end)
		check(outcome == "Granted" and data.Items.Gold == 50 + goldGrant.Amount, "골드 지급량 = 보상 행")
	end

	-- 유닛 구매: 처음은 유닛, 같은 유닛을 다시 사면 조각
	do
		local unitProducts = ShopData.getByCategory("Unit")
		check(#unitProducts >= 1, "유닛 구매 상품이 1개 이상")
		local unitProduct = unitProducts[1]
		local unitId = if unitProduct ~= nil then ShopData.getUnitId(unitProduct) else nil
		check(unitId ~= nil, "유닛 구매 상품의 지급 유닛")
		if unitProduct ~= nil and unitId ~= nil then
			check(ShopData.getGrant(unitProduct) == nil, "유닛 구매는 재화 지급이 아님")
			check(ShopData.getUnitProduct(unitId) == unitProduct, "지급 유닛으로 상품을 찾음")
			local reward = RewardData.getReward(unitProduct.RewardId)
			check(reward ~= nil and reward.RewardType == "Unit" and reward.RewardValue == unitId, "지급 대상은 보상 행")
			check(
				ShopData.isPurchasable(unitProduct) == (unitProduct.DeveloperProductId > 0),
				"유닛 구매 가능 여부는 상품 ID"
			)
			local data = PlayerDataSchema.createDefault()
			data.Items.Gold = 0
			local key = PlayerDataSchema.unitKey(unitId)
			check(data.Units[key] == nil, "테스트 시작 시 대상 유닛 미보유")
			local outcome = ReceiptLedger.process(data, "test-unit-1", function(target: PlayerData)
				return (ShopPurchase.apply(target, unitProduct, "test-unit-1"))
			end)
			check(outcome == "Granted", "유닛 영수증 지급")
			check(data.Units[key] ~= nil, "유닛 보유")
			check(data.Items.Gold == 0, "로벅스 유닛 구매는 골드를 쓰지 않음")
			check(not DeckDataUtil.isUnitInDeck(data.Deck, unitId), "유닛 구매는 자동 장착하지 않음")
			local entry = data.Shop.Notices[1] and data.Shop.Notices[1].Entries[1]
			check(
				entry ~= nil and entry.Kind == "Unit" and entry.Id == unitId and entry.IsNew,
				"획득 창 내용 = 신규 유닛"
			)
			local duplicate = ReceiptLedger.process(data, "test-unit-2", function(target: PlayerData)
				return (ShopPurchase.apply(target, unitProduct, "test-unit-2"))
			end)
			local record = data.Units[key]
			check(duplicate == "Granted" and record ~= nil, "중복 유닛 영수증 지급")
			if record ~= nil then
				local fragments = RewardGrantUtil.duplicateUnitFragmentAmount()
				check(record.RemainingFragments == fragments and record.TotalFragments == fragments, "중복 유닛은 조각")
			end
			local fragmentEntry = data.Shop.Notices[2] and data.Shop.Notices[2].Entries[1]
			check(fragmentEntry ~= nil and fragmentEntry.Kind == "Fragment" and fragmentEntry.Id == unitId, "획득 창 내용 = 조각")
		end
	end

	-- 지급할 수 없는 상품·처리기 실패는 아무것도 바꾸지 않고 처리 표시도 남기지 않음
	do
		local data = PlayerDataSchema.createDefault()
		local broken = table.clone(goldProduct)
		broken.RewardId = -1
		local outcome = ReceiptLedger.process(data, "test-broken-1", function(target: PlayerData)
			return (ShopPurchase.apply(target, broken, "test-broken-1"))
		end)
		check(outcome == "Rejected", "잘못된 보상 참조 거부")
		check(data.Items.Gold == 0 and #data.Shop.Notices == 0, "잘못된 보상 참조는 지급 없음")
		check(not ReceiptLedger.isProcessed(data, "test-broken-1"), "거부한 영수증은 재시도 가능")
		check(ReceiptLedger.process(data, "", function()
			return true
		end) == "Rejected", "빈 PurchaseId 거부")
	end

	-- 보유량 + 지급량이 상한을 넘으면 구매 불가, 영수증은 지급 없이 보류(처리 표시 없음)
	for _, case in { { Product = goldProduct, Grant = goldGrant }, { Product = orbProduct, Grant = orbGrant } } do
		local item = ItemData.getItem(case.Grant.ItemId)
		if item == nil then
			check(false, `ItemDataSheet {case.Grant.ItemId} 행 존재`)
			continue
		end
		local data = PlayerDataSchema.createDefault()
		local function setCount(count: number)
			if case.Grant.ItemId == Constants.ItemId.Gold then
				data.Items.Gold = count
			else
				data.Items.Orb = count
			end
		end
		setCount(item.MaxCount - case.Grant.Amount)
		check(ShopPurchase.fitsCap(data, case.Product), `상품 {case.Product.Id} 상한까지 딱 맞으면 구매 가능`)
		setCount(item.MaxCount - case.Grant.Amount + 1)
		check(not ShopPurchase.fitsCap(data, case.Product), `상품 {case.Product.Id} 상한 초과 시 구매 불가`)
		local purchaseId = `test-cap-{case.Product.Id}`
		local outcome = ReceiptLedger.process(data, purchaseId, function(target: PlayerData)
			return (ShopPurchase.apply(target, case.Product, purchaseId))
		end)
		local current = if case.Grant.ItemId == Constants.ItemId.Gold then data.Items.Gold else data.Items.Orb
		check(outcome == "Rejected", `상품 {case.Product.Id} 상한 초과 영수증 보류`)
		check(current == item.MaxCount - case.Grant.Amount + 1 and #data.Shop.Notices == 0, `상품 {case.Product.Id} 상한 초과 시 지급 없음`)
		check(not ReceiptLedger.isProcessed(data, purchaseId), `상품 {case.Product.Id} 보류 영수증은 다음 접속에 재처리 가능`)
	end

	for _, problem in ShopData.validate() do
		print(`[ShopTest] 설정 필요: {problem}`)
	end

	if #failures > 0 then
		error(`[ShopTest] {#failures} failed: {table.concat(failures, " | ")}`)
	end
	print("[ShopTest] passed")
end

return ShopTest
