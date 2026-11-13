--!strict
--[[
	SoundManager
	역할: 클라이언트 BGM / SFX 재생.
	      음원과 볼륨·피치·거리 설정은 SoundDataSheet 에서 읽고, AssetId 를 코드에 두지 않습니다.

	SFX voice 는 행 Id + SpatialMode 풀로 재사용합니다.
	전역 활성 32, 인스턴스 64, BGM 은 별도 2트랙입니다.
	Raid 전투음만 RaidSoundPolicy 의 동시 재생, SoundKey 간격, 볼륨 배율을 사용합니다.
]]

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local SoundVoiceBudget = require(Shared:WaitForChild("Util"):WaitForChild("SoundVoiceBudget"))
local RaidSoundPolicy = require(Shared:WaitForChild("Util"):WaitForChild("RaidSoundPolicy"))
local BossRules = require(Shared:WaitForChild("Util"):WaitForChild("BossRules"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local BossGradeData = require(Shared:WaitForChild("Data"):WaitForChild("BossGradeData"))
local UnitData = require(Shared:WaitForChild("Data"):WaitForChild("UnitData"))
local UnitModelData = require(Shared:WaitForChild("Data"):WaitForChild("UnitModelData"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

type PlayerData = PlayerDataSchema.PlayerData

type SfxOptions = {
	Position: Vector3?,
	Volume: number?,
	PlaybackSpeed: number?,
	UnitId: number?,
	Dangerous: boolean?,
	AreaStrike: boolean?,
	AttackId: string?,
	AttackerInstanceId: number?,
	AttackSwing: number?,
	HitSource: string?,
}

type SoundRow = {
	Id: number,
	SoundKey: string,
	UnitIds: { number },
	Category: string,
	SpatialMode: string,
	AssetId: string,
	Volume: number,
	PlaybackSpeedMin: number,
	PlaybackSpeedMax: number,
	Looped: boolean,
	Cooldown: number,
	MaxConcurrent: number,
	Priority: number,
	RollOffMinDistance: number,
	RollOffMaxDistance: number,
	FadeIn: number,
	FadeOut: number,
	MaxDuration: number,
	Enabled: boolean,
}

type Voice = {
	Sound: Sound,
	Emitter: BasePart?,
	Generation: number,
	RowId: number,
	PoolKey: string,
	Priority: number,
	StartedAt: number,
	Category: string,
	EndedConnection: RBXScriptConnection?,
	LoadedConnection: RBXScriptConnection?,
	Tween: Tween?,
}

type VoicePool = {
	Idle: { Voice },
	Active: { Voice },
}

type ModelBinding = {
	Connections: { RBXScriptConnection },
	LastSwing: number,
	SilentSummon: boolean,
	AttackWatch: RBXScriptConnection?,
}

type BgmSlot = {
	Sound: Sound,
	Token: number,
	RowId: number?,
	FadeOut: number,
	Tween: Tween?,
	LoadedConnection: RBXScriptConnection?,
}

local MAX_ACTIVE_SFX = 32
local MAX_SFX_INSTANCES = 64
local LOAD_TIMEOUT_SECONDS = 5
local PRELOAD_BATCH_SIZE = 4
local TOWER_DANGER_ENTER = 0.25
local TOWER_DANGER_REARM = 0.35

local IMPACT_ROW_BY_ELEMENT: { [string]: number } = {
	None = 20,
	Fire = 24,
	Water = 25,
	Lightning = 26,
	Nature = 27,
	Earth = 28,
	Light = 29,
	Dark = 30,
}

local SoundManager = {}

local localPlayer = Players.LocalPlayer
local isInitialized = false
local soundDataModule: any = nil
local userBgm = 1
local userSfx = 1
local activeCount = 0
local instanceCount = 0
local preloadToken = 0
local sessionId = 0
local bgmTransition = 0
local activeBgmSlot = 1
local activeBgmRowId: number? = nil
local currentPhase: string? = nil
local lastAppliedPhase: string? = nil
local clickGeneration = 0
local bgmPlace: "Lobby" | "Game" = "Lobby"
local feverThread: thread? = nil
local feverCueThread: thread? = nil

local groups: { [string]: SoundGroup } = {}
local pools: { [string]: VoicePool } = {}
local lastPlayClock: { [number]: number } = {}
local lastPlayByKey: { [string]: number } = {}
local raidPolicyActive = false
local duckState = RaidSoundPolicy.createDuck()
local duckSerial = 0
local duckTween: Tween? = nil
local duckCompleted: RBXScriptConnection? = nil
local hitClaims = RaidSoundPolicy.createClaims()
local predictedHits = RaidSoundPolicy.createLinks()
local serverHits = RaidSoundPolicy.createLinks()
local failedAssets: { [string]: boolean } = {}
local warnedKeys: { [string]: boolean } = {}
local preloadSounds: { [Sound]: boolean } = {}
local hitTokens: { [string]: boolean } = {}
local playedCues: { [string]: boolean } = {}
local seenInstanceIds: { [number]: boolean } = {}
local dangerState: { [number]: string } = {}
local modelBindings: { [Model]: ModelBinding } = {}
local connections: { RBXScriptConnection } = {}
local unitsConnections: { RBXScriptConnection } = {}
local matchState: Folder? = nil
local unitsFolder: Folder? = nil
local flat2D: Folder? = nil
local bgmSlots: { BgmSlot } = {}
local playerDataDisconnect: (() -> ())? = nil

local playResolved: (SoundRow, SfxOptions?, boolean) -> boolean
local retireVoice: (Voice, number) -> ()

local function warnOnce(key: string, message: string)
	if warnedKeys[key] == true then
		return
	end
	warnedKeys[key] = true
	warn(message)
end

local function logGameSfx(row: SoundRow)
	if bgmPlace ~= "Game" then
		return
	end
	-- print(`[SoundManager] SFX key={row.SoundKey} category={row.Category} id={row.Id}`)
end

local function poolKey(rowId: number, spatialMode: string): string
	return `{rowId}:{spatialMode}`
end

local function getPool(key: string): VoicePool
	local pool = pools[key]
	if pool ~= nil then
		return pool
	end

	pool = {
		Idle = {},
		Active = {},
	}
	pools[key] = pool
	return pool
end

local function listenerPosition(): Vector3?
	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		return camera.CFrame.Position
	end

	local character = if localPlayer ~= nil then localPlayer.Character else nil
	if character == nil then
		return nil
	end

	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root.Position
	end

	return nil
end

local function get2DFolder(): Folder
	if flat2D ~= nil and flat2D.Parent ~= nil then
		return flat2D
	end

	local existing = SoundService:FindFirstChild("SoundManager2D")
	if existing ~= nil and existing:IsA("Folder") then
		flat2D = existing
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "SoundManager2D"
	folder.Parent = SoundService
	flat2D = folder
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

-- 시트 거리는 유닛 옆의 리스너를 기준으로 합니다.
-- 인게임 카메라는 전장 위에서 멀리 있으므로, 그 거리에서는 소리가 전부 사라집니다.
local function worldHearing(row: SoundRow, position: Vector3): (number, number, boolean)
	local listener = listenerPosition()
	local sheetSpan = math.max(40, row.RollOffMaxDistance - row.RollOffMinDistance)
	if listener == nil then
		return row.RollOffMinDistance, row.RollOffMaxDistance, false
	end

	local camera = IngameConstants.PhaseCamera
	local rigDistance = Vector3.new(camera.CameraX - camera.FocusX, camera.CameraY - camera.FocusY, 0).Magnitude
	local minDistance = math.max(row.RollOffMinDistance, rigDistance * 2)
	local maxDistance = math.max(row.RollOffMaxDistance, minDistance + math.max(sheetSpan, rigDistance * 5))
	local distance = (listener - position).Magnitude
	return minDistance, maxDistance, distance > maxDistance
end

local function ensureGroup(name: string, parent: Instance): SoundGroup
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing:IsA("SoundGroup") then
		groups[name] = existing
		return existing
	end

	local group = Instance.new("SoundGroup")
	group.Name = name
	group.Parent = parent
	groups[name] = group
	return group
end

local function ensureGroups()
	local master = ensureGroup("Master", SoundService)
	ensureGroup("BGM", master)
	ensureGroup("UI", master)
	ensureGroup("System", master)
	local combat = ensureGroup("Combat", master)
	ensureGroup("CombatBed", combat)
	ensureGroup("CombatAlert", combat)
	ensureGroup("BossSpawned", master)
end

local cueSounds: { [string]: Sound } = {}
local cueBaseVolume: { [string]: number } = {}
local cueLoadConnections: { [string]: RBXScriptConnection } = {}
local cuePlayToken: { [string]: number } = {}

local function sfxMultiplier(): number
	return Constants.Sound.SfxVolume * userSfx
end

local function applyCueVolumes()
	local multiplier = sfxMultiplier()
	for key, sound in cueSounds do
		local base = cueBaseVolume[key]
		if base ~= nil and sound.Parent ~= nil then
			sound.Volume = base * multiplier
		end
	end
end

local function applyGroupVolumes()
	if groups.Master ~= nil then
		groups.Master.Volume = 1
	end
	if groups.BGM ~= nil then
		groups.BGM.Volume = Constants.Sound.BgmVolume * userBgm
	end
	local sfxGroupVolume = Constants.Sound.SfxVolume * userSfx
	if groups.UI ~= nil then
		groups.UI.Volume = sfxGroupVolume
	end
	if groups.System ~= nil then
		groups.System.Volume = sfxGroupVolume
	end
	if groups.Combat ~= nil then
		groups.Combat.Volume = RaidSoundPolicy.combatGroupVolume(Constants.Sound.SfxVolume, userSfx, raidPolicyActive)
	end
	if groups.CombatAlert ~= nil then
		groups.CombatAlert.Volume = 1
	end
	if groups.CombatBed ~= nil and duckState.Phase == "Idle" then
		groups.CombatBed.Volume = 1
	end
	if groups.BossSpawned ~= nil then
		groups.BossSpawned.Volume = sfxGroupVolume
	end
	applyCueVolumes()
end

local function detachVoice(voice: Voice)
	if voice.EndedConnection ~= nil then
		voice.EndedConnection:Disconnect()
		voice.EndedConnection = nil
	end
	if voice.LoadedConnection ~= nil then
		voice.LoadedConnection:Disconnect()
		voice.LoadedConnection = nil
	end
	if voice.Tween ~= nil then
		voice.Tween:Cancel()
		voice.Tween = nil
	end
end

local function removeActive(voice: Voice)
	local pool = pools[voice.PoolKey]
	if pool == nil then
		return
	end

	for index, active in pool.Active do
		if active == voice then
			table.remove(pool.Active, index)
			activeCount = math.max(0, activeCount - 1)
			return
		end
	end
end

local function destroyVoiceInstance(voice: Voice)
	detachVoice(voice)
	voice.Generation += 1
	voice.Sound:Destroy()
	if voice.Emitter ~= nil then
		voice.Emitter:Destroy()
		voice.Emitter = nil
	end
	instanceCount = math.max(0, instanceCount - 1)
end

local function evictOneIdle(): boolean
	for _, pool in pools do
		local voice = table.remove(pool.Idle)
		if voice ~= nil then
			destroyVoiceInstance(voice)
			return true
		end
	end

	return false
end

local function createVoice(): Voice
	local sound = Instance.new("Sound")
	sound.Name = "SFX"
	sound.Parent = SoundService
	instanceCount += 1
	return {
		Sound = sound,
		Emitter = nil,
		Generation = 0,
		RowId = 0,
		PoolKey = "",
		Priority = 0,
		StartedAt = 0,
		Category = "Combat",
		EndedConnection = nil,
		LoadedConnection = nil,
		Tween = nil,
	}
end

local function collectActive(): ({ SoundVoiceBudget.VoiceRef }, { Voice })
	local refs = {}
	local voices = {}
	for _, pool in pools do
		for _, voice in pool.Active do
			table.insert(refs, {
				RowId = voice.RowId,
				Priority = voice.Priority,
				StartedAt = voice.StartedAt,
			})
			table.insert(voices, voice)
		end
	end
	return refs, voices
end

local function invalidateVoice(voice: Voice)
	voice.Generation += 1
	detachVoice(voice)
	if voice.Sound.Parent ~= nil then
		voice.Sound:Stop()
		voice.Sound.TimePosition = 0
	end
	removeActive(voice)
end

local function acquireVoice(row: SoundRow, admitPriority: number, combatCapped: boolean): Voice?
	local refs, voices = collectActive()
	if combatCapped then
		local combatRefs = {}
		local combatVoices = {}
		for index, voice in voices do
			if voice.Category == Enums.SoundCategory.Combat then
				table.insert(combatRefs, refs[index])
				table.insert(combatVoices, voice)
			end
		end
		refs = combatRefs
		voices = combatVoices
	end

	local cap = if combatCapped then RaidSoundPolicy.CombatVoiceCap else MAX_ACTIVE_SFX
	local decision = SoundVoiceBudget.admit(refs, {
		RowId = row.Id,
		Priority = admitPriority,
		StartedAt = os.clock(),
	}, cap, row.MaxConcurrent, combatCapped)

	if decision.Action == "drop" then
		return nil
	end

	if decision.Action == "steal" then
		local victimIndex = decision.VictimIndex
		if victimIndex == nil then
			return nil
		end
		local victim = voices[victimIndex]
		if victim == nil then
			return nil
		end
		invalidateVoice(victim)
		return victim
	end

	local pool = getPool(poolKey(row.Id, row.SpatialMode))
	local idle = table.remove(pool.Idle)
	if idle ~= nil then
		return idle
	end

	if instanceCount >= MAX_SFX_INSTANCES and not evictOneIdle() then
		return nil
	end

	return createVoice()
end

local function activateVoice(voice: Voice)
	local pool = getPool(voice.PoolKey)
	table.insert(pool.Active, voice)
	activeCount += 1
end

local function tweenVolume(sound: Sound, duration: number, target: number, onDone: (() -> ())?): Tween?
	if duration <= 0 then
		sound.Volume = target
		if onDone ~= nil then
			onDone()
		end
		return nil
	end

	local tween = TweenService:Create(sound, TweenInfo.new(duration, Enum.EasingStyle.Linear), {
		Volume = target,
	})
	tween.Completed:Connect(function(state)
		if state == Enum.PlaybackState.Completed and onDone ~= nil then
			onDone()
		end
	end)
	tween:Play()
	return tween
end

local function resolveVolume(row: SoundRow, override: number?): number
	if override == nil or override ~= override or override == math.huge or override == -math.huge then
		return row.Volume
	end

	return math.clamp(override, 0, 1)
end

local function resolveSpeed(row: SoundRow, override: number?): number
	if override ~= nil and override == override and override > 0 and override < math.huge then
		return override
	end

	if row.PlaybackSpeedMin == row.PlaybackSpeedMax then
		return row.PlaybackSpeedMin
	end

	return row.PlaybackSpeedMin + math.random() * (row.PlaybackSpeedMax - row.PlaybackSpeedMin)
end

local function assignVoice(
	voice: Voice,
	row: SoundRow,
	position: Vector3?,
	volume: number,
	speed: number,
	admitPriority: number,
	role: string
)
	voice.RowId = row.Id
	voice.PoolKey = poolKey(row.Id, row.SpatialMode)
	voice.Priority = admitPriority
	voice.Category = row.Category
	voice.StartedAt = os.clock()

	local sound = voice.Sound
	sound.Name = row.SoundKey
	sound.SoundId = row.AssetId
	sound.Looped = row.Looped == true
	sound.PlaybackSpeed = speed
	sound.TimePosition = 0
	local groupName = row.Category
	if row.Category == Enums.SoundCategory.Combat then
		groupName = if raidPolicyActive and role == "Danger" then "CombatAlert" else "CombatBed"
	end
	local group = groups[groupName]
	if group == nil then
		group = groups[row.Category]
	end
	if group ~= nil then
		sound.SoundGroup = group
	end

	if row.SpatialMode == Enums.SoundSpatialMode.World3D and position ~= nil then
		local emitter = voice.Emitter
		if emitter == nil then
			local part = Instance.new("Part")
			part.Name = "SoundEmitter"
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
			part.Transparency = 1
			part.Size = Vector3.new(0.2, 0.2, 0.2)
			voice.Emitter = part
			emitter = part
		end
		emitter.CFrame = CFrame.new(position)
		emitter.Parent = getWorldFolder()
		sound.Parent = emitter
		local minDistance, maxDistance = worldHearing(row, position)
		sound.RollOffMode = Enum.RollOffMode.InverseTapered
		sound.RollOffMinDistance = minDistance
		sound.RollOffMaxDistance = maxDistance
	else
		-- Global2D 는 거리 감쇠를 쓰지 않습니다. 최소 거리가 10이면
		-- SoundService 음이 원점 기준으로 감쇠할 때 로비에서 무음이 됩니다.
		sound.Parent = SoundService
		sound.RollOffMode = Enum.RollOffMode.Inverse
		sound.RollOffMinDistance = 100000
		sound.RollOffMaxDistance = 100001
	end

	if row.FadeIn > 0 then
		sound.Volume = 0
		voice.Tween = tweenVolume(sound, row.FadeIn, volume, nil)
	else
		sound.Volume = volume
	end
end

retireVoice = function(voice: Voice, generation: number)
	if not SoundVoiceBudget.isCurrentGeneration(voice.Generation, generation) then
		return
	end

	voice.Generation += 1
	detachVoice(voice)
	if voice.Sound.Parent ~= nil then
		voice.Sound:Stop()
		voice.Sound.TimePosition = 0
	end
	removeActive(voice)

	local row = if soundDataModule ~= nil then soundDataModule.getById(voice.RowId) else nil
	local idleCap = if row ~= nil then row.MaxConcurrent else 1
	local pool = getPool(voice.PoolKey)
	if #pool.Idle < idleCap then
		table.insert(pool.Idle, voice)
		return
	end

	destroyVoiceInstance(voice)
end

local function scheduleMaxDuration(voice: Voice, generation: number, row: SoundRow)
	if row.MaxDuration <= 0 then
		return
	end

	local fadeLength = math.min(row.FadeOut, row.MaxDuration)
	local fadeStart = math.max(0, row.MaxDuration - fadeLength)
	task.delay(fadeStart, function()
		if not SoundVoiceBudget.isCurrentGeneration(voice.Generation, generation) then
			return
		end
		if fadeLength <= 0 then
			retireVoice(voice, generation)
			return
		end
		voice.Tween = tweenVolume(voice.Sound, fadeLength, 0, function()
			retireVoice(voice, generation)
		end)
	end)
end

local function markAssetFailed(row: SoundRow)
	failedAssets[row.AssetId] = true
	warnOnce(
		`asset:{row.Id}:{row.AssetId}`,
		`[SoundManager] Asset failed row={row.Id} key={row.SoundKey} asset={row.AssetId}`
	)
end

local function viewportOnScreen(position: Vector3): boolean?
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil
	end

	local ok, point, visible = pcall(function()
		return camera:WorldToViewportPoint(position)
	end)
	if not ok or typeof(point) ~= "Vector3" then
		return nil
	end
	if visible ~= true or point.Z <= 0 then
		return false
	end
	local size = camera.ViewportSize
	if point.X < 0 or point.Y < 0 or point.X > size.X or point.Y > size.Y then
		return false
	end
	return true
end

local function resolveAuditionRole(row: SoundRow, options: SfxOptions?): string
	if not raidPolicyActive then
		return "Default"
	end

	local damageType: string? = nil
	local moveType: string? = nil
	local unitId = if options ~= nil then options.UnitId else nil
	if unitId ~= nil and unitId > 0 then
		local stats = UnitData.getUnit(unitId)
		if stats ~= nil then
			damageType = stats.DamageType
			moveType = stats.MoveType
		end
	end
	if options ~= nil and options.AreaStrike == true then
		damageType = "Multi"
	end
	local dangerous = options ~= nil and options.Dangerous == true
	return RaidSoundPolicy.roleFor(row.SoundKey, damageType, moveType, dangerous)
end

local function cancelDuckPlayback()
	duckSerial += 1
	if duckCompleted ~= nil then
		duckCompleted:Disconnect()
		duckCompleted = nil
	end
	if duckTween ~= nil then
		duckTween:Cancel()
		duckTween = nil
	end
end

local function armDuckRelease(serial: number, releaseAfter: number)
	task.delay(math.max(0, releaseAfter), function()
		if serial ~= duckSerial or not raidPolicyActive then
			return
		end
		local step = RaidSoundPolicy.beginRelease(duckState, os.clock())
		duckState = step.State
		local bed = groups.CombatBed
		if bed == nil then
			return
		end
		if duckCompleted ~= nil then
			duckCompleted:Disconnect()
			duckCompleted = nil
		end
		if duckTween ~= nil then
			duckTween:Cancel()
			duckTween = nil
		end
		local tween = TweenService:Create(bed, TweenInfo.new(step.Duration, Enum.EasingStyle.Linear), {
			Volume = step.Target,
		})
		duckTween = tween
		duckCompleted = tween.Completed:Connect(function()
			if duckTween == tween then
				duckTween = nil
			end
			if serial ~= duckSerial then
				return
			end
			duckState = {
				Serial = duckState.Serial,
				Phase = "Idle",
				Bed = 1,
				AttackEndsAt = 0,
				HoldUntil = 0,
				ReleaseEndsAt = 0,
			}
			if groups.CombatBed ~= nil then
				groups.CombatBed.Volume = 1
			end
		end)
		tween:Play()
	end)
end

local function triggerCombatDuck()
	if not raidPolicyActive or groups.CombatBed == nil then
		return
	end

	local keepAttackTween = duckState.Phase == "Attack"
	local step = RaidSoundPolicy.beginAlert(duckState, os.clock())
	duckState = step.State
	duckSerial = duckState.Serial
	if step.Kind == "Attack" or not keepAttackTween then
		if duckCompleted ~= nil then
			duckCompleted:Disconnect()
			duckCompleted = nil
		end
		if duckTween ~= nil then
			duckTween:Cancel()
			duckTween = nil
		end
		if step.Kind == "Attack" then
			local tween = TweenService:Create(groups.CombatBed, TweenInfo.new(step.Duration, Enum.EasingStyle.Linear), {
				Volume = step.Target,
			})
			duckTween = tween
			tween:Play()
		end
	end
	armDuckRelease(duckSerial, step.ReleaseAfter)
end

local function clearRaidTransient()
	RaidSoundPolicy.clearClaims(hitClaims)
	RaidSoundPolicy.clearLinks(predictedHits)
	RaidSoundPolicy.clearLinks(serverHits)
	table.clear(lastPlayByKey)
end

local function leaveRaidAudio()
	local wasActive = raidPolicyActive
	local wasDucked = duckState.Phase ~= "Idle"
	raidPolicyActive = false
	if not wasActive and not wasDucked then
		return
	end

	cancelDuckPlayback()
	duckState = RaidSoundPolicy.resetDuck(duckState)
	duckSerial = duckState.Serial
	if groups.CombatBed ~= nil then
		groups.CombatBed.Volume = 1
	end
	clearRaidTransient()
	applyGroupVolumes()
end

local function enterRaidAudio()
	if raidPolicyActive then
		return
	end
	raidPolicyActive = true
	clearRaidTransient()
	applyGroupVolumes()
end

local function raidSessionActive(): boolean
	if matchState == nil or matchState.Parent == nil then
		return false
	end
	if currentPhase == Enums.MatchPhase.Ended then
		return false
	end

	local areaId = matchState:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" or areaId <= 0 then
		return false
	end
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Raid
end

local function syncRaidPolicy()
	if raidSessionActive() then
		enterRaidAudio()
	else
		leaveRaidAudio()
	end
end

playResolved = function(row: SoundRow, options: SfxOptions?, allowFallback: boolean): boolean
	local position = if options ~= nil then options.Position else nil
	local role = resolveAuditionRole(row, options)
	local admitPriority = RaidSoundPolicy.admitPriority(row.Priority, role, raidPolicyActive)
	if row.SpatialMode == Enums.SoundSpatialMode.World3D then
		if typeof(position) ~= "Vector3" then
			return false
		end
		local _, _, tooFar = worldHearing(row, position)
		if tooFar then
			return false
		end
		if RaidSoundPolicy.cullOffScreen(role, row.Priority, viewportOnScreen(position)) then
			return false
		end
	end

	local now = os.clock()
	local raidKey = RaidSoundPolicy.usesSharedKeyInterval(row.Category, role, raidPolicyActive)
	local cooldown = RaidSoundPolicy.intervalSeconds(row.Cooldown, raidKey)
	local previousKey = lastPlayByKey[row.SoundKey]
	local previousRow = lastPlayClock[row.Id]
	local previousClock = if raidKey then previousKey else previousRow
	if previousClock == nil then
		previousClock = -math.huge
	end
	if role ~= "Danger" and not RaidSoundPolicy.intervalOpen(previousClock, now, cooldown) then
		return false
	end

	local voice = acquireVoice(row, admitPriority, RaidSoundPolicy.usesCombatCap(row.Category, raidPolicyActive))
	if voice == nil then
		return false
	end

	voice.Generation += 1
	local generation = voice.Generation
	local volume = resolveVolume(row, if options ~= nil then options.Volume else nil)
	local speed = resolveSpeed(row, if options ~= nil then options.PlaybackSpeed else nil)
	assignVoice(voice, row, if typeof(position) == "Vector3" then position else nil, volume, speed, admitPriority, role)
	activateVoice(voice)
	local clockReserved = false
	if raidPolicyActive and row.Category == Enums.SoundCategory.Combat then
		local stamp = os.clock()
		lastPlayByKey[row.SoundKey] = stamp
		lastPlayClock[row.Id] = stamp
		clockReserved = true
	end
	if RaidSoundPolicy.shouldDuck(role) then
		triggerCombatDuck()
	end

	local committed = false
	local function restoreRaidClock()
		if not clockReserved or committed then
			return
		end
		clockReserved = false
		if previousKey == nil then
			lastPlayByKey[row.SoundKey] = nil
		else
			lastPlayByKey[row.SoundKey] = previousKey
		end
		if previousRow == nil then
			lastPlayClock[row.Id] = nil
		else
			lastPlayClock[row.Id] = previousRow
		end
	end
	local function commitStart()
		if committed or not SoundVoiceBudget.isCurrentGeneration(voice.Generation, generation) then
			return
		end
		committed = true
		local stamp = os.clock()
		lastPlayClock[row.Id] = stamp
		if raidPolicyActive and row.Category == Enums.SoundCategory.Combat then
			lastPlayByKey[row.SoundKey] = stamp
		end
		voice.StartedAt = os.clock()
		scheduleMaxDuration(voice, generation, row)
	end

	local function failLoad()
		if not SoundVoiceBudget.isCurrentGeneration(voice.Generation, generation) then
			return
		end
		restoreRaidClock()
		markAssetFailed(row)
		retireVoice(voice, generation)
		if not allowFallback or soundDataModule == nil then
			return
		end
		local common = soundDataModule.getCommon(row.SoundKey)
		if common == nil or common.Id == row.Id or common.AssetId == row.AssetId then
			return
		end
		if failedAssets[common.AssetId] == true then
			return
		end
		playResolved(common, options, false)
	end

	local function startPlayback()
		if committed or not SoundVoiceBudget.isCurrentGeneration(voice.Generation, generation) then
			return
		end
		local global2D = row.SpatialMode == Enums.SoundSpatialMode.Global2D
		if not global2D and not voice.Sound.IsLoaded then
			return
		end
		voice.Sound.TimePosition = 0
		local playOk, playErr = pcall(function()
			if global2D then
				SoundService:PlayLocalSound(voice.Sound)
			else
				voice.Sound:Play()
			end
		end)
		if not playOk then
			warnOnce(`play:{row.Id}`, `[SoundManager] Play failed row={row.Id} key={row.SoundKey}: {playErr}`)
			return
		end
		logGameSfx(row)
		commitStart()
	end

	voice.EndedConnection = voice.Sound.Ended:Connect(function()
		if not SoundVoiceBudget.isCurrentGeneration(voice.Generation, generation) then
			return
		end
		if not committed then
			return
		end
		retireVoice(voice, generation)
	end)

	-- Loaded 를 먼저 연결합니다. IsLoaded 확인 뒤에 연결하면 그 사이 이벤트를 놓칩니다.
	voice.LoadedConnection = voice.Sound.Loaded:Connect(function()
		if voice.LoadedConnection ~= nil then
			voice.LoadedConnection:Disconnect()
			voice.LoadedConnection = nil
		end
		startPlayback()
	end)
	startPlayback()
	task.delay(LOAD_TIMEOUT_SECONDS, function()
		if not SoundVoiceBudget.isCurrentGeneration(voice.Generation, generation) then
			return
		end
		if committed or voice.Sound.IsPlaying or voice.Sound.IsLoaded then
			startPlayback()
			return
		end
		failLoad()
	end)

	return true
end

local function stopCombatVoices()
	local snapshot = {}
	for _, pool in pools do
		for _, voice in pool.Active do
			if voice.Category == Enums.SoundCategory.Combat then
				table.insert(snapshot, voice)
			end
		end
	end

	for _, voice in snapshot do
		local row = if soundDataModule ~= nil then soundDataModule.getById(voice.RowId) else nil
		if row ~= nil and row.SoundKey == "TowerDestroy" then
			continue
		end
		retireVoice(voice, voice.Generation)
	end
end

local function destroyAllVoices()
	local snapshot = {}
	for _, pool in pools do
		for _, voice in pool.Active do
			table.insert(snapshot, voice)
		end
		for _, voice in pool.Idle do
			table.insert(snapshot, voice)
		end
	end
	for _, voice in snapshot do
		removeActive(voice)
		destroyVoiceInstance(voice)
	end
	table.clear(pools)
	activeCount = 0
	instanceCount = 0
end

local function cancelSlotTween(slot: BgmSlot)
	if slot.Tween ~= nil then
		slot.Tween:Cancel()
		slot.Tween = nil
	end
	if slot.LoadedConnection ~= nil then
		slot.LoadedConnection:Disconnect()
		slot.LoadedConnection = nil
	end
end

local function fadeOutSlot(slot: BgmSlot, duration: number)
	cancelSlotTween(slot)
	local fadeToken = slot.Token
	local function finish()
		if slot.Token ~= fadeToken then
			return
		end
		slot.Sound:Stop()
		slot.Sound.Volume = 0
	end

	if duration <= 0 or not slot.Sound.IsPlaying then
		finish()
		return
	end

	slot.Tween = tweenVolume(slot.Sound, duration, 0, finish)
end

local function ensureBgmSlots()
	if #bgmSlots == 2 and bgmSlots[1].Sound.Parent ~= nil and bgmSlots[2].Sound.Parent ~= nil then
		return
	end

	table.clear(bgmSlots)
	for index = 1, 2 do
		local sound = Instance.new("Sound")
		sound.Name = `BGM_{index}`
		sound.Looped = true
		sound.Volume = 0
		local group = groups.BGM
		if group ~= nil then
			sound.SoundGroup = group
		end
		sound.Parent = SoundService
		table.insert(bgmSlots, {
			Sound = sound,
			Token = 0,
			RowId = nil,
			FadeOut = 1,
			Tween = nil,
			LoadedConnection = nil,
		})
	end
end

local function currentMatchKey(): string
	if matchState == nil then
		return "lobby"
	end

	return `{matchState:GetAttribute("AreaId")}:{matchState:GetAttribute("Stage")}:{matchState:GetAttribute("MatchPrepStartUnix")}:{matchState:GetAttribute("MatchStartUnix")}`
end

local function elapsedSinceMatchStart(): number?
	if matchState == nil then
		return nil
	end

	local startedAt = matchState:GetAttribute("MatchStartUnix")
	if typeof(startedAt) ~= "number" or startedAt <= 0 then
		return nil
	end

	return TimeUtil.getCurrentUnixTime() - startedAt
end

local function cancelFever()
	if feverThread ~= nil then
		pcall(task.cancel, feverThread)
		feverThread = nil
	end
end

local function cancelFeverCue()
	if feverCueThread ~= nil then
		pcall(task.cancel, feverCueThread)
		feverCueThread = nil
	end
end

-- 피버 알림은 남은 전투 시간이 줄어드는 동안만 셉니다. 레이드는 MatchEndUnix 가 0 이면 시계가 멈춘 상태입니다.
local function combatClockElapsed(): number?
	if matchState == nil or matchState:GetAttribute("PresentationPaused") == true then
		return nil
	end
	local matchEndUnix = matchState:GetAttribute("MatchEndUnix")
	if typeof(matchEndUnix) ~= "number" or matchEndUnix <= 0 then
		return nil
	end
	local areaId = matchState:GetAttribute("AreaId")
	local area = if typeof(areaId) == "number" then AreaData.getArea(areaId) else nil
	local duration = Constants.getMatchDurationSeconds(if area ~= nil then area.AreaType else nil)
	local remaining = matchEndUnix - TimeUtil.getCurrentUnixTime()
	return math.max(0, duration - remaining)
end

local function isBgmAllowed(soundKey: string): boolean
	if soundKey == "BgmLobby" then
		return bgmPlace == "Lobby"
	end
	if soundKey == "BgmMatch" then
		return bgmPlace == "Game"
	end
	return false
end

function SoundManager.playBgm(soundKey: string, fadeInSeconds: number?, assetId: string?)
	if not isInitialized or soundDataModule == nil then
		return
	end
	if not isBgmAllowed(soundKey) then
		return
	end
	if Enums.parseSoundKey(soundKey) == nil then
		warnOnce(`key:{soundKey}`, `[SoundManager] Unknown SoundKey '{soundKey}'.`)
		return
	end

	local preferred = soundDataModule.resolve(soundKey, 0)
	local common = soundDataModule.getCommon(soundKey)
	local row = SoundVoiceBudget.pickPlayable(preferred, common, failedAssets)
	if row == nil then
		warnOnce(`missing:{soundKey}`, `[SoundManager] Missing BGM asset for '{soundKey}'.`)
		return
	end

	local playbackId = row.AssetId
	if assetId ~= nil and assetId ~= "" and failedAssets[assetId] ~= true then
		playbackId = assetId
	end

	ensureBgmSlots()
	local current = bgmSlots[activeBgmSlot]
	if activeBgmRowId == row.Id and current.Sound.IsPlaying and current.Sound.SoundId == playbackId then
		return
	end

	bgmTransition += 1
	local token = bgmTransition
	local nextIndex = if activeBgmSlot == 1 then 2 else 1
	local incoming = bgmSlots[nextIndex]
	local outgoing = bgmSlots[activeBgmSlot]
	cancelSlotTween(incoming)
	incoming.Token = token
	incoming.RowId = row.Id
	incoming.FadeOut = row.FadeOut
	incoming.Sound.SoundId = playbackId
	incoming.Sound.Looped = soundKey == "BgmMatch" or row.Looped == true
	incoming.Sound.PlaybackSpeed = resolveSpeed(row, nil)
	incoming.Sound.Volume = 0
	local group = groups.BGM
	if group ~= nil then
		incoming.Sound.SoundGroup = group
	end

	local fadeIn = if fadeInSeconds ~= nil then fadeInSeconds else row.FadeIn
	local function beginCrossfade()
		if incoming.Token ~= token or bgmTransition ~= token then
			return
		end
		if outgoing.Sound.IsPlaying and outgoing.Sound.SoundId == incoming.Sound.SoundId then
			incoming.Sound.TimePosition = outgoing.Sound.TimePosition
		else
			incoming.Sound.TimePosition = 0
		end
		incoming.Sound:Play()
		activeBgmSlot = nextIndex
		activeBgmRowId = row.Id
		incoming.Tween = tweenVolume(incoming.Sound, math.max(0, fadeIn), row.Volume, nil)
		fadeOutSlot(outgoing, outgoing.FadeOut)
	end

	local sameLoadedAsset = incoming.Sound.SoundId == outgoing.Sound.SoundId and outgoing.Sound.IsLoaded
	if incoming.Sound.IsLoaded or sameLoadedAsset then
		beginCrossfade()
		return
	end

	incoming.LoadedConnection = incoming.Sound.Loaded:Connect(function()
		if incoming.LoadedConnection ~= nil then
			incoming.LoadedConnection:Disconnect()
			incoming.LoadedConnection = nil
		end
		beginCrossfade()
	end)
	task.delay(LOAD_TIMEOUT_SECONDS, function()
		if incoming.Token ~= token or incoming.Sound.IsLoaded then
			return
		end
		incoming.Token = -1
		cancelSlotTween(incoming)
		failedAssets[playbackId] = true
		warnOnce(
			`bgm:{row.Id}:{playbackId}`,
			`[SoundManager] BGM load failed row={row.Id} asset={playbackId}`
		)
		incoming.Sound:Stop()
		if playbackId ~= row.AssetId and failedAssets[row.AssetId] ~= true then
			SoundManager.playBgm(soundKey, fadeInSeconds)
		end
	end)
end

function SoundManager.stopBgm(fadeOutSeconds: number?)
	if #bgmSlots == 0 then
		return
	end

	bgmTransition += 1
	activeBgmRowId = nil
	local slot = bgmSlots[activeBgmSlot]
	local duration = if fadeOutSeconds ~= nil then fadeOutSeconds else slot.FadeOut
	fadeOutSlot(slot, duration)
end

function SoundManager.setBgmVolume(volume: number)
	if volume ~= volume then
		return
	end
	userBgm = math.clamp(volume, 0, 1)
	applyGroupVolumes()
end

function SoundManager.setSfxVolume(volume: number)
	if volume ~= volume then
		return
	end
	userSfx = math.clamp(volume, 0, 1)
	applyGroupVolumes()
end

function SoundManager.playSfx(soundKey: string, options: SfxOptions?): boolean
	if not isInitialized or soundDataModule == nil then
		return false
	end
	if Enums.parseSoundKey(soundKey) == nil then
		warnOnce(`key:{soundKey}`, `[SoundManager] Unknown SoundKey '{soundKey}'.`)
		return false
	end

	local unitId = if options ~= nil and options.UnitId ~= nil then options.UnitId else 0
	local preferred = soundDataModule.resolve(soundKey, unitId)
	if preferred == nil then
		warnOnce(`missing:{soundKey}`, `[SoundManager] No playable row for '{soundKey}'.`)
		return false
	end

	local common = soundDataModule.getCommon(soundKey)
	local row = SoundVoiceBudget.pickPlayable(preferred, common, failedAssets)
	if row == nil then
		warnOnce(`failed:{soundKey}:{preferred.Id}`, `[SoundManager] No fallback for '{soundKey}' row={preferred.Id}.`)
		return false
	end

	return playResolved(row, options, row.Id == preferred.Id and common ~= nil and common.Id ~= row.Id)
end

function SoundManager.playSoundRow(rowId: number, position: Vector3?): boolean
	if not isInitialized or soundDataModule == nil or rowId <= 0 then
		return false
	end

	local row = soundDataModule.getById(rowId)
	if row == nil or row.Enabled ~= true or row.AssetId == "" then
		return false
	end

	local options: SfxOptions? = if typeof(position) == "Vector3" then { Position = position } else nil
	return playResolved(row, options, false)
end

function SoundManager.playUnitAction(soundKey: string, unitId: number, position: Vector3?, extra: SfxOptions?): boolean
	if not isInitialized or soundDataModule == nil or unitId <= 0 then
		return false
	end

	local row = soundDataModule.resolveSpecific(soundKey, unitId)
	if row == nil then
		return false
	end

	local options: SfxOptions = {
		Position = if typeof(position) == "Vector3" then position else if extra ~= nil then extra.Position else nil,
		UnitId = unitId,
		Volume = if extra ~= nil then extra.Volume else nil,
		PlaybackSpeed = if extra ~= nil then extra.PlaybackSpeed else nil,
		Dangerous = if extra ~= nil then extra.Dangerous else nil,
		AreaStrike = if extra ~= nil then extra.AreaStrike else nil,
	}
	return playResolved(row, options, false)
end

function SoundManager.playUnitHit(position: Vector3?, unitId: number?)
	if typeof(position) ~= "Vector3" then
		return
	end

	SoundManager.playSfx("UnitHit", {
		Position = position,
		UnitId = unitId,
	})
end

local function ensureCueSound(soundKey: string): (Sound?, any)
	if soundDataModule == nil then
		return nil, nil
	end

	local row = soundDataModule.resolve(soundKey, 0)
	if row == nil then
		warnOnce(`missing:{soundKey}`, `[SoundManager] No playable row for '{soundKey}'.`)
		return nil, nil
	end

	local sound = cueSounds[soundKey]
	if sound == nil or sound.Parent == nil then
		sound = Instance.new("Sound")
		sound.Name = soundKey
		sound.Looped = false
		sound.Parent = SoundService
		cueSounds[soundKey] = sound
	end

	if sound.SoundId ~= row.AssetId then
		sound.SoundId = row.AssetId
	end
	sound.PlaybackSpeed = row.PlaybackSpeedMin
	sound.SoundGroup = nil
	cueBaseVolume[soundKey] = row.Volume
	sound.Volume = row.Volume * sfxMultiplier()
	return sound, row
end

local function playPreparedCue(soundKey: string): boolean
	local sound, row = ensureCueSound(soundKey)
	if sound == nil or row == nil then
		return false
	end

	cuePlayToken[soundKey] = (cuePlayToken[soundKey] or 0) + 1
	local token = cuePlayToken[soundKey]
	local function begin()
		if cuePlayToken[soundKey] ~= token or sound.Parent == nil then
			return
		end
		sound.TimePosition = 0
		sound.Volume = row.Volume * sfxMultiplier()
		SoundService:PlayLocalSound(sound)
		logGameSfx(row)
	end

	local existing = cueLoadConnections[soundKey]
	if existing ~= nil then
		existing:Disconnect()
		cueLoadConnections[soundKey] = nil
	end

	if sound.IsLoaded then
		begin()
	else
		cueLoadConnections[soundKey] = sound.Loaded:Connect(function()
			local connection = cueLoadConnections[soundKey]
			if connection ~= nil then
				connection:Disconnect()
				cueLoadConnections[soundKey] = nil
			end
			begin()
		end)
		task.delay(LOAD_TIMEOUT_SECONDS, function()
			if cuePlayToken[soundKey] ~= token then
				return
			end
			if sound.IsLoaded then
				begin()
				return
			end
			warnOnce(
				`asset:{row.Id}:{row.AssetId}`,
				`[SoundManager] Asset failed row={row.Id} key={row.SoundKey} asset={row.AssetId}`
			)
		end)
	end

	return true
end

function SoundManager.prepareMatchCues()
	if not isInitialized then
		return
	end

	ensureCueSound("MatchReady")
	ensureCueSound("MatchStart")
end

function SoundManager.playMatchCue(cue: string)
	if cue ~= "MatchReady" and cue ~= "MatchStart" and cue ~= "FeverStart" then
		return
	end

	local cueId = `{currentMatchKey()}:{cue}`
	if playedCues[cueId] == true then
		return
	end
	local played = if cue == "MatchReady" or cue == "MatchStart"
		then playPreparedCue(cue)
		else SoundManager.playSfx(cue)
	if played then
		playedCues[cueId] = true
	end
end

function SoundManager.playMatchResult(isVictory: boolean)
	local prep = if matchState ~= nil then matchState:GetAttribute("MatchPrepStartUnix") else 0
	local area = if matchState ~= nil then matchState:GetAttribute("AreaId") else 0
	local stage = if matchState ~= nil then matchState:GetAttribute("Stage") else 0
	local cueId = `{area}:{stage}:{prep}:Result`
	if playedCues[cueId] == true then
		return
	end
	stopCombatVoices()
	SoundManager.stopBgm(0.4)
	if SoundManager.playSfx(if isVictory then "MatchVictory" else "MatchDefeat") then
		playedCues[cueId] = true
	end
end

local function modelPosition(model: Model): Vector3?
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

local function readHealthRatio(model: Model): number?
	local health = model:GetAttribute("Health")
	local maxHealth = model:GetAttribute("MaxHealth")
	if typeof(health) ~= "number" or typeof(maxHealth) ~= "number" or maxHealth <= 0 then
		return nil
	end

	return health / maxHealth
end

local function observeTowerDanger(model: Model)
	if currentPhase == Enums.MatchPhase.Ended then
		return
	end
	if model:GetAttribute("TeamType") ~= Enums.TeamType.Blue or model:GetAttribute("MoveType") ~= Enums.MoveType.Base then
		return
	end

	local instanceId = model:GetAttribute("InstanceId")
	if typeof(instanceId) ~= "number" or instanceId <= 0 then
		return
	end

	local ratio = readHealthRatio(model)
	if ratio == nil then
		return
	end

	if ratio <= 0 then
		dangerState[instanceId] = "disarmed"
		return
	end

	local state = dangerState[instanceId]
	if state == nil then
		if ratio <= TOWER_DANGER_ENTER then
			dangerState[instanceId] = "disarmed"
			SoundManager.playSfx("TowerDanger")
		else
			dangerState[instanceId] = "armed"
		end
		return
	end

	if state == "disarmed" and ratio >= TOWER_DANGER_REARM then
		dangerState[instanceId] = "armed"
		return
	end

	if state == "armed" and ratio <= TOWER_DANGER_ENTER then
		dangerState[instanceId] = "disarmed"
		SoundManager.playSfx("TowerDanger")
	end
end

local function trySummon(model: Model, binding: ModelBinding)
	local instanceId = model:GetAttribute("InstanceId")
	if typeof(instanceId) ~= "number" or instanceId <= 0 then
		return
	end
	if seenInstanceIds[instanceId] == true then
		return
	end

	local moveType = model:GetAttribute("MoveType")
	if typeof(moveType) ~= "string" then
		return
	end

	seenInstanceIds[instanceId] = true
	if binding.SilentSummon or moveType == Enums.MoveType.Base or currentPhase == Enums.MatchPhase.Ended then
		return
	end

	local unitType = model:GetAttribute("UnitType")
	SoundManager.playSfx("UnitSummon", {
		Position = modelPosition(model),
		UnitId = if typeof(unitType) == "number" then unitType else nil,
	})
end

local function findUnitModel(instanceId: number): Model?
	if instanceId <= 0 then
		return nil
	end

	local folder = Workspace:FindFirstChild("Units")
	if folder == nil then
		return nil
	end

	local model = folder:FindFirstChild(tostring(instanceId))
	if model ~= nil and model:IsA("Model") then
		return model
	end

	return nil
end

local function isTowerModel(model: Model): boolean
	local moveType = model:GetAttribute("MoveType")
	return moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
end

-- 트랙을 아직 못 봤을 때의 상한입니다. 원거리 ProjectileFireDelay 가 있으면 그 초를, 없으면 공격 애니 길이 × HitTime 입니다.
local function attackSoundDelay(model: Model, unitType: number, stats: UnitData.UnitStats): number
	if stats.RangeType == Enums.RangeType.Ranged and stats.ProjectileFireDelay > 0 then
		return stats.ProjectileFireDelay
	end

	local modelData = UnitModelData.getModel(unitType)
	local hitRatio = if modelData ~= nil then modelData.HitTime else 0
	local durationAttr = model:GetAttribute("AttackDuration")
	local duration = if typeof(durationAttr) == "number" and durationAttr > 0 then durationAttr else 0.5
	return math.max(0, duration * hitRatio)
end

local function attackAssetId(model: Model): string?
	local attackId = model:GetAttribute("Anim_Attack")
	if typeof(attackId) ~= "number" or attackId <= 0 then
		return nil
	end
	return `rbxassetid://{attackId}`
end

local function findAnimator(model: Model): Animator?
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return nil
	end
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator ~= nil and animator:IsA("Animator") then
		return animator
	end
	return nil
end

local warmedAssets: { [string]: boolean } = {}

local function warmAsset(assetId: string)
	if assetId == "" or warmedAssets[assetId] == true then
		return
	end
	warmedAssets[assetId] = true
	local sound = Instance.new("Sound")
	sound.Name = "SoundWarm"
	sound.Volume = 0
	sound.SoundId = assetId
	sound.Parent = get2DFolder()
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync({ sound })
		end)
		if sound.Parent ~= nil then
			sound:Destroy()
		end
	end)
end

-- 첫 공격은 클립 길이가 0인 채로 재생이 시작됩니다. 길이가 채워진 뒤에만 보면 타격점을 지나칩니다.
local function findAttackTrack(model: Model): AnimationTrack?
	local assetId = attackAssetId(model)
	local animator = findAnimator(model)
	if assetId == nil or animator == nil then
		return nil
	end

	local best: AnimationTrack? = nil
	for _, track in animator:GetPlayingAnimationTracks() do
		local animation = track.Animation
		if animation ~= nil and animation.AnimationId == assetId and track.IsPlaying then
			if best == nil or track.TimePosition < best.TimePosition then
				best = track
			end
		end
	end
	return best
end

local function trackReachedHit(track: AnimationTrack, unitType: number, stats: UnitData.UnitStats): boolean
	if track.Length <= 0 or track.Speed <= 1e-4 then
		return false
	end
	if stats.RangeType == Enums.RangeType.Ranged and stats.ProjectileFireDelay > 0 then
		return track.TimePosition / track.Speed >= stats.ProjectileFireDelay
	end

	local modelData = UnitModelData.getModel(unitType)
	local hitRatio = if modelData ~= nil then modelData.HitTime else 0
	return track.TimePosition >= track.Length * hitRatio
end

local function clipElapsed(track: AnimationTrack): number?
	if track.Speed <= 1e-4 then
		return nil
	end
	if track.Length <= 0 and track.TimePosition <= 0 then
		return nil
	end
	return math.max(0, track.TimePosition / track.Speed)
end

local function warmSwingSounds(unitType: number, stats: UnitData.UnitStats, isMelee: boolean)
	if soundDataModule == nil then
		return
	end

	local function warmRow(row: any)
		if row ~= nil and typeof(row.AssetId) == "string" then
			warmAsset(row.AssetId)
		end
	end

	if isMelee then
		-- UnitAttackMelee 는 재생하지 않습니다.
		-- warmRow(soundDataModule.resolveSpecific("UnitAttackMelee", unitType))
	else
		warmRow(soundDataModule.resolve("UnitAttackRanged", unitType))
	end

	local hitRow = soundDataModule.resolveSpecific("UnitHit", unitType)
	if hitRow == nil then
		local impactRowId = IMPACT_ROW_BY_ELEMENT[stats.ElementType]
		if impactRowId == nil then
			impactRowId = IMPACT_ROW_BY_ELEMENT.None
		end
		hitRow = soundDataModule.getById(impactRowId)
	end
	warmRow(hitRow)
	warmRow(soundDataModule.resolve("TowerHit", 0))
end

local function stopAttackWatch(binding: ModelBinding)
	if binding.AttackWatch ~= nil then
		binding.AttackWatch:Disconnect()
		binding.AttackWatch = nil
	end
end

local function classifyAttacker(unitType: number, attackerInstanceId: number?, forcedDanger: boolean?, forcedArea: boolean?): (boolean, boolean)
	if forcedDanger == true then
		return true, true
	end

	local stats = if unitType > 0 then UnitData.getUnit(unitType) else nil
	local damageType = if stats ~= nil then stats.DamageType else nil
	local moveType = if stats ~= nil then stats.MoveType else nil
	local area = RaidSoundPolicy.areaStrike(damageType, moveType)
	local model = if attackerInstanceId ~= nil then findUnitModel(attackerInstanceId) else nil
	local isBoss = model ~= nil and (model:GetAttribute("IsBoss") == true or model:GetAttribute("IsRaidBoss") == true)
	local range = 0
	if isBoss and model ~= nil and stats ~= nil then
		local gradeId = model:GetAttribute("BossGrade")
		local grade = if typeof(gradeId) == "number" then BossGradeData.get(gradeId) else nil
		range = if grade ~= nil then grade.AreaDamageRange else 0
		if grade ~= nil then
			local converted = BossRules.areaDamage(stats.DamageType, stats.RangeType, stats.ProjectileDamageRange, range)
			area = RaidSoundPolicy.areaStrike(converted, stats.MoveType)
		end
	end
	if forcedArea == true then
		area = true
	end
	return RaidSoundPolicy.bossDanger(isBoss == true, range, area), area
end

local function hitOptions(position: Vector3, unitType: number, dangerous: boolean, area: boolean): SfxOptions
	return {
		Position = position,
		UnitId = if unitType > 0 then unitType else nil,
		Dangerous = if dangerous then true else nil,
		AreaStrike = if area then true else nil,
	}
end

local function finishHitLink(link: SfxOptions, played: boolean)
	if not raidPolicyActive or not played then
		return
	end

	local now = os.clock()
	local attackId = link.AttackId
	local swingKey = if link.AttackerInstanceId ~= nil and link.AttackSwing ~= nil
		then RaidSoundPolicy.swingKey(link.AttackerInstanceId, link.AttackSwing)
		else nil
	if attackId ~= nil then
		RaidSoundPolicy.claim(hitClaims, attackId, now)
	end
	if swingKey == nil or attackId == nil or RaidSoundPolicy.projectileToken(attackId) then
		if attackId == nil and swingKey ~= nil and link.HitSource ~= "Server" then
			RaidSoundPolicy.noteLink(predictedHits, swingKey, now)
		end
		return
	end
	if link.HitSource == "Server" then
		RaidSoundPolicy.noteLink(serverHits, swingKey, now)
	end
end

local function reserveHitLink(link: SfxOptions): boolean
	if not raidPolicyActive then
		return true
	end

	local now = os.clock()
	local attackId = link.AttackId
	if attackId ~= nil and not RaidSoundPolicy.claimOpen(hitClaims, attackId, now) then
		return false
	end

	local swingKey = if link.AttackerInstanceId ~= nil and link.AttackSwing ~= nil
		then RaidSoundPolicy.swingKey(link.AttackerInstanceId, link.AttackSwing)
		else nil
	if link.HitSource ~= "Server" and attackId == nil and swingKey ~= nil and RaidSoundPolicy.takeLink(serverHits, swingKey, now) then
		return false
	end
	if link.HitSource == "Server" and attackId ~= nil and swingKey ~= nil and not RaidSoundPolicy.projectileToken(attackId) then
		if RaidSoundPolicy.takeLink(predictedHits, swingKey, now) then
			RaidSoundPolicy.claim(hitClaims, attackId, now)
			return false
		end
	end
	return true
end

local function playHitChoice(attackerUnitType: number, position: Vector3, targetIsTower: boolean, options: SfxOptions): boolean
	if targetIsTower then
		return SoundManager.playSfx("TowerHit", options)
	end
	if attackerUnitType > 0 and SoundManager.playUnitAction("UnitHit", attackerUnitType, position, options) then
		return true
	end

	local stats = if attackerUnitType > 0 then UnitData.getUnit(attackerUnitType) else nil
	local element = if stats ~= nil then stats.ElementType else Enums.ElementTypes.None
	local impactRowId = IMPACT_ROW_BY_ELEMENT[element]
	if impactRowId == nil then
		impactRowId = IMPACT_ROW_BY_ELEMENT.None
	end
	if soundDataModule == nil then
		return false
	end
	local row = soundDataModule.getById(impactRowId)
	if row == nil or row.Enabled ~= true or row.AssetId == "" then
		return false
	end
	return playResolved(row, options, false)
end

function SoundManager.playPredictedHit(attackerUnitType: number, position: Vector3, targetIsTower: boolean, link: SfxOptions?)
	local source = if link ~= nil and link.HitSource ~= nil then link.HitSource else "Prediction"
	local request: SfxOptions = if link ~= nil then link else {}
	request.HitSource = source
	if not reserveHitLink(request) then
		return
	end

	local dangerous, area = classifyAttacker(
		attackerUnitType,
		request.AttackerInstanceId,
		request.Dangerous,
		request.AreaStrike
	)
	local played = playHitChoice(attackerUnitType, position, targetIsTower, hitOptions(position, attackerUnitType, dangerous, area))
	finishHitLink(request, played)
end

local function playAttack(model: Model, swing: number, binding: ModelBinding)
	if swing <= binding.LastSwing or currentPhase == Enums.MatchPhase.Ended then
		binding.LastSwing = swing
		return
	end
	binding.LastSwing = swing

	local unitType = model:GetAttribute("UnitType")
	if typeof(unitType) ~= "number" then
		return
	end
	local stats = UnitData.getUnit(unitType)
	if stats == nil then
		return
	end

	stopAttackWatch(binding)

	local token = swing
	local isMelee = stats.RangeType == Enums.RangeType.Melee
	local hitDelay = attackSoundDelay(model, unitType, stats)
	local startedAt = os.clock()
	-- 첫 스윙은 공격 클립을 받는 동안 AttackSwing만 먼저 옵니다. 그 시각부터 세면 타격음이 늦거나 빠집니다.
	warmSwingSounds(unitType, stats, isMelee)
	local baseline = findAttackTrack(model)
	local swingTrack: AnimationTrack? = nil
	local dueAt: number? = nil
	local armed = false
	local playedAttack = false
	local HIT_RETRY_SECONDS = 0.25

	local function swingStillValid(): boolean
		return modelBindings[model] == binding
			and binding.LastSwing == token
			and model.Parent ~= nil
			and model:GetAttribute("UnitState") == Enums.UnitState.Attacking
	end

	local function tryPlayHit(): boolean
		local targetId = model:GetAttribute("AttackTargetId")
		local target = if typeof(targetId) == "number" then findUnitModel(targetId) else nil
		local hitPosition = if target ~= nil then modelPosition(target) else nil
		if target == nil or hitPosition == nil then
			return false
		end
		local attackerId = model:GetAttribute("InstanceId")
		local swingId = model:GetAttribute("AttackSwing")
		SoundManager.playPredictedHit(unitType, hitPosition, isTowerModel(target), {
			AttackerInstanceId = if typeof(attackerId) == "number" then attackerId else nil,
			AttackSwing = if typeof(swingId) == "number" then swingId else nil,
			HitSource = "Prediction",
		})
		return true
	end

	local function playNow()
		if not swingStillValid() then
			stopAttackWatch(binding)
			return
		end
		if not playedAttack then
			playedAttack = true
			local origin = modelPosition(model)
			if isMelee then
				-- UnitAttackMelee 는 재생하지 않습니다.
				-- SoundManager.playSfx("UnitAttackMelee", { Position = origin, UnitId = unitType })
			elseif origin ~= nil then
				SoundManager.playSfx("UnitAttackRanged", {
					Position = origin,
					UnitId = unitType,
				})
			end
		end
		local waited = os.clock() - (dueAt or startedAt)
		if not isMelee or tryPlayHit() or waited >= HIT_RETRY_SECONDS then
			stopAttackWatch(binding)
		end
	end

	local function noteTrack(track: AnimationTrack)
		if trackReachedHit(track, unitType, stats) then
			dueAt = os.clock()
			return
		end
		local elapsed = clipElapsed(track)
		if elapsed == nil then
			if not armed then
				armed = true
				dueAt = os.clock() + hitDelay
			end
			return
		end
		if elapsed >= hitDelay then
			dueAt = os.clock()
			return
		end
		armed = true
		local due = os.clock() + (hitDelay - elapsed)
		if dueAt == nil or due < dueAt then
			dueAt = due
		end
	end

	binding.AttackWatch = RunService.Heartbeat:Connect(function()
		if not swingStillValid() then
			stopAttackWatch(binding)
			return
		end
		if playedAttack then
			playNow()
			return
		end

		local track = findAttackTrack(model)
		if swingTrack == nil then
			local stillPrevious = track ~= nil
				and baseline ~= nil
				and track == baseline
				and trackReachedHit(track, unitType, stats)
			if track ~= nil and not stillPrevious then
				swingTrack = track
				noteTrack(track)
			elseif os.clock() - startedAt >= hitDelay then
				-- 트랙 복제가 늦어도 타격 시점에 재생합니다. 추가 0.75초 대기는
				-- 짧은 공격 주기에서 다음 스윙/Idle 전환에 의해 취소될 수 있습니다.
				playNow()
				return
			end
		elseif track ~= nil and track ~= swingTrack and track.TimePosition + 0.05 < swingTrack.TimePosition then
			swingTrack = track
			dueAt = nil
			armed = false
			noteTrack(track)
		elseif swingTrack ~= nil then
			noteTrack(swingTrack)
		end

		if dueAt ~= nil and os.clock() >= dueAt then
			playNow()
		end
	end)
end

local function unbindModel(model: Model)
	local binding = modelBindings[model]
	if binding == nil then
		return
	end
	stopAttackWatch(binding)
	for _, connection in binding.Connections do
		connection:Disconnect()
	end
	modelBindings[model] = nil
end

local function bindModel(model: Model, silentSummon: boolean)
	if modelBindings[model] ~= nil then
		return
	end

	local swing = model:GetAttribute("AttackSwing")
	local initialSwing = if typeof(swing) == "number" then swing else 0
	local binding: ModelBinding = {
		Connections = {},
		LastSwing = initialSwing,
		SilentSummon = silentSummon,
		AttackWatch = nil,
	}
	modelBindings[model] = binding
	if initialSwing > 0 and model:GetAttribute("UnitState") == Enums.UnitState.Attacking then
		binding.LastSwing = initialSwing - 1
		playAttack(model, initialSwing, binding)
	end

	table.insert(binding.Connections, model:GetAttributeChangedSignal("InstanceId"):Connect(function()
		trySummon(model, binding)
	end))
	table.insert(binding.Connections, model:GetAttributeChangedSignal("MoveType"):Connect(function()
		trySummon(model, binding)
		observeTowerDanger(model)
	end))
	table.insert(binding.Connections, model:GetAttributeChangedSignal("AttackSwing"):Connect(function()
		local nextSwing = model:GetAttribute("AttackSwing")
		if typeof(nextSwing) ~= "number" then
			return
		end
		playAttack(model, nextSwing, binding)
	end))
	table.insert(binding.Connections, model:GetAttributeChangedSignal("Health"):Connect(function()
		-- 피격음은 Health 변화가 아니라 공격 연출과 명중 이벤트가 담당합니다.
		observeTowerDanger(model)
	end))
	table.insert(binding.Connections, model:GetAttributeChangedSignal("MaxHealth"):Connect(function()
		observeTowerDanger(model)
	end))
	table.insert(binding.Connections, model.Destroying:Connect(function()
		unbindModel(model)
	end))
	table.insert(binding.Connections, model.AncestryChanged:Connect(function(_, parent)
		if parent ~= unitsFolder then
			unbindModel(model)
		end
	end))

	trySummon(model, binding)
	observeTowerDanger(model)
end

local function unwatchUnits()
	for _, connection in unitsConnections do
		connection:Disconnect()
	end
	table.clear(unitsConnections)
	local models = {}
	for model in modelBindings do
		table.insert(models, model)
	end
	for _, model in models do
		unbindModel(model)
	end
	unitsFolder = nil
end

local function watchUnits(folder: Folder)
	unwatchUnits()
	table.clear(seenInstanceIds)
	table.clear(dangerState)
	unitsFolder = folder

	for _, child in folder:GetChildren() do
		if child:IsA("Model") then
			bindModel(child, true)
		end
	end

	table.insert(unitsConnections, folder.ChildAdded:Connect(function(child)
		if child:IsA("Model") then
			bindModel(child, false)
		end
	end))
	table.insert(unitsConnections, folder.Destroying:Connect(function()
		if unitsFolder == folder then
			unwatchUnits()
		end
	end))
end

function SoundManager.resetMatch()
	cancelFever()
	cancelFeverCue()
	stopCombatVoices()
	clearRaidTransient()
	table.clear(hitTokens)
	table.clear(playedCues)
	table.clear(dangerState)
	local folder = Workspace:FindFirstChild("Units")
	if folder ~= nil and folder:IsA("Folder") then
		watchUnits(folder)
	else
		unwatchUnits()
		table.clear(seenInstanceIds)
	end
end

local function onCombatEvent(_event: { [string]: any })
	-- 피격음은 서버 판정이 도착한 뒤가 아니라, 클라이언트가 보는 공격 애니의 HitTime 또는 발사체 도착에 재생합니다.
	-- Raid 의 광역 명중은 playRaidHitBatch 가 SoundToken 으로 한 번만 고릅니다.
end

local function playRaidHitBatch(events: { any })
	if not raidPolicyActive then
		return
	end

	local points: { RaidSoundPolicy.HitPoint } = {}
	local owners: { [string]: { [string]: any } } = {}
	for _, event in events do
		if typeof(event) ~= "table" or event.Action ~= "Hit" or typeof(event.SoundToken) ~= "string" then
			continue
		end
		if typeof(event.Position) ~= "Vector3" then
			continue
		end
		table.insert(points, {
			Token = event.SoundToken,
			X = event.Position.X,
			Y = event.Position.Y,
			Z = event.Position.Z,
			Dangerous = event.Dangerous == true,
			DamageKind = if typeof(event.DamageKind) == "string" then event.DamageKind else nil,
		})
		if owners[event.SoundToken] == nil or event.Dangerous == true then
			owners[event.SoundToken] = event
		end
	end

	for _, group in RaidSoundPolicy.groupHits(points) do
		local event = owners[group.Token]
		if event == nil then
			continue
		end
		local attackerUnitType = if typeof(event.AttackerUnitType) == "number" then event.AttackerUnitType else 0
		local attackerId = if typeof(event.AttackerId) == "number" then event.AttackerId else nil
		local swing = if typeof(event.AttackSwing) == "number" then event.AttackSwing else nil
		SoundManager.playPredictedHit(attackerUnitType, Vector3.new(group.X, group.Y, group.Z), event.IsTower == true, {
			AttackId = group.Token,
			AttackerInstanceId = attackerId,
			AttackSwing = swing,
			Dangerous = group.Dangerous,
			AreaStrike = event.AreaStrike == true,
			HitSource = "Server",
		})
	end
end

local function onWorldPlay(payload: { [string]: any })
	local position = payload.Position
	if typeof(position) ~= "Vector3" then
		return
	end

	local unitId = if typeof(payload.UnitType) == "number" then payload.UnitType else nil
	if payload.EffectId == IngameConstants.VFX.TowerDestroy then
		-- 경기 종료 ClearCombat·결과음이 같은 프레임에 전투 소리를 지운 뒤에 재생합니다.
		task.defer(function()
			SoundManager.playSfx("TowerDestroy", {
				Position = position,
				UnitId = unitId,
			})
		end)
	elseif payload.EffectId == IngameConstants.VFX.UnitDestroy then
		SoundManager.playSfx("UnitDeath", {
			Position = position,
			UnitId = unitId,
		})
	end
end

local function onWorldVfx(payload: any)
	if typeof(payload) ~= "table" then
		return
	end
	if payload.Action == "ClearCombat" then
		stopCombatVoices()
		return
	end
	if payload.Action == "Batch" and typeof(payload.Events) == "table" then
		playRaidHitBatch(payload.Events)
		for _, event in payload.Events do
			if typeof(event) == "table" then
				onCombatEvent(event)
			end
		end
		return
	end
	if payload.Action == "Play" then
		onWorldPlay(payload)
	end
end

local function scheduleFeverCue(matchKey: string)
	cancelFeverCue()
	if bgmPlace ~= "Game" or currentPhase ~= Enums.MatchPhase.Playing then
		return
	end
	local elapsed = combatClockElapsed()
	if elapsed == nil then
		return
	end
	if elapsed >= Constants.Match.FeverStartSeconds then
		playedCues[`{matchKey}:FeverStart`] = true
		return
	end

	local remain = Constants.Match.FeverStartSeconds - elapsed
	feverCueThread = task.delay(remain, function()
		feverCueThread = nil
		if not isInitialized or currentMatchKey() ~= matchKey or currentPhase ~= Enums.MatchPhase.Playing then
			return
		end
		if combatClockElapsed() == nil then
			return
		end
		SoundManager.playMatchCue("FeverStart")
	end)
end

-- AreaDataSheet.Bgm. 빈 칸이면 nil 이고, 경기 기본곡 BgmMatch 를 사용합니다.
local function areaBgmAsset(): string?
	if matchState == nil then
		return nil
	end
	local areaId = matchState:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" then
		return nil
	end
	local area = AreaData.getArea(areaId)
	if area == nil or area.Bgm == "" then
		return nil
	end
	return area.Bgm
end

local function desiredMatchBgmAsset(): string?
	if soundDataModule == nil then
		return nil
	end
	local row = soundDataModule.resolve("BgmMatch", 0)
	if row == nil or row.AssetId == "" then
		return nil
	end
	local areaAsset = areaBgmAsset()
	if areaAsset ~= nil and failedAssets[areaAsset] ~= true then
		return areaAsset
	end
	return row.AssetId
end

local function playingBgmAsset(): string?
	local slot = bgmSlots[activeBgmSlot]
	if slot == nil or not slot.Sound.IsPlaying or activeBgmRowId == nil then
		return nil
	end
	return slot.Sound.SoundId
end

local function startMatchBgm(matchKey: string)
	if not isInitialized or currentMatchKey() ~= matchKey or currentPhase ~= Enums.MatchPhase.Playing then
		return
	end

	SoundManager.playBgm("BgmMatch", nil, areaBgmAsset())
	scheduleFeverCue(matchKey)
end

-- Go 표시 시각은 MatchStartUnix 보다 PrepGoSeconds 만큼 앞입니다.
local function secondsSinceGo(): number?
	local elapsed = elapsedSinceMatchStart()
	if elapsed == nil then
		return nil
	end

	return elapsed + Constants.Match.PrepGoSeconds
end

local function scheduleFever(matchKey: string)
	if bgmPlace ~= "Game" then
		return
	end
	local sinceGo = secondsSinceGo()
	if sinceGo == nil then
		return
	end

	local waitForMatchBgm = Constants.Match.BgmMatchDelayAfterGoSeconds - sinceGo
	-- 일시정지가 경기 시작 시각을 다시 기록해도, 이미 재생 중인 지역 BGM 은 유지합니다.
	local playing = playingBgmAsset()
	local desired = desiredMatchBgmAsset()
	if playing ~= nil and desired ~= nil and playing == desired and waitForMatchBgm > 0 then
		return
	end

	cancelFever()
	if waitForMatchBgm <= 0 then
		startMatchBgm(matchKey)
		return
	end

	SoundManager.stopBgm(0.4)
	feverThread = task.delay(waitForMatchBgm, function()
		feverThread = nil
		startMatchBgm(matchKey)
	end)
end

local function syncMatchAudio()
	if matchState == nil then
		currentPhase = nil
		syncRaidPolicy()
		if bgmPlace == "Lobby" then
			SoundManager.playBgm("BgmLobby")
		end
		return
	end

	local phase = matchState:GetAttribute("MatchPhase")
	currentPhase = if typeof(phase) == "string" then phase else nil
	syncRaidPolicy()
	if currentPhase == Enums.MatchPhase.Preparation then
		if lastAppliedPhase ~= Enums.MatchPhase.Preparation then
			SoundManager.resetMatch()
		end
		lastAppliedPhase = Enums.MatchPhase.Preparation
		if bgmPlace == "Lobby" then
			SoundManager.playBgm("BgmLobby")
		else
			SoundManager.stopBgm(0)
		end
		return
	end

	if currentPhase == Enums.MatchPhase.Playing then
		lastAppliedPhase = Enums.MatchPhase.Playing
		scheduleFever(currentMatchKey())
		return
	end

	if currentPhase == Enums.MatchPhase.Ended then
		lastAppliedPhase = Enums.MatchPhase.Ended
		cancelFever()
		cancelFeverCue()
		SoundManager.stopBgm(0.4)
	end
end

local function attachMatchState(folder: Folder)
	if matchState == folder then
		syncMatchAudio()
		return
	end

	matchState = folder
	table.insert(connections, folder:GetAttributeChangedSignal("MatchPhase"):Connect(syncMatchAudio))
	table.insert(connections, folder:GetAttributeChangedSignal("AreaId"):Connect(syncMatchAudio))
	table.insert(connections, folder.Destroying:Connect(function()
		if matchState == folder then
			matchState = nil
			currentPhase = nil
			leaveRaidAudio()
		end
	end))
	table.insert(connections, folder:GetAttributeChangedSignal("MatchStartUnix"):Connect(function()
		if currentPhase == Enums.MatchPhase.Playing then
			scheduleFever(currentMatchKey())
		end
	end))
	table.insert(connections, folder:GetAttributeChangedSignal("MatchEndUnix"):Connect(function()
		if currentPhase == Enums.MatchPhase.Playing then
			scheduleFeverCue(currentMatchKey())
		end
	end))
	table.insert(connections, folder:GetAttributeChangedSignal("PresentationPaused"):Connect(function()
		if currentPhase == Enums.MatchPhase.Playing then
			scheduleFeverCue(currentMatchKey())
		end
	end))
	syncMatchAudio()
end

local function bindWorldVfx(session: number)
	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild("CombatRemotes", 30)
		if session ~= sessionId or not isInitialized or folder == nil or not folder:IsA("Folder") then
			return
		end

		local function bindRemote(remote: Instance)
			if session ~= sessionId or not isInitialized then
				return
			end
			if not remote:IsA("RemoteEvent") or remote.Name ~= "WorldVFX" then
				return
			end
			table.insert(connections, remote.OnClientEvent:Connect(onWorldVfx))
		end

		local existing = folder:FindFirstChild("WorldVFX")
		if existing ~= nil then
			bindRemote(existing)
			return
		end

		table.insert(connections, folder.ChildAdded:Connect(bindRemote))
	end)
end

local function bindButtons(playerGui: PlayerGui)
	local generation = clickGeneration
	local function bindButton(button: GuiButton)
		if button:GetAttribute("SoundClickGeneration") == generation then
			return
		end
		button:SetAttribute("SoundClickGeneration", generation)
		if button:GetAttribute("SuppressUIClick") == true then
			return
		end
		table.insert(connections, button.Activated:Connect(function()
			if generation ~= clickGeneration then
				return
			end
			SoundManager.playSfx("UIClick")
		end))
	end

	local function consider(instance: Instance)
		if instance:IsA("GuiButton") then
			bindButton(instance)
		end
	end

	for _, descendant in playerGui:GetDescendants() do
		consider(descendant)
	end
	table.insert(connections, playerGui.DescendantAdded:Connect(consider))
end

local function bindPlayerGui(session: number)
	task.spawn(function()
		if localPlayer == nil then
			return
		end
		local playerGui = localPlayer:WaitForChild("PlayerGui", 30)
		if session ~= sessionId or not isInitialized or playerGui == nil or not playerGui:IsA("PlayerGui") then
			return
		end
		bindButtons(playerGui)
	end)
end

local function rewardOnce()
	SoundManager.playSfx("Reward")
end

local function bindPlayerAttributes(player: Player)
	local energyLevel = player:GetAttribute("EnergyUpgradeLevel")
	local lastEnergy = if typeof(energyLevel) == "number" then energyLevel else 0
	table.insert(connections, player:GetAttributeChangedSignal("EnergyUpgradeLevel"):Connect(function()
		local level = player:GetAttribute("EnergyUpgradeLevel")
		if typeof(level) == "number" and level > lastEnergy then
			SoundManager.playSfx("Upgrade")
		end
		if typeof(level) == "number" then
			lastEnergy = level
		end
	end))

	table.insert(connections, player:GetAttributeChangedSignal("StageClearDailyRewardId"):Connect(function()
		local rewardId = player:GetAttribute("StageClearDailyRewardId")
		if typeof(rewardId) == "number" and rewardId > 0 then
			rewardOnce()
		end
	end))
	table.insert(connections, player:GetAttributeChangedSignal("StageClearAreaRewardIds"):Connect(function()
		local rewardIds = player:GetAttribute("StageClearAreaRewardIds")
		if typeof(rewardIds) == "string" and rewardIds ~= "" then
			rewardOnce()
		end
	end))
	table.insert(connections, player:GetAttributeChangedSignal("StageClearFirstRewardIds"):Connect(function()
		local rewardIds = player:GetAttribute("StageClearFirstRewardIds")
		if typeof(rewardIds) == "string" and rewardIds ~= "" then
			rewardOnce()
		end
	end))
end

local settingsDisconnect: (() -> ())? = nil

local function bindSettings()
	local SettingsController = require(script.Parent:WaitForChild("SettingsController"))
	settingsDisconnect = SettingsController.onEffectiveChanged(function(settings)
		SoundManager.setBgmVolume(settings.BGMVolume)
		SoundManager.setSfxVolume(settings.SFXVolume)
	end)
end

local function bindPlayerData()
	local haveSnapshot = false
	local unitLevels: { [string]: number } = {}
	local auraPower = 0
	local auraType = ""

	playerDataDisconnect = PlayerDataController.onChanged(function(data: PlayerData)
		if not haveSnapshot then
			haveSnapshot = true
			for key, record in data.Units do
				unitLevels[key] = record.Level
			end
			auraPower = data.Account.AuraPower
			auraType = data.Account.AuraType
			return
		end

		local upgraded = false
		for key, record in data.Units do
			local previous = unitLevels[key]
			if previous ~= nil and record.Level > previous then
				upgraded = true
			end
			unitLevels[key] = record.Level
		end
		if data.Account.AuraPower > auraPower then
			upgraded = true
		end
		auraPower = data.Account.AuraPower
		if data.Account.AuraType ~= auraType then
			auraType = data.Account.AuraType
			SoundManager.playSfx("UIConfirm")
		end
		if upgraded then
			SoundManager.playSfx("Upgrade")
		end
	end)
end

local function preloadAssets()
	if soundDataModule == nil then
		return
	end

	preloadToken += 1
	local token = preloadToken
	local assetIds = soundDataModule.getPreloadAssetIds()
	if bgmPlace == "Game" then
		local seen: { [string]: boolean } = {}
		for _, assetId in assetIds do
			seen[assetId] = true
		end
		for _, areaId in AreaData.getAllAreaIds() do
			local area = AreaData.getArea(areaId)
			if area ~= nil and area.Bgm ~= "" and seen[area.Bgm] ~= true then
				seen[area.Bgm] = true
				table.insert(assetIds, area.Bgm)
			end
		end
	end
	task.spawn(function()
		for index = 1, #assetIds, PRELOAD_BATCH_SIZE do
			if token ~= preloadToken or not isInitialized then
				return
			end

			-- Content strings do not identify the asset type reliably. Pass Sound
			-- instances so ContentProvider uses the audio loading pipeline.
			local batch: { Sound } = {}
			for cursor = index, math.min(index + PRELOAD_BATCH_SIZE - 1, #assetIds) do
				local sound = Instance.new("Sound")
				sound.Name = "SoundPreload"
				sound.Volume = 0
				sound.SoundId = assetIds[cursor]
				sound.Parent = get2DFolder()
				preloadSounds[sound] = true
				table.insert(batch, sound)
			end

			local ok, err = pcall(function()
				ContentProvider:PreloadAsync(batch, function(contentId: string, status: Enum.AssetFetchStatus)
					if token ~= preloadToken or not isInitialized then
						return
					end
					if status ~= Enum.AssetFetchStatus.Success then
						warnOnce(`preload:{contentId}`, `[SoundManager] Audio preload {contentId} status={status}; check Studio's accompanying load/permission error. Preload failure alone does not establish that the asset is unavailable.`)
					end
				end)
			end)
			for _, sound in batch do
				if preloadSounds[sound] then
					preloadSounds[sound] = nil
					sound:Destroy()
				end
			end
			if token ~= preloadToken or not isInitialized then
				return
			end
			if not ok then
				warnOnce(`preload-batch:{index}`, `[SoundManager] Preload batch failed: {err}`)
			end
		end
	end)
end

local function loadSoundData(): boolean
	if soundDataModule ~= nil then
		return true
	end

	local ok, result = pcall(function()
		return require(Shared:WaitForChild("Data"):WaitForChild("SoundData"))
	end)
	if not ok then
		warn(`[SoundManager] SoundData validation failed: {result}`)
		return false
	end

	soundDataModule = result
	return true
end

function SoundManager.destroy()
	sessionId += 1
	isInitialized = false
	preloadToken += 1
	for sound in preloadSounds do
		sound:Destroy()
	end
	table.clear(preloadSounds)
	clickGeneration += 1
	cancelFever()
	leaveRaidAudio()
	if playerDataDisconnect ~= nil then
		playerDataDisconnect()
		playerDataDisconnect = nil
	end
	if settingsDisconnect ~= nil then
		settingsDisconnect()
		settingsDisconnect = nil
	end
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	unwatchUnits()
	destroyAllVoices()
	for _, slot in bgmSlots do
		cancelSlotTween(slot)
		slot.Sound:Destroy()
	end
	table.clear(bgmSlots)
	activeBgmRowId = nil
	activeBgmSlot = 1
	bgmTransition += 1
	matchState = nil
	currentPhase = nil
	lastAppliedPhase = nil
	table.clear(hitTokens)
	table.clear(playedCues)
	table.clear(seenInstanceIds)
	table.clear(dangerState)
	table.clear(failedAssets)
	table.clear(warnedKeys)
	table.clear(lastPlayClock)
	table.clear(lastPlayByKey)
	clearRaidTransient()
	for _, connection in cueLoadConnections do
		connection:Disconnect()
	end
	table.clear(cueLoadConnections)
	for _, sound in cueSounds do
		sound:Destroy()
	end
	table.clear(cueSounds)
	table.clear(cueBaseVolume)
	table.clear(cuePlayToken)
end

function SoundManager.init(options: { Place: "Lobby" | "Game" }?)
	if isInitialized then
		return
	end
	if options ~= nil and (options.Place == "Lobby" or options.Place == "Game") then
		bgmPlace = options.Place
	end
	if not loadSoundData() then
		return
	end

	sessionId += 1
	local session = sessionId
	isInitialized = true
	ensureGroups()
	applyGroupVolumes()
	ensureBgmSlots()
	get2DFolder()

	local existingUnits = Workspace:FindFirstChild("Units")
	if existingUnits ~= nil and existingUnits:IsA("Folder") then
		watchUnits(existingUnits)
	end
	table.insert(connections, Workspace.ChildAdded:Connect(function(child)
		if child:IsA("Folder") and child.Name == "Units" then
			watchUnits(child)
		end
	end))

	local existingMatch = ReplicatedStorage:FindFirstChild("MatchState")
	if existingMatch ~= nil and existingMatch:IsA("Folder") then
		attachMatchState(existingMatch)
	else
		if bgmPlace == "Lobby" then
			SoundManager.playBgm("BgmLobby")
		end
		table.insert(connections, ReplicatedStorage.ChildAdded:Connect(function(child)
			if child.Name == "MatchState" and child:IsA("Folder") then
				attachMatchState(child)
			end
		end))
	end

	bindWorldVfx(session)
	bindPlayerGui(session)
	if localPlayer ~= nil then
		bindPlayerAttributes(localPlayer)
	end
	bindPlayerData()
	bindSettings()
	preloadAssets()
	SoundManager.prepareMatchCues()
end

return SoundManager
