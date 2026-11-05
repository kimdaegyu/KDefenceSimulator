--!strict
--[[
	RaidSoundPolicy
	역할: Raid 전투음 상한, SoundKey 간격, 볼륨 배율, 우선순위, 명중 중복, 덕킹 시각.
	      숫자는 이 모듈에만 둡니다. Roblox 인스턴스는 만들지 않습니다.
]]

export type ClaimStore = {
	Expiry: { [string]: number },
	Order: { string },
}

export type LinkStore = {
	Stamps: { [string]: number },
}

export type DuckState = {
	Serial: number,
	Phase: "Idle" | "Attack" | "Hold" | "Release",
	Bed: number,
	AttackEndsAt: number,
	HoldUntil: number,
	ReleaseEndsAt: number,
}

export type DuckStep = {
	Kind: "Attack" | "Extend" | "Release",
	Target: number,
	Duration: number,
	ReleaseAfter: number,
	State: DuckState,
}

export type HitPoint = {
	Token: string,
	X: number,
	Y: number,
	Z: number,
	Dangerous: boolean,
	DamageKind: string?,
}

export type HitGroup = {
	Token: string,
	Count: number,
	X: number,
	Y: number,
	Z: number,
	Dangerous: boolean,
}

local RaidSoundPolicy = {}

-- Raid 전투 믹스. 일반 모드에는 적용하지 않습니다.
RaidSoundPolicy.CombatVoiceCap = 8
RaidSoundPolicy.MinSoundKeyInterval = 0.15
RaidSoundPolicy.CombatVolumeScale = 0.65
RaidSoundPolicy.DuckScale = 0.5
RaidSoundPolicy.DuckAttack = 0.08
RaidSoundPolicy.DuckHold = 0.4
RaidSoundPolicy.DuckRelease = 0.25
RaidSoundPolicy.PriorityDanger = 80
RaidSoundPolicy.PrioritySkill = 50
RaidSoundPolicy.PriorityHit = 20
RaidSoundPolicy.DedupSeconds = 2
RaidSoundPolicy.DedupCap = 128
RaidSoundPolicy.HitLinkSeconds = 0.75

function RaidSoundPolicy.intervalSeconds(sheetCooldown: number, raidCombatLimited: boolean): number
	if raidCombatLimited then
		return math.max(sheetCooldown, RaidSoundPolicy.MinSoundKeyInterval)
	end
	return sheetCooldown
end

function RaidSoundPolicy.intervalOpen(previous: number, now: number, seconds: number): boolean
	if seconds <= 0 then
		return true
	end
	return now - previous >= seconds
end

-- 사용자 음량과 Raid 배율은 그룹에 한 번만 곱합니다.
function RaidSoundPolicy.combatGroupVolume(sfxVolume: number, userSfx: number, raidActive: boolean): number
	local scale = if raidActive then RaidSoundPolicy.CombatVolumeScale else 1
	return sfxVolume * userSfx * scale
end

function RaidSoundPolicy.usesCombatCap(category: string, raidActive: boolean): boolean
	return raidActive and category == "Combat"
end

function RaidSoundPolicy.usesSharedKeyInterval(category: string, role: string, raidActive: boolean): boolean
	return raidActive and category == "Combat" and role ~= "Danger"
end

-- 보스 등급의 광역 타격만 위험 알림입니다. 보스의 모든 공격음은 포함하지 않습니다.
function RaidSoundPolicy.bossDanger(isBoss: boolean, areaDamageRange: number, areaStrike: boolean): boolean
	return isBoss and areaStrike and areaDamageRange > 0
end

function RaidSoundPolicy.areaStrike(damageType: string?, moveType: string?): boolean
	return damageType == "Multi" or damageType == "TargetMulti" or moveType == "Collision"
end

function RaidSoundPolicy.roleFor(soundKey: string, damageType: string?, moveType: string?, dangerous: boolean): string
	if dangerous then
		return "Danger"
	end
	if soundKey == "TowerDanger" then
		return "Alert"
	end

	local area = RaidSoundPolicy.areaStrike(damageType, moveType)
	if soundKey == "UnitAttackMelee" or soundKey == "UnitAttackRanged" then
		return if area then "Skill" else "Attack"
	end
	if soundKey == "UnitSummon" or soundKey == "UnitDeath" or soundKey == "UnitHit" or string.sub(soundKey, 1, 6) == "Impact" then
		return if area then "Skill" else "Hit"
	end
	return "Default"
