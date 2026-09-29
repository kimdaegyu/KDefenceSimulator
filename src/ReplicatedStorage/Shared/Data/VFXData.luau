--!strict
-- GPT Work sheets -> Rojo StringValues -> existing CsvParser. Never reads/writes XLSX at runtime.
local Shared = script.Parent.Parent
local Enums = require(Shared:WaitForChild("Enums"))
local CsvParser = require(Shared:WaitForChild("CsvParser"))
local AuraData = require(script.Parent:WaitForChild("AuraData"))
local TableFolder = Shared:WaitForChild("Table")

export type Element = { ColorHex: string, AccentColorHex: string, Color: Color3, AccentColor: Color3 }
export type Particle = {
	ElementType: Enums.ElementType, ParticleTextureAssetId: string,
	LifetimeMin: number, LifetimeMax: number, SpeedMin: number, SpeedMax: number,
	SizeStart: number, SizeEnd: number, TransparencyStart: number, TransparencyEnd: number,
	RotationMin: number, RotationMax: number, RotSpeedMin: number, RotSpeedMax: number,
	AccelerationY: number, Drag: number, SpreadAngleX: number, SpreadAngleY: number, LightEmission: number,
}
export type Projectile = {
	ParticlePresetId: string, ParticleRate: number, CoreMaterial: Enum.Material, CoreTransparency: number,
	TrailEnabled: boolean, TrailTextureAssetId: string, TrailLifetime: number,
	TrailTransparencyStart: number, TrailTransparencyEnd: number,
	TrailWidthStart: number, TrailWidthEnd: number, TrailLightEmission: number,
}
export type Impact = { ParticlePresetId: string, BurstCount: number }
export type Area = {
	GroundTextureAssetId: string, Duration: number, StartScale: number, EndScale: number,
	GroundTransparencyStart: number, GroundTransparencyEnd: number, ParticlePresetId: string, BurstCount: number,
}
export type UnitFlash = {
	HighlightFillTransparency: number, HighlightOutlineTransparency: number,
	FlashDuration: number, PulseInterval: number, StartBurstPresetId: string, StartBurstCount: number,
}
export type Aura = { ParticlePresetId: string, Rate: number, OffsetY: number }
export type Quality = { ParticleRateMultiplier: number, BurstCountMultiplier: number }

-- s=required string, a=optional asset string, c=color, e=element, m=material,
-- n=finite signed, >=nonnegative, +=positive, u=0..1, i=nonnegative integer, b=0/1, d=0..180.
local SCHEMAS: { [string]: { [string]: string } } = {
	Element = { ColorHex = "c", AccentColorHex = "c" },
	Particle = {
		ElementType = "e", ParticleTextureAssetId = "a", LifetimeMin = "+", LifetimeMax = "+",
		SpeedMin = ">", SpeedMax = ">", SizeStart = ">", SizeEnd = ">",
		TransparencyStart = "u", TransparencyEnd = "u", RotationMin = "n", RotationMax = "n",
		RotSpeedMin = "n", RotSpeedMax = "n", AccelerationY = "n", Drag = ">",
		SpreadAngleX = "d", SpreadAngleY = "d", LightEmission = "u",
	},
	Projectile = {
		ParticlePresetId = "s", ParticleRate = ">", CoreMaterial = "m", CoreTransparency = "u",
		TrailEnabled = "b", TrailTextureAssetId = "a", TrailLifetime = ">", TrailTransparencyStart = "u",
		TrailTransparencyEnd = "u", TrailWidthStart = ">", TrailWidthEnd = ">", TrailLightEmission = "u",
	},
	Impact = { ParticlePresetId = "s", BurstCount = "i" },
	Area = {
		GroundTextureAssetId = "a", Duration = "+", StartScale = "+", EndScale = "+",
		GroundTransparencyStart = "u", GroundTransparencyEnd = "u", ParticlePresetId = "s", BurstCount = "i",
	},
	UnitFlash = {
		HighlightFillTransparency = "u", HighlightOutlineTransparency = "u", FlashDuration = "+",
		PulseInterval = "+", StartBurstPresetId = "s", StartBurstCount = "i",
	},
	Aura = { ParticlePresetId = "s", Rate = ">", OffsetY = "n" },
	AuraBinding = { ElementType = "e" },
	Quality = { ParticleRateMultiplier = ">", BurstCountMultiplier = ">" },
}

