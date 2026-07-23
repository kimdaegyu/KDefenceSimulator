--!strict
--[[
	LobbyInit (Client)
	역할: Lobby Place 클라이언트 초기화. 공통 TimeUtil로 현재 시간을 조회합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local TimeUtil = require(Shared:WaitForChild("TimeUtil"))

local currentTime = TimeUtil.getCurrentTimeKst()
print(`[Lobby]^_^ Client loaded at {currentTime.iso} (unix: {currentTime.unix})`)
