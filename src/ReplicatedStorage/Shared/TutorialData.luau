--!strict
--[[
	TutorialData
	역할: TutorialGroupDataSheet / TutorialLineDataSheet 를 읽습니다.
	      미리보기 문장은 사용하지 않고 TextKey, KeyboardHintKey 만 남깁니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type Group = DataLoader.TutorialGroupRow
export type Line = DataLoader.TutorialLineRow

local TutorialData = {}

local groups = DataLoader.loadTutorialGroupRows()
local lines = DataLoader.loadTutorialLineRows()

local groupsById: { [number]: Group } = {}
local groupsByKey: { [string]: Group } = {}
local linesByGroup: { [number]: { Line } } = {}

for _, group in groups do
	if groupsById[group.Id] ~= nil then
		error(`[TutorialData] Duplicate group {group.Id}.`)
	end
	groupsById[group.Id] = group
	groupsByKey[group.TutorialKey] = group
	linesByGroup[group.Id] = {}
end

for _, group in groups do
	if group.ResolvedDependencyId > 0 and groupsById[group.ResolvedDependencyId] == nil then
		error(`[TutorialData] Group {group.Id} depends on missing group {group.ResolvedDependencyId}.`)
	end
	if group.ResolvedDependencyId == group.Id then
		error(`[TutorialData] Group {group.Id} cannot depend on itself.`)
	end
end

for _, line in lines do
	local bucket = linesByGroup[line.GroupId]
	if bucket == nil then
		error(`[TutorialData] Line {line.Id} references missing group {line.GroupId}.`)
	end
	for _, existing in bucket do
		if existing.Sequence == line.Sequence then
			error(`[TutorialData] Duplicate sequence {line.Sequence} in group {line.GroupId}.`)
		end
	end
	table.insert(bucket, line)
end

for groupId, bucket in linesByGroup do
	if #bucket == 0 then
		error(`[TutorialData] Group {groupId} has no lines.`)
	end
	table.sort(bucket, function(left, right)
		return left.Sequence < right.Sequence
	end)
end

function TutorialData.getGroups(): { Group }
	return groups
end

function TutorialData.getGroup(groupId: number): Group?
	return groupsById[groupId]
end

function TutorialData.getGroupByKey(tutorialKey: string): Group?
	return groupsByKey[tutorialKey]
end

function TutorialData.getPrimaryLine(groupId: number): Line?
	local bucket = linesByGroup[groupId]
	if bucket == nil then
		return nil
	end
	return bucket[1]
end

return TutorialData
