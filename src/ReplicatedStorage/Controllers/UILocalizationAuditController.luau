--!strict
--[[
	UILocalizationAuditController (Client, Studio only)
	역할: Play 중에만 UI Localization Audit 을 실행합니다.
	      Ctrl+Shift+U 로 패널을 엽니다. F6, F7, F8 은 쓰지 않습니다.
	      플레이어 LocaleId, 구매, DataStore 는 바꾸지 않습니다.
	      언어 미리보기는 보이는 글자만 잠깐 바꾼 뒤 원래 문구로 되돌립니다.
]]

local GuiService = game:GetService("GuiService")
local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Localization = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Localization"))
local UILocalizationAudit = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UILocalizationAudit"))
local UILocalizationAutoFix = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UILocalizationAutoFix"))

type Entry = UILocalizationAudit.Entry
type Finding = UILocalizationAudit.Finding
type Node = UILocalizationAudit.Node
type Report = UILocalizationAudit.Report
type Context = UILocalizationAudit.Context

type Phrase = { Key: string, Text: string }
type SavedText = { Object: TextLabel | TextButton | TextBox, Text: string }
type Collected = {
	Nodes: { Node },
	GuiCount: number,
	TextCount: number,
	WorldGuiCount: number,
}

local SCREEN_NAME = "UILocalizationAuditGui"
local UILocalizationAuditController = {}

local isInitialized = false
local busy = false
local screenGui: ScreenGui? = nil
local statusLabel: TextLabel? = nil
local localeBox: TextBox? = nil
local lastReport: Report? = nil
local lastAction: (() -> ())? = nil

local function placeName(): string
	local player = Players.LocalPlayer
	local playerScripts = if player ~= nil then player:FindFirstChild("PlayerScripts") else nil
	if playerScripts ~= nil and playerScripts:FindFirstChild("Lobby") ~= nil then
		return "Lobby"
	end
	local starter = game:GetService("StarterPlayer"):FindFirstChild("StarterPlayerScripts")
	if starter ~= nil and starter:FindFirstChild("Lobby") ~= nil then
		return "Lobby"
	end
	return "Game"
end

local function currentContext(scenario: string, locale: string?): Context
	local camera = workspace.CurrentCamera
	local viewport = if camera ~= nil then camera.ViewportSize else Vector2.new(1920, 1080)
	local guiInset = GuiService:GetGuiInset()
	local profile = UILocalizationAudit.matchResolution(viewport.X, viewport.Y)
	local safe = {
		Top = guiInset.Y,
		Bottom = 0,
		Left = guiInset.X,
		Right = 0,
	}
	if profile ~= nil and profile.SafeInset ~= nil then
		safe.Top = math.max(safe.Top, profile.SafeInset.Top)
		safe.Bottom = math.max(safe.Bottom, profile.SafeInset.Bottom)
		safe.Left = math.max(safe.Left, profile.SafeInset.Left)
		safe.Right = math.max(safe.Right, profile.SafeInset.Right)
	end
	local player = Players.LocalPlayer
	local resolved = locale
	if resolved == nil or resolved == "" then
		local liveLocale = Localization.currentLocale(player)
		resolved = if liveLocale ~= "" then liveLocale elseif player ~= nil and player.LocaleId ~= "" then player.LocaleId else "en-us"
	end
	return {
		Place = placeName(),
		Locale = resolved,
		Resolution = UILocalizationAudit.resolutionLabel(viewport.X, viewport.Y),
		Scenario = scenario,
		Viewport = { X = 0, Y = 0, W = viewport.X, H = viewport.Y },
		SafeInset = safe,
	}
end

local function setStatus(text: string)
	if statusLabel ~= nil then
		statusLabel.Text = text
	end
end

local function playerGui(): PlayerGui?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end
	local gui = player:FindFirstChild("PlayerGui")
	if gui ~= nil and gui:IsA("PlayerGui") then
		return gui
	end
	return nil
end

local function isAudit(instance: Instance): boolean
	local current: Instance? = instance
	while current ~= nil do
		if current.Name == SCREEN_NAME then
			return true
		end
		current = current.Parent
	end
	return false
end

local function isWorldGui(instance: Instance): boolean
	local current: Instance? = instance
	while current ~= nil and not current:IsA("PlayerGui") do
		if current:IsA("BillboardGui") or current:IsA("SurfaceGui") then
			return true
		end
		current = current.Parent
	end
	return false
end

local function isShown(instance: Instance): boolean
	local current: Instance? = instance
	while current ~= nil and not current:IsA("PlayerGui") do
		if current:IsA("ScreenGui") and current.Enabled == false then
			return false
		end
		if current:IsA("GuiObject") and current.Visible == false then
			return false
		end
		current = current.Parent
	end
	return true
end

