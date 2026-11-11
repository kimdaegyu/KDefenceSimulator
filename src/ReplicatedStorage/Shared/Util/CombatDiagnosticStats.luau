--!strict
local Stats = {}
local EDGES = { 0.05, 0.1, 0.2, 0.5, 1, 2 }
local WINDOW_SECONDS = 2
local MAX_WINDOWS = 8
local COALESCE_SECONDS = 0.25

function Stats.new()
	return {
		Max = {} :: { [string]: number },
		Count = {} :: { [string]: number },
		Events = {} :: { any },
		Histogram = {} :: { [string]: { number } },
		Windows = {} :: { any },
		Buckets = {} :: { any },
		-- 최대값을 만든 표본. 없으면 그 최대는 사건에 연결하지 않습니다.
		Peak = {} :: { [string]: any },
	}
end

local function histogram(state: any, key: string): { number }
	local buckets = state.Histogram[key]
	if buckets == nil then
		buckets = { 0, 0, 0, 0, 0, 0, 0 }
		state.Histogram[key] = buckets
	end
	return buckets
end

function Stats.addSample(state: any, key: string, seconds: number, time: number)
	state.Max[key] = math.max(state.Max[key] or 0, seconds)
	local buckets = histogram(state, key)
	local index = #EDGES + 1
	for edgeIndex, edge in EDGES do
		if seconds < edge then
			index = edgeIndex
			break
		end
	end
	buckets[index] += 1
	local windows = state.Windows
	local current = windows[#windows]
	if current == nil or time - current.Start >= WINDOW_SECONDS then
		current = { Start = time, Max = {}, Count = {} }
		table.insert(windows, current)
		while #windows > MAX_WINDOWS do
			table.remove(windows, 1)
		end
	end
	current.Max[key] = math.max(current.Max[key] or 0, seconds)
	return current
end

function Stats.record(state: any, key: string, seconds: number, time: number, threshold: number, limit: number, context: any?)
	local window = Stats.addSample(state, key, seconds, time)
	if seconds < threshold then
		return
	end
	window.Count[key] = (window.Count[key] or 0) + 1
	state.Count[key] = (state.Count[key] or 0) + 1
	local last = state.Events[#state.Events]
	if last ~= nil and last.Key == key and time - last.Time <= COALESCE_SECONDS then
		if seconds > last.Seconds then
			last.Seconds = seconds
		end
		last.Repeat = (last.Repeat or 1) + 1
		if context then
			last.Context = table.clone(context)
		end
		return
	end
	table.insert(state.Events, {
		Key = key,
		Seconds = seconds,
		Time = time,
		Repeat = 1,
		Context = if context then table.clone(context) else nil,
	})
	while #state.Events > limit do
		table.remove(state.Events, 1)
	end
end

function Stats.formatHistogram(buckets: { number }?): string
	if buckets == nil then
		return "미수집"
	end
	return string.format(
		"%d/%d/%d/%d/%d/%d/%d",
		buckets[1],
		buckets[2],
		buckets[3],
		buckets[4],
		buckets[5],
		buckets[6],
		buckets[7]
	)
end

return Stats
