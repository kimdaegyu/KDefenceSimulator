--!strict
--[[
	PlaceTeleportUtil (Server)
	역할: Place 간 TeleportAsync 공통 재시도·오류 메시지 처리.
]]

local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")

local ATTEMPT_LIMIT = 3
local RETRY_DELAY_SECONDS = 1
local FLOOD_DELAY_SECONDS = 15

local PlaceTeleportUtil = {}

function PlaceTeleportUtil.getRetryDelaySeconds(): number
	return RETRY_DELAY_SECONDS
end

function PlaceTeleportUtil.getFloodDelaySeconds(): number
	return FLOOD_DELAY_SECONDS
end

function PlaceTeleportUtil.formatError(err: string?): string
	local message = err or "알 수 없는 오류"

	if RunService:IsStudio() and string.find(message, "response code is not 200", 1, true) then
		return `{message}\n`
			.. "Studio Test 모드에서는 Place 간 Teleport가 실패할 수 있습니다. "
			.. "Lobby·Game Place를 같은 Experience에 게시한 뒤 Roblox 앱에서 테스트해 주세요."
	end

	return message
end

function PlaceTeleportUtil.teleportAsync(
	placeId: number,
	players: { Player },
	teleportOptions: TeleportOptions?,
	attemptLimit: number?
): (boolean, string?)
	local lastErr: string? = nil
	local limit = if typeof(attemptLimit) == "number" then math.max(1, math.floor(attemptLimit)) else ATTEMPT_LIMIT

	for attempt = 1, limit do
		local ok, err = pcall(function()
			TeleportService:TeleportAsync(placeId, players, teleportOptions)
		end)
		if ok then
			return true, nil
		end

		lastErr = tostring(err)
		if attempt < limit then
			task.wait(RETRY_DELAY_SECONDS)
		end
	end

	return false, lastErr
end

return PlaceTeleportUtil