end

function RaidSoundPolicy.admitPriority(sheetPriority: number, role: string, raidActive: boolean): number
	if not raidActive then
		return sheetPriority
	end
	if role == "Danger" then
		return math.max(sheetPriority, RaidSoundPolicy.PriorityDanger)
	end
	if role == "Skill" then
		return math.max(sheetPriority, RaidSoundPolicy.PrioritySkill)
	end
	if role == "Hit" then
		if sheetPriority >= RaidSoundPolicy.PrioritySkill then
			return sheetPriority
		end
		return math.min(sheetPriority, RaidSoundPolicy.PriorityHit)
	end
	return sheetPriority
end

function RaidSoundPolicy.shouldDuck(role: string): boolean
	return role == "Danger" or role == "Alert"
end

-- onScreen 이 nil 이면 카메라가 없는 초기화입니다. 생략하지 않습니다.
function RaidSoundPolicy.cullOffScreen(role: string, sheetPriority: number, onScreen: boolean?): boolean
	if onScreen == nil or onScreen == true then
		return false
	end
	if role == "Danger" or role == "Alert" or role == "Skill" then
		return false
	end
	if sheetPriority >= RaidSoundPolicy.PrioritySkill then
		return false
	end
	if role == "Attack" or role == "Hit" then
		return true
	end
	return false
end

function RaidSoundPolicy.createClaims(): ClaimStore
	return {
		Expiry = {},
		Order = {},
	}
end

function RaidSoundPolicy.clearClaims(store: ClaimStore)
	table.clear(store.Expiry)
	table.clear(store.Order)
end

local function compactClaims(store: ClaimStore, now: number)
	local kept = {}
	local seen: { [string]: boolean } = {}
	for index = #store.Order, 1, -1 do
		local key = store.Order[index]
		local expiry = store.Expiry[key]
		if expiry ~= nil and now < expiry and seen[key] ~= true then
			seen[key] = true
			table.insert(kept, 1, key)
			if #kept >= RaidSoundPolicy.DedupCap then
				break
			end
		end
	end

	local nextExpiry: { [string]: number } = {}
	for _, key in kept do
		nextExpiry[key] = store.Expiry[key]
	end
	store.Expiry = nextExpiry
	store.Order = kept
end

function RaidSoundPolicy.claimOpen(store: ClaimStore, key: string, now: number): boolean
	local expiry = store.Expiry[key]
	return expiry == nil or now >= expiry
end

-- true 면 이번 호출이 그 공격의 대표 재생입니다.
function RaidSoundPolicy.claim(store: ClaimStore, key: string, now: number): boolean
	if not RaidSoundPolicy.claimOpen(store, key, now) then
		return false
	end

	store.Expiry[key] = now + RaidSoundPolicy.DedupSeconds
	table.insert(store.Order, key)
	if #store.Order > RaidSoundPolicy.DedupCap then
		compactClaims(store, now)
	end
	return true
end

function RaidSoundPolicy.createLinks(): LinkStore
	return {
		Stamps = {},
	}
end

function RaidSoundPolicy.clearLinks(store: LinkStore)
	table.clear(store.Stamps)
end

local function pruneLinks(store: LinkStore, now: number)
	local alive = 0
	for key, expiry in store.Stamps do
		if now >= expiry then
			store.Stamps[key] = nil
		else
			alive += 1
		end
	end
	if alive > RaidSoundPolicy.DedupCap then
		table.clear(store.Stamps)
	end
end

function RaidSoundPolicy.noteLink(store: LinkStore, key: string, now: number)
	pruneLinks(store, now)
	store.Stamps[key] = now + RaidSoundPolicy.HitLinkSeconds
end

function RaidSoundPolicy.takeLink(store: LinkStore, key: string, now: number): boolean
	local expiry = store.Stamps[key]
	if expiry == nil or now >= expiry then
		store.Stamps[key] = nil
		return false
	end
	store.Stamps[key] = nil
	return true
end

function RaidSoundPolicy.swingKey(attackerId: number, swing: number): string
	return `{attackerId}:{swing}`
end

