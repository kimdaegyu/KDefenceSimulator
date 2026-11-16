--!nonstrict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")
local Workspace = game:GetService("Workspace")
local ColorConstants = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ColorConstants"))
local Controller = {}
local player = Players.LocalPlayer
local initialized = false
local remote, gui, panel, title, timer, rows, accept, reject, notice, noticeFrame
local vote = nil
local pending = false
local errorUntil = 0
local mint = Color3.fromRGB(98, 234, 212)

-- 결과 보상 글자와 겹치지 않도록, 문구가 있을 때만 둥근 반투명 판을 맞춥니다.
local function setNotice(text: string)
	if notice == nil or noticeFrame == nil then
		return
	end
	notice.Text = text
	if text == "" or gui == nil then
		noticeFrame.Visible = false
		return
	end
	local maxW = math.max(160, gui.AbsoluteSize.X - 48)
	local bounds = TextService:GetTextSize(text, 15, Enum.Font.GothamBold, Vector2.new(maxW - 28, 64))
	notice.Size = UDim2.new(1, 0, 0, math.max(18, bounds.Y))
	noticeFrame.Size = UDim2.fromOffset(math.clamp(bounds.X + 28, 120, maxW), 0)
	noticeFrame.Visible = true
end

function Controller.request(action, payload)
	if remote then remote:FireServer(action, payload) end
end

local function label(parent, name, text, position, size)
	local item = Instance.new("TextLabel")
	item.Name = name; item.Text = text; item.Position = position; item.Size = size
	item.BackgroundTransparency = 1; item.TextColor3 = Color3.fromRGB(245, 247, 251)
	item.Font = Enum.Font.GothamBold; item.TextSize = 18; item.TextWrapped = true; item.Parent = parent
	return item
end

local function button(text, x, color)
	local item = Instance.new("TextButton")
	item.Text = text; item.Size = UDim2.new(0.46, 0, 0, 48); item.Position = UDim2.new(x, 0, 1, -62)
	item.BackgroundColor3 = color; item.TextColor3 = if color == mint then Color3.fromRGB(33,28,48) else Color3.new(1,1,1)
	item.Font = Enum.Font.GothamBold; item.TextSize = 19; item.Parent = panel
	local corner = Instance.new("UICorner"); corner.CornerRadius = UDim.new(0, 10); corner.Parent = item
	return item
end

local function render()
	panel.Visible = vote ~= nil
	if not vote then return end
	title.Text = if vote.Action == "Retry" then "파티멤버와 재도전 하시겠습니까?" else "파티멤버와 로비로 돌아가시겠습니까?"
	local lines = {}
	local ownAnswer = "Pending"
	for _, member in vote.Members do
		local state = if member.Answer == "Yes" then "확인" elseif member.Answer == "No" then "거절" else "대기"
		local suffix = if member.Leader then " · 파티장" elseif member.UserId == player.UserId then " · 나" else ""
		table.insert(lines, member.Name .. suffix .. "    " .. state)
		if member.UserId == player.UserId then ownAnswer = member.Answer end
	end
	rows.Text = table.concat(lines, "\n\n")
	accept.Text = if ownAnswer == "Yes" then "확인 완료 · 대기 중" elseif pending then "전송 중…" else "확인"
	accept.Active = ownAnswer == "Pending" and not pending
	accept.AutoButtonColor = accept.Active
	accept.BackgroundTransparency = if accept.Active then 0 else 0.35
	reject.Text = if ownAnswer == "Yes" then "파티 나가기" else "거절"
end

