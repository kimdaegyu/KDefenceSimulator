--!strict
--[[
	AreaEntrancePadController (Client)
	역할: Workspace.Areas.Area1~Area12 의 AreaBase.Force 발판 표면을
	      이 플레이어의 일반 지역 진행에 맞게 칠합니다.
	      완료는 지역명 간판과 같은 판정입니다.
	      색과 빛은 이 클라이언트에만 있고, 충돌·입장 트리거는 바꾸지 않습니다.
]]

local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")

local AreaData = require(Data:WaitForChild("AreaData"))
local AreaEntranceStyle = require(Shared:WaitForChild("AreaEntranceStyle"))
local AreaLiberation = require(Shared:WaitForChild("AreaLiberation"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))

local AREAS_FOLDER_NAME = "Areas"
local BASE_NAMES = { "AreaBase", "Base" }
local FORCE_NAME = "Force"
local WAIT_SECONDS = 15
local CURRENT_AREA_COLOR = Color3.fromRGB(98, 234, 212)

local TRANSITION = TweenInfo.new(AreaEntranceStyle.TransitionSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

type EntranceState = AreaLiberation.EntranceState

type Runtime = {
	areaId: number,
	part: BasePart,
	area: AreaData.AreaStats,
	state: EntranceState?,
	colorTween: Tween?,
	lightTween: Tween?,
	light: PointLight?,
	connections: { RBXScriptConnection },
}

local AreaEntrancePadController = {}

local isInitialized = false
local runtimes: { [number]: Runtime } = {}
local watchedFolders: { [Instance]: boolean } = {}

local function areaIdFromFolderName(name: string): number?
	local matched = string.match(name, "^Area(%d+)$")
	if matched == nil then
		return nil
	end

	return AreaLiberation.readAreaId(tonumber(matched))
end

local function findBase(folder: Instance): Instance?
	for _, baseName in BASE_NAMES do
		local base = folder:FindFirstChild(baseName)
		if base ~= nil then
			return base
		end
	end

	return nil
end

-- Force 가 Part 이면 그 표면만, Model 이면 직접 자식 중 가장 큰 Part 만 고릅니다.
local function resolveSurface(force: Instance): BasePart?
	if force:IsA("BasePart") then
		return force
	end

	if not force:IsA("Model") then
		return nil
	end

	if force.PrimaryPart ~= nil then
		return force.PrimaryPart
	end

	local best: BasePart? = nil
	local bestVolume = -1
	for _, child in force:GetChildren() do
		if child:IsA("BasePart") then
			local volume = child.Size.X * child.Size.Y * child.Size.Z
			if volume > bestVolume then
				best = child
				bestVolume = volume
			end
		end
	end

	return best
end

local function colorFor(area: AreaData.AreaStats, state: EntranceState, areaId: number): Color3
	if AreaProgress.getLobbyFacingAreaId(PlayerDataController.get()) == areaId then
		return CURRENT_AREA_COLOR
	end
	if state == "Locked" then
		return area.EntranceLockedColor
	end
	if state == "Cleared" then
		return area.EntranceClearedColor
	end
	return area.EntranceAvailableColor
end

local function cancelTweens(runtime: Runtime)
	if runtime.colorTween ~= nil then
		runtime.colorTween:Cancel()
		runtime.colorTween = nil
	end
	if runtime.lightTween ~= nil then
		runtime.lightTween:Cancel()
		runtime.lightTween = nil
	end
end

local function wantsGlow(): boolean
	return not SettingsController.getEffective().ReducedVFX
end

local function ensureGlow(runtime: Runtime): PointLight
	local existing = runtime.light
	if existing ~= nil and existing.Parent ~= nil then
		return existing
	end

	local light = Instance.new("PointLight")
	light.Name = AreaEntranceStyle.GlowName
	light.Shadows = false
	light.Range = AreaEntranceStyle.GlowRange
	light.Brightness = 0
	light.Enabled = false
	light.Parent = runtime.part
	runtime.light = light
	return light
end

local function applyGlow(runtime: Runtime, state: EntranceState, color: Color3, animate: boolean)
	local show = state == "Cleared" and wantsGlow()
	local light = if show or runtime.light ~= nil then ensureGlow(runtime) else nil
	if light == nil then
		return
	end

	local brightness = if show then AreaEntranceStyle.GlowBrightness else 0
	if not animate then
		light.Color = color
		light.Brightness = brightness
		light.Enabled = show
		return
	end

	light.Enabled = true
	light.Color = color
	local tween = TweenService:Create(light, TRANSITION, { Brightness = brightness })
	runtime.lightTween = tween
	tween.Completed:Connect(function(playback)
		if runtime.lightTween ~= tween or playback ~= Enum.PlaybackState.Completed then
			return
		end
		runtime.lightTween = nil
		if runtime.state ~= "Cleared" or not wantsGlow() then
			light.Enabled = false
			light.Brightness = 0
		end
	end)
	tween:Play()
end

local function applyColor(runtime: Runtime, color: Color3, animate: boolean)
	cancelTweens(runtime)
	if not animate then
		runtime.part.Color = color
		return
	end

	local tween = TweenService:Create(runtime.part, TRANSITION, { Color = color })
	runtime.colorTween = tween
	tween.Completed:Connect(function()
		if runtime.colorTween == tween then
			runtime.colorTween = nil
		end
	end)
	tween:Play()
end

local function syncRuntime(runtime: Runtime)
	if runtime.part.Parent == nil then
		return
	end

	local data = PlayerDataController.get()
	local state = AreaLiberation.getEntranceState(data, runtime.areaId)
	if state == nil then
		return
	end

	local color = colorFor(runtime.area, state, runtime.areaId)
	local first = runtime.state == nil
	if runtime.state == state then
		applyGlow(runtime, state, color, false)
		return
	end

	runtime.state = state
	applyColor(runtime, color, not first)
	applyGlow(runtime, state, color, not first)
end

local function unbind(areaId: number, runtime: Runtime)
	cancelTweens(runtime)
	for _, connection in runtime.connections do
		connection:Disconnect()
	end
	table.clear(runtime.connections)
	if runtime.light ~= nil then
		runtime.light:Destroy()
		runtime.light = nil
	end
	if runtimes[areaId] == runtime then
		runtimes[areaId] = nil
	end
end

local function bindSurface(areaId: number, surface: BasePart)
	local existing = runtimes[areaId]
	if existing ~= nil and existing.part == surface and surface.Parent ~= nil then
		syncRuntime(existing)
		return
	end
	if existing ~= nil then
		unbind(areaId, existing)
	end

	local area = AreaData.getArea(areaId)
	if area == nil then
		return
	end

	local runtime: Runtime = {
		areaId = areaId,
		part = surface,
		area = area,
		state = nil,
		colorTween = nil,
		lightTween = nil,
		light = nil,
		connections = {},
	}

	table.insert(
		runtime.connections,
		surface.Destroying:Connect(function()
			unbind(areaId, runtime)
		end)
	)
	runtimes[areaId] = runtime
	syncRuntime(runtime)
end

local function bindFolder(folder: Instance)
	local areaId = areaIdFromFolderName(folder.Name)
	if areaId == nil then
		return
	end

	local base = findBase(folder)
	if base == nil then
		return
	end

	local force = base:FindFirstChild(FORCE_NAME)
	if force == nil then
		return
	end

	local surface = resolveSurface(force)
	if surface == nil then
		return
	end

	bindSurface(areaId, surface)
end

local function watchFolder(folder: Instance)
	if watchedFolders[folder] then
		bindFolder(folder)
		return
	end
	watchedFolders[folder] = true
	bindFolder(folder)

	local function watchBase(base: Instance)
		base.ChildAdded:Connect(function(child)
			if child.Name == FORCE_NAME then
				bindFolder(folder)
				child.ChildAdded:Connect(function()
					bindFolder(folder)
				end)
			end
		end)
		local force = base:FindFirstChild(FORCE_NAME)
		if force ~= nil and force:IsA("Model") then
			force.ChildAdded:Connect(function()
				bindFolder(folder)
			end)
		end
	end

	local base = findBase(folder)
	if base ~= nil then
		watchBase(base)
	end

	folder.ChildAdded:Connect(function(child)
		for _, baseName in BASE_NAMES do
			if child.Name == baseName then
				watchBase(child)
				bindFolder(folder)
				return
			end
		end
	end)
	folder.Destroying:Connect(function()
		watchedFolders[folder] = nil
	end)
end

local function syncAll()
	for _, runtime in runtimes do
		syncRuntime(runtime)
	end
end

function AreaEntrancePadController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	PlayerDataController.onChanged(function()
		syncAll()
	end)
	SettingsController.onEffectiveChanged(function()
		syncAll()
	end)

	task.spawn(function()
		local areasFolder = Workspace:WaitForChild(AREAS_FOLDER_NAME, WAIT_SECONDS)
		if areasFolder == nil then
			return
		end

		for _, child in areasFolder:GetChildren() do
			watchFolder(child)
		end
		areasFolder.ChildAdded:Connect(watchFolder)
	end)
end

return AreaEntrancePadController
