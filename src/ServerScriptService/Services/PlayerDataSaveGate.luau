--!strict
--[[
	PlayerDataSaveGate
	역할: 진행 중인 저장과 새로 쌓인 변경을 한 번의 후속 저장으로 합칩니다.
	      DataStore 를 부르지 않습니다. 쓰기가 실패하면 자동으로 다시 시도하지 않습니다.
]]

local MAX_CHAIN = 3

export type Gate = {
	Saving: boolean,
	Pending: boolean,
	Blocked: boolean,
	Chain: number,
	Completed: number,
	Deferred: boolean,
}

local PlayerDataSaveGate = {}

function PlayerDataSaveGate.maxChain(): number
	return MAX_CHAIN
end

function PlayerDataSaveGate.new(): Gate
	return {
		Saving = false,
		Pending = false,
		Blocked = false,
		Chain = 0,
		Completed = 0,
		Deferred = false,
	}
end

function PlayerDataSaveGate.note(gate: Gate)
	if gate.Saving then
		gate.Pending = true
	end
end

function PlayerDataSaveGate.block(gate: Gate)
	gate.Blocked = true
end

function PlayerDataSaveGate.begin(gate: Gate): "own" | "merge" | "closed"
	if gate.Blocked then
		return "closed"
	end
	if gate.Saving then
		gate.Pending = true
		return "merge"
	end
	gate.Saving = true
	gate.Chain = 0
	gate.Pending = false
	return "own"
end

function PlayerDataSaveGate.afterWrite(gate: Gate, success: boolean): "again" | "done" | "defer" | "fail"
	if not success then
		gate.Saving = false
		gate.Chain = 0
		gate.Pending = false
		return "fail"
	end
	if gate.Pending then
		gate.Pending = false
		gate.Chain += 1
		if gate.Chain >= MAX_CHAIN then
			gate.Saving = false
			gate.Chain = 0
			gate.Pending = true
			return "defer"
		end
		return "again"
	end
	gate.Saving = false
	gate.Chain = 0
	gate.Completed += 1
	return "done"
end

function PlayerDataSaveGate.armDeferred(gate: Gate): boolean
	if gate.Blocked or not gate.Pending or gate.Deferred or gate.Saving then
		return false
	end
	gate.Deferred = true
	gate.Pending = false
	return true
end

function PlayerDataSaveGate.clearDeferred(gate: Gate)
	gate.Deferred = false
end

export type SaveStatus = "Saved" | "Failed" | "Pending"

-- 성공한 UpdateAsync가 시작 시점의 캐시를 포함합니다. 그 뒤 개정은 이 쓰기에 없을 수 있습니다.
function PlayerDataSaveGate.committedFloor(committed: number, revisionAtStart: number, success: boolean): number
	if not success then
		return committed
	end
	return math.max(committed, revisionAtStart)
end

-- true 는 Saved 뿐입니다. 요청 시점과 그 뒤 캐시가 모두 커밋돼야 합니다.
function PlayerDataSaveGate.waitStatus(
	committed: number,
	target: number,
	current: number,
	saving: boolean,
	deferred: boolean,
	pending: boolean,
	timedOut: boolean,
	left: boolean
): SaveStatus
	if committed >= target and committed >= current then
		return "Saved"
	end
	if left or timedOut then
		if saving or deferred or pending or left then
			return "Pending"
		end
		return "Failed"
	end
	if not saving and not deferred then
		return "Failed"
	end
	return "Pending"
end

return PlayerDataSaveGate
