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
-- Walk 애니 기본 재생 속도 기준 (UnitData.Speed=10 과 MovementService 기본 이동 속도)
local REFERENCE_MOVE_SPEED = 10

-- Stunned 는 전용 클립이 없어 Idle 을 유지합니다.
local STATE_ANIMATION_ATTRIBUTES: { [Enums.UnitState]: string } = {
	Idle = "Anim_Idle",
	Moving = "Anim_Walk",
	Attacking = "Anim_Attack",
	Dead = "Anim_Death",
	Stunned = "Anim_Idle",
}

local function getAnimator(unitModel: Model): Animator?
	local humanoid = unitModel:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return nil
	end

	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator == nil then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end

	return animator
end

function UnitAnimationUtil.stopUnitAnimation(unitModel: Model)
	local track = activeTracks[unitModel]
	if track ~= nil then
		track:Stop()
		activeTracks[unitModel] = nil
	end
end

function UnitAnimationUtil.playStateAnimation(unitModel: Model, unitState: Enums.UnitState): AnimationTrack?
	local attributeName = STATE_ANIMATION_ATTRIBUTES[unitState]
	if attributeName == nil then
		return nil
	end

	local animationId = unitModel:GetAttribute(attributeName)
	if typeof(animationId) ~= "number" or animationId <= 0 then
		return nil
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
		warn(`[UnitAnimationUtil] Failed to load '{attributeName}' for '{unitModel.Name}'.`)
		return nil
	end

	track.Looped = unitState ~= "Dead" and unitState ~= "Attacking"
	track.Priority = if unitState == "Attacking" then Enum.AnimationPriority.Action else Enum.AnimationPriority.Idle

	track:Play()
	activeTracks[unitModel] = track

	-- Length 는 Play 이후에 확정되는 경우가 있어 재생 속도를 그 다음에 맞춥니다.
	local attackDuration = unitModel:GetAttribute("AttackDuration")
	if unitState == "Attacking" and typeof(attackDuration) == "number" and attackDuration > 0 then
		local length = track.Length
		if length > 0 then
			track:AdjustSpeed(length / attackDuration)
		else
			task.defer(function()
				if activeTracks[unitModel] ~= track then
					return
				end
				local deferredLength = track.Length
				if deferredLength > 0 then
					track:AdjustSpeed(deferredLength / attackDuration)
				end
			end)
		end
	elseif unitState == "Moving" then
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
