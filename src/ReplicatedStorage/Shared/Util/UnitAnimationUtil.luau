--!strict
--[[
	UnitAnimationUtil
	역할: 유닛 모델의 UnitState에 맞는 애니메이션 재생.
]]

type UnitState = "Idle" | "Moving" | "Attacking" | "Dead"

local UnitAnimationUtil = {}

local activeTracks: { [Model]: AnimationTrack } = {}

local STATE_ANIMATION_ATTRIBUTES: { [UnitState]: string } = {
	Idle = "Anim_Idle",
	Moving = "Anim_Walk",
	Attacking = "Anim_Attack",
	Dead = "Anim_Death",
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

function UnitAnimationUtil.playStateAnimation(unitModel: Model, unitState: UnitState): AnimationTrack?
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

	track.Looped = unitState ~= "Dead"
	track.Priority = Enum.AnimationPriority.Idle
	track:Play()
	activeTracks[unitModel] = track

	return track
end

function UnitAnimationUtil.playIdleAnimation(unitModel: Model): AnimationTrack?
	return UnitAnimationUtil.playStateAnimation(unitModel, "Idle")
end

return UnitAnimationUtil
