--!strict
--[[
	R15RigUtil
	역할: 표준 R15 Motor6D 조인트 검증·Humanoid 설정 (서버 전용).
	      R15 Mesh Avatar(2016) 생성 시 조인트 C0/C1 은 CreateHumanoidModelFromDescription
	      결과를 유지하고, 누락된 Motor6D 만 보정합니다.
	      클라이언트는 서버에서 구성된 리그가 복제되므로 이 모듈을 호출하지 않습니다.
]]

export type JointDefinition = {
	Name: string,
	Part0Name: string,
	Part1Name: string,
	-- 누락 Motor 생성 시에만 사용하는 폴백 (Mesh Avatar 기존 조인트는 덮어쓰지 않음)
	C0: CFrame,
	C1: CFrame,
}

local R15RigUtil = {}

local STANDARD_R15_JOINTS: { JointDefinition } = {
	{
		Name = "RootJoint",
		Part0Name = "HumanoidRootPart",
		Part1Name = "LowerTorso",
		C0 = CFrame.new(),
		C1 = CFrame.new(),
	},
	{
		Name = "Waist",
		Part0Name = "LowerTorso",
		Part1Name = "UpperTorso",
		C0 = CFrame.new(0, 0.2, 0),
		C1 = CFrame.new(0, -0.8, 0),
	},
	{
		Name = "Neck",
		Part0Name = "UpperTorso",
		Part1Name = "Head",
		C0 = CFrame.new(0, 1, 0),
		C1 = CFrame.new(0, -0.5, 0),
	},
	{
		Name = "LeftShoulder",
		Part0Name = "UpperTorso",
		Part1Name = "LeftUpperArm",
		C0 = CFrame.new(-1, 0.5, 0),
		C1 = CFrame.new(0.5, 0.5, 0),
	},
	{
		Name = "RightShoulder",
		Part0Name = "UpperTorso",
		Part1Name = "RightUpperArm",
		C0 = CFrame.new(1, 0.5, 0),
		C1 = CFrame.new(-0.5, 0.5, 0),
	},
	{
		Name = "LeftElbow",
		Part0Name = "LeftUpperArm",
		Part1Name = "LeftLowerArm",
		C0 = CFrame.new(0, -0.4, 0),
		C1 = CFrame.new(0, 0.4, 0),
	},
	{
		Name = "RightElbow",
		Part0Name = "RightUpperArm",
		Part1Name = "RightLowerArm",
		C0 = CFrame.new(0, -0.4, 0),
		C1 = CFrame.new(0, 0.4, 0),
	},
	{
		Name = "LeftWrist",
		Part0Name = "LeftLowerArm",
		Part1Name = "LeftHand",
		C0 = CFrame.new(0, -0.4, 0),
		C1 = CFrame.new(0, 0.2, 0),
	},
	{
		Name = "RightWrist",
		Part0Name = "RightLowerArm",
		Part1Name = "RightHand",
		C0 = CFrame.new(0, -0.4, 0),
		C1 = CFrame.new(0, 0.2, 0),
	},
	{
		Name = "LeftHip",
		Part0Name = "LowerTorso",
		Part1Name = "LeftUpperLeg",
		C0 = CFrame.new(-0.5, -1, 0),
		C1 = CFrame.new(0, 0.6, 0),
	},
	{
		Name = "RightHip",
		Part0Name = "LowerTorso",
		Part1Name = "RightUpperLeg",
		C0 = CFrame.new(0.5, -1, 0),
		C1 = CFrame.new(0, 0.6, 0),
	},
	{
		Name = "LeftKnee",
		Part0Name = "LeftUpperLeg",
		Part1Name = "LeftLowerLeg",
		C0 = CFrame.new(0, -0.4, 0),
		C1 = CFrame.new(0, 0.4, 0),
	},
	{
		Name = "RightKnee",
		Part0Name = "RightUpperLeg",
		Part1Name = "RightLowerLeg",
		C0 = CFrame.new(0, -0.4, 0),
		C1 = CFrame.new(0, 0.4, 0),
	},
	{
		Name = "LeftAnkle",
		Part0Name = "LeftLowerLeg",
		Part1Name = "LeftFoot",
		C0 = CFrame.new(0, -0.4, 0),
		C1 = CFrame.new(0, 0.2, 0),
	},
	{
		Name = "RightAnkle",
		Part0Name = "RightLowerLeg",
		Part1Name = "RightFoot",
		C0 = CFrame.new(0, -0.4, 0),
		C1 = CFrame.new(0, 0.2, 0),
	},
}

