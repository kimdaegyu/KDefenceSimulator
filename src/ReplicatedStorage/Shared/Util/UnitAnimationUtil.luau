--!strict
--[[
	UnitAnimationUtil
	역할: 유닛 모델의 UnitState에 맞는 애니메이션 재생.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))

local UnitAnimationUtil = {}

local activeTracks: { [Model]: AnimationTrack } = {}
local activeTrackStates: { [Model]: Enums.UnitState } = {}
type PistolPose = {
	Shoulder: Motor6D,
	Elbow: Motor6D?,
	ShoulderC0: CFrame,
	ElbowC0: CFrame?,
	Token: number,
}
local activePistolPoses: { [Model]: PistolPose } = {}
local nextPoseToken = 0

-- Walk 애니 기본 재생 속도 기준 (UnitData.Speed=10 과 MovementService 기본 이동 속도)
local REFERENCE_MOVE_SPEED = 10
local PISTOL_POSE_DURATION = 0.58
local PISTOL_RAISE_TIME = 0.25
local PISTOL_KICK_TIME = 0.42

-- Stunned 는 전용 클립이 없어 Idle 을 유지합니다.
local STATE_ANIMATION_ATTRIBUTES: { [Enums.UnitState]: string } = {
	Idle = "Anim_Idle",
	Moving = "Anim_Walk",
	Attacking = "Anim_Attack",
	Dead = "Anim_Death",
	Stunned = "Anim_Idle",
}

local failedAnimationIds: { [number]: boolean } = {}

local function getAnimator(unitModel: Model): Animator?
	local humanoid = unitModel:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return nil
	end

	local animators: { Animator } = {}
	for _, child in humanoid:GetChildren() do
		if child:IsA("Animator") then
			table.insert(animators, child)
		end
	end

	if #animators > 0 then
		for i = 2, #animators do
			animators[i]:Destroy()
		end
		return animators[1]
	end

	local animator = Instance.new("Animator")
	animator.Parent = humanoid
	return animator
end

local function restorePistolPose(unitModel: Model)
	local pose = activePistolPoses[unitModel]
	if pose == nil then
		return
	end

	activePistolPoses[unitModel] = nil
	if pose.Shoulder.Parent ~= nil then
		pose.Shoulder.C0 = pose.ShoulderC0
	end
	if pose.Elbow ~= nil and pose.Elbow.Parent ~= nil and pose.ElbowC0 ~= nil then
		pose.Elbow.C0 = pose.ElbowC0
	end
end

local function playPistolShotPose(unitModel: Model)
	if unitModel:GetAttribute("ProjectileID") ~= "Bullet" then
		return
	end

	restorePistolPose(unitModel)

	local shoulderInstance = unitModel:FindFirstChild("RightShoulder", true)
	if shoulderInstance == nil or not shoulderInstance:IsA("Motor6D") then
		return
	end
	local shoulder = shoulderInstance :: Motor6D

	local elbowInstance = unitModel:FindFirstChild("RightElbow", true)
	local elbow = if elbowInstance ~= nil and elbowInstance:IsA("Motor6D")
		then elbowInstance :: Motor6D
		else nil

	nextPoseToken += 1
	local pose: PistolPose = {
		Shoulder = shoulder,
		Elbow = elbow,
		ShoulderC0 = shoulder.C0,
		ElbowC0 = if elbow ~= nil then elbow.C0 else nil,
		Token = nextPoseToken,
	}
	activePistolPoses[unitModel] = pose

	local aimOffset = CFrame.Angles(math.rad(82), 0, math.rad(-6))
	local kickOffset = CFrame.Angles(math.rad(65), 0, math.rad(-9))
	local elbowAim = CFrame.Angles(math.rad(-8), 0, 0)
	local elbowKick = CFrame.Angles(math.rad(-20), 0, 0)
	local startedAt = os.clock()

	task.spawn(function()
		while activePistolPoses[unitModel] == pose do
			local elapsed = os.clock() - startedAt
			if elapsed >= PISTOL_POSE_DURATION then
				break
			end

			local shoulderOffset: CFrame
			local elbowOffset: CFrame
			if elapsed < PISTOL_RAISE_TIME then
				local alpha = elapsed / PISTOL_RAISE_TIME
				shoulderOffset = CFrame.new():Lerp(aimOffset, alpha)
				elbowOffset = CFrame.new():Lerp(elbowAim, alpha)
			elseif elapsed < PISTOL_KICK_TIME then
				local alpha = (elapsed - PISTOL_RAISE_TIME) / (PISTOL_KICK_TIME - PISTOL_RAISE_TIME)
				shoulderOffset = aimOffset:Lerp(kickOffset, alpha)
				elbowOffset = elbowAim:Lerp(elbowKick, alpha)
			else
				local alpha = (elapsed - PISTOL_KICK_TIME) / (PISTOL_POSE_DURATION - PISTOL_KICK_TIME)
				shoulderOffset = kickOffset:Lerp(CFrame.new(), alpha)
				elbowOffset = elbowKick:Lerp(CFrame.new(), alpha)
			end

			shoulder.C0 = pose.ShoulderC0 * shoulderOffset
			if elbow ~= nil and pose.ElbowC0 ~= nil then
				elbow.C0 = pose.ElbowC0 * elbowOffset
			end
			task.wait()
		end

		if activePistolPoses[unitModel] == pose then
			restorePistolPose(unitModel)
		end
	end)
