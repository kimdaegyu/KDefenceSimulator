--!strict
--[[
	StatusEffectService
	역할: 투사체 적중 시 UnitData.StatusEffectId 를 적용합니다.
	      시각 ElementType 과 분리되어, 같은 Arrow Visual 에 다른 효과를 붙일 수 있습니다.
]]

local StatusEffectService = {}

export type AppliedEffect = {
	TargetId: number,
	StatusEffectId: string,
	AttackerId: number,
	AppliedAt: number,
}

local lastApplied: { AppliedEffect } = {}
local MAX_LOG = 32

function StatusEffectService.init()
	table.clear(lastApplied)
end

function StatusEffectService.apply(targetId: number, statusEffectId: string?, attackerId: number)
	if statusEffectId == nil then
		return
	end

	table.insert(lastApplied, {
		TargetId = targetId,
		StatusEffectId = statusEffectId,
		AttackerId = attackerId,
		AppliedAt = os.clock(),
	})
	while #lastApplied > MAX_LOG do
		table.remove(lastApplied, 1)
	end
end

function StatusEffectService.getLastApplied(): { AppliedEffect }
	return lastApplied
end

function StatusEffectService.clearLog()
	table.clear(lastApplied)
end

return StatusEffectService
