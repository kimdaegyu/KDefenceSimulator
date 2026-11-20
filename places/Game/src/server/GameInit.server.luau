--!strict
--[[
	GameInit (Server)
	역할: Game Place 서버 초기화. 공통 TimeUtil로 현재 시간을 조회해 정상 기동을 확인합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local EnvironmentConfig = require(Shared:WaitForChild("EnvironmentConfig"))

EnvironmentConfig.logServerIdentity()

local currentTime = TimeUtil.getCurrentTimeKst()
print(`!![Game] Server started at {currentTime.iso} (unix: {currentTime.unix})`)
