--!strict
--[[
	UnitDeckLevelUpCue (Client)
	역할: 유닛·덱 화면의 레벨업 안내입니다.
	      성공하면 LevelUP 버튼 위에 타워 티어 진행도를 띄우고,
	      한 번도 레벨업하지 않은 Epic 은 소환 안내와 같은 화살표로 버튼을 가리킵니다.
	      UnitDeckScreenController 의 로컬 레지스터 한도를 넘지 않도록 분리했습니다.
]]

local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local UnitData = require(Data:WaitForChild("UnitData"))
local DeckScreenState = require(Util:WaitForChild("DeckScreenState"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local UnitDeckGuiBuilder = require(Controllers:WaitForChild("UnitDeckGuiBuilder"))
local UnitDeckGuiLayout = require(Controllers:WaitForChild("UnitDeckGuiLayout"))

type PlayerData = PlayerDataSchema.PlayerData
type UnitDeckGuiRefs = UnitDeckGuiBuilder.UnitDeckGuiRefs

type LevelUpWatch = {
	UnitId: number,
	Level: number,
}

type LevelUpPointer = {
	Arrow: TextLabel,
	Bob: NumberValue,
	Tween: Tween?,
}

local TIER_FLOAT_NAME = "TowerTierFloat"
local TIER_FLOAT_RISE = 50
local TIER_FLOAT_DURATION = 1.2
local TIER_FLOAT_FADE = 0.4
local TIER_FLOAT_POP = 0.18
local TIER_FLOAT_START_SCALE = 0.84
local TIER_FLOAT_TEXT_MAX = 16
local TIER_FLOAT_PAD_X = 12
local TIER_FLOAT_HEIGHT = 26
local TIER_FLOAT_BG = Color3.fromRGB(22, 18, 36)
local TIER_FLOAT_BG_TRANSPARENCY = 0.08

local LEVEL_UP_ARROW_SCALE = 5
local LEVEL_UP_ARROW_BOB = 5 * LEVEL_UP_ARROW_SCALE
local LEVEL_UP_ARROW_SECONDS = 0.9
local LEVEL_UP_ARROW_MINT = Color3.fromRGB(98, 234, 212)
local LEVEL_UP_ARROW_OUTLINE = Color3.fromRGB(8, 18, 20)

local UnitDeckLevelUpCue = {}

local levelUpWatch: LevelUpWatch? = nil
local shownLevelUpKey = ""
local tierFloatToken = 0
local tierFloatTweens: { Tween } = {}
local levelUpPointer: LevelUpPointer? = nil

local function recordLevel(data: PlayerData, unitId: number): number?
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	if record == nil then
		return nil
	end
	return record.Level
end

local function hasLeveledAnyUnit(data: PlayerData): boolean
	for key, record in data.Units do
		local unitId = tonumber(string.match(key, "^Unit_(%d+)$"))
		if unitId ~= nil and record.Level > UnitData.getStartLevel(unitId) then
			return true
		end
	end
	return false
end

local function wantsLevelUpArrow(data: PlayerData, selectedUnitId: number?): boolean
	if hasLeveledAnyUnit(data) then
		return false
	end
	local unitId = selectedUnitId
	if unitId == nil then
		return false
	end
	local stats = UnitData.getUnit(unitId)
	if stats == nil or stats.Grade ~= Enums.Grade.Epic then
		return false
	end
	return DeckScreenState.getUpgradeView(data, unitId).Status == "CanLevelUp"
end

local function stopTierFloatTweens()
	for _, tween in tierFloatTweens do
		tween:Cancel()
	end
	table.clear(tierFloatTweens)
end

local function tierFloatHost(ui: UnitDeckGuiRefs): Frame
	local existing = ui.Body:FindFirstChild(TIER_FLOAT_NAME)
	if existing ~= nil and existing:IsA("Frame") and existing:FindFirstChild("Text") ~= nil then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end
	local host = Instance.new("Frame")
	host.Name = TIER_FLOAT_NAME
	host.BackgroundColor3 = TIER_FLOAT_BG
	host.BackgroundTransparency = TIER_FLOAT_BG_TRANSPARENCY
	host.BorderSizePixel = 0
	host.AnchorPoint = Vector2.new(0.5, 1)
	host.Size = UDim2.fromOffset(120, TIER_FLOAT_HEIGHT)
	host.Active = false
	host.Selectable = false
	host.Interactable = false
	host.ZIndex = 40
	host.Visible = false
	host.Parent = ui.Body
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = host
	local pop = Instance.new("UIScale")
	pop.Name = "Pop"
	pop.Scale = 1
	pop.Parent = host
	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Position = UDim2.fromOffset(TIER_FLOAT_PAD_X, 0)
	label.Size = UDim2.new(1, -TIER_FLOAT_PAD_X * 2, 1, 0)
	label.Font = Enum.Font.GothamBold
	label.TextScaled = false
	label.TextWrapped = false
	label.TextTruncate = Enum.TextTruncate.None
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextColor3 = ColorConstants.Options.DamageNumber
	label.TextStrokeColor3 = ColorConstants.Common.Black
	label.TextStrokeTransparency = 0
	label.TextTransparency = 0
	label.Active = false
	label.Selectable = false
	label.Interactable = false
	label.ZIndex = 41
	label.Parent = host
	return host
end

local function tierFloatTextLabel(host: Frame): TextLabel?
	local label = host:FindFirstChild("Text")
	if label ~= nil and label:IsA("TextLabel") then
		return label
	end
	return nil
end

local function fitTierFloat(host: Frame, label: TextLabel, value: string)
	label.Text = value
	local maxWidth = UnitDeckGuiLayout.RIGHT_WIDTH - 8
	local maxText = math.max(40, maxWidth - TIER_FLOAT_PAD_X * 2)
	local size = TIER_FLOAT_TEXT_MAX
	local measuredX = maxText
	for candidate = TIER_FLOAT_TEXT_MAX, 11, -1 do
		size = candidate
		local measured = TextService:GetTextSize(value, candidate, label.Font, Vector2.new(1000, 40))
		measuredX = measured.X
		if measured.X <= maxText then
			break
		end
	end
	label.TextSize = size
	local width = math.clamp(math.ceil(measuredX) + TIER_FLOAT_PAD_X * 2, 48, maxWidth)
	host.Size = UDim2.fromOffset(width, TIER_FLOAT_HEIGHT)
end

local function clearTowerTierFloat(ui: UnitDeckGuiRefs?)
	tierFloatToken += 1
	stopTierFloatTweens()
	if ui == nil then
		return
	end
	local host = ui.Body:FindFirstChild(TIER_FLOAT_NAME)
	if host ~= nil and host:IsA("GuiObject") then
		host.Visible = false
	end
end

local function towerTierFloatText(data: PlayerData): string
	local tier = TowerTierUtil.getTowerTier(data)
	local progress = TowerTierUtil.getExpProgress(data)
	return `TowerTier {tier} - {progress.CurrentExp}/{progress.RequiredExp}`
end

local function placeTowerTierFloat(ui: UnitDeckGuiRefs, host: Frame): number?
	local scale = ui.PanelScale.Scale
	if scale <= 0 then
		return nil
	end
	local button = ui.LevelUpButton
	local right = ui.RightColumn
	if button.AbsoluteSize.Y <= 0 or right.AbsoluteSize.X <= 0 then
		return nil
	end
	local origin = ui.Body.AbsolutePosition
	local centerX = (right.AbsolutePosition.X + right.AbsoluteSize.X * 0.5 - origin.X) / scale
	local topY = (button.AbsolutePosition.Y - origin.Y) / scale
	host.Position = UDim2.fromOffset(centerX, topY)
	return topY
end

local function playTowerTierFloat(ui: UnitDeckGuiRefs, data: PlayerData)
	if not ui.ScreenGui.Enabled then
		return
	end
	tierFloatToken += 1
	local token = tierFloatToken
	stopTierFloatTweens()
	local host = tierFloatHost(ui)
	local label = tierFloatTextLabel(host)
	local pop = host:FindFirstChild("Pop")
	if label == nil or pop == nil or not pop:IsA("UIScale") then
		return
	end
	fitTierFloat(host, label, towerTierFloatText(data))
	host.BackgroundTransparency = TIER_FLOAT_BG_TRANSPARENCY
	label.TextTransparency = 0
	label.TextStrokeTransparency = 0
	pop.Scale = TIER_FLOAT_START_SCALE
	host.Visible = true
	local startY = placeTowerTierFloat(ui, host)
	if startY == nil then
		host.Visible = false
		return
	end
	local rise = TweenService:Create(
		host,
		TweenInfo.new(TIER_FLOAT_DURATION, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Position = UDim2.fromOffset(host.Position.X.Offset, startY - TIER_FLOAT_RISE) }
	)
	local grow = TweenService:Create(
		pop,
		TweenInfo.new(TIER_FLOAT_POP, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Scale = 1 }
	)
	local fadeInfo = TweenInfo.new(
		TIER_FLOAT_FADE,
		Enum.EasingStyle.Linear,
		Enum.EasingDirection.Out,
		0,
		false,
		TIER_FLOAT_DURATION - TIER_FLOAT_FADE
	)
	local fadeText = TweenService:Create(label, fadeInfo, { TextTransparency = 1 })
	local fadeStroke = TweenService:Create(label, fadeInfo, { TextStrokeTransparency = 1 })
	local fadeFrame = TweenService:Create(host, fadeInfo, { BackgroundTransparency = 1 })
	table.insert(tierFloatTweens, rise)
	table.insert(tierFloatTweens, grow)
	table.insert(tierFloatTweens, fadeText)
	table.insert(tierFloatTweens, fadeStroke)
	table.insert(tierFloatTweens, fadeFrame)
	fadeText.Completed:Connect(function(state)
		if state ~= Enum.PlaybackState.Completed or token ~= tierFloatToken then
			return
		end
		host.Visible = false
	end)
	rise:Play()
	grow:Play()
	fadeText:Play()
	fadeStroke:Play()
	fadeFrame:Play()
end

local function stopLevelUpArrowBob(current: LevelUpPointer)
	local tween = current.Tween
	if tween ~= nil then
		tween:Cancel()
		current.Tween = nil
	end
	current.Bob.Value = 0
end

local function startLevelUpArrowBob(current: LevelUpPointer)
	if current.Tween ~= nil then
		return
	end
	current.Bob.Value = 0
	local tween = TweenService:Create(
		current.Bob,
		TweenInfo.new(LEVEL_UP_ARROW_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Value = -LEVEL_UP_ARROW_BOB }
	)
	current.Tween = tween
	tween:Play()
end

local function layoutLevelUpArrow(ui: UnitDeckGuiRefs, current: LevelUpPointer)
	local button = ui.LevelUpButton
	if button.AbsoluteSize.Y <= 0 then
		return
	end
	local origin = ui.ScreenGui.AbsolutePosition
	local center = button.AbsolutePosition + button.AbsoluteSize * 0.5
	current.Arrow.Position = UDim2.fromOffset(center.X - origin.X, center.Y - origin.Y + current.Bob.Value)
end

local function ensureLevelUpArrow(ui: UnitDeckGuiRefs): LevelUpPointer
	local current = levelUpPointer
	if current ~= nil and current.Arrow.Parent == ui.ScreenGui then
		return current
	end
	if current ~= nil then
		stopLevelUpArrowBob(current)
		current.Arrow:Destroy()
		levelUpPointer = nil
	end
	local arrow = Instance.new("TextLabel")
	arrow.Name = "LevelUpPointer"
	arrow.AnchorPoint = Vector2.new(0.5, 1)
	arrow.BackgroundTransparency = 1
	arrow.BorderSizePixel = 0
	arrow.AutoLocalize = false
	arrow.Font = Enum.Font.GothamBold
	arrow.Text = "▼"
	arrow.TextColor3 = LEVEL_UP_ARROW_MINT
	arrow.TextSize = 28 * LEVEL_UP_ARROW_SCALE
	arrow.TextXAlignment = Enum.TextXAlignment.Center
	arrow.TextYAlignment = Enum.TextYAlignment.Bottom
	arrow.Size = UDim2.fromOffset(36 * LEVEL_UP_ARROW_SCALE, 32 * LEVEL_UP_ARROW_SCALE)
	arrow.ZIndex = 30
	arrow.Active = false
	arrow.Selectable = false
	arrow.Interactable = false
	arrow.Visible = false
	arrow.Parent = ui.ScreenGui
	local stroke = Instance.new("UIStroke")
	stroke.Color = LEVEL_UP_ARROW_OUTLINE
	stroke.Thickness = 2 * LEVEL_UP_ARROW_SCALE
	stroke.Parent = arrow
	local bob = Instance.new("NumberValue")
	bob.Name = "Bob"
	bob.Value = 0
	bob.Parent = arrow
	local created: LevelUpPointer = {
		Arrow = arrow,
		Bob = bob,
		Tween = nil,
	}
	bob.Changed:Connect(function()
		local pointer = levelUpPointer
		if pointer ~= created or not pointer.Arrow.Visible then
			return
		end
		local screen = pointer.Arrow.Parent
		if screen == nil then
			return
		end
		layoutLevelUpArrow(ui, pointer)
	end)
	levelUpPointer = created
	return created
end

function UnitDeckLevelUpCue.hideArrow()
	local current = levelUpPointer
	if current == nil then
		return
	end
	stopLevelUpArrowBob(current)
	current.Arrow.Visible = false
end

function UnitDeckLevelUpCue.syncArrow(ui: UnitDeckGuiRefs, data: PlayerData, selectedUnitId: number?)
	if not ui.ScreenGui.Enabled or not wantsLevelUpArrow(data, selectedUnitId) then
		UnitDeckLevelUpCue.hideArrow()
		return
	end
	local current = ensureLevelUpArrow(ui)
	current.Arrow.Visible = true
	startLevelUpArrowBob(current)
	layoutLevelUpArrow(ui, current)
end

function UnitDeckLevelUpCue.arm(unitId: number, level: number)
	levelUpWatch = {
		UnitId = unitId,
		Level = level,
	}
end

function UnitDeckLevelUpCue.clear(ui: UnitDeckGuiRefs?)
	levelUpWatch = nil
	clearTowerTierFloat(ui)
	UnitDeckLevelUpCue.hideArrow()
end

function UnitDeckLevelUpCue.noteResult(ui: UnitDeckGuiRefs, data: PlayerData)
	local watch = levelUpWatch
	if watch == nil then
		return
	end
	local level = recordLevel(data, watch.UnitId)
	if level == nil or level <= watch.Level then
		return
	end
	local key = `{watch.UnitId}:{level}`
	watch.Level = level
	if key == shownLevelUpKey then
		return
	end
	shownLevelUpKey = key
	if not ui.ScreenGui.Enabled then
		return
	end
	playTowerTierFloat(ui, data)
end

return UnitDeckLevelUpCue
