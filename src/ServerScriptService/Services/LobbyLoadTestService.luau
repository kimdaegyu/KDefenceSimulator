--!strict
--[[
	LobbyLoadTestService (Server, Lobby, Studio 전용)
	역할: 로비 렌더링 부하를 보기 위한 R15 NPC 를 만들고 지웁니다.
	      실제 Player 가 아니며 PlayerData·보상·파티·초대에는 넣지 않습니다.
	      유저리스트에는 더미 닉네임 행만 올립니다.

	배치: 카메라가 있는 플레이어의 발밑 바닥을 기준으로 합니다.
	      Workspace.SpawnLocation 만 보면 진행 지역 스폰과 어긋나 화면에 안 나옵니다.
	충돌: 그룹 LobbyLoadTestNpc 는 같은 그룹끼리 충돌하지 않습니다.
	      Default(바닥·벽·실제 플레이어)와는 충돌해 바닥에 서고 벽에 막힙니다.
	      CanTouch 는 꺼서 맵의 Touched 트리거를 울리지 않습니다.
	네트워크 소유권: 이동 중 HumanoidRootPart 는 서버가 소유합니다.
	      자동 소유권을 끄므로 테스트 클라이언트 한 명이 45체의 물리 소유자가 되지 않습니다.
	      대기 중에는 HumanoidRootPart 만 고정합니다. 팔다리를 같이 고정하면 몸이 클라이언트에서 사라지고 오오라만 남습니다.
]]

local CollectionService = game:GetService("CollectionService")
local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")

