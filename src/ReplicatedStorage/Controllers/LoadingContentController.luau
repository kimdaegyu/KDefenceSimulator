--!strict
--[[
	LoadingContentController (Client)
	역할: 이번 플레이의 지역·유닛·전투 효과만 ContentProvider 로 받습니다.
	에셋 ID 문자열은 이미지로 요청되므로 넘기지 않고, 메시·애니메이션 인스턴스를 넘깁니다.
	반환값이나 pcall 성공만으로 완료로 보지 않고, 항목별 AssetFetchStatus 를 확인합니다.
	모델 복제 확인은 이 모듈 밖에서 따로 합니다. 초상화는 모델 준비를 대신하지 않습니다.
]]

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local UnitAnimationUtil = require(Util:WaitForChild("UnitAnimationUtil"))

export type LoadResult = {
	Preload: LoadingPolicy.PreloadEvaluation,
	StreamReady: boolean,
	StreamingEnabled: boolean,
}

local LoadingContentController = {}

local activeGeneration = 0

type SavedAsset = {
	Instance: Instance,
	Property: string,
	Value: string,
}

type ContentBatch = {
	Required: { Instance },
	Optional: { Instance },
	Temporary: { Instance },
	SavedAssets: { SavedAsset },
}

local function hasAssetId(assetId: string): boolean
	return assetId ~= "" and assetId ~= "rbxassetid://0"
end

-- 기본 얼굴 rbxasset://textures/face.png 은 프리로드에서 rbxassetid://2013975 로 바뀝니다.
-- 그 번호는 받아오기에 실패하고, 실패 하나가 전투 입장 전체를 막습니다.
-- 프리로드 동안만 비우고, 끝난 뒤 되돌려 얼굴은 남기고 입장만 막지 않습니다.
local LEGACY_FACE_ASSET_ID = "2013975"

local function isLegacyFaceAsset(assetId: string): boolean
	if string.find(assetId, "textures/face.png", 1, true) ~= nil then
		return true
	end
	return string.match(assetId, "(%d+)%s*$") == LEGACY_FACE_ASSET_ID
end

local function queueInstance(list: { Instance }, seen: { [Instance]: boolean }, instance: Instance)
	if seen[instance] then
		return
	end
	seen[instance] = true
	table.insert(list, instance)
end

-- rbxassetid 문자열은 이미지로 요청되어 메시·애니메이션이 타입 불일치로 실패합니다.
-- 인스턴스를 넘기면 엔진이 속성 종류에 맞는 타입으로 받습니다.
local function queueIfHasAsset(
	batch: ContentBatch,
	seen: { [Instance]: boolean },
	instance: Instance,
	required: boolean,
	propertyNames: { string }
)
	local sawLoadable = false
	for _, propertyName in propertyNames do
		local ok, value = pcall(function()
			return (instance :: any)[propertyName]
		end)
		if not ok or type(value) ~= "string" then
			local list = if required then batch.Required else batch.Optional
			queueInstance(list, seen, instance)
			return
		end
		if isLegacyFaceAsset(value) then
			table.insert(batch.SavedAssets, {
				Instance = instance,
				Property = propertyName,
				Value = value,
			})
			pcall(function()
				(instance :: any)[propertyName] = ""
			end)
			continue
		end
		if hasAssetId(value) then
			sawLoadable = true
		end
	end
	if not sawLoadable then
		return
	end

	local list = if required then batch.Required else batch.Optional
	queueInstance(list, seen, instance)
end

local function restoreSavedAssets(batch: ContentBatch)
	for _, saved in batch.SavedAssets do
		if saved.Instance.Parent ~= nil then
			pcall(function()
				(saved.Instance :: any)[saved.Property] = saved.Value
			end)
		end
	end
	table.clear(batch.SavedAssets)
end

local function animationClipId(animation: Animation): number?
	local digits = string.match(animation.AnimationId, "(%d+)")
	if digits == nil then
		return nil
	end
	return tonumber(digits)
end

