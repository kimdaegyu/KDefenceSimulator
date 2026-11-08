--!strict
--[[
	AnalyticsEventService (Server)
	역할: 확정된 성장·전투 상태를 AnalyticsService:LogCustomEvent 로 보냅니다.
	      프로필 갱신 콜백 안에서는 호출하지 않습니다. 전송 실패는 강화·보상·전투 종료를 되돌리지 않습니다.

	일일 TotalData:
	  로비에서 데이터 로드, 일일 갱신, 대기 운영 작업 적용이 끝난 뒤 호출합니다.
	  테스트 프로필은 날짜를 쓰지 않고 보내지 않습니다.
	  정상 흐름은 UTC 날짜를 프로필에 저장한 뒤에 전송합니다.
	  날짜 저장이 실패하면 보내지 않으며, 다음 로비 접속이 다시 시도할 수 있습니다.
	  날짜 저장 후 전송이 실패하거나 그 전에 서버가 꺼지면 그날 이벤트는 빠질 수 있습니다.
	  날짜를 되돌리지 않으므로, 전송은 성공했는데 실패로 보인 경우를 다시 보내지 않습니다.
	  저장과 전송은 하나의 원자 작업이 아니며 정확히 한 번 전달을 보장하지 않습니다.
	  접속을 유지한 채 UTC 자정이 지나도 타이머로 다시 보내지 않습니다.

	Studio 는 AnalyticsService 를 호출하지 않고 같은 payload 를 출력만 합니다.
	테스트는 setSender 로 이 출력을 대신합니다. 재시도 대기열과 이벤트 DataStore 는 두지 않습니다.
]]