local function guiPath(instance: Instance): string
	local names: { string } = {}
	local current: Instance? = instance
	while current ~= nil and not current:IsA("PlayerGui") do
		table.insert(names, 1, current.Name)
		current = current.Parent
	end
	table.insert(names, 1, "PlayerGui")
	return table.concat(names, ".")
end

local function cumulativeScale(gui: GuiObject): number
	local scale = 1
	local current: Instance? = gui
	while current ~= nil and not current:IsA("PlayerGui") do
		if current:IsA("GuiObject") then
			local uiScale = current:FindFirstChildOfClass("UIScale")
			if uiScale ~= nil and uiScale:IsA("UIScale") then
				scale *= uiScale.Scale
			end
		end
		current = current.Parent
	end
	if scale <= 0 then
		return 1
	end
	return scale
end

local function fullyClipped(gui: GuiObject): boolean
	local width = gui.AbsoluteSize.X
	local height = gui.AbsoluteSize.Y
	if width < 1 or height < 1 then
		return false
	end
	local current: Instance? = gui.Parent
	while current ~= nil and not current:IsA("PlayerGui") do
		if current:IsA("GuiObject") and current.ClipsDescendants then
			local x1 = math.max(gui.AbsolutePosition.X, current.AbsolutePosition.X)
			local y1 = math.max(gui.AbsolutePosition.Y, current.AbsolutePosition.Y)
			local x2 = math.min(gui.AbsolutePosition.X + width, current.AbsolutePosition.X + current.AbsoluteSize.X)
			local y2 = math.min(gui.AbsolutePosition.Y + height, current.AbsolutePosition.Y + current.AbsoluteSize.Y)
			if x2 - x1 < 1 or y2 - y1 < 1 then
				return true
			end
		end
		current = current.Parent
	end
	return false
end

local function readEntries(): { Entry }
	local tableObject = LocalizationService:FindFirstChild("KDefenceSimulator")
	if tableObject == nil or not tableObject:IsA("LocalizationTable") then
		return {}
	end
	local ok, entries = pcall(function()
		return (tableObject :: LocalizationTable):GetEntries()
	end)
	if not ok or typeof(entries) ~= "table" then
		return {}
	end
	local converted: { Entry } = {}
	for _, entry in entries :: { any } do
		if typeof(entry) == "table" and typeof(entry.Key) == "string" then
			local values: { [string]: string } = {}
			if typeof(entry.Values) == "table" then
				for key, value in entry.Values :: { [any]: any } do
					if typeof(key) == "string" and typeof(value) == "string" then
						values[key] = value
						local language = string.match(string.lower(key), "^[^-]+")
						if language ~= nil and language ~= key and values[language] == nil then
							values[language] = value
						end
					end
				end
			end
			table.insert(converted, {
				Key = entry.Key :: string,
				Source = if typeof(entry.Source) == "string" then entry.Source :: string else "",
				Values = values,
			})
		end
	end
	return converted
end

local function phrasesFor(entries: { Entry }, language: string): { Phrase }
	local counts: { [string]: number } = {}
	local raw: { Phrase } = {}
	for _, entry in entries do
		local text = if language == "en" then entry.Source else entry.Values[language]
		if text ~= nil and text ~= "" then
			counts[text] = (counts[text] or 0) + 1
			table.insert(raw, { Key = entry.Key, Text = text })
		end
	end
	local unique: { Phrase } = {}
	for _, phrase in raw do
		if counts[phrase.Text] == 1 then
			table.insert(unique, phrase)
		end
	end
	table.sort(unique, function(a: Phrase, b: Phrase): boolean
		return #a.Text > #b.Text
	end)
	return unique
end

local function textByKey(entries: { Entry }, language: string): { [string]: string }
	local map: { [string]: string } = {}
	for _, entry in entries do
		local text = if language == "en" then entry.Source else entry.Values[language]
		if text ~= nil and text ~= "" then
			map[entry.Key] = text
		end
	end
	return map
end