local AccountLevelData = require(Data:WaitForChild("AccountLevelData"))
local AuraPowerData = require(Data:WaitForChild("AuraPowerData"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local LobbyLoadTestRules = require(Shared:WaitForChild("LobbyLoadTestRules"))
local TowerTierUtil = require(Shared:WaitForChild("Util"):WaitForChild("TowerTierUtil"))

type Cell = LobbyLoadTestRules.Cell
type Box = LobbyLoadTestRules.Box

type GridCell = {
	X: number,
	Z: number,
	Y: number,
	Ix: number,
	Iz: number,
}

type Bot = {
	Index: number,
	Model: Model,
	Humanoid: Humanoid,
	Root: BasePart,
	WalkSpeed: number,
	Home: Cell,
	Yaw: number,
	Options: { Cell },
	Rng: number,
	IdleTrack: AnimationTrack?,
	WalkTrack: AnimationTrack?,
	IdleAnimation: Animation?,
	WalkAnimation: Animation?,
	Moving: boolean,
	MoveDeadline: number,
	NextMoveAt: number,
	Retries: number,
	PlacedRootY: number,
}

local COLLISION_GROUP = "LobbyLoadTestNpc"
local AREAS_NAME = "Areas"
local EFFECT_FOLDER_NAME = "ClientAuraEffects"
local OUTFIT_ID = 131929496
local FALLBACK_IDLE_ANIMATION = "rbxassetid://507766666"
local FALLBACK_WALK_ANIMATION = "rbxassetid://507777826"
local GRID_STEP = 4
local SCAN_RADIUS = 176
local FORBIDDEN_PADDING = 3
local TRIGGER_SPAN = 24
local CLIFF_DROP = 4
local PLAYER_CLEARANCE = 4
local FLOOR_BAND = 6
local PLACE_Y = 1.45
local VIEW_RADII = { 48, 80, 120, SCAN_RADIUS }
local MOVE_DWELL = 2.4
local SCHEDULER_STEP = 0.25
local APPEARANCE_WAIT = 8
local SKIN_TONES = {
	Color3.fromRGB(255, 204, 153),
	Color3.fromRGB(86, 66, 54),
}

local SMALL_PAD_NAMES: { [string]: boolean } = {
	Base = true,
	Pad = true,
	Portal = true,
	Shop = true,
	Gacha = true,
	Trigger = true,
}

local LobbyLoadTestService = {}

local session = LobbyLoadTestRules.newSession()
local placeName = ""
local bots: { Bot } = {}
local connections: { RBXScriptConnection } = {}
local activePool: { HumanoidDescription }? = nil
local collisionReady = false
local cachedIdleAnimation: string? = nil
local cachedWalkAnimation: string? = nil
local warnedFallbackAnimation = false
local warnedIncompleteStats = false
local announcedEmptyMove = false

local finishMove: (Bot, boolean) -> ()
local beginMove: (Bot) -> ()

local function warnOnceAnimation()
	if warnedFallbackAnimation then
		return
	end
	warnedFallbackAnimation = true
	warn("[LobbyLoadTest] 플레이어 Animate 클립을 찾지 못해 기본 R15 Idle·Walk 를 사용합니다.")
end

local function destroyPool(pool: { HumanoidDescription }?)
	if pool == nil then
		return
	end
	for _, description in pool do
		pcall(function()
			description:Destroy()
		end)
	end
end

local function releasePool(pool: { HumanoidDescription })
	if activePool ~= pool then
		return
	end
	activePool = nil
	destroyPool(pool)
end

local function stopTrack(track: AnimationTrack?)
	if track == nil then
		return
	end
	pcall(function()
		track:Stop(0)
		track:Destroy()
	end)
end

local function publishDirectory()
	local module = script.Parent:FindFirstChild("LobbyPlayerDirectoryService")
	if module == nil or not module:IsA("ModuleScript") then
		return
	end
	local ok, directory = pcall(require, module)
	if ok and typeof(directory) == "table" and typeof(directory.refresh) == "function" then
		directory.refresh()
	end
end

local function wipe()
	local oldBots = bots
	bots = {}
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)

	for _, bot in oldBots do
		stopTrack(bot.IdleTrack)
		stopTrack(bot.WalkTrack)
		if bot.IdleAnimation ~= nil then
			bot.IdleAnimation:Destroy()
		end
		if bot.WalkAnimation ~= nil then
			bot.WalkAnimation:Destroy()
		end
		if bot.Model.Parent ~= nil then
			bot.Model:Destroy()
		end
	end

	local folder = Workspace:FindFirstChild(LobbyLoadTestRules.FolderName)
	if folder ~= nil and folder:IsA("Folder") then
		for _, child in folder:GetChildren() do
			child:Destroy()
		end
	end

	destroyPool(activePool)
	activePool = nil
	announcedEmptyMove = false
	publishDirectory()
end

local function allow(): boolean
	local enabled = IngameConstants.LobbyLoadTest.Enabled == true
	local accepted, reason = LobbyLoadTestRules.canRun(RunService:IsStudio(), placeName, enabled)
	if accepted then
		return true
	end
	if reason == "studio" then
		warn("[LobbyLoadTest] 라이브 서버에서는 실행하지 않습니다.")
	elseif reason == "place" then
		warn("[LobbyLoadTest] Lobby Place 가 아니므로 실행하지 않습니다.")
	else
		print("[LobbyLoadTest] Enabled=false 이므로 캐릭터를 만들지 않습니다.")
	end
	return false
end

local function auraTypeList(): { string }
	local listed = {}
	local seen: { [string]: boolean } = {}
	for _, value in Enums.AuraType do
		if typeof(value) == "string" and Enums.parseAuraType(value) ~= nil and seen[value] ~= true then
			seen[value] = true
			table.insert(listed, value)
		end
	end
	table.sort(listed)
	return listed
end

local function keywordForbidden(name: string): boolean
	local lower = string.lower(name)
	return string.find(lower, "portal", 1, true) ~= nil
		or string.find(lower, "gacha", 1, true) ~= nil
		or string.find(lower, "shop", 1, true) ~= nil
		or string.find(lower, "trigger", 1, true) ~= nil
end

local function isSmallTrigger(part: BasePart): boolean
	local span = math.max(part.Size.X, part.Size.Z)
	if span > TRIGGER_SPAN then
		return false
	end
	if part.Name == "AreaBase" or part.Name == "Force" then
		return true
	end
	if SMALL_PAD_NAMES[part.Name] == true or keywordForbidden(part.Name) then
		return true
	end
	return part:FindFirstChildWhichIsA("ProximityPrompt") ~= nil or part:FindFirstChildWhichIsA("ClickDetector") ~= nil
end

local function partForbidden(part: BasePart, stood: BasePart?): boolean
	if stood ~= nil and part == stood then
		return false
	end
	return isSmallTrigger(part)
end

local function worldBox(part: BasePart, padding: number): Box
	local cf = part.CFrame
	local half = part.Size * 0.5
	local hx = half.X
	local hy = half.Y
	local hz = half.Z
	local spanX = math.abs(cf.RightVector.X) * hx + math.abs(cf.UpVector.X) * hy + math.abs(cf.LookVector.X) * hz
	local spanZ = math.abs(cf.RightVector.Z) * hx + math.abs(cf.UpVector.Z) * hy + math.abs(cf.LookVector.Z) * hz
	return {
		MinX = cf.Position.X - spanX - padding,
		MaxX = cf.Position.X + spanX + padding,
		MinZ = cf.Position.Z - spanZ - padding,
		MaxZ = cf.Position.Z + spanZ + padding,
	}
end

local function collectBoxes(stood: BasePart?): { Box }
	local boxes = {}
	for _, descendant in Workspace:GetDescendants() do
		if descendant:IsA("BasePart") and descendant ~= stood and isSmallTrigger(descendant) then
			table.insert(boxes, worldBox(descendant, FORBIDDEN_PADDING))
		end
	end
	return boxes
end

local function placementParams(excludeAreas: boolean): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = false
	params.IgnoreWater = true
	local filter = {}
	local tests = Workspace:FindFirstChild(LobbyLoadTestRules.FolderName)
	if tests ~= nil then
		table.insert(filter, tests)
	end
	local effects = Workspace:FindFirstChild(EFFECT_FOLDER_NAME)
	if effects ~= nil then
		table.insert(filter, effects)
	end
	if excludeAreas then
		local areas = Workspace:FindFirstChild(AREAS_NAME)
		if areas ~= nil then
			table.insert(filter, areas)
		end
	end
	for _, player in Players:GetPlayers() do
		if player.Character ~= nil then
			table.insert(filter, player.Character)
		end
	end
	params.FilterDescendantsInstances = filter
	return params
end

local function feetYOf(root: BasePart, humanoid: Humanoid?): number
	local hip = if humanoid ~= nil then humanoid.HipHeight else 2
	return root.Position.Y - hip - root.Size.Y * 0.5
end

local function ignoredFloorPart(part: BasePart): boolean
	local tests = Workspace:FindFirstChild(LobbyLoadTestRules.FolderName)
	if tests ~= nil and part:IsDescendantOf(tests) then
		return true
	end
	local effects = Workspace:FindFirstChild(EFFECT_FOLDER_NAME)
	if effects ~= nil and part:IsDescendantOf(effects) then
		return true
	end
	for _, player in Players:GetPlayers() do
		if player.Character ~= nil and part:IsDescendantOf(player.Character) then
			return true
		end
	end
	return false
end

local function topYAt(part: BasePart, x: number, z: number): number?
	if part.CFrame.UpVector.Y < 0.45 then
		return nil
	end
	local localPoint = part.CFrame:PointToObjectSpace(Vector3.new(x, part.Position.Y, z))
	local half = part.Size * 0.5
	if math.abs(localPoint.X) > half.X + 0.2 or math.abs(localPoint.Z) > half.Z + 0.2 then
		return nil
	end
	local top = part.CFrame:PointToWorldSpace(Vector3.new(localPoint.X, half.Y, localPoint.Z))
	return top.Y
end

local function supportUnder(x: number, z: number, feetY: number): (BasePart?, number?)
	local bestPart: BasePart? = nil
	local bestY = -math.huge
	local bestCollides = false
	local nearest: BasePart? = nil
	local nearestTop = 0
	local nearestGap = math.huge
	for _, descendant in Workspace:GetDescendants() do
		if descendant:IsA("BasePart") and not ignoredFloorPart(descendant) then
			local top = topYAt(descendant, x, z)
			if top ~= nil then
				local gap = math.abs(top - feetY)
				if gap < nearestGap then
					nearestGap = gap
					nearest = descendant
					nearestTop = top
				end
				local inReach = top <= feetY + 2 and top >= feetY - FLOOR_BAND
				if inReach then
					local collides = descendant.CanCollide
					local higher = top > bestY
					local collisionWins = collides and not bestCollides
					if bestPart == nil or collisionWins or (collides == bestCollides and higher) then
						bestPart = descendant
						bestY = top
						bestCollides = collides
					end
				end
			end
		end
	end
	if bestPart ~= nil then
		return bestPart, bestY
	end
	if nearest ~= nil then
		warn(
			`[LobbyLoadTest] 발 높이 {string.format("%.1f", feetY)} 에 올라설 면이 없습니다. 가장 가까운 파트 {nearest:GetFullName()} 윗면Y={string.format("%.1f", nearestTop)} CanCollide={nearest.CanCollide} CanQuery={nearest.CanQuery}`
		)
	else
		warn("[LobbyLoadTest] 플레이어 아래에 위를 향한 파트가 없습니다.")
	end
	return nil, nil
end

local function playerViewpoint(): (Vector3?, number?, BasePart?)
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if root ~= nil and root:IsA("BasePart") then
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			local feetY = feetYOf(root, humanoid)
			local params = placementParams(false)
			local y = root.Position.Y + 12
			for _ = 1, 6 do
				local result = Workspace:Raycast(Vector3.new(root.Position.X, y, root.Position.Z), Vector3.new(0, -80, 0), params)
				if result == nil or result.Position.Y < feetY - FLOOR_BAND then
					break
				end
				local hit = result.Instance
				if result.Position.Y <= feetY + 2 and hit:IsA("BasePart") then
					return root.Position, result.Position.Y, hit
				end
				if result.Position.Y <= feetY + 2 and not hit:IsA("BasePart") then
					return root.Position, result.Position.Y, nil
				end
				y = result.Position.Y - 0.4
			end
			local part, top = supportUnder(root.Position.X, root.Position.Z, feetY)
			if part ~= nil and top ~= nil then
				return root.Position, top, part
			end
			return root.Position, feetY, nil
		end
		local respawn = player.RespawnLocation
		if respawn ~= nil and respawn:IsA("BasePart") then
			return respawn.Position, respawn.Position.Y + respawn.Size.Y * 0.5, respawn
		end
	end
	return nil, nil, nil
end

local function findAnchor(): Vector3?
	local spawn = Workspace:FindFirstChild("SpawnLocation")
	if spawn ~= nil and spawn:IsA("BasePart") then
		return spawn.Position
	end

	local areas = Workspace:FindFirstChild(AREAS_NAME)
	local best: BasePart? = nil
	local bestArea = 0
	for _, descendant in Workspace:GetDescendants() do
		if descendant:IsA("BasePart") and descendant.CanCollide and descendant.CFrame.UpVector.Y >= 0.75 then
			if areas == nil or not descendant:IsDescendantOf(areas) then
				local area = descendant.Size.X * descendant.Size.Z
				if area > bestArea then
					best = descendant
					bestArea = area
				end
			end
		end
	end
	if best ~= nil then
		warn("[LobbyLoadTest] Workspace.SpawnLocation 이 없어 가장 넓은 바닥을 기준으로 배치합니다.")
		return best.Position
	end
	return nil
end

local function nearPlayer(x: number, z: number): boolean
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if root ~= nil and root:IsA("BasePart") then
			local dx = root.Position.X - x
			local dz = root.Position.Z - z
			if dx * dx + dz * dz < PLAYER_CLEARANCE * PLAYER_CLEARANCE then
				return true
			end
		end
	end
	return false
end

local function findFloor(
	x: number,
	z: number,
	anchorY: number,
	params: RaycastParams,
	floorY: number?,
	stood: BasePart?
): Vector3?
	local y = if floorY ~= nil then floorY + 6 else anchorY + 50
	for _ = 1, 4 do
		local result = Workspace:Raycast(Vector3.new(x, y, z), Vector3.new(0, -80, 0), params)
		if result == nil then
			return nil
		end
		local hitY = result.Position.Y
		if floorY ~= nil then
			if hitY < floorY - FLOOR_BAND then
				return nil
			end
		elseif hitY < anchorY - 12 then
			return nil
		end
		local instance = result.Instance
		local sameSurface = stood ~= nil and instance == stood
		local standable = result.Normal.Y >= 0.5
			and (instance:IsA("Terrain") or (instance:IsA("BasePart") and not partForbidden(instance, stood)))
		local onBand = if floorY ~= nil then math.abs(hitY - floorY) <= FLOOR_BAND else hitY <= anchorY + 30
		if (standable or sameSurface) and onBand then
			if sameSurface then
				return result.Position
			end
			local head = Workspace:Raycast(result.Position + Vector3.new(0, 1, 0), Vector3.new(0, 2, 0), params)
			if head == nil then
				return result.Position
			end
			local blocker = head.Instance
			if blocker:IsA("BasePart") and math.max(blocker.Size.X, blocker.Size.Z) <= TRIGGER_SPAN then
				return result.Position
			end
		end
		y = hitY - 0.4
	end
	return nil
end

local function scanGrid(
	token: number,
	anchor: Vector3,
	boxes: { Box },
	excludeAreas: boolean,
	floorY: number?,
	stood: BasePart?
): { GridCell }
	local params = placementParams(excludeAreas)
	local cells = {}
	local half = math.floor(SCAN_RADIUS / GRID_STEP)
	local casts = 0
	for ix = -half, half do
		if not LobbyLoadTestRules.isActive(session, token) then
			return {}
		end
		for iz = -half, half do
			casts += 1
			if casts % 400 == 0 then
				task.wait()
				if not LobbyLoadTestRules.isActive(session, token) then
					return {}
				end
				params = placementParams(excludeAreas)
			end
			local x = anchor.X + ix * GRID_STEP
			local z = anchor.Z + iz * GRID_STEP
			if not LobbyLoadTestRules.isBlocked(x, z, boxes) and not nearPlayer(x, z) then
				local floor = findFloor(x, z, anchor.Y, params, floorY, stood)
				if floor ~= nil then
					table.insert(cells, {
						X = x,
						Z = z,
						Y = floor.Y,
						Ix = ix,
						Iz = iz,
					})
				end
			end
		end
	end
	return cells
end

local function interiorCells(grid: { GridCell }): { Cell }
	local byKey: { [string]: GridCell } = {}
	for _, cell in grid do
		byKey[`{cell.Ix}:{cell.Iz}`] = cell
	end
	local kept = {}
	for _, cell in grid do
		local neighbors = {}
		local east = byKey[`{cell.Ix + 1}:{cell.Iz}`]
		local west = byKey[`{cell.Ix - 1}:{cell.Iz}`]
		local north = byKey[`{cell.Ix}:{cell.Iz + 1}`]
		local south = byKey[`{cell.Ix}:{cell.Iz - 1}`]
		if east ~= nil then
			table.insert(neighbors, east.Y)
		end
		if west ~= nil then
			table.insert(neighbors, west.Y)
		end
		if north ~= nil then
			table.insert(neighbors, north.Y)
		end
		if south ~= nil then
			table.insert(neighbors, south.Y)
		end
		if LobbyLoadTestRules.neighborsSupport(cell.Y, neighbors, CLIFF_DROP) then
			table.insert(kept, {
				X = cell.X,
				Z = cell.Z,
				Y = cell.Y,
			})
		end
	end
	return kept
end

local function cellsOf(grid: { GridCell }): { Cell }
	local cells = {}
	for _, cell in grid do
		table.insert(cells, {
			X = cell.X,
			Z = cell.Z,
			Y = cell.Y,
		})
	end
	return cells
end

local function withinRadius(grid: { GridCell }, origin: Vector3, radius: number): { GridCell }
	local kept = {}
	local radiusSquared = radius * radius
	for _, cell in grid do
		local dx = cell.X - origin.X
		local dz = cell.Z - origin.Z
		if dx * dx + dz * dz <= radiusSquared then
			table.insert(kept, cell)
		end
	end
	return kept
end

local function selectPocket(grid: { GridCell }, origin: Vector3, count: number): { GridCell }
	local best = {}
	for _, radius in VIEW_RADII do
		local pocket = withinRadius(grid, origin, radius)
		if #pocket > #best then
			best = pocket
		end
		if #pocket >= count then
			return pocket
		end
	end
	return best
end

local function cellsOnPart(part: BasePart, origin: Vector3, floorY: number, count: number): { Cell }
	local cf = part.CFrame
	local size = part.Size
	local reach = 48
	local step = if math.max(size.X, size.Z) < 16 then 2 else 4
	local halfX = math.max(size.X * 0.5 - 1, 0)
	local halfZ = math.max(size.Z * 0.5 - 1, 0)
	local cells = {}
	local ix = 0
	while -halfX + ix * step <= halfX and ix <= 80 do
		local iz = 0
		while -halfZ + iz * step <= halfZ and iz <= 80 do
			local world = cf:PointToWorldSpace(Vector3.new(-halfX + ix * step, size.Y * 0.5, -halfZ + iz * step))
			local dx = world.X - origin.X
			local dz = world.Z - origin.Z
			if dx * dx + dz * dz <= reach * reach and not nearPlayer(world.X, world.Z) then
				table.insert(cells, {
					X = world.X,
					Z = world.Z,
					Y = world.Y,
				})
				if #cells >= count * 3 then
					return cells
				end
			end
			iz += 1
		end
		ix += 1
	end
	if #cells == 0 then
		local top = cf:PointToWorldSpace(Vector3.new(0, size.Y * 0.5, 0))
		table.insert(cells, {
			X = top.X + 3,
			Z = top.Z,
			Y = if math.abs(top.Y - floorY) <= FLOOR_BAND then top.Y else floorY,
		})
	end
	return cells
end

local function ringAround(origin: Vector3, floorY: number, count: number): { Cell }
	local cells = {}
	local radius = 6
	while #cells < count and radius <= 56 do
		local steps = math.max(8, math.floor((2 * math.pi * radius) / 4))
		for index = 0, steps - 1 do
			local angle = index / steps * math.pi * 2
			local x = origin.X + math.cos(angle) * radius
			local z = origin.Z + math.sin(angle) * radius
			if not nearPlayer(x, z) then
				table.insert(cells, {
					X = x,
					Z = z,
					Y = floorY,
				})
				if #cells >= count then
					break
				end
			end
		end
		radius += 4
	end
	return cells
end

local function nearestCell(cells: { Cell }, anchor: Vector3): Cell
	local best = cells[1]
	local bestDistance = math.huge
	for _, cell in cells do
		local dx = cell.X - anchor.X
		local dz = cell.Z - anchor.Z
		local gap = dx * dx + dz * dz
		if gap < bestDistance then
			bestDistance = gap
			best = cell
		end
	end
	return best
end

local function optionsAround(home: Cell, cells: { Cell }, radius: number): { Cell }
	local list = {}
	local radiusSquared = radius * radius
	for _, cell in cells do
		local dx = cell.X - home.X
		local dz = cell.Z - home.Z
		local gap = dx * dx + dz * dz
		if gap > 1 and gap <= radiusSquared then
			table.insert(list, cell)
		end
	end
	return list
end

local function animationIdFrom(character: Model, slotName: string): string?
	local animate = character:FindFirstChild("Animate")
	if animate == nil then
		return nil
	end
	local slot = animate:FindFirstChild(slotName)
	if slot == nil then
		return nil
	end
	for _, descendant in slot:GetDescendants() do
		if descendant:IsA("Animation") and descendant.AnimationId ~= "" then
			return descendant.AnimationId
		end
	end
	return nil
end

local function capturePlayerDescription(): HumanoidDescription?
	local player = Players:GetPlayers()[1]
	local character = if player ~= nil then player.Character else nil
	if character == nil then
		return nil
	end
	local idle = animationIdFrom(character, "idle")
	local walk = animationIdFrom(character, "walk")
	if idle ~= nil then
		cachedIdleAnimation = idle
	end
	if walk ~= nil then
		cachedWalkAnimation = walk
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return nil
	end
	local ok, applied = pcall(function()
		return humanoid:GetAppliedDescription()
	end)
	if ok and typeof(applied) == "Instance" and applied:IsA("HumanoidDescription") then
		return applied:Clone()
	end
	return nil
end

local function waitForPlayerDescription(token: number): HumanoidDescription?
	local deadline = os.clock() + APPEARANCE_WAIT
	while os.clock() < deadline and LobbyLoadTestRules.isActive(session, token) do
		local description = capturePlayerDescription()
		if description ~= nil then
			return description
		end
		task.wait(0.2)
	end
	return nil
end

local function loadOutfit(outfitId: number): HumanoidDescription?
	local asyncOk, asyncDescription = pcall(function()
		return (Players :: any):GetHumanoidDescriptionFromOutfitIdAsync(outfitId)
	end)
	if asyncOk and typeof(asyncDescription) == "Instance" and asyncDescription:IsA("HumanoidDescription") then
		return asyncDescription
	end
	local syncOk, syncDescription = pcall(function()
		return Players:GetHumanoidDescriptionFromOutfitId(outfitId)
	end)
	if syncOk and typeof(syncDescription) == "Instance" and syncDescription:IsA("HumanoidDescription") then
		return syncDescription
	end
	warn(`[LobbyLoadTest] 외형 {outfitId} 조회에 실패해 이 외형은 빼고 기본 외형을 사용합니다.`)
	return nil
end

local function withSkin(source: HumanoidDescription, color: Color3): HumanoidDescription
	local copy = source:Clone()
	copy.HeadColor = color
	copy.TorsoColor = color
	copy.LeftArmColor = color
	copy.RightArmColor = color
	copy.LeftLegColor = color
	copy.RightLegColor = color
	return copy
end

local function buildPool(token: number): { HumanoidDescription }
	local pool = {}
	local function add(description: HumanoidDescription?)
		if description == nil then
			return
		end
		if #pool >= 4 then
			description:Destroy()
			return
		end
		table.insert(pool, description)
	end

	add(waitForPlayerDescription(token))
	if not LobbyLoadTestRules.isActive(session, token) then
		return pool
	end
	add(loadOutfit(OUTFIT_ID))
	if not LobbyLoadTestRules.isActive(session, token) then
		return pool
	end
	local base = pool[1]
	if base == nil then
		base = Instance.new("HumanoidDescription")
		add(base)
	end
	for _, color in SKIN_TONES do
		if not LobbyLoadTestRules.isActive(session, token) or base == nil then
			break
		end
		add(withSkin(base, color))
	end
	return pool
end

local function prepareDescription(description: HumanoidDescription): HumanoidDescription
	local copy = description:Clone()
	if copy.HeightScale <= 0 then
		copy.HeightScale = 1
	end
	if copy.WidthScale <= 0 then
		copy.WidthScale = 1
	end
	if copy.DepthScale <= 0 then
		copy.DepthScale = 1
	end
	if copy.HeadScale <= 0 then
		copy.HeadScale = 1
	end
	return copy
end

local function createModel(description: HumanoidDescription): Model?
	local asyncOk, asyncModel = pcall(function()
		return (Players :: any):CreateHumanoidModelFromDescriptionAsync(description, Enum.HumanoidRigType.R15)
	end)
	if asyncOk and typeof(asyncModel) == "Instance" and asyncModel:IsA("Model") then
		return asyncModel
	end
	local syncOk, syncModel = pcall(function()
		return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	end)
	if syncOk and typeof(syncModel) == "Instance" and syncModel:IsA("Model") then
		return syncModel
	end
	return nil
end

local function createRig(description: HumanoidDescription): Model?
	local prepared = prepareDescription(description)
	local model = createModel(prepared)
	prepared:Destroy()
	if model == nil then
		return nil
	end
	if model:FindFirstChildOfClass("Humanoid") == nil or model:FindFirstChild("HumanoidRootPart") == nil then
		model:Destroy()
		return nil
	end
	return model
end

local function stripModel(model: Model)
	local removing = {}
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BaseScript")
			or descendant:IsA("Tool")
			or descendant:IsA("HopperBin")
			or descendant:IsA("Highlight")
			or descendant:IsA("BillboardGui")
			or descendant:IsA("ProximityPrompt")
		then
			table.insert(removing, descendant)
		end
	end
	for _, descendant in removing do
		descendant:Destroy()
	end
end

local function ensureCollisionGroup()
	if collisionReady then
		return
	end
	if not PhysicsService:IsCollisionGroupRegistered(COLLISION_GROUP) then
		PhysicsService:RegisterCollisionGroup(COLLISION_GROUP)
	end
	PhysicsService:CollisionGroupSetCollidable(COLLISION_GROUP, COLLISION_GROUP, false)
	collisionReady = true
end

local function assignCollision(model: Model)
	ensureCollisionGroup()
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.CollisionGroup = COLLISION_GROUP
			descendant.CanTouch = false
		end
	end
end

local function walkSpeedFor(tier: number): number?
	local stats = TowerTierUtil.getPlayerMainTowerStats(tier)
	if stats ~= nil then
		return stats.Speed
	end
	local row = AccountLevelData.getLevel(tier)
	if row == nil then
		warn(`[LobbyLoadTest] TowerTier {tier} 행이 없어 이 캐릭터를 만들지 않습니다.`)
		return nil
	end
	if not warnedIncompleteStats then
		warnedIncompleteStats = true
		warn("[LobbyLoadTest] 타워 전투 스탯을 읽지 못해 TowerTierDataSheet.Speed 로 이동 속도만 맞춥니다.")
	end
	return 16 * row.Speed
end

local function placeAt(model: Model, cell: Cell, yaw: number)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return
	end
	if model.PrimaryPart == nil then
		model.PrimaryPart = root
	end
	local hip = if humanoid ~= nil then humanoid.HipHeight else 2
	local target = CFrame.new(cell.X, cell.Y + hip + root.Size.Y * 0.5 + 0.05, cell.Z) * CFrame.Angles(0, yaw, 0)
	root.Anchored = false
	root.CFrame = target
	model:PivotTo(target)
end

local LIMB_NAMES: { [string]: boolean } = {
	Head = true,
	UpperTorso = true,
	LowerTorso = true,
	LeftUpperArm = true,
	LeftLowerArm = true,
	LeftHand = true,
	RightUpperArm = true,
	RightLowerArm = true,
	RightHand = true,
	LeftUpperLeg = true,
	LeftLowerLeg = true,
	LeftFoot = true,
	RightUpperLeg = true,
	RightLowerLeg = true,
	RightFoot = true,
}

local function ensureBodyVisible(model: Model)
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") and LIMB_NAMES[descendant.Name] == true then
			descendant.Transparency = 0
			if descendant.Size.Magnitude < 0.05 then
				descendant.Size = Vector3.new(1, 1, 1)
			end
		end
	end
end

local function setRootAnchored(model: Model, root: BasePart, anchored: boolean)
	if model.Parent == nil then
		return
	end
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") and descendant ~= root then
			descendant.Anchored = false
			descendant.CanCollide = false
		end
	end
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	root.Anchored = anchored
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil then
		humanoid.PlatformStand = anchored
		humanoid.AutoRotate = not anchored
	end
	if not anchored then
		pcall(function()
			root:SetNetworkOwnershipAuto(false)
			root:SetNetworkOwner(nil)
		end)
	end
end

local function loadTrack(humanoid: Humanoid, animationId: string, priority: Enum.AnimationPriority): (AnimationTrack?, Animation?)
	local animator: Animator
	local existing = humanoid:FindFirstChildOfClass("Animator")
	if existing ~= nil and existing:IsA("Animator") then
		animator = existing
	else
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	local animation = Instance.new("Animation")
	animation.AnimationId = animationId
	local ok, track = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	if not ok or typeof(track) ~= "Instance" or not track:IsA("AnimationTrack") then
		animation:Destroy()
		return nil, nil
	end
	track.Looped = true
	track.Priority = priority
	return track, animation
end

local function playIdle(bot: Bot)
	if bot.WalkTrack ~= nil then
		pcall(function()
			local track = bot.WalkTrack
			if track ~= nil and track.IsPlaying then
				track:Stop(0.15)
			end
		end)
	end
	if bot.IdleTrack ~= nil then
		pcall(function()
			local track = bot.IdleTrack
			if track ~= nil and not track.IsPlaying then
				track:Play(0.15, 1, 1)
			end
		end)
	end
end

local function playWalk(bot: Bot)
	if bot.IdleTrack ~= nil then
		pcall(function()
			local track = bot.IdleTrack
			if track ~= nil and track.IsPlaying then
				track:Stop(0.15)
			end
		end)
	end
	local speed = math.clamp(bot.WalkSpeed / 16, 0.35, 3)
	if bot.WalkTrack ~= nil then
		pcall(function()
			local track = bot.WalkTrack
			if track ~= nil then
				track:AdjustSpeed(speed)
				if not track.IsPlaying then
					track:Play(0.15, 1, speed)
				end
			end
		end)
	end
end

local function segmentClear(origin: Vector3, cell: Cell): boolean
	local delta = Vector3.new(cell.X - origin.X, 0, cell.Z - origin.Z)
	if delta.Magnitude < 0.75 then
		return false
	end
	local params = placementParams(true)
	local result = Workspace:Raycast(origin, delta, params)
	if result == nil then
		return true
	end
	return (result.Position - origin).Magnitude >= delta.Magnitude - 1.25
end

local function restoreHome(bot: Bot)
	placeAt(bot.Model, bot.Home, bot.Yaw)
	setRootAnchored(bot.Model, bot.Root, true)
	bot.PlacedRootY = bot.Root.Position.Y
	playIdle(bot)
end

finishMove = function(bot: Bot, reached: boolean)
	bot.Moving = false
	if bot.Root.Parent == nil then
		return
	end
	setRootAnchored(bot.Model, bot.Root, true)
	playIdle(bot)
	local fell = bot.Root.Position.Y < bot.PlacedRootY - 8
	if not reached or fell then
		bot.Retries += 1
		if bot.Retries <= LobbyLoadTestRules.MoveRetryLimit then
			bot.NextMoveAt = os.clock() + 0.6
			return
		end
		bot.Retries = 0
		restoreHome(bot)
		bot.NextMoveAt = os.clock() + MOVE_DWELL + (bot.Index % 5) * 0.18
		return
	end
	bot.Retries = 0
	bot.PlacedRootY = bot.Root.Position.Y
	bot.NextMoveAt = os.clock() + MOVE_DWELL + (bot.Index % 5) * 0.18
end

beginMove = function(bot: Bot)
	if bot.Model.Parent == nil or bot.Root.Parent == nil then
		return
	end
	if #bot.Options == 0 then
		if not announcedEmptyMove then
			announcedEmptyMove = true
			warn("[LobbyLoadTest] MoveRadius 안의 다른 유효 바닥이 없어 해당 캐릭터는 대기합니다.")
		end
		bot.NextMoveAt = os.clock() + MOVE_DWELL
		return
	end

	for _ = 1, 4 do
		local optionIndex: number
		optionIndex, bot.Rng = LobbyLoadTestRules.nextInt(bot.Rng, 1, #bot.Options)
		local cell = bot.Options[optionIndex]
		if segmentClear(bot.Root.Position, cell) then
			setRootAnchored(bot.Model, bot.Root, false)
			bot.Moving = true
			local dx = cell.X - bot.Root.Position.X
			local dz = cell.Z - bot.Root.Position.Z
			local distance = math.sqrt(dx * dx + dz * dz)
			bot.MoveDeadline = os.clock() + math.max(1.2, distance / math.max(bot.WalkSpeed, 1) + 1.25)
			playWalk(bot)
			bot.Humanoid:MoveTo(Vector3.new(cell.X, bot.Root.Position.Y, cell.Z))
			return
		end
	end

	bot.Retries += 1
	if bot.Retries > LobbyLoadTestRules.MoveRetryLimit then
		bot.Retries = 0
		restoreHome(bot)
		bot.NextMoveAt = os.clock() + MOVE_DWELL
		return
	end
	bot.NextMoveAt = os.clock() + 0.6
end

local function ensureFolder(): Folder?
	local existing = Workspace:FindFirstChild(LobbyLoadTestRules.FolderName)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	if existing ~= nil then
		warn(`[LobbyLoadTest] Workspace.{LobbyLoadTestRules.FolderName} 이 Folder 가 아니라 배치를 중단합니다.`)
		return nil
	end
	local folder = Instance.new("Folder")
	folder.Name = LobbyLoadTestRules.FolderName
	folder.Parent = Workspace
	return folder
end

local function runMovement(token: number)
	while LobbyLoadTestRules.isActive(session, token) do
		local now = os.clock()
		for _, bot in bots do
			if not LobbyLoadTestRules.isActive(session, token) then
				return
			end
			if bot.Model.Parent == nil or bot.Root.Parent == nil then
				continue
			end
			if bot.Moving then
				local fell = bot.Root.Position.Y < bot.PlacedRootY - 8
				if fell or now >= bot.MoveDeadline then
					bot.Moving = false
					if bot.Humanoid.Parent ~= nil then
						bot.Humanoid:MoveTo(bot.Root.Position)
					end
					finishMove(bot, false)
				end
			elseif now >= bot.NextMoveAt then
				beginMove(bot)
			end
		end
		task.wait(SCHEDULER_STEP)
	end
end

local function run(token: number)
	local config = IngameConstants.LobbyLoadTest
	local catalog = {
		TowerTiers = AccountLevelData.getAllLevelIds(),
		AuraPowers = AuraPowerData.getAllIds(),
		AuraTypes = auraTypeList(),
	}
	local rolls = LobbyLoadTestRules.rollAll(
		config.Seed,
		config.Count,
		config.TowerTierMin,
		config.TowerTierMax,
		config.AuraPowerMin,
		config.AuraPowerMax,
		config.AuraType,
		catalog.AuraTypes
	)
	print(
		`[LobbyLoadTest] 시작 count={config.Count} mode={config.PlacementMode} move={config.MovementEnabled} tier={config.TowerTierMin}~{config.TowerTierMax} power={config.AuraPowerMin}~{config.AuraPowerMax} aura={config.AuraType} seed={config.Seed}`
	)
	if config.Count == 0 then
		print("[LobbyLoadTest] Count=0 이므로 가상 캐릭터 없이 기준 상태를 유지합니다.")
		return
	end
	if not LobbyLoadTestRules.isActive(session, token) then
		return
	end

	local pool = buildPool(token)
	if not LobbyLoadTestRules.isActive(session, token) then
		destroyPool(pool)
		return
	end
	activePool = pool
	if #pool == 0 then
		local blank = Instance.new("HumanoidDescription")
		table.insert(pool, blank)
	end
	print(`[LobbyLoadTest] 외형 {#pool}종을 재사용해 {config.Count}명을 만듭니다.`)
	if cachedIdleAnimation == nil or cachedWalkAnimation == nil then
		warnOnceAnimation()
	end

	local viewpoint, floorY, stood = playerViewpoint()
	local anchor = viewpoint or findAnchor()
	if anchor == nil then
		warn("[LobbyLoadTest] 로비 바닥을 찾지 못해 캐릭터를 만들지 않습니다.")
		releasePool(pool)
		return
	end
	local floorText = if floorY ~= nil then string.format("%.1f", floorY) else "없음"
	local stoodText = if stood ~= nil then stood:GetFullName() else "없음"
	print(
		`[LobbyLoadTest] 배치 기준 ({string.format("%.1f", anchor.X)}, {string.format("%.1f", anchor.Y)}, {string.format("%.1f", anchor.Z)}) 바닥Y={floorText} 배치Y={PLACE_Y} 면={stoodText}`
	)
	local boxes = collectBoxes(stood)
	local areas = Workspace:FindFirstChild(AREAS_NAME)
	local stoodInAreas = stood ~= nil and areas ~= nil and stood:IsDescendantOf(areas)
	local function nearbyCount(source: { GridCell }): number
		if viewpoint == nil then
			return #source
		end
		return #withinRadius(source, viewpoint, VIEW_RADII[1])
	end
	local grid = scanGrid(token, anchor, boxes, not stoodInAreas, floorY, stood)
	if nearbyCount(grid) < config.Count and not stoodInAreas and LobbyLoadTestRules.isActive(session, token) then
		warn("[LobbyLoadTest] 플레이어 주변 바닥이 부족해, 발판 금지 영역만 피하고 다시 찾습니다.")
		local wider = scanGrid(token, anchor, boxes, false, floorY, stood)
		if nearbyCount(wider) > nearbyCount(grid) then
			grid = wider
		end
	end
	if viewpoint ~= nil then
		grid = selectPocket(grid, viewpoint, config.Count)
	end
	if not LobbyLoadTestRules.isActive(session, token) then
		releasePool(pool)
		return
	end
	local walkable = interiorCells(grid)
	if #walkable < config.Count then
		local open = cellsOf(grid)
		if #open > #walkable then
			warn("[LobbyLoadTest] 가장자리 바닥을 포함해 플레이어 주변에 배치합니다.")
			walkable = open
		end
	end
	if #walkable < config.Count and stood ~= nil then
		local onPart = cellsOnPart(stood, anchor, if floorY ~= nil then floorY else stood.Position.Y, config.Count)
		if #onPart > #walkable then
			warn(`[LobbyLoadTest] 레이가 바닥을 놓쳐 {stood:GetFullName()} 위에 배치합니다.`)
			walkable = onPart
		end
	end
	if #walkable < config.Count and viewpoint ~= nil and floorY ~= nil then
		local ring = ringAround(viewpoint, floorY, config.Count - #walkable)
		if #ring > 0 then
			warn(`[LobbyLoadTest] 바닥 칸 {#walkable}개라 발 높이에 {#ring}명을 둘러 배치합니다.`)
			for _, cell in ring do
				table.insert(walkable, cell)
			end
		end
	end
	if #walkable == 0 then
		warn("[LobbyLoadTest] 낭떠러지와 금지 영역을 제외하면 설 수 있는 바닥이 없습니다.")
		releasePool(pool)
		return
	end
	for _, cell in walkable do
		cell.Y = PLACE_Y
	end
	local center = nearestCell(walkable, anchor)
	local picked = LobbyLoadTestRules.pickPlacement(walkable, #rolls, config.PlacementMode, center.X, center.Z)
	print(`[LobbyLoadTest] 바닥 후보 {#grid}개, 사용 {#walkable}개, 배치 {#picked}개.`)
	if #picked < #rolls then
		warn(`[LobbyLoadTest] 유효 바닥이 부족해 {#rolls}명 중 {#picked}명만 배치합니다.`)
	end

	local folder = ensureFolder()
	if folder == nil or not LobbyLoadTestRules.isActive(session, token) then
		releasePool(pool)
		return
	end

	local spawned = 0
	for index, cell in picked do
		if not LobbyLoadTestRules.isActive(session, token) then
			return
		end
		local roll = rolls[index]
		local speed = walkSpeedFor(roll.TowerTier)
		if speed == nil then
			continue
		end
		local description = pool[(index - 1) % #pool + 1]
		local model = createRig(description)
		if model == nil then
			local blank = Instance.new("HumanoidDescription")
			model = createRig(blank)
			blank:Destroy()
		end
		if not LobbyLoadTestRules.isActive(session, token) then
			if model ~= nil then
				model:Destroy()
			end
			releasePool(pool)
			return
		end
		if model == nil then
			warn(`[LobbyLoadTest] {roll.Name} 생성에 실패했습니다.`)
			continue
		end

		stripModel(model)
		model.Name = roll.Name
		model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
		model:SetAttribute(LobbyLoadTestRules.AttributeBot, true)
		model:SetAttribute(LobbyLoadTestRules.AttributeIndex, roll.Index)
		model:SetAttribute(LobbyLoadTestRules.AttributeTowerTier, roll.TowerTier)
		model:SetAttribute(LobbyLoadTestRules.AttributeAuraType, roll.AuraType)
		model:SetAttribute(LobbyLoadTestRules.AttributeAuraPower, roll.AuraPower)
		assignCollision(model)

		local humanoid = model:FindFirstChildOfClass("Humanoid")
		local root = model:FindFirstChild("HumanoidRootPart")
		if humanoid == nil or root == nil or not root:IsA("BasePart") then
			model:Destroy()
			warn(`[LobbyLoadTest] {roll.Name} 리그가 불완전합니다.`)
			continue
		end
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
		humanoid.BreakJointsOnDeath = false
		humanoid.AutomaticScalingEnabled = false
		humanoid.JumpHeight = 0
		humanoid.JumpPower = 0
		humanoid.AutoRotate = true
		humanoid.WalkSpeed = speed
		local yaw = (roll.Index - 1) * 2.399963229728653
		if not LobbyLoadTestRules.trySpawn(session, token, roll.Index) then
			model:Destroy()
			releasePool(pool)
			return
		end
		model.Parent = folder
		placeAt(model, cell, yaw)
		setRootAnchored(model, root, true)
		ensureBodyVisible(model)
		CollectionService:AddTag(model, LobbyLoadTestRules.TagName)
		if not LobbyLoadTestRules.isActive(session, token) then
			model:Destroy()
			releasePool(pool)
			return
		end

		local idleTrack, idleAnimation = loadTrack(humanoid, cachedIdleAnimation or FALLBACK_IDLE_ANIMATION, Enum.AnimationPriority.Idle)
		local walkTrack, walkAnimation = loadTrack(humanoid, cachedWalkAnimation or FALLBACK_WALK_ANIMATION, Enum.AnimationPriority.Movement)
		if not LobbyLoadTestRules.isActive(session, token) or model.Parent == nil then
			stopTrack(idleTrack)
			stopTrack(walkTrack)
			if idleAnimation ~= nil then
				idleAnimation:Destroy()
			end
			if walkAnimation ~= nil then
				walkAnimation:Destroy()
			end
			if model.Parent ~= nil then
				model:Destroy()
			end
			releasePool(pool)
			return
		end
		if idleTrack == nil or walkTrack == nil then
			warn(`[LobbyLoadTest] {roll.Name} 애니메이션을 열지 못했습니다.`)
		end

		local bot: Bot = {
			Index = roll.Index,
			Model = model,
			Humanoid = humanoid,
			Root = root,
			WalkSpeed = speed,
			Home = cell,
			Yaw = yaw,
			Options = if config.MovementEnabled then optionsAround(cell, walkable, config.MoveRadius) else {},
			Rng = LobbyLoadTestRules.rngState(config.Seed + roll.Index * 7919),
			IdleTrack = idleTrack,
			WalkTrack = walkTrack,
			IdleAnimation = idleAnimation,
			WalkAnimation = walkAnimation,
			Moving = false,
			MoveDeadline = 0,
			NextMoveAt = os.clock() + (roll.Index - 1) * 0.15,
			Retries = 0,
			PlacedRootY = root.Position.Y,
		}
		table.insert(bots, bot)
		playIdle(bot)
		if config.MovementEnabled then
			local connection = humanoid.MoveToFinished:Connect(function(reached: boolean)
				if not LobbyLoadTestRules.isActive(session, token) or not bot.Moving then
					return
				end
				finishMove(bot, reached)
			end)
			table.insert(connections, connection)
		end
		spawned += 1
		publishDirectory()
		if config.SpawnInterval > 0 then
			task.wait(config.SpawnInterval)
		else
			task.wait()
		end
	end

	releasePool(pool)
	if not LobbyLoadTestRules.isActive(session, token) then
		return
	end
	local first = bots[1]
	local firstText = "없음"
	if first ~= nil and first.Root.Parent ~= nil then
		local position = first.Root.Position
		local dx = position.X - anchor.X
		local dz = position.Z - anchor.Z
		local distance = math.sqrt(dx * dx + dz * dz)
		firstText = string.format("(%.1f, %.1f, %.1f) 기준까지 %.0f studs", position.X, position.Y, position.Z, distance)
	end
	print(`[LobbyLoadTest] {spawned}명을 배치했습니다. 폴더 Workspace.{LobbyLoadTestRules.FolderName} 첫 캐릭터 {firstText}`)
	if config.MovementEnabled and spawned > 0 then
		runMovement(token)
	end
end

function LobbyLoadTestService.clear()
	LobbyLoadTestRules.begin(session)
	wipe()
	print("[LobbyLoadTest] 테스트 캐릭터, 이동, 애니메이션을 정리했습니다. 클라이언트 오오라는 모델이 사라지면 함께 지워집니다.")
end

LobbyLoadTestService.stop = LobbyLoadTestService.clear

function LobbyLoadTestService.start()
	if not allow() then
		return
	end
	local config = IngameConstants.LobbyLoadTest
	local errors = LobbyLoadTestRules.validate(config, {
		TowerTiers = AccountLevelData.getAllLevelIds(),
		AuraPowers = AuraPowerData.getAllIds(),
		AuraTypes = auraTypeList(),
	})
	if #errors > 0 then
		for _, message in errors do
			warn(`[LobbyLoadTest] {message}`)
		end
		warn("[LobbyLoadTest] 설정이 잘못되어 실행하지 않습니다. 이미 있는 테스트 캐릭터는 그대로 둡니다.")
		return
	end

	local replacing = #bots > 0
	local token = LobbyLoadTestRules.begin(session)
	wipe()
	if replacing then
		print("[LobbyLoadTest] 이전 테스트 캐릭터를 지운 뒤 다시 만듭니다.")
	end
	task.spawn(function()
		run(token)
	end)
end

function LobbyLoadTestService.init(place: string)
	placeName = place
	if place ~= "Lobby" then
		return
	end
	if not RunService:IsStudio() then
		if IngameConstants.LobbyLoadTest.Enabled == true then
			warn("[LobbyLoadTest] Enabled=true 이지만 Studio 가 아니므로 실행하지 않습니다.")
		end
		return
	end
	if IngameConstants.LobbyLoadTest.Enabled == true then
		task.defer(LobbyLoadTestService.start)
	end
end

return LobbyLoadTestService
