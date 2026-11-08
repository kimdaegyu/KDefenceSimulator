--!strict
--[[
	SweepService (Server)
	역할: 일반·나이트 일괄 소탕을 한 번의 데이터 갱신으로 처리합니다.
	      비용, 횟수, 보상, 수령 기록은 함께 반영되거나 전혀 반영되지 않습니다.
	      같은 RequestId 는 저장해 둔 결과를 다시 돌려주고 한 번 더 차감하지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local AreaReward = require(Shared:WaitForChild("AreaReward"))
local Constants = require(Shared:WaitForChild("Constants"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local Orb = require(Shared:WaitForChild("Orb"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local RewardFlyLedger = require(Shared:WaitForChild("RewardFlyLedger"))
local RewardRevealLedger = require(Shared:WaitForChild("RewardRevealLedger"))
local StageFirstClearReward = require(Shared:WaitForChild("StageFirstClearReward"))
local SweepContext = require(Shared:WaitForChild("SweepContext"))
local SweepRules = require(Shared:WaitForChild("SweepRules"))
local TitleProgress = require(Shared:WaitForChild("TitleProgress"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local Services = script.Parent
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))

local REMOTE_FOLDER_NAME = "SweepRemotes"
local REQUEST_REMOTE_NAME = "RequestSweep"

local SweepService = {}

local initialized = false
local busy: { [Player]: boolean } = {}
local waiters: { [Player]: { thread } } = {}

local function withLock<T>(player: Player, callback: () -> T): T
	if busy[player] then
		local waiting = waiters[player]
		if waiting == nil then
			waiting = {}
			waiters[player] = waiting
		end
		table.insert(waiting, coroutine.running())
		coroutine.yield()
	end
	busy[player] = true
	local ok, result = pcall(callback)
	local waiting = waiters[player]
	local nextThread = if waiting ~= nil then table.remove(waiting, 1) else nil
	if nextThread == nil then
		busy[player] = false
		if waiting ~= nil and #waiting == 0 then
			waiters[player] = nil
		end
	end
	if nextThread ~= nil then
		task.spawn(nextThread)
	end
	if not ok then
		error(result)
	end
	return result
end

local function ensureRemote(): RemoteFunction
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil then
		local created = Instance.new("Folder")
		created.Name = REMOTE_FOLDER_NAME
		created.Parent = ReplicatedStorage
		folder = created
	end
	if not folder:IsA("Folder") then
		folder:Destroy()
		local created = Instance.new("Folder")
		created.Name = REMOTE_FOLDER_NAME
		created.Parent = ReplicatedStorage
		folder = created
	end
	local existing = folder:FindFirstChild(REQUEST_REMOTE_NAME)
	if existing ~= nil and existing:IsA("RemoteFunction") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end
	local remote = Instance.new("RemoteFunction")
	remote.Name = REQUEST_REMOTE_NAME
	remote.Parent = folder
	return remote
end

local function readRequest(payload: any): SweepRules.Request?
	if typeof(payload) ~= "table" then
		return nil
	end
	if typeof(payload.RequestId) ~= "number" or typeof(payload.AreaId) ~= "number" or typeof(payload.Stage) ~= "number" or typeof(payload.Count) ~= "number" then
		return nil
	end
	return {
		RequestId = payload.RequestId,
		AreaId = payload.AreaId,
		Stage = payload.Stage,
		Count = payload.Count,
	}
end

local function reject(reason: string, wallet: SweepRules.Wallet?, count: number): { [string]: any }
	return {
		Ok = false,
		Reason = reason,
		Quote = if wallet ~= nil then SweepRules.quote(wallet, count) else nil,
	}
end

local function applySweep(data: PlayerDataSchema.PlayerData, request: SweepRules.Request, now: number, dateStamp: number): { [string]: any }
	local existing = SweepContext.findReceipt(data, request.RequestId)
	if existing ~= nil then
		return {
			Ok = true,
			Duplicate = true,
			Result = existing,
		}
	end

	local wallet = SweepContext.wallet(data, request.AreaId, request.Stage, now, dateStamp)
	local decision = SweepRules.tryExecute(wallet, data.Account.SweepReceipts, request, PlayerDataSchema.MAX_SWEEP_RECEIPTS)
	if not decision.Ok or decision.Receipt == nil then
		return reject(decision.Reason, wallet, request.Count)
	end

	local receipt = decision.Receipt
	for _, rewardId in receipt.DailyRewardIds do
		if not RewardGrantUtil.canGrant(rewardId) then
			return reject("reward", wallet, request.Count)
		end
	end

	local goldBefore, orbBefore = RewardFlyLedger.capture(data)
	if not Orb.trySpend(data, receipt.OrbSpent, now) then
		error("[SweepService] 구슬 차감에 실패했습니다.")
	end
	if Orb.getFree(data) ~= decision.Wallet.FreeOrb or Orb.getPaid(data) ~= decision.Wallet.PaidOrb then
		error("[SweepService] 구슬 잔액이 계산과 다릅니다.")
	end
	if receipt.Gold > 0 and not RewardGrantUtil.AddItem(data, Constants.ItemId.Gold, receipt.Gold) then
		error("[SweepService] 골드 지급에 실패했습니다.")
	end
	if data.Items.Gold ~= decision.Wallet.Gold then
		error("[SweepService] 골드 잔액이 계산과 다릅니다.")
	end

	local gained = 0
	if receipt.PassXp > 0 then
		for _ = 1, receipt.Count do
			local _, added = PassProgress.addStageClearXp(data, now)
			gained += added
		end
	end
	if gained ~= receipt.PassXp then
		error("[SweepService] 패스 경험치가 계산과 다릅니다.")
	end

	DailyReward.prepareDate(data, dateStamp)
	for _, rewardId in receipt.DailyRewardIds do
		if not RewardRevealLedger.grantReward(data, rewardId, "Daily") then
			error("[SweepService] 일일 보상 지급에 실패했습니다.")
		end
		DailyReward.markClaimed(data, rewardId)
	end

	local used = if data.Account.SweepDate == dateStamp then data.Account.SweepCount else 0
	data.Account.SweepDate = dateStamp
	data.Account.SweepCount = used + receipt.Count
	if data.Account.SweepCount ~= receipt.Limit - receipt.Remaining then
		error("[SweepService] 소탕 횟수가 계산과 다릅니다.")
	end

	local bonus: { PlayerDataSchema.SweepBonus } = {}
	for _, rewardId in StageFirstClearReward.grant(data, request.AreaId, request.Stage) do
		table.insert(bonus, { Id = rewardId, Kind = "Clear" })
	end
	for _, rewardId in AreaReward.grantEligibleRewards(data, request.AreaId) do
		table.insert(bonus, { Id = rewardId, Kind = "Star" })
	end
	local stageEntry = AreaStageData.getStage(request.AreaId, request.Stage)
	if stageEntry ~= nil and TitleProgress.shouldGrantForClear(data, request.AreaId, request.Stage, stageEntry.Id) then
		for _, line in TitleProgress.grantForClearedStage(data, stageEntry.Id) do
			if line.RewardId > 0 then
				table.insert(bonus, { Id = line.RewardId, Kind = "Title" })
			end
		end
	end
	receipt.Bonus = bonus
	data.Account.SweepReceipts = decision.Receipts
	RewardFlyLedger.commit(data, `sweep:{receipt.RequestId}`, receipt.PassXp, goldBefore, orbBefore)
	return {
		Ok = true,
		Duplicate = false,
		Result = receipt,
	}
end

local function finish(player: Player, response: { [string]: any }): { [string]: any }
	if response.Ok ~= true or typeof(response.Result) ~= "table" then
		return response
	end
	local saved = PlayerDataService.saveNowAwait(player)
	if not saved then
		return {
			Ok = false,
			Reason = "save",
			Result = response.Result,
		}
	end
	return response
end

local function handle(player: Player, payload: any): { [string]: any }
	local request = readRequest(payload)
	if request == nil then
		return { Ok = false, Reason = "request" }
	end
	if PlayerDataService.get(player) == nil then
		return { Ok = false, Reason = "loading" }
	end
	OperationConfigService.awaitSettled()
	local blocked = OperationConfigService.spendBlock(player, "Sweep")
	if blocked ~= nil then
		OperationConfigService.notify(player, blocked)
		return { Ok = false, Reason = "operation" }
	end

	local now = TimeUtil.getCurrentUnixTime()
	local dateStamp = TimeUtil.dateStampFromUnix(now)
	local response: { [string]: any } = { Ok = false, Reason = "failed" }
	local updatedOk, updatedOrErr = pcall(function()
		return PlayerDataService.update(player, function(data)
			if OperationConfigService.spendBlock(player, "Sweep") ~= nil then
				response = { Ok = false, Reason = "operation" }
				return
			end
			response = applySweep(data, request, now, dateStamp)
		end)
	end)
	if not updatedOk then
		warn(`[SweepService] {player.Name} 소탕을 반영하지 않았습니다: {updatedOrErr}`)
		return { Ok = false, Reason = "failed" }
	end
	if updatedOrErr == nil then
		return { Ok = false, Reason = "loading" }
	end
	return finish(player, response)
end

function SweepService.init()
	if initialized then
		return
	end
	initialized = true

	local remote = ensureRemote()
	remote.OnServerInvoke = function(player: Player, payload: any)
		return withLock(player, function()
			return handle(player, payload)
		end)
	end

	Players.PlayerRemoving:Connect(function(player)
		busy[player] = nil
		waiters[player] = nil
	end)
end

return SweepService
