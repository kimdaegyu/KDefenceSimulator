--!strict
--[[
	StageUnitSpawnService
	Red 고정 소환 지점의 묶음 소환과 롤백.
	비용 환불은 호출자가 한 번만 처리하고, 이 모듈은 모델·등록만 되돌립니다.
]]

export type Vec3 = { X: number, Y: number, Z: number }

export type SpawnedRecord = {
	Id: number,
	Model: any,
	Registered: boolean,
	Stamp: number,
}

export type SpawnHooks = {
	isTokenCurrent: () -> boolean,
	sameInstance: (record: SpawnedRecord) -> boolean,
	getSummonOrigin: () -> Vec3?,
	getMarchGoal: () -> Vec3?,
	getPositions: (unitId: number, origin: Vec3) -> { Vec3 },
	allocateId: () -> number,
	createModel: (unitId: number, instanceId: number) -> any,
	destroyModel: (model: any) -> (),
	placeModel: (model: any, position: Vec3, yaw: number, moveType: string) -> Vec3?,
	registerUnit: (unitId: number, instanceId: number, model: any, position: Vec3, moveType: string, maxHealth: number, level: number, teamType: string) -> boolean,
	removeUnit: (instanceId: number) -> (),
	setMarchGoal: (instanceId: number, goal: Vec3) -> boolean,
	onAfterRegister: ((index: number, record: SpawnedRecord) -> ())?,
}

export type SpawnRequest = {
	UnitId: number,
	SummonCount: number,
	MoveType: string,
	MaxHealth: number,
	Level: number,
	TeamType: string,
	Yaw: number,
	Stamp: number,
	Hooks: SpawnHooks,
}

export type SpawnResult = {
	Ok: boolean,
	SpawnedIds: { number },
	Failure: string?,
}

local StageUnitSpawnService = {}

local spawnBusy = false

local function rollback(hooks: SpawnHooks, created: { SpawnedRecord })
	for index = #created, 1, -1 do
		local record = created[index]
		if hooks.sameInstance(record) then
			if record.Registered then
				pcall(hooks.removeUnit, record.Id)
			end
			if record.Model ~= nil then
				pcall(hooks.destroyModel, record.Model)
			end
		end
	end
end

-- One call registers every body it is asked for immediately.
-- The match reveals Red bodies one at a time, so SmartSummon passes a count of 1 and keeps the minimum interval.
function StageUnitSpawnService.spawnBundle(request: SpawnRequest): SpawnResult
	if spawnBusy then
		return { Ok = false, SpawnedIds = {}, Failure = "locked" }
	end
	spawnBusy = true
	local hooks = request.Hooks
	local created: { SpawnedRecord } = {}

	local function finish(ok: boolean, failure: string?): SpawnResult
		if not ok then
			rollback(hooks, created)
		end
		spawnBusy = false
		local ids: { number } = {}
		if ok then
			for _, record in created do
				table.insert(ids, record.Id)
			end
		end
		return { Ok = ok, SpawnedIds = ids, Failure = failure }
	end

	local ok, err = pcall(function()
		if not hooks.isTokenCurrent() then
			error("token")
		end
		local origin = hooks.getSummonOrigin()
		if origin == nil then
			error("position")
		end
		local positions = hooks.getPositions(request.UnitId, origin)
		if #positions < request.SummonCount then
			error("positions")
		end

		for index = 1, request.SummonCount do
			if not hooks.isTokenCurrent() then
				error("token")
			end
			local instanceId = hooks.allocateId()
			local model = hooks.createModel(request.UnitId, instanceId)
			local record: SpawnedRecord = { Id = instanceId, Model = model, Registered = false, Stamp = request.Stamp }
			table.insert(created, record)
			if model == nil then
				error("model")
			end
			local placed = hooks.placeModel(model, positions[index], request.Yaw, request.MoveType)
			if placed == nil then
				error("place")
			end
			local registered = hooks.registerUnit(
				request.UnitId,
				instanceId,
				model,
				placed,
				request.MoveType,
				request.MaxHealth,
				request.Level,
				request.TeamType
			)
			if not registered then
				error("register")
			end
			record.Registered = true
			if hooks.onAfterRegister ~= nil then
				hooks.onAfterRegister(index, record)
			end
			if not hooks.isTokenCurrent() then
				error("token")
			end
		end

		local goal = hooks.getMarchGoal()
		if goal == nil then
			error("goal")
		end
		for _, record in created do
			if not hooks.isTokenCurrent() then
				error("token")
			end
			if not hooks.setMarchGoal(record.Id, goal) then
				error("march")
			end
		end
	end)

	if not ok then
		local message = tostring(err)
		local failure = "exception"
		for _, name in { "token", "position", "positions", "model", "place", "register", "goal", "march" } do
			if string.find(message, name, 1, true) ~= nil then
				failure = name
				break
			end
		end
		return finish(false, failure)
	end
	return finish(true, nil)
end

