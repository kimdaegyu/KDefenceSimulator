--!strict
--[[
	ColorConstants
	역할: 프로젝트 전반에서 참조하는 색상 상수 모음.
]]

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

export type CommonColors = {
	White: Color3,
	Black: Color3,
	ImageTint: Color3,
}

export type ButtonColors = {
	Play: Color3,
	Confirm: Color3,
}

export type HudColors = {
	Tray: Color3,
	TrayStroke: Color3,
	TopChip: Color3,
	Card: Color3,
	CardEmpty: Color3,
	CardSelected: Color3,
	CardIdleStroke: Color3,
	Cost: Color3,
	-- 조각 충족·레벨업 가능. 민트(Cost)와 구분되는 연두색입니다.
	Ready: Color3,
	CostLocked: Color3,
	EnergyFill: Color3,
	EnergyEmpty: Color3,
	Text: Color3,
	TextMuted: Color3,
	ResultWin: Color3,
	ResultLose: Color3,
	KickoffReady: Color3,
	KickoffGo: Color3,
	KickoffOverlay: Color3,
	KickoffReadyTextStroke: Color3,
	KickoffGoTextStroke: Color3,
	KickoffReadyLabelStroke: Color3,
	KickoffGoStroke: Color3,
	KickoffReadyStroke: Color3,
}

export type EntryColors = {
	SelectedStroke: Color3,
}

export type GaugeColors = {
	Fill: Color3,
	Track: Color3,
	TrackStroke: Color3,
}

export type PlacementColors = {
	Valid: Color3,
	Invalid: Color3,
}

export type HealthBarColors = {
	FillRed: Color3,
	FillBlue: Color3,
	Background: Color3,
	Text: Color3,
}

export type TowerDestroyVFXColors = {
	FlashLight: Color3,
	ExplosionFlash: Color3,
	ExplosionShockwave: Color3,
	FireStart: Color3,
	FireMid: Color3,
	FireEnd: Color3,
	SmokeStart: Color3,
	SmokeEnd: Color3,
	SparkStart: Color3,
	SparkEnd: Color3,
}

export type UnitDestroyVFXColors = {
	VanishLight: Color3,
	VanishGlow: Color3,
	VanishRing: Color3,
	MoteStart: Color3,
	MoteMid: Color3,
	MoteEnd: Color3,
	DustStart: Color3,
	DustEnd: Color3,
}

export type PlayerPlasmaVFXColors = {
	TrailStart: Color3,
	TrailMid: Color3,
	TrailPurple: Color3,
	TrailEnd: Color3,
	WispStart: Color3,
	WispMid: Color3,
	WispEnd: Color3,
	HighlightFill: Color3,
	HighlightOutline: Color3,
	Light: Color3,
}

export type ProjectileVFXColors = {
	Bullet: Color3,
	Default: Color3,
	Normal: Color3,
	Poison: Color3,
	Fire: Color3,
	Ice: Color3,
	Dark: Color3,
}

export type UnitModelColors = {
	LightOrange: Color3,
	WeaponHandle: Color3,
	WeaponBody: Color3,
	WeaponBarrel: Color3,
}

export type VFXColors = {
	TowerDestroy: TowerDestroyVFXColors,
	UnitDestroy: UnitDestroyVFXColors,
	PlayerPlasma: PlayerPlasmaVFXColors,
	Projectile: ProjectileVFXColors,
}

export type OptionsColors = {
	Panel: Color3,
	PanelInner: Color3,
	Active: Color3,
	Text: Color3,
	TextMuted: Color3,
	Track: Color3,
	Knob: Color3,
	Dim: Color3,
	ToggleOff: Color3,
	Danger: Color3,
	DamageNumber: Color3,
}

local ColorConstants = {}

ColorConstants.Common = {
	White = rgb(255, 255, 255),
	Black = rgb(0, 0, 0),
	ImageTint = Color3.new(1, 1, 1),
} :: CommonColors

ColorConstants.Button = {
	Play = rgb(72, 190, 92),
	Confirm = rgb(85, 170, 255),
} :: ButtonColors

