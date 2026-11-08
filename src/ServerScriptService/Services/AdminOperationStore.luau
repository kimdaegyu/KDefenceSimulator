--!strict
--[[
	AdminOperationStore (Server)
	역할: 운영 작업을 유저별 DataStore 키에 저장합니다. 본계정 PlayerData 키와 다릅니다.
]]

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AdminOperationRules = require(Shared:WaitForChild("AdminOperationRules"))
local Constants = require(Shared:WaitForChild("Constants"))

local AdminOperationStore = {}

local queue = nil

local function getQueue()
	if queue ~= nil then
		return queue
	end
	local store = DataStoreService:GetDataStore(Constants.AdminData.OperationStoreName)
	queue = AdminOperationRules.newPersistent(function(key: string, transform: (any?) -> any)
		local ok, value = pcall(function()
			return store:UpdateAsync(key, function(old)
				return transform(old)
			end)
		end)
		if not ok then
			return false, nil
		end
		return true, value
	end, function()
		return os.time()
	end, function()
		return HttpService:GenerateGUID(false)
	end)
	return queue
end

function AdminOperationStore.begin(input: AdminOperationRules.RegisterInput, catalogs: AdminOperationRules.Catalogs)
	return getQueue().begin(input, catalogs)
end

function AdminOperationStore.mutate(targetUserId: number, id: string, transform: (AdminOperationRules.Operation) -> (AdminOperationRules.Operation, boolean, string))
	return getQueue().mutate(targetUserId, id, transform)
end

function AdminOperationStore.list(targetUserId: number, periodSeconds: number?, kind: string?, status: string?, page: number)
	return getQueue().list(targetUserId, periodSeconds, kind, status, page, os.time())
end

function AdminOperationStore.actionable(targetUserId: number)
	return getQueue().actionable(targetUserId, os.time())
end

return AdminOperationStore