local function translated(current: string, fromPhrases: { Phrase }, toByKey: { [string]: string }): string?
	for _, phrase in fromPhrases do
		local replacement = toByKey[phrase.Key]
		if replacement == nil then
			continue
		end
		if current == phrase.Text then
			return replacement
		end
		if #phrase.Text > 0 and string.sub(current, 1, #phrase.Text) == phrase.Text then
			local rest = string.sub(current, #phrase.Text + 1)
			if rest == "" or string.match(rest, "^[%s%d/%.%+%-:,]+$") ~= nil then
				return replacement .. rest
			end
		end
	end
	return nil
end

local function keyFor(text: string, known: { Phrase }): string?
	for _, phrase in known do
		if text == phrase.Text then
			return phrase.Key
		end
		if #phrase.Text > 0 and string.sub(text, 1, #phrase.Text) == phrase.Text then
			local rest = string.sub(text, #phrase.Text + 1)
			if rest == "" or string.match(rest, "^[%s%d/%.%+%-:,]+$") ~= nil then
				return phrase.Key
			end
		end
	end
	return nil
end

local function collect(resolveKey: ((string) -> string?)?): Collected
	local collected: Collected = {
		Nodes = {},
		GuiCount = 0,
		TextCount = 0,
		WorldGuiCount = 0,
	}
	local gui = playerGui()
	if gui == nil then
		return collected
	end
	for _, instance in gui:GetDescendants() do
		if instance:IsA("BillboardGui") or instance:IsA("SurfaceGui") then
			collected.WorldGuiCount += 1
		end
		if not instance:IsA("GuiObject") or isAudit(instance) or isWorldGui(instance) or not isShown(instance) then
			continue
		end
		local object = instance :: GuiObject
		if fullyClipped(object) or object.AbsoluteSize.X < 1 or object.AbsoluteSize.Y < 1 then
			continue
		end
		local ok, node = pcall(function(): Node
			local parent = object.Parent
			local parentLayout: string? = nil
			if parent ~= nil then
				if parent:FindFirstChildOfClass("UIListLayout") ~= nil then
					parentLayout = "UIListLayout"
				elseif parent:FindFirstChildOfClass("UIGridLayout") ~= nil then
					parentLayout = "UIGridLayout"
				end
			end
			local padding = object:FindFirstChildOfClass("UIPadding")
			local constraint = object:FindFirstChildOfClass("UITextSizeConstraint")
			local text = ""
			local bounds: { X: number, Y: number }? = nil
			local fits: boolean? = nil
			local wrapped = false
			local scaled = false
			local truncate = "None"
			local textSize = 0
			local alignX = "Center"
			local alignY = "Center"
			if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
				text = object.Text
				bounds = { X = object.TextBounds.X, Y = object.TextBounds.Y }
				fits = object.TextFits
				wrapped = object.TextWrapped
				scaled = object.TextScaled
				truncate = object.TextTruncate.Name
				textSize = object.TextSize
				alignX = object.TextXAlignment.Name
				alignY = object.TextYAlignment.Name
			end
			local imageTransparency: number? = nil
			if object:IsA("ImageLabel") or object:IsA("ImageButton") then
				imageTransparency = object.ImageTransparency
			end
			local host: string? = nil
			local hostCursor: Instance? = object
			while hostCursor ~= nil do
				if hostCursor:IsA("BillboardGui") then
					host = "BillboardGui"
					break
				end
				if hostCursor:IsA("SurfaceGui") then
					host = "SurfaceGui"
					break
				end
				hostCursor = hostCursor.Parent
			end
			return {
				Path = guiPath(object),
				Name = object.Name,
				ClassName = object.ClassName,
				ParentPath = if parent ~= nil and parent:IsA("GuiObject") then guiPath(parent) else nil,
				Text = text,
				Key = if resolveKey ~= nil and text ~= "" then resolveKey(text) else nil,
				Visible = true,
				AbsolutePosition = { X = object.AbsolutePosition.X, Y = object.AbsolutePosition.Y },
				AbsoluteSize = { X = object.AbsoluteSize.X, Y = object.AbsoluteSize.Y },
				TextBounds = bounds,
				TextFits = fits,
				TextWrapped = wrapped,
				TextScaled = scaled,
				TextTruncate = truncate,
				TextSize = textSize,
				TextXAlignment = alignX,
				TextYAlignment = alignY,
				AutomaticSize = object.AutomaticSize.Name,
				ClipsDescendants = object.ClipsDescendants,
				Active = object.Active,
				ZIndex = object.ZIndex,
				BackgroundTransparency = object.BackgroundTransparency,
				ImageTransparency = imageTransparency,
				UiScale = cumulativeScale(object),
				MinTextSize = if constraint ~= nil and constraint:IsA("UITextSizeConstraint") then constraint.MinTextSize else nil,
				MaxTextSize = if constraint ~= nil and constraint:IsA("UITextSizeConstraint") then constraint.MaxTextSize else nil,
				PaddingLeft = if padding ~= nil and padding:IsA("UIPadding") then padding.PaddingLeft.Offset + padding.PaddingLeft.Scale * object.AbsoluteSize.X else 0,
				PaddingRight = if padding ~= nil and padding:IsA("UIPadding") then padding.PaddingRight.Offset + padding.PaddingRight.Scale * object.AbsoluteSize.X else 0,
				PaddingTop = if padding ~= nil and padding:IsA("UIPadding") then padding.PaddingTop.Offset + padding.PaddingTop.Scale * object.AbsoluteSize.Y else 0,
				PaddingBottom = if padding ~= nil and padding:IsA("UIPadding") then padding.PaddingBottom.Offset + padding.PaddingBottom.Scale * object.AbsoluteSize.Y else 0,
				ParentLayout = parentLayout,
				SizeScaleX = object.Size.X.Scale,
				SizeOffsetX = object.Size.X.Offset,
				Host = host,
			}
		end)
		if ok then
			collected.GuiCount += 1
			if node.Text ~= nil and node.Text ~= "" then
				collected.TextCount += 1
			end
			table.insert(collected.Nodes, node)
		else
			warn(`[UI Localization Audit] Skipped {guiPath(instance)}: {node}`)
		end
	end
	return collected
end

local function publish(report: Report)
	local comparison = if lastReport ~= nil then UILocalizationAudit.compare(lastReport, report) else nil
	lastReport = report
	local summary = report.Summary
	local text = UILocalizationAudit.format(report, comparison)
	print(text)
	print("--- UILocalizationAudit JSON BEGIN ---")
	print(UILocalizationAudit.formatJson(report))
	print("--- UILocalizationAudit JSON END ---")
	setStatus(`Errors {summary.ErrorCount}  Warnings {summary.WarningCount}  Untested {summary.UntestedCount}`)
end

local function closedPopupNote(): UILocalizationAudit.UntestedItem
	return {
		Name = "Closed popups",
		Path = "ClosedPopups",
		Reason = "A visible scan does not open hidden screens. Run Scan all states, or open a popup and rescan. Closed screens are not treated as passing.",
	}
end

local function worldNote(count: number): UILocalizationAudit.UntestedItem?
	if count <= 0 then
		return nil
	end
	return {
		Name = "World GUI",
		Path = "WorldGui",
		Reason = `{count} BillboardGui or SurfaceGui objects are outside the screen audit. They are not treated as passing.`,
	}
end

local function scanCollected(collected: Collected, context: Context, entries: { Entry }?, includeStrings: boolean, extraUntested: { UILocalizationAudit.UntestedItem }?): Report
	local untested: { UILocalizationAudit.UntestedItem } = {}
	for _, item in extraUntested or {} do
		table.insert(untested, item)
	end
	local world = worldNote(collected.WorldGuiCount)
	if world ~= nil then
		table.insert(untested, world)
	end
	if entries == nil or #entries == 0 then
		table.insert(untested, {
			Name = "LocalizationTable",
			Path = "LocalizationService.KDefenceSimulator",
			Reason = "The localization table was not available, so translations were not checked.",
		})
	end
	return UILocalizationAudit.scan({
		Context = context,
		Nodes = collected.Nodes,
		Entries = if includeStrings then entries else nil,
		Untested = untested,
		Stats = {
			GuiCount = collected.GuiCount,
			TextCount = collected.TextCount,
			TranslationCount = if includeStrings and entries ~= nil then #entries * #UILocalizationAudit.languagesOf(entries) else 0,
		},
		IncludeLayout = true,
		IncludeStrings = includeStrings,
	})
end

local function scanVisible(locale: string?, includeClosedNote: boolean): Report
	local entries = readEntries()
	local context = currentContext("visible", locale)
	local known = phrasesFor(entries, UILocalizationAudit.languageCode(context.Locale))
	local collected = collect(function(text: string): string?
		return keyFor(text, known)
	end)
	local notes: { UILocalizationAudit.UntestedItem } = {}
	if includeClosedNote then
		table.insert(notes, closedPopupNote())
	end
	return scanCollected(collected, context, entries, false, notes)
end

local function scanTranslations(): Report
	local entries = readEntries()
	local context = currentContext("translations")
	local untested: { UILocalizationAudit.UntestedItem } = {}
	if #entries == 0 then
		table.insert(untested, {
			Name = "LocalizationTable",
			Path = "LocalizationService.KDefenceSimulator",
			Reason = "The localization table was not available, so translations were not checked.",
		})
	end
	return UILocalizationAudit.scan({
		Context = context,
		Entries = entries,
		Untested = untested,
		Stats = {
			GuiCount = 0,
			TextCount = 0,
			TranslationCount = #entries * math.max(#UILocalizationAudit.languagesOf(entries), 1),
		},
		IncludeLayout = false,
		IncludeStrings = true,
	})
end

local function textObjects(): { TextLabel | TextButton | TextBox }
	local objects: { TextLabel | TextButton | TextBox } = {}
	local gui = playerGui()
	if gui == nil then
		return objects
	end
	for _, instance in gui:GetDescendants() do
		if isAudit(instance) or not isShown(instance) then
			continue
		end
		if instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
			table.insert(objects, instance)
		end
	end
	return objects
end

local function captureText(): { SavedText }
	local saved: { SavedText } = {}
	for _, object in textObjects() do
		table.insert(saved, { Object = object, Text = object.Text })
	end
	return saved
end

local function restoreText(saved: { SavedText })
	for index = #saved, 1, -1 do
		local item = saved[index]
		pcall(function()
			if item.Object.Parent ~= nil then
				item.Object.Text = item.Text
			end
		end)
	end
end

local function applyPreview(saved: { SavedText }, fromPhrases: { Phrase }, toByKeyMap: { [string]: string })
	for _, item in saved do
		if item.Object.Parent == nil then
			continue
		end
		local nextText = translated(item.Text, fromPhrases, toByKeyMap)
		item.Object.Text = if nextText ~= nil then nextText else item.Text
	end
end

local function settle()
	RunService.Heartbeat:Wait()
	RunService.Heartbeat:Wait()
end

local function previewLocale(locale: string): Report
	local entries = readEntries()
	local player = Players.LocalPlayer
	local from = UILocalizationAudit.languageCode(Localization.currentLocale(player))
	local language = UILocalizationAudit.languageCode(locale)
	local saved = captureText()
	local report: Report? = nil
	local ok, err = pcall(function()
		applyPreview(saved, phrasesFor(entries, from), textByKey(entries, language))
		settle()
		report = scanVisible(locale, true)
	end)
	restoreText(saved)
	if not ok then
		error(err)
	end
	return report :: Report
end

local function previewAll(): Report
	local entries = readEntries()
	local player = Players.LocalPlayer
	local from = UILocalizationAudit.languageCode(Localization.currentLocale(player))
	local fromPhrases = phrasesFor(entries, from)
	local saved = captureText()
	local findings: { Finding } = {}
	local guiCount = 0
	local textCount = 0
	local context = currentContext("visible")
	local sawWorld = false
	local ok, err = pcall(function()
		for _, language in UILocalizationAudit.languagesOf(entries) do
			setStatus(`Preview {UILocalizationAudit.displayLocale(language)}`)
			applyPreview(saved, fromPhrases, textByKey(entries, language))
			settle()
			local report = scanVisible(language, false)
			guiCount = math.max(guiCount, report.Summary.GuiCount)
			textCount = math.max(textCount, report.Summary.TextCount)
			for _, finding in report.Findings do
				if finding.Path == "WorldGui" then
					if not sawWorld then
						sawWorld = true
						table.insert(findings, finding)
					end
				elseif finding.Type ~= "NOT_TESTED" then
					table.insert(findings, finding)
				end
			end
		end
	end)
	restoreText(saved)
	if not ok then
		error(err)
	end
	table.insert(findings, UILocalizationAudit.untestedFinding(closedPopupNote(), context))
	context.Locale = "all"
	return UILocalizationAudit.report(findings, {
		GuiCount = guiCount,
		TextCount = textCount,
		TranslationCount = 0,
	}, context)
end

local function requireController(name: string): any
	local controllers = ReplicatedStorage:WaitForChild("Controllers")
	local module = controllers:FindFirstChild(name)
	if module == nil or not module:IsA("ModuleScript") then
		error(`Missing controller {name}`)
	end
	return require(module)
end

local function settingsOpen(): boolean
	local gui = playerGui()
	local dim = if gui ~= nil then gui:FindFirstChild("OptionsDimGui") else nil
	return dim ~= nil and dim:IsA("ScreenGui") and dim.Enabled
end

local function openSettings(): () -> ()
	local wasOpen = settingsOpen()
	if not wasOpen then
		requireController("SettingsUIController").toggle()
		if not settingsOpen() then
			error("Settings did not open")
		end
	end
	return function()
		if not wasOpen then
			requireController("SettingsUIController").close()
		end
	end
end

local function openNotice(): () -> ()
	local notice = requireController("NotificationUIController")
	local wasOpen = notice.isOpen() == true
	if not wasOpen then
		notice.openManual()
	end
	return function()
		if not wasOpen then
			requireController("NotificationUIController").close()
		end
	end
end

local function openTitle(): () -> ()
	local titles = requireController("TitlePopupController")
	local wasOpen = titles.isOpen() == true
	if not wasOpen then
		titles.open()
	end
	return function()
		if not wasOpen then
			requireController("TitlePopupController").close()
		end
	end
end

local function showGui(method: string): () -> ()
	local gui = requireController("GuiController")
	local fn = gui[method]
	if type(fn) ~= "function" then
		error(`GuiController.{method} is missing`)
	end
	if fn() == false then
		error(`GuiController.{method} did not open`)
	end
	return function() end
end

local function openProfile(): () -> ()
	local list = requireController("LobbyPlayerListUIController")
	local directory = requireController("LobbyPlayerDirectoryController")
	local view = directory.getView()
	local player = Players.LocalPlayer
	local chosen: number? = nil
	if typeof(view) == "table" and typeof(view.ByUserId) == "table" then
		for userId in view.ByUserId :: { [number]: any } do
			if typeof(userId) == "number" and (player == nil or userId ~= player.UserId) then
				chosen = userId
				break
			end
		end
	end
	if chosen == nil then
		error("No other lobby player is available. Open a profile manually, then run Scan visible.")
	end
	if list.openProfileFor(chosen) ~= true then
		error("Profile did not open")
	end
	return function() end
end

local function openResult(victory: boolean): () -> ()
	local player = Players.LocalPlayer
	if player == nil then
		error("No local player")
	end
	local stageEnd = requireController("StageEndUIController")
	local wasShowing = false
	if type(stageEnd.isShowing) == "function" then
		wasShowing = stageEnd.isShowing() == true
	end
	stageEnd.show(victory, player)
	return function()
		if not wasShowing and type(stageEnd.hide) == "function" then
			stageEnd.hide()
		end
	end
end

local OPENERS: { [string]: () -> () -> () } = {
	scanVisible = function(): () -> ()
		return function() end
	end,
	showMainDeck = function(): () -> ()
		return showGui("showMainDeck")
	end,
	showUnitDeck = function(): () -> ()
		return showGui("showUnitDeck")
	end,
	showGacha = function(): () -> ()
		return showGui("showGacha")
	end,
	showSeasonPass = function(): () -> ()
		return showGui("showSeasonPass")
	end,
	showRaidParty = function(): () -> ()
		return showGui("showRaidParty")
	end,
	showAreaEntry = function(): () -> ()
		return showGui("showAreaEntry")
	end,
	showElementDungeon = function(): () -> ()
		return showGui("showElementDungeon")
	end,
	showShop = function(): () -> ()
		local gui = requireController("GuiController")
		if gui.show("Shop") == false then
			error("Shop did not open")
		end
		return function() end
	end,
	showAchievement = function(): () -> ()
		return showGui("showAchievement")
	end,
	showAura = function(): () -> ()
		return showGui("showAura")
	end,
	openSettings = openSettings,
	openNotice = openNotice,
	openTitle = openTitle,
	openProfile = openProfile,
	showVictory = function(): () -> ()
		return openResult(true)
	end,
	showDefeat = function(): () -> ()
		return openResult(false)
	end,
}

local function scanAll(): Report
	local entries = readEntries()
	local place = placeName()
	local base = currentContext("all")
	local known = phrasesFor(entries, UILocalizationAudit.languageCode(base.Locale))
	local findings: { Finding } = {}
	for _, finding in UILocalizationAudit.stringFindings(entries, base) do
		table.insert(findings, finding)
	end
	local guiSeen: { [string]: boolean } = {}
	local textSeen: { [string]: boolean } = {}
	local worldGuiCount = 0
	local guiController: any = nil
	local previousScreen: string? = nil
	local controllers = ReplicatedStorage:FindFirstChild("Controllers")
	local guiModule = if controllers ~= nil then controllers:FindFirstChild("GuiController") else nil
	if guiModule ~= nil and guiModule:IsA("ModuleScript") then
		local ok, gui = pcall(require, guiModule)
		if ok and type(gui) == "table" and type(gui.getCurrent) == "function" then
			guiController = gui
			previousScreen = gui.getCurrent()
		end
	end

	for _, scenario in UILocalizationAudit.scenarios(place) do
		setStatus(`Opening {scenario.Name}`)
		if scenario.Opener == nil then
			table.insert(findings, UILocalizationAudit.untestedFinding({
				Name = scenario.Name,
				Path = scenario.Id,
				Scenario = scenario.Id,
				Reason = scenario.Reason or "No opener is registered for this screen.",
			}, base))
			continue
		end
		local opener = OPENERS[scenario.Opener]
		if opener == nil then
			table.insert(findings, UILocalizationAudit.untestedFinding({
				Name = scenario.Name,
				Path = scenario.Id,
				Scenario = scenario.Id,
				Reason = `No Studio opener is registered for {scenario.Opener}.`,
			}, base))
			continue
		end
		local opened, result = pcall(opener)
		if not opened then
			table.insert(findings, UILocalizationAudit.untestedFinding({
				Name = scenario.Name,
				Path = scenario.Id,
				Scenario = scenario.Id,
				Reason = tostring(result),
			}, base))
			continue
		end
		local close = if type(result) == "function" then result :: () -> () else function() end
		local scanOk, scanErr = pcall(function()
			settle()
			local context = currentContext(scenario.Id)
			local collected = collect(function(text: string): string?
				return keyFor(text, known)
			end)
			for _, node in collected.Nodes do
				if guiSeen[node.Path] ~= true then
					guiSeen[node.Path] = true
				end
				if node.Text ~= nil and node.Text ~= "" and textSeen[node.Path] ~= true then
					textSeen[node.Path] = true
				end
			end
			local sceneReport = UILocalizationAudit.scan({
				Context = context,
				Nodes = collected.Nodes,
				IncludeLayout = true,
				IncludeStrings = false,
			})
			for _, finding in sceneReport.Findings do
				table.insert(findings, finding)
			end
			worldGuiCount = math.max(worldGuiCount, collected.WorldGuiCount)
		end)
		pcall(close)
		if not scanOk then
			table.insert(findings, UILocalizationAudit.untestedFinding({
				Name = scenario.Name,
				Path = scenario.Id,
				Scenario = scenario.Id,
				Reason = tostring(scanErr),
			}, base))
		end
	end

	if guiController ~= nil and previousScreen ~= nil and type(guiController.show) == "function" then
		pcall(function()
			guiController.show(previousScreen)
		end)
	end
	local world = worldNote(worldGuiCount)
	if world ~= nil then
		table.insert(findings, UILocalizationAudit.untestedFinding(world, base))
	end

	local guiCount = 0
	local textCount = 0
	for _ in guiSeen do
		guiCount += 1
	end
	for _ in textSeen do
		textCount += 1
	end
	return UILocalizationAudit.report(findings, {
		GuiCount = guiCount,
		TextCount = textCount,
		TranslationCount = #entries * math.max(#UILocalizationAudit.languagesOf(entries), 1),
	}, base)
end

local function run(action: () -> Report)
	if busy then
		setStatus("Audit already running")
		return
	end
	busy = true
	lastAction = function()
		run(action)
	end
	setStatus("Scanning")
	local ok, result = pcall(action)
	busy = false
	if not ok then
		warn(`[UI Localization Audit] {result}`)
		setStatus("Scan failed. See Output.")
		return
	end
	publish(result :: Report)
end

local function selectedLocale(): string
	if localeBox == nil then
		return "pt-BR"
	end
	local text = string.gsub(localeBox.Text, "^%s+", "")
	text = string.gsub(text, "%s+$", "")
	if text == "" then
		return "pt-BR"
	end
	return text
end

local function makeButton(parent: Instance, text: string, callback: () -> ()): TextButton
	local widget = Instance.new("TextButton")
	widget.Name = text
	widget.AutoLocalize = false
	widget.Size = UDim2.new(1, 0, 0, 28)
	widget.BackgroundColor3 = Color3.fromRGB(46, 38, 72)
	widget.BorderSizePixel = 0
	widget.Font = Enum.Font.GothamMedium
	widget.TextSize = 14
	widget.TextColor3 = Color3.fromRGB(245, 247, 250)
	widget.Text = text
	widget.Parent = parent
	widget.MouseButton1Click:Connect(callback)
	return widget
end

local function createPanel(gui: PlayerGui)
	local screen = Instance.new("ScreenGui")
	screen.Name = SCREEN_NAME
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.DisplayOrder = 100
	screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screen.Enabled = false

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(1, 0)
	panel.Position = UDim2.new(1, -12, 0, 48)
	panel.Size = UDim2.fromOffset(268, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.BackgroundColor3 = Color3.fromRGB(24, 20, 36)
	panel.BorderSizePixel = 0
	panel.Parent = screen

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 8)
	padding.PaddingBottom = UDim.new(0, 8)
	padding.PaddingLeft = UDim.new(0, 8)
	padding.PaddingRight = UDim.new(0, 8)
	padding.Parent = panel

	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 4)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = panel

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Size = UDim2.new(1, 0, 0, 20)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 15
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Color3.fromRGB(245, 247, 250)
	title.Text = "UI Localization Audit"
	title.AutoLocalize = false
	title.Parent = panel

	makeButton(panel, "Scan visible", function()
		run(function(): Report
			return scanVisible(nil, true)
		end)
	end)
	makeButton(panel, "Scan all states", function()
		run(scanAll)
	end)
	makeButton(panel, "Check translations", function()
		run(scanTranslations)
	end)

	local box = Instance.new("TextBox")
	box.Name = "Locale"
	box.Size = UDim2.new(1, 0, 0, 28)
	box.BackgroundColor3 = Color3.fromRGB(16, 14, 26)
	box.BorderSizePixel = 0
	box.Font = Enum.Font.Gotham
	box.TextSize = 14
	box.TextColor3 = Color3.fromRGB(245, 247, 250)
	box.PlaceholderText = "pt-BR"
	box.PlaceholderColor3 = Color3.fromRGB(160, 160, 176)
	box.Text = "pt-BR"
	box.ClearTextOnFocus = false
	box.AutoLocalize = false
	box.Parent = panel
	localeBox = box

	makeButton(panel, "Preview locale", function()
		local locale = selectedLocale()
		run(function(): Report
			return previewLocale(locale)
		end)
	end)
	makeButton(panel, "Preview all languages", function()
		run(previewAll)
	end)
	makeButton(panel, "Rescan", function()
		if lastAction ~= nil then
			lastAction()
		else
			setStatus("Scan once before rescan")
		end
	end)
	makeButton(panel, "Clear", function()
		lastReport = nil
		setStatus("Cleared")
	end)
	makeButton(panel, "Print report", function()
		if lastReport == nil then
			setStatus("No report yet")
			return
		end
		print(UILocalizationAudit.format(lastReport))
		print("--- UILocalizationAudit JSON BEGIN ---")
		print(UILocalizationAudit.formatJson(lastReport))
		print("--- UILocalizationAudit JSON END ---")
	end)
	makeButton(panel, "Generate fix plan", function()
		if lastReport == nil then
			setStatus("Scan once before a fix plan")
			return
		end
		local fixes = UILocalizationAutoFix.plan(lastReport.Findings)
		print(UILocalizationAutoFix.format(fixes))
		print("--- UILocalizationAutoFix JSON BEGIN ---")
		print(UILocalizationAutoFix.formatJson(fixes))
		print("--- UILocalizationAutoFix JSON END ---")
		local safe = #UILocalizationAutoFix.safeFixes(fixes)
		setStatus(`Fix plan: {safe} safe, not applied in Play`)
	end)

	local hint = Instance.new("TextLabel")
	hint.BackgroundTransparency = 1
	hint.Size = UDim2.new(1, 0, 0, 96)
	hint.Font = Enum.Font.Gotham
	hint.TextSize = 12
	hint.TextWrapped = true
	hint.TextXAlignment = Enum.TextXAlignment.Left
	hint.TextYAlignment = Enum.TextYAlignment.Top
	hint.TextColor3 = Color3.fromRGB(186, 190, 204)
	hint.Text = "Device Simulator is manual. Switch device, then Rescan. Preview does not change the player locale or saved data. Generate fix plan prints source edits. It does not change PlayerGui."
	hint.AutoLocalize = false
	hint.Parent = panel

	local status = Instance.new("TextLabel")
	status.BackgroundTransparency = 1
	status.Size = UDim2.new(1, 0, 0, 32)
	status.Font = Enum.Font.Gotham
	status.TextSize = 12
	status.TextWrapped = true
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextYAlignment = Enum.TextYAlignment.Top
	status.TextColor3 = Color3.fromRGB(245, 247, 250)
	status.Text = "Idle"
	status.AutoLocalize = false
	status.Parent = panel
	statusLabel = status

	screen.Parent = gui
	screenGui = screen
end

local function toggle()
	local gui = playerGui()
	if gui == nil then
		return
	end
	if screenGui == nil then
		createPanel(gui)
	end
	local screen = screenGui
	if screen ~= nil then
		screen.Enabled = not screen.Enabled
	end
end

function UILocalizationAuditController.init()
	if isInitialized or not RunService:IsStudio() or not RunService:IsClient() then
		return
	end
	isInitialized = true
	Localization.onChanged(function()
		setStatus(`Language changed to {Localization.currentLocale()}. Rescan to audit.`)
	end)

	local api = {
		scanVisible = function()
			run(function(): Report
				return scanVisible(nil, true)
			end)
		end,
		scanAll = function()
			run(scanAll)
		end,
		checkTranslations = function()
			run(scanTranslations)
		end,
		preview = function(locale: string)
			run(function(): Report
				return previewLocale(locale)
			end)
		end,
		previewAll = function()
			run(previewAll)
		end,
		rescan = function()
			if lastAction ~= nil then
				lastAction()
			end
		end,
		clear = function()
			lastReport = nil
			setStatus("Cleared")
		end,
		printReport = function()
			if lastReport ~= nil then
				print(UILocalizationAudit.format(lastReport))
				print("--- UILocalizationAudit JSON BEGIN ---")
				print(UILocalizationAudit.formatJson(lastReport))
				print("--- UILocalizationAudit JSON END ---")
			end
		end,
		fixPlan = function()
			if lastReport == nil then
				return
			end
			local fixes = UILocalizationAutoFix.plan(lastReport.Findings)
			print(UILocalizationAutoFix.format(fixes))
			print("--- UILocalizationAutoFix JSON BEGIN ---")
			print(UILocalizationAutoFix.formatJson(fixes))
			print("--- UILocalizationAutoFix JSON END ---")
		end,
	}
	_G.UILocalizationAudit = api
	print("[UI Localization Audit] Studio only. Ctrl+Shift+U opens the panel. Command bar: _G.UILocalizationAudit.scanVisible()")

	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed or input.KeyCode ~= Enum.KeyCode.U then
			return
		end
		if UserInputService:GetFocusedTextBox() ~= nil then
			return
		end
		local control = UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
		local shift = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
		if control and shift then
			toggle()
		end
	end)
end

return UILocalizationAuditController
