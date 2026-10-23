--!strict
--[[
	GachaRevealController (Client)
	역할: 서버가 유닛으로 지급한 항목만 등급 연출로 한 번에 하나씩 보여 줍니다.
	      추첨, 티켓 소모, 지급은 하지 않습니다. 시간·입자·배율·사운드 키는 Config 한곳입니다.
]]

local ContentProvider = game:GetService("ContentProvider")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local GradeData = require(Data:WaitForChild("GradeData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local UIImageUtil = require(Util:WaitForChild("UIImageUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitPortraitUtil = require(Util:WaitForChild("UnitPortraitUtil"))

export type RevealUnit = {
	UnitId: number,
	-- 미리보기에서만 유닛 데이터 등급 대신 사용합니다.
	Grade: Enums.Grade?,
}

type GradeProfile = {
	Particles: number,
	ColorShift: boolean,
	Burst: boolean,
}

type Stage = {
	Panel: Frame,
	Portal: ImageLabel,
	Glow: ImageLabel,
	GlowScale: UIScale,
	Burst: ImageLabel,
	BurstScale: UIScale,
	Wash: Frame,
	SparkleLayer: Frame,
	Portrait: ImageLabel,
	PortraitScale: UIScale,
	NameLabel: TextLabel,
	GradeLabel: TextLabel,
	NewBadge: TextLabel,
	ProgressLabel: TextLabel,
	CaptionLabel: TextLabel,
	SkipButton: TextButton,
	SkipAllButton: TextButton,
}

local Keys = LocalizationKeys.UI.Gacha
local WHITE = Color3.new(1, 1, 1)
local SCREEN_PURPLE = Color3.fromRGB(48, 38, 63)
local CONTINUE_ENABLED = Color3.fromRGB(118, 91, 159)
local CONTINUE_DISABLED = Color3.fromRGB(78, 66, 104)
local MAX_PORTRAIT = 420

-- Steps 값이 등급 연출의 각 단계 시간입니다.
local GachaRevealController = {}

GachaRevealController.Config = {
	MaxParticles = 300,
	ParticleSizeScale = 4.8,
	RareParticleCount = 100,
	ParticleSpawnWindow = 1,
	EpicRainCount = 300,
	RainSpawnWindow = 1.5,
	MaxPortrait = MAX_PORTRAIT,
	PortalSpinSeconds = 9,
	WashTransparency = 0.84,
	BurstTransparency = 0.28,
	Steps = {
		Gather = 1.2,
		Particles = 1.5,
		ColorShift = 0.35,
		ColorHold = 1.15,
		Burst = 2,
		Portrait = (1 / 3) / 0.7,
		CardHold = 0.5,
		CardFade = 0.3,
	},
	Reduced = {
		Particles = 2,
		WashTransparency = 0.93,
	},
	Grades = {
		Common = {
			Particles = 0,
			ColorShift = false,
			Burst = false,
		} :: GradeProfile,
		Rare = {
			Particles = 10,
			ColorShift = false,
			Burst = false,
		} :: GradeProfile,
		Epic = {
			Particles = 12,
			ColorShift = true,
			Burst = false,
		} :: GradeProfile,
		Legendary = {
			Particles = 14,
			ColorShift = true,
			Burst = true,
		} :: GradeProfile,
	} :: { [string]: GradeProfile },
}

local activeToken = 0
local continueRequested = false
local acceptContinue = false
local finishedCallback: (() -> ())? = nil
local stage: Stage? = nil
local sparkles: { ImageLabel } = {}
local tweens: { Tween } = {}
local burstTweens: { Tween } = {}
local portalTween: Tween? = nil
local portraitFullSize: UDim2? = nil
local boundPanel: Frame? = nil
local effectsReady = true
local warned = false

local function warnOnce(message: string)
	if warned then
		return
	end
	warned = true
	warn(message)
end

local function text(key: string): string
	return Localization.getTextAsync(key, nil, nil)
end

local function gradeColor(gradeId: Enums.Grade): Color3
	local grade = GradeData.getGrade(gradeId)
	if grade == nil then
		return Color3.fromRGB(114, 168, 222)
	end
	return grade.Color
end

local function profileFor(gradeId: Enums.Grade, reduced: boolean): GradeProfile
	local config = GachaRevealController.Config
	local base = config.Grades[gradeId] or config.Grades.Epic
	if not reduced or base.Particles <= 0 then
		return base
	end
	local copy = table.clone(base)
	copy.Particles = math.min(config.Reduced.Particles, base.Particles)
	return copy
end

local missedStageSfx: { [string]: boolean } = {}

local function playStage(key: Enums.SoundKey)
	local ok, played = pcall(function()
		return SoundManager.playSfx(key)
	end)
	if ok and played == true then
		return
	end
	if missedStageSfx[key] == true then
		return
	end
	missedStageSfx[key] = true
	if not ok then
		warn(`[GachaReveal] {key} 재생 중 오류: {played}`)
		return
	end
	warn(`[GachaReveal] {key} 가 재생되지 않았습니다. Output의 [SoundManager] 경고를 확인하세요.`)
end

local function stopTweens()
	for _, tween in tweens do
		tween:Cancel()
	end
	table.clear(tweens)
end

local function stopBurst()
	for _, tween in burstTweens do
		tween:Cancel()
	end
	table.clear(burstTweens)
end

local function track(instance: Instance, info: TweenInfo, goal: { [string]: any }): Tween
	local tween = TweenService:Create(instance, info, goal)
	table.insert(tweens, tween)
	tween:Play()
	return tween
end

local function trackBurst(instance: Instance, info: TweenInfo, goal: { [string]: any })
	local tween = TweenService:Create(instance, info, goal)
	table.insert(burstTweens, tween)
	tween:Play()
end

local function waitSeconds(seconds: number, token: number): boolean
	local elapsed = 0
	while elapsed < seconds do
		if token ~= activeToken then
			return false
		end
		local dt = RunService.Heartbeat:Wait()
		elapsed += dt
	end
	return token == activeToken
end

local function preloadPortrait(image: ImageLabel)
	if image.Image == "" or image.IsLoaded then
		return
	end
	local content = image.Image
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync({ content })
		end)
	end)
