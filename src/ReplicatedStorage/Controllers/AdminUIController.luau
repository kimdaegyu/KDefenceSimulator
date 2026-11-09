--!strict
--[[
	AdminUIController (Client)
	역할: 로비 운영자가 F8 로 여는 PC 운영툴과, 일반 유저의 지급 알림입니다.
	      1920x1080 에서 약 1800x960 을 쓰고, 더 큰 화면에서는 그 크기를 넘기지 않습니다.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AdminOperationRules = require(Shared:WaitForChild("AdminOperationRules"))
local ReceiptAuditRules = require(Shared:WaitForChild("ReceiptAuditRules"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))

local AdminUIController = {}

local PLACE = "Lobby"
local NAVY = Color3.fromRGB(18, 16, 36)
local PANEL = Color3.fromRGB(28, 26, 52)
local MINT = Color3.fromRGB(70, 220, 170)
local CORAL = Color3.fromRGB(255, 110, 120)
local TEXT = Color3.fromRGB(236, 236, 245)
local MUTED = Color3.fromRGB(170, 168, 198)
local PUBLIC = {
	AdminGrant = "운영 지급",
	AdminRevoke = "운영 회수",
	EventRestore = "이벤트 복구",
	Correction = "데이터 정정",
}

local command: RemoteFunction? = nil
local isAdmin = false
local window: Frame? = nil
local noticeLabel: TextLabel? = nil
local banner: TextLabel? = nil
local confirm: Frame? = nil
local userNotice: Frame? = nil
local loaded: any = nil
local tab = "Account"
local direction = "Grant"
local requestId = ""
local started = false
local historyMode = "Ops"
local receiptState = {
	UserId = "",
	PurchaseId = "",
	Period = "30",
	SaveState = "All",
	Cursor = nil :: any,
	Back = {} :: { any },
	Result = nil :: any,
}

local function px(parent: Instance, className: string, props: { [string]: any }): any
	local object = Instance.new(className)
	for key, value in props do
		(object :: any)[key] = value
	end
	object.Parent = parent
	return object
end

local function call(payload: { [string]: any }): any
	local remote = command
	if remote == nil then
		return { Ok = false, Code = "NotReady" }
	end
	local ok, result = pcall(function()
		return remote:InvokeServer(payload)
	end)
	if not ok or typeof(result) ~= "table" then
		return { Ok = false, Code = "BadValue" }
	end
	return result
end

local function closeTool()
	if window ~= nil then
		window.Visible = false
	end
	loaded = nil
end

local function reasonText(code: string): string
	return PUBLIC[code] or "운영 안내"
end

local function showUserNotice(notice: any)
	if userNotice == nil or noticeLabel == nil or typeof(notice) ~= "table" then
		return
	end
	local verb = if notice.Direction == "Revoke" then "회수" else "지급"
	local extra = if notice.Converted == true then " 이미 보유한 유닛이라 조각으로 반영되었습니다." else ""
	local titleKey = if notice.Direction == "Revoke" then LocalizationKeys.UI.Admin.RevokeNotice else LocalizationKeys.UI.Admin.GrantNotice
	local title = Localization.getText(titleKey)
	if title == titleKey then
		title = if notice.Direction == "Revoke" then "운영 회수가 반영되었습니다." else "운영 지급이 반영되었습니다."
	end
	noticeLabel.Text = title .. "\n" .. string.format("%s %d %s되었습니다. 사유: %s.%s", tostring(notice.Name), notice.Amount or 0, verb, reasonText(tostring(notice.PublicCode)), extra)
	userNotice:SetAttribute("NoticeId", tostring(notice.Id))
	userNotice.Visible = true
end

local function fillScroll(parent: Instance, lines: { string })
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "ResultScroll"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Size = UDim2.fromScale(1, 1)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	scroll.ScrollBarThickness = 12
	scroll.ScrollBarImageColor3 = MUTED
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollingEnabled = true
	scroll.ElasticBehavior = Enum.ElasticBehavior.Never
	scroll.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar
	scroll.Parent = parent

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 4)
	layout.Parent = scroll

	local width = parent.AbsoluteSize.X
	if width < 80 then
		width = 960
	end
	width = math.max(120, width - 28)
	local canvasHeight = 0
	for index, line in lines do
		local bounds = TextService:GetTextSize(line, AdminOperationRules.FONT_BODY, Enum.Font.Gotham, Vector2.new(width, 2000))
		local height = math.max(AdminOperationRules.FONT_BODY + 8, math.ceil(bounds.Y) + 4)
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.BorderSizePixel = 0
		label.LayoutOrder = index
		label.Size = UDim2.new(1, -20, 0, height)
		label.Font = Enum.Font.Gotham
		label.TextSize = AdminOperationRules.FONT_BODY
		label.TextColor3 = TEXT
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Top
		label.TextWrapped = true
		label.Text = line
		label.Parent = scroll
		canvasHeight += height + 4
	end
	scroll.CanvasSize = UDim2.fromOffset(0, canvasHeight)
	layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
		local contentHeight = layout.AbsoluteContentSize.Y
		if contentHeight > 0 then
			scroll.CanvasSize = UDim2.fromOffset(0, contentHeight + 8)
		end
	end)
