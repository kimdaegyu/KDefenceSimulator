--!strict
--[[
	DeckNoticeController (Client)
	역할: 새로 얻은 유닛이 빈 덱 칸에 장착되면 확인만 보내고, 안내 문구는 띄우지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
-- local Data = Shared:WaitForChild("Data")

-- 자동 장착 안내 문구는 잠시 띄우지 않습니다. 다시 켤 때는 Shared, Data, 아래 require, 표시 함수, showText 호출의 주석을 해제합니다.
-- local Localization = require(Shared:WaitForChild("Localization"))
-- local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
-- local UnitData = require(Data:WaitForChild("UnitData"))

local DeckNoticeController = {}

local shown: { [number]: boolean } = {}
local isInitialized = false
-- local label: TextLabel? = nil
-- local noticeQueue: { string } = {}
-- local isPlayingNotice = false

--[[ 자동 장착 안내 문구. 다시 켤 때는 이 블록 주석을 해제합니다.
local function ensureLabel(): TextLabel
	local existing = label
	if existing ~= nil then
		return existing
	end

	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")
	local screen = Instance.new("ScreenGui")
	screen.Name = "DeckAutoEquipNotice"
	screen.ResetOnSpawn = false
	screen.DisplayOrder = 35
	screen.IgnoreGuiInset = true
	screen.Parent = playerGui

	local created = Instance.new("TextLabel")
	created.Name = "Notice"
	created.AnchorPoint = Vector2.new(0.5, 0)
	created.Position = UDim2.new(0.5, 0, 0, 18)
	created.Size = UDim2.new(0.8, 0, 0, 36)
	created.BackgroundColor3 = Color3.fromRGB(28, 22, 42)
	created.BackgroundTransparency = 0.12
	created.BorderSizePixel = 0
	created.Font = Enum.Font.GothamBold
	created.TextSize = 18
	created.TextColor3 = Color3.fromRGB(245, 247, 251)
	created.TextWrapped = true
	created.Visible = false
	created.Parent = screen
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = created
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(520, 48)
	limit.Parent = created

	label = created
	return created
end

local function playNextNotice()
	if isPlayingNotice then
		return
	end
	local text = table.remove(noticeQueue, 1)
	if text == nil then
		return
	end
	isPlayingNotice = true
	local notice = ensureLabel()
	notice.Text = text
	notice.Visible = true
	task.delay(2.4, function()
		isPlayingNotice = false
		if #noticeQueue == 0 and label ~= nil then
			label.Visible = false
		end
		playNextNotice()
	end)
end

local function showText(text: string)
	table.insert(noticeQueue, text)
	playNextNotice()
end
]]

local function acknowledge(unitId: number)
	local folder = ReplicatedStorage:FindFirstChild("DeckRemotes")
	local remote = if folder ~= nil then folder:FindFirstChild("AckAutoEquip") else nil
	if remote ~= nil and remote:IsA("RemoteEvent") then
		remote:FireServer(unitId)
	end
end

local function refresh()
	local player = Players.LocalPlayer
	local data = PlayerDataController.get()
	if player == nil or data == nil then
		return
	end

	local pending: { [number]: boolean } = {}
	for _, unitId in data.Account.PendingAutoEquipUnitIds do
		pending[unitId] = true
		if shown[unitId] == true then
			continue
		end
		shown[unitId] = true
		-- local name = UnitData.getLocalizedName(unitId, player) or tostring(unitId)
		-- showText(Localization.getText(LocalizationKeys.UI.Deck.AutoEquipped, player, { name = name }))
		acknowledge(unitId)
	end
	for unitId in shown do
		if pending[unitId] ~= true then
			shown[unitId] = nil
		end
	end
end

function DeckNoticeController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	PlayerDataController.onChanged(function()
		refresh()
	end)
	task.defer(refresh)
end

return DeckNoticeController
