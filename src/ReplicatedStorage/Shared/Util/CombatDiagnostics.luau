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
local sentSequence, receivedSequence, reordered = 0, 0, 0
local correctionPeak = 0
local burstStart = 0
local burstCount = 0
local hitches: { any } = {}
local openHitch: any = nil
local starvedSince: number? = nil
local sessionStarved, sessionMoving = 0, 0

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
		sentSequence, receivedSequence, reordered, correctionPeak = 0, 0, 0, 0
		burstStart, burstCount = 0, 0
		hitches, openHitch, starvedSince = {}, nil, nil
		sessionStarved, sessionMoving = 0, 0
	end
	local playing = match ~= nil and match:GetAttribute("MatchPhase") == "Playing"
		and match:GetAttribute("PresentationPaused") ~= true
	if playing ~= active then
		table.clear(previous)
		if active and not playing then
			-- 일시정지·전투 종료로 열린 예측 소진은 새 사건으로 남기지 않습니다.
			starvedSince = nil
			openHitch = nil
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
		table.remove(list, 1)
	end
	if list[1] ~= nil and created.Start < list[1].Start then
		return nil
	end
	return created
end

local function measure(key: string, value: number, threshold: number?)
	local now = Workspace:GetServerTimeNow()
	Stats.record(state, key, value, now, threshold or Config.SpikeSeconds, Config.MaxEvents, context)
	local bucket = touchBucket(now)
	if bucket ~= nil then
		bucket.Max[key] = math.max(bucket.Max[key] or 0, value)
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

local function fold(into: any, bucket: any): any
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
			last.During = hitch.During
		end
		return
	end
	table.insert(hitches, hitch)
	while #hitches > Config.MaxHitchEvents do
		table.remove(hitches, 1)
	end
end

local function sealHitch(time: number)
	local hitch = openHitch
	if hitch == nil then
		return
	end
	openHitch = nil
	hitch.End = time
	hitch.Duration = math.max(0, time - hitch.Start)
	hitch.During = bucketsBetween(hitch.Start, math.max(hitch.End, hitch.Start + 0.001))
	rememberHitch(hitch)
end