end

local function render(root: Frame)
	local body = root:FindFirstChild("Body")
	if body == nil then
		return
	end
	for _, child in body:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local summary = root:FindFirstChild("Summary")
	if summary ~= nil and summary:IsA("TextLabel") then
		if loaded == nil then
			summary.Text = "조회된 계정 없음"
		else
			summary.Text = string.format("%s · %d · %s · %s", tostring(loaded.Name), loaded.UserId, tostring(loaded.Online), tostring(loaded.Source))
		end
	end
	if tab == "Account" then
		local lines = { "UserId 를 조회하면 지역 진행, 아이템, 유닛이 표시됩니다." }
		if loaded ~= nil and loaded.View ~= nil then
			lines = {}
			for _, item in loaded.View.Items or {} do
				table.insert(lines, string.format("아이템 %s · %s · %s", tostring(item.Id), tostring(item.Name), tostring(item.Count)))
			end
			for _, unit in loaded.View.Units or {} do
				table.insert(lines, string.format("유닛 %s · %s · Lv%s · 조각 %s%s", tostring(unit.Id), tostring(unit.Name), tostring(unit.Level), tostring(unit.Fragments), if unit.Equipped then " · 장착" else ""))
			end
			for _, slot in loaded.View.Slots or {} do
				table.insert(lines, string.format("장착 %s · %s · %s", tostring(slot.Slot), tostring(slot.Name), tostring(slot.UnitId)))
			end
			local towers = loaded.View.Towers
			if typeof(towers) == "table" then
				table.insert(lines, string.format("메인 타워 %s · 서브 타워 %s", tostring(towers.Main), tostring(towers.Sub)))
			end
			local areaCount = 0
			for _, area in loaded.View.Areas or {} do
				areaCount += 1
				table.insert(lines, string.format("%s %s스테이지 별 %s/%s", tostring(area.AreaName), tostring(area.StageId), tostring(area.Stars), tostring(area.MaxStars)))
			end
			if areaCount == 0 then
				table.insert(lines, "지역 진행 없음")
			end
			for _, issue in loaded.View.Issues or {} do
				table.insert(lines, string.format("오류 %s %s", tostring(issue.Path), tostring(issue.Code)))
			end
			local warning = loaded.Warning or ""
			if warning ~= "" then
				table.insert(lines, warning)
			end
			table.insert(lines, string.format("스키마 %s · 출처 %s", tostring(loaded.SchemaVersion), tostring(loaded.Source)))
			table.insert(lines, if loaded.SavedAtText ~= nil then "저장 시각 " .. loaded.SavedAtText else "저장 시각 기록 없음")
			table.insert(lines, "검사: 스키마와 참조만 확인합니다.")
		end
		fillScroll(body, lines)
	elseif tab == "Grant" then
		local list = px(body, "TextLabel", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 0), Size = UDim2.new(0.34, 0, 1, 0), Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, Text = "왼쪽 검색은 서버 목록을 사용합니다." })
		local form = px(body, "Frame", { BackgroundColor3 = PANEL, Position = UDim2.new(0.36, 0, 0, 0), Size = UDim2.new(0.3, 0, 1, 0), BorderSizePixel = 0 })
		px(form, "UICorner", { CornerRadius = UDim.new(0, 12) })
		local kindBox = px(form, "TextBox", { Name = "Kind", BackgroundColor3 = NAVY, Position = UDim2.fromOffset(16, 16), Size = UDim2.new(1, -32, 0, 36), Text = "Item", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
		local idBox = px(form, "TextBox", { Name = "Subject", BackgroundColor3 = NAVY, Position = UDim2.fromOffset(16, 60), Size = UDim2.new(1, -32, 0, 36), PlaceholderText = "ID", Text = "", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
		local amountBox = px(form, "TextBox", { Name = "Amount", BackgroundColor3 = NAVY, Position = UDim2.fromOffset(16, 104), Size = UDim2.new(1, -32, 0, 36), Text = "1", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
		local reasonBox = px(form, "TextBox", { Name = "Reason", BackgroundColor3 = NAVY, Position = UDim2.fromOffset(16, 148), Size = UDim2.new(1, -32, 0, 72), PlaceholderText = "내부 사유", Text = "", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false, TextWrapped = true })
		local preview = px(form, "TextLabel", { BackgroundTransparency = 1, Position = UDim2.fromOffset(16, 230), Size = UDim2.new(1, -32, 0, 80), Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = MUTED, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "조회 시점 기준 예상값은 등록 전에 서버가 다시 계산합니다." })
		local grantButton = px(form, "TextButton", { BackgroundColor3 = MINT, Position = UDim2.fromOffset(16, 320), Size = UDim2.fromOffset(120, 40), Text = "지급", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = NAVY })
		local revokeButton = px(form, "TextButton", { BackgroundColor3 = CORAL, Position = UDim2.fromOffset(148, 320), Size = UDim2.fromOffset(120, 40), Text = "회수", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = TEXT })
		local function selectedDirection(nextDirection: string)
			direction = nextDirection
		end
		grantButton.MouseButton1Click:Connect(function()
			selectedDirection("Grant")
		end)
		revokeButton.MouseButton1Click:Connect(function()
			selectedDirection("Revoke")
		end)
		local search = px(body, "TextBox", { BackgroundColor3 = NAVY, Size = UDim2.new(0.32, 0, 0, 36), PlaceholderText = "이름 또는 ID", Text = "", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
		search.FocusLost:Connect(function()
			local result = call({ Action = "Catalog", Kind = kindBox.Text, Query = search.Text, Page = 1 })
			local lines = {}
			if result.Ok == true then
				for _, row in result.Rows or {} do
					table.insert(lines, string.format("%s · %s", tostring(row.Id), tostring(row.Name)))
				end
				list.Text = if #lines > 0 then table.concat(lines, "\n") else "검색 결과 없음"
			else
				list.Text = "목록을 불러오지 못했습니다."
			end
		end)
		local submit = px(form, "TextButton", { Name = "Submit", BackgroundColor3 = MINT, Position = UDim2.fromOffset(16, 372), Size = UDim2.new(1, -32, 0, 44), Text = "작업 등록", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = NAVY })
		submit.MouseButton1Click:Connect(function()
			if loaded == nil then
				preview.Text = "조회한 계정과 입력 UserId 가 같을 때만 등록할 수 있습니다."
				return
			end
			local userBox = root:FindFirstChild("UserId")
			if userBox == nil or not userBox:IsA("TextBox") or userBox.Text ~= tostring(loaded.UserId) then
				preview.Text = "입력 UserId 와 조회된 계정이 다릅니다."
				return
			end
			requestId = requestId ~= "" and requestId or game:GetService("HttpService"):GenerateGUID(false)
			local subject = tonumber(idBox.Text)
			local amount = tonumber(amountBox.Text)
			if confirm ~= nil then
				local label = confirm:FindFirstChild("Body")
				if label ~= nil and label:IsA("TextLabel") then
					label.Text = string.format("%s (%d)\n%s %s\nID %s · 수량 %s\n내부 사유는 유저에게 전달되지 않습니다.", tostring(loaded.Name), loaded.UserId, direction, kindBox.Text, tostring(subject), tostring(amount))
				end
				confirm:SetAttribute("Kind", kindBox.Text)
				confirm:SetAttribute("Subject", subject or 0)
				confirm:SetAttribute("Amount", amount or 0)
				confirm:SetAttribute("Reason", reasonBox.Text)
				confirm.Visible = true
			end
			preview.Text = "조회 시점 기준 예상값입니다. 실제 적용 전에 서버가 보유량을 다시 확인합니다."
		end)
	elseif tab == "Test" then
		local sourceBox = px(body, "TextBox", { BackgroundColor3 = NAVY, Size = UDim2.new(0.4, 0, 0, 40), PlaceholderText = "테스트 원본 UserId. 0 이면 종료", Text = "", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
		local startButton = px(body, "TextButton", { BackgroundColor3 = MINT, Position = UDim2.fromOffset(0, 56), Size = UDim2.fromOffset(180, 44), Text = "테스트 시작", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = NAVY })
		local stopButton = px(body, "TextButton", { BackgroundColor3 = CORAL, Position = UDim2.fromOffset(196, 56), Size = UDim2.fromOffset(180, 44), Text = "테스트 종료", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = TEXT })
		local status = px(body, "TextLabel", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 116), Size = UDim2.new(1, 0, 0, 180), Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "실행 계정은 운영자 본인입니다. 원본 유저와 본계정 저장 키는 바뀌지 않습니다.\n현재 차단 상태는 확인 불가입니다. 공식 이력만으로 판단하며, 작업 결과와 현재 차단은 따로 봅니다." })
		local function runTest(source: any)
			local result = call({ Action = "Test", SourceUserId = source, RequestId = game:GetService("HttpService"):GenerateGUID(false) })
			status.Text = if result.Ok == true then "테스트 요청이 반영되었습니다. 화면의 TEST MODE 표시를 확인하세요." else ("시작하지 못했습니다: " .. tostring(result.Code))
		end
		startButton.MouseButton1Click:Connect(function()
			runTest(tonumber(sourceBox.Text) or sourceBox.Text)
		end)
		stopButton.MouseButton1Click:Connect(function()
			runTest(0)
		end)
		local banButton = px(body, "TextButton", { BackgroundColor3 = CORAL, Position = UDim2.fromOffset(0, 310), Size = UDim2.fromOffset(180, 44), Text = "계정 차단", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = TEXT })
		local unbanButton = px(body, "TextButton", { BackgroundColor3 = PANEL, Position = UDim2.fromOffset(196, 310), Size = UDim2.fromOffset(180, 44), Text = "차단 해제", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = TEXT })
		local daysBox = px(body, "TextBox", { BackgroundColor3 = NAVY, Position = UDim2.fromOffset(390, 310), Size = UDim2.fromOffset(120, 44), Text = "7", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
		local displayBox = px(body, "TextBox", { BackgroundColor3 = NAVY, Position = UDim2.fromOffset(0, 366), Size = UDim2.new(0.45, 0, 0, 36), PlaceholderText = "유저에게 보이는 사유", Text = "", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
		local privateBox = px(body, "TextBox", { BackgroundColor3 = NAVY, Position = UDim2.fromOffset(0, 410), Size = UDim2.new(0.45, 0, 0, 36), PlaceholderText = "내부 사유", Text = "", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
		local function runBan(kind: string)
			if loaded == nil then
				status.Text = "조회된 계정만 차단하거나 해제할 수 있습니다."
				return
			end
			local result = call({
				Action = "Ban",
				Kind = kind,
				UserId = loaded.UserId,
				Token = loaded.Token,
				Days = tonumber(daysBox.Text) or 0,
				DisplayReason = displayBox.Text,
				PrivateReason = privateBox.Text,
				RequestId = game:GetService("HttpService"):GenerateGUID(false),
			})
			status.Text = string.format("차단 작업 %s · 현재 차단 상태 %s", tostring(result.Status or result.Code), tostring(result.BanState or "확인 불가"))
		end
		banButton.MouseButton1Click:Connect(function()
			runBan("Ban")
		end)
		unbanButton.MouseButton1Click:Connect(function()
			runBan("Unban")
		end)
	else
		local opsButton = px(body, "TextButton", { BackgroundColor3 = if historyMode == "Ops" then MINT else PANEL, Size = UDim2.fromOffset(180, 40), Text = "운영 작업", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = if historyMode == "Ops" then NAVY else TEXT })
		local payButton = px(body, "TextButton", { BackgroundColor3 = if historyMode == "Receipts" then MINT else PANEL, Position = UDim2.fromOffset(192, 0), Size = UDim2.fromOffset(180, 40), Text = "결제 지급", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = if historyMode == "Receipts" then NAVY else TEXT })
		opsButton.MouseButton1Click:Connect(function()
			historyMode = "Ops"
			render(root)
		end)
		payButton.MouseButton1Click:Connect(function()
			historyMode = "Receipts"
			render(root)
		end)
		local panel = px(body, "Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 52), Size = UDim2.new(1, 0, 1, -52) })
		if historyMode == "Ops" then
			local status = px(panel, "TextLabel", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, -56), Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, Text = "조회한 계정의 보관 중인 작업만 표시합니다." })
			if loaded ~= nil then
				local result = call({ Action = "History", UserId = loaded.UserId, Period = "30", Kind = "All", Status = "All", Page = 1 })
				local lines = { if result.Ok == true then string.format("보관 %d건", result.Retained or 0) else "작업을 불러오지 못했습니다." }
				for _, op in result.Rows or {} do
					table.insert(lines, string.format("%s · %s · %s %s %s · %s", tostring(op.CreatedAtText), tostring(op.Id), tostring(op.Kind), tostring(op.Name), tostring(op.Amount), tostring(op.Status)))
				end
				status.Text = table.concat(lines, "\n")
				local cancelButton = px(panel, "TextButton", { BackgroundColor3 = CORAL, AnchorPoint = Vector2.new(1, 1), Position = UDim2.fromScale(1, 1), Size = UDim2.fromOffset(180, 44), Text = "대기 작업 취소", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = TEXT })
				cancelButton.MouseButton1Click:Connect(function()
					local first = if result.Rows ~= nil then result.Rows[1] else nil
					if first == nil or first.Status ~= "Pending" then
						status.Text = "대기 중인 지급/회수만 취소할 수 있습니다."
						return
					end
					local cancelled = call({ Action = "Cancel", Id = first.Id, UserId = loaded.UserId })
					status.Text = if cancelled.Ok == true then "대기 작업을 취소했습니다." else ("취소하지 못했습니다: " .. tostring(cancelled.Code))
				end)
			end
		else
			local userField = px(panel, "TextBox", { BackgroundColor3 = NAVY, Size = UDim2.fromOffset(220, 36), Text = if receiptState.UserId ~= "" then receiptState.UserId else if loaded ~= nil then tostring(loaded.UserId) else "", PlaceholderText = "UserId", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
			local purchaseField = px(panel, "TextBox", { BackgroundColor3 = NAVY, Position = UDim2.fromOffset(232, 0), Size = UDim2.fromOffset(280, 36), Text = receiptState.PurchaseId, PlaceholderText = "PurchaseId", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
			local periodField = px(panel, "TextBox", { BackgroundColor3 = NAVY, Position = UDim2.fromOffset(524, 0), Size = UDim2.fromOffset(160, 36), Text = receiptState.Period, PlaceholderText = "7, 30, 시작,끝", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
			local saveField = px(panel, "TextBox", { BackgroundColor3 = NAVY, Position = UDim2.fromOffset(696, 0), Size = UDim2.fromOffset(160, 36), Text = receiptState.SaveState, PlaceholderText = "All", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
			local function remember()
				receiptState.UserId = userField.Text
				receiptState.PurchaseId = purchaseField.Text
				receiptState.Period = periodField.Text
				receiptState.SaveState = saveField.Text
			end
			local function runQuery(cursor: any, pushBack: boolean)
				remember()
				if pushBack and receiptState.Cursor ~= nil then
					table.insert(receiptState.Back, receiptState.Cursor)
				end
				if cursor == nil and not pushBack then
					receiptState.Back = {}
				end
				receiptState.Cursor = cursor
				local period: any = receiptState.Period
				local fromText, toText = string.match(period, "^(%d+)%s*,%s*(%d+)$")
				if fromText ~= nil and toText ~= nil then
					period = { From = tonumber(fromText), To = tonumber(toText) }
				end
				receiptState.Result = call({
					Action = "Receipts",
					UserId = receiptState.UserId,
					PurchaseId = receiptState.PurchaseId,
					Period = period,
					SaveState = receiptState.SaveState,
					Cursor = cursor,
					PageSize = 20,
				})
				render(root)
			end
			local searchButton = px(panel, "TextButton", { BackgroundColor3 = MINT, Position = UDim2.fromOffset(0, 44), Size = UDim2.fromOffset(120, 36), Text = "조회", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = NAVY })
			local refreshButton = px(panel, "TextButton", { BackgroundColor3 = PANEL, Position = UDim2.fromOffset(132, 44), Size = UDim2.fromOffset(120, 36), Text = "새로고침", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT })
			local prevButton = px(panel, "TextButton", { BackgroundColor3 = PANEL, Position = UDim2.fromOffset(264, 44), Size = UDim2.fromOffset(100, 36), Text = "이전", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT })
			local nextButton = px(panel, "TextButton", { BackgroundColor3 = PANEL, Position = UDim2.fromOffset(376, 44), Size = UDim2.fromOffset(100, 36), Text = "다음", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT })
			searchButton.MouseButton1Click:Connect(function()
				runQuery(nil, false)
			end)
			refreshButton.MouseButton1Click:Connect(function()
				runQuery(receiptState.Cursor, false)
			end)
			prevButton.MouseButton1Click:Connect(function()
				local previous = table.remove(receiptState.Back)
				runQuery(previous, false)
			end)
			nextButton.MouseButton1Click:Connect(function()
				local result = receiptState.Result
				if result ~= nil and result.NextCursor ~= nil then
					runQuery(result.NextCursor, true)
				end
			end)
			local resultFrame = px(panel, "Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 92), Size = UDim2.new(1, 0, 1, -92) })
			local lines = { "결제 지급은 조회만 가능합니다. 회수나 재지급은 지급/회수 탭에서 PurchaseId 를 사유에 적어 등록합니다." }
			local result = receiptState.Result
			if result == nil then
				table.insert(lines, "UserId 또는 PurchaseId 로 조회하세요. 수신 시각은 결제 시각이 아닙니다.")
			elseif result.Ok ~= true then
				table.insert(lines, "조회하지 못했습니다.")
			elseif result.Empty == true or #(result.Rows or {}) == 0 then
				table.insert(lines, "해당 조건의 기록이 없습니다. 미결제나 미지급을 의미하지 않습니다.")
			else
				if result.Mismatch == true and result.Detail ~= nil then
					table.insert(lines, string.format("입력 UserId 와 구매자 %s 가 다릅니다.", tostring(result.Detail.UserId)))
				end
				for _, row in result.Rows or {} do
					local spent = if row.CurrencySpent ~= nil then tostring(row.CurrencySpent) .. " Robux" else "Robux 확인 불가"
					table.insert(lines, string.format("수신 %s · %s · %s · %s · %s · 저장 %s", tostring(row.FirstReceivedAtText), tostring(row.PurchaseIdShort or row.PurchaseId), tostring(row.ProductName or row.ProductId), spent, tostring(row.GrantSummary), tostring(row.SaveMessage or ReceiptAuditRules.saveMessage(row))))
				end
				local detail = result.Detail
				if detail ~= nil then
					table.insert(lines, "")
					table.insert(lines, "PurchaseId " .. tostring(detail.PurchaseId))
					table.insert(lines, string.format("UserId %s · ProductId %s · ShopId %s · PassId %s", tostring(detail.UserId), tostring(detail.ProductId), tostring(detail.ShopId), tostring(detail.PassId)))
					table.insert(lines, string.format("수신 %s · 최근 수신 %s", tostring(detail.FirstReceivedAtText), tostring(detail.LastReceivedAtText)))
					table.insert(lines, string.format("Robux %s · 통화 %s · 채널 %s", if detail.CurrencySpent ~= nil then tostring(detail.CurrencySpent) else "확인 불가", tostring(detail.CurrencyType), tostring(detail.ProductPurchaseChannel)))
					table.insert(lines, string.format("구매 Place %s · 처리 Place %s · JobId %s", tostring(detail.PlaceIdWherePurchased), tostring(detail.ProcessingPlaceId), tostring(detail.JobId)))
					table.insert(lines, string.format("처리 %s · 시도 %s · 오류 %s", tostring(detail.ProcessingState), tostring(detail.AttemptCount), tostring(detail.LastErrorCode)))
					table.insert(lines, string.format("저장 %s · 근거 %s · 확인 %s · 복구 확인 %s", tostring(detail.SaveMessage), tostring(detail.Evidence), tostring(detail.SaveConfirmedAtText), tostring(detail.RecoveryConfirmedAtText)))
					table.insert(lines, string.format("조회 이력 %s · 서버 결정 %s", tostring(detail.SyncMessage), tostring(detail.LastDecisionPrepared)))
					table.insert(lines, "지급 항목은 영수증 처리 당시 결과입니다. 현재 보유량은 계정 조회에서 확인합니다.")
					for _, grant in detail.Grants or {} do
						table.insert(lines, string.format("%s · ID %s · %s · 수량 %s · 전 %s · 후 %s%s", tostring(grant.Kind), tostring(grant.DataId or grant.EntitlementKey), tostring(grant.Name), tostring(grant.Amount), tostring(grant.Before), tostring(grant.After), if grant.Conversion ~= nil then " · " .. tostring(grant.Conversion) else ""))
					end
				end
			end
			fillScroll(resultFrame, lines)
		end
	end
end

local function build(parent: Instance)
	local gui = px(parent, "ScreenGui", { Name = "AdminTool", ResetOnSpawn = false, IgnoreGuiInset = false, DisplayOrder = 220, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
	banner = px(gui, "TextLabel", { BackgroundColor3 = CORAL, Size = UDim2.new(1, 0, 0, 36), Visible = false, Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = TEXT, Text = "TEST MODE" })
	local camera = workspace.CurrentCamera
	local viewport = if camera ~= nil then camera.ViewportSize else Vector2.new(1920, 1080)
	local inset = GuiService:GetGuiInset()
	local width, height = AdminOperationRules.windowSize(viewport.X, viewport.Y, inset.X, inset.Y)
	window = px(gui, "Frame", { Name = "Window", Visible = false, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(width, height), BackgroundColor3 = NAVY, BorderSizePixel = 0 })
	local root = window :: Frame
	px(root, "UIStroke", { Color = Color3.fromRGB(170, 120, 255), Thickness = 1.5 })
	px(root, "UIPadding", { PaddingTop = UDim.new(0, 18), PaddingBottom = UDim.new(0, 18), PaddingLeft = UDim.new(0, 18), PaddingRight = UDim.new(0, 18) })
	px(root, "TextLabel", { BackgroundTransparency = 1, Size = UDim2.new(1, -220, 0, 36), Font = Enum.Font.GothamBold, TextSize = 28, TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = TEXT, Text = "Ghost Rush 운영 관리" })
	px(root, "TextLabel", { BackgroundColor3 = MINT, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -120, 0, 0), Size = UDim2.fromOffset(72, 32), Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = NAVY, Text = "ADMIN" })
	px(root, "TextLabel", { BackgroundColor3 = PANEL, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -52, 0, 0), Size = UDim2.fromOffset(48, 32), Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = TEXT, Text = "F8" })
	local closeButton = px(root, "TextButton", { BackgroundColor3 = PANEL, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(40, 32), Text = "X", Font = Enum.Font.GothamBold, TextSize = 18, TextColor3 = TEXT })
	closeButton.MouseButton1Click:Connect(closeTool)
	local tabs = { Account = "계정 조회", Grant = "지급 / 회수", Test = "테스트 / 차단", History = "작업 기록" }
	local order = { "Account", "Grant", "Test", "History" }
	for index, name in order do
		local button = px(root, "TextButton", { BackgroundColor3 = PANEL, Position = UDim2.fromOffset((index - 1) * 220, 48), Size = UDim2.fromOffset(210, 40), Text = tabs[name], Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_TAB, TextColor3 = TEXT })
		button.MouseButton1Click:Connect(function()
			tab = name
			render(root)
		end)
	end
	local userBox = px(root, "TextBox", { Name = "UserId", BackgroundColor3 = PANEL, Position = UDim2.fromOffset(0, 100), Size = UDim2.new(0.46, 0, 0, 40), PlaceholderText = "대상 UserId", Text = "", Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, ClearTextOnFocus = false })
	local lookupButton = px(root, "TextButton", { BackgroundColor3 = MINT, Position = UDim2.new(0.48, 0, 0, 100), Size = UDim2.fromOffset(120, 40), Text = "조회", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = NAVY })
	px(root, "TextLabel", { Name = "Summary", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 148), Size = UDim2.new(1, 0, 0, 28), Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = TEXT, Text = "조회된 계정 없음" })
	px(root, "Frame", { Name = "Body", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 186), Size = UDim2.new(1, 0, 1, -204) })
	lookupButton.MouseButton1Click:Connect(function()
		local result = call({ Action = "Lookup", UserId = userBox.Text })
		if result.Ok ~= true then
			loaded = nil
			local summary = root:FindFirstChild("Summary")
			if summary ~= nil and summary:IsA("TextLabel") then
				summary.Text = if result.Code == "NotFound" then "저장된 계정이 없습니다." else "조회하지 못했습니다."
			end
			render(root)
			return
		end
		loaded = result
		requestId = ""
		render(root)
	end)
	confirm = px(gui, "Frame", { Visible = false, Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(0, 0, 0), BackgroundTransparency = 0.4 })
	local card = px(confirm, "Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(520, 280), BackgroundColor3 = PANEL })
	px(card, "TextLabel", { Name = "Body", BackgroundTransparency = 1, Position = UDim2.fromOffset(24, 24), Size = UDim2.new(1, -48, 1, -110), Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "" })
	local okButton = px(card, "TextButton", { BackgroundColor3 = MINT, Position = UDim2.new(0, 24, 1, -64), Size = UDim2.fromOffset(160, 40), Text = "등록", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = NAVY })
	local cancelConfirm = px(card, "TextButton", { BackgroundColor3 = CORAL, Position = UDim2.new(0, 200, 1, -64), Size = UDim2.fromOffset(160, 40), Text = "닫기", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = TEXT })
	cancelConfirm.MouseButton1Click:Connect(function()
		if confirm ~= nil then
			confirm.Visible = false
		end
	end)
	okButton.MouseButton1Click:Connect(function()
		if loaded == nil or confirm == nil then
			return
		end
		local result = call({
			Action = "Register",
			UserId = loaded.UserId,
			Token = loaded.Token,
			RequestId = requestId,
			Kind = confirm:GetAttribute("Kind"),
			Direction = direction,
			SubjectId = confirm:GetAttribute("Subject"),
			Amount = confirm:GetAttribute("Amount"),
			PublicCode = if direction == "Revoke" then "AdminRevoke" else "AdminGrant",
			PrivateReason = confirm:GetAttribute("Reason"),
		})
		confirm.Visible = false
		requestId = ""
		local summary = root:FindFirstChild("Summary")
		if summary ~= nil and summary:IsA("TextLabel") then
			summary.Text = if result.Ok == true then ("작업 " .. tostring(result.Id) .. " · " .. tostring(result.Status)) else ("등록하지 못했습니다: " .. tostring(result.Code))
		end
	end)
	userNotice = px(gui, "Frame", { Visible = false, Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(0, 0, 0), BackgroundTransparency = 0.45 })
	local noticeCard = px(userNotice, "Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(560, 240), BackgroundColor3 = PANEL })
	noticeLabel = px(noticeCard, "TextLabel", { BackgroundTransparency = 1, Position = UDim2.fromOffset(24, 24), Size = UDim2.new(1, -48, 1, -100), Font = Enum.Font.Gotham, TextSize = AdminOperationRules.FONT_BODY, TextColor3 = TEXT, TextWrapped = true, Text = "" })
	local ack = px(noticeCard, "TextButton", { BackgroundColor3 = MINT, Position = UDim2.new(0, 24, 1, -64), Size = UDim2.fromOffset(160, 40), Text = "확인", Font = Enum.Font.GothamMedium, TextSize = AdminOperationRules.FONT_HEADER, TextColor3 = NAVY })
	ack.MouseButton1Click:Connect(function()
		if userNotice == nil then
			return
		end
		call({ Action = "Ack", Id = userNotice:GetAttribute("NoticeId") })
		userNotice.Visible = false
	end)
	render(root)
end

function AdminUIController.init(options: { Place: string }?)
	if started then
		return
	end
	started = true
	if options ~= nil and options.Place == "Game" then
		PLACE = "Game"
	end
	local player = Players.LocalPlayer
	local guiParent = player:WaitForChild("PlayerGui")
	build(guiParent)
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed or input.KeyCode ~= Enum.KeyCode.F8 or PLACE ~= "Lobby" then
			return
		end
		if UserInputService:GetFocusedTextBox() ~= nil or not isAdmin or window == nil then
			return
		end
		window.Visible = not window.Visible
		if window.Visible then
			local result = call({ Action = "Bootstrap" })
			if result.Ok ~= true then
				isAdmin = false
				closeTool()
			end
		end
	end)
	task.spawn(function()
		local operation = ReplicatedStorage:WaitForChild("OperationRemotes", 30)
		if operation ~= nil then
			local state = operation:WaitForChild("State", 10)
			if state ~= nil and state:IsA("RemoteEvent") then
				state.OnClientEvent:Connect(function(view)
					isAdmin = typeof(view) == "table" and view.IsAdmin == true
					if not isAdmin then
						closeTool()
					end
				end)
			end
		end
		local folder = ReplicatedStorage:WaitForChild("AdminRemotes", 30)
		if folder == nil then
			return
		end
		local remote = folder:WaitForChild("Command", 10)
		local notice = folder:WaitForChild("Notice", 10)
		if remote ~= nil and remote:IsA("RemoteFunction") then
			command = remote
		end
		if notice ~= nil and notice:IsA("RemoteEvent") then
			notice.OnClientEvent:Connect(function(payload)
				if typeof(payload) ~= "table" then
					return
				end
				if banner ~= nil then
					local test = payload.Test
					banner.Visible = typeof(test) == "table" and test.Active == true
					if banner.Visible then
						banner.Text = string.format("TEST MODE · 원본 %s · 복제 %s", tostring(test.SourceUserId), tostring(AdminOperationRules.formatKst(test.CopiedAt or 0)))
					end
				end
				local notices = payload.Notices
				if typeof(notices) == "table" and notices[1] ~= nil then
					showUserNotice(notices[1])
				end
			end)
		end
		if PLACE == "Lobby" then
			local result = call({ Action = "Bootstrap" })
			isAdmin = result.Ok == true
		end
	end)
end

return AdminUIController
