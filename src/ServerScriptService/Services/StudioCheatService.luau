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
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local Orb = require(Shared:WaitForChild("Orb"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local Enums = require(Shared:WaitForChild("Enums"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local UnitData = require(Data:WaitForChild("UnitData"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local REMOTE_FOLDER_NAME = "StudioCheatRemotes"
local EXECUTE_REMOTE_NAME = "ExecuteCheat"
local MAX_INTEGER_VALUE = 2_147_483_647
local DECK_SLOT_COUNT = DeckDataUtil.SLOT_COUNT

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

local function parseUserId(value: unknown): (string?, CheatResult?)
	if typeof(value) ~= "string" then
		return nil, result(false, "파라미터 1 (UserId)에 UserId를 입력해 주세요.")
	end

	local userId = string.match(value, "^%s*(%d+)%s*$")
	if userId == nil or string.match(userId, "^[1-9]%d*$") == nil or #userId > 50 then
		return nil, result(false, "파라미터 1 (UserId)은(는) 1 이상의 숫자여야 합니다.")
	end

	return userId, nil
end

local function parseDeckUnitIds(value: unknown): ({ number }?, CheatResult?)
	if typeof(value) ~= "string" then
		return nil, result(false, "파라미터 1에 유닛 번호를 ';'로 구분해 입력해 주세요.")
	end

	local unitIds: { number } = {}
	local seenUnitIds: { [number]: boolean } = {}

	for token in string.gmatch(value, "[^;]+") do
		local trimmed = string.match(token, "^%s*(.-)%s*$")
		if trimmed == nil or trimmed == "" then
			continue
		end

		local unitId, parseError = parseInteger(trimmed, "유닛 번호", 1)
		if unitId == nil then
			return nil, parseError
		end

		local stats = UnitData.getUnit(unitId)
		if stats == nil then
			return nil, result(false, `UnitDataSheet에 Unit ID {unitId}이(가) 없습니다.`)
		end

		if stats.MoveType == Enums.MoveType.Base then
			return nil, result(false, `Unit ID {unitId}은(는) 타워라 덱 유닛 슬롯에 넣을 수 없습니다.`)
		end

		if seenUnitIds[unitId] == true then
			return nil, result(false, `Unit ID {unitId}이(가) 중복되었습니다.`)
		end

		seenUnitIds[unitId] = true
		table.insert(unitIds, unitId)
	end

	if #unitIds == 0 then
		return nil, result(false, "파라미터 1에 유닛 번호를 ';'로 구분해 입력해 주세요.")
	end

	if #unitIds > DECK_SLOT_COUNT then
		return nil, result(false, `덱 유닛 슬롯은 {DECK_SLOT_COUNT}개입니다.`)
	end

	return unitIds, nil
end

local function resetToFirstJoin(data: PlayerDataSchema.PlayerData)
	local fresh = PlayerDataSchema.createDefault()
	local draft = data :: { [string]: any }
	local source = fresh :: { [string]: any }
	local staleKeys: { string } = {}
	for key in draft do
		if source[key] == nil then
			table.insert(staleKeys, key)
		end
	end
	for key, value in source do
		draft[key] = value
	end
	for _, key in staleKeys do
		draft[key] = nil
	end

	PlayerDataSchema.grantStarterContent(data)
	Orb.grantDefaultFreeOrb(data)
	PlayerDataSchema.applyDefaultAuraIfUnset(data)

	local now = math.floor(TimeUtil.getCurrentUnixTime())
	data.Account.FirstJoinDate = now
	data.Account.LastLoginDate = now
	DailyReward.resetIfNeeded(data)
	Orb.reconcileChargeOnLoad(data, now)
end

local function formatUnitIdList(unitIds: { number }): string
	local labels: { string } = {}
	for _, unitId in unitIds do
		table.insert(labels, tostring(unitId))
	end

	return table.concat(labels, ", ")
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
		local unitIds, parseError = parseDeckUnitIds(parameter1)
		if unitIds == nil then
			return parseError :: CheatResult
		end

		local grantedCount = 0
		local updated = PlayerDataService.update(player, function(data)
			for slotIndex = 1, DECK_SLOT_COUNT do
				local unitId = unitIds[slotIndex] or 0
				DeckDataUtil.setSlotUnitId(data.Deck, slotIndex, unitId)
				if unitId <= 0 then
					continue
				end

				local unitKey = PlayerDataSchema.unitKey(unitId)
				if data.Units[unitKey] ~= nil then
					continue
				end

				data.Units[unitKey] = {
					Level = UnitData.getStartLevel(unitId),
					TotalFragments = 0,
					RemainingFragments = 0,
				}
				grantedCount += 1
			end
		end)
		if updated == nil then
			return result(false, "Deck 적용에 실패했습니다.")
		end

		local deckMessage = `Deck을 {formatUnitIdList(unitIds)}(으)로 적용했습니다.`
		if grantedCount > 0 then
			return result(true, `{deckMessage} 미보유 유닛 {grantedCount}종을 등급 시작 레벨로 지급했습니다.`)
		end

		return result(true, deckMessage)
	elseif cheatId == "H" then
		local grantedCount = 0
		local updated = PlayerDataService.update(player, function(data)
			for _, unitId in UnitData.getAllUnitIds() do
				local stats = UnitData.getUnit(unitId)
				if stats == nil or stats.MoveType == Enums.MoveType.Base then
					continue
				end

				local unitKey = PlayerDataSchema.unitKey(unitId)
				if data.Units[unitKey] ~= nil then
					continue
				end

				data.Units[unitKey] = {
					Level = UnitData.getStartLevel(unitId),
					TotalFragments = 0,
					RemainingFragments = 0,
				}
				DeckRules.tryAutoEquip(data, unitId)
				grantedCount += 1
			end
		end)
		if updated == nil then
			return result(false, "미보유 유닛 지급에 실패했습니다.")
		end

		if grantedCount == 0 then
			return result(true, "지급할 미보유 유닛이 없습니다.")
		end

		return result(true, `미보유 유닛 {grantedCount}종을 등급 시작 레벨로 지급했습니다.`)
	elseif cheatId == "I" then
		local normalCount, normalError = parseInteger(parameter1, "파라미터 1 (일반 가차권)", 0)
		if normalCount == nil then
			return normalError :: CheatResult
		end

		local specialCount, specialError = parseInteger(parameter2, "파라미터 2 (고급 가차권)", 0)
		if specialCount == nil then
			return specialError :: CheatResult
		end

		local updated = PlayerDataService.update(player, function(data)
			data.Items.NormalSummonTicket = normalCount
			data.Items.SpecialSummonTicket = specialCount
		end)
		if updated == nil then
			return result(false, "가차권 수량 변경에 실패했습니다.")
		end

		return result(true, `일반 가차권(18)을 {normalCount}장, 고급 가차권(19)을 {specialCount}장으로 변경했습니다.`)
	elseif cheatId == "K" then
		local defaultUnitIds: { number } = {}
		for _, unitId in UnitData.getAllUnitIds() do
			local stats = UnitData.getUnit(unitId)
			if stats == nil or stats.MoveType == Enums.MoveType.Base then
				continue
			end
			if stats.UnitAcquisitionType ~= Enums.UnitAcquisitionType.Default then
				continue
			end

			table.insert(defaultUnitIds, unitId)
		end

		local removedCount = 0
		local updated = PlayerDataService.update(player, function(data)
			for _, unitId in UnitData.getAllUnitIds() do
				local stats = UnitData.getUnit(unitId)
				if stats == nil or stats.UnitAcquisitionType == Enums.UnitAcquisitionType.Default then
					continue
				end

				local unitKey = PlayerDataSchema.unitKey(unitId)
				if data.Units[unitKey] == nil then
					continue
				end

				data.Units[unitKey] = nil
				removedCount += 1
			end

			for slotIndex = 1, DECK_SLOT_COUNT do
				local unitId = defaultUnitIds[slotIndex] or 0
				DeckDataUtil.setSlotUnitId(data.Deck, slotIndex, unitId)
				if unitId <= 0 then
					continue
				end

				local unitKey = PlayerDataSchema.unitKey(unitId)
				if data.Units[unitKey] ~= nil then
					continue
				end

				data.Units[unitKey] = {
					Level = UnitData.getStartLevel(unitId),
					TotalFragments = 0,
					RemainingFragments = 0,
				}
			end
		end)
		if updated == nil then
			return result(false, "미보유 변경에 실패했습니다.")
		end

		local deckUnitIds: { number } = {}
		for slotIndex = 1, math.min(#defaultUnitIds, DECK_SLOT_COUNT) do
			table.insert(deckUnitIds, defaultUnitIds[slotIndex])
		end

		local deckMessage = `Deck을 {formatUnitIdList(deckUnitIds)}(으)로 적용했습니다.`
		if #defaultUnitIds > DECK_SLOT_COUNT then
			deckMessage ..= ` 덱 슬롯은 {DECK_SLOT_COUNT}개라 이후 Default 유닛은 넣지 못했습니다.`
		end

		return result(true, `Default가 아닌 유닛 {removedCount}종을 미보유로 변경했습니다. {deckMessage}`)
	elseif cheatId == "L" then
		local passXp, parseError = parseInteger(parameter1, "파라미터 1 (Pass XP)", 0)
		if passXp == nil then
			return parseError :: CheatResult
		end

		local passId = PassProgress.getActivePassId(TimeUtil.getCurrentUnixTime())
		if passId == nil then
			return result(false, "진행 중인 패스가 없습니다.")
		end

		local updated = PlayerDataService.update(player, function(data)
			PassProgress.ensureRecord(data, passId :: number).XP = passXp :: number
		end)
		if updated == nil then
			return result(false, "패스 경험치 변경에 실패했습니다.")
		end

		return result(true, `패스 {passId}의 경험치를 {passXp}(으)로 변경했습니다.`)
	elseif cheatId == "M" then
		local resetCount = 0
		local updated = PlayerDataService.update(player, function(data)
			for _, record in data.Pass.Records do
				record.ClaimedFree = {}
				record.ClaimedPaid = {}
				record.ClaimedRepeat = 0
				record.ClaimedRepeatPaid = 0
				resetCount += 1
			end
		end)
		if updated == nil then
			return result(false, "패스 수령 보상 리셋에 실패했습니다.")
		end

		if resetCount == 0 then
			return result(true, "리셋할 패스 수령 기록이 없습니다.")
		end

		return result(true, `패스 {resetCount}개의 수령 보상을 리셋했습니다.`)
	elseif cheatId == "N" then
		local userId, parseError = parseUserId(parameter1)
		if userId == nil then
			return parseError :: CheatResult
		end

		local updated, updateMode = PlayerDataService.updateByUserId(userId, resetToFirstJoin)
		if updated == nil then
			if updateMode == "Opening" then
				return result(false, `UserId {userId} 의 데이터를 아직 여는 중입니다.`)
			end
			return result(false, `UserId {userId} 초기화 실패: {updateMode}`)
		end

		local target = PlayerDataService.findPlayerByUserId(userId)
		if target ~= nil and updateMode == "Session" then
			target:SetAttribute("AuraPower", updated.Account.AuraPower)
			target:SetAttribute("AuraType", updated.Account.AuraType)
			target:SetAttribute("StageClearRewardGold", 0)
			target:SetAttribute("StageClearPassXP", 0)
			target:SetAttribute("StageClearRewardOrb", 0)
			target:SetAttribute("StageClearOrbShortage", 0)
			target:SetAttribute("StageClearDailyRewardId", 0)
			target:SetAttribute("StageClearFirstRewardIds", "")
			target:SetAttribute("StageClearAreaRewardIds", "")
			target:SetAttribute("StageClearLobbyOnly", false)
		end

		if updateMode == "Stored" then
			return result(true, `UserId {userId} 저장 데이터를 최초 접속 상태로 초기화했습니다.`)
		end

		return result(true, `UserId {userId} 계정을 최초 접속 상태로 초기화했습니다.`)
	elseif cheatId == "O" then
		local level, parseError = parseInteger(parameter1, "파라미터 1 (Level)", 1)
		if level == nil then
			return parseError :: CheatResult
		end

		local updatedCount = 0
		local updated = PlayerDataService.update(player, function(data)
			for _, unitRecord in data.Units do
				unitRecord.Level = level :: number
				updatedCount += 1
			end
		end)
		if updated == nil then
			return result(false, "보유 유닛 레벨 변경에 실패했습니다.")
		end

		if updatedCount == 0 then
			return result(true, "레벨을 바꿀 보유 유닛이 없습니다.")
		end

		return result(true, `보유 유닛 {updatedCount}종의 Level을 {level}(으)로 변경했습니다.`)
	elseif cheatId == "P" then
		local UNIT_ID_MIN = 101
		local UNIT_ID_MAX = 140
		local appliedCount = 0
		local missingCount = 0
		local updated = PlayerDataService.update(player, function(data)
			for unitId = UNIT_ID_MIN, UNIT_ID_MAX do
				if UnitData.getUnit(unitId) == nil then
					missingCount += 1
					continue
				end

				local startLevel = UnitData.getStartLevel(unitId)
				local unitKey = PlayerDataSchema.unitKey(unitId)
				local record = data.Units[unitKey]
				if record == nil then
					data.Units[unitKey] = {
						Level = startLevel,
						TotalFragments = 0,
						RemainingFragments = 0,
					}
				else
					record.Level = startLevel
				end
				appliedCount += 1
			end
		end)
		if updated == nil then
			return result(false, "Unit 101~140 지급에 실패했습니다.")
		end

		if appliedCount == 0 then
			return result(false, "UnitDataSheet에 Unit 101~140이 없습니다.")
		end

		local message = `Unit 101~140 {appliedCount}종을 등급 획득 레벨로 지급하고 설정했습니다.`
		if missingCount > 0 then
			message ..= ` 시트에 없는 Id {missingCount}개는 건너뛰었습니다.`
		end
		return result(true, message)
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
