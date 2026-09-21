--!strict
--[[
	SoundManager
	역할: 클라이언트 BGM / SFX 재생을 담당합니다.

	최적화:
	  - SFX 키별 Sound 인스턴스 풀 (재사용)
	  - 동일 SFX 동시 재생 수 제한 (voice stealing)
	  - 짧은 cooldown 으로 같은 프레임 대량 호출을 흡수
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))

local SoundManager = {}

type SfxOptions = {
	Position: Vector3?,
	Volume: number?,
	PlaybackSpeed: number?,
}

type ActiveVoice = {
	Sound: Sound,
	Emitter: BasePart?,
	StartedAt: number,
	EndedConnection: RBXScriptConnection?,
}

type SfxPool = {
	Idle: { ActiveVoice },
	Active: { ActiveVoice },
	LastPlayClock: number,
}

local localPlayer = Players.LocalPlayer
local pools: { [string]: SfxPool } = {}
local bgmSound: Sound? = nil
local poolFolder: Folder? = nil
local trackedHealth: { [Model]: number } = {}
local isInitialized = false
local bgmVolume = Constants.Sound.BgmVolume
local sfxVolume = Constants.Sound.SfxVolume

local function getPoolFolder(): Folder
	if poolFolder ~= nil and poolFolder.Parent ~= nil then
		return poolFolder
	end

	local parent = localPlayer:FindFirstChildOfClass("PlayerGui")
	if parent == nil then
		parent = localPlayer:WaitForChild("PlayerGui", 10)
	end

	local existing = if parent ~= nil then parent:FindFirstChild("SoundManagerPool") else nil
	if existing ~= nil and existing:IsA("Folder") then
		poolFolder = existing
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "SoundManagerPool"
	folder.Parent = parent or SoundService
	poolFolder = folder
	return folder
end

local function getWorldFolder(): Folder
	local existing = Workspace:FindFirstChild("ClientSounds")
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "ClientSounds"
	folder.Parent = Workspace
	return folder
end

local function resolveSoundId(soundKey: string): string?
	local ids = Constants.Sound.Ids
	local assetId: number? = nil
	if soundKey == "BgmMatch" then
		assetId = ids.BgmMatch
	elseif soundKey == "UnitHit" then
		assetId = ids.UnitHit
	end

	if assetId == nil or assetId <= 0 then
		return nil
	end

	return `rbxassetid://{assetId}`
end

local function getOrCreatePool(soundKey: string): SfxPool
	local pool = pools[soundKey]
	if pool ~= nil then
		return pool
	end

	pool = {
		Idle = {},
		Active = {},
		LastPlayClock = -math.huge,
	}
	pools[soundKey] = pool
	return pool
end

local function disconnectVoice(voice: ActiveVoice)
	if voice.EndedConnection ~= nil then
		voice.EndedConnection:Disconnect()
		voice.EndedConnection = nil
	end
end

local function recycleVoice(soundKey: string, voice: ActiveVoice)
	disconnectVoice(voice)

	local pool = pools[soundKey]
	if pool == nil then
		return
	end

	for index, active in pool.Active do
		if active == voice then
			table.remove(pool.Active, index)
			break
		end
	end

	voice.Sound:Stop()
	voice.Sound.TimePosition = 0
	if voice.Emitter ~= nil then
		voice.Emitter.Parent = getPoolFolder()
		voice.Emitter.CFrame = CFrame.new()
	end

	table.insert(pool.Idle, voice)
end

local function createVoice(soundKey: string, soundId: string, useEmitter: boolean): ActiveVoice
	local sound = Instance.new("Sound")
	sound.Name = soundKey
	sound.SoundId = soundId
	sound.Volume = sfxVolume
	sound.RollOffMode = Enum.RollOffMode.InverseTapered
	sound.RollOffMaxDistance = 80
	sound.RollOffMinDistance = 8

	local emitter: BasePart? = nil
	if useEmitter then
		local part = Instance.new("Part")
		part.Name = `{soundKey}_Emitter`
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Transparency = 1
		part.Size = Vector3.new(0.2, 0.2, 0.2)
		part.Parent = getPoolFolder()
		sound.Parent = part
		emitter = part
	else
		sound.Parent = getPoolFolder()
	end

	return {
		Sound = sound,
		Emitter = emitter,
		StartedAt = 0,
		EndedConnection = nil,
	}