local function ensureMotor6D(model: Model, joint: JointDefinition): boolean
	local part0 = model:FindFirstChild(joint.Part0Name)
	local part1 = model:FindFirstChild(joint.Part1Name)

	if part0 == nil or not part0:IsA("BasePart") then
		return false
	end

	if part1 == nil or not part1:IsA("BasePart") then
		return false
	end

	-- R15 생성기와 Avatar Setup 은 뿌리 관절을 "Root" 로 만듭니다. 이름이 달라도 같은 두 파트를 잇는 모터가 있으면 그대로 씁니다.
	-- 같은 두 파트에 모터를 하나 더 만들면 LowerTorso 를 서로 다른 높이로 당겨 유닛이 뜨거나 가라앉습니다.
	local pair: { Motor6D } = {}
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Motor6D") and descendant.Part0 == part0 and descendant.Part1 == part1 then
			table.insert(pair, descendant)
		end
	end
	local keep: Motor6D? = nil
	for _, candidate in pair do
		if candidate.Name ~= joint.Name and candidate:GetAttribute("FallbackJoint") ~= true then
			keep = candidate
			break
		end
	end
	if keep ~= nil then
		for _, other in pair do
			if other ~= keep then
				other:Destroy()
			end
		end
		return true
	end

	local motor = part1:FindFirstChild(joint.Name)
	if motor ~= nil and motor:IsA("Motor6D") then
		local motor6D = motor :: Motor6D
		-- Mesh Avatar 등 생성기 조인트는 C0/C1 을 유지하고 Part 연결만 보정합니다.
		if motor6D.Part0 ~= part0 then
			motor6D.Part0 = part0
		end
		if motor6D.Part1 ~= part1 then
			motor6D.Part1 = part1
		end
		return true
	end

	if motor ~= nil then
		motor:Destroy()
	end

	local created = Instance.new("Motor6D")
	created.Name = joint.Name
	created.Part0 = part0
	created.Part1 = part1
	created.C0 = joint.C0
	created.C1 = joint.C1
	created:SetAttribute("FallbackJoint", true)
	created.Parent = part1

	return true
end

local function configureUnitHumanoid(humanoid: Humanoid)
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.AutoRotate = false
	humanoid.EvaluateStateMachine = false
	humanoid.BreakJointsOnDeath = false
	humanoid.PlatformStand = true

	local animator: Animator? = nil
	for _, child in humanoid:GetChildren() do
		if child:IsA("Animator") then
			if animator == nil then
				animator = child
			else
				-- Avatar Setup 원본에 중복 Animator가 있어도 클라이언트/서버가 같은 하나만 사용하도록 합니다.
				child:Destroy()
			end
		end
	end

	if animator == nil then
		local created = Instance.new("Animator")
		created.Parent = humanoid
		animator = created
	end
end

function R15RigUtil.ensureMotor6DJoints(model: Model): boolean
	local rootPart = model:FindFirstChild("HumanoidRootPart")
	if rootPart and rootPart:IsA("BasePart") then
		model.PrimaryPart = rootPart
	end

	local allValid = true
	for _, joint in STANDARD_R15_JOINTS do
		if not ensureMotor6D(model, joint) then
			allValid = false
		end
	end

	return allValid
end

function R15RigUtil.ensureR15Rig(model: Model): boolean
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		warn(`[R15RigUtil] Humanoid not found in model '{model.Name}'.`)
		return false
	end

	configureUnitHumanoid(humanoid)

	local jointsValid = R15RigUtil.ensureMotor6DJoints(model)
	if not jointsValid then
		warn(`[R15RigUtil] Incomplete R15 joints for model '{model.Name}'.`)
	end

	return jointsValid
end

return R15RigUtil
