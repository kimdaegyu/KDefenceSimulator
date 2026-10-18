--!strict
--[[
	ElementInfoPopupController (Client)
	역할: 속성 정보 팝업을 열고 닫으며 탭을 전환합니다. 유닛·덱 화면의 속성 정보 버튼이 ElementInfoBridge.Open 으로 엽니다.
	      상성 수치는 ConstData(Const.txt) 값을, 상성 방향과 면역 대상은 ElementRules 와 같은 규칙을 표시합니다.
	      배율은 유닛·덱 화면과 같은 UnitDeckGuiLayout.compute 결과를 씁니다. 팝업에는 스크롤이 없습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Data = Shared:WaitForChild("Data")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local Enums = require(Shared:WaitForChild("Enums"))
local ConstData = require(Data:WaitForChild("ConstData"))
local GradeData = require(Data:WaitForChild("GradeData"))
local ElementRules = require(Shared:WaitForChild("Util"):WaitForChild("ElementRules"))
local ItemIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("ItemIconUtil"))
local UnitTemplateUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitTemplateUtil"))
local ElementInfoBridge = require(Controllers:WaitForChild("ElementInfoBridge"))
local ElementInfoPopupBuilder = require(Controllers:WaitForChild("ElementInfoPopupBuilder"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local UnitDeckGuiLayout = require(Controllers:WaitForChild("UnitDeckGuiLayout"))
local MintTextStyle = require(Shared:WaitForChild("Util"):WaitForChild("MintTextStyle"))

type ElementInfoPopupRefs = ElementInfoPopupBuilder.ElementInfoPopupRefs
type ElementInfoRequest = ElementInfoBridge.ElementInfoRequest
type TabName = "Matchup" | "Effects"

local CONTEXT_NAME = "ElementInfoPopupController"
local ADVANTAGE_RATE_ID = "ElementAdvantageDamageRate"
local LIGHT_DARK_RATE_ID = "ElementLightDarkDamageRate"
-- ElementRules.ADVANTAGE 에 들어 있는 일반 속성과, 들어 있지 않아 면역 규칙이 없는 속성입니다.
local BASIC_ELEMENTS = { "Water", "Fire", "Nature", "Earth", "Lightning" }
local EXCLUDED_ELEMENTS = { "Light", "Dark", "None" }
local HIGHLIGHT_HEX = "#62EAD4"
-- ElementRules.applyHitEffects / ElementService 가 Const 에서 읽는 값입니다.
local EFFECT_CONST_IDS: { [string]: string } = {
	delay = "ElementFireDelay",
	fireStack = "ElementFireMaxStack",
	waterDuration = "ElementWaterDuration",
	natureDuration = "ElementNatureDuration",
	knockbackDuration = "ElementEarthKnockbackDuration",
	darkStack = "ElementDarkMaxStack",
	immunity = "ElementHardCCImmunityDuration",
}
-- GradeDataSheet 의 ElementValues 단위. Lightning 은 초, Earth 는 studs, 나머지는 퍼센트입니다.
local VALUE_UNIT: { [string]: "Percent" | "Seconds" | "Studs" } = {
	Fire = "Percent",
	Water = "Percent",
	Nature = "Percent",
	Light = "Percent",
	Dark = "Percent",
	Lightning = "Seconds",
	Earth = "Studs",
}
local MIN_TEXT_SIZE = 9

local COLOR = ColorConstants.Hud
local ElementInfoPopupController = {}

local refs: ElementInfoPopupRefs? = nil
local activeTab: TabName = "Matchup"
local selectedElement: Enums.ElementType = "None"
local isOpen = false
local isInitialized = false
local lastLayoutReport = ""

local function textOrEmpty(key: string, player: Player, args: Localization.TextArgs?): string
	local value = Localization.getTextAsync(key, player, args)
	if value == key then
		return ""
	end
	return value
end

local function highlight(text: string): string
	return `<font color="{HIGHLIGHT_HEX}">{text}</font>`
end

local function formatNumber(value: number): string
	if value == math.floor(value) then
		return string.format("%d", value)
	end
	return string.format("%g", value)
end

local function readConst(constId: string): number?
	local value = ConstData.getNumber(constId)
	if value == nil then
		warn(`[{CONTEXT_NAME}] Const '{constId}' 값이 없어 해당 수치를 표시하지 않습니다.`)
	end
	return value
end

local function formatRate(constId: string): string
	local value = readConst(constId)
	if value == nil then
		return ""
	end
	return `+{formatNumber(value)}%`
end

local function elementName(element: string, player: Player): string
	return textOrEmpty(`Element.{element}.Name`, player)
end

local function applyElementIcon(target: ImageLabel, element: string?)
	local itemId = if element ~= nil then UnitTemplateUtil.getElementItemId(element) else nil
	if itemId ~= nil then
		ItemIconUtil.apply(target, itemId)
	else
		ItemIconUtil.clear(target)
	end
end

local function joinElementNames(elements: { string }, player: Player): string
	local names: { string } = {}
	for _, element in elements do
		table.insert(names, textOrEmpty(`Element.{element}.Name`, player))
	end
	return table.concat(names, " · ")
end

-- 문구가 칸을 넘으면 MaxTextSize 에서 MIN_TEXT_SIZE 까지 한 단계씩 줄입니다.
-- 크기는 UIScale 적용 전 디자인 단위로 재므로 화면 배율과 관계없이 같은 결과가 나옵니다.
local function fitText(target: TextLabel)
	local maxSize = target:GetAttribute("MaxTextSize")
	local size = if typeof(maxSize) == "number" then maxSize else target.TextSize
	local plain = if target.RichText then (string.gsub(target.Text, "<[^>]+>", "")) else target.Text
	local width = target.Size.X.Offset
	local height = target.Size.Y.Offset
	local bounds = Vector2.new(if target.TextWrapped then width else 100000, 100000)
	while size > MIN_TEXT_SIZE do
		local measured = TextService:GetTextSize(plain, size, target.Font, bounds)
		if measured.X <= width and measured.Y <= height then
			break
		end
		size -= 1
	end
	target.TextSize = size
end

local function fitAll(root: Instance)
	for _, descendant in root:GetDescendants() do
		if descendant:IsA("TextLabel") then
			fitText(descendant)
		end
	end
end

local function effectArgs(): { [string]: string }
	local args: { [string]: string } = {}
	for name, constId in EFFECT_CONST_IDS do
		local value = readConst(constId)
		args[name] = if value ~= nil then highlight(formatNumber(value)) else ""
	end
	return args
end

local function formatGradeValue(element: string, value: number, player: Player): string
	local keys = LocalizationKeys.UI.ElementInfo
	local unit = VALUE_UNIT[element]
	if unit == nil or value <= 0 then
		return textOrEmpty(keys.ValueNone, player)
	end
	local args = { value = formatNumber(value) }
	if unit == "Seconds" then
		return textOrEmpty(keys.ValueSeconds, player, args)
	end
	if unit == "Studs" then
		return textOrEmpty(keys.ValueStuds, player, args)
	end
	return textOrEmpty(keys.ValuePercent, player, args)
end

local function renderAdvantage(ui: ElementInfoPopupRefs, element: Enums.ElementType, player: Player)
	local keys = LocalizationKeys.UI.ElementInfo
	local effects = ui.Effects
	local target = ElementRules.getAdvantageTarget(element)
	local rateId = ADVANTAGE_RATE_ID
	if target == nil then
		target = ElementRules.getOpposingElement(element)
		rateId = LIGHT_DARK_RATE_ID
	end
	if target ~= nil then
		applyElementIcon(effects.AdvantageIcon, target)
		effects.AdvantageText.Text = textOrEmpty(keys.AdvantageTarget, player, {
			element = highlight(elementName(target, player)),
			rate = highlight(formatRate(rateId)),
		})
	else
		applyElementIcon(effects.AdvantageIcon, "None")
		effects.AdvantageText.Text = textOrEmpty(keys.NoneRule, player)
	end

	local immune = ElementRules.getImmuneTarget(element)
	if immune ~= nil then
		effects.ImmuneText.Text = textOrEmpty(keys.ImmuneTarget, player, {
			element = highlight(elementName(immune, player)),
		})
	else
		effects.ImmuneText.Text = textOrEmpty(keys.NoImmuneTarget, player)
	end
end

local function renderEffects(ui: ElementInfoPopupRefs, player: Player)
	local keys = LocalizationKeys.UI.ElementInfo
	local effects = ui.Effects
	local element = selectedElement
	local name = elementName(element, player)
	local base = `UI.ElementInfo.Effect.{element}`
	local args = effectArgs()

	for _, entry in effects.ElementButtons do
		local selected = entry.Element == element
		entry.Button.BackgroundColor3 = if selected then Color3.fromRGB(58, 46, 84) else Color3.fromRGB(41, 33, 58)
		entry.Stroke.Color = if selected then COLOR.Cost else COLOR.TrayStroke
		entry.Stroke.Thickness = if selected then 2 else 1
		entry.Name.TextColor3 = if selected then COLOR.Cost else COLOR.Text
	end

	applyElementIcon(effects.TitleIcon, element)
	applyElementIcon(effects.CardIcon, element)
	effects.Title.Text = textOrEmpty(keys.EffectTitle, player, {
		element = name,
		effect = textOrEmpty(`{base}.Name`, player),
	})
	effects.Headline.Text = textOrEmpty(`{base}.Headline`, player, args)
	effects.Detail1.Text = textOrEmpty(`{base}.Detail1`, player, args)
	effects.Detail2.Text = textOrEmpty(`{base}.Detail2`, player, args)
	renderAdvantage(ui, element, player)

	effects.TableTitle.Text = textOrEmpty(keys.GradeTableTitle, player, { element = name })
	effects.ValueHeader.Text = textOrEmpty(`{base}.ValueHeader`, player)
	local request = ElementInfoBridge.Latest
	local unitGrade = if request ~= nil then request.Grade else nil
	for _, row in effects.GradeRows do
		local gradeName = GradeData.getLocalizedName(row.Grade, player)
		row.Name.Text = if gradeName ~= nil then gradeName else row.Grade
		row.Value.Text = formatGradeValue(element, GradeData.getElementValue(row.Grade, element), player)
		row.Stroke.Enabled = row.Grade == unitGrade
	end

	fitAll(effects.Root)
end

local function applyTexts(ui: ElementInfoPopupRefs, player: Player)
	local keys = LocalizationKeys.UI.ElementInfo
	ui.TitleLabel.Text = textOrEmpty(keys.Title, player)
	ui.MatchupTabLabel.Text = textOrEmpty(keys.TabMatchup, player)
	ui.EffectsTabLabel.Text = textOrEmpty(keys.TabEffects, player)

	local effects = ui.Effects
	for _, entry in effects.ElementButtons do
		entry.Name.Text = elementName(entry.Element, player)
	end
	effects.GradeHeader.Text = textOrEmpty(keys.GradeHeader, player)
	effects.Note.Text = textOrEmpty(keys.GradeNote, player)

	local matchup = ui.Matchup
	matchup.AdvantageTitle.Text = textOrEmpty(keys.AdvantageTitle, player)
	matchup.AdvantageRule.Text = textOrEmpty(keys.AdvantageRule, player, {
		rate = highlight(formatRate(ADVANTAGE_RATE_ID)),
	})
	for _, entry in matchup.ElementNames do
		entry.Name.Text = textOrEmpty(`Element.{entry.Element}.Name`, player)
	end
	matchup.LightDarkRule.Text = textOrEmpty(keys.LightDarkRule, player, {
		rate = highlight(formatRate(LIGHT_DARK_RATE_ID)),
	})
	matchup.NoneRule.Text = textOrEmpty(keys.NoneRule, player)

	matchup.ImmunityTitle.Text = textOrEmpty(keys.ImmunityTitle, player)
	matchup.ScopeTitle.Text = textOrEmpty(keys.ImmunityScope, player, {
		count = highlight(tostring(#BASIC_ELEMENTS)),
	})
	matchup.ScopeList.Text = joinElementNames(BASIC_ELEMENTS, player)
	matchup.ImmunityRule.Text = textOrEmpty(keys.ImmunityRule, player)
	matchup.ImmunityDamage.Text = textOrEmpty(keys.ImmunityDamage, player, {
		damage = highlight(textOrEmpty(keys.BasicDamage, player)),
	})
	matchup.ImmunityExcluded.Text = textOrEmpty(keys.ImmunityExcluded, player, {
		elements = highlight(joinElementNames(EXCLUDED_ELEMENTS, player)),
	})
	matchup.Footnote.Text = textOrEmpty(keys.Footnote, player)

	fitAll(ui.Panel)
end

local function renderTabs(ui: ElementInfoPopupRefs)
	local matchupActive = activeTab == "Matchup"
	ui.MatchupTab.BackgroundColor3 = if matchupActive then COLOR.Cost else Color3.fromRGB(41, 33, 58)
	if matchupActive then
		MintTextStyle.apply(ui.MatchupTabLabel)
	else
		ui.MatchupTabLabel.TextColor3 = COLOR.Text
		MintTextStyle.showOnDark(ui.MatchupTabLabel)
	end

	local effectsActive = activeTab == "Effects"
	ui.EffectsTab.BackgroundColor3 = if effectsActive then COLOR.Cost else Color3.fromRGB(41, 33, 58)
	if effectsActive then
		MintTextStyle.apply(ui.EffectsTabLabel)
	else
		ui.EffectsTabLabel.TextColor3 = COLOR.Text
		MintTextStyle.showOnDark(ui.EffectsTabLabel)
	end

	ui.Matchup.Root.Visible = matchupActive
	ui.Effects.Root.Visible = effectsActive
end

local function setTab(tab: TabName)
	local ui = refs
	if ui == nil or activeTab == tab then
		return
	end
	activeTab = tab
	renderTabs(ui)
	SoundManager.playSfx("UIClick")
end

local function selectElement(element: Enums.ElementType)
	local ui = refs
	local player = Players.LocalPlayer
	if ui == nil or player == nil or selectedElement == element then
		return
	end
	selectedElement = element
	renderEffects(ui, player)
	SoundManager.playSfx("UIClick")
end

local function applyLayout()
	local ui = refs
	if ui == nil then
		return
	end
	local safeSize = ui.SafeRoot.AbsoluteSize
	if safeSize.X < 1 or safeSize.Y < 1 then
		return
	end
	local result = UnitDeckGuiLayout.compute(safeSize.X, safeSize.Y)
	ui.PanelScale.Scale = result.Scale

	if RunService:IsStudio() then
		local report = string.format(
			"safe %dx%d, scale %.3f, popup %dx%d",
			math.floor(safeSize.X),
			math.floor(safeSize.Y),
			result.Scale,
			math.floor(ElementInfoPopupBuilder.POPUP_WIDTH * result.Scale),
			math.floor(ElementInfoPopupBuilder.POPUP_HEIGHT * result.Scale)
		)
		if report ~= lastLayoutReport then
			lastLayoutReport = report
			print(`[{CONTEXT_NAME}] {report}`)
		end
	end
end

local function setOpen(ui: ElementInfoPopupRefs, open: boolean)
	if isOpen == open then
		return
	end
	isOpen = open
	ui.DimGui.Enabled = open
	ui.ScreenGui.Enabled = open
	ElementInfoBridge.OpenChanged(open)
end

local function open(request: ElementInfoRequest)
	ElementInfoBridge.Latest = request
	local ui = refs
	local player = Players.LocalPlayer
	if ui == nil or player == nil then
		return
	end
	local element = Enums.parseElementType(request.ElementType)
	selectedElement = if element ~= nil then element else Enums.ElementTypes.None
	applyTexts(ui, player)
	renderEffects(ui, player)
	activeTab = "Matchup"
	renderTabs(ui)
	setOpen(ui, true)
	task.defer(applyLayout)
	SoundManager.playSfx("UIOpen")
end

local function close()
	local ui = refs
	if ui == nil or not isOpen then
		return
	end
	setOpen(ui, false)
	SoundManager.playSfx("UIClose")
end

function ElementInfoPopupController.isOpen(): boolean
	return isOpen
end

function ElementInfoPopupController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	ElementInfoBridge.Open = open
	ElementInfoBridge.Close = close

	task.spawn(function()
		local player = Players.LocalPlayer
		local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
		local ui = ElementInfoPopupBuilder.build(playerGui)
		refs = ui

		ui.SafeRoot:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyLayout)
		ui.CloseButton.Activated:Connect(close)
		ui.MatchupTab.Activated:Connect(function()
			setTab("Matchup")
		end)
		ui.EffectsTab.Activated:Connect(function()
			setTab("Effects")
		end)
		for _, entry in ui.Effects.ElementButtons do
			local element = Enums.parseElementType(entry.Element)
			if element == nil then
				continue
			end
			entry.Button.Activated:Connect(function()
				selectElement(element)
			end)
		end
		renderTabs(ui)
		applyLayout()
	end)
end

return ElementInfoPopupController
