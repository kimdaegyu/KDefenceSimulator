--!strict
--[[
	AuraData
	역할: 오오라 Config. AuraDataSheet.xlsx에서 스탯을 로드합니다.
]]

local Shared = script.Parent.Parent
local CommonUtil = require(Shared:WaitForChild("Util"):WaitForChild("CommonUtil"))
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))

export type AuraType = Enums.AuraType

export type AuraStats = {
	NameKey: string,
	ColorHex: string,
	Color: Color3,
	OpenPower: number,
	DescKey: string,
	-- 시트에 남은 값입니다. 전투와 인게임 HUD 는 IngameConstants.Raid.RaidBonus 를 씁니다.
	RaidBonus: number,
}

local AuraData = {}

AuraData.Auras = {} :: { [AuraType]: AuraStats }

local function buildAuras()
	local rawAuras = DataLoader.loadAuraRows()

	for id, aura in rawAuras do
		local auraType = Enums.parseAuraType(id)
		if auraType == nil then
			continue
		end

		AuraData.Auras[auraType] = {
			NameKey = aura.NameKey,
			ColorHex = aura.ColorHex,
			Color = CommonUtil.hexToColor3(aura.ColorHex),
			OpenPower = aura.OpenPower,
			DescKey = aura.DescKey,
			RaidBonus = aura.RaidBonus,
		}
	end
end

buildAuras()

function AuraData.getAura(auraType: AuraType): AuraStats?
	return AuraData.Auras[auraType]
end

return AuraData
