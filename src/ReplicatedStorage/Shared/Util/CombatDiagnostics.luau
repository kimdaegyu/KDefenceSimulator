--!strict
-- 서버/클라이언트 각 VM에서 독립적으로 수집합니다. 콘솔 출력과 매 프레임 전송은 없습니다.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("IngameConstants"))
local Config = Constants.CombatDiagnostics
local Presentation = Constants.UnitPresentation
local MotionConfig = Constants.UnitMotion
local Stats = require(script.Parent:WaitForChild("CombatDiagnosticStats"))
local Diagnostics = {}
Diagnostics.Enabled = Config.Enabled
local server = RunService:IsServer()
local initialized = false
local generation: any = nil
local active = false
local state = Stats.new()
local previous: { [string]: number } = {}
local tickCount, motionCount = 0, 0
local lastMotionTime: number? = nil
local latestServer: any = nil
local reportSerial = 0
local lastReport = 0
local finalUntil = 0
local remote: RemoteEvent? = nil
local resultLabel: TextLabel? = nil
local context: { [string]: number } = {}
local sentSequence, reordered = 0, 0
local correctionPeak = 0
local burstStart = 0
local burstCount = 0
local hitches: { any } = {}
local openHitch: any = nil
local hitchSerial = 0
local starvedSince: number? = nil
local sessionStarved, sessionMoving = 0, 0
local callbackMark: number? = nil
local sendSequence: { [string]: number } = {}
local sendAt: { [string]: number } = {}
local inbound: { [string]: number } = {}
local fold: (any?, any) -> any
local sealHitch: (number) -> ()
local LOG_TEXT_SIZE = 13
local LOG_PAD = 8
local KIND_LABEL = {
	Motion = "위치",
	Spawn = "소환",
	Despawn = "제거",
	State = "상태",
	Combat = "전투",
	Projectile = "투사체",
	Report = "진단보고",
	Remove = "위치제거",
	Clear = "표시초기화",
}

local function syncState(): boolean
	local match = ReplicatedStorage:FindFirstChild("MatchState")
	local current = if match ~= nil then match:GetAttribute("MatchGeneration") else nil
	if current ~= generation then
		generation = current
		state = Stats.new()
		table.clear(previous)
		tickCount, motionCount, reportSerial = 0, 0, 0
		lastMotionTime, latestServer = nil, nil
		finalUntil = 0
		context = {}
		sentSequence, reordered, correctionPeak = 0, 0, 0
		burstStart, burstCount = 0, 0
		hitches, openHitch, starvedSince = {}, nil, nil
		hitchSerial = 0
		sessionStarved, sessionMoving = 0, 0
		callbackMark = nil
		table.clear(sendSequence)
		table.clear(sendAt)
		table.clear(inbound)
	end
	local playing = match ~= nil and match:GetAttribute("MatchPhase") == "Playing"
		and match:GetAttribute("PresentationPaused") ~= true
	if playing ~= active then
		table.clear(previous)
		if active and not playing then
			starvedSince = nil
			local phase = if match ~= nil then match:GetAttribute("MatchPhase") else nil
			if phase == "Playing" then
				-- 일시정지로 길어진 예측은 끊김 사건으로 남기지 않습니다.
				openHitch = nil
			elseif openHitch ~= nil then
				-- 전투가 끝나 직후 구간을 더 모으지 못하면 그 사실을 남깁니다.
				openHitch.AfterMissing = "전투 종료로 직후 구간 없음"
				sealHitch(Workspace:GetServerTimeNow())
			end
		end
		if active then finalUntil = os.clock() + 3 end
	end
	active = playing
	return playing
end

-- 보관 한도를 넘긴 뒤 도착한 더 오래된 구간은 버립니다. 이미 복사해 둔 사건 직전 기록은 남습니다.
local function touchBucket(now: number): any?
	local length = Config.BucketSeconds
	if length <= 0 then
		return nil
	end
	local list = state.Buckets
	local start = math.floor(now / length) * length
	for index = #list, 1, -1 do
		local item = list[index]
		if item.Start == start then
			return item
		end
		if item.Start < start then
			break
		end
	end
	if #list > 0 and start < list[1].Start then
		return nil
	end
	local created = { Start = start, Max = {}, Count = {} }
	local placed = false
	for index, item in list do
		if start < item.Start then
			table.insert(list, index, created)
			placed = true
			break
		end
	end
	if not placed then
		table.insert(list, created)
	end
	while #list > Config.MaxBuckets do
		local removed = table.remove(list, 1)
		-- 열린 사건의 시작 구간은 링 버퍼에서 빠져도 사건 안에 남깁니다.
		if openHitch ~= nil and removed.Start + length > openHitch.Start then
			openHitch.During = fold(openHitch.During, removed)
		end
	end
	if list[1] ~= nil and created.Start < list[1].Start then
		return nil
	end
	return created
end

local function measure(key: string, value: number, threshold: number?, sample: any?)
	local now = Workspace:GetServerTimeNow()
	local previous = state.Max[key]
	Stats.record(state, key, value, now, threshold or Config.SpikeSeconds, Config.MaxEvents, context)
	if sample ~= nil and state.Max[key] == value and (previous == nil or value > previous) then
		sample.Time = now
		sample.Value = value
		state.Peak[key] = sample
	end
	local bucket = touchBucket(now)
	if bucket ~= nil then
		bucket.Max[key] = math.max(bucket.Max[key] or 0, value)
		local limit = threshold or Config.SpikeSeconds
		if limit ~= math.huge and value >= limit then
			bucket.Count[key .. "Hits"] = (bucket.Count[key .. "Hits"] or 0) + 1
		end
	end
end

local function bucketCount(key: string, amount: number)
	if amount == 0 then
		return
	end
	local bucket = touchBucket(Workspace:GetServerTimeNow())
	if bucket ~= nil then
		bucket.Count[key] = (bucket.Count[key] or 0) + amount
	end
end

local function snapshot(bucket: any): any?
	if bucket == nil then
		return nil
	end
	return { Start = bucket.Start, Max = table.clone(bucket.Max), Count = table.clone(bucket.Count) }
end

fold = function(into: any, bucket: any): any
	local merged = into or { Start = bucket.Start, Max = {}, Count = {} }
	for key, value in bucket.Max do
		merged.Max[key] = math.max(merged.Max[key] or 0, value)
	end
	for key, value in bucket.Count do
		merged.Count[key] = (merged.Count[key] or 0) + value
	end
	return merged
end