end

local function acquireVoice(soundKey: string, soundId: string): ActiveVoice?
	local pool = getOrCreatePool(soundKey)
	local maxConcurrent = Constants.Sound.MaxConcurrentSfx

	local voice = table.remove(pool.Idle)
	if voice == nil and #pool.Active < maxConcurrent then
		voice = createVoice(soundKey, soundId, true)
	end

	if voice == nil then
		if #pool.Active == 0 then
			return nil
		end

		-- Voice stealing: 가장 오래 재생 중인 인스턴스를 재사용
		local stolenVoice: ActiveVoice = pool.Active[1]
		for _, active in pool.Active do
			if active.StartedAt < stolenVoice.StartedAt then
				stolenVoice = active
			end
		end
		disconnectVoice(stolenVoice)
		stolenVoice.Sound:Stop()
		stolenVoice.Sound.TimePosition = 0

		for index, active in pool.Active do
			if active == stolenVoice then
				table.remove(pool.Active, index)
				break
			end
		end
		voice = stolenVoice
	end

	table.insert(pool.Active, voice :: ActiveVoice)
	return voice :: ActiveVoice
end

local function ensureBgmSound(): Sound
	if bgmSound ~= nil and bgmSound.Parent ~= nil then
		return bgmSound
	end

	local sound = Instance.new("Sound")
	sound.Name = "BGM"
	sound.Looped = true
	sound.Volume = bgmVolume
	sound.Parent = SoundService
	bgmSound = sound
	return sound
end

function SoundManager.playBgm(soundKey: string, fadeInSeconds: number?)
	local soundId = resolveSoundId(soundKey)
	if soundId == nil then
		warn(`[SoundManager] Missing BGM asset for '{soundKey}'.`)
		return
	end

	local sound = ensureBgmSound()
	if sound.SoundId == soundId and sound.IsPlaying then
		return
	end

	sound.SoundId = soundId
	sound.Volume = 0
	sound:Play()

	local targetVolume = bgmVolume
	local duration = fadeInSeconds or 0.5
	if duration <= 0 then
		sound.Volume = targetVolume
		return
	end

	task.spawn(function()
		local elapsed = 0
		while elapsed < duration and sound.Parent ~= nil and sound.SoundId == soundId do
			elapsed += task.wait()
			sound.Volume = targetVolume * math.clamp(elapsed / duration, 0, 1)
		end
		if sound.Parent ~= nil and sound.SoundId == soundId then
			sound.Volume = targetVolume
		end
	end)
end

function SoundManager.stopBgm(fadeOutSeconds: number?)
	local sound = bgmSound
	if sound == nil then
		return
	end

	local duration = fadeOutSeconds or 0.3
	if duration <= 0 or not sound.IsPlaying then
		sound:Stop()
		return
	end

	task.spawn(function()
		local startVolume = sound.Volume
		local elapsed = 0
		while elapsed < duration and sound.Parent ~= nil and sound.IsPlaying do
			elapsed += task.wait()
			sound.Volume = startVolume * (1 - math.clamp(elapsed / duration, 0, 1))
		end
		if sound.Parent ~= nil then
			sound:Stop()
			sound.Volume = bgmVolume
		end
	end)
end

function SoundManager.setBgmVolume(volume: number)
	bgmVolume = math.clamp(volume, 0, 1)
	if bgmSound ~= nil then
		bgmSound.Volume = bgmVolume
	end
end

function SoundManager.setSfxVolume(volume: number)
	sfxVolume = math.clamp(volume, 0, 1)