end

local function waitForPortrait(image: ImageLabel, token: number): boolean
	if image.Image == "" or image.IsLoaded then
		return token == activeToken
	end
	local content = image.Image
	local done = false
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync({ content })
		end)
		done = true
	end)
	local elapsed = 0
	while token == activeToken and not done and not image.IsLoaded and elapsed < 5 do
		elapsed += RunService.Heartbeat:Wait()
	end
	return token == activeToken
end

local function paint(image: ImageLabel, key: string, color: Color3): boolean
	if not effectsReady then
		image.Visible = false
		return false
	end
	local applied = UIImageUtil.apply(image, key)
	if not applied then
		image.Visible = false
		return false
	end
	image.ImageColor3 = color
	image.Visible = true
	image.ScaleType = Enum.ScaleType.Fit
	return true
end

local function ensureSparkles(layer: Frame)
	local needed = GachaRevealController.Config.MaxParticles
	if #sparkles > 0 and sparkles[1].Parent ~= layer then
		table.clear(sparkles)
	end
	for index = #sparkles + 1, needed do
		local image = Instance.new("ImageLabel")
		image.Name = `Sparkle{index}`
		image.Active = false
		image.AnchorPoint = Vector2.new(0.5, 0.5)
		image.BackgroundTransparency = 1
		image.BorderSizePixel = 0
		image.Position = UDim2.fromScale(0.5, 0.5)
		image.Size = UDim2.fromOffset(28, 28)
		image.Visible = false
		image.ZIndex = 6
		image.Parent = layer
		sparkles[index] = image
	end
end

local function hideSparkles()
	for _, spark in sparkles do
		spark.Visible = false
		spark.ImageTransparency = 1
	end
end

local function hideCaptions(current: Stage)
	current.CaptionLabel.Visible = false
	current.CaptionLabel.Text = ""
	current.ProgressLabel.Visible = false
	current.ProgressLabel.Text = ""
	current.GradeLabel.Visible = false
	current.GradeLabel.Text = ""
	current.NewBadge.Visible = false
	current.NewBadge.Text = ""
end

local function nameStroke(label: TextLabel): UIStroke
	local existing = label:FindFirstChild("NameStroke")
	if existing ~= nil and existing:IsA("UIStroke") then
		return existing
	end
	local stroke = Instance.new("UIStroke")
	stroke.Name = "NameStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	stroke.Thickness = 3.6
	stroke.Parent = label
	return stroke
end

local PORTRAIT_STROKE_THICKNESS = 7.2 * 0.7

local function portraitStroke(image: ImageLabel): UIStroke
	local existing = image:FindFirstChild("PortraitStroke")
	if existing ~= nil and existing:IsA("UIStroke") then
		return existing
	end
	local stroke = Instance.new("UIStroke")
	stroke.Name = "PortraitStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	stroke.Thickness = PORTRAIT_STROKE_THICKNESS
	stroke.Parent = image
	return stroke
end

local function setContinueEnabled(button: TextButton, enabled: boolean)
	button.Active = enabled
	button.Selectable = enabled
	button.Interactable = enabled
	button.AutoButtonColor = false
	button.BackgroundColor3 = if enabled then CONTINUE_ENABLED else CONTINUE_DISABLED
	button.TextTransparency = if enabled then 0 else 0.35
end

local hideCardCover: (ImageLabel) -> ()

