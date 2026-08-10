--!strict
--[[
	UnitFaceUtil
	역할: Dynamic Head 표정 적용.
	      UnitModelData.FaceID 를 Face AnimationTrack 으로 재생합니다.

	FaceControls 속성은 PluginSecurity 로 보호되어 게임 스크립트에서 직접 쓸 수 없습니다.
]]

local UnitFaceUtil = {}

local HEAD_WAIT_TIMEOUT = 10
local activeFaceTracks: { [Model]: AnimationTrack } = {}
local warnedMissingFaceIds: { [Model]: boolean } = {}

local function getAnimator(unitModel: Model): Animator?
	local humanoid = unitModel:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return nil
	end

	local existingAnimator = humanoid:FindFirstChildOfClass("Animator")
	if existingAnimator then
		return existingAnimator
	end

	local animator = Instance.new("Animator")
	animator.Parent = humanoid
	return animator
end

function UnitFaceUtil.stopSmileExpression(unitModel: Model)
	local track = activeFaceTracks[unitModel]
	if track then
		track:Stop()
		activeFaceTracks[unitModel] = nil
	end

	warnedMissingFaceIds[unitModel] = nil
end

function UnitFaceUtil.applySmileExpression(unitModel: Model)
	local faceId = unitModel:GetAttribute("FaceID")
	if typeof(faceId) ~= "number" or faceId <= 0 then
		if not warnedMissingFaceIds[unitModel] then
			warnedMissingFaceIds[unitModel] = true
			warn(`[UnitFaceUtil] FaceID attribute is missing or invalid for '{unitModel.Name}'.`)
		end
		return
	end

	local animationId = faceId

	local head = unitModel:WaitForChild("Head", HEAD_WAIT_TIMEOUT)
	if head == nil or not head:IsA("MeshPart") then
		return
	end

	if head:FindFirstChildOfClass("FaceControls") == nil then
		return
	end

	local animator = getAnimator(unitModel)
	if animator == nil then
		return
	end

	UnitFaceUtil.stopSmileExpression(unitModel)

	local animation = Instance.new("Animation")
	animation.AnimationId = `rbxassetid://{animationId}`

	local success, loadedTrack = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	animation:Destroy()

	if not success then
		warn(`[UnitFaceUtil] Failed to load smile face animation ({animationId}): {loadedTrack}`)
		return
	end

	local track = loadedTrack :: AnimationTrack
	track.Looped = true
	track.Priority = Enum.AnimationPriority.Action
	track:Play()

	activeFaceTracks[unitModel] = track
	print(`[UnitFaceUtil] Playing face animation ({animationId}) on '{unitModel.Name}'.`)
end

return UnitFaceUtil
