--!strict
--[[
	OperationConfigController (Client)
	역할: 서버가 보낸 공개 운영 상태만 표시합니다. 운영자 명단은 받지 않습니다.
	      로비 공지는 10초씩 순환하고, 한 바퀴 뒤 10초를 비웁니다. 수동 입력 문구는 번역하지 않습니다.
	      점검 확인은 자신의 접속 종료 요청만 서버에 보냅니다.
	      F8 운영툴은 AdminUIController 가 엽니다. 이 모듈은 점검, 공지, 구매 차단만 담당합니다.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local OperationConfigRules = require(Shared:WaitForChild("OperationConfigRules"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))

local Keys = LocalizationKeys.UI.Operation

local NOTICE_SECONDS = 10

export type View = OperationConfigRules.PublicView

local OperationConfigController = {}

local placeName = "Lobby"
local view: View? = nil
local closedShops: { [number]: boolean } = {}
local closedStages: { [number]: boolean } = {}
local purchaseRemote: RemoteFunction? = nil
local leaveRemote: RemoteEvent? = nil
local adminRemote: RemoteFunction? = nil
local noticeToken = 0
local noticeSignature = ""
local adminVisible = false
local isInitialized = false

local noticeLabel: TextLabel? = nil
local pendingLabel: TextLabel? = nil
local maintenanceGui: ScreenGui? = nil
local dialogGui: ScreenGui? = nil
local dialogText: TextLabel? = nil
local adminGui: ScreenGui? = nil
local adminBody: TextLabel? = nil

local function text(key: string, fallback: string): string
	local value = Localization.getText(key, Players.LocalPlayer)
	if value == key or value == "" then
		return fallback
	end
	return value
end

local function reasonText(reason: string): string
	if reason == "ShopClosed" then
		return text(Keys.ShopClosed, "지금은 구매할 수 없는 상품입니다.")
	end
	if reason == "StageClosed" then
		return text(Keys.StageClosed, "지금은 입장할 수 없는 스테이지입니다.")
	end
	if reason == "GachaOff" then
		return text(Keys.GachaOff, "지금은 소환할 수 없습니다.")
	end
	if reason == "LevelUpOff" then
		return text(Keys.LevelUpOff, "지금은 유닛을 레벨업할 수 없습니다.")
	end
	if reason == "AuraOff" then
		return text(Keys.AuraOff, "지금은 오오라를 강화할 수 없습니다.")
	end
	if reason == "Maintenance" or reason == "SweepOff" then
		return text(Keys.MaintenanceBody, "점검 중에는 이 동작을 할 수 없습니다.")
	end
	if reason == "ConfigPending" then
		return text(Keys.ConfigPending, "운영 설정을 확인하는 중이라 잠시 후 다시 시도해 주세요.")
	end
	if reason == "ServerUpdate" then
		return text(LocalizationKeys.UI.ServerUpdate.Prepare, "새로운 버전으로 업데이트 중입니다.")
	end
	return text(Keys.Rejected, "요청을 처리하지 못했습니다.")
end

local function corner(parent: Instance, radius: number)
	local ui = Instance.new("UICorner")
	ui.CornerRadius = UDim.new(0, radius)
	ui.Parent = parent
end

local function ensureNotice(): TextLabel
	local existing = noticeLabel
	if existing ~= nil then
		return existing
	end
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "OperationNotice"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.DisplayOrder = 40
	gui.Parent = player:WaitForChild("PlayerGui")
	local label = Instance.new("TextLabel")
	label.Name = "Notice"
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 0, 8)
	label.Size = UDim2.new(0.86, 0, 0, 36)
	label.BackgroundColor3 = Color3.fromRGB(28, 22, 42)
	label.BackgroundTransparency = 0.08
	label.BorderSizePixel = 0
	label.Font = Enum.Font.GothamBold
	label.TextSize = 16
	label.TextColor3 = Color3.fromRGB(245, 247, 251)
	label.TextWrapped = true
	label.Visible = false
	label.Parent = gui
	corner(label, 10)
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(640, 72)
	limit.Parent = label
	noticeLabel = label
	return label
end

local function ensurePending(): TextLabel
	local existing = pendingLabel
	if existing ~= nil then
		return existing
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "OperationPending"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.DisplayOrder = 41
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 0, 52)
	label.Size = UDim2.new(0.7, 0, 0, 28)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamMedium
	label.TextSize = 14
	label.TextColor3 = Color3.fromRGB(255, 214, 140)
	label.Text = text(Keys.Pending, "운영 설정을 확인하는 중입니다.")
	label.Visible = false
	label.Parent = gui
	pendingLabel = label
	return label
