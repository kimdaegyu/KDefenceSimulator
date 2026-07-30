--!strict
--[[
	LocalizationKeys
	역할: LocalizationTable Key 상수 모음.
]]

local LocalizationKeys = {
	Tower = {
		Basic = { Name = "Tower.Basic.Name" },
		Sniper = { Name = "Tower.Sniper.Name" },
	},

	Enemy = {
		Grunt = { Name = "Enemy.Grunt.Name" },
		Runner = { Name = "Enemy.Runner.Name" },
	},

	Grade = {
		Common = { Name = "Grade.Common.Name" },
		Rare = { Name = "Grade.Rare.Name" },
		Epic = { Name = "Grade.Epic.Name" },
		Legendary = { Name = "Grade.Legendary.Name" },
	},

	Faction = {
		Player = { Name = "Faction.Player.Name" },
		Enemy = { Name = "Faction.Enemy.Name" },
	},

	UI = {
		HUD = {
			Gold = "UI.HUD.Gold",
			Wave = "UI.HUD.Wave",
		},
		Placement = {
			Cancel = "UI.Placement.Cancel",
		},
	},
}

return LocalizationKeys