end

function UnitAnimationUtil.stopUnitAnimation(unitModel: Model)
	restorePistolPose(unitModel)

	local track = activeTracks[unitModel]
	if track ~= nil then
		track:Stop()
		activeTracks[unitModel] = nil
	end
	activeTrackStates[unitModel] = nil
end

function UnitAnimationUtil.isPlaying(unitModel: Model): boolean
	local track = activeTracks[unitModel]
	return track ~= nil and track.IsPlaying
end

function UnitAnimationUtil.getActiveState(unitModel: Model): Enums.UnitState?
	return activeTrackStates[unitModel]
end

function UnitAnimationUtil.playStateAnimation(unitModel: Model, unitState: Enums.UnitState): AnimationTrack?
	local attributeName = STATE_ANIMATION_ATTRIBUTES[unitState]
	if attributeName == nil then
		return nil
	end

	local animationId = unitModel:GetAttribute(attributeName)
	if typeof(animationId) ~= "number" or animationId <= 0 or failedAnimationIds[animationId] then
		return nil
	end

	local currentTrack = activeTracks[unitModel]
	local currentState = activeTrackStates[unitModel]
	-- 같은 Looped 상태(Moving, Idle)이고 이미 재생 중이면 불필요한 재로드를 방지합니다.
	if currentTrack ~= nil and currentTrack.IsPlaying and currentState == unitState and unitState ~= "Attacking" then
		if unitState == "Moving" then
			local moveSpeed = unitModel:GetAttribute("MoveSpeed")
			if typeof(moveSpeed) == "number" and moveSpeed > 0 then
				local walkSpeedScale = moveSpeed / REFERENCE_MOVE_SPEED
				currentTrack:AdjustSpeed(walkSpeedScale)
			end
		end
		return currentTrack
	end

	local animator = getAnimator(unitModel)
	if animator == nil then
		return nil
	end

	UnitAnimationUtil.stopUnitAnimation(unitModel)

	local animation = Instance.new("Animation")
	animation.AnimationId = `rbxassetid://{animationId}`

	local success, track = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	animation:Destroy()

	if not success or track == nil then
		failedAnimationIds[animationId] = true
		warn(`[UnitAnimationUtil] Failed to load '{attributeName}' for '{unitModel.Name}'.`)
		return nil
	end

	-- 공격 클립은 한 번만 재생하고 AttackSwing 때 다시 시작합니다.
	-- Lunge 계열 클립을 반복시키면 마지막 키프레임 비중이 커져 고정 포즈처럼 보입니다.
	track.Looped = unitState ~= "Dead" and unitState ~= "Attacking"
	track.Priority = if unitState == "Attacking" then Enum.AnimationPriority.Action4 else Enum.AnimationPriority.Idle

	track:Play()
	activeTracks[unitModel] = track
	activeTrackStates[unitModel] = unitState
	if unitState == "Attacking" then
		playPistolShotPose(unitModel)
	end

	if unitState == "Moving" then
		local moveSpeed = unitModel:GetAttribute("MoveSpeed")
		if typeof(moveSpeed) == "number" and moveSpeed > 0 then
			local walkSpeedScale = moveSpeed / REFERENCE_MOVE_SPEED
			track:AdjustSpeed(walkSpeedScale)
		end
	end

	return track
end

function UnitAnimationUtil.playIdleAnimation(unitModel: Model): AnimationTrack?
	return UnitAnimationUtil.playStateAnimation(unitModel, "Idle")
end

return UnitAnimationUtil
