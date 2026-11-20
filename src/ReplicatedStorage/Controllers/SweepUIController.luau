--!strict
--[[
	SweepUIController (Client)
	역할: 일반·나이트 진입창의 소탕 버튼, 수량 선택, 합산 결과를 표시합니다.
	      확인은 선택한 진입창으로 돌아가고, 인게임 결과창처럼 로비로 이동하지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")

local Constants = require(Shared:WaitForChild("Constants"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local SweepContext = require(Shared:WaitForChild("SweepContext"))
local SweepRules = require(Shared:WaitForChild("SweepRules"))
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local Enums = require(Shared:WaitForChild("Enums"))
local AreaDisplayTextUtil = require(Shared:WaitForChild("Util"):WaitForChild("AreaDisplayTextUtil"))
local ItemIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("ItemIconUtil"))
local TextLabelUtil = require(Shared:WaitForChild("Util"):WaitForChild("TextLabelUtil"))
local DesignViewport = require(Shared:WaitForChild("Util"):WaitForChild("DesignViewport"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local ResultRewardCells = require(Controllers:WaitForChild("ResultRewardCells"))

local COLOR_MINT = Color3.fromRGB(98, 234, 212)
local COLOR_INK = Color3.fromRGB(33, 28, 48)
local COLOR_RAISED = Color3.fromRGB(48, 38, 63)
local COLOR_TEXT = Color3.fromRGB(245, 247, 251)
local COLOR_MUTED = Color3.fromRGB(186, 176, 204)
local STAR_EARNED = 10011
local STAR_UNEARNED = 10012
local SWEEP_TEXT_SIZE = 18

local function resolutionTextSize(designSize: number): number
	local camera = Workspace.CurrentCamera
	local viewport = if camera ~= nil and camera.ViewportSize.X > 0 and camera.ViewportSize.Y > 0
		then camera.ViewportSize
		else DesignViewport.Size
	local scale = DesignViewport.getScale(viewport)
	if DesignViewport.isReferenceScale(scale) then
		return designSize
	end
	return math.max(1, math.floor(designSize * scale + 0.5))
end

local SweepUIController = {}

local sweepButton: TextButton? = nil
local screenGui: ScreenGui? = nil
local picker: Frame? = nil
local resultPanel: Frame? = nil
local rewardTemplate: Frame? = nil
local pickerOpen = false
local localeRefreshBound = false
local resultOpen = false
local busy = false
local selectedCount = 1
local pendingRequestId: number? = nil
local requestSeq = 0
local clockToken = 0
local currentAreaId = 0
local currentStage = 0
local buttonShown = false
local pinnedQuote: SweepRules.Quote? = nil
local statusReason: string? = nil
local viewportConnection: RBXScriptConnection? = nil

local pickerRefs: { [string]: any } = {}
local resultRefs: { [string]: any } = {}
local resultCells: { Frame } = {}

local function player(): Player?
	return Players.LocalPlayer
end

local function text(key: string, args: { [string]: string }?): string
	return Localization.getTextAsync(key, player(), args)
end

local function corner(parent: Instance, radius: number)
	local uiCorner = Instance.new("UICorner")
	uiCorner.CornerRadius = UDim.new(0, radius)
	uiCorner.Parent = parent
end

local function stroke(parent: Instance, color: Color3, thickness: number): UIStroke
	local uiStroke = Instance.new("UIStroke")
	uiStroke.Color = color
	uiStroke.Thickness = thickness
	uiStroke.Parent = parent
	return uiStroke
end

local function namedStroke(parent: Instance, name: string): UIStroke
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing:IsA("UIStroke") then
		return existing
	end
	local created = Instance.new("UIStroke")
	created.Name = name
	created.Parent = parent
	return created
end

local function label(parent: Instance, name: string, size: number, color: Color3): TextLabel
	local created = TextLabelUtil.create()
	created.Name = name
	created.BackgroundTransparency = 1
	created.Font = Enum.Font.GothamBold
	created.TextSize = size
	created.TextColor3 = color
	created.TextXAlignment = Enum.TextXAlignment.Center
	created.TextYAlignment = Enum.TextYAlignment.Center
	created.TextWrapped = true
	created.Parent = parent
	return created
end

local function button(parent: Instance, name: string, caption: string): TextButton
	local created = Instance.new("TextButton")
	created.Name = name
	created.AutoButtonColor = false
	created.AutoLocalize = false
	created.Font = Enum.Font.GothamBold
	created.TextSize = 18
	created.Text = caption
	created.TextWrapped = true
	created.BackgroundColor3 = COLOR_RAISED
	created.TextColor3 = COLOR_TEXT
	created.BorderSizePixel = 0
	created.Parent = parent
	corner(created, 12)
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = 18
	limit.MinTextSize = 11
	limit.Parent = created
	return created
end

local function paintAction(target: TextButton, enabled: boolean, mint: boolean)
	target.Active = enabled
	target.AutoButtonColor = false
	target.BackgroundColor3 = if mint then COLOR_MINT else COLOR_RAISED
	target.TextColor3 = if mint then COLOR_INK else COLOR_TEXT
	target.TextTransparency = if enabled then 0 else 0.4
	target.BackgroundTransparency = if enabled then 0 else 0.35
end

local function reasonKey(reason: string?): string
	if reason == "stars" then
		return LocalizationKeys.UI.Sweep.NeedStars
	end
	if reason == "limit" then
		return LocalizationKeys.UI.Sweep.NoAttempts
	end
	if reason == "orbs" then
		return LocalizationKeys.UI.Sweep.NeedOrbs
	end
	if reason == "enter" then
		return LocalizationKeys.UI.Sweep.Locked
	end
	return LocalizationKeys.UI.Sweep.Unavailable
end

local function nextRequestId(): number
	requestSeq += 1
	local unixMs = math.floor(TimeUtil.getCurrentUnixTime() * 1000)
	if unixMs < 1 then
		unixMs = math.floor(os.clock() * 1000) + 1
	end
	return unixMs * 1000 + (requestSeq % 1000)
end

local function currentWallet(data: PlayerDataSchema.PlayerData?): SweepRules.Wallet?
	if data == nil or currentAreaId <= 0 or currentStage <= 0 then
		return nil
	end
	local now = TimeUtil.getCurrentUnixTime()
	if not TimeUtil.isServerUnixReady(now) then
		return nil
	end
	return SweepContext.wallet(data, currentAreaId, currentStage, now, TimeUtil.dateStampFromUnix(now))
end

local function subtitle(): string
	local localPlayer = player()
	local areaName = AreaDisplayTextUtil.getLocalizedAreaName(currentAreaId, localPlayer)
	local stageName = AreaDisplayTextUtil.getStageDisplayName(currentStage, localPlayer)
	local area = AreaData.getArea(currentAreaId)
	local mode = ""
	if area ~= nil and area.AreaType == Enums.AreaType.Night then
		mode = text(LocalizationKeys.UI.Result.ModeNight)
	elseif area ~= nil then
		mode = text(LocalizationKeys.UI.Result.ModeNormal)
	end
	return `{areaName} · {mode} · {stageName}`
end

local function clearResultCells()
	for _, cell in resultCells do
		cell:Destroy()
	end
	table.clear(resultCells)
end

local function mountItem(parent: Instance, name: string, order: number, caption: string, itemId: number, amount: number)
	local template = rewardTemplate
	if template == nil then
		return
	end
	local cell = ResultRewardCells.mount(parent, template, name, order, caption, function(icon, count)
		count.Visible = true
		count.Text = `+{amount}`
		ItemIconUtil.apply(icon, itemId)
	end)
	if cell ~= nil then
		table.insert(resultCells, cell)
	end
end

local function mountReward(parent: Instance, name: string, order: number, caption: string, rewardId: number)
	local template = rewardTemplate
	if template == nil then
		return
	end
	local cell = ResultRewardCells.mount(parent, template, name, order, caption, function(icon, count, rewardStroke)
		DailyReward.applySlot(icon, count, rewardId, false, rewardStroke, if rewardStroke ~= nil then rewardStroke.Color else nil)
	end)
	if cell ~= nil then
		table.insert(resultCells, cell)
	end
end

local function fitOverlay(panel: Frame)
	local camera = Workspace.CurrentCamera
	local viewport = if camera ~= nil then camera.ViewportSize else Vector2.new(1280, 720)
	local width = math.clamp(viewport.X - 24, 280, 440)
	local height = math.clamp(viewport.Y - 24, 360, 640)
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(width, height)

	local scroll = panel:FindFirstChild("Body")
	local footer = panel:FindFirstChild("Footer")
	local header = panel:FindFirstChild("Header")
	local headerBottom = 12
	if header ~= nil and header:IsA("GuiObject") then
		headerBottom = header.Position.Y.Offset + header.Size.Y.Offset
	end
	local footerHeight = 64
	if footer ~= nil and footer:IsA("GuiObject") then
		footer.Position = UDim2.fromOffset(12, height - footerHeight)
		footer.Size = UDim2.fromOffset(width - 24, 52)
	end
	if scroll ~= nil and scroll:IsA("GuiObject") then
		local top = headerBottom + 8
		scroll.Position = UDim2.fromOffset(12, top)
		scroll.Size = UDim2.fromOffset(width - 24, math.max(80, height - top - footerHeight - 8))
	end
end

local function bindViewport()
	if viewportConnection ~= nil then
		viewportConnection:Disconnect()
		viewportConnection = nil
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	viewportConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
		if picker ~= nil and pickerOpen then
			fitOverlay(picker)
		end
		if resultPanel ~= nil and resultOpen then
			fitOverlay(resultPanel)
		end
	end)
end

local function paintStars(frame: Instance, stars: number)
	for index = 1, SweepRules.RequiredStars do
		local icon = frame:FindFirstChild(`Star{index}`)
		if icon ~= nil and icon:IsA("ImageLabel") then
			ItemIconUtil.apply(icon, if index <= stars then STAR_EARNED else STAR_UNEARNED)
		end
	end
end

local function paintPickerRewards(quote: SweepRules.Quote)
	local holder = pickerRefs.Rewards
	if holder == nil then
		return
	end
	for _, child in holder:GetChildren() do
		if child:IsA("Frame") and child.Name ~= "Padding" then
			child:Destroy()
		end
	end
	local template = rewardTemplate
	if template == nil then
		return
	end
	local order = 1
	local function addItem(name: string, itemId: number, amount: number, caption: string)
		local cell = ResultRewardCells.mount(holder, template, name, order, caption, function(icon, count)
			count.Visible = true
			count.Text = `+{amount}`
			ItemIconUtil.apply(icon, itemId)
		end)
		if cell ~= nil then
			order += 1
		end
	end
	addItem("Gold", Constants.ItemId.Gold, quote.Gold, text(LocalizationKeys.UI.Result.ClearGold))
	addItem("Pass", ResultRewardCells.PassXpItemId, quote.PassXp, text(LocalizationKeys.UI.Result.PassXp))
	for _, rewardId in quote.DailyRewardIds or {} do
		local cell = ResultRewardCells.mount(holder, template, `Daily_{rewardId}`, order, text(LocalizationKeys.UI.Result.DailyReward), function(icon, count, rewardStroke)
			DailyReward.applySlot(icon, count, rewardId, false, rewardStroke, if rewardStroke ~= nil then rewardStroke.Color else nil)
		end)
		if cell ~= nil then
			order += 1
		end
	end
end

local function paintPicker(quote: SweepRules.Quote)
	local titleLabel = pickerRefs.Title
	local info = pickerRefs.Info
	local orbs = pickerRefs.Orbs
	local remaining = pickerRefs.Remaining
	local countLabel = pickerRefs.Count
	local cost = pickerRefs.Cost
	local expected = pickerRefs.Expected
	local dailyDone = pickerRefs.DailyDone
	local status = pickerRefs.Status
	local minus = pickerRefs.Minus
	local plus = pickerRefs.Plus
	local maxButton = pickerRefs.Max
	local cancel = pickerRefs.Cancel
	local confirm = pickerRefs.Confirm
	local stars = pickerRefs.Stars
	if titleLabel ~= nil and titleLabel:IsA("TextLabel") then
		titleLabel.Text = text(LocalizationKeys.UI.Sweep.Title)
	end
	if info ~= nil and info:IsA("TextLabel") then
		info.Text = subtitle()
	end
	if stars ~= nil then
		local data = PlayerDataController.get()
		paintStars(stars, if data ~= nil then SweepContext.countStars(data, currentAreaId, currentStage) else 0)
	end
	if orbs ~= nil and orbs:IsA("TextLabel") then
		orbs.Text = text(LocalizationKeys.UI.Sweep.OwnedOrbs, { count = tostring(quote.AvailableOrbs) })
	end
	if remaining ~= nil and remaining:IsA("TextLabel") then
		remaining.Text = text(LocalizationKeys.UI.Sweep.Remaining, {
			remaining = tostring(quote.Remaining),
			limit = tostring(quote.Limit),
		})
	end
	if countLabel ~= nil and countLabel:IsA("TextLabel") then
		countLabel.Text = text(LocalizationKeys.UI.Sweep.Times, { count = tostring(quote.Shown) })
	end
	if cost ~= nil and cost:IsA("TextLabel") then
		cost.Text = text(LocalizationKeys.UI.Sweep.Cost, { count = tostring(quote.TotalCost) })
	end
	if expected ~= nil and expected:IsA("TextLabel") then
		expected.Text = text(LocalizationKeys.UI.Sweep.Expected)
	end
	if dailyDone ~= nil and dailyDone:IsA("TextLabel") then
		dailyDone.Visible = quote.DailyDone
		dailyDone.Text = text(LocalizationKeys.UI.Sweep.DailyDone)
	end
	if status ~= nil and status:IsA("TextLabel") then
		local reason = statusReason or quote.Blocked
		status.Visible = reason ~= nil and reason ~= ""
		status.Text = if reason ~= nil then text(reasonKey(reason)) else ""
	end
	local canStep = not busy and quote.MaxCount >= 1 and quote.Blocked == nil
	if minus ~= nil and minus:IsA("TextButton") then
		paintAction(minus, canStep and quote.Shown > 1, false)
		minus.Text = "-"
	end
	if plus ~= nil and plus:IsA("TextButton") then
		paintAction(plus, canStep and quote.Shown < quote.MaxCount, false)
		plus.Text = "+"
	end
	if maxButton ~= nil and maxButton:IsA("TextButton") then
		paintAction(maxButton, canStep and quote.Shown < quote.MaxCount, false)
		maxButton.Text = text(LocalizationKeys.UI.Sweep.Max, { count = tostring(quote.MaxCount) })
	end
	if cancel ~= nil and cancel:IsA("TextButton") then
		paintAction(cancel, not busy, false)
		cancel.Text = text(LocalizationKeys.UI.Sweep.Cancel)
	end
	if confirm ~= nil and confirm:IsA("TextButton") then
		local enabled = canStep and quote.Shown >= 1 and quote.Shown <= quote.MaxCount
		paintAction(confirm, enabled, true)
		confirm.Text = if busy
			then text(LocalizationKeys.UI.Sweep.Busy)
			else text(LocalizationKeys.UI.Sweep.Confirm, { count = tostring(quote.Shown) })
	end
	paintPickerRewards(quote)
end

local function paintButton(wallet: SweepRules.Wallet?)
	local target = sweepButton
	if target == nil then
		return
	end
	target.Visible = buttonShown
	if not buttonShown then
		return
	end
	local blocked = if wallet == nil then "stage" else SweepRules.blockReason(wallet)
	local enabled = blocked == nil and not busy and not pickerOpen and not resultOpen
	target.Active = enabled
	target.TextTransparency = if enabled then 0 else 0.25
	target.BackgroundTransparency = if enabled then 0 else 0.25
	local textStroke = target:FindFirstChild("TextStroke")
	if textStroke ~= nil and textStroke:IsA("UIStroke") then
		textStroke.Transparency = if enabled then 0 else 0.25
	end
	local panelStroke = target:FindFirstChild("PanelStroke")
	if panelStroke ~= nil and panelStroke:IsA("UIStroke") then
		panelStroke.Transparency = if enabled then 0.15 else 0.4
	end
	if busy then
		target.Text = text(LocalizationKeys.UI.Sweep.Busy)
		return
	end
	if blocked ~= nil or wallet == nil then
		target.Text = text(reasonKey(blocked))
		return
	end
	target.Text = text(LocalizationKeys.UI.Sweep.Button, {
		remaining = tostring(wallet.Remaining),
		limit = tostring(wallet.Limit),
	})
end

local function refresh(resetCount: boolean)
	local data = PlayerDataController.get()
	local wallet = currentWallet(data)
	paintButton(wallet)
	if not pickerOpen or picker == nil then
		return
	end
	if wallet == nil then
		return
	end
	if resetCount then
		selectedCount = 1
		pinnedQuote = nil
		statusReason = nil
	end
	local quote = pinnedQuote
	if quote == nil then
		quote = SweepRules.quote(wallet, selectedCount)
		if quote.MaxCount >= 1 and selectedCount ~= quote.Shown then
			selectedCount = quote.Shown
		end
	else
		selectedCount = quote.Shown
	end
	paintPicker(quote)
	if picker ~= nil then
		fitOverlay(picker)
	end
end

local function stopClock()
	clockToken += 1
end

local function startClock()
	stopClock()
	local token = clockToken
	task.spawn(function()
		while token == clockToken and pickerOpen do
			task.wait(1)
			if token ~= clockToken or not pickerOpen or pinnedQuote ~= nil then
				continue
			end
			refresh(false)
		end
	end)
end

local function setOverlaysVisible()
	local gui = screenGui
	if gui ~= nil then
		gui.Enabled = pickerOpen or resultOpen
	end
	if picker ~= nil then
		picker.Visible = pickerOpen
	end
	if resultPanel ~= nil then
		resultPanel.Visible = resultOpen
	end
	if pickerOpen or resultOpen then
		bindViewport()
	elseif viewportConnection ~= nil then
		viewportConnection:Disconnect()
		viewportConnection = nil
	end
end

local function showResult(receipt: { [string]: any })
	local count = if typeof(receipt.Count) == "number" then math.floor(receipt.Count) else 0
	local gold = if typeof(receipt.Gold) == "number" then math.floor(receipt.Gold) else 0
	local passXp = if typeof(receipt.PassXp) == "number" then math.floor(receipt.PassXp) else 0
	local orbSpent = if typeof(receipt.OrbSpent) == "number" then math.floor(receipt.OrbSpent) else 0
	local remaining = if typeof(receipt.Remaining) == "number" then math.floor(receipt.Remaining) else 0
	local limit = if typeof(receipt.Limit) == "number" then math.floor(receipt.Limit) else IngameConstants.Sweep.DailyLimit
	local titleLabel = resultRefs.Title
	local spent = resultRefs.Spent
	local left = resultRefs.Remaining
	local confirm = resultRefs.Confirm
	local holder = resultRefs.Rewards
	if titleLabel ~= nil and titleLabel:IsA("TextLabel") then
		titleLabel.Text = text(LocalizationKeys.UI.Sweep.ResultTitle, { count = tostring(count) })
	end
	if spent ~= nil and spent:IsA("TextLabel") then
		spent.Text = text(LocalizationKeys.UI.Sweep.OrbSpent, { count = tostring(orbSpent) })
	end
	if left ~= nil and left:IsA("TextLabel") then
		left.Text = text(LocalizationKeys.UI.Sweep.RemainingAfter, {
			remaining = tostring(remaining),
			limit = tostring(limit),
		})
	end
	if confirm ~= nil and confirm:IsA("TextButton") then
		paintAction(confirm, true, true)
		confirm.Text = text(LocalizationKeys.UI.Result.Confirm)
	end
	clearResultCells()
	if holder ~= nil then
		local order = 1
		mountItem(holder, "Gold", order, text(LocalizationKeys.UI.Result.ClearGold), Constants.ItemId.Gold, gold)
		order += 1
		mountItem(holder, "Pass", order, text(LocalizationKeys.UI.Result.PassXp), ResultRewardCells.PassXpItemId, passXp)
		order += 1
		if typeof(receipt.DailyRewardIds) == "table" then
			for _, rewardId in receipt.DailyRewardIds do
				if typeof(rewardId) == "number" then
					mountReward(holder, `Daily_{rewardId}`, order, text(LocalizationKeys.UI.Result.DailyReward), math.floor(rewardId))
					order += 1
				end
			end
		end
		if typeof(receipt.Bonus) == "table" then
			for _, entry in receipt.Bonus do
				if typeof(entry) == "table" and typeof(entry.Id) == "number" then
					local captionKey = if entry.Kind == "Star"
						then LocalizationKeys.UI.Result.StarReward
						elseif entry.Kind == "Title" then LocalizationKeys.UI.Result.Reward
						else LocalizationKeys.UI.Result.ClearReward
					mountReward(holder, `Bonus_{entry.Id}_{order}`, order, text(captionKey), math.floor(entry.Id))
					order += 1
				end
			end
		end
	end
	pickerOpen = false
	resultOpen = true
	stopClock()
	setOverlaysVisible()
	if resultPanel ~= nil then
		fitOverlay(resultPanel)
	end
	refresh(false)
end

local function remote(): RemoteFunction?
	local folder = ReplicatedStorage:FindFirstChild("SweepRemotes")
	if folder == nil then
		return nil
	end
	local request = folder:FindFirstChild("RequestSweep")
	if request == nil or not request:IsA("RemoteFunction") then
		return nil
	end
	return request
end

local function invoke(requestId: number, count: number): { [string]: any }?
	local OperationConfigController = require(Controllers:WaitForChild("OperationConfigController"))
	local blocked = OperationConfigController.spendBlock("Sweep")
	if blocked ~= nil then
		OperationConfigController.show(blocked)
		return nil
	end
	local request = remote()
	if request == nil then
		return nil
	end
	local ok, result = pcall(function()
		return request:InvokeServer({
			RequestId = requestId,
			AreaId = currentAreaId,
			Stage = currentStage,
			Count = count,
		})
	end)
	if not ok or typeof(result) ~= "table" then
		return nil
	end
	return result
end

local function confirmSweep()
	if busy or not pickerOpen then
		return
	end
	local data = PlayerDataController.get()
	local wallet = currentWallet(data)
	if wallet == nil then
		return
	end
	local quote = pinnedQuote or SweepRules.quote(wallet, selectedCount)
	if quote.Blocked ~= nil or quote.MaxCount < 1 or quote.Shown < 1 or quote.Shown > quote.MaxCount then
		statusReason = quote.Blocked
		paintPicker(quote)
		return
	end
	busy = true
	statusReason = nil
	paintPicker(quote)
	paintButton(wallet)
	local requestId = pendingRequestId or nextRequestId()
	pendingRequestId = requestId
	local response = invoke(requestId, quote.Shown)
	if response == nil then
		response = invoke(requestId, quote.Shown)
	end
	busy = false
	if response == nil then
		statusReason = "stage"
		pinnedQuote = nil
		refresh(false)
		return
	end
	if response.Ok == true and typeof(response.Result) == "table" then
		pendingRequestId = nil
		pinnedQuote = nil
		statusReason = nil
		showResult(response.Result)
		return
	end
	if response.Reason == "save" then
		statusReason = "stage"
		refresh(false)
		return
	end
	pendingRequestId = nil
	statusReason = if typeof(response.Reason) == "string" then response.Reason else "stage"
	if typeof(response.Quote) == "table" and typeof(response.Quote.Shown) == "number" and typeof(response.Quote.MaxCount) == "number" then
		pinnedQuote = response.Quote :: any
		selectedCount = math.floor(response.Quote.Shown)
	else
		pinnedQuote = nil
	end
	refresh(false)
end

local function hideResult()
	resultOpen = false
	clearResultCells()
	setOverlaysVisible()
	refresh(false)
end

local function hidePicker()
	if busy then
		return
	end
	pickerOpen = false
	pinnedQuote = nil
	statusReason = nil
	stopClock()
	setOverlaysVisible()
	refresh(false)
end

function SweepUIController.dismiss()
	if busy then
		return
	end
	pickerOpen = false
	resultOpen = false
	pinnedQuote = nil
	statusReason = nil
	stopClock()
	clearResultCells()
	setOverlaysVisible()
	refresh(false)
end

local function openPicker()
	if busy or pickerOpen or resultOpen or not buttonShown then
		return
	end
	local wallet = currentWallet(PlayerDataController.get())
	if wallet == nil or SweepRules.blockReason(wallet) ~= nil then
		refresh(false)
		return
	end
	selectedCount = 1
	pinnedQuote = nil
	statusReason = nil
	pickerOpen = true
	setOverlaysVisible()
	startClock()
	refresh(true)
end

local function changeCount(delta: number)
	if busy then
		return
	end
	pinnedQuote = nil
	statusReason = nil
	local wallet = currentWallet(PlayerDataController.get())
	if wallet == nil then
		return
	end
	local quote = SweepRules.quote(wallet, selectedCount)
	if quote.MaxCount < 1 then
		refresh(false)
		return
	end
	if delta == 0 then
		selectedCount = quote.MaxCount
	else
		selectedCount = SweepRules.stepCount(selectedCount, quote.MaxCount, delta)
	end
	refresh(false)
end

local function buildOverlay()
	local localPlayer = player()
	if localPlayer == nil or screenGui ~= nil then
		return
	end
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	local uiFolder = Shared:WaitForChild("ui")
	local template = uiFolder:WaitForChild("RewardTemplate")
	if template:IsA("Frame") then
		rewardTemplate = template
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "SweepGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 45
	gui.Enabled = false
	gui.Parent = playerGui
	screenGui = gui

	local dimmer = Instance.new("TextButton")
	dimmer.Name = "Dimmer"
	dimmer.AutoButtonColor = false
	dimmer.Text = ""
	dimmer.BackgroundColor3 = Color3.new(0, 0, 0)
	dimmer.BackgroundTransparency = 0.45
	dimmer.Size = UDim2.fromScale(1, 1)
	dimmer.Modal = true
	dimmer.Parent = gui

	local function panel(name: string): Frame
		local created = Instance.new("Frame")
		created.Name = name
		created.BackgroundColor3 = Color3.fromRGB(24, 18, 40)
		created.BorderSizePixel = 0
		created.Visible = false
		created.Parent = gui
		corner(created, 18)
		stroke(created, COLOR_MINT, 1.5)
		return created
	end

	local function header(parent: Frame, height: number): Frame
		local created = Instance.new("Frame")
		created.Name = "Header"
		created.BackgroundTransparency = 1
		created.Position = UDim2.fromOffset(12, 12)
		created.Size = UDim2.new(1, -24, 0, height)
		created.Parent = parent
		return created
	end

	local function body(parent: Frame): ScrollingFrame
		local created = Instance.new("ScrollingFrame")
		created.Name = "Body"
		created.BackgroundTransparency = 1
		created.BorderSizePixel = 0
		created.ScrollBarThickness = 6
		created.AutomaticCanvasSize = Enum.AutomaticSize.Y
		created.CanvasSize = UDim2.new()
		created.Parent = parent
		local list = Instance.new("UIListLayout")
		list.Padding = UDim.new(0, 8)
		list.SortOrder = Enum.SortOrder.LayoutOrder
		list.Parent = created
		return created
	end

	local function footer(parent: Frame): Frame
		local created = Instance.new("Frame")
		created.Name = "Footer"
		created.BackgroundTransparency = 1
		created.Parent = parent
		return created
	end

	picker = panel("Picker")
	local pickerHeader = header(picker, 188)
	pickerRefs.Title = label(pickerHeader, "Title", 22, COLOR_TEXT)
	pickerRefs.Title.Size = UDim2.new(1, 0, 0, 28)
	pickerRefs.Info = label(pickerHeader, "Info", 15, COLOR_MUTED)
	pickerRefs.Info.Position = UDim2.fromOffset(0, 30)
	pickerRefs.Info.Size = UDim2.new(1, 0, 0, 36)
	local stars = Instance.new("Frame")
	stars.Name = "Stars"
	stars.BackgroundTransparency = 1
	stars.Position = UDim2.fromOffset(0, 70)
	stars.Size = UDim2.new(1, 0, 0, 28)
	stars.Parent = pickerHeader
	pickerRefs.Stars = stars
	local starList = Instance.new("UIListLayout")
	starList.FillDirection = Enum.FillDirection.Horizontal
	starList.HorizontalAlignment = Enum.HorizontalAlignment.Center
	starList.Padding = UDim.new(0, 4)
	starList.Parent = stars
	for index = 1, SweepRules.RequiredStars do
		local icon = Instance.new("ImageLabel")
		icon.Name = `Star{index}`
		icon.BackgroundTransparency = 1
		icon.Size = UDim2.fromOffset(28, 28)
		icon.Parent = stars
	end
	pickerRefs.Orbs = label(pickerHeader, "Orbs", 14, COLOR_TEXT)
	pickerRefs.Orbs.Position = UDim2.fromOffset(0, 104)
	pickerRefs.Orbs.Size = UDim2.new(0.5, -4, 0, 24)
	pickerRefs.Remaining = label(pickerHeader, "Remaining", 14, COLOR_TEXT)
	pickerRefs.Remaining.Position = UDim2.new(0.5, 4, 0, 104)
	pickerRefs.Remaining.Size = UDim2.new(0.5, -4, 0, 24)
	local stepper = Instance.new("Frame")
	stepper.Name = "Stepper"
	stepper.BackgroundTransparency = 1
	stepper.Position = UDim2.fromOffset(0, 132)
	stepper.Size = UDim2.new(1, 0, 0, 48)
	stepper.Parent = pickerHeader
	pickerRefs.Minus = button(stepper, "Minus", "-")
	pickerRefs.Minus.Size = UDim2.fromOffset(48, 48)
	pickerRefs.Count = label(stepper, "Count", 22, COLOR_TEXT)
	pickerRefs.Count.Position = UDim2.fromOffset(56, 0)
	pickerRefs.Count.Size = UDim2.new(1, -232, 0, 48)
	pickerRefs.Plus = button(stepper, "Plus", "+")
	pickerRefs.Plus.AnchorPoint = Vector2.new(1, 0)
	pickerRefs.Plus.Position = UDim2.new(1, -96, 0, 0)
	pickerRefs.Plus.Size = UDim2.fromOffset(48, 48)
	pickerRefs.Max = button(stepper, "Max", "")
	pickerRefs.Max.AnchorPoint = Vector2.new(1, 0)
	pickerRefs.Max.Position = UDim2.new(1, 0, 0, 0)
	pickerRefs.Max.Size = UDim2.fromOffset(88, 48)

	local pickerBody = body(picker)
	pickerRefs.Cost = label(pickerBody, "Cost", 16, COLOR_MINT)
	pickerRefs.Cost.LayoutOrder = 1
	pickerRefs.Cost.Size = UDim2.new(1, 0, 0, 24)
	pickerRefs.Expected = label(pickerBody, "Expected", 16, COLOR_TEXT)
	pickerRefs.Expected.LayoutOrder = 2
	pickerRefs.Expected.Size = UDim2.new(1, 0, 0, 24)
	local rewards = Instance.new("Frame")
	rewards.Name = "Rewards"
	rewards.BackgroundTransparency = 1
	rewards.LayoutOrder = 3
	rewards.AutomaticSize = Enum.AutomaticSize.Y
	rewards.Size = UDim2.new(1, 0, 0, 0)
	rewards.Parent = pickerBody
	pickerRefs.Rewards = rewards
	local rewardGrid = Instance.new("UIGridLayout")
	rewardGrid.CellSize = UDim2.fromOffset(ResultRewardCells.CellWidth, ResultRewardCells.CellHeight)
	rewardGrid.CellPadding = UDim2.fromOffset(8, 8)
	rewardGrid.FillDirection = Enum.FillDirection.Horizontal
	rewardGrid.HorizontalAlignment = Enum.HorizontalAlignment.Center
	rewardGrid.SortOrder = Enum.SortOrder.LayoutOrder
	rewardGrid.Parent = rewards
	pickerRefs.DailyDone = label(pickerBody, "DailyDone", 15, COLOR_MUTED)
	pickerRefs.DailyDone.LayoutOrder = 4
	pickerRefs.DailyDone.Size = UDim2.new(1, 0, 0, 40)
	pickerRefs.Status = label(pickerBody, "Status", 14, COLOR_MINT)
	pickerRefs.Status.LayoutOrder = 5
	pickerRefs.Status.Size = UDim2.new(1, 0, 0, 36)

	local pickerFooter = footer(picker)
	pickerRefs.Cancel = button(pickerFooter, "Cancel", "")
	pickerRefs.Cancel.Size = UDim2.new(0.48, 0, 1, 0)
	pickerRefs.Confirm = button(pickerFooter, "Confirm", "")
	pickerRefs.Confirm.Position = UDim2.new(0.52, 0, 0, 0)
	pickerRefs.Confirm.Size = UDim2.new(0.48, 0, 1, 0)

	resultPanel = panel("Result")
	local resultHeader = header(resultPanel, 72)
	resultRefs.Title = label(resultHeader, "Title", 22, COLOR_TEXT)
	resultRefs.Title.Size = UDim2.new(1, 0, 0, 32)
	resultRefs.Spent = label(resultHeader, "Spent", 15, COLOR_MUTED)
	resultRefs.Spent.Position = UDim2.fromOffset(0, 34)
	resultRefs.Spent.Size = UDim2.new(0.5, -4, 0, 28)
	resultRefs.Remaining = label(resultHeader, "Remaining", 15, COLOR_MUTED)
	resultRefs.Remaining.Position = UDim2.new(0.5, 4, 0, 34)
	resultRefs.Remaining.Size = UDim2.new(0.5, -4, 0, 28)
	local resultBody = body(resultPanel)
	local resultRewards = Instance.new("Frame")
	resultRewards.Name = "Rewards"
	resultRewards.BackgroundTransparency = 1
	resultRewards.AutomaticSize = Enum.AutomaticSize.Y
	resultRewards.Size = UDim2.new(1, 0, 0, 0)
	resultRewards.Parent = resultBody
	resultRefs.Rewards = resultRewards
	local resultGrid = Instance.new("UIGridLayout")
	resultGrid.CellSize = UDim2.fromOffset(ResultRewardCells.CellWidth, ResultRewardCells.CellHeight)
	resultGrid.CellPadding = UDim2.fromOffset(8, 8)
	resultGrid.FillDirection = Enum.FillDirection.Horizontal
	resultGrid.HorizontalAlignment = Enum.HorizontalAlignment.Center
	resultGrid.SortOrder = Enum.SortOrder.LayoutOrder
	resultGrid.Parent = resultRewards
	local resultFooter = footer(resultPanel)
	resultRefs.Confirm = button(resultFooter, "Confirm", "")
	resultRefs.Confirm.Size = UDim2.fromScale(1, 1)

	pickerRefs.Minus.Activated:Connect(function()
		changeCount(-1)
	end)
	pickerRefs.Plus.Activated:Connect(function()
		changeCount(1)
	end)
	pickerRefs.Max.Activated:Connect(function()
		changeCount(0)
	end)
	pickerRefs.Cancel.Activated:Connect(hidePicker)
	pickerRefs.Confirm.Activated:Connect(confirmSweep)
	resultRefs.Confirm.Activated:Connect(hideResult)
	dimmer.Activated:Connect(function()
		if pickerOpen and not resultOpen then
			hidePicker()
		end
	end)
end

function SweepUIController.attach(playButton: TextButton)
	local parent = playButton.Parent
	if parent == nil then
		return
	end
	local existing = parent:FindFirstChild("SweepButton")
	local created = if existing ~= nil and existing:IsA("TextButton") then existing else Instance.new("TextButton")
	created.Name = "SweepButton"
	created.AutoButtonColor = false
	created.AutoLocalize = false
	created.Font = Enum.Font.GothamBold
	created.TextScaled = false
	created.TextSize = resolutionTextSize(SWEEP_TEXT_SIZE)
	created.TextWrapped = true
	created.TextColor3 = COLOR_MINT
	created.BackgroundColor3 = Color3.fromRGB(28, 24, 48)
	created.BorderSizePixel = 0
	created.LayoutOrder = playButton.LayoutOrder + 1
	created.Size = UDim2.new(1, 0, 0, 48)
	created.Visible = false
	created.Parent = parent
	if created:FindFirstChildOfClass("UICorner") == nil then
		corner(created, 12)
	end
	for _, child in created:GetChildren() do
		if child:IsA("UIStroke") and child.Name ~= "PanelStroke" and child.Name ~= "TextStroke" then
			child:Destroy()
		end
	end
	-- 글자와 같은 민트 테두리는 문구와 붙습니다. 테두리는 한 단계 어둡게 두고, 글자만 어두운 외곽선으로 띄웁니다.
	local panelStroke = namedStroke(created, "PanelStroke")
	panelStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	panelStroke.Color = Color3.fromRGB(62, 214, 196)
	panelStroke.Thickness = 1
	panelStroke.Transparency = 0.15
	local textStroke = namedStroke(created, "TextStroke")
	textStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	textStroke.Color = Color3.fromRGB(16, 12, 28)
	textStroke.Thickness = 1.25
	textStroke.Transparency = 0
	textStroke.LineJoinMode = Enum.LineJoinMode.Round
	local limit = created:FindFirstChildOfClass("UITextSizeConstraint")
	if limit == nil then
		limit = Instance.new("UITextSizeConstraint")
		limit.Parent = created
	end
	local sweepTextSize = resolutionTextSize(SWEEP_TEXT_SIZE)
	limit.MaxTextSize = sweepTextSize
	limit.MinTextSize = math.min(11, sweepTextSize)
	sweepButton = created
	buildOverlay()
	created.Activated:Connect(openPicker)
	PlayerDataController.onChanged(function()
		pinnedQuote = nil
		if pickerOpen or buttonShown then
			refresh(false)
		end
	end)
	if not localeRefreshBound then
		localeRefreshBound = true
		Localization.onChanged(function()
			refresh(false)
		end)
	end
end

function SweepUIController.layout(height: number)
	local target = sweepButton
	if target == nil then
		return
	end
	target.TextScaled = false
	local sweepTextSize = resolutionTextSize(SWEEP_TEXT_SIZE)
	target.TextSize = sweepTextSize
	local limit = target:FindFirstChildOfClass("UITextSizeConstraint")
	if limit ~= nil then
		limit.MaxTextSize = sweepTextSize
		limit.MinTextSize = math.min(11, sweepTextSize)
	end
	target.Size = UDim2.new(1, 0, 0, height)
	if picker ~= nil and pickerOpen then
		fitOverlay(picker)
	end
	if resultPanel ~= nil and resultOpen then
		fitOverlay(resultPanel)
	end
end

function SweepUIController.sync(areaId: number, stage: number, shown: boolean)
	local changed = areaId ~= currentAreaId or stage ~= currentStage
	currentAreaId = areaId
	currentStage = stage
	buttonShown = shown
	if changed then
		selectedCount = 1
		pinnedQuote = nil
		statusReason = nil
		pendingRequestId = nil
	end
	if not shown then
		pickerOpen = false
		resultOpen = false
		stopClock()
		setOverlaysVisible()
	end
	refresh(false)
end

return SweepUIController