local function resetStage(current: Stage)
	stopTweens()
	stopBurst()
	hideSparkles()
	current.Glow.ImageColor3 = WHITE
	current.Glow.ImageTransparency = 1
	current.Glow.Visible = false
	current.GlowScale.Scale = 0.2
	current.Portal.ImageTransparency = 1
	current.Portal.Visible = false
	current.Burst.ImageTransparency = 1
	current.Burst.Visible = false
	current.BurstScale.Scale = 0.15
	current.Wash.BackgroundTransparency = 1
	current.Portrait.ImageTransparency = 1
	current.Portrait.Rotation = 0
	current.PortraitScale.Scale = 0.34
	hideCardCover(current.Portrait)
	if portraitFullSize ~= nil then
		current.Portrait.Size = portraitFullSize
	end
	current.NameLabel.Text = ""
	current.NameLabel.TextTransparency = 1
	local stroke = nameStroke(current.NameLabel)
	stroke.Transparency = 1
	stroke.Color = WHITE
	local border = portraitStroke(current.Portrait)
	border.Transparency = 1
	hideCaptions(current)
	current.SkipButton.Visible = false
	current.SkipAllButton.Visible = false
end

local function applyPortrait(image: ImageLabel, unitId: number): boolean
	local applied = UnitPortraitUtil.apply(image, unitId)
	if not applied then
		applied = UnitIconUtil.apply(image, unitId)
	end
	if not applied then
		image.Image = ""
		image.ImageTransparency = 1
		return false
	end
	image.ScaleType = Enum.ScaleType.Fit
	image.ImageColor3 = WHITE
	-- UnitPortraitUtil 은 패딩을 뺀 252x252 만 반환합니다. 여기서 다시 줄이지 않습니다.
	return true
end

local function showCardBack(image: ImageLabel): boolean
	local applied = UIImageUtil.apply(image, "summon-card-back")
	if not applied then
		return false
	end
	image.ImageColor3 = WHITE
	image.ScaleType = Enum.ScaleType.Stretch
	return true
end

local CARD_BACK_COVER_SCALE = 1.65

local function cardCover(portrait: ImageLabel): ImageLabel
	portrait.ClipsDescendants = false
	local existing = portrait:FindFirstChild("CardCover")
	local cover = if existing ~= nil and existing:IsA("ImageLabel") then existing else Instance.new("ImageLabel")
	if cover.Parent ~= portrait then
		cover.Name = "CardCover"
		cover.Active = false
		cover.BackgroundTransparency = 1
		cover.BorderSizePixel = 0
		cover.Visible = false
		cover.Parent = portrait
	end
	cover.AnchorPoint = Vector2.new(0.5, 0.5)
	cover.Position = UDim2.fromScale(0.5, 0.5)
	cover.Size = UDim2.fromScale(CARD_BACK_COVER_SCALE, CARD_BACK_COVER_SCALE)
	cover.ZIndex = portrait.ZIndex + 1
	return cover
end

function hideCardCover(portrait: ImageLabel)
	local cover = portrait:FindFirstChild("CardCover")
	if cover ~= nil and cover:IsA("ImageLabel") then
		cover.Visible = false
		cover.ImageTransparency = 1
	end
end

local function unitGrade(entry: RevealUnit): Enums.Grade
	if entry.Grade ~= nil then
		return entry.Grade
	end
	local unit = UnitData.getUnit(entry.UnitId)
	if unit == nil then
		return Enums.Grade.Common
	end
	return unit.Grade
end

local function unitName(unitId: number): string
	local unit = UnitData.getUnit(unitId)
	if unit == nil then
		return Localization.getTextAsync(Keys.UnnamedUnit, nil, { id = tostring(unitId) })
	end
	local resolved = UnitData.getLocalizedName(unitId)
	if resolved == nil or resolved == "" or resolved == unit.NameKey then
		return Localization.getTextAsync(Keys.UnnamedUnit, nil, { id = tostring(unitId) })
	end
	return resolved
end

local function growSpark(spark: ImageLabel, size: number, delay: number, duration: number)
	local span = if duration > 0 then math.clamp(delay / duration, 0, 1) else 1
	local startScale = 1 + 11 * span
	spark.Size = UDim2.fromOffset(size * startScale, size * startScale)
	local remain = duration - delay
	if remain <= 0.05 then
		spark.Size = UDim2.fromOffset(size * 12, size * 12)
		return
	end
	track(spark, TweenInfo.new(remain, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, delay), {
		Size = UDim2.fromOffset(size * 12, size * 12),
	})
end

local function emitParticles(count: number, color: Color3, reduced: boolean, origin: UDim2, duration: number, distance: number)
	local size = (if reduced then 16 else 30) * GachaRevealController.Config.ParticleSizeScale
	for index, spark in sparkles do
		local visible = index <= count
		spark.Visible = visible
		if not visible then
			continue
		end
		if not paint(spark, "summon-sparkle-neutral", color) then
			spark.Visible = false
			continue
		end
		local angle = ((index - 1) / math.max(count, 1)) * math.pi * 2
		local spin = 360 * (2 + math.random() * 3)
		local delay = math.random() * math.min(GachaRevealController.Config.ParticleSpawnWindow, duration)
		local travel = math.max(0.2, duration - delay)
		spark.ImageTransparency = 1
		spark.Position = origin
		growSpark(spark, size, delay, duration)
		spark.Rotation = math.deg(angle)
		local move = TweenInfo.new(travel, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, delay)
		track(spark, TweenInfo.new(math.min(0.12, travel), Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, delay), {
			ImageTransparency = 0,
		})
		track(spark, move, {
			Position = origin + UDim2.fromOffset(math.cos(angle) * distance, math.sin(angle) * distance),
		})
		track(spark, TweenInfo.new(travel, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, delay), {
			Rotation = math.deg(angle) + spin * (travel / duration),
		})
	end
