--!strict
--[[
	StageEnemySlot (Client)
	역할: 일반·나이트 입장창과 속성 던전 입장창이 같은 출현 유닛 슬롯을 씁니다.
	      정사각형 초상화, 등급 테두리, 하단 레벨, 보스 왕관·BOSS 배지는 여기서만 맞춥니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local BossRules = require(Util:WaitForChild("BossRules"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local StageEnemyPreview = require(Util:WaitForChild("StageEnemyPreview"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))

local COLOR_INK = Color3.fromRGB(33, 28, 48)
local COLOR_TEXT = Color3.fromRGB(245, 247, 251)
local COLOR_GOLD = Color3.fromRGB(255, 214, 74)
local COLOR_PURPLE = Color3.fromRGB(118, 91, 159)
local BOSS_STROKE_COLOR = Color3.fromRGB(255, 176, 64)
local FONT_BLACK = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.ExtraBold)

local warned: { [string]: boolean } = {}

local StageEnemySlot = {}

local function warnOnce(key: string, message: string)
	if warned[key] == true then
		return
	end
	warned[key] = true
	warn(message)
end

local function setPassive(gui: GuiObject)
	gui.Active = false
	gui.Interactable = false
	gui.Selectable = false
end

local function caption(parent: Instance, name: string): TextLabel
	local label = TextLabelUtil.create()
	label.Name = name
	label.BackgroundColor3 = Color3.new(0, 0, 0)
	label.BackgroundTransparency = 0.35
	label.BorderSizePixel = 0
	label.FontFace = FONT_BLACK
	label.Text = ""
	label.TextColor3 = COLOR_TEXT
	label.TextScaled = false
	label.TextWrapped = false
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Active = false
	label.ZIndex = 6
	label.Parent = parent
	local stroke = Instance.new("UIStroke")
	stroke.Name = "TextStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Thickness = 1
	stroke.Parent = label
	MintTextStyle.showOnDark(label)
	return label
end

local function roundCaption(label: TextLabel, cornerName: string, radius: number)
	local corner = label:FindFirstChild(cornerName)
	if corner == nil or not corner:IsA("UICorner") then
		local created = Instance.new("UICorner")
		created.Name = cornerName
		created.Parent = label
		corner = created
	end
	if corner ~= nil and corner:IsA("UICorner") then
		corner.CornerRadius = UDim.new(0, radius)
	end
	label.ClipsDescendants = true
end

local function findCaption(slot: Instance, name: string): TextLabel?
	local portrait = slot:FindFirstChild("Portrait")
	local found = if portrait ~= nil then portrait:FindFirstChild(name) else nil
	if found == nil then
		found = slot:FindFirstChild(name)
	end
	if found ~= nil and found:IsA("TextLabel") then
		return found
	end
	return nil
end

local function captionInset(strokeThickness: number, cornerRadius: number): number
	return math.max(2, math.ceil(strokeThickness), math.ceil(cornerRadius * 0.35))
end

function StageEnemySlot.layoutChrome(slot: GuiObject, icon: number, fitBossLabel: boolean?)
	local isBoss = string.sub(slot.Name, 1, 5) == "Boss_"
	local portrait = slot:FindFirstChild("Portrait")
	local cornerRadius = 4
	local strokeThickness = if isBoss then 2.5 else 1.5
	if portrait ~= nil and portrait:IsA("ImageLabel") then
		portrait.ClipsDescendants = true
		local corner = portrait:FindFirstChildOfClass("UICorner")
		if corner ~= nil then
			cornerRadius = corner.CornerRadius.Offset
		end
		local portraitStroke = portrait:FindFirstChild("PortraitStroke")
		if portraitStroke ~= nil and portraitStroke:IsA("UIStroke") then
			strokeThickness = portraitStroke.Thickness
		end
	end

	local inset = captionInset(strokeThickness, cornerRadius)
	local crownSize = math.clamp(math.floor(icon * 0.32), 12, 22)
	if fitBossLabel == true then
		crownSize = math.clamp(math.floor(icon * 0.26), 12, 20)
	end
	local crown = slot:FindFirstChild("Crown")
	if crown ~= nil and crown:IsA("ImageLabel") then
		crown.AnchorPoint = Vector2.new(0, 0)
		crown.Position = UDim2.fromOffset(inset, inset)
		crown.Size = UDim2.fromOffset(crownSize, crownSize)
	end

	local level = findCaption(slot, "Level")
	if level ~= nil then
		local edgeInset = math.max(1, math.ceil(strokeThickness / 2))
		local sideInset = edgeInset
		if cornerRadius > edgeInset then
			local remaining = cornerRadius - edgeInset
			local cut = cornerRadius - math.sqrt(math.max(0, cornerRadius * cornerRadius - remaining * remaining))
			sideInset = math.max(edgeInset, math.ceil(cut))
		end
		local inner = math.max(1, icon - (sideInset * 2))
		local barMin = if fitBossLabel == true then 14 else 12
		local barHeight = math.min(inner, math.clamp(math.floor(icon * 0.2), barMin, 18))
		local barRadius = math.min(math.floor(barHeight * 0.45), math.max(2, cornerRadius - edgeInset))
		level.AnchorPoint = Vector2.new(0.5, 1)
		level.Position = UDim2.new(0.5, 0, 1, -edgeInset)
		level.Size = UDim2.fromOffset(inner, barHeight)
		local textTrim = if fitBossLabel == true then 2 else 4
		level.TextSize = math.clamp(barHeight - textTrim, 10, 14)
		level.BackgroundTransparency = 0.5
		if fitBossLabel == true then
			level.TextTruncate = Enum.TextTruncate.None
			level.TextWrapped = false
		end
		roundCaption(level, "LevelCorner", barRadius)
	end

	local bossMark = findCaption(slot, "BossMark")
	if bossMark ~= nil then
		local inner = math.max(1, icon - (inset * 2))
		local badgeHeight = math.min(inner, math.clamp(math.floor(icon * 0.22), 12, 18))
		local badgeWidth = math.max(1, math.min(math.floor(icon * 0.46), inner - crownSize - 4))
		local textSize = math.clamp(badgeHeight - 2, 10, 14)
		if fitBossLabel == true then
			local function measured(size: number): number
				return TextService:GetTextSize(bossMark.Text, size, Enum.Font.GothamBold, Vector2.new(240, 40)).X + 2
			end
			local padX = 6
			textSize = math.clamp(math.floor(icon * 0.22), 11, 16)
			local function roomForBadge(): number
				return math.max(1, inner - crownSize - 4)
			end
			while textSize > 9 and measured(textSize) + padX > roomForBadge() do
				if padX > 2 then
					padX -= 2
				elseif crownSize > 12 and crown ~= nil and crown:IsA("ImageLabel") then
					crownSize -= 2
					crown.Size = UDim2.fromOffset(crownSize, crownSize)
				else
					textSize -= 1
				end
			end
			local available = roomForBadge()
			badgeWidth = math.min(available, measured(textSize) + padX)
			local levelReserve = math.clamp(math.floor(icon * 0.24), 14, 20)
			badgeHeight = math.min(math.max(textSize + 4, 12), math.max(12, inner - levelReserve - 2))
			bossMark.TextTruncate = Enum.TextTruncate.None
			bossMark.TextWrapped = false
		end
		local badgeRadius = math.min(math.floor(badgeHeight * 0.45), math.max(2, cornerRadius - inset))
		bossMark.AnchorPoint = Vector2.new(1, 0)
		bossMark.Position = UDim2.new(1, -inset, 0, inset)
		bossMark.Size = UDim2.fromOffset(badgeWidth, badgeHeight)
		bossMark.TextSize = textSize
		roundCaption(bossMark, "BossMarkCorner", badgeRadius)
	end
end

function StageEnemySlot.create(
	parent: Instance,
	areaId: number,
	stage: number,
	slot: StageEnemyPreview.EnemySlot,
	index: number,
	level: number
): Frame
	local host = Instance.new("Frame")
	host.Name = if slot.IsBoss then `Boss_{index}` else `Unit_{index}`
	host.BackgroundTransparency = 1
	host.BorderSizePixel = 0
	host.LayoutOrder = index
	host.Size = UDim2.fromOffset(48, 48)
	host.ClipsDescendants = false
	setPassive(host)
	host.Parent = parent

	local portrait = Instance.new("ImageLabel")
	portrait.Name = "Portrait"
	portrait.AnchorPoint = Vector2.new(0.5, 0.5)
	portrait.Position = UDim2.fromScale(0.5, 0.5)
	portrait.Size = UDim2.fromScale(1, 1)
	portrait.BackgroundColor3 = COLOR_INK
	portrait.BackgroundTransparency = 0
	portrait.BorderSizePixel = 0
	portrait.ScaleType = Enum.ScaleType.Crop
	portrait.ZIndex = 2
	portrait.ClipsDescendants = true
	setPassive(portrait)
	portrait.Parent = host

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = portrait

	local stroke = Instance.new("UIStroke")
	stroke.Name = "PortraitStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Thickness = if slot.IsBoss then 2.5 else 1.5
	stroke.Color = COLOR_PURPLE
	stroke.Parent = portrait
	if slot.IsBoss then
		stroke.Color = BOSS_STROKE_COLOR
	else
		local gradeColor = UnitTemplateUtil.getUnitGradeColor(slot.UnitId)
		if gradeColor == nil then
			warnOnce(
				`grade-{slot.UnitId}`,
				`[StageEnemySlot] 지역 {areaId} 스테이지 {stage} 유닛 {slot.UnitId} 등급색을 찾지 못했습니다.`
			)
		else
			stroke.Color = gradeColor
		end
	end

	local applied = UnitIconUtil.apply(portrait, slot.UnitId)
	if applied then
		UnitIconUtil.useContentRect(portrait)
		portrait.ScaleType = Enum.ScaleType.Crop
		portrait.ImageTransparency = 0
	else
		portrait.ImageTransparency = 1
		warnOnce(
			`icon-{slot.UnitId}`,
			`[StageEnemySlot] 지역 {areaId} 스테이지 {stage} 유닛 {slot.UnitId} 초상화를 적용하지 못했습니다.`
		)
	end

	local player = Players.LocalPlayer
	local levelLabel = caption(portrait, "Level")
	levelLabel.Text = if level > 0 and player ~= nil
		then Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.EnemyLevel, player, { level = level })
		else ""
	levelLabel.Visible = levelLabel.Text ~= ""
	levelLabel.AnchorPoint = Vector2.new(0.5, 1)
	levelLabel.Position = UDim2.new(0.5, 0, 1, -1)
	levelLabel.Size = UDim2.new(1, -8, 0.2, 0)
	levelLabel.BackgroundTransparency = 0.5
	levelLabel.ZIndex = 6
	roundCaption(levelLabel, "LevelCorner", 4)

	if not slot.IsBoss then
		return host
	end

	local bossMark = caption(portrait, "BossMark")
	bossMark.Text = if player ~= nil
		then Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.BossMark, player)
		else "BOSS"
	bossMark.Visible = true
	bossMark.TextColor3 = COLOR_GOLD
	bossMark.AnchorPoint = Vector2.new(1, 0)
	bossMark.Position = UDim2.new(1, -4, 0, 4)
	bossMark.ZIndex = 6
	roundCaption(bossMark, "BossMarkCorner", 4)

	local crown = Instance.new("ImageLabel")
	crown.Name = "Crown"
	crown.BackgroundTransparency = 1
	crown.BorderSizePixel = 0
	crown.AnchorPoint = Vector2.new(0, 0)
	crown.Position = UDim2.fromOffset(2, 2)
	crown.Size = UDim2.fromScale(0.34, 0.34)
	crown.ScaleType = Enum.ScaleType.Fit
	crown.ZIndex = 5
	setPassive(crown)
	crown.Parent = host
	local crowned = ItemIconUtil.apply(crown, BossRules.IconItemId)
	crown.ImageTransparency = if crowned then 0 else 1
	if not crowned then
		warnOnce("boss-crown", `[StageEnemySlot] 보스 왕관 아이템 아이콘({BossRules.IconItemId}) 적용에 실패했습니다.`)
	end
	return host
end

function StageEnemySlot.clear(parent: Instance)
	for _, child in parent:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

function StageEnemySlot.collect(parent: Instance): { Frame }
	local slots: { Frame } = {}
	local function take(child: Instance)
		if child:IsA("Frame") and (string.sub(child.Name, 1, 5) == "Boss_" or string.sub(child.Name, 1, 5) == "Unit_") then
			table.insert(slots, child)
		end
	end
	for _, child in parent:GetChildren() do
		take(child)
		if child.Name == "EnemyLine" then
			for _, nested in child:GetChildren() do
				take(nested)
			end
		end
	end
	table.sort(slots, function(left, right)
		return left.LayoutOrder < right.LayoutOrder
	end)
	return slots
end

-- 슬롯을 같은 크기의 행으로 나누고, 주어진 칸 안에 마지막 슬롯까지 맞춥니다.
function StageEnemySlot.arrange(grid: Frame, width: number, height: number, gap: number, fitBossLabel: boolean?): number
	local slots = StageEnemySlot.collect(grid)
	for _, slot in slots do
		slot.Parent = grid
	end
	for _, child in grid:GetChildren() do
		if child.Name == "EnemyLine" then
			child:Destroy()
		end
	end

	local columns = StageEnemyPreview.columnCount(#slots)
	local usedRows = if #slots == 0 then 0 else math.ceil(#slots / columns)
	local icon = 1
	if columns > 0 then
		icon = math.max(1, math.floor((width - (gap * math.max(0, columns - 1))) / columns))
	end
	if usedRows > 0 then
		local byHeight = math.floor((height - (gap * math.max(0, usedRows - 1))) / usedRows)
		icon = math.max(1, math.min(icon, byHeight))
	end
	local gridLayout = grid:FindFirstChild("EnemyGridLayout")
	if gridLayout ~= nil and gridLayout:IsA("UIListLayout") then
		gridLayout.Padding = UDim.new(0, gap)
		gridLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		gridLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	end
	grid.Size = UDim2.fromOffset(width, if usedRows == 0 then 0 else (usedRows * icon) + (gap * math.max(0, usedRows - 1)))
	if usedRows == 0 then
		return 0
	end

	for rowIndex = 1, usedRows do
		local row = Instance.new("Frame")
		row.Name = "EnemyLine"
		row.BackgroundTransparency = 1
		row.BorderSizePixel = 0
		row.LayoutOrder = rowIndex
		row.Size = UDim2.fromOffset(width, icon)
		row.Parent = grid
		local rowList = Instance.new("UIListLayout")
		rowList.FillDirection = Enum.FillDirection.Horizontal
		rowList.HorizontalAlignment = Enum.HorizontalAlignment.Center
		rowList.VerticalAlignment = Enum.VerticalAlignment.Center
		rowList.SortOrder = Enum.SortOrder.LayoutOrder
		rowList.Padding = UDim.new(0, gap)
		rowList.Parent = row

		for column = 1, columns do
			local slot = slots[(rowIndex - 1) * columns + column]
			if slot == nil then
				break
			end
			slot.Parent = row
			slot.Size = UDim2.fromOffset(icon, icon)
			local portrait = slot:FindFirstChild("Portrait")
			if portrait ~= nil and portrait:IsA("ImageLabel") then
				portrait.AnchorPoint = Vector2.new(0.5, 0.5)
				portrait.Position = UDim2.fromScale(0.5, 0.5)
				portrait.Size = UDim2.fromOffset(icon, icon)
				local corner = portrait:FindFirstChildOfClass("UICorner")
				if corner ~= nil then
					corner.CornerRadius = UDim.new(0, math.max(4, math.floor(icon * 0.16)))
				end
				local portraitStroke = portrait:FindFirstChild("PortraitStroke")
				if portraitStroke ~= nil and portraitStroke:IsA("UIStroke") then
					local isBoss = string.sub(slot.Name, 1, 5) == "Boss_"
					portraitStroke.Thickness = if isBoss then 2.5 else 1.5
				end
			end
			StageEnemySlot.layoutChrome(slot, icon, fitBossLabel)
		end
	end
	return #slots
end

return StageEnemySlot
