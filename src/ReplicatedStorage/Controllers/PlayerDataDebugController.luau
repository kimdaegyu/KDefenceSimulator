--!strict
--[[
	PlayerDataDebugController (Client, Studio only)
	역할: 현재 PlayerData 를 Output 에 스키마 필드 순서대로 출력할 수 있습니다.
	      스튜디오 F8 출력은 운영 GUI 와 겹쳐 연결을 주석 처리했습니다.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
-- local UserInputService = game:GetService("UserInputService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local INDENT = "  "

-- PlayerDataSchema.PlayerData 와 동일한 최상위 필드 순서
local ROOT_FIELD_ORDER = {
	"Version",
	"Account",
	"Items",
	"Achievements",
	"Units",
	"Areas",
	"Pass",
	"Settings",
	"Deck",
}

local PlayerDataDebugController = {}

local isInitialized = false

local function isLuaIdentifier(key: string): boolean
	return string.match(key, "^[_%a][_%w]*$") ~= nil
end

local function formatKey(key: any): string
	if typeof(key) == "string" then
		if isLuaIdentifier(key) then
			return key
		end

		return `[{string.format("%q", key)}]`
	end

	if typeof(key) == "number" then
		return `[{key}]`
	end

	return `[{string.format("%q", tostring(key))}]`
end

local function compareKeys(a: any, b: any): boolean
	local typeA = typeof(a)
	local typeB = typeof(b)
	if typeA ~= typeB then
		return typeA < typeB
	end

	if typeA == "number" then
		return (a :: number) < (b :: number)
	end

	local stringA = tostring(a)
	local stringB = tostring(b)
	local numberA = tonumber(stringA)
	local numberB = tonumber(stringB)
	if numberA ~= nil and numberB ~= nil then
		if numberA ~= numberB then
			return numberA < numberB
		end
	end

	return stringA < stringB
end

local function collectKeys(map: { [any]: any }): { any }
	local keys = {}
	for key in map do
		table.insert(keys, key)
	end

	table.sort(keys, compareKeys)
	return keys
end

local function collectRootKeys(map: { [any]: any }): { any }
	local used: { [any]: boolean } = {}
	local keys = {}

	for _, key in ROOT_FIELD_ORDER do
		if map[key] ~= nil then
			table.insert(keys, key)
			used[key] = true
		end
	end

	for _, key in collectKeys(map) do
		if used[key] then
			continue
		end

		table.insert(keys, key)
	end

	return keys
end

local formatValue: (value: any, depth: number, visited: { [{ [any]: any }]: boolean }, isRoot: boolean) -> string

formatValue = function(value: any, depth: number, visited: { [{ [any]: any }]: boolean }, isRoot: boolean): string
	local valueType = typeof(value)
	if valueType == "string" then
		return string.format("%q", value)
	end

	if valueType ~= "table" then
		return tostring(value)
	end

	local map = value :: { [any]: any }
	if visited[map] then
		return "<cycle>"
	end

	visited[map] = true

	local keys: { any } = if isRoot then collectRootKeys(map) else collectKeys(map)
	if #keys == 0 then
		return "{}"
	end

	local innerIndent = string.rep(INDENT, depth + 1)
	local outerIndent = string.rep(INDENT, depth)
	local lines = { "{" }

	for _, key in keys do
		local formatted = formatValue(map[key], depth + 1, visited, false)
		table.insert(lines, `{innerIndent}{formatKey(key)} = {formatted},`)
	end

	table.insert(lines, `{outerIndent}}`)
	return table.concat(lines, "\n")
end

local function prettyPrint(value: any): string
	return formatValue(value, 0, {}, true)
end

local function dumpPlayerData()
	local data = PlayerDataController.get()
	if data == nil then
		warn("[PlayerDataDebugController] PlayerData 가 아직 로드되지 않았습니다.")
		return
	end

	local player = Players.LocalPlayer
	local playerName = if player ~= nil then player.Name else "?"
	print(`---------- PlayerData ({playerName}) ----------`)
	for _, line in string.split(prettyPrint(data), "\n") do
		print(line)
	end
	print("---------- End PlayerData ----------")
end

function PlayerDataDebugController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	if not RunService:IsStudio() then
		return
	end

	-- 스튜디오 F8 Output 로그. 운영 GUI(AdminUIController)와 키가 겹쳐 꺼 둡니다.
	-- UserInputService.InputBegan:Connect(function(input: InputObject, _gameProcessed: boolean)
	-- 	if input.KeyCode ~= Enum.KeyCode.F8 then
	-- 		return
	-- 	end
	--
	-- 	if UserInputService:GetFocusedTextBox() ~= nil then
	-- 		return
	-- 	end
	--
	-- 	dumpPlayerData()
	-- end)
end

return PlayerDataDebugController