local function bucketsBetween(fromTime: number, toTime: number, source: { any }?): any?
	local list = source or state.Buckets
	local merged = nil
	local length = Config.BucketSeconds
	for _, bucket in list do
		if bucket.Start + length > fromTime and bucket.Start < toTime then
			merged = fold(merged, bucket)
		end
	end
	return merged
end

local function bucketBefore(time: number): any?
	local best = nil
	local length = Config.BucketSeconds
	for _, bucket in state.Buckets do
		if bucket.Start + length <= time and (best == nil or bucket.Start > best.Start) then
			best = bucket
		end
	end
	return snapshot(best)
end

local function rememberHitch(hitch: any)
	local last = hitches[#hitches]
	if last ~= nil and last.Reason == hitch.Reason and hitch.Start - (last.End or last.Start) <= Config.BucketSeconds then
		last.End = hitch.End
		last.Duration = last.End - last.Start
		last.PeakMoving = math.max(last.PeakMoving or 0, hitch.PeakMoving or 0)
		last.PeakStarved = math.max(last.PeakStarved or 0, hitch.PeakStarved or 0)
		if hitch.During ~= nil then
			last.During = if last.During ~= nil then fold(last.During, hitch.During) else hitch.During
		end
		if hitch.AfterMissing ~= nil then
			last.AfterMissing = hitch.AfterMissing
		end
		return
	end
	table.insert(hitches, hitch)
	while #hitches > Config.MaxHitchEvents do
		table.remove(hitches, 1)
	end
end

sealHitch = function(time: number)
	local hitch = openHitch
	if hitch == nil then
		return
	end
	openHitch = nil
	hitch.End = time
	hitch.Duration = math.max(0, time - hitch.Start)
	local live = bucketsBetween(hitch.Start, math.max(hitch.End, hitch.Start + 0.001))
	if live ~= nil then
		hitch.During = if hitch.During ~= nil then fold(hitch.During, live) else live
	end
	rememberHitch(hitch)
end

local function pointHitch(reason: string, startTime: number, endTime: number)
	hitchSerial += 1
	rememberHitch({
		Id = hitchSerial,
		Reason = reason,
		Start = startTime,
		End = endTime,
		Duration = math.max(0, endTime - startTime),
		PeakMoving = context.Moving or 0,
		PeakStarved = context.Starved or 0,
		Before = bucketBefore(startTime),
		During = bucketsBetween(startTime, math.max(endTime, startTime + 0.001)),
	})
end

-- 이동 수는 최근 수신 위치 차이로 추정한 값입니다. 서버의 실제 이동 수가 아닙니다.
local function notePrediction(moving: number, starved: number)
	local now = Workspace:GetServerTimeNow()
	if moving > sessionMoving then
		sessionMoving = moving
	end
	if starved > sessionStarved then
		sessionStarved = starved
	end
	if moving > 0 and starved > 0 then
		if starvedSince == nil then
			starvedSince = now
		end
		local hold = now - starvedSince >= Config.HitchPredictSeconds
		local burst = starved >= Config.HitchPredictUnits
		if hold or burst then
			local reason = if hold and burst then "PredictHold+PredictBurst" elseif hold then "PredictHold" else "PredictBurst"
			if openHitch == nil then
				hitchSerial += 1
				openHitch = {
					Id = hitchSerial,
					Reason = reason,
					Start = if hold then starvedSince else now,
					PeakMoving = moving,
					PeakStarved = starved,
					Before = bucketBefore(if hold then starvedSince else now),
				}
			else
				openHitch.PeakMoving = math.max(openHitch.PeakMoving, moving)
				openHitch.PeakStarved = math.max(openHitch.PeakStarved, starved)
				if hold and string.find(openHitch.Reason, "PredictHold", 1, true) == nil then
					openHitch.Reason ..= "+PredictHold"
					openHitch.Start = math.min(openHitch.Start, starvedSince)
				end
				if burst and string.find(openHitch.Reason, "PredictBurst", 1, true) == nil then
					openHitch.Reason ..= "+PredictBurst"
				end
			end
		end
	else
		starvedSince = nil
		if openHitch ~= nil then
			sealHitch(now)
		end
	end
end

function Diagnostics.packetSent(bytes: number?, entries: number?): any
	if not Config.Enabled or not syncState() then return nil end
	local now = Workspace:GetServerTimeNow()
	local gap = if context.LastSend then now - context.LastSend else 0
	context.LastSend = now
	sentSequence += 1
	-- bytes 는 buffer.len 입니다. 테이블 크기를 바이트로 세지 않습니다.
	if typeof(bytes) == "number" then
		bucketCount("MotionSends", 1)
		bucketCount("MotionEntries", entries or 0)
		bucketCount("MotionBytes", bytes)
		state.Count.MotionSends = (state.Count.MotionSends or 0) + 1
		state.Count.MotionEntries = (state.Count.MotionEntries or 0) + (entries or 0)
		state.Count.MotionByteSum = (state.Count.MotionByteSum or 0) + bytes
		state.Max.MotionBytes = math.max(state.Max.MotionBytes or 0, bytes)
		state.Max.MotionBatch = math.max(state.Max.MotionBatch or 0, entries or 0)
		if state.Count.MotionStarted == nil then
			state.Count.MotionStarted = now
		end
		state.Count.MotionSpan = now - state.Count.MotionStarted
	end
	return { Kind = "Motion", Generation = generation, Sequence = sentSequence, SentAt = now, SendGap = gap }
end

-- 콜백 첫 줄에서 호출합니다. 나이는 이 시각까지이며 해독 시간은 포함하지 않습니다.
function Diagnostics.markCallback()
	if not Config.Enabled then return end
	callbackMark = Workspace:GetServerTimeNow()
end

function Diagnostics.cancelCallback()
	callbackMark = nil
end

-- fresh만 지연 최대에 넣습니다. 오래된 세대와 중복·역순은 횟수만 올립니다.
local function acceptInbound(channel: string, stamp: any): (string, number)
	if stamp.Generation ~= generation then
		bucketCount("StaleGeneration", 1)
		state.Count.StaleGeneration = (state.Count.StaleGeneration or 0) + 1
		return "stale", 0
	end
	local sequence = stamp.Sequence
	if typeof(sequence) ~= "number" then
		return "fresh", 0
	end
	local last = inbound[channel] or 0
	if sequence <= last then
		bucketCount(channel .. "Reorder", 1)
		state.Count[channel .. "Reorder"] = (state.Count[channel .. "Reorder"] or 0) + 1
		return "reorder", 0
	end
	-- 순번 도약은 미도착 후보이며 확정 손실 수가 아닙니다. 첫 수신 이전은 세지 않습니다.
	local jump = if last == 0 then 0 else sequence - last - 1
	inbound[channel] = sequence
	if jump > 0 then
		bucketCount(channel .. "Jump", jump)
		state.Count[channel .. "Jump"] = (state.Count[channel .. "Jump"] or 0) + jump
	end
	return "fresh", jump
end

function Diagnostics.packetReceived(metadata: any)
	local callbackAt = callbackMark
	callbackMark = nil
	if not Config.Enabled or not syncState() or typeof(metadata) ~= "table" then return end
	local status, jump = acceptInbound("Motion", metadata)
	if status == "stale" then
		return
	end
	if status == "reorder" then
		reordered += 1
		context.SequenceJump = 0
		return
	end
	context.SequenceJump = jump
	bucketCount("MotionReceives", 1)
	context.SendGap = metadata.SendGap
	local ageAt = if typeof(callbackAt) == "number" then callbackAt else Workspace:GetServerTimeNow()
	context.ReceiveAt = ageAt
	if typeof(metadata.SentAt) == "number" then
		context.PacketAge = math.max(0, ageAt - metadata.SentAt)
		measure("PacketAge", context.PacketAge, Config.MotionGapSeconds, {
			Kind = "위치",
			Sequence = metadata.Sequence,
			Generation = metadata.Generation,
		})
	end
	if typeof(metadata.SendGap) == "number" then
		measure("ProducerGap", metadata.SendGap, Config.MotionGapSeconds)
	end
end

function Diagnostics.correction(distance: number, unitId: number)
	if not Config.Enabled or not active then return end
	state.Count.Corrections = (state.Count.Corrections or 0) + 1
	if distance > correctionPeak then correctionPeak = distance; context.CorrectionUnit = unitId end
end

function Diagnostics.noteMotionTick(ready: number, moving: number, stationary: number, suppressed: number)
	if not Config.Enabled or not syncState() then return end
	state.Count.RosterTotal = ready
	state.Count.RosterMoving = moving
	state.Count.RosterStationary = stationary
	state.Max.RosterTotal = math.max(state.Max.RosterTotal or 0, ready)
	state.Max.RosterMoving = math.max(state.Max.RosterMoving or 0, moving)
	if suppressed > 0 then
		state.Count.MotionSuppressed = (state.Count.MotionSuppressed or 0) + suppressed
		bucketCount("MotionSuppressed", suppressed)
	end
end

function Diagnostics.noteBufferShort(count: number)
	if not Config.Enabled or not syncState() or count <= 0 then return end
	state.Count.BufferShort = (state.Count.BufferShort or 0) + count
end

function Diagnostics.frame(moving: number, starved: number, total: number, seconds: number)
	if not Config.Enabled or not syncState() then return end
	context.Moving, context.Starved, context.Total = moving, starved, total
	measure("RenderWork", seconds)
	measure("MovingUnits", moving, math.huge)
	measure("StarvedUnits", starved, math.huge)
	notePrediction(moving, starved)
	if correctionPeak > 0 then
		measure("CorrectionStuds", correctionPeak, Config.CorrectionStuds)
		correctionPeak = 0
	end
end

function Diagnostics.receiveWork(seconds: number, bytes: number)
	if not Config.Enabled or not active then return end
	context.PacketBytes = bytes
	measure("ReceiveWork", seconds)
	bucketCount("MotionReceiveBytes", bytes)
	state.Count.MotionReceives = (state.Count.MotionReceives or 0) + 1
	state.Count.MotionReceiveByteSum = (state.Count.MotionReceiveByteSum or 0) + bytes
	state.Max.MotionReceiveBytes = math.max(state.Max.MotionReceiveBytes or 0, bytes)
end

function Diagnostics.noteSend(channel: string, items: number): any?
	if not Config.Enabled or not syncState() then return nil end
	local now = Workspace:GetServerTimeNow()
	local previous = sendAt[channel]
	local gap = if previous ~= nil then now - previous else 0
	sendAt[channel] = now
	local sequence = (sendSequence[channel] or 0) + 1
	sendSequence[channel] = sequence
	bucketCount(channel .. "Sends", 1)
	bucketCount(channel .. "Items", items)
	state.Count[channel .. "Sends"] = (state.Count[channel .. "Sends"] or 0) + 1
	state.Count[channel .. "Items"] = (state.Count[channel .. "Items"] or 0) + items
	return {
		Kind = channel,
		Generation = generation,
		Sequence = sequence,
		SentAt = now,
		SendGap = gap,
		Items = items,
	}
end

function Diagnostics.noteReceive(channel: string, sentAt: any, items: number, work: number, callbackAt: number?, applyDelay: number?)
	if not Config.Enabled or not syncState() then return end
	local stamp = if typeof(sentAt) == "table" then sentAt else nil
	local sentTime = if stamp ~= nil then stamp.SentAt elseif typeof(sentAt) == "number" then sentAt else nil
	local status = if stamp ~= nil then acceptInbound(channel, stamp) else "fresh"
	if status == "stale" then
		return
	end
	if status == "reorder" then
		measure(channel .. "Work", work)
		return
	end
	bucketCount(channel .. "Receives", 1)
	bucketCount(channel .. "ReceiveItems", items)
	measure(channel .. "Work", work)
	if typeof(sentTime) == "number" then
		local ageAt = if typeof(callbackAt) == "number" then callbackAt else Workspace:GetServerTimeNow()
		measure(channel .. "Age", math.max(0, ageAt - sentTime), Config.MotionGapSeconds, {
			Kind = KIND_LABEL[channel] or channel,
			Sequence = if stamp ~= nil then stamp.Sequence else nil,
			Generation = if stamp ~= nil then stamp.Generation else generation,
		})
	end
	if typeof(applyDelay) == "number" then
		measure(channel .. "Apply", applyDelay, 0.05)
	end
end

function Diagnostics.noteQueue(length: number, oldest: number)
	if not Config.Enabled or not syncState() then return end
	state.Max.SpawnQueue = math.max(state.Max.SpawnQueue or 0, length)
	measure("VisualWait", oldest, Config.HitchVisualWaitSeconds)
	if oldest >= Config.HitchVisualWaitSeconds then
		local now = Workspace:GetServerTimeNow()
		pointHitch("VisualWait", now - oldest, now)
	end
end

function Diagnostics.noteBuild(seconds: number)
	if not Config.Enabled or not syncState() then return end
	measure("VisualBuild", seconds, 0.05)
end

function Diagnostics.hitchCount(): number
	return #hitches + (if openHitch ~= nil then 1 else 0)
end

local function bumpSpawnBurst(): number
	local now = os.clock()
	if burstStart == 0 or now - burstStart >= 1 then
		burstStart = now
		burstCount = 0
	end
	burstCount += 1
	state.Max.SpawnBurst = math.max(state.Max.SpawnBurst or 0, burstCount)
	return burstCount
end

-- 자손 수와 부모 변경 시간은 복제 바이트·복제 완료 시각이 아닙니다.
function Diagnostics.noteSpawn(sample: { [string]: any })
	if not Config.Enabled or not syncState() then return end
	local burst = bumpSpawnBurst()
	context.SpawnBurst = burst
	context.Descendants = sample.Descendants
	context.SpawnQueue = sample.Queue
	state.Count.Spawns = (state.Count.Spawns or 0) + 1
	if sample.Kind == "Reuse" then
		state.Count.PoolReuse = (state.Count.PoolReuse or 0) + 1
	elseif sample.Kind == "Clone" or sample.Kind == "Build" then
		state.Count.PoolClone = (state.Count.PoolClone or 0) + 1
	end
	if sample.Replicated == true then
		state.Count.ReplicatedSpawn = (state.Count.ReplicatedSpawn or 0) + 1
	else
		state.Count.AuthoritySpawn = (state.Count.AuthoritySpawn or 0) + 1
	end
	if typeof(sample.Descendants) == "number" then
		state.Max.Descendants = math.max(state.Max.Descendants or 0, sample.Descendants)
		bucketCount("Descendants", sample.Descendants)
	end
	bucketCount("Spawns", 1)
	if sample.Kind == "Reuse" then
		bucketCount("PoolReuse", 1)
	elseif sample.Kind == "Clone" or sample.Kind == "Build" then
		bucketCount("PoolClone", 1)
	end
	if sample.Replicated == true then
		bucketCount("ReplicatedModels", 1)
	else
		bucketCount("AuthorityModels", 1)
	end
	if typeof(sample.Prepare) == "number" then
		measure("SpawnPrepare", sample.Prepare, 0.05)
	end
	if typeof(sample.Parent) == "number" then
		measure("SpawnParent", sample.Parent, 0.05)
	end
end

function Diagnostics.notePoolRefill()
	if not Config.Enabled or not syncState() then return end
	state.Count.PoolRefill = (state.Count.PoolRefill or 0) + 1
	bucketCount("PoolRefill", 1)
end

function Diagnostics.noteVisual(sample: { [string]: any })
	if not Config.Enabled or not syncState() then return end
	context.SpawnQueue = sample.Queue
	context.SpawnBurst = burstCount
	if typeof(sample.Queue) == "number" then
		state.Max.SpawnQueue = math.max(state.Max.SpawnQueue or 0, sample.Queue)
	end
	if sample.Reused == true then
		state.Count.VisualReuse = (state.Count.VisualReuse or 0) + 1
	elseif sample.Created == true then
		state.Count.VisualCreate = (state.Count.VisualCreate or 0) + 1
	end
	if typeof(sample.Ready) == "number" then
		measure("VisualReady", sample.Ready, 0.05)
	end
	if typeof(sample.NoticeAge) == "number" then
		measure("SpawnNoticeAge", sample.NoticeAge, Config.MotionGapSeconds, {
			Kind = "소환",
			Sequence = sample.Sequence,
			Generation = sample.Generation,
		})
		if sample.NoticeAge >= Config.HitchNoticeSeconds then
			local now = Workspace:GetServerTimeNow()
			pointHitch("SpawnNotice", now - sample.NoticeAge, now)
		end
	end
	if sample.Reused == true then
		bucketCount("VisualReuse", 1)
	elseif sample.Created == true then
		bucketCount("VisualCreate", 1)
	end
end

local function interval(key: string, now: number, threshold: number?)
	local last = previous[key]
	previous[key] = now
	if last ~= nil then measure(key, now - last, threshold) end
end

function Diagnostics.beginTick(): number?
	if not Config.Enabled or not syncState() then return nil end
	local now = os.clock()
	interval("TickGap", now)
	return now
end

function Diagnostics.endTick(started: number?)
	if started == nil then return end
	tickCount += 1
	measure("TickWork", os.clock() - started)
end

-- 같은 송신 틱의 여러 배치는 한 번으로 집계합니다.
function Diagnostics.motion(time: number)
	if not Config.Enabled or not syncState() then return end
	if lastMotionTime ~= nil and time <= lastMotionTime then return end
	lastMotionTime = time
	motionCount += 1
	interval("MotionGap", os.clock(), Config.MotionGapSeconds)
	if not server then
		measure("MotionAge", math.max(0, Workspace:GetServerTimeNow() - time), Config.MotionGapSeconds, { Kind = "위치나이" })
	end
end

local function ms(value: number?): string
	return if value == nil then "미수집" else string.format("%.0fms", value * 1000)
end

local function histogramText(stats: any, key: string): string
	if stats == nil or stats.Histogram == nil then
		return "미수집"
	end
	return Stats.formatHistogram(stats.Histogram[key])
end

local function windowText(stats: any): string
	if stats == nil or stats.Windows == nil then
		return ""
	end
	local parts = {}
	local first = math.max(1, #stats.Windows - 3)
	for index = first, #stats.Windows do
		local window = stats.Windows[index]
		local motion = if window.Count then window.Count.MotionGap or 0 else 0
		local frame = if window.Count then window.Count.FrameGap or 0 else 0
		local packet = if window.Count then window.Count.PacketAge or 0 else 0
		if motion + frame + packet > 0 then
			table.insert(parts, string.format("%.0f:위치%d/화면%d/전달%d", window.Start, motion, frame, packet))
		end
	end
	return table.concat(parts, " ")
end

local function bytes(value: number?): string
	return if value == nil then "미수집" else string.format("%dB", value)
end

local function countText(bucket: any?, key: string): string
	if bucket == nil then
		return "미수집"
	end
	return tostring(if bucket.Count ~= nil then bucket.Count[key] or 0 else 0)
end

local function byteCount(bucket: any, key: string): string
	if bucket.Count == nil or bucket.Count[key] == nil then
		return "미수집"
	end
	return bytes(bucket.Count[key])
end

-- 버퍼 바이트와 수신 버퍼를 더하지 않습니다. 자손 수는 바이트가 아닙니다.
local function rangeLine(title: string, bucket: any?): string
	if bucket == nil then
		return title .. "미수집"
	end
	local moving = if bucket.Max.MovingUnits == nil then "미수집" else string.format("%.0f", bucket.Max.MovingUnits)
	local starved = if bucket.Max.StarvedUnits == nil then "미수집" else string.format("%.0f", bucket.Max.StarvedUnits)
	local lines = {
		string.format(
			"%s틱 %s 계산 %s 프레임 %s 보간 %s 수신처리 %s",
			title,
			ms(bucket.Max.TickGap),
			ms(bucket.Max.TickWork),
			ms(bucket.Max.FrameGap),
			ms(bucket.Max.RenderWork),
			ms(bucket.Max.ReceiveWork)
		),
		string.format(
			"전달 %s 전달경고 %s 수신공백 %s 공백경고 %s 위치나이 %s 나이경고 %s 보정 %s",
			ms(bucket.Max.PacketAge),
			countText(bucket, "PacketAgeHits"),
			ms(bucket.Max.MotionGap),
			countText(bucket, "MotionGapHits"),
			ms(bucket.Max.MotionAge),
			countText(bucket, "MotionAgeHits"),
			if bucket.Max.CorrectionStuds == nil then "미수집" else string.format("%.2f", bucket.Max.CorrectionStuds)
		),
		string.format(
			"위치송 %s호출 항목 %s 버퍼 %s 수신 %s 수신버퍼 %s 순번도약 %s",
			countText(bucket, "MotionSends"),
			countText(bucket, "MotionEntries"),
			byteCount(bucket, "MotionBytes"),
			countText(bucket, "MotionReceives"),
			byteCount(bucket, "MotionReceiveBytes"),
			countText(bucket, "MotionJump")
		),
		string.format(
			"소환송 %s/%s 제거송 %s/%s 전투송 %s/%s 투사체송 %s/%s 위치제거 %s/%s",
			countText(bucket, "SpawnSends"),
			countText(bucket, "SpawnItems"),
			countText(bucket, "DespawnSends"),
			countText(bucket, "DespawnItems"),
			countText(bucket, "CombatSends"),
			countText(bucket, "CombatItems"),
			countText(bucket, "ProjectileSends"),
			countText(bucket, "ProjectileItems"),
			countText(bucket, "RemoveSends"),
			countText(bucket, "RemoveItems")
		),
		string.format(
			"풀재사용 %s Clone %s 복제모델 %s 권한모델 %s 자손객체합 %s (캐시, 바이트 아님) 이동 %s 예측 %s",
			countText(bucket, "PoolReuse"),
			countText(bucket, "PoolClone"),
			countText(bucket, "ReplicatedModels"),
			countText(bucket, "AuthorityModels"),
			countText(bucket, "Descendants"),
			moving,
			starved
		),
		string.format(
			"소환수신 %s 제거수신 %s 전투수신 %s 투사체수신 %s 표시대기 %s 표시준비 %s 대기열 %s",
			countText(bucket, "SpawnReceives"),
			countText(bucket, "DespawnReceives"),
			countText(bucket, "CombatReceives"),
			countText(bucket, "ProjectileReceives"),
			ms(bucket.Max.VisualWait),
			ms(bucket.Max.VisualReady),
			if bucket.Max.SpawnQueue == nil then "미수집" else string.format("%.0f", bucket.Max.SpawnQueue)
		),
	}
	return table.concat(lines, "\n  ")
end

local function serverBucket(fromTime: number, toTime: number): (any?, string)
	if latestServer == nil or latestServer.Stats == nil then
		return nil, "서버 기록 수신 대기"
	end
	if latestServer.Stats.Buckets == nil then
		return nil, "서버 기록 미수집"
	end
	local merged = bucketsBetween(fromTime, toTime, latestServer.Stats.Buckets)
	if merged == nil then
		return nil, "서버 기록 미수집"
	end
	return merged, ""
end

local function causeFor(clientBucket: any?, serverMerged: any?, serverLabel: string): string
	local notes = {}
	if serverMerged == nil then
		table.insert(notes, serverLabel .. ". 서버 값을 0이나 정상으로 보지 않음")
	else
		local tickSlow = (serverMerged.Max.TickGap or 0) >= Config.SpikeSeconds or (serverMerged.Max.TickWork or 0) >= Config.SpikeSeconds
		if tickSlow then
			table.insert(notes, "같은 구간 서버 틱 간격 또는 계산이 김. 위치 지연의 유일한 원인으로 확정하지 않음")
		end
		local sent = if serverMerged.Count ~= nil then serverMerged.Count.MotionSends or 0 else 0
		local got = if clientBucket ~= nil and clientBucket.Count ~= nil then clientBucket.Count.MotionReceives or 0 else 0
		if sent == 0 and clientBucket ~= nil and (clientBucket.Max.MotionGap or 0) >= Config.MotionGapSeconds then
			table.insert(notes, "클라이언트 위치 공백 구간에 서버 위치 송신 호출이 없음. 미송신인지 집계 공백인지 미확정")
		elseif sent > 0 and got == 0 then
			table.insert(notes, "서버 송신 기록은 있고 이 구간 클라이언트 수신 수는 0. 유실로 확정하지 않음")
		end
	end
	if clientBucket ~= nil then
		local age = clientBucket.Max.PacketAge or 0
		local frameGap = clientBucket.Max.FrameGap or 0
		local work = math.max(clientBucket.Max.ReceiveWork or 0, clientBucket.Max.RenderWork or 0)
		if age >= Config.MotionGapSeconds and frameGap < Config.SpikeSeconds and work < Config.SpikeSeconds then
			table.insert(notes, "송신→콜백 지연이 길고 프레임·콜백 처리는 짧음. 서버 큐·복제·회선·엔진 중 위치는 미확정")
		end
		if work >= Config.SpikeSeconds then
			table.insert(notes, "수신 콜백 또는 보간 처리가 김. 콜백 이전 지연과 구분")
		end
	end
	if #notes == 0 then
		return "추정 없음. 위 수치는 근거이며 원인은 미확정"
	end
	return table.concat(notes, " / ")
end

local function cloneBucket(bucket: any): any?
	if bucket == nil then
		return nil
	end
	return { Start = bucket.Start, Max = table.clone(bucket.Max), Count = table.clone(bucket.Count) }
end

local function hitchLines(hitch: any): { string }
	local ending = hitch.End or Workspace:GetServerTimeNow()
	local during = hitch.During
	if hitch.End == nil then
		local live = bucketsBetween(hitch.Start, math.max(ending, hitch.Start + 0.001))
		if live ~= nil then
			during = fold(cloneBucket(during), live)
		end
	end
	local after = nil
	for _, bucket in state.Buckets do
		if hitch.End ~= nil and bucket.Start >= hitch.End and (after == nil or bucket.Start < after.Start) then
			after = bucket
		end
	end
	local afterText = if after ~= nil
		then rangeLine("", after)
		elseif hitch.AfterMissing ~= nil then hitch.AfterMissing
		else "직후 구간 수집 중"
	local serverDuring, serverLabel = serverBucket(hitch.Start, ending)
	local lines = {
		string.format(
			"[사건 H%s %s] %s→%s 지속 %s (진단 조건 유지 시간, 화면 정지와 다를 수 있음) 이동추정 %d 예측소진 %d%s",
			tostring(hitch.Id or "?"),
			hitch.Reason,
			string.format("%.2f", hitch.Start),
			if hitch.End == nil then "진행중" else string.format("%.2f", hitch.End),
			ms(hitch.Duration or (ending - hitch.Start)),
			hitch.PeakMoving or 0,
			hitch.PeakStarved or 0,
			" (이동 수는 최근 수신 위치 기준 추정)"
		),
		"  직전 " .. rangeLine("", hitch.Before),
		"  발생 " .. rangeLine("", during),
		"  직후 " .. afterText,
		"  서버 " .. if serverDuring == nil then serverLabel else rangeLine("", serverDuring),
		"  근거 " .. causeFor(during, serverDuring, serverLabel),
		"  이 블록은 이 사건 구간의 값입니다. 전체최대와 같은 시각으로 읽지 않습니다.",
	}
	return lines
end

local function linkText(time: number?): string
	if typeof(time) ~= "number" then
		return "사건 연결 불가"
	end
	local found = {}
	local function consider(hitch: any)
		if hitch == nil then
			return
		end
		local ending = if hitch.End ~= nil then hitch.End else Workspace:GetServerTimeNow()
		if time >= hitch.Start and time <= ending then
			table.insert(found, "H" .. tostring(hitch.Id or "?"))
		end
	end
	for _, hitch in hitches do
		consider(hitch)
	end
	consider(openHitch)
	if #found == 0 then
		return "사건 연결 불가"
	end
	return "사건 " .. table.concat(found, ",")
end

local function peakText(stats: any, key: string, label: string): string
	if stats == nil or stats.Max == nil or stats.Max[key] == nil then
		return label .. " 미수집"
	end
	local peak = if stats.Peak ~= nil then stats.Peak[key] else nil
	local kind = if peak ~= nil and peak.Kind ~= nil then peak.Kind else "종류 미수집"
	local whenText = if peak ~= nil and typeof(peak.Time) == "number" then string.format("%.2f", peak.Time) else "시각 미수집"
	local link = if peak ~= nil then linkText(peak.Time) else "사건 연결 불가"
	return string.format("%s %s · %s · 시각 %s · %s", label, ms(stats.Max[key]), kind, whenText, link)
end

local function perSecond(count: number?, span: number?, suffix: string): string
	if typeof(count) ~= "number" then
		return "미수집"
	end
	if typeof(span) ~= "number" or span < 0.05 then
		return string.format("%d%s · 구간 짧음", count, suffix)
	end
	return string.format("%d%s · %.1f%s/s", count, suffix, count / span, suffix)
end

local function motionTrafficText(serverStats: any, clientStats: any): string
	local count = if serverStats ~= nil then serverStats.Count else nil
	local maxValue = if serverStats ~= nil then serverStats.Max else nil
	local span = if count ~= nil then count.MotionSpan else nil
	local sends = if count ~= nil then count.MotionSends else nil
	local entries = if count ~= nil then count.MotionEntries else nil
	local average = if typeof(sends) == "number" and sends > 0 and typeof(entries) == "number" then string.format("%.1f", entries / sends) else "미수집"
	local fps = "미수집"
	local frameCount = clientStats.Count
	if frameCount.FrameSamples ~= nil and frameCount.FrameDt ~= nil and frameCount.FrameDt > 0 then
		fps = string.format("%.0f", frameCount.FrameSamples / frameCount.FrameDt)
	end
	return table.concat({
		`유닛 전체 {if count then count.RosterTotal else "미수집"} · 이동 {if count then count.RosterMoving else "미수집"} · 정지 {if count then count.RosterStationary else "미수집"} (마지막 송신 틱)`,
		`송신 이벤트 {perSecond(sends, span, "")} · 레코드 {perSecond(entries, span, "")} · 직렬화 {perSecond(if count then count.MotionByteSum else nil, span, "B")} · 배치평균 {average} · 배치최대 {if maxValue and maxValue.MotionBatch ~= nil then maxValue.MotionBatch else "미수집"} · 미세생략 {if count then (count.MotionSuppressed or 0) else "미수집"}`,
		`수신 이벤트 {if frameCount.MotionReceives == nil then "미수집" else frameCount.MotionReceives} · 수신 buffer {if frameCount.MotionReceiveByteSum == nil then "미수집" else frameCount.MotionReceiveByteSum}B · 보정 {frameCount.Corrections or 0}회 · 보간부족 {frameCount.BufferShort or 0}`,
		`클라이언트 FPS {fps} (PreRender 간격) · 위 바이트는 buffer.len 이며 Roblox 송신량이 아닙니다. Developer Console 과 MicroProfiler 에서 실제 사용량을 확인합니다.`,
	}, "\n")
end

local function serverReportedBytes(serverStats: any): string
	if serverStats == nil or serverStats.Buckets == nil then
		return "미수집"
	end
	local maxBytes = nil
	for _, bucket in serverStats.Buckets do
		local value = if bucket.Count ~= nil then bucket.Count.MotionBytes else nil
		if typeof(value) == "number" then
			maxBytes = math.max(maxBytes or 0, value)
		end
	end
	return bytes(maxBytes)
end

local function ageShort(stats: any, key: string, label: string): string
	if stats == nil or stats.Max == nil or stats.Max[key] == nil then
		return label .. " 미수집"
	end
	local peak = if stats.Peak ~= nil then stats.Peak[key] else nil
	local link = if peak ~= nil then linkText(peak.Time) else "사건 연결 불가"
	return string.format("%s %s %s", label, ms(stats.Max[key]), link)
end

function Diagnostics.summary(): string
	if not Config.Enabled then return "" end
	local s = if latestServer ~= nil then latestServer.Stats else nil
	local shownHitches = {}
	for _, hitch in hitches do
		table.insert(shownHitches, hitch)
	end
	if openHitch ~= nil then
		table.insert(shownHitches, openHitch)
	end
	local reasons = {}
	local tail = nil
	local longest = 0
	for _, hitch in shownHitches do
		table.insert(reasons, hitch.Reason)
		longest = math.max(longest, hitch.Duration or 0)
		if hitch.AfterMissing ~= nil then
			tail = hitch.AfterMissing
		end
	end
	local hitchText = if #reasons == 0 then "끊김 없음" else `끊김 {#reasons} 최장 {ms(if longest > 0 then longest else nil)} {table.concat(reasons, " ")}`
	if tail ~= nil then
		hitchText ..= " " .. tail
	end
	local fps = "미수집"
	if state.Count.FrameSamples ~= nil and state.Count.FrameDt ~= nil and state.Count.FrameDt > 0 then
		fps = string.format("%.0f", state.Count.FrameSamples / state.Count.FrameDt)
	end
	-- 결과창은 이 10줄만 보여 줍니다. 스크롤 없이 읽습니다.
	local lines = {
		`전송 {MotionConfig.SendRate}/s 보간 {ms(MotionConfig.InterpolationDelay)} 예측 {ms(MotionConfig.MaxExtrapolation)} {MotionConfig.PacketFormat} 원인 확정 아님`,
		`서버 틱 {ms(if s then s.Max.TickGap else nil)} / 계산 {ms(if s then s.Max.TickWork else nil)} / 서버 완료 틱 {if latestServer then latestServer.Ticks else "미수집"}`,
		`위치 간격 송신 {ms(if s then s.Max.MotionGap else nil)} / 수신 {ms(state.Max.MotionGap)} / 위치 전달 {ms(state.Max.PacketAge)} / 위치나이 {ms(state.Max.MotionAge)}`,
		`화면 {ms(state.Max.FrameGap)} / 보간처리 {ms(state.Max.RenderWork)} / 수신처리 {ms(state.Max.ReceiveWork)} / 이동={context.Moving or 0}/{context.Total or 0} 예측소진={context.Starved or 0}`,
		`보정 {string.format("%.2f", state.Max.CorrectionStuds or 0)} studs / 역순·중복 배치 {reordered} / 오래된 세대 {state.Count.StaleGeneration or 0}`,
		`{ageShort(state, "CombatAge", "전투 전달")} / {ageShort(state, "ProjectileAge", "투사체 전달")} / {ageShort(state, "SpawnNoticeAge", "소환 전달")}`,
		`직렬화 최대 {bytes(state.Max.MotionBytes)} / 수신 최대 {bytes(state.Max.MotionReceiveBytes)} / 서버구간 {serverReportedBytes(s)} buffer.len`,
		`송신 {perSecond(if s then s.Count.MotionSends else state.Count.MotionSends, if s then s.Count.MotionSpan else state.Count.MotionSpan, "")} 미세생략 {state.Count.MotionSuppressed or 0} FPS {fps}`,
		`유닛 이동 {state.Count.RosterMoving or "미수집"} 정지 {state.Count.RosterStationary or "미수집"} 보간부족 {state.Count.BufferShort or 0}`,
		hitchText,
	}
	return table.concat(lines, "\n")
end

function Diagnostics.estimateCanvas(text: string, innerWidth: number, textSize: number): number
	local charsPerLine = math.max(1, math.floor(math.max(1, innerWidth) / math.max(1, textSize)))
	local lines = 0
	local length = #text
	if length == 0 then
		lines = 1
	else
		local start = 1
		while start <= length do
			local newline = string.find(text, "\n", start, true)
			local stop = if newline ~= nil then newline - 1 else length
			local rowLength = utf8.len(string.sub(text, start, stop)) or (stop - start + 1)
			lines += math.max(1, math.ceil(rowLength / charsPerLine))
			if newline == nil then
				break
			end
			start = newline + 1
			if start > length then
				lines += 1
				break
			end
		end
	end
	return lines * (textSize + 2) + LOG_PAD * 2
end

function Diagnostics.keptScroll(offset: number, canvas: number, window: number): number
	if offset ~= offset then
		offset = 0
	end
	return math.clamp(offset, 0, math.max(0, canvas - window))
end

function Diagnostics.overlaps(ax: number, ay: number, aw: number, ah: number, bx: number, by: number, bw: number, bh: number): boolean
	return aw > 0 and ah > 0 and bw > 0 and bh > 0
		and ax < bx + bw and ax + aw > bx
		and ay < by + bh and ay + ah > by
end

-- 화면 중앙을 유지하되, 결과 버튼과 안전 영역 밖으로는 나가지 않습니다.
function Diagnostics.placeLog(
	safeX: number,
	safeY: number,
	safeW: number,
	safeH: number,
	buttonX: number,
	buttonY: number,
	buttonW: number,
	buttonH: number
): { X: number, Y: number, W: number, H: number }
	local margin = 8
	local gap = 12
	local minHeight = 72
	local left = safeX + margin
	local top = safeY + margin
	local right = safeX + math.max(0, safeW) - margin
	local bottom = safeY + math.max(0, safeH) - margin
	local regionW = math.max(0, right - left)
	local regionH = math.max(0, bottom - top)
	local width = math.min(regionW, math.max(120, math.floor(regionW * 0.92)))
	if regionW < 120 then
		width = regionW
	end
	local x = left + math.max(0, (regionW - width) / 2)
	local limitBottom = bottom
	if buttonW > 0 and buttonH > 0 and x < buttonX + buttonW and x + width > buttonX then
		limitBottom = math.min(limitBottom, buttonY - gap)
	end
	local span = math.max(0, limitBottom - top)
	local preferred = 10 * (LOG_TEXT_SIZE * 3 + 4) + LOG_PAD * 2
	local height = math.min(preferred, span)
	if span >= minHeight then
		height = math.min(span, math.max(minHeight, height))
	else
		height = span
	end
	local y = top + math.max(0, (span - height) / 2)
	if y + height > limitBottom then
		y = math.max(top, limitBottom - height)
	end
	return { X = x, Y = y, W = width, H = height }
end

local function fillLog(label: TextLabel, text: string)
	label.TextWrapped = true
	label.Text = text
	label.Position = UDim2.fromOffset(LOG_PAD, LOG_PAD)
	label.Size = UDim2.new(1, -LOG_PAD * 2, 1, -LOG_PAD * 2)
end

local function layoutLogFrame(logPanel: GuiObject)
	local gui = logPanel.Parent
	if gui == nil or not gui:IsA("GuiBase2d") or gui.AbsoluteSize.X <= 0 or gui.AbsoluteSize.Y <= 0 then
		return
	end
	local insetX, insetY = 0, 0
	local guiService = game:GetService("GuiService")
	if guiService ~= nil and guiService.GetGuiInset ~= nil then
		local inset = guiService:GetGuiInset()
		if typeof(inset) == "Vector2" then
			insetX, insetY = inset.X, inset.Y
		end
	end
	local size = gui.AbsoluteSize
	local buttonX, buttonY, buttonW, buttonH = 0, 0, 0, 0
	local mainPanel = gui:FindFirstChild("MainPanel")
	local buttons = if mainPanel ~= nil then mainPanel:FindFirstChild("ButtonFrame") else nil
	if buttons ~= nil and buttons:IsA("GuiObject") and buttons.Visible and buttons.AbsoluteSize.Y > 0 then
		local origin = gui.AbsolutePosition
		buttonX = buttons.AbsolutePosition.X - origin.X
		buttonY = buttons.AbsolutePosition.Y - origin.Y
		buttonW = buttons.AbsoluteSize.X
		buttonH = buttons.AbsoluteSize.Y
	end
	local place = Diagnostics.placeLog(insetX, insetY, math.max(0, size.X - insetX), math.max(0, size.Y - insetY), buttonX, buttonY, buttonW, buttonH)
	logPanel.AnchorPoint = Vector2.zero
	logPanel.Position = UDim2.fromOffset(place.X, place.Y)
	logPanel.Size = UDim2.fromOffset(math.max(1, place.W), math.max(1, place.H))
end

local function refreshResult()
	if resultLabel == nil or resultLabel.Parent == nil then
		return
	end
	local parent = resultLabel.Parent
	if parent:IsA("GuiObject") then
		layoutLogFrame(parent)
		fillLog(resultLabel, Diagnostics.summary())
	end
end

local function bindLog(logPanel: GuiObject)
	if logPanel:GetAttribute("LogBound") == true then
		return
	end
	logPanel:SetAttribute("LogBound", true)
	local function restyle()
		layoutLogFrame(logPanel)
	end
	local gui = logPanel.Parent
	if gui ~= nil and gui.GetPropertyChangedSignal ~= nil then
		gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(restyle)
	end
	local mainPanel = if gui ~= nil then gui:FindFirstChild("MainPanel") else nil
	if mainPanel ~= nil and mainPanel.GetPropertyChangedSignal ~= nil then
		mainPanel:GetPropertyChangedSignal("AbsolutePosition"):Connect(restyle)
		mainPanel:GetPropertyChangedSignal("AbsoluteSize"):Connect(restyle)
	end
end

function Diagnostics.attachResult(gui: ScreenGui)
	if not Config.Enabled or server then
		return
	end
	local existing = gui:FindFirstChild("CombatDiagnostics")
	if existing ~= nil and existing:IsA("ScrollingFrame") then
		existing:Destroy()
		existing = nil
	end
	local panel: Frame
	if existing ~= nil and existing:IsA("Frame") then
		panel = existing
		resultLabel = panel:FindFirstChild("Report") :: TextLabel?
	else
		if existing ~= nil then
			existing:Destroy()
		end
		panel = Instance.new("Frame")
		panel.Name = "CombatDiagnostics"
		panel.BackgroundColor3 = Color3.fromRGB(16, 20, 24)
		panel.BackgroundTransparency = 0.1
		panel.BorderSizePixel = 0
		panel.ClipsDescendants = true
		panel.ZIndex = 20
		panel.Active = false
		panel.Parent = gui
		local label = Instance.new("TextLabel")
		label.Name = "Report"
		label.BackgroundTransparency = 1
		label.TextColor3 = Color3.fromRGB(220, 240, 220)
		label.TextSize = LOG_TEXT_SIZE
		label.Font = Enum.Font.Code
		label.TextWrapped = true
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Top
		label.Active = false
		label.Interactable = false
		label.ZIndex = 21
		label.Parent = panel
		resultLabel = label
	end
	layoutLogFrame(panel)
	bindLog(panel)
	refreshResult()
end

function Diagnostics.init()
	if initialized or not Config.Enabled then return end
	initialized = true
	if server then
		local event = Instance.new("RemoteEvent")
		event.Name = "CombatDiagnosticReport"
		event.Parent = ReplicatedStorage
		remote = event
	else
		task.spawn(function()
			local event = ReplicatedStorage:WaitForChild("CombatDiagnosticReport", 30) :: RemoteEvent?
			if event == nil then return end
			event.OnClientEvent:Connect(function(report)
				local callbackAt = Workspace:GetServerTimeNow()
				syncState()
				if typeof(report) ~= "table" then
					return
				end
				if report.Generation ~= generation then
					bucketCount("StaleGeneration", 1)
					state.Count.StaleGeneration = (state.Count.StaleGeneration or 0) + 1
					return
				end
				if latestServer ~= nil and report.Serial <= latestServer.Serial then
					bucketCount("ReportReorder", 1)
					state.Count.ReportReorder = (state.Count.ReportReorder or 0) + 1
					return
				end
				if active then
					interval("ReportGap", os.clock(), Config.ReportInterval * 2)
				end
				if typeof(report.SentAt) == "number" then
					measure("ReportAge", math.max(0, callbackAt - report.SentAt), Config.ReportInterval * 2, {
						Kind = "진단보고",
						Sequence = report.Serial,
						Generation = report.Generation,
					})
				end
				latestServer = report
				refreshResult()
			end)
		end)
		local lastFrameAt: number? = nil
		RunService.PreRender:Connect(function()
			if not syncState() then
				return
			end
			local now = os.clock()
			interval("FrameGap", now)
			if lastFrameAt ~= nil then
				local dt = now - lastFrameAt
				if dt > 0 and dt < 1 then
					state.Count.FrameSamples = (state.Count.FrameSamples or 0) + 1
					state.Count.FrameDt = (state.Count.FrameDt or 0) + dt
				end
			end
			lastFrameAt = now
		end)
	end
	RunService.Heartbeat:Connect(function()
		local wasActive = active
		syncState()
		local now = os.clock()
		if server and remote and (active or wasActive or (finalUntil > 0 and now <= finalUntil)) then
			if now - lastReport >= Config.ReportInterval or wasActive ~= active then
				lastReport = now
				reportSerial += 1
				remote:FireAllClients({ Generation = generation, Serial = reportSerial, SentAt = Workspace:GetServerTimeNow(), Stats = state, Ticks = tickCount, MotionBatches = motionCount })
				if server then
					local ok, service = pcall(function()
						return game:GetService("ServerScriptService")
					end)
					if ok and service ~= nil and service.FindFirstChild ~= nil then
						local services = service:FindFirstChild("Services")
						local meterModule = if services ~= nil then services:FindFirstChild("ApiUsageMeter") else nil
						if meterModule ~= nil and meterModule:IsA("ModuleScript") then
							require(meterModule).add("CombatDiagnosticReport")
						end
					end
				end
			end
		end
	end)
end

return Diagnostics
