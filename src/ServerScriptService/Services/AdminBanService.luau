--!strict
--[[
	AdminBanService (Server)
	역할: Players:BanAsync / UnbanAsync 호출을 감쌉니다.
	      기간, 경험 전체 적용, 부계정 제외, 기기 차단 안 함은 서버가 고정합니다.
	      이 모듈의 테스트는 주입한 가짜 API 만 호출하며, 실제 유저를 제재하지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AdminOperationRules = require(Shared:WaitForChild("AdminOperationRules"))

local AdminBanService = {}

export type BanApi = {
	ban: (any) -> any,
	unban: (any) -> any,
	history: ((number) -> any)?,
}

local function liveApi(): BanApi
	return {
		ban = function(config)
			return Players:BanAsync(config)
		end,
		unban = function(config)
			return Players:UnbanAsync(config)
		end,
		history = function(userId)
			return Players:GetBanHistoryAsync(userId)
		end,
	}
end

function AdminBanService.execute(input: any, adminIds: { [number]: boolean }, operationId: string, api: BanApi?): { [string]: any }
	local plan, code = AdminOperationRules.normalizeBan(input, adminIds, operationId)
	if plan == nil then
		return { Ok = false, Code = code or "BadValue" }
	end
	local client = api or liveApi()
	local callOk, callResult = pcall(function()
		if input.Kind == "Unban" then
			return client.unban({
				UserIds = { plan.UserId },
				ApplyToUniverse = true,
			})
		end
		-- BanConfig 에는 기기 차단 필드가 없습니다. 테이블에 없는 값을 넣지 않으며, 기기 차단은 켜지 않습니다.
		return client.ban({
			UserIds = { plan.UserId },
			Duration = plan.Duration,
			DisplayReason = plan.DisplayReason,
			PrivateReason = plan.PrivateReason,
			ExcludeAltAccounts = true,
			ApplyToUniverse = true,
		})
	end)
	if not callOk then
		local historyOk = false
		local historyKnown = false
		if client.history ~= nil then
			historyOk, _ = pcall(function()
				return client.history(plan.UserId)
			end)
			historyKnown = historyOk
		end
		return {
			Ok = false,
			Code = "ApiFailed",
			Uncertain = true,
			HistoryKnown = historyKnown,
			Detail = tostring(callResult),
			Plan = {
				Duration = plan.Duration,
				ApplyToUniverse = plan.ApplyToUniverse,
				ExcludeAltAccounts = plan.ExcludeAltAccounts,
				ApplyDeviceBlock = false,
			},
		}
	end
	return {
		Ok = true,
		Code = "ApiOk",
		Uncertain = false,
		Result = callResult,
		Plan = {
			Duration = plan.Duration,
			ApplyToUniverse = true,
			ExcludeAltAccounts = true,
			ApplyDeviceBlock = false,
		},
	}
end

return AdminBanService
