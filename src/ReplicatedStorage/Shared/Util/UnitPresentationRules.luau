--!strict
-- 소환 표시 묶음, 세대, 풀 상한, 프레임 예산을 엔진 없이 검사합니다.
local UnitPresentationRules = {}

export type StateItem = { Id: number, Name: string, Value: any, Clear: boolean? }
export type Removal = { Id: number, At: number }
export type Job = { Kind: string, NeedsClone: boolean, Id: number? }
export type FrameLimits = { Creates: number, Reuses: number }

UnitPresentationRules.DisplayAttributes = {
	InstanceId = true,
	UnitType = true,
	UnitState = true,
	UnitLevel = true,
	Health = true,
	MaxHealth = true,
	Damage = true,
	ElementType = true,
	FireRate = true,
	DamageReduction = true,
	MoveSpeed = true,
	IsLanded = true,
	MoveType = true,
	TeamType = true,
	OwnerUserId = true,
	IsBoss = true,
	IsRaidBoss = true,
	BossGrade = true,
	BossGaugeColor = true,
	AttackSwing = true,
	AttackSwingAt = true,
	AttackTargetId = true,
	AttackDuration = true,
	AuraTypes = true,
	DebuffVFX = true,
	ElementFireStacks = true,
	ElementDarkStacks = true,
	ElementWaterUntil = true,
	ElementNatureUntil = true,
	MotionId = true,
	MotionEpoch = true,
	HandRecoilSerial = true,
	Anim_Idle = true,
	Anim_Walk = true,
	Anim_Walk_Speed = true,
	Anim_Attack = true,
	Anim_AttackY = true,
	ProjectileID = true,
}

function UnitPresentationRules.pack(value: any): { Value: any?, Clear: boolean? }?
	if value == nil then
		return { Clear = true }
	end
	local kind = typeof(value)
	if kind ~= "number" and kind ~= "string" and kind ~= "boolean" and kind ~= "Vector3" and kind ~= "Color3" then
		return nil
	end
	if kind == "string" and #value > 2000 then
		return nil
	end
	return { Value = value }
end

function UnitPresentationRules.shouldFlush(count: number, firstAt: number, now: number, maxCount: number, maxWait: number): boolean
	if count <= 0 then
		return false
	end
	if count >= maxCount then
		return true
	end
	return now - firstAt >= maxWait
end

function UnitPresentationRules.generationAction(current: number, incoming: number): string
	if incoming < current then
		return "ignore"
	end
	if incoming == current then
		return "accept"
	end
	return "hold"
end

function UnitPresentationRules.upsertState(items: { StateItem }, item: StateItem, cap: number): ({ StateItem }, number)
	local kept: { StateItem } = {}
	local replaced = false
	for _, existing in items do
		if existing.Id == item.Id and existing.Name == item.Name then
			table.insert(kept, item)
			replaced = true
		else
			table.insert(kept, existing)
		end
	end
	if not replaced then
		table.insert(kept, item)
	end
	local dropped = 0
	while #kept > cap do
		table.remove(kept, 1)
		dropped += 1
	end
	return kept, dropped
end

function UnitPresentationRules.dropId(items: { StateItem }, id: number): { StateItem }
	local kept: { StateItem } = {}
	for _, existing in items do
		if existing.Id ~= id then
			table.insert(kept, existing)
		end
	end
	return kept
end

function UnitPresentationRules.rememberRemoval(entries: { Removal }, id: number, now: number, cap: number, ttl: number): { Removal }
	local kept: { Removal } = {}
	for _, entry in entries do
		if entry.Id ~= id and now - entry.At <= ttl then
			table.insert(kept, entry)
		end
	end
	table.insert(kept, { Id = id, At = now })
	while #kept > cap do
		table.remove(kept, 1)
	end
	return kept
end

function UnitPresentationRules.removalTime(entries: { Removal }, id: number, now: number, ttl: number): number?
	for _, entry in entries do
		if entry.Id == id and now - entry.At <= ttl then
			return entry.At
		end
	end
	return nil
end

function UnitPresentationRules.canStore(perType: number, total: number, perCap: number, totalCap: number): boolean
	return perType < perCap and total < totalCap
end

function UnitPresentationRules.planFrame(jobs: { Job }, limits: FrameLimits): ({ Job }, { Job })
	local take: { Job } = {}
	local rest = jobs
	local creates = 0
	local reuses = 0
	local function consume(match: (Job) -> boolean)
		local stay: { Job } = {}
		for _, job in rest do
			local allowed = match(job)
			if allowed and job.NeedsClone and creates < limits.Creates then
				table.insert(take, job)
				creates += 1
			elseif allowed and not job.NeedsClone and reuses < limits.Reuses then
				table.insert(take, job)
				reuses += 1
			else
				table.insert(stay, job)
			end
		end
		rest = stay
	end
	consume(function(job)
		return job.Kind == "Spawn" and not job.NeedsClone
	end)
	consume(function(job)
		return job.Kind == "Spawn" and job.NeedsClone
	end)
	consume(function(job)
		return job.Kind == "Warm"
	end)
	return take, rest
end

return UnitPresentationRules