local function collectInstance(
	batch: ContentBatch,
	seen: { [Instance]: boolean },
	instance: Instance,
	mode: string,
	combatClips: { [number]: boolean }?,
	queuedClips: { [number]: boolean }?
)
	local meshRequired = mode ~= "optional"
	local effectRequired = mode == "unit" or mode == "projectile"

	if instance:IsA("MeshPart") then
		queueIfHasAsset(batch, seen, instance, meshRequired, { "MeshId", "TextureID" })
	elseif instance:IsA("SpecialMesh") then
		queueIfHasAsset(batch, seen, instance, meshRequired, { "MeshId", "TextureId" })
	elseif instance:IsA("Decal") or instance:IsA("Texture") then
		queueIfHasAsset(batch, seen, instance, meshRequired, { "Texture" })
	elseif instance:IsA("Shirt") then
		queueIfHasAsset(batch, seen, instance, meshRequired, { "ShirtTemplate" })
	elseif instance:IsA("Pants") then
		queueIfHasAsset(batch, seen, instance, meshRequired, { "PantsTemplate" })
	elseif instance:IsA("ShirtGraphic") then
		queueIfHasAsset(batch, seen, instance, meshRequired, { "Graphic" })
	elseif instance:IsA("SurfaceAppearance") then
		local list = if meshRequired then batch.Required else batch.Optional
		queueInstance(list, seen, instance)
	elseif instance:IsA("ParticleEmitter") or instance:IsA("Beam") or instance:IsA("Trail") then
		queueIfHasAsset(batch, seen, instance, effectRequired, { "Texture" })
	elseif instance:IsA("Animation") then
		-- 2510242378 같은 값은 걷기 카탈로그 묶음이라 Animation 으로 받으면 타입 불일치가 납니다.
		-- 서버가 풀어 둔 Anim_Walk/Anim_Attack 클립만 받습니다.
		local clipId = animationClipId(instance)
		if mode ~= "unit" or combatClips == nil or clipId == nil or combatClips[clipId] ~= true then
			return
		end
		queueIfHasAsset(batch, seen, instance, true, { "AnimationId" })
		if queuedClips ~= nil then
			queuedClips[clipId] = true
		end
	elseif instance:IsA("Sound") then
		queueIfHasAsset(batch, seen, instance, false, { "SoundId" })
	elseif instance:IsA("ImageLabel") or instance:IsA("ImageButton") then
		queueIfHasAsset(batch, seen, instance, mode == "area", { "Image" })
	end
end

local function collectTree(
	batch: ContentBatch,
	seen: { [Instance]: boolean },
	root: Instance,
	mode: string,
	combatClips: { [number]: boolean }?,
	queuedClips: { [number]: boolean }?
)
	collectInstance(batch, seen, root, mode, combatClips, queuedClips)
	for _, descendant in root:GetDescendants() do
		collectInstance(batch, seen, descendant, mode, combatClips, queuedClips)
	end
end

local function findAreaRoot(areaFolderName: string): Instance?
	local map = Workspace:FindFirstChild("Map")
	if map == nil then
		return nil
	end
	local placed = map:FindFirstChild("AreaVisuals")
	if placed == nil then
		return nil
	end
	return placed:FindFirstChild(areaFolderName)
end

local function collectPlayContent(requiredUnitIds: { number }, areaFolderName: string): ContentBatch
	local batch: ContentBatch = {
		Required = {},
		Optional = {},
		Temporary = {},
		SavedAssets = {},
	}
	local seen: { [Instance]: boolean } = {}
	local wanted: { [string]: boolean } = {}
	for _, unitId in requiredUnitIds do
		wanted[tostring(unitId)] = true
	end

	local areaRoot = findAreaRoot(areaFolderName)
	if areaRoot ~= nil then
		collectTree(batch, seen, areaRoot, "area")
	end
	local placed = Workspace:FindFirstChild("Map")
	local visuals = if placed ~= nil then placed:FindFirstChild("AreaVisuals") else nil
	if visuals ~= nil then
		for _, child in visuals:GetChildren() do
			if child.Name == "RedTeam_Tower" or child.Name == "BlueTeam_Tower" then
				collectTree(batch, seen, child, "area")
			end
		end
	end

	local combatClips: { [number]: boolean } = {}
	local queuedClips: { [number]: boolean } = {}
	local preload = ReplicatedStorage:FindFirstChild("UnitModelPreload")
	if preload ~= nil then
		for _, child in preload:GetChildren() do
			if wanted[child.Name] then
				if child:IsA("Model") then
					for _, animationId in UnitAnimationUtil.collectModelCombatAnimationIds(child) do
						if animationId > 0 then
							combatClips[animationId] = true
						end
					end
				end
				collectTree(batch, seen, child, "unit", combatClips, queuedClips)
			end
		end
	end

	local projectiles = ReplicatedStorage:FindFirstChild("ProjectileAssets")
	if projectiles ~= nil then
		collectTree(batch, seen, projectiles, "projectile")
	end

	for animationId, needed in combatClips do
		if needed == true and queuedClips[animationId] ~= true then
			local animation = Instance.new("Animation")
			animation.Name = "LoadingCombatAnimation"
			animation.AnimationId = `rbxassetid://{animationId}`
			table.insert(batch.Required, animation)
			table.insert(batch.Temporary, animation)
		end
	end

	return batch
end

