--!strict
--[[
	CameraController (Client)
	역할: 인게임 카메라를 기본 뷰로 시작하고, 줌·회전 입력을 받습니다.
	      리셋 시 지정된 기본 높이·각도로 되돌립니다.
	      Game Place 진입~결과 화면까지 지정 위치/각도로 고정하고,
	      속성 던전과 레이드는 그 고정을 끄고 ElementDungeonCamera 거리 안에서 줌합니다.
	      속성 던전 카메라는 캐릭터 Y -90 의 등 뒤에서 캐릭터를 봅니다.
	      레이드 카메라는 소환 위치에서 보스를 보는 캐릭터의 등 뒤에 섭니다.
	      마우스 휠·터치 스와이프로 FieldOfView 를 기본값 기준 +30% ~ -50% 줌합니다.
	      기본값보다 줌인하면 각도를 유지한 채 X·Z 가 로컬 캐릭터를 따라가고,
	      Y 는 FollowYOffset 만큼 내려갑니다.
	      줌인하지 않은 고정 카메라에서는 Area Distance 범위 안에서 캐릭터 Z 만큼
	      Camera/Focus Z 만 기존 Follow smoothing 으로 이동합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local MapLayoutUtil = require(Shared:WaitForChild("Util"):WaitForChild("MapLayoutUtil"))
local RaidLayout = require(Shared:WaitForChild("Util"):WaitForChild("RaidLayout"))
local LoadingInputLock = require(Shared:WaitForChild("LoadingInputLock"))

local player = Players.LocalPlayer

-- 인게임 시작 기본 뷰. 카메라는 캐릭터 뒤(+Z)에서 적 진영(-Z)을 봅니다.
local DEFAULT_HEIGHT = 45
local DEFAULT_PITCH_DEGREES = 50
local DEFAULT_YAW_DEGREES = 0
local DEFAULT_RADIUS = DEFAULT_HEIGHT / math.sin(math.rad(DEFAULT_PITCH_DEGREES))

local MIN_PITCH_DEGREES = 20
local MAX_PITCH_DEGREES = 80
local MIN_RADIUS = DEFAULT_RADIUS * 0.2
local MAX_RADIUS = DEFAULT_RADIUS * 2.4
local ZOOM_STEP = 0.12
local ROTATE_SENSITIVITY = 0.28
local TOUCH_ROTATE_SENSITIVITY = 0.35
local PHASE_VIEW_TWEEN_DURATION = 0.5
local PHASE_FOV_WHEEL_STEP = 1.5
local PHASE_FOV_SWIPE_SENSITIVITY = 0.04
local PHASE_FOLLOW_SMOOTH = 10
local PHASE_ZOOM_IN_FOV_EPSILON = 0.01

local CameraController = {}

local isInitialized = false
local followTarget: BasePart? = nil
local pitchDegrees = DEFAULT_PITCH_DEGREES
local yawDegrees = DEFAULT_YAW_DEGREES
local radius = DEFAULT_RADIUS
local isRotating = false
local activeTouches: { [InputObject]: boolean } = {}
local lastPinchDistance: number? = nil
local lastPinchAngle: number? = nil
local lastTouchPosition: Vector2? = nil
local lastTouchInput: InputObject? = nil
local isPlacementInputActive = false
local isInputLocked = false
local isMatchCameraLocked = false
local savedFieldOfView: number? = nil
local phaseFov: number? = nil
local phaseFollowXOffset = 0
local phaseFollowYOffset = 0
local phaseFollowZOffset = 0
local lastPhaseFollowClock: number? = nil
-- Phase 시작/AreaId 변경 시 한 번만 읽습니다. 카메라 루프에서는 이 값만 사용합니다.
local phaseAreaDistance = 0
local isPhaseAreaDistanceBound = false
local readyFovSweepStartClock: number? = nil
local readyFovSweepDuration = 0
local readyFovSweepStartPercent = 0
local readyFovSweepMidPercent = 0
local readyFovSweepRise = 0
local readyFovSweepFall = 0
local cameraTween: {
	StartPitch: number,
	StartYaw: number,
	StartRadius: number,
	StartClock: number,
	Duration: number,
}? = nil
local viewTween: {
	StartCFrame: CFrame,
	StartFov: number,
	StartClock: number,
	Duration: number,
	ToLocked: boolean,
}? = nil

local function getCamera(): Camera
	local currentCamera = Workspace.CurrentCamera
	if currentCamera == nil then
		error("[CameraController] CurrentCamera is nil.")
	end

	return currentCamera
end

local function getCharacterRoot(): BasePart?
	local character = player.Character
	if character == nil then
		return nil
	end

	return character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function getFocusPosition(): Vector3?
	local root = followTarget
	if root == nil then
		root = getCharacterRoot()
	end

	if root == nil then
		return nil
	end

	return root.Position
end

local function lerpDegrees(from: number, to: number, alpha: number): number
	local delta = (to - from + 180) % 360 - 180
	return from + delta * alpha
end

local defaultYawDegrees: () -> number

local function resetToDefaultValues()
	pitchDegrees = DEFAULT_PITCH_DEGREES
	yawDegrees = defaultYawDegrees()
	radius = DEFAULT_RADIUS
end

local function isSettingsModalOpen(): boolean
	local moduleScript = Controllers:FindFirstChild("SettingsController")
	if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
		return false
	end
	return require(moduleScript).isModalOpen()
end

local function setRotating(nextRotating: boolean)
	isRotating = nextRotating
	if isRotating then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end
end

local function releasePointer()
	setRotating(false)
	table.clear(activeTouches)
	lastTouchInput = nil
	lastTouchPosition = nil
	lastPinchDistance = nil
	lastPinchAngle = nil
end

function CameraController.releasePointer()
	releasePointer()
end

local function matchAreaType(): string?
	local matchState = MapLayoutUtil.getMatchState()
	if matchState == nil then
		return nil
	end
	local areaId = matchState:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" then
		return nil
	end
	local area = AreaData.getArea(areaId)
	return if area ~= nil then area.AreaType else nil
end

local function isElementDungeonMatch(): boolean
	return matchAreaType() == Enums.AreaType.Element
end

local function isRaidMatch(): boolean
	return matchAreaType() == Enums.AreaType.Raid
end

local function isFreeCameraMatch(): boolean
	local areaType = matchAreaType()
	return areaType == Enums.AreaType.Element or areaType == Enums.AreaType.Raid
end

local function raidCameraYawDegrees(): number?
	local slot = player:GetAttribute("RaidSlot")
	if typeof(slot) ~= "number" then
		slot = IngameConstants.Raid.ActiveSlot
	end
	local summon = MapLayoutUtil.getRaidUserSummon(slot)
	local boss = MapLayoutUtil.getRaidBossPart()
	if summon == nil or boss == nil then
		return nil
	end
	return RaidLayout.cameraYawBehind(summon.Position, boss.Position)
end

function defaultYawDegrees(): number
	if isRaidMatch() then
		return raidCameraYawDegrees() or DEFAULT_YAW_DEGREES
	end
	if isElementDungeonMatch() then
		return IngameConstants.ElementDungeonCamera.CharacterYawDegrees
	end
	return DEFAULT_YAW_DEGREES
end

local function getOrbitRadiusLimits(): (number, number)
	if isFreeCameraMatch() then
		local zoom = IngameConstants.ElementDungeonCamera
		return zoom.ZoomInMax, zoom.ZoomOutMax
	end

	return MIN_RADIUS, MAX_RADIUS
end

local function clampOrbitRadius()
	local minRadius, maxRadius = getOrbitRadiusLimits()
	radius = math.clamp(radius, minRadius, maxRadius)
end

local savedMinZoomDistance: number? = nil
local savedMaxZoomDistance: number? = nil
local elementBehindApplied = false

-- Scriptable 궤도 줌과 플레이어 줌 한계를 같은 5, 20 으로 맞춥니다.
local function syncElementZoomDistance()
	local zoom = IngameConstants.ElementDungeonCamera
	if isFreeCameraMatch() then
		if savedMinZoomDistance == nil then
			savedMinZoomDistance = player.CameraMinZoomDistance
			savedMaxZoomDistance = player.CameraMaxZoomDistance
		end
		if player.CameraMaxZoomDistance ~= zoom.ZoomOutMax then
			player.CameraMaxZoomDistance = zoom.ZoomOutMax
		end
		if player.CameraMinZoomDistance ~= zoom.ZoomInMax then
			player.CameraMinZoomDistance = zoom.ZoomInMax
		end
		return
	end

	if savedMinZoomDistance == nil or savedMaxZoomDistance == nil then
		return
	end
	player.CameraMaxZoomDistance = savedMaxZoomDistance
	player.CameraMinZoomDistance = savedMinZoomDistance
	savedMinZoomDistance = nil
	savedMaxZoomDistance = nil
end

local function isPhaseCameraLocked(): boolean
	if isFreeCameraMatch() then
		return false
	end

	local matchState = MapLayoutUtil.getMatchState()
	if matchState ~= nil then
		local matchPhase = matchState:GetAttribute("MatchPhase")
		if matchPhase == Enums.MatchPhase.Preparation
			or matchPhase == Enums.MatchPhase.Playing
			or matchPhase == Enums.MatchPhase.Ended
		then
			return true
		end
	end

	return MapLayoutUtil.isMapPhaseActive()
end

local function isCameraViewLocked(): boolean
	return isPhaseCameraLocked() or viewTween ~= nil
end

local function syncPhaseBaseFovFromViewport(activeCamera: Camera)
	local viewportSize = activeCamera.ViewportSize
	local previousBase = IngameConstants.PhaseCamera.FieldOfView
	IngameConstants.applyPhaseCameraFieldOfView(viewportSize)
	local nextBase = IngameConstants.PhaseCamera.FieldOfView
	if phaseFov == nil or previousBase <= 0 or previousBase == nextBase then
		return
	end

	phaseFov = nextBase * (phaseFov / previousBase)
end

local function getPhaseBaseFov(): number
	return IngameConstants.PhaseCamera.FieldOfView
end

-- 앞 절반은 Ease-Out, 뒤 절반은 Ease-In. 비율은 시작 시 캐시한 값을 사용합니다.
local function updateReadyFovSweep()
	local startClock = readyFovSweepStartClock
	if startClock == nil then
		return
	end

	local duration = readyFovSweepDuration
	local alpha = if duration <= 0 then 1 else (os.clock() - startClock) / duration
	local percent
	if alpha <= 0.5 then
		local inverse = 1 - alpha * 2
		percent = readyFovSweepStartPercent + readyFovSweepRise * (1 - inverse * inverse)
	elseif alpha >= 1 then
		percent = readyFovSweepMidPercent + readyFovSweepFall
	else
		local u = alpha * 2 - 1
		percent = readyFovSweepMidPercent + readyFovSweepFall * (u * u)
	end

	phaseFov = getPhaseBaseFov() * (1 + percent)
	if alpha >= 1 then
		readyFovSweepStartClock = nil
	end
end

local function getPhaseMinFov(): number
	return getPhaseBaseFov() * (1 + IngameConstants.PhaseCamera.FovChangeMinPercent)
end

local function getPhaseMaxFov(): number
	return getPhaseBaseFov() * (1 + IngameConstants.PhaseCamera.FovChangeMaxPercent)
end

local function getClampedPhaseFov(): number
	updateReadyFovSweep()
	local minFov = getPhaseMinFov()
	local maxFov = getPhaseMaxFov()
	local current = phaseFov
	if current == nil then
		current = getPhaseBaseFov()
	end
	phaseFov = math.clamp(current, minFov, maxFov)
	return phaseFov :: number
end

local function refreshPhaseAreaDistance()
	local matchState = MapLayoutUtil.getMatchState()
	if matchState == nil then
		phaseAreaDistance = 0
		return
	end

	local areaId = matchState:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" then
		phaseAreaDistance = 0
		return
	end

	local area = AreaData.getArea(areaId)
	local distance = if area ~= nil then area.Distance or 0 else 0
	phaseAreaDistance = math.max(distance, 0)
end

local function bindPhaseAreaDistance(matchState: Folder)
	if isPhaseAreaDistanceBound then
		return
	end

	isPhaseAreaDistanceBound = true
	matchState:GetAttributeChangedSignal("AreaId"):Connect(refreshPhaseAreaDistance)
	refreshPhaseAreaDistance()
end

local function watchPhaseAreaDistance()
	local existing = ReplicatedStorage:FindFirstChild("MatchState")
	if existing ~= nil and existing:IsA("Folder") then
		bindPhaseAreaDistance(existing)
		return
	end

	ReplicatedStorage.ChildAdded:Connect(function(child)
		if child.Name == "MatchState" and child:IsA("Folder") then
			bindPhaseAreaDistance(child)
		end
	end)
end

local function isPhaseZoomedIn(): boolean
	return getClampedPhaseFov() < getPhaseBaseFov() - PHASE_ZOOM_IN_FOV_EPSILON
end

-- Zoom-In 은 기존처럼 X·Z 를 따라가고, 그 외 고정 카메라는 Distance 범위의 Z 만 이동합니다.
local function computePhaseFollowTarget(): (number, number)
	local zoomedIn = isPhaseZoomedIn()
	if not zoomedIn and phaseAreaDistance <= 0 then
		return 0, 0
	end

	local focus = getFocusPosition()
	if focus == nil then
		if zoomedIn then
			return 0, 0
		end
		return phaseFollowXOffset, phaseFollowZOffset
	end

	local phaseCamera = IngameConstants.PhaseCamera
	local lockZ = phaseCamera.PhaseZ[1]
	if zoomedIn then
		local desiredZ = 0
		if lockZ ~= nil then
			desiredZ = focus.Z - lockZ
		end
		return focus.X - phaseCamera.CenterX, desiredZ
	end

	if lockZ == nil then
		return 0, 0
	end

	return 0, math.clamp(focus.Z - lockZ, -phaseAreaDistance, phaseAreaDistance)
end

local function resetPhaseFov()
	refreshPhaseAreaDistance()
	phaseFov = getPhaseBaseFov()
	phaseFollowXOffset = 0
	phaseFollowYOffset = 0
	phaseFollowZOffset = 0
	local desiredX, desiredZ = computePhaseFollowTarget()
	phaseFollowXOffset = desiredX
	phaseFollowZOffset = desiredZ
	lastPhaseFollowClock = nil
end

local function updatePhaseFollowOffset()
	local now = os.clock()
	local last = lastPhaseFollowClock
	lastPhaseFollowClock = now
	local dt = if last ~= nil then math.clamp(now - last, 0, 0.1) else 1 / 60

	local desiredX, desiredZ = computePhaseFollowTarget()
	local desiredY = if isPhaseZoomedIn() then IngameConstants.PhaseCamera.FollowYOffset else 0
	local matchState = MapLayoutUtil.getMatchState()
	local matchPhase = if matchState ~= nil then matchState:GetAttribute("MatchPhase") else nil
	if matchPhase == Enums.MatchPhase.Preparation then
		phaseFollowXOffset = desiredX
		phaseFollowYOffset = desiredY
		phaseFollowZOffset = desiredZ
		return
	end
	local alpha = 1 - math.exp(-PHASE_FOLLOW_SMOOTH * dt)
	phaseFollowXOffset += (desiredX - phaseFollowXOffset) * alpha
	phaseFollowYOffset += (desiredY - phaseFollowYOffset) * alpha
	phaseFollowZOffset += (desiredZ - phaseFollowZOffset) * alpha
end

local function canAdjustPhaseFov(): boolean
	return isPhaseCameraLocked() and viewTween == nil and not isInputLocked
end

local function applyPhaseFovDelta(deltaFov: number)
	if not canAdjustPhaseFov() then
		return
	end
	phaseFov = math.clamp(getClampedPhaseFov() + deltaFov, getPhaseMinFov(), getPhaseMaxFov())
end

local function restoreSavedFieldOfView(activeCamera: Camera)
	if savedFieldOfView == nil then
		return
	end
	activeCamera.FieldOfView = savedFieldOfView
	savedFieldOfView = nil
end

local function startViewTween(toLocked: boolean)
	local activeCamera = getCamera()
	viewTween = {
		StartCFrame = activeCamera.CFrame,
		StartFov = activeCamera.FieldOfView,
		StartClock = os.clock(),
		Duration = PHASE_VIEW_TWEEN_DURATION,
		ToLocked = toLocked,
	}
end

local function getOrbitCFrame(): CFrame?
	local focus = getFocusPosition()
	if focus == nil then
		return nil
	end

	local pitch = math.rad(pitchDegrees)
	local yaw = math.rad(yawDegrees)
	local offset = Vector3.new(
		math.sin(yaw) * math.cos(pitch),
		math.sin(pitch),
		math.cos(yaw) * math.cos(pitch)
	) * radius

	return CFrame.lookAt(focus + offset, focus)
end

local function getPhaseFollowZ(_phase: number): number?
	local phaseCamera = IngameConstants.PhaseCamera
	return phaseCamera.PhaseZ[1]
end

local function getPhaseLockCFrame(phase: number): CFrame?
	local phaseCamera = IngameConstants.PhaseCamera
	local followZ = getPhaseFollowZ(phase)
	if followZ == nil then
		return nil
	end

	updatePhaseFollowOffset()
	followZ += phaseFollowZOffset
	local cameraPosition = Vector3.new(phaseCamera.CameraX + phaseFollowXOffset, phaseCamera.CameraY + phaseFollowYOffset, followZ)
	local focusPosition = Vector3.new(phaseCamera.FocusX + phaseFollowXOffset, phaseCamera.FocusY + phaseFollowYOffset, followZ)
	return CFrame.lookAt(cameraPosition, focusPosition)
end

local function getViewTweenAlpha(): number
	local tween = viewTween
	if tween == nil then
		return 1
	end
	if tween.Duration <= 0 then
		return 1
	end
	return math.clamp((os.clock() - tween.StartClock) / tween.Duration, 0, 1)
end

local function syncPhaseCameraLock(): number?
	local locked = isPhaseCameraLocked()
	if locked == isMatchCameraLocked then
		return if locked then 1 else nil
	end

	local wasLocked = isMatchCameraLocked
	isMatchCameraLocked = locked
	if locked then
		cameraTween = nil
		setRotating(false)
		table.clear(activeTouches)
		lastPinchDistance = nil
		lastPinchAngle = nil
		lastTouchPosition = nil
		lastTouchInput = nil
		resetPhaseFov()
		startViewTween(true)
		return 1
	end

	if wasLocked then
		cameraTween = nil
		viewTween = nil
		phaseFov = nil
		phaseFollowXOffset = 0
		phaseFollowYOffset = 0
		phaseFollowZOffset = 0
		readyFovSweepStartClock = nil
		lastPhaseFollowClock = nil
	end

	return nil
end

local function stepCameraTween()
	local tween = cameraTween
	if tween == nil then
		return
	end

	local alpha = if tween.Duration <= 0
		then 1
		else math.clamp((os.clock() - tween.StartClock) / tween.Duration, 0, 1)
	local eased = 1 - (1 - alpha) * (1 - alpha)
	pitchDegrees = tween.StartPitch + (DEFAULT_PITCH_DEGREES - tween.StartPitch) * eased
	yawDegrees = lerpDegrees(tween.StartYaw, defaultYawDegrees(), eased)
	radius = tween.StartRadius + (DEFAULT_RADIUS - tween.StartRadius) * eased
	if alpha >= 1 then
		resetToDefaultValues()
		cameraTween = nil
	end
end

local function applyCamera()
	local activeCamera = getCamera()
	syncPhaseBaseFovFromViewport(activeCamera)

	syncElementZoomDistance()
	if isRaidMatch() then
		if not elementBehindApplied then
			local raidYaw = raidCameraYawDegrees()
			if raidYaw ~= nil then
				elementBehindApplied = true
				yawDegrees = raidYaw
			end
		end
	elseif isElementDungeonMatch() then
		if not elementBehindApplied then
			elementBehindApplied = true
			yawDegrees = defaultYawDegrees()
		end
	else
		elementBehindApplied = false
	end
	local lockedPhase = syncPhaseCameraLock()
	if lockedPhase == nil then
		stepCameraTween()
		clampOrbitRadius()
	end

	local targetCFrame: CFrame? = nil
	local targetFov: number? = nil
	if lockedPhase ~= nil then
		targetCFrame = getPhaseLockCFrame(lockedPhase)
		targetFov = getClampedPhaseFov()
	else
		targetCFrame = getOrbitCFrame()
		targetFov = savedFieldOfView
	end
	if targetCFrame == nil then
		return
	end

	activeCamera.CameraType = Enum.CameraType.Scriptable
	activeCamera.CameraSubject = nil

	if lockedPhase ~= nil and savedFieldOfView == nil then
		savedFieldOfView = activeCamera.FieldOfView
	end

	local tween = viewTween
	local alpha = getViewTweenAlpha()
	if tween ~= nil and alpha < 1 then
		local eased = 1 - (1 - alpha) * (1 - alpha)
		activeCamera.CFrame = tween.StartCFrame:Lerp(targetCFrame, eased)
		if targetFov ~= nil then
			activeCamera.FieldOfView = tween.StartFov + (targetFov - tween.StartFov) * eased
		end
		return
	end

	activeCamera.CFrame = targetCFrame
	if lockedPhase ~= nil then
		activeCamera.FieldOfView = getClampedPhaseFov()
	elseif tween ~= nil then
		restoreSavedFieldOfView(activeCamera)
	end
	viewTween = nil
end

local function applyZoom(scrollSteps: number)
	if isCameraViewLocked() then
		return
	end
	local zoomFactor = 1 - scrollSteps * ZOOM_STEP
	local minRadius, maxRadius = getOrbitRadiusLimits()
	radius = math.clamp(radius * zoomFactor, minRadius, maxRadius)
	applyCamera()
end

local function applyRotate(deltaPixels: Vector2, sensitivity: number)
	if isCameraViewLocked() then
		return
	end
	yawDegrees -= deltaPixels.X * sensitivity
	pitchDegrees = math.clamp(pitchDegrees + deltaPixels.Y * sensitivity, MIN_PITCH_DEGREES, MAX_PITCH_DEGREES)
	applyCamera()
end

local function countTouches(): number
	local count = 0
	for _ in activeTouches do
		count += 1
	end
	return count
end

local function getTouchPositions(): { Vector2 }
	local positions = {}
	for input in activeTouches do
		table.insert(positions, Vector2.new(input.Position.X, input.Position.Y))
	end
	return positions
end

local function onCharacterAdded(character: Model)
	local root = character:WaitForChild("HumanoidRootPart") :: BasePart
	followTarget = root

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.CameraOffset = Vector3.zero
	end

	resetToDefaultValues()
	applyCamera()
end

local function beginTouch(input: InputObject)
	if isPlacementInputActive then
		return
	end
	activeTouches[input] = true
	if countTouches() == 1 then
		lastTouchInput = input
		lastTouchPosition = Vector2.new(input.Position.X, input.Position.Y)
	else
		lastTouchInput = nil
		lastTouchPosition = nil
	end
end

local function bindInput()
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if LoadingInputLock.isLocked() then
			return
		end
		if isSettingsModalOpen() then
			releasePointer()
			return
		end
		if isInputLocked or gameProcessed then
			return
		end

		if isPhaseCameraLocked() then
			if input.UserInputType == Enum.UserInputType.Touch then
				beginTouch(input)
			end
			return
		end

		if isCameraViewLocked() then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			setRotating(true)
		elseif input.UserInputType == Enum.UserInputType.Touch then
			beginTouch(input)
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			setRotating(false)
		elseif input.UserInputType == Enum.UserInputType.Touch then
			activeTouches[input] = nil
			if input == lastTouchInput then
				lastTouchInput = nil
				lastTouchPosition = nil
			end
			if countTouches() < 2 then
				lastPinchDistance = nil
				lastPinchAngle = nil
			end
		end
	end)

	UserInputService.InputChanged:Connect(function(input, gameProcessed)
		if LoadingInputLock.isLocked() then
			return
		end
		if isSettingsModalOpen() then
			releasePointer()
			return
		end
		if isInputLocked then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseWheel then
			if isPhaseCameraLocked() then
				applyPhaseFovDelta(-input.Position.Z * PHASE_FOV_WHEEL_STEP)
				applyCamera()
			elseif not isCameraViewLocked() then
				applyZoom(input.Position.Z)
			end
			return
		end

		if gameProcessed then
			return
		end

		if isPhaseCameraLocked() then
			if isPlacementInputActive then
				return
			end
			if input.UserInputType ~= Enum.UserInputType.Touch or activeTouches[input] == nil then
				return
			end
			if lastTouchInput == input and lastTouchPosition ~= nil and countTouches() == 1 then
				local current = Vector2.new(input.Position.X, input.Position.Y)
				applyPhaseFovDelta((current.Y - lastTouchPosition.Y) * PHASE_FOV_SWIPE_SENSITIVITY)
				lastTouchPosition = current
				applyCamera()
			end
			return
		end

		if isCameraViewLocked() then
			return
		end

		if isRotating and input.UserInputType == Enum.UserInputType.MouseMovement then
			applyRotate(Vector2.new(input.Delta.X, input.Delta.Y), ROTATE_SENSITIVITY)
			return
		end

		if input.UserInputType ~= Enum.UserInputType.Touch or activeTouches[input] == nil then
			return
		end
		if isPlacementInputActive then
			return
		end

		local positions = getTouchPositions()
		if #positions >= 2 then
			local delta = positions[1] - positions[2]
			local distance = delta.Magnitude
			local angle = math.atan2(delta.Y, delta.X)

			if lastPinchDistance ~= nil and lastPinchDistance > 0 then
				local minRadius, maxRadius = getOrbitRadiusLimits()
				radius = math.clamp(radius * (lastPinchDistance / distance), minRadius, maxRadius)
			end
			if lastPinchAngle ~= nil then
				yawDegrees += math.deg(angle - lastPinchAngle)
			end

			lastPinchDistance = distance
			lastPinchAngle = angle
			applyCamera()
			return
		end

		if lastTouchInput == input and lastTouchPosition ~= nil then
			local current = Vector2.new(input.Position.X, input.Position.Y)
			applyRotate(current - lastTouchPosition, TOUCH_ROTATE_SENSITIVITY)
			lastTouchPosition = current
		end
	end)
end

function CameraController.resetToDefault()
	if isInputLocked or isCameraViewLocked() then
		return
	end
	cameraTween = nil
	resetToDefaultValues()
	applyCamera()
end

function CameraController.playReadyFovSweep()
	local phaseCamera = IngameConstants.PhaseCamera
	local percents = phaseCamera.ReadyFovSweepPercents
	local startPercent = percents[1] or 0
	local midPercent = percents[2] or startPercent
	local endPercent = percents[3] or midPercent
	readyFovSweepStartPercent = startPercent
	readyFovSweepMidPercent = midPercent
	readyFovSweepRise = midPercent - startPercent
	readyFovSweepFall = endPercent - midPercent
	readyFovSweepDuration = phaseCamera.ReadyFovSweepSeconds
	readyFovSweepStartClock = os.clock()
	phaseFov = getPhaseBaseFov() * (1 + startPercent)
end

function CameraController.setInputLocked(isLocked: boolean)
	isInputLocked = isLocked
	if isLocked then
		setRotating(false)
		table.clear(activeTouches)
		lastPinchDistance = nil
		lastPinchAngle = nil
		lastTouchPosition = nil
		lastTouchInput = nil
	end
end

function CameraController.isPhaseLocked(): boolean
	return isCameraViewLocked()
end

function CameraController.setPlacementInputActive(isActive: boolean)
	isPlacementInputActive = isActive
	if isActive then
		table.clear(activeTouches)
		lastPinchDistance = nil
		lastPinchAngle = nil
		lastTouchPosition = nil
		lastTouchInput = nil
	end
end

function CameraController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	resetToDefaultValues()
	bindInput()
	watchPhaseAreaDistance()

	RunService:BindToRenderStep("IngameCamera", Enum.RenderPriority.Camera.Value + 1, applyCamera)

	player.CharacterAdded:Connect(onCharacterAdded)
	player.CharacterRemoving:Connect(function()
		followTarget = nil
	end)

	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(applyCamera)

	if player.Character then
		onCharacterAdded(player.Character)
	end
end

return CameraController
