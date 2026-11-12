--!strict
--[[
	DeveloperProductPrice (Client)
	역할: Developer Product 의 PriceInRobux 를 한 곳에서 조회해 캐시합니다.
	      재화 상점과 유닛 로벅스 구매가 같은 가격을 표시합니다.
	      판매 중이 아니거나 가격이 없으면 Failed 입니다. UnitDataSheet.Price 는 쓰지 않습니다.
]]

local MarketplaceService = game:GetService("MarketplaceService")

export type Status = "Loading" | "Ready" | "Failed"

export type State = {
	Status: Status,
	Price: number?,
	FetchedAt: number?,
}

-- 이미 받은 가격은 이 시간 동안 다시 조회하지 않습니다. 실패는 바로 다시 시도합니다.
local FRESH_SECONDS = 600

local DeveloperProductPrice = {}

local states: { [number]: State } = {}
local inflight: { [number]: boolean } = {}
local listeners: { () -> () } = {}
local notifyQueued = false

local function notify()
	if notifyQueued then
		return
	end
	notifyQueued = true
	task.defer(function()
		notifyQueued = false
		for _, listener in table.clone(listeners) do
			task.spawn(listener)
		end
	end)
end

function DeveloperProductPrice.get(productId: number): State?
	return states[productId]
end

function DeveloperProductPrice.onChanged(listener: () -> ()): () -> ()
	table.insert(listeners, listener)
	return function()
		local index = table.find(listeners, listener)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

local function applyResult(productId: number, silent: boolean, ok: boolean, info: any)
	inflight[productId] = nil
	local price = if ok and typeof(info) == "table" then info.PriceInRobux else nil
	local forSale = not (ok and typeof(info) == "table" and info.IsForSale == false)
	if typeof(price) == "number" and price > 0 and forSale then
		local nextPrice = math.floor(price)
		local current = states[productId]
		if current ~= nil and current.Status == "Ready" and current.Price == nextPrice then
			current.FetchedAt = os.clock()
			return
		end
		states[productId] = { Status = "Ready", Price = nextPrice, FetchedAt = os.clock() }
		notify()
		return
	end
	local current = states[productId]
	if silent and current ~= nil and current.Status == "Ready" then
		return
	end
	if not ok then
		warn(`[DeveloperProductPrice] Developer Product {productId} 가격 조회 실패: {info}`)
	else
		warn(`[DeveloperProductPrice] Developer Product {productId} 가격 정보가 없거나 판매 중이 아닙니다.`)
	end
	states[productId] = { Status = "Failed" }
	notify()
end

local function begin(productId: number, silent: boolean)
	if productId <= 0 or inflight[productId] == true then
		return
	end
	inflight[productId] = true
	if not silent then
		states[productId] = { Status = "Loading" }
		notify()
	end
	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfo(productId, Enum.InfoType.Product)
		end)
		applyResult(productId, silent, ok, info)
	end)
end

-- 아직 조회한 적 없을 때만 시작합니다. 실패 재시도는 refresh 에서만 합니다.
function DeveloperProductPrice.request(productId: number)
	if states[productId] == nil then
		begin(productId, false)
	end
end

-- 화면을 다시 열거나 유닛을 다시 고를 때. 실패는 다시 조회하고, 있는 가격은 유지한 채 갱신합니다.
function DeveloperProductPrice.refresh(productId: number)
	local existing = states[productId]
	if existing == nil or existing.Status == "Failed" then
		begin(productId, false)
	elseif existing.Status == "Ready" then
		local fetchedAt = existing.FetchedAt
		if fetchedAt ~= nil and os.clock() - fetchedAt < FRESH_SECONDS then
			return
		end
		begin(productId, true)
	end
end

return DeveloperProductPrice