local function pointHitch(reason: string, startTime: number, endTime: number)
	rememberHitch({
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
				openHitch = {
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
		state.Max.MotionBytes = math.max(state.Max.MotionBytes or 0, bytes)
	end
	return { Generation = generation, Sequence = sentSequence, SentAt = now, SendGap = gap }
end

function Diagnostics.packetReceived(metadata: any)
	if not Config.Enabled or not syncState() or typeof(metadata) ~= "table" or metadata.Generation ~= generation then return end
	if metadata.Sequence <= receivedSequence then
		reordered += 1
		context.SequenceJump = 0
		bucketCount("Reordered", 1)
	else
		-- 순번 도약은 미도착/역순 후보이며 확정 패킷 손실 수가 아닙니다.
		context.SequenceJump = if receivedSequence == 0 then 0 else metadata.Sequence - receivedSequence - 1
		receivedSequence = metadata.Sequence
		if context.SequenceJump > 0 then
			bucketCount("SequenceJump", context.SequenceJump)
		end
	end
	bucketCount("MotionReceives", 1)
	context.SendGap = metadata.SendGap
	context.PacketAge = math.max(0, Workspace:GetServerTimeNow() - metadata.SentAt)
	context.ReceiveAt = Workspace:GetServerTimeNow()
	measure("PacketAge", context.PacketAge, Config.MotionGapSeconds)
	measure("ProducerGap", metadata.SendGap, Config.MotionGapSeconds)
end

function Diagnostics.correction(distance: number, unitId: number)
	if not Config.Enabled or not active then return end
	if distance > correctionPeak then correctionPeak = distance; context.CorrectionUnit = unitId end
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
	state.Max.MotionReceiveBytes = math.max(state.Max.MotionReceiveBytes or 0, bytes)
end

function Diagnostics.noteSend(channel: string, items: number)
	if not Config.Enabled or not syncState() then return end
	bucketCount(channel .. "Sends", 1)
	bucketCount(channel .. "Items", items)
	state.Count[channel .. "Sends"] = (state.Count[channel .. "Sends"] or 0) + 1
	state.Count[channel .. "Items"] = (state.Count[channel .. "Items"] or 0) + items
end

function Diagnostics.noteReceive(channel: string, sentAt: number?, items: number, work: number)
	if not Config.Enabled or not syncState() then return end
	bucketCount(channel .. "Receives", 1)
	bucketCount(channel .. "ReceiveItems", items)
	measure(channel .. "Work", work)
	if typeof(sentAt) == "number" then
		measure(channel .. "Age", math.max(0, Workspace:GetServerTimeNow() - sentAt), Config.MotionGapSeconds)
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
		measure("SpawnNoticeAge", sample.NoticeAge, Config.MotionGapSeconds)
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
	if not server then measure("MotionAge", math.max(0, Workspace:GetServerTimeNow() - time), Config.MotionGapSeconds) end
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

local function rangeLine(title: string, bucket: any?): string
	if bucket == nil then
		return title .. " 미수집"
	end
	return string.format(
		"%s 틱 %s 계산 %s 프레임 %s 전달 %s 수신공백 %s 위치나이 %s 보정 %s 송호출 %s 항목 %s 버퍼 %s 수신 %s 순번도약 %s 소환송신 %s 제거송신 %s 전투송신 %s 투사체송신 %s 풀재사용 %s Clone %s 자손객체 %s 이동 %s 예측 %s 보간 %s",
		title,
		ms(bucket.Max.TickGap),
		ms(bucket.Max.TickWork),
		ms(bucket.Max.FrameGap),
		ms(bucket.Max.PacketAge),
		ms(bucket.Max.MotionGap),
		ms(bucket.Max.MotionAge),
		if bucket.Max.CorrectionStuds == nil then "미수집" else string.format("%.2f", bucket.Max.CorrectionStuds),
		countText(bucket, "MotionSends"),
		countText(bucket, "MotionEntries"),
		if bucket.Count.MotionBytes == nil and bucket.Count.MotionReceiveBytes == nil
			then "미수집"
			else bytes((bucket.Count.MotionBytes or 0) + (bucket.Count.MotionReceiveBytes or 0)),
		countText(bucket, "MotionReceives"),
		countText(bucket, "SequenceJump"),
		countText(bucket, "SpawnSends"),
		countText(bucket, "DespawnSends"),
		countText(bucket, "CombatSends"),
		countText(bucket, "ProjectileSends"),
		countText(bucket, "PoolReuse"),
		countText(bucket, "PoolClone"),
		countText(bucket, "Descendants"),
		if bucket.Max.MovingUnits == nil then "미수집" else string.format("%.0f", bucket.Max.MovingUnits),
		if bucket.Max.StarvedUnits == nil then "미수집" else string.format("%.0f", bucket.Max.StarvedUnits),
		ms(bucket.Max.RenderWork)
	)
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

local function hitchLines(hitch: any): { string }
	local ending = hitch.End or Workspace:GetServerTimeNow()
	local during = hitch.During or bucketsBetween(hitch.Start, math.max(ending, hitch.Start + 0.001))
	local afterList = state.Buckets
	local after = nil
	for _, bucket in afterList do
		if hitch.End ~= nil and bucket.Start >= hitch.End and (after == nil or bucket.Start < after.Start) then
			after = bucket
		end
	end
	local serverDuring, serverLabel = serverBucket(hitch.Start, ending)
	local lines = {
		string.format(
			"[사건 %s] %s→%s 지속 %s 이동추정 %d 예측소진 %d%s",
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
		"  직후 " .. if after == nil then "구간 수집 중" else rangeLine("", after),
		"  서버 " .. if serverDuring == nil then serverLabel else rangeLine("", serverDuring),
		"  근거 " .. causeFor(during, serverDuring, serverLabel),
	}
	return lines
end

function Diagnostics.summary(): string
	if not Config.Enabled then return "" end
	local s = if latestServer ~= nil then latestServer.Stats else nil
	local longest = 0
	for _, hitch in hitches do
		longest = math.max(longest, hitch.Duration or 0)
	end
	if openHitch ~= nil then
		longest = math.max(longest, Workspace:GetServerTimeNow() - openHitch.Start)
	end
	local lines = {
		`[DEV 끊김 진단] 빌드 {Constants.Version} · 표시 {Presentation.Mode}/{Presentation.VisualFidelity}`,
		`위치전송 {MotionConfig.SendRate}/s · 보간 {ms(MotionConfig.InterpolationDelay)} · 예측 {ms(MotionConfig.MaxExtrapolation)} · 전체최대와 사건값은 별개 · 원인 확정 아님`,
		`끊김사건 {#hitches + (if openHitch ~= nil then 1 else 0)} · 최장 {ms(if longest > 0 then longest else nil)} · 전체최대 전달 {ms(state.Max.PacketAge)} · 전체최대 동시예측소진 {sessionStarved}/{sessionMoving} · 전체최대 보정 {string.format("%.2f", state.Max.CorrectionStuds or 0)} studs`,
		"[DEV 끊김 진단] 최대값 / 전투 중만 수집 · 원인 확정 아님",
		`서버 틱 간격 {ms(if s then s.Max.TickGap else nil)} / 계산 {ms(if s then s.Max.TickWork else nil)}`,
		`위치 송신 간격 {ms(if s then s.Max.MotionGap else nil)} / 수신 간격 {ms(state.Max.MotionGap)}`,
		`클라이언트 프레임 간격 {ms(state.Max.FrameGap)} / 수신 위치 나이 {ms(state.Max.MotionAge)}`,
		`진단 수신 간격 {ms(state.Max.ReportGap)} / 서버 완료 틱 {if latestServer then latestServer.Ticks else "미수집"}`,
		`서버 보고 나이 {ms(if latestServer then math.max(0, Workspace:GetServerTimeNow() - latestServer.SentAt) else nil)} / 위치 수신 틱 {motionCount}`,
		`이상 횟수: 서버 틱 {if s then (s.Count.TickGap or 0) else "?"} / 화면 {state.Count.FrameGap or 0} / 위치 수신 {state.Count.MotionGap or 0}`,
		`수신 처리 {ms(state.Max.ReceiveWork)} / 보간 처리 {ms(state.Max.RenderWork)} / 송신 직전→콜백 {ms(state.Max.PacketAge)}`,
		`최대 보정 {string.format("%.2f", state.Max.CorrectionStuds or 0)} studs / 역순·중복 배치 {reordered}`,
		`위치 buffer 최대 {bytes(state.Max.MotionBytes)} / 수신 buffer {bytes(state.Max.MotionReceiveBytes)} (buffer.len, 테이블 크기 아님)`,
		`전달 분포 <50/<100/<200/<500/<1000/<2000/+ms {histogramText(state, "PacketAge")}`,
		`위치 수신 분포 {histogramText(state, "MotionGap")} / 화면 분포 {histogramText(state, "FrameGap")}`,
		`소환 수 {if s then (s.Count.Spawns or 0) else 0} 구간최대 {if s then (s.Max.SpawnBurst or 0) else 0} / 준비 {ms(if s then s.Max.SpawnPrepare else nil)} / 부모변경 {ms(if s then s.Max.SpawnParent else nil)}`,
		`자손수 최대 {if s then (s.Max.Descendants or 0) else 0} (바이트 아님) / 풀재사용 {if s then (s.Count.PoolReuse or 0) else 0} / 새Clone {if s then (s.Count.PoolClone or 0) else 0} / 보충 {if s then (s.Count.PoolRefill or 0) else 0}`,
		`권한모델 {if s then (s.Count.AuthoritySpawn or 0) else 0} / 복제모델 {if s then (s.Count.ReplicatedSpawn or 0) else 0}`,
		`표시준비 {ms(state.Max.VisualReady)} / 알림나이 {ms(state.Max.SpawnNoticeAge)} / 대기최대 {state.Max.SpawnQueue or 0}`,
		`표시 재사용 {state.Count.VisualReuse or 0} / 표시 생성 {state.Count.VisualCreate or 0}`,
		"부모변경·알림나이는 복제 완료 시각이 아닙니다. 이벤트 시각은 서버 시계(초).",
	}
	local serverWindows = windowText(if s then s else nil)
	local clientWindows = windowText(state)
	if serverWindows ~= "" or clientWindows ~= "" then
		table.insert(lines, `구간 지연 S {serverWindows} / C {clientWindows}`)
	end
	if latestServer == nil then table.insert(lines, "서버 보고 미수신: 결과창을 잠시 유지하세요.") end
	local events = {}
	if s then for _, event in s.Events do table.insert(events, { Side = "S", Data = event }) end end
	for _, event in state.Events do table.insert(events, { Side = "C", Data = event }) end
	table.sort(events, function(a, b) return a.Data.Time < b.Data.Time end)
	local eventIndex = math.max(1, #events - 9)
	while eventIndex <= #events do
		local item = events[eventIndex]
		local value = if item.Data.Key == "CorrectionStuds" then string.format("%.2f studs", item.Data.Seconds) else ms(item.Data.Seconds)
		table.insert(lines, string.format("%s %.2f  %s %s", item.Side, item.Data.Time, item.Data.Key, value))
		local c = item.Data.Context
		if item.Side == "C" and c then
			table.insert(lines, string.format("  직전표시 이동=%d/%d 예측소진=%d 송신간격=%s 전달=%s 순번도약=%d 최근보정유닛=%d",
				c.Moving or 0, c.Total or 0, c.Starved or 0, ms(c.SendGap), ms(c.PacketAge), c.SequenceJump or 0, c.CorrectionUnit or 0))
		end
		local nxt = events[eventIndex + 1]
		local paired = nxt ~= nil and ((item.Data.Key == "PacketAge" and nxt.Data.Key == "MotionAge") or (item.Data.Key == "MotionAge" and nxt.Data.Key == "PacketAge"))
		if nxt ~= nil and item.Side == nxt.Side and paired and math.abs(item.Data.Time - nxt.Data.Time) <= 0.25 then
			table.insert(lines, string.format("  같은지연 %s %s", nxt.Data.Key, ms(nxt.Data.Seconds)))
			eventIndex += 1
		end
		eventIndex += 1
	end
	if latestServer == nil then
		table.insert(lines, "서버 기록 수신 대기")
	end
	local shownHitches = {}
	for _, hitch in hitches do
		table.insert(shownHitches, hitch)
	end
	if openHitch ~= nil then
		table.insert(shownHitches, openHitch)
	end
	local firstHitch = math.max(1, #shownHitches - 3)
	for index = firstHitch, #shownHitches do
		for _, line in hitchLines(shownHitches[index]) do
			table.insert(lines, line)
		end
	end
	return table.concat(lines, "\n")
end

function Diagnostics.attachResult(gui: ScreenGui)
	if not Config.Enabled or server then return end
	local panel = gui:FindFirstChild("CombatDiagnostics")
	if panel == nil then
		local scroll = Instance.new("ScrollingFrame")
		scroll.Name = "CombatDiagnostics"
		scroll.AnchorPoint = Vector2.new(0.5, 0.5)
		scroll.Position = UDim2.fromScale(0.5, 0.5)
		scroll.Size = UDim2.new(0.46, 0, 0.52, 0)
		scroll.BackgroundColor3 = Color3.fromRGB(16, 20, 24)
		scroll.BackgroundTransparency = 0.1
		scroll.ZIndex = 100
		scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
		scroll.CanvasSize = UDim2.new()
		scroll.Parent = gui
		local label = Instance.new("TextLabel")
		label.Name = "Report"
		label.Position = UDim2.fromOffset(6, 6)
		label.Size = UDim2.new(1, -22, 0, 0)
		label.AutomaticSize = Enum.AutomaticSize.Y
		label.BackgroundTransparency = 1
		label.TextColor3 = Color3.fromRGB(220, 240, 220)
		label.TextSize = 13
		label.Font = Enum.Font.Code
		label.TextWrapped = true
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Top
		label.ZIndex = 101
		label.Parent = scroll
		resultLabel = label
	else
		resultLabel = panel:FindFirstChild("Report") :: TextLabel?
	end
	if resultLabel then resultLabel.Text = Diagnostics.summary() end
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
				syncState()
				if report.Generation ~= generation or (latestServer and report.Serial <= latestServer.Serial) then return end
				if active then interval("ReportGap", os.clock(), Config.ReportInterval * 2) end
				latestServer = report
				if resultLabel and resultLabel.Parent then resultLabel.Text = Diagnostics.summary() end
			end)
		end)
		RunService.PreRender:Connect(function()
			if syncState() then interval("FrameGap", os.clock()) end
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
			end
		end
	end)
end

return Diagnostics
