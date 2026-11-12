--!strict
--[[
	AtlasLoadRegistry
	역할: 로비·게임 로딩이 받을 아틀라스 URL을 기존 정의 모듈에서 모읍니다.
	AssetId 숫자는 각 정의 모듈만 가집니다. 이 파일은 그룹과 제외 목록만 가집니다.
	UIPanel은 적용 코드가 없어 로딩 대상에서 뺍니다.
]]

local Util = script.Parent:WaitForChild("Util")
local Data = script.Parent:WaitForChild("Data")

local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitPortraitUtil = require(Util:WaitForChild("UnitPortraitUtil"))
local UIImageAssetIds = require(Util:WaitForChild("UIImageAssetIds")) :: { [string]: number }
local ElementStatusVisualData = require(Data:WaitForChild("ElementStatusVisualData"))

export type PlaceName = "Lobby" | "Game"

export type AtlasEntry = {
	Name: string,
	Url: string,
	Group: "Lobby" | "Game" | "Common",
}

local EXCLUDED_UI_ATLAS: { [string]: boolean } = {
	UIPanel = true,
}

local COMMON_UI_ATLAS: { [string]: boolean } = {
	JinPortraits = true,
	DialoguePanel = true,
}

local AtlasLoadRegistry = {}

local function urlFromId(assetId: number): string?
	if typeof(assetId) ~= "number" or assetId <= 0 or assetId % 1 ~= 0 then
		return nil
	end
	return `rbxassetid://{assetId}`
end

local function add(list: { AtlasEntry }, seen: { [string]: boolean }, name: string, assetId: number, group: "Lobby" | "Game" | "Common")
	local url = urlFromId(assetId)
	if url == nil or seen[url] then
		return
	end
	seen[url] = true
	table.insert(list, {
		Name = name,
		Url = url,
		Group = group,
	})
end

local function addIndexed(list: { AtlasEntry }, seen: { [string]: boolean }, prefix: string, assetIds: { number }, group: "Lobby" | "Game" | "Common")
	for index, assetId in assetIds do
		add(list, seen, `{prefix}_{index}`, assetId, group)
	end
end

function AtlasLoadRegistry.getEntries(place: PlaceName): { AtlasEntry }
	local list: { AtlasEntry } = {}
	local seen: { [string]: boolean } = {}

	addIndexed(list, seen, "ItemIconAtlas", ItemIconUtil.getAtlasAssetIds(), "Common")
	addIndexed(list, seen, "UnitIconAtlas", UnitIconUtil.getAtlasAssetIds(), "Common")

	if place == "Lobby" then
		addIndexed(list, seen, "UnitPortraitAtlas", UnitPortraitUtil.getAtlasAssetIds(), "Lobby")
	end

	local uiNames: { string } = {}
	for name in UIImageAssetIds do
		if not EXCLUDED_UI_ATLAS[name] then
			table.insert(uiNames, name)
		end
	end
	table.sort(uiNames)
	for _, name in uiNames do
		local group: "Lobby" | "Common" = if COMMON_UI_ATLAS[name] then "Common" else "Lobby"
		if place == "Lobby" or group == "Common" then
			add(list, seen, name, UIImageAssetIds[name], group)
		end
	end

	if place == "Game" then
		add(list, seen, "ElementStatusRibbonAtlas", ElementStatusVisualData.AtlasImageId, "Game")
	end

	return list
end

function AtlasLoadRegistry.getUrls(place: PlaceName): { string }
	local urls: { string } = {}
	for _, entry in AtlasLoadRegistry.getEntries(place) do
		table.insert(urls, entry.Url)
	end
	return urls
end

return AtlasLoadRegistry
