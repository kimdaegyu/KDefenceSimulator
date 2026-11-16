--!strict
--[[
	StudioCheatUIController (Client, Studio only)
	역할: F7로 열고 닫는 PlayerData 테스트 치트 창을 생성합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextLabelUtil = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("TextLabelUtil"))
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local REMOTE_FOLDER_NAME = "StudioCheatRemotes"
local EXECUTE_REMOTE_NAME = "ExecuteCheat"
local SCREEN_GUI_NAME = "StudioCheatScreenGui"

type CheatDefinition = {
	Id: string,
	Description: string,
	Parameter1Placeholder: string,
	Parameter2Placeholder: string,
	ParameterCount: number,
}

type CheatResult = {
	Success: boolean,
	Message: string,
}

local CHEATS: { CheatDefinition } = {
	{
		Id = "A",
		Description = "A. AuraPower 값 변경",
		Parameter1Placeholder = "새 AuraPower",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 1,
	},
	{
		Id = "B",
		Description = "B. Gold 값 변경",
		Parameter1Placeholder = "새 Gold",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 1,
	},
	{
		Id = "C",
		Description = "C. AuraShard 값 변경",
		Parameter1Placeholder = "새 AuraShard",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 1,
	},
	{
		Id = "G",
		Description = "G. Orb 값 변경",
		Parameter1Placeholder = "새 Orb",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 1,
	},
	{
		Id = "D",
		Description = "D. 보유 유닛 Level 변경",
		Parameter1Placeholder = "Unit ID",
		Parameter2Placeholder = "새 Level",
		ParameterCount = 2,
	},
	{
		Id = "E",
		Description = "E. 유닛 목록으로 Deck 적용",
		Parameter1Placeholder = "103;104;105;106",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 1,
	},
	{
		Id = "F",
		Description = "F. Projectile 시스템 테스트 10종",
		Parameter1Placeholder = "사용 안 함",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 0,
	},
	{
		Id = "H",
		Description = "H. 미보유 유닛 등급 시작 레벨로 지급",
		Parameter1Placeholder = "사용 안 함",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 0,
	},
	{
		Id = "I",
		Description = "I. 가차권 수량 변경",
		Parameter1Placeholder = "일반 가차권(18)",
		Parameter2Placeholder = "고급 가차권(19)",
		ParameterCount = 2,
	},
	{
		Id = "J",
		Description = "J. 가차 신규 연출 미리보기 (지급 없음)",
		Parameter1Placeholder = "사용 안 함",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 0,
	},
	{
		Id = "K",
		Description = "K. Default 외 유닛 미보유",
		Parameter1Placeholder = "사용 안 함",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 0,
	},
	{
		Id = "L",
		Description = "L. 현재 패스 경험치 변경",
		Parameter1Placeholder = "새 Pass XP",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 1,
	},
	{
		Id = "M",
		Description = "M. 패스 수령 보상 리셋",
		Parameter1Placeholder = "사용 안 함",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 0,
	},
	{
		Id = "N",
		Description = "N. 최초 접속 계정 초기화",
		Parameter1Placeholder = "UserId",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 1,
	},
	{
		Id = "O",
		Description = "O. 보유 유닛 레벨 일괄 변경",
		Parameter1Placeholder = "새 Level",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 1,
	},
	{
		Id = "P",
		Description = "P. Unit 101~140 획득 레벨 지급",
		Parameter1Placeholder = "사용 안 함",
		Parameter2Placeholder = "사용 안 함",
		ParameterCount = 0,
	},
}

local COLORS = {
	Background = Color3.fromRGB(24, 27, 34),
	Header = Color3.fromRGB(35, 39, 49),
	Row = Color3.fromRGB(42, 47, 58),
	Input = Color3.fromRGB(28, 31, 39),
	Button = Color3.fromRGB(55, 122, 246),
	Disabled = Color3.fromRGB(58, 62, 72),
	Text = Color3.fromRGB(239, 242, 248),
	MutedText = Color3.fromRGB(154, 163, 178),
	Success = Color3.fromRGB(92, 214, 137),
	Error = Color3.fromRGB(255, 111, 111),
}

local StudioCheatUIController = {}

local isInitialized = false
local screenGui: ScreenGui? = nil
local executeRemote: RemoteFunction? = nil
local statusLabel: TextLabel? = nil

local function addCorner(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function createTextLabel(parent: Instance, text: string, size: UDim2, position: UDim2): TextLabel
	local label = TextLabelUtil.create()
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.Gotham
	label.Text = text
	label.TextColor3 = COLORS.Text
	label.TextSize = 14
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Size = size
	label.Position = position
	label.Parent = parent
	return label
end

local function createParameterInput(parent: Instance, placeholder: string, enabled: boolean): TextBox
	local input = Instance.new("TextBox")
	input.BackgroundColor3 = if enabled then COLORS.Input else COLORS.Disabled
	input.BorderSizePixel = 0
	input.ClearTextOnFocus = false
	input.Font = Enum.Font.Gotham
	input.PlaceholderColor3 = COLORS.MutedText
	input.PlaceholderText = placeholder
	input.Text = ""
	input.TextColor3 = COLORS.Text
	input.TextSize = 13
	input.TextEditable = enabled
	input.Size = UDim2.new(0, 150, 0, 38)
	addCorner(input, 6)
	input.Parent = parent
	return input
end

local function setStatus(success: boolean, message: string)
	local label = statusLabel
	if label == nil then
		return
	end

	label.Text = message
	label.TextColor3 = if success then COLORS.Success else COLORS.Error
end

local function executeCheat(definition: CheatDefinition, parameter1: TextBox, parameter2: TextBox, button: TextButton)
	if definition.Id == "J" then
		if not RunService:IsStudio() then
			setStatus(false, "Studio 에서만 사용할 수 있습니다.")
			return
		end

		local summonUi = require(ReplicatedStorage:WaitForChild("Controllers"):WaitForChild("GachaSummonUIController"))
		local ok, success, message = pcall(function()
			return summonUi.previewStudioReveal()
		end)
		if not ok then
			setStatus(false, "미리보기를 시작하지 못했습니다.")
			return
		end
		setStatus(success == true, tostring(message))
		return
	end

	local remote = executeRemote
	if remote == nil then
		setStatus(false, "치트 서버와 연결되지 않았습니다.")
		return
	end

	button.Active = false
	button.AutoButtonColor = false
	button.Text = "처리 중"

	task.spawn(function()
		local ok, response = pcall(function()
			return remote:InvokeServer(definition.Id, parameter1.Text, parameter2.Text)
		end)

		button.Active = true
		button.AutoButtonColor = true
		button.Text = "확인"

		if not ok then
			setStatus(false, `요청 실패: {tostring(response)}`)
			return
		end

		if typeof(response) ~= "table" then
			setStatus(false, "서버 응답 형식이 올바르지 않습니다.")
			return
		end

		local cheatResult = response :: CheatResult
		setStatus(cheatResult.Success == true, tostring(cheatResult.Message))
	end)
end

local function bindVerticalCanvas(scrollingFrame: ScrollingFrame, listLayout: UIListLayout)
	local function updateCanvas()
		local extraHeight = 0
		local padding = scrollingFrame:FindFirstChildOfClass("UIPadding")
		if padding ~= nil then
			extraHeight = padding.PaddingTop.Offset + padding.PaddingBottom.Offset
		end

		scrollingFrame.CanvasSize = UDim2.new(0, 0, 0, listLayout.AbsoluteContentSize.Y + extraHeight)
	end

	listLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(updateCanvas)
	updateCanvas()
end

local function createColumnHeader(parent: Instance, text: string, position: UDim2, width: number)
	local label = createTextLabel(parent, text, UDim2.new(0, width, 0, 24), position)
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = COLORS.MutedText
	label.TextSize = 12
end

local function createCheatRow(parent: Instance, definition: CheatDefinition, layoutOrder: number)
	local row = Instance.new("Frame")
	row.BackgroundColor3 = COLORS.Row
	row.BorderSizePixel = 0
	row.LayoutOrder = layoutOrder
	row.Size = UDim2.new(1, 0, 0, 58)
	addCorner(row, 7)
	row.Parent = parent

	local description = createTextLabel(row, definition.Description, UDim2.new(0, 235, 1, 0), UDim2.new(0, 14, 0, 0))
	description.Font = Enum.Font.GothamMedium

	local parameter1 = createParameterInput(row, definition.Parameter1Placeholder, definition.ParameterCount >= 1)
	parameter1.Position = UDim2.new(0, 257, 0.5, -19)

	local parameter2 = createParameterInput(row, definition.Parameter2Placeholder, definition.ParameterCount >= 2)
	parameter2.Position = UDim2.new(0, 419, 0.5, -19)

	if definition.Id == "E" then
		parameter2.Visible = false
		parameter1.Size = UDim2.new(0, 312, 0, 38)
	end

	local confirmButton = Instance.new("TextButton")
	confirmButton.BackgroundColor3 = COLORS.Button
	confirmButton.BorderSizePixel = 0
	confirmButton.Font = Enum.Font.GothamBold
	confirmButton.Text = "확인"
	confirmButton.TextColor3 = Color3.new(1, 1, 1)
	confirmButton.TextSize = 14
	confirmButton.Size = UDim2.new(0, 88, 0, 38)
	confirmButton.Position = UDim2.new(1, -102, 0.5, -19)
	addCorner(confirmButton, 6)
	confirmButton.Parent = row

	confirmButton.Activated:Connect(function()
		executeCheat(definition, parameter1, parameter2, confirmButton)
	end)
end

local function createWindow(playerGui: PlayerGui): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = SCREEN_GUI_NAME
	gui.DisplayOrder = 1000
	gui.Enabled = false
	gui.IgnoreGuiInset = false
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local window = Instance.new("Frame")
	window.Name = "Window"
	window.Active = true
	window.BackgroundColor3 = COLORS.Background
	window.BorderSizePixel = 0
	window.ClipsDescendants = true
	window.Size = UDim2.new(0, 680, 0, 452)
	window.Position = UDim2.new(0.5, -340, 0.5, -226)
	addCorner(window, 10)
	window.Parent = gui

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundColor3 = COLORS.Header
	header.BorderSizePixel = 0
	header.Size = UDim2.new(1, 0, 0, 58)
	header.Parent = window

	local title = createTextLabel(header, "Studio PlayerData 치트 창", UDim2.new(1, -32, 0, 24), UDim2.new(0, 16, 0, 9))
	title.Font = Enum.Font.GothamBold
	title.TextSize = 17

	local subtitle = createTextLabel(header, "F7로 열기 / 닫기 · Studio에서만 동작", UDim2.new(1, -32, 0, 18), UDim2.new(0, 16, 0, 32))
	subtitle.TextColor3 = COLORS.MutedText
	subtitle.TextSize = 11

	createColumnHeader(window, "치트 설명", UDim2.new(0, 16, 0, 67), 235)
	createColumnHeader(window, "파라미터 1", UDim2.new(0, 265, 0, 67), 150)
	createColumnHeader(window, "파라미터 2", UDim2.new(0, 427, 0, 67), 150)
	createColumnHeader(window, "실행", UDim2.new(1, -94, 0, 67), 70)

	local rows = Instance.new("ScrollingFrame")
	rows.Name = "CheatRows"
	rows.Active = true
	rows.BackgroundTransparency = 1
	rows.BorderSizePixel = 0
	rows.AutomaticCanvasSize = Enum.AutomaticSize.None
	rows.CanvasSize = UDim2.new(0, 0, 0, 0)
	rows.ScrollBarImageColor3 = COLORS.MutedText
	rows.ScrollBarThickness = 8
	rows.ScrollingDirection = Enum.ScrollingDirection.Y
	rows.ScrollingEnabled = true
	rows.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar
	rows.Size = UDim2.new(1, -24, 0, 318)
	rows.Position = UDim2.new(0, 12, 0, 92)
	rows.Parent = window

	local rowsPadding = Instance.new("UIPadding")
	rowsPadding.PaddingBottom = UDim.new(0, 8)
	rowsPadding.Parent = rows

	local listLayout = Instance.new("UIListLayout")
	listLayout.Padding = UDim.new(0, 7)
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Parent = rows
	bindVerticalCanvas(rows, listLayout)

	for index, definition in CHEATS do
		createCheatRow(rows, definition, index)
	end

	local createdStatusLabel = createTextLabel(
		window,
		"값을 입력한 뒤 확인 버튼을 누르세요.",
		UDim2.new(1, -32, 0, 24),
		UDim2.new(0, 16, 1, -32)
	)
	createdStatusLabel.TextColor3 = COLORS.MutedText
	createdStatusLabel.TextSize = 12
	statusLabel = createdStatusLabel

	gui.Parent = playerGui
	return gui
end

local function toggleWindow()
	local gui = screenGui
	if gui == nil then
		return
	end

	gui.Enabled = not gui.Enabled
end

function StudioCheatUIController.init()
	if isInitialized or not RunService:IsStudio() then
		return
	end

	isInitialized = true

	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
		screenGui = createWindow(playerGui)

		local remoteFolder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 15)
		if remoteFolder ~= nil then
			local remote = remoteFolder:WaitForChild(EXECUTE_REMOTE_NAME, 15)
			if remote ~= nil and remote:IsA("RemoteFunction") then
				executeRemote = remote
			end
		end

		if executeRemote == nil then
			setStatus(false, "치트 서버 RemoteFunction을 찾지 못했습니다.")
		end
	end)

	UserInputService.InputBegan:Connect(function(input: InputObject, _gameProcessed: boolean)
		if input.KeyCode ~= Enum.KeyCode.F7 then
			return
		end

		if UserInputService:GetFocusedTextBox() ~= nil then
			return
		end

		toggleWindow()
	end)
end

return StudioCheatUIController