function RaidSoundPolicy.projectileToken(token: string): boolean
	return string.sub(token, 1, 5) == "proj_"
end

function RaidSoundPolicy.centroid(points: { { number } }): { number }?
	local count = #points
	if count == 0 then
		return nil
	end

	local x, y, z = 0, 0, 0
	for _, point in points do
		x += point[1]
		y += point[2]
		z += point[3]
	end
	return { x / count, y / count, z / count }
end

-- 같은 SoundToken 은 대표 좌표 하나. FireBonus 와 빈 토큰은 소리가 없습니다.
function RaidSoundPolicy.groupHits(events: { HitPoint }): { HitGroup }
	local buckets: { [string]: HitGroup } = {}
	local points: { [string]: { { number } } } = {}
	local order: { string } = {}
	for _, event in events do
		if event.DamageKind == "FireBonus" or event.Token == "" then
			continue
		end
		local group = buckets[event.Token]
		if group == nil then
			group = {
				Token = event.Token,
				Count = 0,
				X = event.X,
				Y = event.Y,
				Z = event.Z,
				Dangerous = false,
			}
			buckets[event.Token] = group
			points[event.Token] = {}
			table.insert(order, event.Token)
		end
		group.Count += 1
		if event.Dangerous then
			group.Dangerous = true
		end
		table.insert(points[event.Token], { event.X, event.Y, event.Z })
	end

	local grouped = {}
	for _, token in order do
		local group = buckets[token]
		local center = RaidSoundPolicy.centroid(points[token])
		if group ~= nil and center ~= nil then
			group.X = center[1]
			group.Y = center[2]
			group.Z = center[3]
			table.insert(grouped, group)
		end
	end
	return grouped
end

function RaidSoundPolicy.createDuck(): DuckState
	return {
		Serial = 0,
		Phase = "Idle",
		Bed = 1,
		AttackEndsAt = 0,
		HoldUntil = 0,
		ReleaseEndsAt = 0,
	}
end

function RaidSoundPolicy.beginAlert(state: DuckState, now: number): DuckStep
	local serial = state.Serial + 1
	local scale = RaidSoundPolicy.DuckScale
	if state.Phase == "Attack" or state.Phase == "Hold" then
		local attackEnds = if state.Phase == "Attack" then math.max(state.AttackEndsAt, now) else now
		local holdUntil = attackEnds + RaidSoundPolicy.DuckHold
		return {
			Kind = "Extend",
			Target = scale,
			Duration = 0,
			ReleaseAfter = math.max(0, holdUntil - now),
			State = {
				Serial = serial,
				Phase = state.Phase,
				Bed = if state.Phase == "Hold" then scale else state.Bed,
				AttackEndsAt = attackEnds,
				HoldUntil = holdUntil,
				ReleaseEndsAt = 0,
			},
		}
	end

	local attackEnds = now + RaidSoundPolicy.DuckAttack
	return {
		Kind = "Attack",
		Target = scale,
		Duration = RaidSoundPolicy.DuckAttack,
		ReleaseAfter = RaidSoundPolicy.DuckAttack + RaidSoundPolicy.DuckHold,
		State = {
			Serial = serial,
			Phase = "Attack",
			Bed = state.Bed,
			AttackEndsAt = attackEnds,
			HoldUntil = attackEnds + RaidSoundPolicy.DuckHold,
			ReleaseEndsAt = 0,
		},
	}
end

function RaidSoundPolicy.beginRelease(state: DuckState, now: number): DuckStep
	return {
		Kind = "Release",
		Target = 1,
		Duration = RaidSoundPolicy.DuckRelease,
		ReleaseAfter = 0,
		State = {
			Serial = state.Serial,
			Phase = "Release",
			Bed = state.Bed,
			AttackEndsAt = state.AttackEndsAt,
			HoldUntil = state.HoldUntil,
			ReleaseEndsAt = now + RaidSoundPolicy.DuckRelease,
		},
	}
end

function RaidSoundPolicy.resetDuck(state: DuckState): DuckState
	return {
		Serial = state.Serial + 1,
		Phase = "Idle",
		Bed = 1,
		AttackEndsAt = 0,
		HoldUntil = 0,
		ReleaseEndsAt = 0,
	}
end

return RaidSoundPolicy
