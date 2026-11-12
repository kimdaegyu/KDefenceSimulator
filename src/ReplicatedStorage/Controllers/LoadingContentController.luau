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

type Flight = {
	generation: number,
	done: boolean,
	items: { LoadingPolicy.ContentItem },
	statuses: { [string]: string },
	knownIds: { [string]: boolean },
	batch: ContentBatch,
}

-- 같은 입장에서 PreloadAsync가 끝나기 전에 다시 부르면 요청을 겹치지 않습니다.
-- 겹치면 MeshContentProvider가 간헐적으로 could not fetch 를 냅니다.
local currentFlight: Flight? = nil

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
	queuedClips: { [number]: boolean }?,
	skipImages: { [string]: boolean }?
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
		if skipImages ~= nil and skipImages[instance.Image] == true then
			return
		end
		queueIfHasAsset(batch, seen, instance, mode == "area", { "Image" })
	end
end

local function collectTree(
	batch: ContentBatch,
	seen: { [Instance]: boolean },
	root: Instance,
	mode: string,
	combatClips: { [number]: boolean }?,
	queuedClips: { [number]: boolean }?,
	skipImages: { [string]: boolean }?
)
	collectInstance(batch, seen, root, mode, combatClips, queuedClips, skipImages)
	for _, descendant in root:GetDescendants() do
		collectInstance(batch, seen, descendant, mode, combatClips, queuedClips, skipImages)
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

local function collectPlayContent(
	requiredUnitIds: { number },
	areaFolderName: string,
	skipImages: { [string]: boolean }
): ContentBatch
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
		collectTree(batch, seen, areaRoot, "area", nil, nil, skipImages)
	end
	local placed = Workspace:FindFirstChild("Map")
	local visuals = if placed ~= nil then placed:FindFirstChild("AreaVisuals") else nil
	if visuals ~= nil then
		for _, child in visuals:GetChildren() do
			if child.Name == "RedTeam_Tower" or child.Name == "BlueTeam_Tower" then
				collectTree(batch, seen, child, "area", nil, nil, skipImages)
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
				collectTree(batch, seen, child, "unit", combatClips, queuedClips, skipImages)
			end
		end
	end

	local projectiles = ReplicatedStorage:FindFirstChild("ProjectileAssets")
	if projectiles ~= nil then
		collectTree(batch, seen, projectiles, "projectile", nil, nil, skipImages)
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

local CONTENT_PROPERTIES = {
	"MeshId",
	"TextureID",
	"TextureId",
	"Texture",
	"AnimationId",
	"SoundId",
	"Image",
	"ShirtTemplate",
	"PantsTemplate",
	"Graphic",
	"ColorMap",
	"MetalnessMap",
	"NormalMap",
	"RoughnessMap",
}

local function assetKey(value: string): string
	return string.match(value, "(%d+)%s*$") or value
end

local function fetchStatusName(contentId: string): string
	local ok, status = pcall(function()
		return ContentProvider:GetAssetFetchStatus(contentId)
	end)
	if not ok or typeof(status) ~= "EnumItem" then
		return "None"
	end
	return status.Name
end

local function rememberStatus(created: Flight, contentId: string, statusName: string)
	if created.statuses[contentId] ~= "Success" then
		created.statuses[contentId] = statusName
	end
	local key = assetKey(contentId)
	if key ~= contentId and created.statuses[key] ~= "Success" then
		created.statuses[key] = statusName
	end
end

local function contentReady(contentId: string, statuses: { [string]: string }): boolean
	if statuses[contentId] == "Success" or statuses[assetKey(contentId)] == "Success" then
		return true
	end
	return fetchStatusName(contentId) == "Success"
end

local function instanceContentIds(instance: Instance): { string }
	local ids: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, propertyName in CONTENT_PROPERTIES do
		local ok, value = pcall(function()
			return (instance :: any)[propertyName]
		end)
		if ok and type(value) == "string" and hasAssetId(value) and not isLegacyFaceAsset(value) then
			local key = assetKey(value)
			if not seen[key] then
				seen[key] = true
				table.insert(ids, value)
			end
		end
	end
	return ids
end

local function instanceReady(instance: Instance, statuses: { [string]: string }): boolean
	local ids = instanceContentIds(instance)
	if #ids == 0 then
		return false
	end
	for _, contentId in ids do
		if not contentReady(contentId, statuses) then
			return false
		end
	end
	return true
end

local function pendingInstances(instances: { Instance }, statuses: { [string]: string }): { Instance }
	local pending: { Instance } = {}
	for _, instance in instances do
		if not instanceReady(instance, statuses) then
			table.insert(pending, instance)
		end
	end
	return pending
end

