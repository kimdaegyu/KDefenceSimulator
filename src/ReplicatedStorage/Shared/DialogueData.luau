--!strict
--[[
	DialogueData
	역할: DialogueGroupDataSheet / DialogueLineDataSheet 를 읽고
	      표정 값을 초상 이미지 키로 바꿉니다.
	      선택지 컬럼은 읽지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type Group = DataLoader.DialogueGroupRow
export type Line = DataLoader.DialogueLineRow

local EXPRESSION_IMAGE_KEYS: { [string]: string } = {
	Neutral = "jin-neutral",
	Concerned = "jin-concerned",
	Curious = "jin-curious",
	Joyful = "jin-joyful",
}

local DialogueData = {}

local groups = DataLoader.loadDialogueGroupRows()
local lines = DataLoader.loadDialogueLineRows()

local groupsById: { [number]: Group } = {}
local linesByGroup: { [number]: { Line } } = {}

for _, group in groups do
	if groupsById[group.Id] ~= nil then
		error(`[DialogueData] Duplicate group {group.Id}.`)
	end
	groupsById[group.Id] = group
	linesByGroup[group.Id] = {}
end

for _, line in lines do
	local bucket = linesByGroup[line.GroupId]
	if bucket == nil then
		error(`[DialogueData] Line {line.Id} references missing group {line.GroupId}.`)
	end
	for _, existing in bucket do
		if existing.Sequence == line.Sequence then
			error(`[DialogueData] Duplicate sequence {line.Sequence} in group {line.GroupId}.`)
		end
	end
	table.insert(bucket, line)
end

for _, bucket in linesByGroup do
	table.sort(bucket, function(left, right)
		return left.Sequence < right.Sequence
	end)
end

function DialogueData.getGroups(): { Group }
	return groups
end

function DialogueData.getGroup(groupId: number): Group?
	return groupsById[groupId]
end

function DialogueData.getLines(groupId: number): { Line }
	local bucket = linesByGroup[groupId]
	if bucket == nil then
		return {}
	end
	return table.clone(bucket)
end

-- 값이 없거나 알 수 없으면 기본 표정입니다.
function DialogueData.expressionImageKey(expression: string?): string
	if typeof(expression) ~= "string" or expression == "" then
		return "jin-neutral"
	end
	return EXPRESSION_IMAGE_KEYS[expression] or "jin-neutral"
end

return DialogueData
