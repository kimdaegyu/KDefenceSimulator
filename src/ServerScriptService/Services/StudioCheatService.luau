--!strict
--[[
	StudioCheatService (Server, Studio only)
	역할: Studio 테스트 중에만 PlayerData 값을 변경하는 치트 요청을 처리합니다.

	라이브 서버에서는 init() 이 RemoteFunction 을 만들지 않으며, 요청 처리 시점에도
	RunService:IsStudio() 를 다시 검사합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local REMOTE_FOLDER_NAME = "StudioCheatRemotes"
local EXECUTE_REMOTE_NAME = "ExecuteCheat"
local MAX_INTEGER_VALUE = 2_147_483_647

-- E 치트가 적용할 덱입니다. 덱 구성이 확정되면 이 값만 수정하면 됩니다.
local DECK_PRESET: PlayerDataSchema.DeckData = {
	MainTower = 1,
	SubTower = 2,
	UnitSlot1 = 103,
	UnitSlot2 = 104,
	UnitSlot3 = 105,
	UnitSlot4 = 106,
	UnitSlot5 = 107,
	UnitSlot6 = 108,
	UnitSlot7 = 109,
	UnitSlot8 = 110,
}

type CheatResult = {
	Success: boolean,
	Message: string,
}

local StudioCheatService = {}

local isInitialized = false

local function result(success: boolean, message: string): CheatResult
	return {
		Success = success,
		Message = message,
	}
end

local function parseInteger(value: unknown, parameterName: string, minimum: number): (number?, CheatResult?)
	if typeof(value) ~= "string" and typeof(value) ~= "number" then
		return nil, result(false, `{parameterName}에 정수를 입력해 주세요.`)
	end

	local parsed = tonumber(value)
	if parsed == nil or parsed ~= parsed or parsed == math.huge or parsed == -math.huge then
		return nil, result(false, `{parameterName}에 정수를 입력해 주세요.`)
	end

	local integer = math.floor(parsed)
	if integer ~= parsed or integer < minimum or integer > MAX_INTEGER_VALUE then
		return nil, result(false, `{parameterName}은(는) {minimum} 이상 {MAX_INTEGER_VALUE} 이하의 정수여야 합니다.`)
	end

	return integer, nil
end

local function executeCheat(player: Player, cheatId: unknown, parameter1: unknown, parameter2: unknown): CheatResult
	if not RunService:IsStudio() then
		return result(false, "치트는 Roblox Studio에서만 사용할 수 있습니다.")
	end

	if not PlayerDataService.isLoaded(player) then
		return result(false, "PlayerData가 아직 로드되지 않았습니다.")
	end

	if cheatId == "A" then
		local auraPower, parseError = parseInteger(parameter1, "파라미터 1", 0)
		if auraPower == nil then
			return parseError :: CheatResult
		end

		local updated = PlayerDataService.update(player, function(data)
			data.Account.AuraPower = auraPower
		end)
		if updated == nil then
			return result(false, "AuraPower 변경에 실패했습니다.")
		end

		-- AuraService가 전투 계산에 사용하는 런타임 Attribute도 즉시 맞춥니다.
		player:SetAttribute("AuraPower", updated.Account.AuraPower)
		return result(true, `AuraPower를 {auraPower}(으)로 변경했습니다.`)
	elseif cheatId == "B" then
		local gold, parseError = parseInteger(parameter1, "파라미터 1", 0)
		if gold == nil then
			return parseError :: CheatResult
		end

		PlayerDataService.update(player, function(data)
			data.Items.Gold = gold
		end)
		return result(true, `Gold를 {gold}(으)로 변경했습니다.`)
	elseif cheatId == "C" then
		local auraShard, parseError = parseInteger(parameter1, "파라미터 1", 0)
		if auraShard == nil then
			return parseError :: CheatResult
		end

		PlayerDataService.update(player, function(data)
			data.Items.AuraShard = auraShard
		end)
		return result(true, `AuraShard를 {auraShard}(으)로 변경했습니다.`)
	elseif cheatId == "G" then
		local orb, parseError = parseInteger(parameter1, "파라미터 1", 0)
		if orb == nil then
			return parseError :: CheatResult
		end

		PlayerDataService.update(player, function(data)
			data.Items.Orb = orb
		end)
		return result(true, `Orb를 {orb}(으)로 변경했습니다.`)
	elseif cheatId == "D" then
		local unitId, unitIdError = parseInteger(parameter1, "파라미터 1 (Unit ID)", 1)
		if unitId == nil then
			return unitIdError :: CheatResult
		end

		local level, levelError = parseInteger(parameter2, "파라미터 2 (Level)", 1)
		if level == nil then
			return levelError :: CheatResult
		end

		local unitKey = PlayerDataSchema.unitKey(unitId)
		local currentData = PlayerDataService.get(player)
		if currentData == nil or currentData.Units[unitKey] == nil then
			return result(false, `보유 중인 Unit ID {unitId}을(를) 찾지 못했습니다.`)
		end

		PlayerDataService.update(player, function(data)
			local unitRecord = data.Units[unitKey]
			if unitRecord ~= nil then
				unitRecord.Level = level
			end
		end)
		return result(true, `Unit ID {unitId}의 Level을 {level}(으)로 변경했습니다.`)
	elseif cheatId == "E" then
		PlayerDataService.update(player, function(data)
			data.Deck = table.clone(DECK_PRESET)
		end)
		return result(true, "Deck을 103, 104, 105, 106, 107, 108, 109, 110으로 적용했습니다.")
	elseif cheatId == "F" then
		local ProjectileTestService = require(Services:WaitForChild("ProjectileTestService"))
		local results = ProjectileTestService.runAll()
		local passed = 0
		for _, entry in results do
			if entry.Passed then
				passed += 1
			end
		end
		return result(true, `Projectile 테스트 {passed}/{#results} 통과. Output 로그를 확인하세요.`)
	end

	return result(false, "알 수 없는 치트 요청입니다.")
end

local function ensureExecuteRemote(): RemoteFunction
	local existingFolder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	local folder: Folder
	if existingFolder ~= nil and existingFolder:IsA("Folder") then
		folder = existingFolder
	else
		folder = Instance.new("Folder")
		folder.Name = REMOTE_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end

	local existingRemote = folder:FindFirstChild(EXECUTE_REMOTE_NAME)
	if existingRemote ~= nil and existingRemote:IsA("RemoteFunction") then
		return existingRemote
	end

	local remote = Instance.new("RemoteFunction")
	remote.Name = EXECUTE_REMOTE_NAME
	remote.Parent = folder
	return remote
end

function StudioCheatService.init()
	if isInitialized or not RunService:IsStudio() then
		return
	end

	isInitialized = true
	ensureExecuteRemote().OnServerInvoke = executeCheat
end

return StudioCheatService