local function destroyTemporary(batch: ContentBatch)
	for _, instance in batch.Temporary do
		instance:Destroy()
	end
	table.clear(batch.Temporary)
end

local function waitForStream(areaFolderName: string): (boolean, boolean)
	if not Workspace.StreamingEnabled then
		return true, false
	end
	local player = Players.LocalPlayer
	local areaRoot = findAreaRoot(areaFolderName)
	local position = Vector3.zero
	if areaRoot ~= nil and areaRoot:IsA("Model") then
		position = areaRoot:GetPivot().Position
	elseif areaRoot ~= nil then
		local part = areaRoot:FindFirstChildWhichIsA("BasePart", true)
		if part ~= nil then
			position = part.Position
		end
	else
		local map = Workspace:FindFirstChild("Map")
		local core = if map ~= nil then map:FindFirstChild("GameplayCore") else nil
		local origin = if core ~= nil then core:FindFirstChild("MapOrigin") else nil
		if origin ~= nil and origin:IsA("BasePart") then
			position = origin.Position
		end
	end

	local timeout = Constants.Loading.StreamingTimeoutSeconds
	local started = os.clock()
	local finished = false
	local callOk = false
	task.spawn(function()
		callOk = pcall(function()
			player:RequestStreamAroundAsync(position, timeout)
		end)
		finished = true
	end)
	local deadline = started + timeout + 1
	while not finished and os.clock() < deadline do
		task.wait(0.05)
	end
	local elapsed = os.clock() - started
	local timedOut = (not finished) or elapsed >= timeout - 0.05
	return finished and callOk and not timedOut, true
end

function LoadingContentController.load(
	requiredUnitIds: { number },
	areaFolderName: string,
	generation: number
): LoadResult
	activeGeneration = generation
	local streamReady, streamingEnabled = waitForStream(areaFolderName)
	if generation ~= activeGeneration then
		return {
			Preload = LoadingPolicy.evaluatePreload({}, {}, true),
			StreamReady = false,
			StreamingEnabled = streamingEnabled,
		}
	end
	if LoadingPolicy.streamingBlocksStart(streamingEnabled, streamReady) then
		return {
			Preload = {
				Ok = false,
				Reason = "LD-STREAM",
				Requested = 0,
				Succeeded = 0,
				Failed = 0,
				FailedIds = {},
			},
			StreamReady = false,
			StreamingEnabled = true,
		}
	end

	local batch = collectPlayContent(requiredUnitIds, areaFolderName)
	local items: { LoadingPolicy.ContentItem } = {}
	local statuses: { [string]: string } = {}
	local knownIds: { [string]: boolean } = {}

	local function preloadInstances(instances: { Instance }, required: boolean, kind: LoadingPolicy.ContentKind, deadline: number): boolean
		if #instances == 0 then
			if required then
				destroyTemporary(batch)
			end
			return true
		end
		if generation ~= activeGeneration or os.clock() >= deadline then
			if required then
				destroyTemporary(batch)
			end
			return false
		end

		local invokeOk = true
		local finished = false
		task.spawn(function()
			local ok = pcall(function()
				ContentProvider:PreloadAsync(instances, function(contentId: string, status: Enum.AssetFetchStatus)
					if generation ~= activeGeneration then
						return
					end
					statuses[contentId] = status.Name
					if knownIds[contentId] then
						return
					end
					knownIds[contentId] = true
					table.insert(items, {
						Id = contentId,
						Required = required,
						Kind = kind,
					})
				end)
			end)
			invokeOk = ok
			finished = true
			if required then
				destroyTemporary(batch)
			end
		end)

		while not finished and os.clock() < deadline do
			if generation ~= activeGeneration then
				break
			end
			task.wait(0.05)
		end

		if not invokeOk then
			local failureId = if required then "content-instance" else "optional-content"
			if not knownIds[failureId] then
				knownIds[failureId] = true
				table.insert(items, {
					Id = failureId,
					Required = required,
					Kind = kind,
				})
				statuses[failureId] = "Failure"
			end
		end

		return finished and generation == activeGeneration
	end

	local deadline = os.clock() + Constants.Loading.ContentTimeoutSeconds
	local requiredFinished = preloadInstances(batch.Required, true, "Mesh", deadline)
	if requiredFinished and generation == activeGeneration then
		preloadInstances(batch.Optional, false, "Sound", deadline)
	end

	local timedOut = generation == activeGeneration and not requiredFinished
	restoreSavedAssets(batch)
	return {
		Preload = LoadingPolicy.evaluatePreload(LoadingPolicy.dedupeContent(items), statuses, timedOut),
		StreamReady = streamReady,
		StreamingEnabled = streamingEnabled,
	}
end

function LoadingContentController.cancel()
	activeGeneration += 1
end

return LoadingContentController
