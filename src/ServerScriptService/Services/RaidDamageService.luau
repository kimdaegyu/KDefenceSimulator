--!strict
--[[
	RaidDamageService
	역할: 레이드 보스의 실제 체력 감소를 공격 소유 유저에게 한 번만 누적합니다.
	전송은 MatchState 속성으로 묶고, 처치 타격은 바로 반영합니다.
]]

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RaidDamageBoard = require(Shared:WaitForChild("Util"):WaitForChild("RaidDamageBoard"))

local ATTRIBUTE = "RaidDamageBoard"
local PUBLISH_INTERVAL = 0.15

export type Entry = RaidDamageBoard.Entry

local RaidDamageService = {}

local running = false
local rows: { Entry } = {}
local indexByUserId: { [number]: number } = {}
local dirty = false
local publishThread: thread? = nil

local function matchState(): Folder?
	local state = ReplicatedStorage:FindFirstChild("MatchState")
	if state ~= nil and state:IsA("Folder") then
		return state
	end
	return nil
end

local function publish()
	dirty = false
	local state = matchState()
	if state == nil then
		return
	end
	state:SetAttribute(ATTRIBUTE, HttpService:JSONEncode(rows))
end

function RaidDamageService.begin(entries: { Entry })
	RaidDamageService.stop()
	running = true
	rows = {}
	indexByUserId = {}
	for _, entry in entries do
		local row: Entry = {
			Slot = entry.Slot,
			UserId = entry.UserId,
			Name = entry.Name,
			Damage = 0,
		}
		table.insert(rows, row)
		indexByUserId[entry.UserId] = #rows
	end
	publish()
	publishThread = task.spawn(function()
		while running do
			task.wait(PUBLISH_INTERVAL)
			if running and dirty then
				publish()
			end
		end
	end)
end

function RaidDamageService.note(isRaidBoss: boolean, ownerUserId: number?, healthBefore: number, healthAfter: number)
	if not running or not isRaidBoss or ownerUserId == nil then
		return
	end
	local index = indexByUserId[ownerUserId]
	if index == nil then
		return
	end
	local lost = RaidDamageBoard.lostHealth(healthBefore, healthAfter)
	if lost <= 0 then
		return
	end
	rows[index].Damage += lost
	dirty = true
	if healthAfter <= 0 then
		publish()
	end
end

-- 승리 순간의 누적 실제 피해를 UserId 별로 복사합니다. stop 이 행을 지우기 전에 불러야 합니다.
function RaidDamageService.snapshot(): { [number]: number }
	local damageByUser: { [number]: number } = {}
	for _, row in rows do
		damageByUser[row.UserId] = row.Damage
	end
	return damageByUser
end

function RaidDamageService.stop(clearBoard: boolean?)
	running = false
	if publishThread ~= nil then
		local thread = publishThread
		publishThread = nil
		pcall(task.cancel, thread)
	end
	table.clear(rows)
	table.clear(indexByUserId)
	dirty = false
	if clearBoard == false then
		return
	end
	local state = matchState()
	if state ~= nil then
		state:SetAttribute(ATTRIBUTE, "")
	end
end

return RaidDamageService
