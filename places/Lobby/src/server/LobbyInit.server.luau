--!strict
--[[
	LobbyInit (Server)
	역할: Lobby Place 서버 초기화. 공통 TimeUtil로 현재 시간을 조회합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local currentTime = TimeUtil.getCurrentTimeKst()
print(`[Lobby]^_^ Server started at {currentTime.iso} (unix: {currentTime.unix})`)