end

local function ensureDialog(): TextLabel
	local existing = dialogText
	if existing ~= nil then
		return existing
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "OperationDialog"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.DisplayOrder = 180
	gui.Enabled = false
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	local panel = Instance.new("TextLabel")
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.28)
	panel.Size = UDim2.new(0.72, 0, 0, 72)
	panel.BackgroundColor3 = Color3.fromRGB(28, 22, 42)
	panel.BorderSizePixel = 0
	panel.Font = Enum.Font.GothamBold
	panel.TextSize = 18
	panel.TextColor3 = Color3.fromRGB(245, 247, 251)
	panel.TextWrapped = true
	panel.Parent = gui
	corner(panel, 12)
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(520, 120)
	limit.Parent = panel
	dialogGui = gui
	dialogText = panel
	return panel
end

local function ensureMaintenance()
	if maintenanceGui ~= nil then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "OperationMaintenance"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 300
	gui.Enabled = false
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	local cover = Instance.new("TextButton")
	cover.Size = UDim2.fromScale(1, 1)
	cover.BackgroundColor3 = Color3.fromRGB(12, 10, 18)
	cover.BackgroundTransparency = 0.25
	cover.BorderSizePixel = 0
	cover.Text = ""
	cover.AutoButtonColor = false
	cover.Parent = gui
	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(360, 220)
	panel.BackgroundColor3 = Color3.fromRGB(28, 22, 42)
	panel.BorderSizePixel = 0
	panel.Parent = gui
	corner(panel, 16)
	local inset = GuiService:GetGuiInset()
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, math.max(12, inset.Y))
	pad.PaddingBottom = UDim.new(0, 16)
	pad.PaddingLeft = UDim.new(0, 18)
	pad.PaddingRight = UDim.new(0, 18)
	pad.Parent = panel
	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Size = UDim2.new(1, 0, 0, 32)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 22
	title.TextColor3 = Color3.fromRGB(245, 247, 251)
	title.Text = text(Keys.MaintenanceTitle, "점검 중")
	title.Parent = panel
	local body = Instance.new("TextLabel")
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(0, 40)
	body.Size = UDim2.new(1, 0, 0, 72)
	body.Font = Enum.Font.Gotham
	body.TextSize = 16
	body.TextColor3 = Color3.fromRGB(220, 224, 232)
	body.TextWrapped = true
	body.Text = text(Keys.MaintenanceBody, "점검 중입니다. 확인을 누르면 현재 경험 접속이 종료됩니다.")
	body.Parent = panel
	local confirm = Instance.new("TextButton")
	confirm.AnchorPoint = Vector2.new(0.5, 1)
	confirm.Position = UDim2.new(0.5, 0, 1, 0)
	confirm.Size = UDim2.fromOffset(160, 40)
	confirm.BackgroundColor3 = Color3.fromRGB(126, 214, 190)
	confirm.BorderSizePixel = 0
	confirm.Font = Enum.Font.GothamBold
	confirm.TextSize = 16
	confirm.TextColor3 = Color3.fromRGB(20, 24, 32)
	confirm.Text = text(Keys.MaintenanceConfirm, "확인")
	confirm.Parent = panel
	corner(confirm, 10)
	confirm.Activated:Connect(function()
		local remote = leaveRemote
		if remote ~= nil then
			remote:FireServer()
		end
	end)
	maintenanceGui = gui
end

local function statusLine(label: string, enabled: boolean): string
	return `{label}: {if enabled then "켜짐" else "꺼짐"}`
end

local function refreshAdmin()
	local body = adminBody
	local current = view
	if body == nil or current == nil then
		return
	end
	body.Text = table.concat({
		statusLine("설정 준비", current.Ready),
		statusLine("점검 대상", current.MaintenanceApplies),
		statusLine("로벅스 전체 중지", current.RobuxShopCloseAll),
		statusLine("스테이지 전체 중지", current.StageCloseAll),
		statusLine("가차 중지", current.GachaOff),
		statusLine("레벨업 중지", current.UnitLevelUpOff),
		statusLine("오오라 중지", current.AuraPowerUpOff),
		`공지 {#current.Notices}개`,
		"재화 지급, 밴, 임의 코드 실행은 제공하지 않습니다.",
	}, "\n")
