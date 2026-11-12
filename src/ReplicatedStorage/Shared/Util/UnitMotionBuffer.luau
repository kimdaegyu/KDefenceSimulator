--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IngameConstants")).UnitMotion
local UnitMotionBuffer = {}
export type Sample = { Time: number, Pose: CFrame, Scale: number }
export type History = { Revision: number, Samples: { Sample } }

function UnitMotionBuffer.push(history: History?, revision: number, time: number, pose: CFrame, scale: number): (History, boolean)
	if history ~= nil and revision < history.Revision then return history, false end
	local reset = history == nil or revision > history.Revision
	local current: History = if reset then { Revision = revision, Samples = {} } else history :: History
	local samples = current.Samples
	local latest = samples[#samples]
	if latest ~= nil and time <= latest.Time then return current, false end
	table.insert(samples, { Time = time, Pose = pose, Scale = scale })
	-- 수신이 밀려도 이력과 메모리는 제한합니다.
	while #samples > Config.MaxHistorySamples do table.remove(samples, 1) end
	return current, reset
end

function UnitMotionBuffer.sample(history: History, time: number, maxExtrapolation: number): (CFrame?, number?)
	local samples = history.Samples
	local latest = samples[#samples]
	if latest == nil then return nil, nil end
	if time <= samples[1].Time then return samples[1].Pose, samples[1].Scale end
	for index = 2, #samples do
		local right, left = samples[index], samples[index - 1]
		if time <= right.Time then
			local alpha = math.clamp((time - left.Time) / (right.Time - left.Time), 0, 1)
			return left.Pose:Lerp(right.Pose, alpha), left.Scale + (right.Scale - left.Scale) * alpha
		end
	end
	local previous = samples[#samples - 1]
	if previous == nil then return latest.Pose, latest.Scale end
	local dt = latest.Time - previous.Time
	-- 긴 수신 공백을 가로지르는 속도는 새로운 예측 근거로 쓰지 않습니다.
	if dt <= 0 or dt > Config.MaxVelocitySampleGap then return latest.Pose, latest.Scale end
	local duration = math.clamp(time - latest.Time, 0, maxExtrapolation)
	return latest.Pose + (latest.Pose.Position - previous.Pose.Position) * (duration / dt), latest.Scale
end

return UnitMotionBuffer
