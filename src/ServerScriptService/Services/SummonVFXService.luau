--!strict
--[[
	소환이 모두 성공한 뒤 최소 정보만 WorldVFX 로 넘깁니다.
	모델 생성, 프리로드, 초기 타워 배치에서는 호출하지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local CombatService = require(script.Parent:WaitForChild("CombatService"))

export type Notice = {
	Id: number,
	UnitId: number,
	Position: Vector3,
	ElementType: string,
}

local SummonVFXService = {}
local warned: { [number]: boolean } = {}

local function generation(): number
	local state = ReplicatedStorage:FindFirstChild("MatchState")
	local value = if state ~= nil then state:GetAttribute("MatchGeneration") else nil
	if typeof(value) == "number" then
		return value
	end
	return 0
end

function SummonVFXService.notify(records: { Notice })
	local now = Workspace:GetServerTimeNow()
	local matchGeneration = generation()
	for _, record in records do
		local modelStats = UnitModelData.getModel(record.UnitId)
		local scale = if modelStats ~= nil then modelStats.Scale else nil
		if typeof(scale) ~= "number" or scale ~= scale or scale <= 0 or scale == math.huge then
			if warned[record.UnitId] ~= true then
				warned[record.UnitId] = true
				warn(`[SummonVFX] UnitId {record.UnitId} 의 Scale 이 없어 소환 이펙트를 생략합니다.`)
			end
			continue
		end
		local element = Enums.parseElementType(record.ElementType) or Enums.ElementTypes.None
		CombatService.playCombatVFX({
			Action = "Summon",
			SummonId = record.Id,
			Generation = matchGeneration,
			UnitId = record.UnitId,
			Position = record.Position,
			ElementType = element,
			Scale = scale,
			ServerTime = now,
		})
	end
end

return SummonVFXService