end

local function ensureAdmin()
	if adminGui ~= nil then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "OperationAdmin"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.DisplayOrder = 160
	gui.Enabled = false
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(1, 0)
	panel.Position = UDim2.new(1, -16, 0, 16)
	panel.Size = UDim2.fromOffset(280, 280)
	panel.BackgroundColor3 = Color3.fromRGB(28, 22, 42)
	panel.BorderSizePixel = 0
	panel.Parent = gui
	corner(panel, 12)
	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(12, 8)
	title.Size = UDim2.new(1, -24, 0, 24)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 16
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Color3.fromRGB(245, 247, 251)
	title.Text = text(Keys.AdminTitle, "운영 상태")
	title.Parent = panel
	local body = Instance.new("TextLabel")
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(12, 36)
	body.Size = UDim2.new(1, -24, 1, -48)
	body.Font = Enum.Font.Gotham
	body.TextSize = 14
	body.TextXAlignment = Enum.TextXAlignment.Left
	body.TextYAlignment = Enum.TextYAlignment.Top
	body.TextColor3 = Color3.fromRGB(220, 224, 232)
	body.TextWrapped = true
	body.Parent = panel
	adminBody = body
	adminGui = gui
end

local function setAdminVisible(visible: boolean)
	adminVisible = visible and placeName == "Lobby" and view ~= nil and view.IsAdmin == true
	ensureAdmin()
	if adminGui ~= nil then
		adminGui.Enabled = adminVisible
	end
	if adminVisible then
		refreshAdmin()
		local remote = adminRemote
		if remote ~= nil then
			task.spawn(function()
				local ok, result = pcall(function()
					return remote:InvokeServer("GetState")
				end)
				if not ok or typeof(result) ~= "table" or result.Ok ~= true then
					setAdminVisible(false)
				end
			end)
		end
	end
end

local function playNotices(notices: { string })
	noticeToken += 1
	local token = noticeToken
	local label = ensureNotice()
	if placeName ~= "Lobby" or #notices == 0 then
		label.Visible = false
		return
	end
	task.spawn(function()
		local phase, index, line = OperationConfigRules.beginNotice(notices)
		while token == noticeToken do
			label.Text = line or ""
			label.Visible = line ~= nil
			task.wait(NOTICE_SECONDS)
			if token ~= noticeToken then
				return
			end
			phase, index, line = OperationConfigRules.advanceNotice(notices, phase, index)
		end
	end)
end

local function applyView(incoming: View)
	local previous = view
	if previous ~= nil and incoming.Generation < previous.Generation then
		return
	end
	view = incoming
	table.clear(closedShops)
	for _, id in incoming.ClosedShopIds do
		if typeof(id) == "number" then
			closedShops[id] = true
		end
	end
	table.clear(closedStages)
	for _, id in incoming.ClosedStageIds do
		if typeof(id) == "number" then
			closedStages[id] = true
		end
	end
	if placeName == "Lobby" then
		ensurePending().Visible = incoming.Ready ~= true
		ensureMaintenance()
		if maintenanceGui ~= nil then
			maintenanceGui.Enabled = incoming.MaintenanceApplies == true
		end
		local signature = table.concat(incoming.Notices, "\n")
		if signature ~= noticeSignature or previous == nil then
			noticeSignature = signature
			playNotices(incoming.Notices)
		end
	end
	if incoming.IsAdmin ~= true then
		adminVisible = false
		if adminGui ~= nil then
			adminGui.Enabled = false
		end
	elseif adminVisible then
		refreshAdmin()
	end
end

local function readView(payload: unknown): View?
	if typeof(payload) ~= "table" then
		return nil
	end
	local source = payload :: any
	if typeof(source.Generation) ~= "number" or typeof(source.Ready) ~= "boolean" then
		return nil
	end
	if typeof(source.Notices) ~= "table" or typeof(source.ClosedShopIds) ~= "table" or typeof(source.ClosedStageIds) ~= "table" then
		return nil
	end
	return source :: View
end

function OperationConfigController.show(reason: string)
	local label = ensureDialog()
	label.Text = reasonText(reason)
	if dialogGui ~= nil then
		dialogGui.Enabled = true
	end
	local shown = label.Text
	task.delay(2.4, function()
		if dialogGui ~= nil and label.Text == shown then
			dialogGui.Enabled = false
		end
	end)
