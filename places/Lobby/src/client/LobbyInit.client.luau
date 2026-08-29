--!strict
--[[
	LobbyInit (Client)
	역할: Lobby Place 클라이언트 초기화. 공통 TimeUtil로 현재 시간을 조회합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local Controllers = ReplicatedStorage:WaitForChild("Controllers")
require(Controllers:WaitForChild("GuiController")).init()
require(Controllers:WaitForChild("PlayerDataController")).init()
require(Controllers:WaitForChild("StageEntryUIController")).init()
require(Controllers:WaitForChild("StagePadController")).init()
require(Controllers:WaitForChild("MainDeckUIController")).init()
require(Controllers:WaitForChild("LeftMenuUIController")).init()

local currentTime = TimeUtil.getCurrentTimeKst()
print(`[Lobby]^_^ Client loaded at {currentTime.iso} (unix: {currentTime.unix})`)
