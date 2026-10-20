--!strict
--[[
	LoadingContentController (Client)
	역할: 이번 플레이의 지역·유닛·전투 효과만 ContentProvider 로 받습니다.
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

local function pushAsset(items: { LoadingPolicy.ContentItem }, assetId: string, required: boolean, kind: LoadingPolicy.ContentKind)
	if assetId == "" or assetId == "rbxassetid://0" then
		return
	end
	table.insert(items, {
		Id = assetId,
		Required = required,
		Kind = kind,
	})
end

local function collectInstance(items: { LoadingPolicy.ContentItem }, instance: Instance, mode: string)
	local meshRequired = mode ~= "optional"
	local effectRequired = mode == "unit" or mode == "projectile"
	local effectKind: LoadingPolicy.ContentKind = if effectRequired then "CombatEffect" else "Sound"

	if instance:IsA("MeshPart") then
		pushAsset(items, instance.MeshId, meshRequired, "Mesh")
		pushAsset(items, instance.TextureID, meshRequired, "Texture")
	elseif instance:IsA("SpecialMesh") then
		pushAsset(items, instance.MeshId, meshRequired, "Mesh")
		pushAsset(items, instance.TextureId, meshRequired, "Texture")
	elseif instance:IsA("Decal") or instance:IsA("Texture") then
		pushAsset(items, instance.Texture, meshRequired, "Texture")
	elseif instance:IsA("Shirt") then
		pushAsset(items, instance.ShirtTemplate, meshRequired, "Texture")
	elseif instance:IsA("Pants") then
		pushAsset(items, instance.PantsTemplate, meshRequired, "Texture")
	elseif instance:IsA("ShirtGraphic") then
		pushAsset(items, instance.Graphic, meshRequired, "Texture")
	elseif instance:IsA("SurfaceAppearance") then
		pushAsset(items, instance.ColorMap, meshRequired, "Texture")
		pushAsset(items, instance.MetalnessMap, meshRequired, "Texture")
		pushAsset(items, instance.NormalMap, meshRequired, "Texture")
		pushAsset(items, instance.RoughnessMap, meshRequired, "Texture")
	elseif instance:IsA("ParticleEmitter") then
		pushAsset(items, instance.Texture, effectRequired, effectKind)
	elseif instance:IsA("Beam") then
		pushAsset(items, instance.Texture, effectRequired, effectKind)
	elseif instance:IsA("Trail") then
		pushAsset(items, instance.Texture, effectRequired, effectKind)
	elseif instance:IsA("Animation") then
		pushAsset(items, instance.AnimationId, mode == "unit", "Animation")
	elseif instance:IsA("Sound") then
		pushAsset(items, instance.SoundId, false, "Sound")
	elseif instance:IsA("ImageLabel") then
		if mode == "area" then
			pushAsset(items, instance.Image, true, "AreaImage")
		else
			pushAsset(items, instance.Image, false, "Portrait")
		end
	elseif instance:IsA("ImageButton") then
		if mode == "area" then
			pushAsset(items, instance.Image, true, "AreaImage")
		else
			pushAsset(items, instance.Image, false, "Portrait")
		end
	end
end

local function collectTree(items: { LoadingPolicy.ContentItem }, root: Instance, mode: string)
	collectInstance(items, root, mode)
	for _, descendant in root:GetDescendants() do
		collectInstance(items, descendant, mode)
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

local function collectPlayContent(requiredUnitIds: { number }, areaFolderName: string): { LoadingPolicy.ContentItem }
	local items: { LoadingPolicy.ContentItem } = {}
	local wanted: { [string]: boolean } = {}
	for _, unitId in requiredUnitIds do
		wanted[tostring(unitId)] = true
	end

	local areaRoot = findAreaRoot(areaFolderName)
	if areaRoot ~= nil then
		collectTree(items, areaRoot, "area")
	end
	local placed = Workspace:FindFirstChild("Map")
	local visuals = if placed ~= nil then placed:FindFirstChild("AreaVisuals") else nil
	if visuals ~= nil then
		for _, child in visuals:GetChildren() do
			if child.Name == "RedTeam_Tower" or child.Name == "BlueTeam_Tower" then
				collectTree(items, child, "area")
			end
		end
	end

	local preload = ReplicatedStorage:FindFirstChild("UnitModelPreload")
	if preload ~= nil then
		for _, child in preload:GetChildren() do
			if wanted[child.Name] then
				collectTree(items, child, "unit")
			end
		end
	end

	local projectiles = ReplicatedStorage:FindFirstChild("ProjectileAssets")
	if projectiles ~= nil then
		collectTree(items, projectiles, "projectile")
	end

	for _, animationId in UnitAnimationUtil.collectCombatAnimationIds(requiredUnitIds) do
		if animationId > 0 then
			pushAsset(items, `rbxassetid://{animationId}`, true, "Animation")
		end
	end

	return LoadingPolicy.dedupeContent(items)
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

	local items = collectPlayContent(requiredUnitIds, areaFolderName)
	local statuses: { [string]: string } = {}
	local idList: { string } = {}
	for _, item in items do
		table.insert(idList, item.Id)
	end

	if #idList == 0 then
		return {
			Preload = LoadingPolicy.evaluatePreload(items, statuses, false),
			StreamReady = streamReady,
			StreamingEnabled = streamingEnabled,
		}
	end

	local finished = false
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(idList, function(contentId: string, status: Enum.AssetFetchStatus)
				if generation ~= activeGeneration then
					return
				end
				statuses[contentId] = status.Name
			end)
		end)
		finished = true
	end)

	local deadline = os.clock() + Constants.Loading.ContentTimeoutSeconds
	while not finished and os.clock() < deadline do
		if generation ~= activeGeneration then
			break
		end
		task.wait(0.05)
	end

	local timedOut = not finished or generation ~= activeGeneration
	return {
		Preload = LoadingPolicy.evaluatePreload(items, statuses, timedOut and generation == activeGeneration),
		StreamReady = streamReady,
		StreamingEnabled = streamingEnabled,
	}
end

function LoadingContentController.cancel()
	activeGeneration += 1
end

return LoadingContentController
