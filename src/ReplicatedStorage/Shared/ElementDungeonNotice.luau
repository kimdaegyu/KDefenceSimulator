--!strict
--[[
	ElementDungeonNotice
	역할: 속성 던전 입장창의 미수령 첫 클리어 안내와 남은 시간 표시를 계산합니다.
	      수령 여부와 다음 초기화 시각은 호출하는 쪽이 서버 상태에서 넘깁니다.
]]

export type GrantNotice =
	{ Kind: "AllClaimed" }
	| { Kind: "One", Stage: number, Only: number }
	| { Kind: "Range", Stage: number, From: number, To: number }
	| { Kind: "Count", Stage: number, Count: number }

export type ClockText = {
	Digits: string,
	Unit: "Days" | "Clock",
}

local DAY_SECONDS = 24 * 60 * 60

local ElementDungeonNotice = {}

local function isContiguous(stageIds: { number }): boolean
	if #stageIds <= 1 then
		return true
	end

	local present: { [number]: boolean } = {}
	for _, stageId in stageIds do
		present[stageId] = true
	end

	local first = stageIds[1]
	local last = stageIds[#stageIds]
	for stageId = first, last do
		if present[stageId] ~= true then
			return false
		end
	end
	return true
end

function ElementDungeonNotice.describeGrant(
	stageIds: { number },
	selectedStage: number,
	isClaimed: (stageId: number) -> boolean
): GrantNotice
	local pending: { number } = {}
	for _, stageId in stageIds do
		if stageId <= selectedStage and not isClaimed(stageId) then
			table.insert(pending, stageId)
		end
	end
	table.sort(pending)

	if #pending == 0 then
		return { Kind = "AllClaimed" }
	end
	if #pending == 1 then
		return {
			Kind = "One",
			Stage = selectedStage,
			Only = pending[1],
		}
	end
	if isContiguous(pending) then
		return {
			Kind = "Range",
			Stage = selectedStage,
			From = pending[1],
			To = pending[#pending],
		}
	end
	return {
		Kind = "Count",
		Stage = selectedStage,
		Count = #pending,
	}
end

-- 24시간 이상은 D:HH:MM, 그 미만은 HH:MM:SS. 음수는 0으로 맞춥니다.
function ElementDungeonNotice.formatRemaining(seconds: number): ClockText
	local remain = seconds
	if remain ~= remain or remain < 0 or remain == math.huge then
		remain = 0
	end
	remain = math.floor(remain)

	if remain >= DAY_SECONDS then
		local days = math.floor(remain / DAY_SECONDS)
		local hours = math.floor((remain % DAY_SECONDS) / 3600)
		local minutes = math.floor((remain % 3600) / 60)
		return {
			Digits = string.format("%d:%02d:%02d", days, hours, minutes),
			Unit = "Days",
		}
	end

	local hours = math.floor(remain / 3600)
	local minutes = math.floor((remain % 3600) / 60)
	local secs = remain % 60
	return {
		Digits = string.format("%02d:%02d:%02d", hours, minutes, secs),
		Unit = "Clock",
	}
end

return ElementDungeonNotice
