--!strict
--[[
	TitleOverheadController (Client, Lobby)
	역할: 서버가 복제한 착용 타이틀 Id 를 관찰자 언어의 머리 위 글자로 표시합니다.
	      이름과 타이틀은 머리 애니메이션이 아니라 몸통의 기본 자세를 기준으로 둡니다.
	      Studio 로비 부하 테스트 NPC 도 같은 이름판을 쓰고, 그 둘째 줄은 TowerTier 속성입니다.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")

local AchievementData = require(Data:WaitForChild("AchievementData"))
local Constants = require(Shared:WaitForChild("Constants"))
local LobbyLoadTestRules = require(Shared:WaitForChild("LobbyLoadTestRules"))
local TitleRules = require(Shared:WaitForChild("TitleRules"))

local BILLBOARD_NAME = "EquippedTitleBillboard"
local ANCHOR_NAME = "TitleAnchor"
local MINT = Color3.fromRGB(98, 234, 212)
local INK = Color3.fromRGB(20, 12, 32)
local NAME_COLOR = Color3.fromRGB(255, 255, 255)
-- Scale 은 스터드다. Offset(픽셀)은 거리와 상관없이 화면에서 같은 크기로 남는다.
local BILLBOARD_WIDTH = 7
local TITLE_HEIGHT = 0.85
local NAME_HEIGHT = 0.72

local TitleOverheadController = {}

local isInitialized = false
local localLocaleConnection: RBXScriptConnection? = nil

type Watch = {
	Attribute: RBXScriptConnection,
	Character: RBXScriptConnection,
	Appearance: RBXScriptConnection,
	Removing: RBXScriptConnection,
}

local watches: { [Player]: Watch } = {}
local adorneeWatches: { [Model]: RBXScriptConnection } = {}
local mountTokens: { [Model]: number } = {}
local loadTestWatches: { [Model]: RBXScriptConnection } = {}
local boundLoadTestFolders: { [Instance]: boolean } = {}

local function readTitleId(player: Player): number
	local value = player:GetAttribute(TitleRules.EQUIPPED_ATTRIBUTE)
	if typeof(value) ~= "number" or value ~= math.floor(value) or value < 1 then
		return 0
	end
	if AchievementData.getAchievement(value) == nil then
		return 0
	end
	return value
end

local function clearCharacter(character: Model)
	local adorneeWatch = adorneeWatches[character]
	if adorneeWatch ~= nil then
		adorneeWatch:Disconnect()
		adorneeWatches[character] = nil
	end
	local existing = character:FindFirstChild(BILLBOARD_NAME)
	if existing ~= nil then
		existing:Destroy()
	end
	local anchor = character:FindFirstChild(ANCHOR_NAME)
	if anchor ~= nil then
		anchor:Destroy()
	end
end

local function findJoint(part: BasePart): Motor6D?
	for _, child in part:GetChildren() do
		if child:IsA("Motor6D") and child.Part1 == part and child.Part0 ~= nil and child.Part0:IsA("BasePart") then
			return child
		end
	end
	return nil
end

-- Idle·이동 애니메이션의 Transform 은 빼고, 파츠가 연결된 기본 자세만 따라간다.
local function restHeadOffset(root: BasePart, head: BasePart): Vector3
	local point = Vector3.zero
	local current: BasePart? = head
	local guard = 0
	while current ~= nil and current ~= root and guard < 8 do
		guard += 1
		local joint = findJoint(current)
		if joint == nil then
			break
		end
		local part0 = joint.Part0
		if part0 == nil or not part0:IsA("BasePart") then
			break
		end
		point = (joint.C0 * joint.C1:Inverse()):PointToWorldSpace(point)
		current = part0
	end
	if current ~= root then
		return Vector3.new(0, 2, 0)
	end
	return point
end

local function createStableAnchor(character: Model): BasePart?
	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return nil
	end
	local head = character:FindFirstChild("Head")
	local offset = if head ~= nil and head:IsA("BasePart") then restHeadOffset(root, head) else Vector3.new(0, 2, 0)

	local anchor = Instance.new("Part")
	anchor.Name = ANCHOR_NAME
	anchor.Transparency = 1
	anchor.Anchored = false
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Massless = true
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = root.CFrame * CFrame.new(offset)

	local weld = Instance.new("Weld")
	weld.Name = "TitleAnchorWeld"
	weld.Part0 = root
	weld.Part1 = anchor
	weld.C0 = CFrame.new(offset)
	weld.C1 = CFrame.identity
	weld.Parent = anchor
	anchor.Parent = character
	return anchor
end

local mountWhenReady: (Player, Model) -> ()

local function createLine(name: string, text: string, color: Color3, heightScale: number, yScale: number): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Position = UDim2.fromScale(0, yScale)
	label.Size = UDim2.fromScale(1, heightScale)
	label.Font = Enum.Font.GothamBold
	label.Text = text
	label.TextColor3 = color
	label.TextStrokeColor3 = INK
	label.TextStrokeTransparency = 0
	label.TextScaled = true
	label.TextWrapped = true
	label.TextTruncate = Enum.TextTruncate.None
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.AutoLocalize = false
	label.Active = false
	local constraint = Instance.new("UITextSizeConstraint")
	-- 가까이에서는 너무 커지지 않고, 멀어지면 빌보드와 함께 작아진다.
	constraint.MaxTextSize = 22
	constraint.MinTextSize = 1
	constraint.Parent = label
	return label
end

local function hideDefaultName(character: Model)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	end
end

local function mount(player: Player, character: Model)
	clearCharacter(character)
	if character.Parent == nil then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	local adornee = createStableAnchor(character)
	if adornee == nil or root == nil or not root:IsA("BasePart") then
		return
	end

	local titleId = readTitleId(player)
	local showTitle = titleId > 0
	local height = if showTitle then TITLE_HEIGHT + NAME_HEIGHT else NAME_HEIGHT
	local billboard = Instance.new("BillboardGui")
	billboard.Name = BILLBOARD_NAME
	billboard.Adornee = adornee
	billboard.AlwaysOnTop = false
	billboard.LightInfluence = 0
	billboard.MaxDistance = 100
	billboard.Size = UDim2.fromScale(BILLBOARD_WIDTH, height)
	billboard.StudsOffset = Vector3.zero
	-- 빌보드 중심을 올려, 이름 하단이 몸통 기준 머리에서 BodyClearance 만큼 떨어지게 한다.
	local clearance = Constants.TitleOverhead.BodyClearance
	billboard.StudsOffsetWorldSpace = Vector3.new(0, clearance + height * 0.5, 0)
	billboard.Active = false
	billboard.ResetOnSpawn = false
	billboard.Parent = character

	local displayName = player.DisplayName
	if displayName == "" then
		displayName = player.Name
	end
	local nameLabel = createLine("PlayerName", displayName, NAME_COLOR, NAME_HEIGHT / height, 1 - NAME_HEIGHT / height)
	nameLabel.Parent = billboard
	if showTitle then
		local titleLabel = createLine(
			"Title",
			AchievementData.getDisplayTitle(titleId, Players.LocalPlayer),
			MINT,
			TITLE_HEIGHT / height,
			0
		)
		titleLabel.Parent = billboard
	end

	hideDefaultName(character)
	-- 기준은 몸통이다. 머리가 교체될 때는 기본 자세 높이를 다시 잡는다.
	adorneeWatches[character] = root.AncestryChanged:Connect(function(_, parent)
		if parent ~= nil or player.Character ~= character then
			return
		end
		task.defer(function()
			if player.Character == character and character.Parent ~= nil then
				mountWhenReady(player, character)
			end
		end)
	end)
end

function mountWhenReady(player: Player, character: Model)
	local token = (mountTokens[character] or 0) + 1
	mountTokens[character] = token
	task.spawn(function()
		if character:FindFirstChild("HumanoidRootPart") == nil then
			character:WaitForChild("HumanoidRootPart", 8)
		end
		if character:FindFirstChild("Head") == nil then
			character:WaitForChild("Head", 8)
		end
		if mountTokens[character] ~= token or player.Character ~= character or character.Parent == nil then
			return
		end
		mount(player, character)
	end)
end

local function refresh(player: Player)
	local character = player.Character
	if character ~= nil then
		mountWhenReady(player, character)
	end
end

local function unwatch(player: Player)
	local watch = watches[player]
	if watch == nil then
		return
	end
	watch.Attribute:Disconnect()
	watch.Character:Disconnect()
	watch.Appearance:Disconnect()
	watch.Removing:Disconnect()
	watches[player] = nil
	local character = player.Character
	if character ~= nil then
		mountTokens[character] = (mountTokens[character] or 0) + 1
		clearCharacter(character)
	end
end

local function watch(player: Player)
	if watches[player] ~= nil then
		refresh(player)
		return
	end
	watches[player] = {
		Attribute = player:GetAttributeChangedSignal(TitleRules.EQUIPPED_ATTRIBUTE):Connect(function()
			refresh(player)
		end),
		Character = player.CharacterAdded:Connect(function(character)
			mountWhenReady(player, character)
		end),
		Appearance = player.CharacterAppearanceLoaded:Connect(function(character)
			mountWhenReady(player, character)
		end),
		Removing = player.CharacterRemoving:Connect(function(character)
			mountTokens[character] = (mountTokens[character] or 0) + 1
			clearCharacter(character)
		end),
	}
	if player.Character ~= nil then
		mountWhenReady(player, player.Character)
	end
end

local function refreshAll()
	for _, player in Players:GetPlayers() do
		refresh(player)
	end
end

local function mountLoadTest(model: Model)
	clearCharacter(model)
	if model.Parent == nil or model:GetAttribute(LobbyLoadTestRules.AttributeBot) ~= true then
		return
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	local adornee = createStableAnchor(model)
	if adornee == nil or root == nil or not root:IsA("BasePart") then
		return
	end

	local tierValue = model:GetAttribute(LobbyLoadTestRules.AttributeTowerTier)
	local showTier = typeof(tierValue) == "number" and tierValue == math.floor(tierValue)
	local height = if showTier then TITLE_HEIGHT + NAME_HEIGHT else NAME_HEIGHT
	local billboard = Instance.new("BillboardGui")
	billboard.Name = BILLBOARD_NAME
	billboard.Adornee = adornee
	billboard.AlwaysOnTop = false
	billboard.LightInfluence = 0
	billboard.MaxDistance = 100
	billboard.Size = UDim2.fromScale(BILLBOARD_WIDTH, height)
	billboard.StudsOffset = Vector3.zero
	local clearance = Constants.TitleOverhead.BodyClearance
	billboard.StudsOffsetWorldSpace = Vector3.new(0, clearance + height * 0.5, 0)
	billboard.Active = false
	billboard.ResetOnSpawn = false
	billboard.Parent = model

	local nameLabel = createLine("PlayerName", model.Name, NAME_COLOR, NAME_HEIGHT / height, 1 - NAME_HEIGHT / height)
	nameLabel.Parent = billboard
	if showTier then
		local tierLabel = createLine("TowerTier", tostring(tierValue), MINT, TITLE_HEIGHT / height, 0)
		tierLabel.Parent = billboard
	end
	hideDefaultName(model)
end

local function mountLoadTestWhenReady(model: Model)
	local token = (mountTokens[model] or 0) + 1
	mountTokens[model] = token
	task.spawn(function()
		if model:FindFirstChild("HumanoidRootPart") == nil then
			model:WaitForChild("HumanoidRootPart", 8)
		end
		if mountTokens[model] ~= token or model.Parent == nil then
			return
		end
		mountLoadTest(model)
	end)
end

local function watchLoadTestModel(model: Instance)
	if not model:IsA("Model") or loadTestWatches[model] ~= nil then
		return
	end
	if model:GetAttribute(LobbyLoadTestRules.AttributeBot) ~= true then
		local pending: RBXScriptConnection
		local ancestry: RBXScriptConnection
		pending = model:GetAttributeChangedSignal(LobbyLoadTestRules.AttributeBot):Connect(function()
			if model:GetAttribute(LobbyLoadTestRules.AttributeBot) ~= true then
				return
			end
			pending:Disconnect()
			ancestry:Disconnect()
			if loadTestWatches[model] == pending then
				loadTestWatches[model] = nil
			end
			watchLoadTestModel(model)
		end)
		ancestry = model.AncestryChanged:Connect(function()
			if model.Parent ~= nil then
				return
			end
			pending:Disconnect()
			ancestry:Disconnect()
			if loadTestWatches[model] == pending then
				loadTestWatches[model] = nil
			end
		end)
		loadTestWatches[model] = pending
		return
	end
	loadTestWatches[model] = model.AncestryChanged:Connect(function()
		if model.Parent ~= nil then
			return
		end
		local connection = loadTestWatches[model]
		if connection ~= nil then
			connection:Disconnect()
			loadTestWatches[model] = nil
		end
		mountTokens[model] = (mountTokens[model] or 0) + 1
		clearCharacter(model)
	end)
	mountLoadTestWhenReady(model)
end

local function bindLoadTestFolder(folder: Instance)
	if boundLoadTestFolders[folder] then
		return
	end
	boundLoadTestFolders[folder] = true
	folder.ChildAdded:Connect(function(child)
		watchLoadTestModel(child)
	end)
	for _, child in folder:GetChildren() do
		watchLoadTestModel(child)
	end
end

local function watchLoadTestFolders()
	local existing = Workspace:FindFirstChild(LobbyLoadTestRules.FolderName)
	if existing ~= nil then
		bindLoadTestFolder(existing)
	end
	Workspace.ChildAdded:Connect(function(child)
		if child.Name == LobbyLoadTestRules.FolderName then
			bindLoadTestFolder(child)
		end
	end)
end

function TitleOverheadController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(unwatch)

	local localPlayer = Players.LocalPlayer
	if localPlayer ~= nil then
		localLocaleConnection = localPlayer:GetPropertyChangedSignal("LocaleId"):Connect(refreshAll)
	end
	-- 데이터보다 캐릭터가 먼저 나와 첫 장착을 놓쳐도, 입장 직후 한 번 더 붙입니다.
	task.delay(2, refreshAll)
	watchLoadTestFolders()
end

return TitleOverheadController
