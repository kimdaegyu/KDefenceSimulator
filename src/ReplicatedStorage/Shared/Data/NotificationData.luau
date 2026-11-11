--!strict
--[[
	NotificationData
	역할: Notification.txt 공지 행을 읽습니다. 표시 순서는 NotificationRules 가 정합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type Notice = DataLoader.NotificationRow

local NotificationData = {}

local rows = DataLoader.loadNotificationRows()
local byId: { [number]: Notice } = {}
for _, notice in rows do
	byId[notice.Id] = notice
end

function NotificationData.getAll(): { Notice }
	return rows
end

function NotificationData.getById(id: number): Notice?
	return byId[id]
end

return NotificationData
