--!strict
--[[
	SoundData
	역할: SoundDataSheet 재생 설정. SoundKey 는 이벤트 이름이고 Id 는 행 식별자입니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))

export type SoundRow = {
	Id: number,
	SoundKey: Enums.SoundKey,
	UnitIds: { number },
	Category: Enums.SoundCategory,
	SpatialMode: Enums.SoundSpatialMode,
	AssetId: string,
	Volume: number,
	PlaybackSpeedMin: number,
	PlaybackSpeedMax: number,
	Looped: boolean,
	Cooldown: number,
	MaxConcurrent: number,
	Priority: number,
	RollOffMinDistance: number,
	RollOffMaxDistance: number,
	FadeIn: number,
	FadeOut: number,
	MaxDuration: number,
	Enabled: boolean,
}

local SoundData = {}

local rowsById: { [number]: SoundRow } = {}
local rowsByKey: { [string]: { [number]: SoundRow } } = {}

local function isPlayable(row: SoundRow?): boolean
	return row ~= nil and row.Enabled == true and row.AssetId ~= ""
end

local function indexRows()
	table.clear(rowsById)
	table.clear(rowsByKey)

	local loaded = DataLoader.loadSoundRows()
	for id, row in loaded do
		rowsById[id] = row
		local byUnit = rowsByKey[row.SoundKey]
		if byUnit == nil then
			byUnit = {}
			rowsByKey[row.SoundKey] = byUnit
		end
		for _, unitId in row.UnitIds do
			byUnit[unitId] = row
		end
	end
end

indexRows()

function SoundData.getById(id: number): SoundRow?
	return rowsById[id]
end

function SoundData.getAll(): { SoundRow }
	local rows = {}
	for _, row in rowsById do
		table.insert(rows, row)
	end
	table.sort(rows, function(left, right)
		return left.Id < right.Id
	end)
	return rows
end

function SoundData.pick(byUnit: { [number]: SoundRow }?, unitId: number): SoundRow?
	if byUnit == nil then
		return nil
	end

	if unitId ~= 0 then
		local specific = byUnit[unitId]
		if isPlayable(specific) then
			return specific
		end
	end

	local common = byUnit[0]
	if isPlayable(common) then
		return common
	end

	return nil
end

function SoundData.resolve(soundKey: string, unitId: number?): SoundRow?
	if Enums.parseSoundKey(soundKey) == nil then
		return nil
	end

	local resolvedUnitId = if unitId ~= nil then unitId else 0
	return SoundData.pick(rowsByKey[soundKey], resolvedUnitId)
end

function SoundData.resolveSpecific(soundKey: string, unitId: number): SoundRow?
	if unitId <= 0 or Enums.parseSoundKey(soundKey) == nil then
		return nil
	end

	local byUnit = rowsByKey[soundKey]
	if byUnit == nil then
		return nil
	end

	local specific = byUnit[unitId]
	if isPlayable(specific) then
		return specific
	end

	return nil
end

function SoundData.getCommon(soundKey: string): SoundRow?
	if Enums.parseSoundKey(soundKey) == nil then
		return nil
	end

	local byUnit = rowsByKey[soundKey]
	if byUnit == nil then
		return nil
	end

	local common = byUnit[0]
	if isPlayable(common) then
		return common
	end

	return nil
end

function SoundData.getPreloadAssetIds(): { string }
	local rank = {
		BGM = 1,
		UI = 2,
		System = 3,
		Combat = 4,
		BossSpawned = 5,
	}
	local ordered = SoundData.getAll()
	table.sort(ordered, function(left, right)
		local leftRank = rank[left.Category] or 9
		local rightRank = rank[right.Category] or 9
		if leftRank ~= rightRank then
			return leftRank < rightRank
		end
		return left.Id < right.Id
	end)

	local seen: { [string]: boolean } = {}
	local assetIds = {}
	for _, row in ordered do
		if row.Enabled == true and row.AssetId ~= "" and seen[row.AssetId] ~= true then
			seen[row.AssetId] = true
			table.insert(assetIds, row.AssetId)
		end
	end

	return assetIds
end

return SoundData
