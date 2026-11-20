--!strict
--[[
	PassService (Server, Lobby)
	역할: 시즌 패스 보상 수령과 종료 패스 자동 정산을 처리합니다.
	      수령 가능 여부와 지급 내용은 서버의 PlayerData 와 PassDataSheet 로만 판정합니다.
	      지급 결과는 Pass.Notices 에 같은 갱신 안에서 기록하고, 클라이언트는 그 기록으로 획득 창을 띄운 뒤
	      AckPassNotice 로 기록만 지웁니다. 응답이 유실돼도 지급과 수령 기록이 함께 저장되므로
	      다음 접속에서 다시 지급되지 않습니다.

	Remote:
	  RequestPassClaim (RemoteFunction) - { Kind = "Step" | "Repeat" | "All", PassId, StepId?, Track? }
	      -> { Success: boolean, Reason: string?, PassId: number?, NoticeId: string? }
	AckPassNotice (RemoteEvent) - noticeId: string

	프리미엄 구매: PassMainDataSheet.PremiumProductID(Developer Product)를 ReceiptService 에 등록합니다.
	PassService.init 은 ReceiptService.init(ProcessReceipt 지정)보다 먼저 호출돼야 합니다.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PassMainData = require(Shared:WaitForChild("Data"):WaitForChild("PassMainData"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local ReceiptService = require(Services:WaitForChild("ReceiptService"))

type PlayerData = PlayerDataSchema.PlayerData
type GrantEntry = PassProgress.GrantEntry

local REMOTE_FOLDER_NAME = "PassRemotes"
local CLAIM_REMOTE_NAME = "RequestPassClaim"
local ACK_REMOTE_NAME = "AckPassNotice"
local CLAIM_COOLDOWN_SECONDS = 0.3
-- 접속 중인 유저도 패스 종료 직후 정산되도록 주기적으로 확인합니다.
local SETTLE_CHECK_INTERVAL_SECONDS = 30

-- 획득 창 부제에 쓰입니다. 수령 요청은 "Claim" .. Kind (ClaimStep / ClaimRepeat / ClaimAll).
local NOTICE_REASON_CLAIM_PREFIX = "Claim"
local NOTICE_REASON_SETTLEMENT = "Settlement"

local PassService = {}

local isInitialized = false
local busyPlayers: { [Player]: boolean } = {}
local lastClaimAt: { [Player]: number } = {}

local function ensureFolder(): Folder
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = REMOTE_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder:IsA("Folder"), `{REMOTE_FOLDER_NAME} must be a Folder`)
	return folder
end

local function ensureRemote(folder: Folder, name: string, className: string): Instance
	local existing = folder:FindFirstChild(name)
	if existing ~= nil then
		assert(existing.ClassName == className, `{name} must be a {className}`)
		return existing
	end
	local remote = Instance.new(className)
	remote.Name = name
	remote.Parent = folder
	return remote
end

local function toNoticeEntries(entries: { GrantEntry }): { PlayerDataSchema.PassNoticeEntry }
	local result: { PlayerDataSchema.PassNoticeEntry } = {}
	for _, entry in entries do
		if entry.Amount > 0 then
			table.insert(result, {
				Source = entry.Source,
				Kind = entry.Kind,
				Id = entry.Id,
				Amount = entry.Amount,
				IsNew = entry.IsNew,
			})
		end
	end
	return result
end

-- 지급 내역이 비어 있으면 기록하지 않습니다(빈 획득 창 방지).
local function pushNotice(data: PlayerData, passId: number, reason: string, entries: { GrantEntry }): string?
	local noticeEntries = toNoticeEntries(entries)
	if #noticeEntries == 0 then
		return nil
	end
	local noticeId = HttpService:GenerateGUID(false)
	table.insert(data.Pass.Notices, {
		Id = noticeId,
		PassId = passId,
		Reason = reason,
		Entries = noticeEntries,
	})
	return noticeId
end

--[[
	종료된 패스의 달성·미수령 보상(무료, 프리미엄 권한이 있으면 프리미엄, 반복)을 한 번에 지급하고
	Settled 로 표시합니다. 여러 시즌이 밀려 있어도 패스마다 따로 처리합니다.
]]
local function settleEnded(player: Player): number
	local data = PlayerDataService.get(player)
	if data == nil then
		return 0
	end
	local now = TimeUtil.getCurrentUnixTime()
	if #PassProgress.getUnsettledEndedPassIds(data, now) == 0 then
		return 0
	end

	local settledCount = 0
	local updated = PlayerDataService.update(player, function(draft)
		for _, passId in PassProgress.getUnsettledEndedPassIds(draft, now) do
			local plan, reason = PassProgress.buildPlan(draft, passId, { Kind = "Settle" })
			if reason ~= nil and reason ~= PassProgress.Reason.NothingToClaim then
				-- update 의 사본 전체를 폐기합니다. 지급/수령/정산 기록 중 일부만 저장하지 않습니다.
				error(`Pass {passId} settlement deferred: {reason}`)
			end
			local entries = PassProgress.applyPlan(draft, passId, plan)
			PassProgress.ensureRecord(draft, passId).Settled = true
			pushNotice(draft, passId, NOTICE_REASON_SETTLEMENT, entries)
			settledCount += 1
		end
	end)

	if updated == nil or settledCount == 0 then
		return 0
	end

	print(`[PassService] {player.Name} 종료 패스 {settledCount}개 정산`)
	if not PlayerDataService.saveNow(player) then
		-- 캐시를 되돌리면 이미 진행된 다른 갱신을 잃을 수 있습니다. 기존 저장 재시도 경로에 맡깁니다.
		warn(`[PassService] {player.Name} 정산 캐시 반영; 영구 저장 미확정 (기존 저장 경로에서 재시도)`)
	end
	return settledCount
end

function PassService.settleEnded(player: Player): number
	local ok, result = pcall(settleEnded, player)
	if not ok then
		warn(`[PassService] {player.Name} 정산 보류; 접속 유지: {result}`)
		return 0
	end
	return result
end

type ClaimResponse = {
	Success: boolean,
	Reason: string?,
	PassId: number?,
	NoticeId: string?,
}

local function readRequest(payload: unknown): (PassProgress.ClaimRequest?, number?)
	if typeof(payload) ~= "table" then
		return nil, nil
	end
	local source = payload :: { [string]: unknown }
	local kind = source.Kind
	if kind ~= "Step" and kind ~= "Repeat" and kind ~= "All" then
		return nil, nil
	end
	local passId = if typeof(source.PassId) == "number" then math.floor(source.PassId) else nil
	local request: PassProgress.ClaimRequest = { Kind = kind :: string }
	if kind == "Step" then
		local stepId = source.StepId
		local track = source.Track
		if typeof(stepId) ~= "number" or stepId ~= stepId or (track ~= "Free" and track ~= "Paid") then
			return nil, nil
		end
		request.StepId = math.floor(stepId)
		request.Track = track :: string
	end
	return request, passId
end

local function handleClaim(player: Player, payload: unknown): ClaimResponse
	local request, requestedPassId = readRequest(payload)
	if request == nil then
		return { Success = false, Reason = PassProgress.Reason.InvalidRequest }
	end

	local now = TimeUtil.getCurrentUnixTime()
	local passId = PassProgress.getActivePassId(now)
	if passId == nil or (requestedPassId ~= nil and requestedPassId ~= passId) then
		-- 화면을 연 사이 시즌이 끝났다면 정산으로 넘깁니다.
		PassService.settleEnded(player)
		return { Success = false, Reason = PassProgress.Reason.NoActivePass, PassId = passId }
	end

	local data = PlayerDataService.get(player)
	if data == nil then
		return { Success = false, Reason = PassProgress.Reason.DataNotLoaded, PassId = passId }
	end

	local activePassId: number = passId
	local claimRequest: PassProgress.ClaimRequest = request
	local failReason: string? = nil
	local noticeId: string? = nil
	local updated = PlayerDataService.update(player, function(draft)
		local plan, reason = PassProgress.buildPlan(draft, activePassId, claimRequest)
		if reason ~= nil or #plan == 0 then
			failReason = reason or PassProgress.Reason.NothingToClaim
			return
		end
		local entries = PassProgress.applyPlan(draft, activePassId, plan)
		noticeId = pushNotice(draft, activePassId, NOTICE_REASON_CLAIM_PREFIX .. claimRequest.Kind, entries)
	end)

	if updated == nil then
		return { Success = false, Reason = PassProgress.Reason.DataNotLoaded, PassId = passId }
	end
	if failReason ~= nil then
		return { Success = false, Reason = failReason, PassId = passId }
	end

	task.spawn(PlayerDataService.saveNow, player)
	return { Success = true, PassId = passId, NoticeId = noticeId }
end

local function onClaimInvoked(player: Player, payload: unknown): ClaimResponse
	if busyPlayers[player] then
		return { Success = false, Reason = PassProgress.Reason.Busy }
	end
	local nowClock = os.clock()
	local lastAt = lastClaimAt[player]
	if lastAt ~= nil and nowClock - lastAt < CLAIM_COOLDOWN_SECONDS then
		return { Success = false, Reason = PassProgress.Reason.Busy }
	end
	lastClaimAt[player] = nowClock

	busyPlayers[player] = true
	local ok, result = pcall(handleClaim, player, payload)
	busyPlayers[player] = nil
	if not ok then
		warn(`[PassService] {player.Name} 패스 수령 처리 실패: {result}`)
		return { Success = false, Reason = PassProgress.Reason.InvalidRequest }
	end
	return result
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
	for _, notice in data.Pass.Notices do
		if notice.Id == noticeId then
			exists = true
			break
		end
	end
	if not exists then
		return
	end
	PlayerDataService.update(player, function(draft)
		for index, notice in draft.Pass.Notices do
			if notice.Id == noticeId then
				table.remove(draft.Pass.Notices, index)
				return
			end
		end
	end)
end

--[[
	PassMainDataSheet.PremiumProductID 가 있는 패스만 ReceiptService 에 등록합니다.
	프리미엄 권한은 서버 영수증 처리에서만 켜지며, 이미 달성한 단계의 프리미엄 보상도 수령 가능해집니다.
	ID 가 비어 있으면 등록하지 않아 구매가 열리지 않습니다.
]]
local function registerPremiumProducts(): number
	local registered = 0
	if not PassMainData.Available then
		return 0
	end
	for _, passId in PassMainData.getAllPassIds() do
		local schedule = PassMainData.getSchedule(passId)
		if schedule == nil or schedule.PremiumProductId <= 0 then
			continue
		end
		local targetPassId = passId
		ReceiptService.registerProduct(schedule.PremiumProductId, `PassPremium {passId}`, function(player, draft, _receiptInfo)
			if not PassProgress.applyPremiumPurchase(draft, targetPassId, TimeUtil.getCurrentUnixTime()) then
				warn(`[PassService] {player.Name} 패스 {targetPassId} 프리미엄을 적용할 수 없어 영수증을 보류합니다(이미 보유·정산 완료·시작 전).`)
				return false, "GrantRejected"
			end
			return true, {
				Grants = {
					{
						Kind = "Entitlement",
						EntitlementKey = "PassPremium",
						PassId = targetPassId,
						DataId = targetPassId,
						NameSnapshot = `Pass {targetPassId}`,
						Before = false,
						After = true,
					},
				},
				Product = {
					Kind = "Pass",
					PassId = targetPassId,
					Name = `Pass {targetPassId}`,
					MappingVersion = "pass-premium",
				},
			}
		end)
		registered += 1
	end
	return registered
end

function PassService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	local folder = ensureFolder()
	local claimRemote = ensureRemote(folder, CLAIM_REMOTE_NAME, "RemoteFunction") :: RemoteFunction
	local ackRemote = ensureRemote(folder, ACK_REMOTE_NAME, "RemoteEvent") :: RemoteEvent

	claimRemote.OnServerInvoke = onClaimInvoked
	ackRemote.OnServerEvent:Connect(onAckNotice)

	local premiumCount = registerPremiumProducts()
	if premiumCount == 0 then
		warn("[PassService] PassMainDataSheet.PremiumProductID 가 비어 있어 프리미엄 구매를 등록하지 않았습니다.")
	end

	PlayerDataService.onLoaded(function(player: Player)
		PassService.settleEnded(player)
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		busyPlayers[player] = nil
		lastClaimAt[player] = nil
	end)

	-- init 이 데이터 로드보다 늦었을 수 있으므로 이미 로드된 유저도 확인합니다.
	for _, player in Players:GetPlayers() do
		task.spawn(PassService.settleEnded, player)
	end

	task.spawn(function()
		while true do
			task.wait(SETTLE_CHECK_INTERVAL_SECONDS)
			for _, player in Players:GetPlayers() do
				task.spawn(PassService.settleEnded, player)
			end
		end
	end)
end

return PassService
