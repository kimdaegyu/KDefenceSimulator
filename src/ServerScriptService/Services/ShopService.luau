--!strict
--[[
	ShopService (Server, Lobby)
	역할: ShopDataSheet 상품을 ReceiptService 에 등록하고, 상점 획득 창 확인(AckShopNotice)을 처리합니다.
	      구매창 종료 이벤트로는 지급하지 않습니다. 지급은 ReceiptService 의 영수증 처리에서만 일어납니다.
	      영수증 PurchaseId 를 획득 창 기록 Id 로 써서 같은 영수증의 기록이 두 개 생기지 않습니다.

	Remote:
	  AckShopNotice (RemoteEvent) - noticeId: string   기록만 지우고 다시 지급하지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local ShopData = require(Shared:WaitForChild("Data"):WaitForChild("ShopData"))
local ShopPurchase = require(Shared:WaitForChild("ShopPurchase"))
local RewardGrantUtil = require(Shared:WaitForChild("Util"):WaitForChild("RewardGrantUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local ReceiptService = require(Services:WaitForChild("ReceiptService"))

local REMOTE_FOLDER_NAME = "ShopRemotes"
local ACK_REMOTE_NAME = "AckShopNotice"

local ShopService = {}

local isInitialized = false

local function ensureAckRemote(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = REMOTE_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder:IsA("Folder"), `{REMOTE_FOLDER_NAME} must be a Folder`)
	local remote = folder:FindFirstChild(ACK_REMOTE_NAME)
	if remote == nil then
		remote = Instance.new("RemoteEvent")
		remote.Name = ACK_REMOTE_NAME
		remote.Parent = folder
	end
	assert(remote:IsA("RemoteEvent"), `{ACK_REMOTE_NAME} must be a RemoteEvent`)
	return remote
end

local function onAckNotice(player: Player, noticeId: unknown)
	if typeof(noticeId) ~= "string" or noticeId == "" then
		return
	end
	local data = PlayerDataService.get(player)
	if data == nil then
		return
	end
	local exists = false
	for _, notice in data.Shop.Notices do
		if notice.Id == noticeId then
			exists = true
			break
		end
	end
	if not exists then
		return
	end
	PlayerDataService.update(player, function(draft)
		for index, notice in draft.Shop.Notices do
			if notice.Id == noticeId then
				table.remove(draft.Shop.Notices, index)
				return
			end
		end
	end)
end

local function registerProducts(): number
	local registered = 0
	for _, product in ShopData.Products do
		if not ShopData.isPurchasable(product) then
			continue
		end
		ReceiptService.registerProduct(product.DeveloperProductId, `Shop {product.Id}`, function(player, draft, receiptInfo)
			if not ShopPurchase.fitsCap(draft, product) then
				warn(`[ShopService] {player.Name} 보유 상한을 넘어 Shop {product.Id} 지급을 보류합니다. 다음 Lobby 접속 때 다시 처리합니다.`)
				return false, "InventoryCap"
			end
			local applied, entries = ShopPurchase.apply(draft, product, tostring(receiptInfo.PurchaseId))
			if applied ~= true then
				return false, "GrantRejected"
			end
			local lines = {}
			for _, entry in entries do
				local kind = if entry.Kind == "Fragment" then "UnitShard" else entry.Kind
				local line = {
					Kind = kind,
					DataId = entry.Id,
					NameSnapshot = product.NameKey,
					Amount = entry.Amount,
				}
				if entry.Kind == "Item" then
					local after = RewardGrantUtil.getItemCount(draft, entry.Id)
					line.After = after
					line.Before = if typeof(after) == "number" then after - entry.Amount else nil
				elseif entry.Kind == "UnitShard" or entry.Kind == "Fragment" then
					local record = draft.Units[PlayerDataSchema.unitKey(entry.Id)]
					local after = if record ~= nil then record.RemainingFragments else nil
					line.After = after
					line.Before = if typeof(after) == "number" then after - entry.Amount else nil
					line.Conversion = "DuplicateUnit"
				else
					line.Before = 0
					line.After = 1
				end
				table.insert(lines, line)
			end
			return true, {
				Grants = lines,
				Product = {
					Kind = "Shop",
					ShopId = product.Id,
					Name = product.NameKey,
					MappingVersion = "reward:" .. tostring(product.RewardId),
				},
			}
		end)
		registered += 1
	end
	return registered
end

function ShopService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	for _, problem in ShopData.validate() do
		warn(`[ShopService] {problem}`)
	end
	local registered = registerProducts()
	print(`[ShopService] 구매 가능한 상점 상품 {registered}/{#ShopData.Products}개를 영수증 처리에 등록했습니다.`)

	ensureAckRemote().OnServerEvent:Connect(onAckNotice)
end

return ShopService
