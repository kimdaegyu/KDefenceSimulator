--!strict
--[[
	CombatHotkeys
	역할: 전투 HUD 단축키와 배지 문자를 한곳에서 맞춥니다.
	      숫자 키는 유닛 종류가 아니라 손패 슬롯 위치입니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Enums = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Enums"))

export type AuraType = Enums.AuraType

export type AuraHotkey = {
	Key: Enum.KeyCode,
	AuraType: AuraType,
	Label: string,
}

local CombatHotkeys = {}

CombatHotkeys.SummonSlotCount = 4
CombatHotkeys.EnergyUpgradeKey = Enum.KeyCode.Q
CombatHotkeys.EnergyUpgradeLabel = "Q"

-- 키패드 숫자는 같은 슬롯의 보조 입력입니다. 배지에는 상단 숫자만 씁니다.
CombatHotkeys.SummonKeysBySlot = {
	{
		Enum.KeyCode.One,
		Enum.KeyCode.KeypadOne,
	},
	{
		Enum.KeyCode.Two,
		Enum.KeyCode.KeypadTwo,
	},
	{
		Enum.KeyCode.Three,
		Enum.KeyCode.KeypadThree,
	},
	{
		Enum.KeyCode.Four,
		Enum.KeyCode.KeypadFour,
	},
} :: { { Enum.KeyCode } }

CombatHotkeys.AuraHotkeys = {
	{ Key = Enum.KeyCode.E, AuraType = Enums.AuraType.HealthRegen, Label = "E" },
	{ Key = Enum.KeyCode.R, AuraType = Enums.AuraType.DamageReduction, Label = "R" },
	{ Key = Enum.KeyCode.T, AuraType = Enums.AuraType.AttackBonus, Label = "T" },
	{ Key = Enum.KeyCode.Y, AuraType = Enums.AuraType.AttackSpeedBonus, Label = "Y" },
} :: { AuraHotkey }

local auraLabelByType: { [AuraType]: string } = {}
local auraTypeByKey: { [Enum.KeyCode]: AuraType } = {}
for _, hotkey in CombatHotkeys.AuraHotkeys do
	auraLabelByType[hotkey.AuraType] = hotkey.Label
	auraTypeByKey[hotkey.Key] = hotkey.AuraType
end

local summonSlotByKey: { [Enum.KeyCode]: number } = {}
for slotIndex, keys in CombatHotkeys.SummonKeysBySlot do
	for _, key in keys do
		summonSlotByKey[key] = slotIndex
	end
end

function CombatHotkeys.summonSlotLabel(slotIndex: number): string
	return tostring(slotIndex)
end

function CombatHotkeys.summonSlotForKey(key: Enum.KeyCode): number?
	return summonSlotByKey[key]
end

function CombatHotkeys.auraTypeForKey(key: Enum.KeyCode): AuraType?
	return auraTypeByKey[key]
end

function CombatHotkeys.auraLabel(auraType: AuraType): string?
	return auraLabelByType[auraType]
end

function CombatHotkeys.summonKeys(): { Enum.KeyCode }
	local keys: { Enum.KeyCode } = {}
	for _, slotKeys in CombatHotkeys.SummonKeysBySlot do
		for _, key in slotKeys do
			table.insert(keys, key)
		end
	end
	return keys
end

function CombatHotkeys.auraKeys(): { Enum.KeyCode }
	local keys: { Enum.KeyCode } = {}
	for _, hotkey in CombatHotkeys.AuraHotkeys do
		table.insert(keys, hotkey.Key)
	end
	return keys
end

return CombatHotkeys
