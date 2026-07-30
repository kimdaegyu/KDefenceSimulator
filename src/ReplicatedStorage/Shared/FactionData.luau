--!strict
--[[
	FactionData
	역할: 진영(Faction) Config. 클래시로얄식 아군/적군 구분에 사용합니다.
]]

export type FactionId = "Player" | "Enemy"

export type FactionConfig = {
	Id: FactionId,
	NameKey: string,
}

local LocalizationKeys = require(script.Parent:WaitForChild("LocalizationKeys"))

local FactionData = {}

FactionData.Factions = {
	Player = {
		Id = "Player",
		NameKey = LocalizationKeys.Faction.Player.Name,
	} :: FactionConfig,

	Enemy = {
		Id = "Enemy",
		NameKey = LocalizationKeys.Faction.Enemy.Name,
	} :: FactionConfig,
}

function FactionData.getFaction(factionId: FactionId): FactionConfig?
	return FactionData.Factions[factionId]
end

return FactionData