local function promoteFetchedSuccess(created: Flight)
	for _, item in created.items do
		if created.statuses[item.Id] ~= "Success" and fetchStatusName(item.Id) == "Success" then
			rememberStatus(created, item.Id, "Success")
		end
	end
end

local function evaluationOf(created: Flight, timedOut: boolean): LoadingPolicy.PreloadEvaluation
	if created.done then
		promoteFetchedSuccess(created)
	end
	return LoadingPolicy.evaluatePreload(
		LoadingPolicy.dedupeContent(created.items),
		created.statuses,
		timedOut and not created.done
	)
end

local function finishFlight(created: Flight)
	restoreSavedAssets(created.batch)
	destroyTemporary(created.batch)
	created.done = true
end

local function beginFlight(batch: ContentBatch, generation: number): Flight
	local created: Flight = {
		generation = generation,
		done = false,
		items = {},
		statuses = {},
		knownIds = {},
		batch = batch,
	}
	currentFlight = created

	local function record(contentId: string, statusName: string, required: boolean, kind: LoadingPolicy.ContentKind)
		if created.generation ~= activeGeneration then
			return
		end
		rememberStatus(created, contentId, statusName)
		if created.knownIds[contentId] then
			return
		end
		created.knownIds[contentId] = true
		table.insert(created.items, {
			Id = contentId,
			Required = required,
			Kind = kind,
		})
	end

	local function preloadList(instances: { Instance }, required: boolean, kind: LoadingPolicy.ContentKind): boolean
		if #instances == 0 then
			return true
		end
		local invokeOk = pcall(function()
			ContentProvider:PreloadAsync(instances, function(contentId: string, status: Enum.AssetFetchStatus)
				record(contentId, status.Name, required, kind)
			end)
		end)
		if not invokeOk and required then
			record("content-instance", "Failure", true, "Mesh")
		end
		return invokeOk
	end

	task.spawn(function()
		local requiredOk = preloadList(batch.Required, true, "Mesh")
		if requiredOk and created.generation == activeGeneration then
			preloadList(batch.Optional, false, "Sound")
		end
		finishFlight(created)
	end)

	return created
end

local function waitFlight(created: Flight, generation: number, deadline: number)
	while not created.done and os.clock() < deadline and generation == activeGeneration do
		task.wait(0.05)
	end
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
	generation: number,
	skipImages: { [string]: boolean }?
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

	local function resultOf(preload: LoadingPolicy.PreloadEvaluation): LoadResult
		return {
			Preload = preload,
			StreamReady = streamReady,
			StreamingEnabled = streamingEnabled,
		}
	end

	local deadline = os.clock() + Constants.Loading.ContentTimeoutSeconds
	local created = currentFlight
	if created ~= nil and created.generation ~= generation then
		created = nil
	end
	if created ~= nil and not created.done then
		-- 이미 받는 중이면 새 PreloadAsync를 만들지 않고 그 요청이 끝나기를 기다립니다.
		waitFlight(created, generation, deadline)
	end
	if generation ~= activeGeneration then
		return resultOf(LoadingPolicy.evaluatePreload({}, {}, true))
	end
	if created ~= nil and created.done then
		local evaluation = evaluationOf(created, false)
		if evaluation.Ok or os.clock() >= deadline then
			return resultOf(evaluation)
		end
	elseif created ~= nil then
		return resultOf(evaluationOf(created, true))
	end

	local batch = collectPlayContent(requiredUnitIds, areaFolderName, skipImages or {})
	if created ~= nil then
		batch.Required = pendingInstances(batch.Required, created.statuses)
		batch.Optional = pendingInstances(batch.Optional, created.statuses)
		if #batch.Required == 0 then
			local evaluation = evaluationOf(created, false)
			local unresolved = false
			for _, failedId in evaluation.FailedIds do
				if not contentReady(failedId, created.statuses) then
					unresolved = true
					break
				end
			end
			if not unresolved then
				evaluation.Ok = true
				evaluation.Reason = ""
				evaluation.Failed = 0
				evaluation.FailedIds = {}
			end
			return resultOf(evaluation)
		end
	end
	if os.clock() >= deadline or generation ~= activeGeneration then
		local emptyTimedOut = LoadingPolicy.evaluatePreload({}, {}, true)
		return resultOf(if created ~= nil then evaluationOf(created, true) else emptyTimedOut)
	end

	local flight = beginFlight(batch, generation)
	waitFlight(flight, generation, deadline)
	if generation ~= activeGeneration then
		return resultOf(LoadingPolicy.evaluatePreload({}, {}, true))
	end
	return resultOf(evaluationOf(flight, not flight.done))
end

function LoadingContentController.cancel()
	activeGeneration += 1
end

return LoadingContentController
