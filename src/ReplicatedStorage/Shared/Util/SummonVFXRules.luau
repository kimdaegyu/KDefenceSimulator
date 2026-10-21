--!strict
--[[
	소환 링의 크기, 수명, 품질 예산, 생략 규칙.
	반지름은 UnitModelData.Scale * 1.5 입니다. 외경은 그 두 배입니다.
]]

local SummonVFXRules = {}

SummonVFXRules.Lifetime = 0.55
SummonVFXRules.AppearEnd = 0.10
SummonVFXRules.HoldEnd = 0.30
SummonVFXRules.HoldTransparency = 0.2
SummonVFXRules.MaxAge = 3
SummonVFXRules.CullDistance = 400
SummonVFXRules.SeenTtl = 2
SummonVFXRules.SeenCap = 128
SummonVFXRules.PoolCap = 16
SummonVFXRules.SegmentCount = 12
SummonVFXRules.ThicknessRatio = 0.02
SummonVFXRules.VerticalThickness = 0.04
SummonVFXRules.Lift = 0.045
SummonVFXRules.ParticleHeightRatio = 0.18
SummonVFXRules.ParticleLifetime = 0.22
SummonVFXRules.SpinRadiansPerSecond = math.rad(80)
SummonVFXRules.DecorativeFactor = 0.5

local KNOWN = {
	None = true,
	Fire = true,
	Water = true,
	Lightning = true,
	Nature = true,
	Earth = true,
	Light = true,
	Dark = true,
}

export type QualityName = "Low" | "Medium" | "High"

export type Candidate = {
	Id: number,
	Generation: number,
	ServerTime: number,
	Scale: number,
	Distance: number,
	InFront: boolean,
}

export type Context = {
	Now: number,
	Generation: number?,
	ClosedGeneration: number?,
	Seen: { [number]: number },
	CullDistance: number,
}

export type Segment = {
	Angle: number,
	CenterRadius: number,
	Length: number,
	Radial: number,
	Vertical: number,
}

local function activeCap(quality: QualityName): number
	if quality == "Low" then
		return 8
	elseif quality == "Medium" then
		return 12
	end
	return 16
end

local function particleCap(quality: QualityName): number
	if quality == "Low" then
		return 0
	elseif quality == "Medium" then
		return 4
	end
	return 6
end

local function applyReduced(count: number, reduced: boolean): number
	if count <= 0 then
		return 0
	end
	if not reduced then
		return count
	end
	return math.max(0, math.floor(count * SummonVFXRules.DecorativeFactor))
end

function SummonVFXRules.diameter(scale: number): number?
	if scale ~= scale or scale <= 0 or scale == math.huge then
		return nil
	end
	return scale * 1.5 * 2
end

function SummonVFXRules.resolveElement(element: string?): string
	if element ~= nil and KNOWN[element] == true then
		return element
	end
	return "None"
end

function SummonVFXRules.budget(quality: QualityName, reduced: boolean): (number, number)
	return applyReduced(activeCap(quality), reduced), applyReduced(particleCap(quality), reduced)
end

function SummonVFXRules.spinEnabled(quality: QualityName, reduced: boolean): boolean
	return quality ~= "Low" and not reduced
end

function SummonVFXRules.transparency(elapsed: number): number
	local appear = SummonVFXRules.AppearEnd
	local hold = SummonVFXRules.HoldEnd
	local life = SummonVFXRules.Lifetime
	local visible = SummonVFXRules.HoldTransparency
	if elapsed <= 0 then
		return 1
	end
	if elapsed < appear then
		return 1 - (elapsed / appear) * (1 - visible)
	end
	if elapsed <= hold then
		return visible
	end
	if elapsed >= life then
		return 1
	end
	local alpha = (elapsed - hold) / (life - hold)
	return visible + (1 - visible) * alpha
end

function SummonVFXRules.yaw(elapsed: number, enabled: boolean): number
	if not enabled then
		return 0
	end
	local spinTime = math.clamp(elapsed, SummonVFXRules.AppearEnd, SummonVFXRules.HoldEnd) - SummonVFXRules.AppearEnd
	return spinTime * SummonVFXRules.SpinRadiansPerSecond