local function parse(value: string?, kind: string, context: string): any
	assert(value ~= nil and (value ~= "" or kind == "a"), `[VFXData] Missing {context}`)
	local text = value :: string
	if kind == "a" then
		assert(text == "" or string.match(text, "^%d+$") ~= nil, `[VFXData] Invalid asset {context}`)
		return text -- Preserve large asset IDs exactly.
	elseif kind == "s" then
		return text
	elseif kind == "c" then
		assert(#text == 7 and string.match(text, "^#%x+$") ~= nil, `[VFXData] Invalid color {context}`)
		return text
	elseif kind == "e" then
		local element = Enums.parseElementType(text)
		assert(element ~= nil, `[VFXData] Invalid ElementType {context}: {text}`)
		return element
	elseif kind == "m" then
		local material = (Enum.Material :: any)[text]
		assert(material ~= nil, `[VFXData] Invalid material {context}: {text}`)
		return material
	end
	local number = tonumber(text)
	assert(number ~= nil and number == number and math.abs(number) < math.huge, `[VFXData] Invalid number {context}`)
	local n = number :: number
	assert(kind == "n" or n >= 0, `[VFXData] Negative {context}`)
	assert(kind ~= "+" or n > 0, `[VFXData] Expected positive {context}`)
	assert(kind ~= "u" or n <= 1, `[VFXData] Expected 0..1 {context}`)
	assert(kind ~= "d" or n <= 180, `[VFXData] Expected 0..180 {context}`)
	assert(kind ~= "i" or n % 1 == 0, `[VFXData] Expected integer {context}`)
	assert(kind ~= "b" or n == 0 or n == 1, `[VFXData] Expected 0/1 {context}`)
	return if kind == "b" then n == 1 else n
end

local function load(name: string): { [string]: any }
	local sheetName = if name == "Quality" then "VFXQualityDataSheet"
		elseif name == "AuraBinding" then "AuraVFXBindingDataSheet"
		elseif name == "Element" then "ElementDataSheet"
		else name .. "VFXDataSheet"
	local source = TableFolder:WaitForChild(sheetName, 10)
	assert(source ~= nil and source:IsA("StringValue"), `[VFXData] Missing StringValue {sheetName}; run sync-data.ps1`)
	local result: { [string]: any } = {}
	for _, raw in CsvParser.parse((source :: StringValue).Value) do
		local id = raw.Id
		assert(id ~= nil and id ~= "" and result[id] == nil, `[VFXData] Missing/duplicate Id in {sheetName}: {id}`)
		if name == "Quality" then
			assert(Enums.parseVFXQuality(id) ~= nil, `[VFXData] Invalid quality {id}`)
		elseif name == "AuraBinding" then
			assert(Enums.parseAuraType(id) ~= nil and AuraData.Auras[id :: Enums.AuraType] ~= nil, `[VFXData] Invalid Aura binding {id}`)
		elseif name ~= "Particle" then
			assert(Enums.parseElementType(id) ~= nil, `[VFXData] Invalid Element Id {id}`)
		end
		local row: { [string]: any } = {}
		for field, kind in SCHEMAS[name] do
			row[field] = parse(raw[field], kind, `{sheetName}.{id}.{field}`)
		end
		result[id] = row
	end
	return result
end

local VFXData = {
	Element = (load("Element") :: any) :: { [Enums.ElementType]: Element },
	Particle = (load("Particle") :: any) :: { [string]: Particle },
	Projectile = (load("Projectile") :: any) :: { [Enums.ElementType]: Projectile },
	Impact = (load("Impact") :: any) :: { [Enums.ElementType]: Impact },
	Area = (load("Area") :: any) :: { [Enums.ElementType]: Area },
	UnitFlash = (load("UnitFlash") :: any) :: { [Enums.ElementType]: UnitFlash },
	Aura = (load("Aura") :: any) :: { [Enums.ElementType]: Aura },
	AuraBinding = (load("AuraBinding") :: any) :: { [Enums.AuraType]: { ElementType: Enums.ElementType } },
	Quality = (load("Quality") :: any) :: { [Enums.VFXQuality]: Quality },
}

for id, row in VFXData.Element do
	row.Color = Color3.fromHex(row.ColorHex)
	row.AccentColor = Color3.fromHex(row.AccentColorHex)
end
for id, row in VFXData.Particle do
	assert(VFXData.Element[row.ElementType] ~= nil, `[VFXData] Missing Element for particle {id}`)
	assert(row.LifetimeMin <= row.LifetimeMax and row.SpeedMin <= row.SpeedMax
		and row.RotationMin <= row.RotationMax and row.RotSpeedMin <= row.RotSpeedMax, `[VFXData] Invalid Min/Max {id}`)
end
for _, element in Enums.AllElementTypes do
	local typedElement: Enums.ElementType = element :: Enums.ElementType
	assert(VFXData.Element[typedElement] ~= nil, `[VFXData] Missing Element {typedElement}`)
	for _, name in { "Projectile", "Impact", "Area", "UnitFlash", "Aura" } do
		local row = (VFXData :: any)[name][typedElement]
		assert(row ~= nil, `[VFXData] Missing {name}.{typedElement}`)
		local presetId = row.ParticlePresetId or row.StartBurstPresetId
		local particle = VFXData.Particle[presetId]
		assert(particle ~= nil and particle.ElementType == typedElement, `[VFXData] Invalid particle FK {name}.{typedElement}`)
	end
	assert(VFXData.Aura[typedElement].OffsetY == VFXData.Aura[Enums.ElementTypes.None].OffsetY, "[VFXData] Aura OffsetY must be shared")
end
for _, auraType in Enums.AuraType do
	assert(VFXData.AuraBinding[auraType :: Enums.AuraType] ~= nil, `[VFXData] Missing Aura binding {auraType}`)
end
for _, quality in Enums.AllVFXQualities do
	assert(VFXData.Quality[quality :: Enums.VFXQuality] ~= nil, `[VFXData] Missing quality {quality}`)
end

return VFXData