local AnalyticsService = game:GetService("AnalyticsService")
local RunService = game:GetService("RunService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local AnalyticsEventRules = require(Shared:WaitForChild("AnalyticsEventRules"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

type Payload = AnalyticsEventRules.Payload
type StageShot = AnalyticsEventRules.StageShot
type PlayerData = PlayerDataSchema.PlayerData

local AnalyticsEventService = {}

local sender: ((Player, Payload) -> ())? = nil
local progressSteps: { AnalyticsEventRules.ProgressStep }? = nil
local stageShots: { [number]: StageShot } = {}

function AnalyticsEventService.setSender(nextSender: ((Player, Payload) -> ())?)
	sender = nextSender
end

local function warnSkip(eventName: string, player: Player?, reason: string)
	local name = if player ~= nil then player.Name else "-"
	warn(`[Analytics] {eventName}를 생략합니다. 이유={reason} 대상={name}`)
end

local function transmit(player: Player, body: Payload)
	local accepted, reason = AnalyticsEventRules.validate(body)
	if not accepted then
		warnSkip(tostring(body.Name), player, reason or "Invalid")
		return
	end
	local function deliver(target: Payload)
		if sender ~= nil then
			sender(player, target)
			return
		end
		if RunService:IsStudio() then
			print(`[Analytics] dry-run {target.Name} value={target.Value} field1={target.Field1} field2={target.Field2} field3={target.Field3}`)
			return
		end
		AnalyticsService:LogCustomEvent(player, target.Name, target.Value, {
			[Enum.AnalyticsCustomFieldKeys.CustomField01.Name] = target.Field1,
			[Enum.AnalyticsCustomFieldKeys.CustomField02.Name] = target.Field2,
			[Enum.AnalyticsCustomFieldKeys.CustomField03.Name] = target.Field3,
		})
	end
	if not AnalyticsEventRules.emit(deliver, body) then
		warn(`[Analytics] {body.Name} 전송에 실패했습니다. 게임 처리는 유지합니다.`)
	end
end

local function normalSteps(): { AnalyticsEventRules.ProgressStep }
	if progressSteps == nil then
		local steps = {}
		for _, areaId in AreaProgress.getNormalAreaIds() do
			local maxStage = AreaStageData.getMaxStage(areaId)
			for stage = 1, maxStage do
				table.insert(steps, { AreaId = areaId, Stage = stage })
			end
		end
		progressSteps = steps
	end
	return progressSteps
end

local function deckAverage(data: PlayerData, unitIds: { number }): (number?, string?)
	local members = {}
	for _, unitId in unitIds do
		local stats = UnitData.getUnit(unitId)
		if stats == nil then
			return nil, "MissingUnit"
		end
		if stats.MoveType == Enums.MoveType.Base then
			continue
		end
		local record = data.Units[PlayerDataSchema.unitKey(unitId)]
		if record == nil or stats.ReqEnergy == nil then
			return nil, "MissingData"
		end
		table.insert(members, {
			Level = record.Level,
			Energy = stats.ReqEnergy,
		})
	end
	return AnalyticsEventRules.weightedAverage(members)
end

local function normalDeckUnitIds(data: PlayerData): { number }
	local ids = {}
	local deck = data.Deck
	local slots = {
		deck.UnitSlot1,
		deck.UnitSlot2,
		deck.UnitSlot3,
		deck.UnitSlot4,
		deck.UnitSlot5,
		deck.UnitSlot6,
		deck.UnitSlot7,
		deck.UnitSlot8,
	}
	local seen: { [number]: boolean } = {}
	for _, unitId in slots do
		if typeof(unitId) == "number" and unitId > 0 and seen[unitId] ~= true then
			seen[unitId] = true
			table.insert(ids, unitId)
		end
	end
	return ids
end

function AnalyticsEventService.onLobbyReady(player: Player)
	if not AnalyticsEventRules.allowGrowth(PlayerDataService.isTestProfile(player)) then
		return
	end
	local data = PlayerDataService.get(player)
	if data == nil then
		return
	end
	local today = TimeUtil.getUtcDateStamp()
	if not AnalyticsEventRules.claimDaily(data.Account.AnalyticsTotalDate, today) then
		return
	end
	local progress = AnalyticsEventRules.highestProgress(normalSteps(), function(areaId: number, stage: number): boolean
		return PlayerDataSchema.IsStageCleared(data, PlayerDataSchema.areaKey(areaId), stage)
	end)
	local body, reason = AnalyticsEventRules.totalPayload(
		TowerTierUtil.getTowerTier(data),
		progress,
		AnalyticsEventRules.auraPowerBand(data.Account.AuraPower),
		data.Items.Gold
	)
	if body == nil then
		warnSkip("TotalData", player, reason or "Invalid")
		return
	end
	local claimed = false
	local updated = PlayerDataService.update(player, function(draft)
		if not AnalyticsEventRules.claimDaily(draft.Account.AnalyticsTotalDate, today) then
			return
		end
		draft.Account.AnalyticsTotalDate = today
		claimed = true
	end)
	if updated == nil or not claimed then
		return
	end
	transmit(player, body)
end

function AnalyticsEventService.noteUnitLevelUp(player: Player, data: PlayerData, unitId: number)
	if not AnalyticsEventRules.allowGrowth(PlayerDataService.isTestProfile(player)) then
		return
	end
	local stats = UnitData.getUnit(unitId)
	if stats == nil or stats.MoveType == Enums.MoveType.Base then
		return
	end
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	if record == nil then
		warnSkip("LevelUpData", player, "MissingUnit")
		return
	end
	local body, reason = AnalyticsEventRules.levelUpPayload(unitId, record.Level, record.RemainingFragments, data.Items.Gold)
	if reason == "BelowMinimum" then
		return
	end
	if body == nil then
		warnSkip("LevelUpData", player, reason or "Invalid")
		return
	end
	transmit(player, body)
end

function AnalyticsEventService.noteAuraPowerUp(player: Player, data: PlayerData)
	if not AnalyticsEventRules.allowGrowth(PlayerDataService.isTestProfile(player)) then
		return
	end
	local average, averageReason = deckAverage(data, normalDeckUnitIds(data))
	if average == nil then
		warnSkip("AuraPowerUpData", player, averageReason or "Invalid")
		return
	end
	local body, reason = AnalyticsEventRules.auraPayload(
		data.Account.AuraPower,
		TowerTierUtil.getTowerTier(data),
		data.Items.AuraShard,
		average
	)
	if body == nil then
		warnSkip("AuraPowerUpData", player, reason or "Invalid")
		return
	end
	transmit(player, body)
end

function AnalyticsEventService.captureNormalStage(player: Player, matchId: string, sheetId: string, unitIds: { number })
	if not AnalyticsEventRules.allowGrowth(PlayerDataService.isTestProfile(player)) then
		stageShots[player.UserId] = nil
		return
	end
	local data = PlayerDataService.get(player)
	if data == nil then
		warnSkip("StageData", player, "DataNotReady")
		return
	end
	local average, averageReason = deckAverage(data, unitIds)
	if average == nil then
		warnSkip("StageData", player, averageReason or "Invalid")
		return
	end
	local shot, reason = AnalyticsEventRules.captureStage(matchId, sheetId, tostring(TowerTierUtil.getTowerTier(data)), average)
	if shot == nil then
		warnSkip("StageData", player, reason or "Invalid")
		return
	end
	stageShots[player.UserId] = shot
end

function AnalyticsEventService.noteStageResult(player: Player, matchId: string, result: string)
	if not AnalyticsEventRules.allowGrowth(PlayerDataService.isTestProfile(player)) then
		return
	end
	local shot, body = AnalyticsEventRules.stageResult(stageShots[player.UserId], matchId, result)
	stageShots[player.UserId] = shot
	if body == nil then
		return
	end
	transmit(player, body)
end

function AnalyticsEventService.clearStage(player: Player)
	stageShots[player.UserId] = nil
end

return AnalyticsEventService