function Controller.init()
	if initialized then return end
	initialized = true
	gui = Instance.new("ScreenGui"); gui.Name = "RaidContinuationGui"; gui.ResetOnSpawn = false
	gui.DisplayOrder = 45; gui.Parent = player:WaitForChild("PlayerGui")
	panel = Instance.new("Frame"); panel.Name = "Consent"; panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5); panel.Size = UDim2.fromOffset(560, 390)
	panel.BackgroundColor3 = Color3.fromRGB(33,28,48); panel.Visible = false; panel.Active = true; panel.Parent = gui
	local corner = Instance.new("UICorner"); corner.CornerRadius = UDim.new(0, 14); corner.Parent = panel
	local stroke = Instance.new("UIStroke"); stroke.Color = Color3.fromRGB(143,116,184); stroke.Thickness = 2; stroke.Parent = panel
	local scale = Instance.new("UIScale"); scale.Parent = panel
	local function resize()
		local size = gui.AbsoluteSize
		scale.Scale = math.min(1, math.max(0.25, math.min((size.X - 24) / 560, (size.Y - 24) / 390)))
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize); resize()
	title = label(panel, "Title", "", UDim2.fromOffset(16,12), UDim2.new(1,-32,0,48))
	timer = label(panel, "Timer", "", UDim2.fromOffset(16,64), UDim2.new(1,-32,0,30)); timer.TextColor3 = mint
	rows = label(panel, "Members", "", UDim2.fromOffset(28,100), UDim2.new(1,-56,0,155)); rows.TextSize = 17
	label(panel, "Warning", "거절하거나 응답하지 않으면 파티에서 탈퇴 후 로비로 이동합니다.", UDim2.fromOffset(20,260), UDim2.new(1,-40,0,48)).TextSize = 14
	reject = button("거절", 0.025, Color3.fromRGB(81,61,110))
	accept = button("확인", 0.515, mint)
	noticeFrame = Instance.new("Frame")
	noticeFrame.Name = "NoticeFrame"
	noticeFrame.AnchorPoint = Vector2.new(0.5, 0)
	noticeFrame.Position = UDim2.new(0.5, 0, 0, 8)
	noticeFrame.AutomaticSize = Enum.AutomaticSize.Y
	noticeFrame.BackgroundColor3 = ColorConstants.Common.Black
	noticeFrame.BackgroundTransparency = 0.25
	noticeFrame.BorderSizePixel = 0
	noticeFrame.Visible = false
	noticeFrame.ZIndex = 8
	noticeFrame.Parent = gui
	local noticeCorner = Instance.new("UICorner")
	noticeCorner.CornerRadius = UDim.new(0, 12)
	noticeCorner.Parent = noticeFrame
	local noticeStroke = Instance.new("UIStroke")
	noticeStroke.Color = ColorConstants.Hud.TrayStroke
	noticeStroke.Thickness = 1
	noticeStroke.Transparency = 0.35
	noticeStroke.Parent = noticeFrame
	local noticePad = Instance.new("UIPadding")
	noticePad.PaddingTop = UDim.new(0, 6)
	noticePad.PaddingBottom = UDim.new(0, 6)
	noticePad.PaddingLeft = UDim.new(0, 14)
	noticePad.PaddingRight = UDim.new(0, 14)
	noticePad.Parent = noticeFrame
	notice = label(noticeFrame, "Notice", "", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 18))
	notice.TextSize = 15
	notice.TextWrapped = true
	notice.TextXAlignment = Enum.TextXAlignment.Center
	notice.TextColor3 = ColorConstants.Hud.Text
	notice.ZIndex = 9
	accept.Activated:Connect(function()
		if not vote or not accept.Active then return end
		pending = true; Controller.request("Answer", { Id = vote.Id, Accept = true }); render()
		task.delay(2, function() pending = false; render() end)
	end)
	reject.Activated:Connect(function()
		if not vote then return end
		local own = "Pending"
		for _, member in vote.Members do if member.UserId == player.UserId then own = member.Answer end end
		if own == "Yes" then Controller.request("Leave")
		else Controller.request("Answer", { Id = vote.Id, Accept = false }) end
	end)
	task.spawn(function()
		remote = ReplicatedStorage:WaitForChild("RaidContinuation", 30)
		if not remote then return end
		remote.OnClientEvent:Connect(function(payload)
			if payload.Status == "Retrying" then
				return
			end
			if payload.Travel == "Lobby" or payload.Travel == "Retry" then
				local destination = if payload.Travel == "Retry" then "Game" else "Lobby"
				local LoadingSessionController = require(ReplicatedStorage:WaitForChild("Controllers"):WaitForChild("LoadingSessionController"))
				LoadingSessionController.beginTravel(function()
					if remote then remote:FireServer("RetryTravel") end
				end, destination)
				remote:FireServer("TeleportGuiReady")
				return
			end
			if payload.Error then
				local text = if typeof(payload.Error) == "string" then payload.Error else "이동에 실패했습니다."
				local _, detail = string.match(text, "^(LD%-%w+)|(.*)$")
				if detail ~= nil and detail ~= "" then
					text = detail
				end
				local session = ReplicatedStorage:FindFirstChild("Controllers")
				local moduleScript = if session then session:FindFirstChild("LoadingSessionController") else nil
				if moduleScript and moduleScript:IsA("ModuleScript") then
					local loading = require(moduleScript)
					local travelVisible = loading.isTraveling ~= nil and loading.isTraveling() == true
					if travelVisible and loading.failTravel ~= nil then
						loading.failTravel(if typeof(payload.Error) == "string" then payload.Error else text, true)
					elseif payload.Ended == true and loading.dismissTravel ~= nil then
						loading.dismissTravel()
					else
						loading.failTravel(if typeof(payload.Error) == "string" then payload.Error else text, payload.AllowLeave == true)
					end
				end
				errorUntil = os.clock() + 6
				setNotice(text)
				task.delay(6, function() if notice.Text == text then setNotice("") end end)
				return
			end
			vote = payload.Vote; pending = false; render()
		end)
		Controller.request("GetState")
		while gui.Parent do
			if vote then
				timer.Text = `남은 시간 {math.max(0, math.ceil(vote.Deadline - Workspace:GetServerTimeNow()))}초`
			end
			local expires = player:GetAttribute("RaidPartyExpiresAt")
			if not vote and os.clock() >= errorUntil then
				local active = player:GetAttribute("RaidPartyActive") == true
				-- notice.Text = "파티가 종료되었습니다. 나가기를 눌러 로비로 이동해 주세요."
				local partyNotice = if not active then ""
					elseif player:GetAttribute("RaidPartyLeader") ~= player.UserId then "파티장이 다음 진행을 선택합니다."
					else "파티 유지 중 · 다음 진행을 선택해 주세요."
				if active and typeof(expires) == "number" and expires > 0 then
					local left = math.ceil(expires - Workspace:GetServerTimeNow())
					if left > 0 and left <= 300 then partyNotice ..= `  ·  만료까지 {math.ceil(left / 60)}분` end
				end
				setNotice(partyNotice)
			end
			task.wait(0.25)
		end
	end)
end

return Controller
