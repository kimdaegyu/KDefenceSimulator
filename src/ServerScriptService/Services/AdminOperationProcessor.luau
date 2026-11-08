--!strict
--[[
	AdminOperationProcessor (Server, Lobby)
	역할: 본계정 세션을 가진 로비 유저의 대기 작업을 적용합니다.
	      게임 플레이스와 테스트 프로필에는 적용하지 않습니다.
	      적용 ID 가 이미 있으면 재화를 다시 바꾸지 않고 완료로 맞춥니다.
]]

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AdminOperationRules = require(Shared:WaitForChild("AdminOperationRules"))

local Services = script.Parent
local AdminOperationStore = require(Services:WaitForChild("AdminOperationStore"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local AdminOperationProcessor = {}

local catalogs: AdminOperationRules.Catalogs = { Items = {}, Units = {}, Stages = {} }
local onApplied: ((Player, { any }) -> ())? = nil

function AdminOperationProcessor.setCatalogs(nextCatalogs: AdminOperationRules.Catalogs)
	catalogs = nextCatalogs
end

function AdminOperationProcessor.onApplied(callback: (Player, { any }) -> ())
	onApplied = callback
end

local function settle(op: AdminOperationRules.Operation, status: string, patch: { [string]: any }?)
	AdminOperationStore.mutate(op.TargetUserId, op.Id, function(current)
		local token = if current.Status == "Processing" then current.LeaseToken else nil
		return AdminOperationRules.settle(current, status, os.time(), token, patch)
	end)
end

function AdminOperationProcessor.process(player: Player)
	if player.Parent == nil or not PlayerDataService.isLoaded(player) or PlayerDataService.isTestProfile(player) then
		return
	end
	if PlayerDataService.get(player) == nil then
		return
	end
	local ops = AdminOperationStore.actionable(player.UserId)
	local notices = {}
	for _, op in ops do
		local latest = PlayerDataService.get(player)
		if latest == nil then
			return
		end
		local action, claimed = AdminOperationRules.recover(op, AdminOperationRules.hasApplied(latest :: any, op.Id), os.time(), game.JobId, HttpService:GenerateGUID(false))
		if action == "Complete" then
			settle(op, "Complete", { NoticeState = "Pending" })
		elseif action == "Mutate" then
			local stored = AdminOperationStore.mutate(op.TargetUserId, op.Id, function(current)
				return AdminOperationRules.claim(current, os.time(), game.JobId, claimed.LeaseToken or "")
			end)
			if stored == nil or stored.LeaseToken ~= claimed.LeaseToken then
				continue
			end
			local detail = nil
			local applied = false
			local code = "Busy"
			local updated = PlayerDataService.update(player, function(draft)
				local ok, nextCode, nextDetail = AdminOperationRules.apply(draft :: any, stored, catalogs, os.time())
				applied = ok
				code = nextCode
				detail = nextDetail
			end)
			if updated == nil then
				settle(op, "Uncertain", { FailureCode = "NotLoaded", NoticeState = "Pending" })
				continue
			end
			if not applied and code ~= "AlreadyApplied" then
				settle(op, "Failed", { FailureCode = code, NoticeState = "NotApplicable" })
				continue
			end
			local saved = PlayerDataService.saveNowAwait(player)
			local latest = PlayerDataService.get(player)
			local hasId = latest ~= nil and AdminOperationRules.hasApplied(latest :: any, op.Id)
			if not saved or not hasId then
				settle(op, "Uncertain", { FailureCode = "SaveUnconfirmed", NoticeState = "Pending" })
				continue
			end
			settle(op, "Complete", {
				Before = if detail ~= nil then detail.Before else nil,
				After = if detail ~= nil then detail.After else nil,
				Converted = if detail ~= nil then detail.Converted == true else false,
				NoticeState = "Pending",
			})
			if detail ~= nil and code == "Applied" then
				table.insert(notices, {
					Id = op.Id,
					Kind = detail.NoticeKind,
					Direction = op.Direction,
					SubjectId = op.SubjectId,
					Amount = detail.NoticeAmount,
					PublicCode = op.PublicCode,
					Converted = detail.Converted == true,
				})
			end
		end
	end
	if onApplied ~= nil and #notices > 0 then
		onApplied(player, notices)
	end
end

return AdminOperationProcessor