ColorConstants.Hud = {
	Tray = rgb(33, 28, 48),
	TrayStroke = rgb(118, 91, 159),
	TopChip = rgb(33, 28, 48),
	Card = rgb(48, 38, 63),
	CardEmpty = rgb(33, 28, 48),
	CardSelected = rgb(98, 234, 212),
	CardIdleStroke = rgb(118, 91, 159),
	Cost = rgb(98, 234, 212),
	Ready = rgb(186, 236, 74),
	CostLocked = rgb(86, 86, 110),
	EnergyFill = rgb(98, 234, 212),
	EnergyEmpty = rgb(22, 18, 34),
	Text = rgb(245, 247, 251),
	TextMuted = rgb(196, 206, 230),
	ResultWin = rgb(60, 100, 200),
	ResultLose = rgb(220, 60, 60),
	KickoffReady = rgb(168, 72, 230),
	KickoffGo = rgb(168, 72, 230),
	KickoffOverlay = rgb(4, 8, 22),
	KickoffReadyTextStroke = rgb(12, 8, 0),
	KickoffGoTextStroke = rgb(0, 36, 12),
	KickoffReadyLabelStroke = rgb(48, 24, 0),
	KickoffGoStroke = rgb(210, 255, 220),
	KickoffReadyStroke = rgb(255, 250, 180),
} :: HudColors

ColorConstants.Entry = {
	SelectedStroke = rgb(255, 214, 74),
} :: EntryColors

ColorConstants.Gauge = {
	Fill = rgb(46, 204, 64),
	Track = rgb(18, 22, 20),
	TrackStroke = rgb(230, 230, 230),
} :: GaugeColors

ColorConstants.Placement = {
	Valid = rgb(70, 230, 120),
	Invalid = rgb(245, 80, 80),
} :: PlacementColors

ColorConstants.HealthBar = {
	FillRed = rgb(220, 55, 55),
	FillBlue = rgb(55, 55, 220),
	Background = rgb(25, 25, 25),
	Text = rgb(255, 255, 255),
} :: HealthBarColors

ColorConstants.VFX = {
	TowerDestroy = {
		FlashLight = rgb(255, 170, 70),
		ExplosionFlash = rgb(255, 230, 140),
		ExplosionShockwave = rgb(255, 150, 60),
		FireStart = rgb(255, 245, 190),
		FireMid = rgb(255, 130, 35),
		FireEnd = rgb(70, 25, 15),
		SmokeStart = rgb(90, 80, 75),
		SmokeEnd = rgb(45, 45, 45),
		SparkStart = rgb(255, 240, 160),
		SparkEnd = rgb(255, 110, 40),
	},
	UnitDestroy = {
		VanishLight = rgb(190, 230, 255),
		VanishGlow = rgb(210, 240, 255),
		VanishRing = rgb(170, 220, 255),
		MoteStart = rgb(255, 255, 255),
		MoteMid = rgb(170, 220, 255),
		MoteEnd = rgb(120, 170, 255),
		DustStart = rgb(220, 235, 255),
		DustEnd = rgb(160, 185, 220),
	},
	PlayerPlasma = {
		TrailStart = rgb(210, 245, 255),
		TrailMid = rgb(95, 175, 255),
		TrailPurple = rgb(120, 95, 255),
		TrailEnd = rgb(170, 120, 255),
		WispStart = rgb(130, 210, 255),
		WispMid = rgb(80, 150, 255),
		WispEnd = rgb(150, 110, 255),
		HighlightFill = rgb(85, 165, 255),
		HighlightOutline = rgb(150, 20, 255),
		Light = rgb(110, 185, 255),
	},
	Projectile = {
		Bullet = rgb(218, 186, 88),
		Default = rgb(255, 220, 80),
		Normal = rgb(255, 220, 80),
		Poison = rgb(120, 220, 70),
		Fire = rgb(255, 110, 40),
		Ice = rgb(140, 220, 255),
		Dark = rgb(120, 70, 180),
	},
} :: VFXColors

ColorConstants.UnitModel = {
	LightOrange = rgb(234, 184, 146),
	WeaponHandle = rgb(36, 36, 36),
	WeaponBody = rgb(28, 28, 28),
	WeaponBarrel = rgb(20, 20, 20),
} :: UnitModelColors

ColorConstants.Options = {
	Panel = rgb(25, 35, 51),
	PanelInner = rgb(36, 50, 70),
	Active = rgb(98, 234, 212),
	Text = rgb(245, 247, 251),
	TextMuted = rgb(184, 198, 216),
	Track = rgb(15, 22, 34),
	Knob = rgb(245, 247, 251),
	Dim = rgb(4, 8, 16),
	ToggleOff = rgb(58, 72, 90),
	Danger = rgb(255, 140, 128),
	DamageNumber = rgb(255, 236, 160),
} :: OptionsColors

return ColorConstants
