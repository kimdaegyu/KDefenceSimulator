--!strict
--[[
	SoundVoiceBudget
	역할: 사운드 행 선택 실패 시 공용 대체, voice 상한, cooldown, generation 토큰을
	      Roblox 인스턴스 없이 판정합니다.
]]

export type VoiceRef = {
	RowId: number,
	Priority: number,
	StartedAt: number,
}

export type PlayableRow = {
	Id: number,
	AssetId: string,
}

export type AdmitAction = "play" | "steal" | "drop"

export type AdmitResult = {
	Action: AdmitAction,
	VictimIndex: number?,
}

local SoundVoiceBudget = {}

function SoundVoiceBudget.allowCooldown(lastPlayClock: number, now: number, cooldown: number): boolean
	if cooldown <= 0 then
		return true
	end

	return now - lastPlayClock >= cooldown
end

function SoundVoiceBudget.isCurrentGeneration(current: number, captured: number): boolean
	return current == captured
end

-- preferred 가 실패 캐시에 있으면 같은 AssetId 가 아닌 공용 행으로 한 번만 대체합니다.
function SoundVoiceBudget.pickPlayable<T>(preferred: T?, common: T?, failedAssets: { [string]: boolean }): T?
	local preferredRow = preferred :: any
	local commonRow = common :: any
	if preferredRow ~= nil and preferredRow.AssetId ~= "" and failedAssets[preferredRow.AssetId] ~= true then
		return preferred
	end

	if commonRow == nil or commonRow.AssetId == "" then
		return nil
	end

	if preferredRow ~= nil and (commonRow.Id == preferredRow.Id or commonRow.AssetId == preferredRow.AssetId) then
		return nil
	end

	if failedAssets[commonRow.AssetId] == true then
		return nil
	end

	return common
end

local function lowerOrOlder(active: { VoiceRef }, currentIndex: number, candidateIndex: number): boolean
	local current = active[currentIndex]
	local candidate = active[candidateIndex]
	if candidate.Priority < current.Priority then
		return true
	end
	return candidate.Priority == current.Priority and candidate.StartedAt < current.StartedAt
end

function SoundVoiceBudget.admit(
	active: { VoiceRef },
	request: VoiceRef,
	maxActive: number,
	maxPerRow: number,
	priorityRowCap: boolean?
): AdmitResult
	local rowCount = 0
	local oldestRowIndex: number? = nil
	local rowVictimIndex: number? = nil
	for index, voice in active do
		if voice.RowId == request.RowId then
			rowCount += 1
			if oldestRowIndex == nil or voice.StartedAt < active[oldestRowIndex].StartedAt then
				oldestRowIndex = index
			end
			if priorityRowCap == true and voice.Priority <= request.Priority then
				if rowVictimIndex == nil or lowerOrOlder(active, rowVictimIndex, index) then
					rowVictimIndex = index
				end
			end
		end
	end

	if rowCount >= maxPerRow then
		if priorityRowCap == true then
			if rowVictimIndex == nil then
				return {
					Action = "drop",
				}
			end
			return {
				Action = "steal",
				VictimIndex = rowVictimIndex,
			}
		end
		return {
			Action = "steal",
			VictimIndex = oldestRowIndex,
		}
	end

	if #active < maxActive then
		return {
			Action = "play",
		}
	end

	local victimIndex: number? = nil
	for index, voice in active do
		if voice.Priority <= request.Priority then
			if victimIndex == nil then
				victimIndex = index
			else
				local victim = active[victimIndex]
				if voice.Priority < victim.Priority or (voice.Priority == victim.Priority and voice.StartedAt < victim.StartedAt) then
					victimIndex = index
				end
			end
		end
	end

	if victimIndex == nil then
		return {
			Action = "drop",
		}
	end

	return {
		Action = "steal",
		VictimIndex = victimIndex,
	}
end

return SoundVoiceBudget