end

function OperationConfigController.shopBlock(shopId: number?): string?
	local current = view
	if current == nil or current.Ready ~= true then
		return "ConfigPending"
	end
	if current.RobuxShopCloseAll then
		return "ShopClosed"
	end
	if shopId ~= nil and closedShops[shopId] == true then
		return "ShopClosed"
	end
	return nil
end

function OperationConfigController.spendBlock(kind: string): string?
	local current = view
	if current == nil or current.Ready ~= true then
		return "ConfigPending"
	end
	if kind == "Gacha" and current.GachaOff then
		return "GachaOff"
	end
	if kind == "LevelUp" and current.UnitLevelUpOff then
		return "LevelUpOff"
	end
	if kind == "Aura" and current.AuraPowerUpOff then
		return "AuraOff"
	end
	if current.MaintenanceApplies and (kind == "Gacha" or kind == "LevelUp" or kind == "Aura" or kind == "GoldPurchase" or kind == "Sweep") then
		return "Maintenance"
	end
	return nil
end

function OperationConfigController.combatBlock(areaId: number, stage: number): string?
	local current = view
	if current == nil or current.Ready ~= true then
		return "ConfigPending"
	end
	if current.StageCloseAll then
		return "StageClosed"
	end
	local entry = AreaStageData.getStage(areaId, stage)
	if entry ~= nil and closedStages[entry.Id] == true then
		return "StageClosed"
	end
	if current.MaintenanceApplies then
		return "Maintenance"
	end
	return nil
end

function OperationConfigController.purchase(kind: string, id: number): (boolean, number?)
	local blocked = if kind == "Pass" then OperationConfigController.shopBlock(nil) else OperationConfigController.shopBlock(id)
	if blocked ~= nil then
		OperationConfigController.show(blocked)
		return false, nil
	end
	local remote = purchaseRemote
	if remote == nil then
		OperationConfigController.show("ConfigPending")
		return false, nil
	end
	local ok, result = pcall(function()
		return remote:InvokeServer({ Kind = kind, Id = id })
	end)
	if not ok or typeof(result) ~= "table" or (result :: any).Ok ~= true then
		local reason = if typeof(result) == "table" and typeof((result :: any).Reason) == "string" then (result :: any).Reason else "ConfigPending"
		OperationConfigController.show(reason)
		return false, nil
	end
	local productId = (result :: any).ProductId
	if typeof(productId) ~= "number" then
		OperationConfigController.show("ConfigPending")
		return false, nil
	end
	return true, productId
end

function OperationConfigController.init(options: { Place: string }?)
	if isInitialized then
		return
	end
	isInitialized = true
	if options ~= nil and options.Place == "Game" then
		placeName = "Game"
	end

	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild("OperationRemotes", 30)
		if folder == nil or not folder:IsA("Folder") then
			return
		end
		local stateRemote = folder:WaitForChild("State", 10)
		local noticeRemote = folder:WaitForChild("Notice", 10)
		local stateRequest = folder:WaitForChild("GetState", 10)
		local purchase = folder:WaitForChild("Purchase", 10)
		local leave = folder:WaitForChild("Leave", 10)
		local admin = folder:WaitForChild("Admin", 10)
		if stateRemote ~= nil and stateRemote:IsA("RemoteEvent") then
			stateRemote.OnClientEvent:Connect(function(payload: unknown)
				local parsed = readView(payload)
				if parsed ~= nil then
					applyView(parsed)
				end
			end)
		end
		if noticeRemote ~= nil and noticeRemote:IsA("RemoteEvent") then
			noticeRemote.OnClientEvent:Connect(function(reason: unknown)
				if typeof(reason) == "string" then
					OperationConfigController.show(reason)
				end
			end)
		end
		if purchase ~= nil and purchase:IsA("RemoteFunction") then
			purchaseRemote = purchase
		end
		if leave ~= nil and leave:IsA("RemoteEvent") then
			leaveRemote = leave
		end
		if admin ~= nil and admin:IsA("RemoteFunction") then
			adminRemote = admin
		end
		if stateRequest ~= nil and stateRequest:IsA("RemoteFunction") then
			local ok, payload = pcall(function()
				return stateRequest:InvokeServer()
			end)
			if ok then
				local parsed = readView(payload)
				if parsed ~= nil then
					applyView(parsed)
				end
			end
		end
	end)
end

return OperationConfigController