end

--[[
	동일 SFX 가 짧은 시간에 여러 번 호출되어도:
	  1) cooldown 안이면 재생을 생략해 폭주를 막고
	  2) MaxConcurrentSfx 개까지만 실제 Sound 인스턴스를 사용하며
	  3) 초과 시 가장 오래된 재생을 재사용합니다.
]]
function SoundManager.playSfx(soundKey: string, options: SfxOptions?)
	local soundId = resolveSoundId(soundKey)
	if soundId == nil then
		return
	end

	local pool = getOrCreatePool(soundKey)
	local now = os.clock()
	if now - pool.LastPlayClock < Constants.Sound.SfxCooldownSeconds then
		return
	end
	pool.LastPlayClock = now

	local useEmitter = options ~= nil and options.Position ~= nil
	local voice = acquireVoice(soundKey, soundId)
	if voice == nil then
		return
	end

	local sound = voice.Sound
	sound.SoundId = soundId
	sound.Volume = if options ~= nil and options.Volume ~= nil then options.Volume else sfxVolume
	sound.PlaybackSpeed = if options ~= nil and options.PlaybackSpeed ~= nil
		then options.PlaybackSpeed
		else 1

	if useEmitter and voice.Emitter ~= nil and options ~= nil and options.Position ~= nil then
		voice.Emitter.Parent = getWorldFolder()
		voice.Emitter.CFrame = CFrame.new(options.Position)
	elseif voice.Emitter ~= nil then
		-- 위치 없는 SFX 는 로컬 2D 로 재생 (PlayerGui 풀)
		voice.Emitter.Parent = getPoolFolder()
	end

	voice.StartedAt = now
	disconnectVoice(voice)
	voice.EndedConnection = sound.Ended:Connect(function()
		recycleVoice(soundKey, voice)
	end)

	sound:Play()
end

function SoundManager.playUnitHit(position: Vector3?)
	SoundManager.playSfx("UnitHit", {
		Position = position,
	})
end

local function getModelWorldPosition(model: Model): Vector3?
	local head = model:FindFirstChild("Head")
	if head ~= nil and head:IsA("BasePart") then
		return head.Position
	end

	local root = model:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root.Position
	end

	local ok, pivot = pcall(function()
		return model:GetPivot().Position
	end)
	if ok then
		return pivot
	end

	return nil
end

local function onUnitHealthChanged(model: Model)
	local healthValue = model:GetAttribute("Health")
	if typeof(healthValue) ~= "number" then
		return
	end

	local previous = trackedHealth[model]
	trackedHealth[model] = healthValue

	if previous == nil then
		return
	end

	if healthValue < previous then
		SoundManager.playUnitHit(getModelWorldPosition(model))
	end
end

local function trackUnitModel(model: Model)
	if trackedHealth[model] ~= nil then
		return
	end

	local healthValue = model:GetAttribute("Health")
	trackedHealth[model] = if typeof(healthValue) == "number" then healthValue else 0

	model:GetAttributeChangedSignal("Health"):Connect(function()
		onUnitHealthChanged(model)
	end)

	model.Destroying:Connect(function()
		trackedHealth[model] = nil
	end)
end

local function watchUnitsFolder(unitsFolder: Folder)
	for _, child in unitsFolder:GetChildren() do
		if child:IsA("Model") then
			trackUnitModel(child)
		end
	end

	unitsFolder.ChildAdded:Connect(function(child)
		if child:IsA("Model") then
			trackUnitModel(child)
		end
	end)
end

function SoundManager.init()
	if isInitialized then
		return
	end
	isInitialized = true

	getPoolFolder()

	local existingFolder = Workspace:FindFirstChild("Units")
	if existingFolder ~= nil and existingFolder:IsA("Folder") then
		watchUnitsFolder(existingFolder)
	end

	Workspace.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Folder") and child.Name == "Units" then
			watchUnitsFolder(child)
		end
	end)
end

return SoundManager
