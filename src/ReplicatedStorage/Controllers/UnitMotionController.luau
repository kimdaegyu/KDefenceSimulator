--!strict
-- 서버 모델의 메타데이터/애니메이션은 그대로 사용하고, 착지 후 표시는 클라이언트가 소유합니다.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Config = require(Shared:WaitForChild("IngameConstants")).UnitMotion
local Codec = require(Util:WaitForChild("UnitMotionCodec"))
local MotionBuffer = require(Util:WaitForChild("UnitMotionBuffer"))
local UnitMotionController = {}
local initialized = false
local epoch = -1
local histories: { [number]: MotionBuffer.History } = {}
local removed: { [number]: boolean } = {}
local displayed: { [number]: CFrame } = {}
local models: { [Model]: boolean } = {}
local modelIds: { [Model]: number } = {}
local corrections: { [number]: Vector3 } = {}
local rotationCorrections: { [number]: CFrame } = {}

local function acceptEpoch(value: number): boolean
	if value < epoch then return false end
	if value > epoch then
		epoch = value
		table.clear(histories)
		table.clear(removed)
		table.clear(displayed)
		table.clear(corrections)
		table.clear(rotationCorrections)
	end
	return true
end

local function receive(id: number, revision: number, time: number, pose: CFrame, scale: number)
	if removed[id] then return end
	local previous = histories[id]
	local latest = if previous ~= nil then previous.Samples[#previous.Samples] else nil
	if previous ~= nil and (revision < previous.Revision or (revision == previous.Revision and latest ~= nil and time <= latest.Time)) then return end
	local now = Workspace:GetServerTimeNow() - Config.InterpolationDelay
	local before = if previous ~= nil then MotionBuffer.sample(previous, now, Config.MaxExtrapolation) else nil
	local history, reset = MotionBuffer.push(previous, revision, time, pose, scale)
	histories[id] = history
	if reset then
		displayed[id] = nil
		corrections[id] = nil
		rotationCorrections[id] = nil
	elseif before ~= nil and displayed[id] ~= nil then
		local after = MotionBuffer.sample(history, now, Config.MaxExtrapolation)
		if after ~= nil then
			corrections[id] = (corrections[id] or Vector3.zero) + before.Position - after.Position
			rotationCorrections[id] = after.Rotation:Inverse() * before.Rotation * (rotationCorrections[id] or CFrame.identity)
		end
	end
end

local function watchFolder(folder: Instance)
	for _, child in folder:GetChildren() do if child:IsA("Model") then models[child] = true end end
	folder.ChildAdded:Connect(function(child) if child:IsA("Model") then models[child] = true end end)
	folder.ChildRemoved:Connect(function(child)
		if child:IsA("Model") then
			local id = modelIds[child]
			models[child], modelIds[child] = nil, nil
			if id ~= nil then
				histories[id], displayed[id], corrections[id] = nil, nil, nil
				rotationCorrections[id] = nil
			end
		end
	end)
end

function UnitMotionController.init()
	if initialized then return end
	initialized = true
	local existing = Workspace:FindFirstChild("Units")
	if existing ~= nil then watchFolder(existing) end
	Workspace.ChildAdded:Connect(function(child) if child.Name == "Units" then watchFolder(child) end end)
	RunService.PreRender:Connect(function(dt: number)
		debug.profilebegin("Combat.UnitInterpolation")
		local now = Workspace:GetServerTimeNow() - Config.InterpolationDelay
		for model in models do
			local id = model:GetAttribute("MotionId")
			if typeof(id) ~= "number" or model:GetAttribute("MotionEpoch") ~= epoch then continue end
			modelIds[model] = id
			if removed[id] or model:GetAttribute("UnitState") == "Dead" or model:GetAttribute("IsLanded") ~= true then
				histories[id], displayed[id], corrections[id] = nil, nil, nil
				rotationCorrections[id] = nil
				continue
			end
			local history = histories[id]
			if history == nil then continue end
			local pose, scale = MotionBuffer.sample(history, now, Config.MaxExtrapolation)
			if pose == nil then continue end
			local offset = corrections[id]
			if offset ~= nil then
				offset *= math.exp(-dt * 4 / Config.CorrectionSeconds)
				corrections[id] = if offset.Magnitude > 0.001 then offset else nil
				pose += offset
			end
			local rotationOffset = rotationCorrections[id]
			if rotationOffset ~= nil then
				rotationOffset = rotationOffset:Lerp(CFrame.identity, 1 - math.exp(-dt * 4 / Config.CorrectionSeconds))
				local _, angle = rotationOffset:ToAxisAngle()
				rotationCorrections[id] = if math.abs(angle) > 0.0001 then rotationOffset else nil
				pose *= rotationOffset
			end
			local previous = displayed[id]
			local scaleChanged = scale ~= nil and math.abs(model:GetScale() - scale) > 0.001
			-- 공격 중 제자리 유닛은 매 화면 프레임마다 전체 모델을 다시 이동하지 않습니다.
			if previous ~= nil and not scaleChanged
				and (previous.Position - pose.Position).Magnitude < 0.0001
				and previous.LookVector:Dot(pose.LookVector) > 0.9999999
				and previous.UpVector:Dot(pose.UpVector) > 0.9999999 then continue end
			displayed[id] = pose
			if scaleChanged and scale ~= nil then model:ScaleTo(scale) end
			model:PivotTo(pose)
		end
		debug.profileend()
	end)
	-- 초기화가 모델 프리로드/UI 준비를 막지 않도록 채널 대기는 별도 실행합니다.
	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild("CombatRemotes")
		local control = folder:WaitForChild(Config.ControlRemoteName) :: RemoteEvent
		control.OnClientEvent:Connect(function(action, generation, a, b, c, d, e)
			if not acceptEpoch(generation) then return end
			if action == "Remove" then
				for _, id in a do
					removed[id] = true
					histories[id], displayed[id], corrections[id] = nil, nil, nil
					rotationCorrections[id] = nil
				end
			elseif action == "Teleport" then
				receive(a, b, c, d, e)
			end
		end)
		local motion = folder:WaitForChild(Config.RemoteName) :: UnreliableRemoteEvent
		motion.OnClientEvent:Connect(function(packet)
			if typeof(packet) ~= "buffer" then return end
			local generation, time, entries = Codec.decode(packet)
			if generation == nil or time == nil or entries == nil or not acceptEpoch(generation) then return end
			for _, entry in entries do receive(entry.Id, entry.Revision, time, entry.Pose, entry.Scale) end
		end)
	end)
end

return UnitMotionController