function StageUnitSpawnService.spawnRedOrder(request: {
	UnitId: number,
	SummonCount: number,
	MoveType: string,
	MaxHealth: number,
	Level: number,
	TeamType: string,
	Yaw: number,
	Stamp: number,
	IsTokenCurrent: () -> boolean,
}): SpawnResult
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local ServerScriptService = game:GetService("ServerScriptService")
	local Shared = ReplicatedStorage:WaitForChild("Shared")
	local Util = Shared:WaitForChild("Util")
	local Enums = require(Shared:WaitForChild("Enums"))
	local PlacementGeometryUtil = require(Util:WaitForChild("PlacementGeometryUtil"))
	local MapLayoutUtil = require(Util:WaitForChild("MapLayoutUtil"))
	local Managers = ServerScriptService:WaitForChild("Managers")
	local Services = ServerScriptService:WaitForChild("Services")
	local UnitManager = require(Managers:WaitForChild("UnitManager"))
	local UnitModelService = require(Services:WaitForChild("UnitModelService"))
	local MovementService = require(Services:WaitForChild("MovementService"))

	local teamType = request.TeamType
	local opposing = if teamType == Enums.TeamType.Red then Enums.TeamType.Blue else Enums.TeamType.Red
	local hooks: SpawnHooks = {
		isTokenCurrent = request.IsTokenCurrent,
		sameInstance = function(record: SpawnedRecord): boolean
			local unit = UnitManager.getUnit(record.Id)
			if record.Registered then
				return unit ~= nil and unit.Model == record.Model
			end
			return record.Model ~= nil
		end,
		getSummonOrigin = function(): Vec3?
			local part = MapLayoutUtil.getTeamSummonPositionPart(1, teamType)
			if part == nil then
				return nil
			end
			return { X = part.Position.X, Y = part.Position.Y, Z = part.Position.Z }
		end,
		getMarchGoal = function(): Vec3?
			local goal = MapLayoutUtil.getTowerPosition(1, opposing)
			if goal == nil then
				return nil
			end
			return { X = goal.X, Y = goal.Y, Z = goal.Z }
		end,
		getPositions = function(unitId: number, origin: Vec3): { Vec3 }
			local center = Vector3.new(origin.X, origin.Y, origin.Z)
			local desired = PlacementGeometryUtil.getSummonPositions(unitId, center)
			local bodyRadius = PlacementGeometryUtil.getBodyRadius(unitId)
			local moveType = request.MoveType :: Enums.MoveType
			local layer = MovementService.getOccupancyLayer(moveType)
			local circles: { PlacementGeometryUtil.SummonCircle } = {}
			for _, alive in UnitManager.AliveUnits do
				if alive.Model == nil or alive.Model.Parent == nil then
					continue
				end
				if MovementService.getOccupancyLayer(alive.MoveType) ~= layer then
					continue
				end
				local occupiedRadius = if alive.CollisionRadius > 0
					then alive.CollisionRadius
					else PlacementGeometryUtil.getBodyRadius(alive.UnitType)
				table.insert(circles, {
					X = alive.Position.X,
					Z = alive.Position.Z,
					Radius = occupiedRadius,
				})
			end

			local plain: { Vec3 } = {}
			for index = 1, math.max(1, request.SummonCount) do
				local spot = desired[index] or center
				local x = PlacementGeometryUtil.chooseSummonX(spot.X, spot.Z, bodyRadius, circles, function(candidateX: number): boolean
					if moveType == Enums.MoveType.Fly then
						return true
					end
					return MovementService.isWalkablePosition(Vector3.new(candidateX, spot.Y, spot.Z))
				end)
				table.insert(plain, { X = x, Y = spot.Y, Z = spot.Z })
				table.insert(circles, {
					X = x,
					Z = spot.Z,
					Radius = bodyRadius,
				})
			end
			return plain
		end,
		allocateId = function(): number
			return UnitManager.allocateInstanceId()
		end,
		createModel = function(unitId: number, instanceId: number): any
			local model = UnitModelService.createUnitModel(unitId, instanceId)
			if model ~= nil then
				model:SetAttribute("SmartSummonStamp", request.Stamp)
			end
			return model
		end,
		destroyModel = function(model: any)
			UnitModelService.destroyUnitModel(model)
		end,
		placeModel = function(model: any, position: Vec3, yaw: number, moveType: string): Vec3?
			UnitModelService.publishAndPlaceUnit(model, position.X, position.Z, yaw, moveType)
			local pivot = model:GetPivot().Position
			return { X = pivot.X, Y = pivot.Y, Z = pivot.Z }
		end,
		registerUnit = function(unitId: number, instanceId: number, model: any, position: Vec3, moveType: string, maxHealth: number, level: number, team: string): boolean
			if not request.IsTokenCurrent() then
				return false
			end
			local spawned = UnitManager.SpawnUnit({
				InstanceId = instanceId,
				UnitType = unitId,
				Position = Vector3.new(position.X, position.Y, position.Z),
				MaxHealth = maxHealth,
				MoveType = moveType :: any,
				TeamType = team :: any,
				Level = level,
				Model = model,
			})
			return spawned ~= nil
		end,
		removeUnit = function(instanceId: number)
			UnitManager.RemoveUnit(instanceId)
		end,
		setMarchGoal = function(instanceId: number, goal: Vec3): boolean
			MovementService.setUnitMarchGoal(instanceId, Vector3.new(goal.X, goal.Y, goal.Z))
			return true
		end,
	}

	local result = StageUnitSpawnService.spawnBundle({
		UnitId = request.UnitId,
		SummonCount = request.SummonCount,
		MoveType = request.MoveType,
		MaxHealth = request.MaxHealth,
		Level = request.Level,
		TeamType = request.TeamType,
		Yaw = request.Yaw,
		Stamp = request.Stamp,
		Hooks = hooks,
	})
	if result.Ok then
		local notices = {}
		for _, instanceId in result.SpawnedIds do
			local unit = UnitManager.getUnit(instanceId)
			if unit ~= nil then
				table.insert(notices, {
					Id = unit.Id,
					UnitId = unit.UnitType,
					Position = unit.Position,
					ElementType = unit.ElementType,
				})
			end
		end
		local SummonVFXService = require(Services:WaitForChild("SummonVFXService"))
		pcall(function()
			SummonVFXService.notify(notices)
		end)
	end
	return result
end

return StageUnitSpawnService