end

function SummonVFXRules.particleSpeed(diameter: number): number
	return diameter * SummonVFXRules.ParticleHeightRatio / SummonVFXRules.ParticleLifetime
end

function SummonVFXRules.segment(diameter: number, index: number): Segment
	local radius = diameter / 2
	local count = SummonVFXRules.SegmentCount
	local halfAngle = math.pi / count
	local thickness = diameter * SummonVFXRules.ThicknessRatio
	local outerMid = radius * math.cos(halfAngle)
	return {
		Angle = (index - 1) * (math.pi * 2 / count),
		CenterRadius = outerMid - thickness / 2,
		Length = radius * math.sin(halfAngle) * 2,
		Radial = thickness,
		Vertical = SummonVFXRules.VerticalThickness,
	}
end

function SummonVFXRules.outerCornerRadius(diameter: number): number
	local segment = SummonVFXRules.segment(diameter, 1)
	local outerMid = segment.CenterRadius + segment.Radial / 2
	local halfLength = segment.Length / 2
	return math.sqrt(outerMid * outerMid + halfLength * halfLength)
end

function SummonVFXRules.isStale(now: number, serverTime: number): boolean
	return now - serverTime > SummonVFXRules.MaxAge
end

function SummonVFXRules.remember(seen: { [number]: number }, id: number, now: number)
	seen[id] = now + SummonVFXRules.SeenTtl
	for seenId, untilTime in seen do
		if untilTime <= now then
			seen[seenId] = nil
		end
	end
	local ordered: { { Id: number, Until: number } } = {}
	for seenId, untilTime in seen do
		table.insert(ordered, { Id = seenId, Until = untilTime })
	end
	table.sort(ordered, function(a, b)
		return a.Until < b.Until
	end)
	while #ordered > SummonVFXRules.SeenCap do
		seen[ordered[1].Id] = nil
		table.remove(ordered, 1)
	end
end

local function hardReject(candidate: Candidate, ctx: Context): boolean
	if SummonVFXRules.diameter(candidate.Scale) == nil then
		return true
	end
	-- 끝난 전투의 소환만 버립니다. 속성 복제가 한 박자 늦어도 이번 소환은 재생합니다.
	if ctx.ClosedGeneration ~= nil and candidate.Generation <= ctx.ClosedGeneration then
		return true
	end
	if SummonVFXRules.isStale(ctx.Now, candidate.ServerTime) then
		return true
	end
	local seenUntil = ctx.Seen[candidate.Id]
	if seenUntil ~= nil and ctx.Now < seenUntil then
		return true
	end
	return false
end

-- 가까운 후보부터 남은 슬롯만큼만 재생합니다. 생략분은 다시 쌓지 않도록 기록합니다.
function SummonVFXRules.select(candidates: { Candidate }, ctx: Context, slots: number): ({ Candidate }, number)
	local eligible: { Candidate } = {}
	local omitted = 0
	local used: { [number]: boolean } = {}
	for _, candidate in candidates do
		if used[candidate.Id] == true or hardReject(candidate, ctx) then
			omitted += 1
		elseif candidate.Distance > ctx.CullDistance then
			omitted += 1
			used[candidate.Id] = true
			SummonVFXRules.remember(ctx.Seen, candidate.Id, ctx.Now)
		else
			used[candidate.Id] = true
			table.insert(eligible, candidate)
		end
	end
	table.sort(eligible, function(a, b)
		if a.Distance == b.Distance then
			return a.Id < b.Id
		end
		return a.Distance < b.Distance
	end)
	local play: { Candidate } = {}
	local room = math.max(0, slots)
	for _, candidate in eligible do
		SummonVFXRules.remember(ctx.Seen, candidate.Id, ctx.Now)
		if #play < room then
			table.insert(play, candidate)
		else
			omitted += 1
		end
	end
	return play, omitted
end

return SummonVFXRules
