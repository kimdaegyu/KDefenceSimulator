--!strict
-- 타겟/슬롯 변경과 독립적인 실제 이동 감시. 복구는 타이머 초기화가 아닙니다.
local MovementProgress = {}
export type State = { X: number, Z: number, Elapsed: number, NextRecovery: number }

function MovementProgress.step(state: State?, x: number, z: number, dt: number, limit: number, distance: number): (State, boolean)
	local current = state or { X = x, Z = z, Elapsed = 0, NextRecovery = limit }
	local dx, dz = x - current.X, z - current.Z
	if dx * dx + dz * dz >= distance * distance then
		current.X, current.Z = x, z
		current.Elapsed, current.NextRecovery = 0, limit
	else
		current.Elapsed += dt
	end
	if current.Elapsed + 1e-6 >= current.NextRecovery then
		current.NextRecovery = current.Elapsed + limit
		return current, true
	end
	return current, false
end

return MovementProgress
