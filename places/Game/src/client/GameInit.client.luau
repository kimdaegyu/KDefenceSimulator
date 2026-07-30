--!strict
--[[
	GameInit (Client)
	역할: Game Place 클라이언트 초기화. 공통 TimeUtil로 현재 시간을 조회해 정상 기동을 확인합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local currentTime = TimeUtil.getCurrentTimeKst()
print(`!![Game] Client loaded at {currentTime.iso} (unix: {currentTime.unix})`)
