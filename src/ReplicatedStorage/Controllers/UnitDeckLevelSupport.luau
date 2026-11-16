--!strict
--[[
	UnitDeckLevelSupport (Client)
	역할: 유닛·덱 화면의 레벨 지원 버튼, 배지, 확인 팝업입니다.
	      적용 레벨은 TowerTierUtil 이 계산하고, 지정·해제 결과는 서버 응답만 따릅니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local UnitData = require(Data:WaitForChild("UnitData"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local UnitDeckGuiBuilder = require(Controllers:WaitForChild("UnitDeckGuiBuilder"))
local UnitPortraitUtil = require(Util:WaitForChild("UnitPortraitUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))

type PlayerData = PlayerDataSchema.PlayerData
type GuiRefs = UnitDeckGuiBuilder.UnitDeckGuiRefs

local KEYS = LocalizationKeys.UI.Deck
local MINT = Color3.fromRGB(98, 234, 212)
local INK = Color3.fromRGB(33, 26, 48)
local PANEL = Color3.fromRGB(36, 24, 68)
local CARD = Color3.fromRGB(46, 36, 78)
local TEXT = Color3.fromRGB(245, 247, 251)
local MUTED = Color3.fromRGB(196, 190, 214)
local CORAL = Color3.fromRGB(255, 156, 122)

local busy = false
local popup: GuiObject? = nil
local refresh: (() -> ())? = nil

local UnitDeckLevelSupport = {}

function UnitDeckLevelSupport.effectiveLevel(data: PlayerData, unitId: number): number
	return TowerTierUtil.getEffectiveUnitLevel(data, unitId)
end

function UnitDeckLevelSupport.previewAfterLevelUp(data: PlayerData, unitId: number): number?
	return TowerTierUtil.previewEffectiveAfterBaseLevelUp(data, unitId)
end

local function textOf(key: string, player: Player, args: Localization.TextArgs?): string
	local value = Localization.getTextAsync(key, player, args)
	if value == key then
		return ""
	end
	return value
end

local function reasonText(reason: string?, player: Player): string
	if reason == "InMatch" then
		return textOf(KEYS.LevelSupportInMatch, player)
	end
	if reason == "Unowned" then
		return textOf(KEYS.LevelSupportUnowned, player)
	end
	return textOf(KEYS.LevelSupportFailed, player)
end

function UnitDeckLevelSupport.syncButton(ui: GuiRefs, data: PlayerData, unitId: number?, player: Player)
	local owned = unitId ~= nil and TowerTierUtil.ownsUnit(data, unitId)
	local currentId = data.Account.LevelSupportUnitId
	local supporting = owned and unitId == currentId
	ui.SupportButton.Text = if supporting
		then textOf(KEYS.LevelSupportActive, player)
		else textOf(KEYS.LevelSupport, player)
	ui.SupportButton.Active = owned == true and not busy
	ui.SupportButton.AutoButtonColor = false
	ui.SupportButton.BackgroundColor3 = if supporting then MINT elseif owned then CARD else Color3.fromRGB(58, 50, 84)
	ui.SupportButton.TextColor3 = if supporting then INK elseif owned then MINT else MUTED
	local stroke = ui.SupportButton:FindFirstChild("SupportStroke")
	if stroke ~= nil and stroke:IsA("UIStroke") then
		stroke.Color = if owned then MINT else MUTED
	end
	local showNote = supporting == true
	ui.SupportNote.Text = if showNote then textOf(KEYS.LevelSupportLevelUpNote, player) else ""
	ui.SupportNote.Visible = showNote
	ui.SupportNote.Size = UDim2.fromOffset(ui.SupportNote.Size.X.Offset, if showNote then 16 else 0)
end

local function ensurePopup(ui: GuiRefs): GuiObject
	local existing = popup
	if existing ~= nil and existing.Parent == ui.Panel then
		return existing
	end
	local layer = Instance.new("TextButton")
	layer.Name = "LevelSupportPopup"
	layer.AutoButtonColor = false
	layer.AutoLocalize = false
	layer.Text = ""
	layer.BackgroundColor3 = Color3.new(0, 0, 0)
	layer.BackgroundTransparency = 0.4
	layer.BorderSizePixel = 0
	layer.Size = UDim2.fromScale(1, 1)
	layer.ZIndex = 40
	layer.Visible = false
	layer.Active = true
	layer.Parent = ui.Panel

	local card = Instance.new("Frame")
	card.Name = "Card"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.fromOffset(340, 0)
	card.AutomaticSize = Enum.AutomaticSize.Y
	card.BackgroundColor3 = PANEL
	card.BorderSizePixel = 0
	card.ZIndex = 41
	card.Parent = layer
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 12)
	corner.Parent = card
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 12)
	pad.PaddingBottom = UDim.new(0, 12)
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.Parent = card
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = card

	local function addLabel(name: string, size: number, color: Color3, order: number): TextLabel
		local item = Instance.new("TextLabel")
		item.Name = name
		item.AutoLocalize = false
		item.BackgroundTransparency = 1
		item.Size = UDim2.new(1, 0, 0, 0)
		item.AutomaticSize = Enum.AutomaticSize.Y
		item.Font = Enum.Font.GothamBold
		item.TextSize = size
		item.TextColor3 = color
		item.TextWrapped = true
		item.TextXAlignment = Enum.TextXAlignment.Left
		item.TextYAlignment = Enum.TextYAlignment.Top
		item.LayoutOrder = order
		item.ZIndex = 42
		item.Parent = card
		return item
	end

	addLabel("Title", 18, TEXT, 1)
	local row = Instance.new("Frame")
	row.Name = "Unit"
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 56)
	row.LayoutOrder = 2
	row.ZIndex = 42
	row.Parent = card
	local face = Instance.new("ImageLabel")
	face.Name = "Face"
	face.BackgroundColor3 = CARD
	face.BorderSizePixel = 0
	face.Size = UDim2.fromOffset(56, 56)
	face.ScaleType = Enum.ScaleType.Fit
	face.ZIndex = 42
	face.Parent = row
	local faceCorner = Instance.new("UICorner")
	faceCorner.CornerRadius = UDim.new(0, 8)
	faceCorner.Parent = face
	local name = addLabel("Name", 16, TEXT, 3)
	name.Parent = row
	name.Position = UDim2.fromOffset(64, 16)
	name.Size = UDim2.new(1, -64, 0, 24)
	name.AutomaticSize = Enum.AutomaticSize.None
	name.LayoutOrder = 0
	addLabel("Tier", 14, MINT, 4)
	addLabel("Change", 16, TEXT, 5)
	addLabel("Body", 13, MUTED, 6)
	addLabel("Higher", 13, MUTED, 7)
	addLabel("ReleaseNote", 13, MUTED, 8)
	addLabel("Extra", 13, CORAL, 9)
	local actions = Instance.new("Frame")
	actions.Name = "Actions"
	actions.BackgroundTransparency = 1
	actions.Size = UDim2.new(1, 0, 0, 40)
	actions.LayoutOrder = 10
	actions.ZIndex = 42
	actions.Parent = card
	local function actionButton(buttonName: string, x: number, color: Color3): TextButton
		local item = Instance.new("TextButton")
		item.Name = buttonName
		item.AutoLocalize = false
		item.BorderSizePixel = 0
		item.BackgroundColor3 = color
		item.TextColor3 = if color == MINT then INK else TEXT
		item.Font = Enum.Font.GothamBold
		item.TextSize = 14
		item.TextTruncate = Enum.TextTruncate.AtEnd
		item.Position = UDim2.fromOffset(x, 0)
		item.Size = UDim2.new(0.48, -4, 1, 0)
		item.ZIndex = 43
		local buttonCorner = Instance.new("UICorner")
		buttonCorner.CornerRadius = UDim.new(0, 8)
		buttonCorner.Parent = item
		item.Parent = actions
		return item
	end
	actionButton("Cancel", 0, CARD)
	local confirm = actionButton("Confirm", 0, MINT)
	confirm.AnchorPoint = Vector2.new(1, 0)
	confirm.Position = UDim2.fromScale(1, 0)

	popup = layer
	return layer
end

local function requestSupport(unitId: number): { Ok: boolean, Reason: string? }
	local folder = ReplicatedStorage:FindFirstChild("DeckRemotes")
	local remote = if folder ~= nil then folder:FindFirstChild("SetLevelSupport") else nil
	if remote == nil or not remote:IsA("RemoteFunction") then
		return { Ok = false, Reason = "Save" }
	end
	local ok, result = pcall(function()
		return remote:InvokeServer(unitId)
	end)
	if not ok or typeof(result) ~= "table" then
		return { Ok = false, Reason = "Save" }
	end
	return result :: { Ok: boolean, Reason: string? }
end

function UnitDeckLevelSupport.open(ui: GuiRefs, data: PlayerData, unitId: number, player: Player, onChanged: (() -> ())?)
	if busy or not TowerTierUtil.ownsUnit(data, unitId) then
		return
	end
	refresh = onChanged
	local layer = ensurePopup(ui)
	local card = layer:FindFirstChild("Card")
	if card == nil then
		return
	end
	local function labelNamed(name: string): TextLabel?
		local item = card:FindFirstChild(name, true)
		if item ~= nil and item:IsA("TextLabel") then
			return item
		end
		return nil
	end
	local title = labelNamed("Title")
	local tier = labelNamed("Tier")
	local change = labelNamed("Change")
	local body = labelNamed("Body")
	local higher = labelNamed("Higher")
	local releaseNote = labelNamed("ReleaseNote")
	local extra = labelNamed("Extra")
	local name = labelNamed("Name")
	local face = card:FindFirstChild("Face", true)
	local cancel = card:FindFirstChild("Cancel", true)
	local confirm = card:FindFirstChild("Confirm", true)
	if title == nil or tier == nil or change == nil or body == nil or higher == nil or releaseNote == nil or extra == nil or name == nil then
		return
	end
	if face ~= nil and face:IsA("ImageLabel") then
		UnitPortraitUtil.apply(face, unitId)
	end
	local unitName = UnitData.getLocalizedName(unitId, player) or ""
	name.Text = unitName
	title.Text = textOf(KEYS.LevelSupportTitle, player)
	local towerTier = TowerTierUtil.getTowerTier(data)
	local base = TowerTierUtil.getUnitLevel(data, unitId)
	local currentId = data.Account.LevelSupportUnitId
	local beforeLevel = TowerTierUtil.getEffectiveUnitLevel(data, unitId)
	local afterLevel = if currentId == unitId then base else TowerTierUtil.getSupportedLevel(data, unitId)
	tier.Text = textOf(KEYS.LevelSupportMyTier, player, { tier = towerTier })
	change.Text = textOf(KEYS.LevelSupportChange, player, { base = beforeLevel, effective = afterLevel })
	body.Text = textOf(KEYS.LevelSupportBody, player)
	higher.Text = textOf(KEYS.LevelSupportHigher, player)
	releaseNote.Text = textOf(KEYS.LevelSupportReleaseNote, player)
	local lines = {}
	if base >= towerTier then
		table.insert(lines, textOf(KEYS.LevelSupportBaseApplies, player))
	end
	if currentId > 0 and currentId ~= unitId then
		local currentName = UnitData.getLocalizedName(currentId, player) or tostring(currentId)
		table.insert(lines, textOf(KEYS.LevelSupportCurrent, player, { name = currentName }))
		table.insert(lines, textOf(KEYS.LevelSupportReplaceNote, player, { name = currentName }))
	end
	extra.Text = table.concat(lines, "\n")
	extra:SetAttribute("Notice", extra.Text)
	local confirmKey = KEYS.LevelSupportApply
	local nextId = unitId
	if currentId == unitId then
		confirmKey = KEYS.LevelSupportRelease
		nextId = 0
	elseif currentId > 0 then
		confirmKey = KEYS.LevelSupportChangeAction
	end
	if cancel ~= nil and cancel:IsA("TextButton") then
		cancel.Text = textOf(KEYS.LevelSupportCancel, player)
		cancel.Active = true
	end
	if confirm ~= nil and confirm:IsA("TextButton") then
		confirm.Text = textOf(confirmKey, player)
		confirm.Active = true
	end
	layer.Visible = true

	local function close()
		layer.Visible = false
	end
	if cancel ~= nil and cancel:IsA("TextButton") then
		local bound = cancel:GetAttribute("Bound")
		if bound ~= true then
			cancel:SetAttribute("Bound", true)
			cancel.Activated:Connect(function()
				if not busy then
					close()
				end
			end)
		end
	end
	if confirm ~= nil and confirm:IsA("TextButton") then
		confirm:SetAttribute("NextId", nextId)
		local bound = confirm:GetAttribute("Bound")
		if bound ~= true then
			confirm:SetAttribute("Bound", true)
			confirm.Activated:Connect(function()
				if busy then
					return
				end
				local target = confirm:GetAttribute("NextId")
				if typeof(target) ~= "number" then
					return
				end
				busy = true
				confirm.Active = false
				local result = requestSupport(target)
				busy = false
				local localPlayer = Players.LocalPlayer
				local done = refresh
				if result.Ok then
					SoundManager.playSfx("UIConfirm")
					close()
					if done ~= nil then
						done()
					end
					return
				end
				SoundManager.playSfx("UIError")
				if localPlayer ~= nil then
					local notice = extra:GetAttribute("Notice")
					local reason = reasonText(result.Reason, localPlayer)
					extra.Text = if typeof(notice) == "string" and notice ~= "" then `{notice}\n{reason}` else reason
				end
				confirm.Active = true
				if done ~= nil then
					done()
				end
			end)
		end
	end
end

return UnitDeckLevelSupport