end

local function emitRain(layer: Frame, count: number, color: Color3, duration: number)
	local width = math.max(layer.AbsoluteSize.X, 1)
	local height = math.max(layer.AbsoluteSize.Y, 1)
	local size = math.clamp(math.floor(math.min(width, height) * 0.055), 36, 72) * 1.12
	for index, spark in sparkles do
		local visible = index <= count
		spark.Visible = visible
		if not visible then
			continue
		end
		if not paint(spark, "summon-sparkle-neutral", color) then
			spark.Visible = false
			continue
		end
		local x = math.random() * width
		local startY = -height * 0.2 + math.random() * height
		local speed = (0.55 + math.random() * 1.2) * 0.49
		local delay = math.random() * math.min(GachaRevealController.Config.RainSpawnWindow, duration)
		local travel = math.max(0.2, duration - delay)
		local span = travel / duration
		spark.AnchorPoint = Vector2.new(0.5, 0.5)
		spark.Position = UDim2.fromOffset(x, startY)
		growSpark(spark, size, delay, duration)
		spark.ImageTransparency = 1
		spark.Rotation = math.random(0, 359)
		local direction = if math.random() < 0.5 then -1 else 1
		local spin = direction * (160 + math.random() * 520) * span
		track(spark, TweenInfo.new(math.min(0.12, travel), Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, delay), {
			ImageTransparency = 0,
		})
		track(spark, TweenInfo.new(travel, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, delay), {
			Position = UDim2.fromOffset(x, startY + height * speed * span),
			Rotation = spark.Rotation + spin,
		})
	end
end

local function finish(token: number)
	if token ~= activeToken then
		return
	end
	local callback = finishedCallback
	finishedCallback = nil
	activeToken += 1
	stopTweens()
	if portalTween ~= nil then
		portalTween:Cancel()
		portalTween = nil
	end
	if stage ~= nil then
		resetStage(stage)
		stage.Panel.Visible = false
	end
	if callback ~= nil then
		callback()
	end
end

local function hideChoices(current: Stage)
	current.SkipButton.Visible = false
	current.SkipAllButton.Visible = false
	setContinueEnabled(current.SkipButton, false)
end

local function showChoices(current: Stage, hasMore: boolean)
	current.SkipButton.Visible = true
	setContinueEnabled(current.SkipButton, true)
	current.SkipAllButton.Visible = hasMore
	current.SkipAllButton.Active = hasMore
	local actions = current.SkipButton.Parent
	if actions ~= nil then
		local list = actions:FindFirstChildOfClass("UIListLayout")
		if list ~= nil then
			list.HorizontalAlignment = if hasMore then Enum.HorizontalAlignment.Center else Enum.HorizontalAlignment.Right
		end
	end
end

local function coverLength(panel: Frame): number
	local area = panel.AbsoluteSize
	local width = if area.X > 2 then area.X else 1280
	local height = if area.Y > 2 then area.Y else 720
	return math.ceil(math.sqrt(width * width + height * height))
end

local function imageScale(parent: Instance, name: string): UIScale
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing:IsA("UIScale") then
		return existing
	end
	local created = Instance.new("UIScale")
	created.Name = name
	created.Parent = parent
	return created
end

local function prepareCover(image: ImageLabel, cover: number)
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.fromScale(0.5, 0.5)
	image.Size = UDim2.fromOffset(cover, cover)
	local constraint = image:FindFirstChildOfClass("UISizeConstraint")
	if constraint ~= nil then
		constraint.MaxSize = Vector2.new(cover, cover)
	end
end

