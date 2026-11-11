--!strict
--[[
	RaidFocusService
	역할: 레이드 보스의 주시 대상을 피해를 준 순서로 정하고 그 유저의 타워로 이동시킵니다.
	순서는 던전이 끝날 때까지 유지됩니다. 타워가 파괴된 유저만 순서에서 빠집니다.
	타겟은 주시 유저의 유닛만 고르고, 광역 피해는 범위 안 모든 유저 유닛에 들어갑니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local MapLayoutUtil = require(Util:WaitForChild("MapLayoutUtil"))
local RaidFocusOrder = require(Util:WaitForChild("RaidFocusOrder"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local CostManager = require(Managers:WaitForChild("CostManager"))
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local MovementService = require(Services:WaitForChild("MovementService"))

local MATCH_STATE_NAME = "MatchState"
local NOTICE_WATCH = "Watch"
local NOTICE_SOON = "Soon"

type Participant = {
	Player: Player?,
	UserId: number,
	Slot: number,
	Name: string,
}

local RaidFocusService = {}

local running = false
local defeated = false
local bossUnitIds: { number } = {}
local bossSet: { [number]: boolean } = {}
local bossUnitType = 0
local participants: { Participant } = {}
local eliminated: { [number]: boolean } = {}
-- 접속이 끊긴 참가자. 주시 대상에서 빠지지만 타워·피해 기록·남은 유닛은 그대로입니다.
local absent: { [number]: boolean } = {}
local order: RaidFocusOrder.FocusOrder = RaidFocusOrder.empty()
local elapsed = 0
local warned = false
local noticeToken = 0
local loopThread: thread? = nil
local onDefeat: (() -> ())? = nil
local onFirstDamage: (() -> ())? = nil
local damageNoted = false

local function getMatchState(): Folder?
	local existing = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	return nil
end

local function isPaused(): boolean
	local state = getMatchState()
	return state ~= nil and state:GetAttribute("PresentationPaused") == true
end

local function focusLabel(userId: number): string
	for _, person in participants do
		if person.UserId ~= userId then
			continue
		end
		local player = person.Player
		if player == nil or player.Parent == nil then
			player = Players:GetPlayerByUserId(userId)
		end
		if player ~= nil and player.Name ~= "" then
			return player.Name
		end
		if person.Name ~= "" then
			return person.Name
		end
		return `User{person.Slot}`
	end
	return tostring(userId)
end

local function clearNotice()
	local state = getMatchState()
	if state == nil then
		return
	end
	state:SetAttribute("RaidFocusUserId", 0)
	state:SetAttribute("RaidFocusLabel", "")
	state:SetAttribute("RaidFocusNotice", "")
end

local function publishNotice(kind: string)
	local state = getMatchState()
	local userId = order.current
	if state == nil or userId == nil then
		return
	end
	noticeToken += 1
	state:SetAttribute("RaidFocusUserId", userId)
	state:SetAttribute("RaidFocusLabel", focusLabel(userId))
	state:SetAttribute("RaidFocusNotice", kind)
	state:SetAttribute("RaidFocusNoticeToken", noticeToken)
end

local function towerPosition(userId: number): Vector3?
	for _, person in participants do
		if person.UserId == userId then
			local tower = MapLayoutUtil.getRaidUserTower(person.Slot)
			if tower ~= nil then
				return tower.Position
			end
			return nil
		end
	end
	return nil
end

local function eligibleIds(): { number }
	local ids = {}
	for _, person in participants do
		if eliminated[person.UserId] ~= true and absent[person.UserId] ~= true then
			table.insert(ids, person.UserId)
		end
	end
	return ids
end

-- 패배 판정용: 타워가 남아 있는 참가자(접속 여부 무관)입니다.
local function standingIds(): { number }
	local ids = {}
	for _, person in participants do
		if eliminated[person.UserId] ~= true then
			table.insert(ids, person.UserId)
		end
	end
	return ids
end

local function applyMarch()
	local userId = order.current
	if userId == nil then
		return
	end
	local goal = towerPosition(userId)
	if goal == nil then
		return
	end
	for _, bossId in bossUnitIds do
		MovementService.setUnitMarchGoal(bossId, goal)
	end
end

local function isParticipant(userId: number): boolean
	for _, person in participants do
		if person.UserId == userId then
			return true
		end
	end
	return false
end

local function applyFocus(previous: number?)
	if order.current == previous then
		if not order.rotating then
			warned = false
			local state = getMatchState()
			if state ~= nil and state:GetAttribute("RaidFocusNotice") == NOTICE_SOON then
				state:SetAttribute("RaidFocusNotice", "")
			end
		end
		return
	end
	elapsed = 0
	warned = false
	if order.current == nil then
		clearNotice()
		return
	end
	applyMarch()
	publishNotice(NOTICE_WATCH)
end

local function finishDefeat()
	if defeated then
		return
	end
	defeated = true
	local callback = onDefeat
	RaidFocusService.stop()
	if callback ~= nil then
		callback()
	end
end

local function removeOwnedUnits(userId: number)
	local removeIds = {}
	for _, unit in UnitManager.AliveUnits do
		if unit.OwnerUserId == userId then
			table.insert(removeIds, unit.Id)
		end
	end
	for _, unitId in removeIds do
		UnitManager.RemoveUnit(unitId)
	end
end

local function step(deltaTime: number)
	if order.current == nil or not order.rotating then
		return
	end

	elapsed += deltaTime
	local interval = IngameConstants.Raid.FocusIntervalSeconds
	local warningLead = math.min(IngameConstants.Raid.FocusWarningSeconds, interval)
	if not warned and elapsed >= interval - warningLead then
		warned = true
		publishNotice(NOTICE_SOON)
	end
	if elapsed < interval then
		return
	end

	elapsed = 0
	warned = false
	local previous = order.current
	order = RaidFocusOrder.advance(order, eligibleIds())
	if order.current == nil then
		clearNotice()
		return
	end
	if order.current ~= previous then
		applyMarch()
		publishNotice(NOTICE_WATCH)
	end
end

function RaidFocusService.stop()
	running = false
	if loopThread ~= nil and loopThread ~= coroutine.running() then
		task.cancel(loopThread)
	end
	loopThread = nil
	for _, bossId in bossUnitIds do
		MovementService.clearUnitPath(bossId)
	end
	table.clear(bossUnitIds)
	table.clear(bossSet)
	table.clear(participants)
	table.clear(eliminated)
	table.clear(absent)
	bossUnitType = 0
	order = RaidFocusOrder.empty()
	elapsed = 0
	warned = false
	damageNoted = false
	onDefeat = nil
	onFirstDamage = nil
	for _, player in Players:GetPlayers() do
		CostManager.setSummonBlocked(player, false)
	end
	clearNotice()
end

function RaidFocusService.start(
	unitIds: { number },
	unitType: number,
	defeatCallback: () -> (),
	firstDamageCallback: (() -> ())?
)
	RaidFocusService.stop()
	defeated = false
	running = true
	bossUnitType = unitType
	onDefeat = defeatCallback
	onFirstDamage = firstDamageCallback
	for _, unitId in unitIds do
		table.insert(bossUnitIds, unitId)
		bossSet[unitId] = true
	end
	for _, player in Players:GetPlayers() do
		local slotValue = player:GetAttribute("RaidSlot")
		if typeof(slotValue) == "number" then
			table.insert(participants, {
				Player = player,
				UserId = player.UserId,
				Slot = slotValue,
				Name = player.Name,
			})
		end
	end
	local services = ServerScriptService:FindFirstChild("Services")
	local botModule = if services ~= nil then services:FindFirstChild("RaidBotService") else nil
	if botModule ~= nil and botModule:IsA("ModuleScript") then
		local raidBots = require(botModule) :: {
			getParticipants: () -> { { UserId: number, Slot: number } },
		}
		for _, bot in raidBots.getParticipants() do
			table.insert(participants, {
				Player = nil,
				UserId = bot.UserId,
				Slot = bot.Slot,
				Name = "",
			})
		end
	end
	loopThread = task.spawn(function()
		local last = os.clock()
		while running do
			task.wait(0.1)
			if not running then
				return
			end
			local now = os.clock()
			local deltaTime = now - last
			last = now
			if isPaused() then
				continue
			end
			step(deltaTime)
		end
	end)
end

function RaidFocusService.isBoss(unitId: number): boolean
	return bossSet[unitId] == true
end

function RaidFocusService.getTowerGoal(): Vector3?
	local userId = order.current
	if not running or userId == nil then
		return nil
	end
	return towerPosition(userId)
end

function RaidFocusService.allowsTarget(attackerId: number, ownerUserId: number?): boolean
	if bossSet[attackerId] ~= true then
		return true
	end
	local focusUserId = order.current
	if focusUserId == nil then
		return false
	end
	return ownerUserId == focusUserId
end

function RaidFocusService.noteBossDamaged(targetUnitId: number, attackerOwnerUserId: number?)
	if not running or bossSet[targetUnitId] ~= true then
		return
	end
	if not damageNoted then
		damageNoted = true
		local callback = onFirstDamage
		if callback ~= nil then
			callback()
		end
	end
	if
		attackerOwnerUserId == nil
		or eliminated[attackerOwnerUserId] == true
		or absent[attackerOwnerUserId] == true
		or not isParticipant(attackerOwnerUserId)
	then
		return
	end
	local previous = order.current
	order = RaidFocusOrder.record(order, attackerOwnerUserId)
	applyFocus(previous)
end

function RaidFocusService.onTowerDestroyed(userId: number)
	if not running or defeated or eliminated[userId] == true then
		return
	end
	eliminated[userId] = true
	local player = Players:GetPlayerByUserId(userId)
	if player ~= nil then
		CostManager.setSummonBlocked(player, true)
	else
		local services = ServerScriptService:FindFirstChild("Services")
		local botModule = if services ~= nil then services:FindFirstChild("RaidBotService") else nil
		if botModule ~= nil and botModule:IsA("ModuleScript") then
			local raidBots = require(botModule) :: {
				setSummonBlocked: (number, boolean) -> (),
			}
			raidBots.setSummonBlocked(userId, true)
		end
	end
	removeOwnedUnits(userId)

	if #standingIds() == 0 then
		finishDefeat()
		return
	end

	local previous = order.current
	order = RaidFocusOrder.without(order, userId, eligibleIds())
	applyFocus(previous)
end

-- 슬롯을 넘겨받은 유저가 그 봇의 타워를 쓰므로, 봇은 주시 명단에서 뺍니다.
function RaidFocusService.removeParticipant(userId: number)
	if not running then
		return
	end
	local kept: { Participant } = {}
	local removed = false
	for _, person in participants do
		if person.UserId == userId then
			removed = true
		else
			table.insert(kept, person)
		end
	end
	if not removed then
		return
	end
	participants = kept
	eliminated[userId] = nil
	absent[userId] = nil
	local previous = order.current
	order = RaidFocusOrder.without(order, userId, eligibleIds())
	applyFocus(previous)
end

-- 전투 중 처음 도착한 명단 유저를 참가자로 넣습니다. 이미 있으면 아무것도 하지 않습니다.
function RaidFocusService.addParticipant(player: Player, slot: number)
	if not running or isParticipant(player.UserId) then
		return
	end
	table.insert(participants, {
		Player = player,
		UserId = player.UserId,
		Slot = slot,
		Name = player.Name,
	})
end

function RaidFocusService.isEliminated(userId: number): boolean
	return eliminated[userId] == true
end

-- 접속이 끊기면 주시 대상에서 빼고, 주시 중이었다면 다음 유효 대상으로 넘깁니다. 전투는 끝나지 않습니다.
function RaidFocusService.setAbsent(userId: number, isAbsent: boolean)
	if not running or not isParticipant(userId) then
		return
	end
	if isAbsent then
		if absent[userId] == true then
			return
		end
		absent[userId] = true
		if order.current == userId then
			local previous = order.current
			order = RaidFocusOrder.without(order, userId, eligibleIds())
			applyFocus(previous)
		end
		return
	end
	absent[userId] = nil
	if eliminated[userId] == true then
		local player = Players:GetPlayerByUserId(userId)
		if player ~= nil then
			CostManager.setSummonBlocked(player, true)
		end
	end
end

return RaidFocusService