local function playUnit(current: Stage, entry: RevealUnit, index: number, total: number, token: number): boolean
	local reduced = SettingsController.getEffective().ReducedVFX
	local gradeId = unitGrade(entry)
	local color = gradeColor(gradeId)
	local spec = profileFor(gradeId, reduced)
	local steps = GachaRevealController.Config.Steps
	local config = GachaRevealController.Config
	continueRequested = false
	acceptContinue = false
	resetStage(current)
	hideCaptions(current)
	hideChoices(current)
	local portraitReady = applyPortrait(current.Portrait, entry.UnitId)
	current.Portrait.ImageTransparency = 1
	current.PortraitScale.Scale = 0.08
	if portraitReady then
		preloadPortrait(current.Portrait)
	end

	local function alive(): boolean
		return token == activeToken
	end

	paint(current.Glow, "summon-glow-neutral", WHITE)
	local cover = coverLength(current.Panel)
	local portalScale = imageScale(current.Portal, "PortalScale")
	prepareCover(current.Glow, cover)
	prepareCover(current.Portal, cover)
	local portalShown = paint(current.Portal, "summon-portal-ring", WHITE)
	current.Glow.ImageTransparency = 0.55
	current.GlowScale.Scale = 0.12
	current.Portal.ImageTransparency = if portalShown then 0.35 else 1
	current.Portal.Visible = portalShown
	portalScale.Scale = 0.12
	current.Portal.Rotation = 0
	track(current.Glow, TweenInfo.new(steps.Gather, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		ImageTransparency = 0.18,
	})
	track(current.GlowScale, TweenInfo.new(steps.Gather, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Scale = 1.8,
	})
	if portalShown then
		track(portalScale, TweenInfo.new(steps.Gather, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Scale = 1.8,
		})
		track(current.Portal, TweenInfo.new(steps.Gather, Enum.EasingStyle.Linear, Enum.EasingDirection.Out), {
			Rotation = 120,
		})
	end
	playStage(Enums.SoundKey.GachaGather)
	if not waitSeconds(steps.Gather, token) then
		return false
	end
	current.Glow.Visible = false
	current.Glow.ImageTransparency = 1
	current.Portal.Visible = false
	current.Portal.ImageTransparency = 1

	if spec.Particles > 0 then
		playStage(Enums.SoundKey.GachaParticles)
		ensureSparkles(current.SparkleLayer)
		local count = math.min(config.RareParticleCount, #sparkles)
		local area = current.Panel.AbsoluteSize
		local reach = math.max(area.X, area.Y) * (if reduced then 0.42 else 0.55)
		if reach < 160 then
			reach = if reduced then 320 else 720
		end
		emitParticles(count, gradeColor(Enums.Grade.Rare), reduced, UDim2.fromScale(0.5, 0.5), steps.Particles, reach)
		if not waitSeconds(steps.Particles, token) then
			return false
		end
		hideSparkles()
	end

	if spec.ColorShift then
		playStage(Enums.SoundKey.GachaRain)
		local epicColor = gradeColor(Enums.Grade.Epic)
		current.Glow.Visible = effectsReady
		current.Glow.ImageColor3 = epicColor
		current.Glow.ImageTransparency = 0.82
		current.GlowScale.Scale = 0.4
		current.Wash.BackgroundColor3 = epicColor
		local wash = if reduced then config.Reduced.WashTransparency else config.WashTransparency
		track(current.Wash, TweenInfo.new(steps.ColorShift, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = wash,
		})
		ensureSparkles(current.SparkleLayer)
		local rainCount = math.min(config.EpicRainCount, #sparkles)
		emitRain(current.SparkleLayer, rainCount, epicColor, steps.ColorShift + steps.ColorHold)
		if not waitSeconds(steps.ColorShift, token) or not waitSeconds(steps.ColorHold, token) then
			return false
		end
		hideSparkles()
	end

	if spec.Burst then
		playStage(Enums.SoundKey.GachaBurst)
		local legendaryColor = gradeColor(Enums.Grade.Legendary)
		current.Glow.ImageColor3 = legendaryColor
		if paint(current.Burst, "summon-burst-neutral", legendaryColor) then
			current.Burst.ImageTransparency = if reduced then 0.72 else config.BurstTransparency
			current.BurstScale.Scale = 0.2
			trackBurst(current.Burst, TweenInfo.new(steps.Burst, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				ImageTransparency = 1,
			})
			trackBurst(current.BurstScale, TweenInfo.new(steps.Burst, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Scale = if reduced then 1.15 else 1.8,
			})
		end
		if not waitSeconds(steps.Burst, token) then
			return false
		end
	end

	if not alive() then
		return false
	end

	stopTweens()
	hideSparkles()
	if current.Portrait.Size.X.Offset > 1 or current.Portrait.Size.X.Scale > 0.05 then
		portraitFullSize = current.Portrait.Size
	end
	local named = current.Portrait.Image ~= ""
	if not named then
		named = applyPortrait(current.Portrait, entry.UnitId)
	end
	local cover = cardCover(current.Portrait)
	local backShown = showCardBack(cover)
	cover.Visible = backShown
	cover.ImageTransparency = if backShown then 0 else 1
	current.Portrait.ImageTransparency = 1
	current.PortraitScale.Scale = 0.08
	local border = portraitStroke(current.Portrait)
	border.Color = color
	border.Thickness = PORTRAIT_STROKE_THICKNESS
	border.Transparency = 1
	if named and not waitForPortrait(current.Portrait, token) then
		return false
	end
	if backShown and not waitForPortrait(cover, token) then
		return false
	end
	if not alive() then
		return false
	end
	if backShown or named then
		current.Portrait.ImageTransparency = if named then 0 else 1
		current.PortraitScale.Scale = 0.08
		current.Portrait.Rotation = -360
		border.Transparency = 1
		local grow = TweenInfo.new(steps.Portrait, Enum.EasingStyle.Exponential, Enum.EasingDirection.In)
		track(current.PortraitScale, grow, {
			Scale = 1,
		})
		track(current.Portrait, grow, {
			Rotation = 0,
		})
		playStage(Enums.SoundKey.GachaPortrait)
		if not waitSeconds(steps.Portrait, token) then
			return false
		end
		if backShown then
			if not waitSeconds(steps.CardHold, token) then
				return false
			end
			track(cover, TweenInfo.new(steps.CardFade, Enum.EasingStyle.Linear), {
				ImageTransparency = 1,
			})
			if not waitSeconds(steps.CardFade, token) then
				return false
			end
			hideCardCover(current.Portrait)
		end
		border.Transparency = if named then 0 else 1
	end

	current.NameLabel.Text = unitName(entry.UnitId)
	current.NameLabel.TextColor3 = WHITE
	current.NameLabel.TextTransparency = 0
	local stroke = nameStroke(current.NameLabel)
	stroke.Color = color
	stroke.Transparency = 0
	showChoices(current, index < total)
	acceptContinue = true
	while alive() and not continueRequested do
		RunService.Heartbeat:Wait()
	end
	acceptContinue = false
	continueRequested = false
	hideChoices(current)
	return alive()
end

local function run(entries: { RevealUnit }, token: number)
	local current = stage
	if current == nil then
		finish(token)
		return
	end
	for index, entry in entries do
		if token ~= activeToken then
			return
		end
		local continued = playUnit(current, entry, index, #entries, token)
		if not continued then
			return
		end
	end
	finish(token)
end

local function findLabel(parent: Instance, name: string): TextLabel?
	local child = parent:FindFirstChild(name)
	if child ~= nil and child:IsA("TextLabel") then
		return child
	end
	return nil
end

local function findImage(parent: Instance, name: string): ImageLabel?
	local child = parent:FindFirstChild(name)
	if child ~= nil and child:IsA("ImageLabel") then
		return child
	end
	return nil
end

local function findButton(parent: Instance, name: string): TextButton?
	local child = parent:FindFirstChild(name, true)
	if child ~= nil and child:IsA("TextButton") then
		return child
	end
	return nil
end

local function readStage(panel: Frame): Stage?
	local portal = findImage(panel, "Portal")
	local glow = findImage(panel, "Glow")
	local burst = findImage(panel, "Burst")
	local wash = panel:FindFirstChild("Wash")
	local sparkleLayer = panel:FindFirstChild("SparkleLayer")
	local portrait = findImage(panel, "Portrait")
	local portraitScale = if portrait ~= nil then portrait:FindFirstChild("PortraitScale") else nil
	local glowScale = if glow ~= nil then glow:FindFirstChild("GlowScale") else nil
	local burstScale = if burst ~= nil then burst:FindFirstChild("BurstScale") else nil
	local nameLabel = findLabel(panel, "NameLabel")
	local gradeLabel = findLabel(panel, "GradeLabel")
	local newBadge = findLabel(panel, "NewBadge")
	local progress = findLabel(panel, "ProgressLabel")
	local caption = findLabel(panel, "CaptionLabel")
	local skipButton = findButton(panel, "SkipButton")
	local skipAllButton = findButton(panel, "SkipAllButton")
	if portal == nil or glow == nil or burst == nil or wash == nil or not wash:IsA("Frame") then
		return nil
	end
	if sparkleLayer == nil or not sparkleLayer:IsA("Frame") or portrait == nil then
		return nil
	end
	if portraitScale == nil or not portraitScale:IsA("UIScale") then
		return nil
	end
	if glowScale == nil or not glowScale:IsA("UIScale") or burstScale == nil or not burstScale:IsA("UIScale") then
		return nil
	end
	if nameLabel == nil or gradeLabel == nil or newBadge == nil or progress == nil or caption == nil then
		return nil
	end
	if skipButton == nil or skipAllButton == nil then
		return nil
	end
	return {
		Panel = panel,
		Portal = portal,
		Glow = glow,
		GlowScale = glowScale,
		Burst = burst,
		BurstScale = burstScale,
		Wash = wash,
		SparkleLayer = sparkleLayer,
		Portrait = portrait,
		PortraitScale = portraitScale,
		NameLabel = nameLabel,
		GradeLabel = gradeLabel,
		NewBadge = newBadge,
		ProgressLabel = progress,
		CaptionLabel = caption,
		SkipButton = skipButton,
		SkipAllButton = skipAllButton,
	}
end

local function hideLooseCaptions(panel: Frame)
	for _, name in { "CaptionLabel", "ProgressLabel", "GradeLabel", "NewBadge" } do
		local label = panel:FindFirstChild(name)
		if label ~= nil and label:IsA("GuiObject") then
			label.Visible = false
		end
		if label ~= nil and label:IsA("TextLabel") then
			label.Text = ""
		end
	end
end

local HERO_ASPECT = 1016 / 677
local HERO_RECT_INSET = 2

local function applyRevealBackdrop(panel: Frame)
	local backdrop = panel:FindFirstChild("HeroBackdrop")
	if backdrop == nil or not backdrop:IsA("ImageLabel") then
		local created = Instance.new("ImageLabel")
		created.Name = "HeroBackdrop"
		created.Active = false
		created.BackgroundTransparency = 1
		created.BorderSizePixel = 0
		created.AnchorPoint = Vector2.new(0.5, 0.5)
		created.Position = UDim2.fromScale(0.5, 0.5)
		created.ZIndex = 0
		created.Parent = panel
		backdrop = created
	end
	local image = backdrop :: ImageLabel
	local applied = UIImageUtil.apply(image, "summon-portal-hero")
	image.ImageColor3 = Color3.new(1, 1, 1)
	image.ScaleType = Enum.ScaleType.Stretch
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.fromScale(0.5, 0.5)
	local aspect = HERO_ASPECT
	if applied then
		local info = UIImageUtil.get("summon-portal-hero")
		if info ~= nil and info.ImageRectSize.X > HERO_RECT_INSET * 2 and info.ImageRectSize.Y > HERO_RECT_INSET * 2 then
			image.ImageRectOffset = info.ImageRectOffset + Vector2.new(HERO_RECT_INSET, HERO_RECT_INSET)
			image.ImageRectSize = info.ImageRectSize - Vector2.new(HERO_RECT_INSET * 2, HERO_RECT_INSET * 2)
			aspect = image.ImageRectSize.X / image.ImageRectSize.Y
		end
	end
	local area = panel.AbsoluteSize
	local width = if area.X > 2 then area.X else 1280
	local height = if area.Y > 2 then area.Y else 720
	if width / height > aspect then
		image.Size = UDim2.fromOffset(width, width / aspect)
	else
		image.Size = UDim2.fromOffset(height * aspect, height)
	end
	image.Visible = applied
	panel.BackgroundColor3 = SCREEN_PURPLE
	panel.BackgroundTransparency = if applied then 1 else 0
	panel.ClipsDescendants = true
end

local function mountFullscreen(panel: Frame)
	local screen = panel:FindFirstAncestorOfClass("ScreenGui")
	if screen ~= nil and panel.Parent ~= screen then
		panel.Parent = screen
	end
	panel.AnchorPoint = Vector2.zero
	panel.Position = UDim2.fromScale(0, 0)
	panel.Size = UDim2.fromScale(1, 1)
	panel.BackgroundColor3 = SCREEN_PURPLE
	panel.BackgroundTransparency = 0
	panel.BorderSizePixel = 0
	panel.ZIndex = 30
	panel.Active = true
	local corner = panel:FindFirstChildOfClass("UICorner")
	if corner ~= nil then
		corner.CornerRadius = UDim.new(0, 0)
	end
	applyRevealBackdrop(panel)
end

local function readContentRect(panel: Frame): (number, number, number, number)
	local viewport = panel.AbsoluteSize
	if viewport.X < 2 or viewport.Y < 2 then
		local camera = workspace.CurrentCamera
		viewport = if camera ~= nil then camera.ViewportSize else Vector2.new(1280, 720)
	end
	local origin = panel.AbsolutePosition
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	local probe = if playerGui ~= nil then playerGui:FindFirstChild("GachaSummonSafeProbe") else nil
	if probe ~= nil and probe:IsA("ScreenGui") and probe.AbsoluteSize.X > 0 and probe.AbsoluteSize.Y > 0 then
		return probe.AbsolutePosition.X - origin.X,
			probe.AbsolutePosition.Y - origin.Y,
			probe.AbsoluteSize.X,
			probe.AbsoluteSize.Y
	end
	local inset = GuiService:GetGuiInset()
	local width = math.max(1, viewport.X - inset.X)
	local height = math.max(1, viewport.Y - inset.Y)
	return inset.X, inset.Y, width, height
end

function GachaRevealController.layout(panel: Frame)
	mountFullscreen(panel)
	local actions = panel:FindFirstChild("RevealActions")
	local portrait = panel:FindFirstChild("Portrait")
	local nameLabel = panel:FindFirstChild("NameLabel")
	if actions == nil or not actions:IsA("GuiObject") or portrait == nil or not portrait:IsA("GuiObject") then
		return
	end
	if nameLabel == nil or not nameLabel:IsA("TextLabel") then
		return
	end
	hideLooseCaptions(panel)

	local left, top, width, height = readContentRect(panel)
	local margin = 20
	local innerLeft = left + margin
	local innerTop = top + margin
	local innerW = math.max(120, width - margin * 2)
	local innerH = math.max(160, height - margin * 2)
	local buttonH = if height < 560 then 48 else 56
	local actionsW = math.min(520, innerW)
	actions.AnchorPoint = Vector2.new(1, 1)
	actions.Position = UDim2.fromOffset(innerLeft + innerW, innerTop + innerH)
	actions.Size = UDim2.fromOffset(actionsW, buttonH)

	local nameH = if height < 560 then 44 else 56
	local gap = 16
	local textSize = if height < 560 then 28 else 36
	local limitBottom = innerTop + innerH - buttonH - gap
	local available = math.max(140, limitBottom - innerTop)
	local portraitSize = math.min(
		GachaRevealController.Config.MaxPortrait,
		innerW * 0.78,
		math.max(72, available - nameH - gap)
	)
	local blockH = portraitSize + gap + nameH
	local blockTop = innerTop + math.max(0, (available - blockH) * 0.46)
	local center = Vector2.new(innerLeft + innerW * 0.5, blockTop + portraitSize * 0.5)
	portrait.AnchorPoint = Vector2.new(0.5, 0.5)
	portrait.Position = UDim2.fromOffset(center.X, center.Y)
	portrait.Size = UDim2.fromOffset(portraitSize, portraitSize)
	nameLabel.AnchorPoint = Vector2.new(0.5, 0)
	nameLabel.Position = UDim2.fromOffset(center.X, blockTop + portraitSize + gap)
	nameLabel.Size = UDim2.fromOffset(innerW, nameH)
	nameLabel.TextSize = textSize
	nameLabel.TextXAlignment = Enum.TextXAlignment.Center
	nameLabel.TextYAlignment = Enum.TextYAlignment.Center
	local stroke = nameStroke(nameLabel)
	stroke.Thickness = math.clamp(textSize * 0.108, 2.4, 4.2)
	for _, name in { "Portal", "Glow", "Burst" } do
		local image = panel:FindFirstChild(name)
		if image ~= nil and image:IsA("GuiObject") then
			image.AnchorPoint = Vector2.new(0.5, 0.5)
			image.Position = portrait.Position
		end
	end
end

function GachaRevealController.applyText(panel: Frame)
	local skipButton = findButton(panel, "SkipButton")
	local skipAllButton = findButton(panel, "SkipAllButton")
	if skipButton ~= nil then
		skipButton.Text = text(Keys.RevealSkip)
		if not acceptContinue then
			setContinueEnabled(skipButton, false)
		end
	end
	if skipAllButton ~= nil then
		skipAllButton.Text = text(Keys.RevealSkipAll)
	end
	hideLooseCaptions(panel)
end

function GachaRevealController.bind(panel: Frame)
	if boundPanel == panel then
		GachaRevealController.applyText(panel)
		return
	end
	local current = readStage(panel)
	if current == nil then
		warnOnce("[GachaRevealController] RevealPanel 구성을 읽지 못했습니다.")
		stage = nil
		return
	end
	stage = current
	boundPanel = panel
	ensureSparkles(current.SparkleLayer)
	GachaRevealController.applyText(panel)
	current.SkipButton.Activated:Connect(function()
		if acceptContinue then
			continueRequested = true
		end
	end)
	current.SkipAllButton.Activated:Connect(function()
		local token = activeToken
		local callback = finishedCallback
		if callback == nil then
			return
		end
		finishedCallback = nil
		activeToken += 1
		acceptContinue = false
		continueRequested = false
		stopTweens()
		stopBurst()
		if portalTween ~= nil then
			portalTween:Cancel()
			portalTween = nil
		end
		resetStage(current)
		current.Panel.Visible = false
		if token ~= 0 then
			callback()
		end
	end)
	task.spawn(function()
		local ids = {}
		for _, key in { "summon-glow-neutral", "summon-sparkle-neutral", "summon-burst-neutral", "summon-portal-ring", "summon-card-back" } do
			local info = UIImageUtil.get(key)
			if info ~= nil and info.HasAtlas and info.Image ~= "" then
				table.insert(ids, info.Image)
			end
		end
		if #ids == 0 then
			effectsReady = false
			return
		end
		local ok = pcall(function()
			ContentProvider:PreloadAsync(ids)
		end)
		effectsReady = ok
	end)
end

function GachaRevealController.isPlaying(): boolean
	return finishedCallback ~= nil
end

function GachaRevealController.cancel()
	finishedCallback = nil
	activeToken += 1
	acceptContinue = false
	continueRequested = false
	stopTweens()
	stopBurst()
	if portalTween ~= nil then
		portalTween:Cancel()
		portalTween = nil
	end
	if stage ~= nil then
		resetStage(stage)
		stage.Panel.Visible = false
	end
end

function GachaRevealController.start(panel: Frame, entries: { RevealUnit }, onFinished: () -> ())
	GachaRevealController.bind(panel)
	if stage == nil or #entries == 0 then
		onFinished()
		return
	end
	GachaRevealController.cancel()
	activeToken += 1
	local token = activeToken
	finishedCallback = onFinished
	local current = stage
	GachaRevealController.layout(current.Panel)
	setContinueEnabled(current.SkipButton, false)
	current.Panel.Visible = true
	task.defer(function()
		if token == activeToken and stage ~= nil then
			GachaRevealController.layout(stage.Panel)
		end
	end)
	task.spawn(function()
		local ran = pcall(function()
			run(entries, token)
		end)
		if not ran and token == activeToken then
			warnOnce("[GachaRevealController] 연출을 마치지 못해 결과로 이동합니다.")
			finish(token)
		end
	end)
end

return GachaRevealController
