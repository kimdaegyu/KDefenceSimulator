--!strict
--[[
	LobbyCharacterHoverController (Client, Lobby 전용)
	역할: 다른 유저 캐릭터를 가리키면 하얀 외곽선을 보이고, 클릭하거나 탭하면 기존 프로필을 엽니다.
	      Game Place 에서는 init 하지 않습니다.

	외곽선은 클라이언트당 Highlight 하나입니다. Adornee 만 바꾸고, 다른 클라이언트로 복제되지 않습니다.
	대상은 카메라 레이 하나로 찾고, 서버에 Hover 상태를 보내지 않습니다.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")

local LobbyCharacterPick = require(Shared:WaitForChild("LobbyCharacterPick"))
local LoadingInputLock = require(Shared:WaitForChild("LoadingInputLock"))
local LobbyPlayerDirectoryController = require(Controllers:WaitForChild("LobbyPlayerDirectoryController"))
local LobbyPlayerListUIController = require(Controllers:WaitForChild("LobbyPlayerListUIController"))

local FOLDER_NAME = "LobbyCharacterHoverLocal"
-- 모바일 에뮬레이터는 탭 한 번에 터치와 마우스를 같이 보냅니다.
local DUPLICATE_POINTER_SECONDS = 0.12

type PointerPress = {
	Input: InputObject,
	Start: Vector2,
	StartedAt: number,
	IsTouch: boolean,
	Dragged: boolean,
	-- 탭이 시작될 때 손가락 아래에 있던 유저. 카메라가 조금 돌아가 손을 뗄 때 레이가 빗나가도 이 탭은 유지합니다.
	UserId: number?,
}

local LobbyCharacterHoverController = {}

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
-- CanCollide 가 꺼진 장식·액세서리도 CanQuery 이면 맞습니다.
rayParams.RespectCanCollide = false

local isInitialized = false
local generation = 0
local windowFocused = true
local hoverDebt = 0
local highlightToken = 0
local feedbackUntil = 0
local lastTouchClock = -1
local press: PointerPress? = nil
local touches: { [InputObject]: boolean } = {}
local connections: { RBXScriptConnection } = {}
local adorneeConnection: RBXScriptConnection? = nil
local hoverHighlight: Highlight? = nil

local pollHover: () -> ()

local function hoverEnabled(): boolean
	return UserInputService.MouseEnabled and UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
end

local function unbindAdornee()
	if adorneeConnection ~= nil then
		adorneeConnection:Disconnect()
		adorneeConnection = nil
	end
end

local function hideHighlight()
	local highlight = hoverHighlight
	local showing = highlight ~= nil and highlight.Parent ~= nil and highlight.Enabled
	if not showing and adorneeConnection == nil then
		if highlight ~= nil and highlight.Parent == nil then
			hoverHighlight = nil
		end
		return
	end
	highlightToken += 1
	feedbackUntil = 0
	unbindAdornee()
	if highlight == nil or highlight.Parent == nil then
		hoverHighlight = nil
		return
	end
	highlight.Enabled = false
	highlight.Adornee = nil
end

local function applyHighlightStyle(highlight: Highlight)
	highlight.FillTransparency = LobbyCharacterPick.FillTransparency
	highlight.OutlineColor = Color3.fromRGB(
		LobbyCharacterPick.OutlineRed,
		LobbyCharacterPick.OutlineGreen,
		LobbyCharacterPick.OutlineBlue
	)
	highlight.OutlineTransparency = LobbyCharacterPick.OutlineTransparency
	if LobbyCharacterPick.DepthMode ~= "Occluded" then
		error("[LobbyCharacterHoverController] Highlight DepthMode 는 Occluded 여야 합니다.")
	end
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Enabled = false
	highlight.Adornee = nil
end

local function ensureFolder(): Instance?
	local existing = Workspace:FindFirstChild(FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	if existing == nil then
		local folder = Instance.new("Folder")
		folder.Name = FOLDER_NAME
		folder.Archivable = false
		folder.Parent = Workspace
		return folder
	end
	-- 같은 이름의 맵 오브젝트가 있으면 카메라를 부모로 씁니다. 로컬에서 만든 인스턴스는 복제되지 않습니다.
	return Workspace.CurrentCamera
end

local function ensureHighlight(): Highlight?
	if not isInitialized then
		return nil
	end
	local current = hoverHighlight
	if current ~= nil and current.Parent ~= nil then
		return current
	end
	local folder = ensureFolder()
	if folder == nil then
		return nil
	end

	local found: Highlight? = nil
	for _, child in folder:GetChildren() do
		if child:IsA("Highlight") and child.Name == LobbyCharacterPick.HighlightName then
			if found == nil then
				found = child
			else
				child:Destroy()
			end
		end
	end

	local highlight = found
	if highlight == nil then
		highlight = Instance.new("Highlight")
		highlight.Name = LobbyCharacterPick.HighlightName
		highlight.Archivable = false
		highlight.Parent = folder
	end
	applyHighlightStyle(highlight)
	hoverHighlight = highlight
	return highlight
end

local function bindAdornee(character: Model)
	unbindAdornee()
	adorneeConnection = character.AncestryChanged:Connect(function()
		if character.Parent == nil then
			hideHighlight()
		end
	end)
end

local function showHighlight(character: Model)
	if not isInitialized or character.Parent == nil then
		return
	end
	highlightToken += 1
	feedbackUntil = 0
	local highlight = ensureHighlight()
	if highlight == nil then
		return
	end
	if highlight.Adornee ~= character then
		bindAdornee(character)
		highlight.Adornee = character
	end
	highlight.Enabled = true
end

local function destroyStrayCharacterHighlights()
	local name = LobbyCharacterPick.HighlightName
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local stray = if character ~= nil then character:FindFirstChild(name) else nil
		if stray ~= nil then
			stray:Destroy()
		end
	end
end

-- 자신의 몸은 레이에서 빼지 않습니다. 몸을 통과해 뒤의 유저가 선택되지 않고, 자신을 맞히면 아래에서 버립니다.
local function userIdFromHit(instance: Instance): number?
	local chain: { LobbyCharacterPick.ChainNode } = {}
	local current: Instance? = instance
	while current ~= nil and current ~= Workspace do
		if current:IsA("Model") then
			local player = Players:GetPlayerFromCharacter(current)
			if player ~= nil then
				table.insert(chain, { UserId = player.UserId })
				break
			end
		end
		current = current.Parent
	end
	return LobbyCharacterPick.userIdFromChain(chain)
end

local function playerFromUserId(userId: number?): Player?
	local localPlayer = Players.LocalPlayer
	if userId == nil or localPlayer == nil or LobbyCharacterPick.classify(userId, localPlayer.UserId) ~= "Other" then
		return nil
	end
	local player = Players:GetPlayerByUserId(userId)
	if player == nil or player.Parent == nil then
		return nil
	end
	local character = player.Character
	if character == nil or character.Parent == nil then
		return nil
	end
	if LobbyPlayerDirectoryController.getView().ByUserId[userId] == nil then
		return nil
	end
	return player
end

type RayKind = "Miss" | "Self" | "World" | "Other"

type RayLook = {
	Kind: RayKind,
	Player: Player?,
	Distance: number,
}

local function inspectRay(ray: Ray): RayLook
	local localPlayer = Players.LocalPlayer
	if localPlayer == nil then
		return { Kind = "Miss", Player = nil, Distance = math.huge }
	end
	local hit = Workspace:Raycast(ray.Origin, ray.Direction * LobbyCharacterPick.RayDistance, rayParams)
	if hit == nil then
		return { Kind = "Miss", Player = nil, Distance = math.huge }
	end
	local userId = userIdFromHit(hit.Instance)
	local classified = LobbyCharacterPick.classify(userId, localPlayer.UserId)
	if classified == "Other" then
		local player = playerFromUserId(userId)
		if player ~= nil then
			return { Kind = "Other", Player = player, Distance = hit.Distance }
		end
	end
	if classified == "Self" then
		return { Kind = "Self", Player = nil, Distance = hit.Distance }
	end
	return { Kind = "World", Player = nil, Distance = hit.Distance }
end

-- 마우스는 GetMouseLocation 과 같은 뷰포트 좌표입니다. PC 호버와 클릭은 이 레이만 사용합니다.
local function pickPlayer(position: Vector2): Player?
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	local look = inspectRay(camera:ViewportPointToRay(position.X, position.Y))
	if look.Kind ~= "Other" then
		return nil
	end
	return look.Player
end

-- 터치 Position 은 화면 좌표라 ScreenPointToRay 가 맞습니다.
-- 프로젝트가 뷰포트 좌표로 다루는 기기에서는 그 레이가 빗나갈 때만 ViewportPointToRay 를 이어 봅니다.
local function pickTouch(position: Vector2, includeMouse: boolean): Player?
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	local primary = inspectRay(camera:ScreenPointToRay(position.X, position.Y))
	if primary.Kind == "Other" then
		return primary.Player
	end
	if primary.Kind == "Self" then
		return nil
	end

	local rays: { Ray } = { camera:ViewportPointToRay(position.X, position.Y) }
	if includeMouse then
		local mouse = UserInputService:GetMouseLocation()
		local inset = GuiService:GetGuiInset()
		local function near(dx: number, dy: number): boolean
			return dx * dx + dy * dy <= 32 * 32
		end
		-- 손을 뗀 순간의 마우스만 씁니다. 예전 커서 위치로 다른 유저를 고르지 않습니다.
		local sameSpace = near(mouse.X - position.X, mouse.Y - position.Y)
		local viewportSpace = near(mouse.X - (position.X - inset.X), mouse.Y - (position.Y - inset.Y))
		if sameSpace or viewportSpace then
			table.insert(rays, camera:ViewportPointToRay(mouse.X, mouse.Y))
		end
	end
	local best: Player? = nil
	local bestDistance = math.huge
	for _, ray in rays do
		local alternate = inspectRay(ray)
		local wins = LobbyCharacterPick.touchAlternateWins(primary.Kind, primary.Distance, alternate.Kind, alternate.Distance)
		if wins and alternate.Player ~= nil and alternate.Distance < bestDistance then
			best = alternate.Player
			bestDistance = alternate.Distance
		end
	end
	return best
end

local function imageSample(object: GuiObject): (boolean, number)
	if object:IsA("ImageLabel") then
		return object.Image ~= "", object.ImageTransparency
	end
	if object:IsA("ImageButton") then
		return object.Image ~= "", object.ImageTransparency
	end
	return false, 1
end

local function ancestorNames(object: Instance): { string }
	local names = {}
	local current: Instance? = object
	while current ~= nil do
		table.insert(names, current.Name)
		if current:IsA("ScreenGui") then
			break
		end
		current = current.Parent
	end
	return names
end

local function guiBlocksAt(position: Vector2): boolean
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChildOfClass("PlayerGui") else nil
	if playerGui == nil then
		return false
	end
	for _, object in playerGui:GetGuiObjectsAtPosition(position.X, position.Y) do
		-- 모바일 TouchControlFrame 은 화면 전체를 덮고 Active 입니다. 월드 탭까지 GUI 로 삼키지 않습니다.
		if LobbyCharacterPick.countsAsGameGui(ancestorNames(object)) then
			local hasImage, imageTransparency = imageSample(object)
			if
				LobbyCharacterPick.guiSampleBlocks({
					IsButton = object:IsA("GuiButton"),
					Active = object.Active,
					BackgroundTransparency = object.BackgroundTransparency,
					HasImage = hasImage,
					ImageTransparency = imageTransparency,
				})
			then
				return true
			end
		end
	end
	return false
end

local function insideViewport(position: Vector2): boolean
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return false
	end
	local size = camera.ViewportSize
	return LobbyCharacterPick.insideViewport(position.X, position.Y, size.X, size.Y)
end

local function interactionBlocked(): boolean
	if not isInitialized or not windowFocused then
		return true
	end
	if LoadingInputLock.isLocked() or GuiService.MenuIsOpen then
		return true
	end
	if UserInputService:GetFocusedTextBox() ~= nil then
		return true
	end
	return not LobbyPlayerListUIController.canOpenProfile()
end

local function mousePosition(): Vector2
	return UserInputService:GetMouseLocation()
end

local function touchPosition(input: InputObject): Vector2
	return Vector2.new(input.Position.X, input.Position.Y)
end

local function touchCount(): number
	local count = 0
	for _ in touches do
		count += 1
	end
	return count
end

local function touchIsTap(start: Vector2, finish: Vector2): boolean
	return LobbyCharacterPick.isTap(start.X, start.Y, finish.X, finish.Y, LobbyCharacterPick.TouchTapSlopPixels)
end

local function hideHighlightLater()
	feedbackUntil = os.clock() + LobbyCharacterPick.TouchFeedbackSeconds
	local seenGeneration = generation
	local token = highlightToken
	task.delay(LobbyCharacterPick.TouchFeedbackSeconds, function()
		if seenGeneration ~= generation or token ~= highlightToken or not isInitialized then
			return
		end
		feedbackUntil = 0
		if hoverEnabled() and press == nil then
			pollHover()
		else
			hideHighlight()
		end
	end)
end

pollHover = function()
	if not isInitialized or not hoverEnabled() or press ~= nil or os.clock() < feedbackUntil then
		return
	end
	if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) or interactionBlocked() then
		hideHighlight()
		return
	end
	local position = mousePosition()
	if not insideViewport(position) or guiBlocksAt(position) then
		hideHighlight()
		return
	end
	local player = pickPlayer(position)
	local character = if player ~= nil then player.Character else nil
	if character == nil or character.Parent == nil then
		hideHighlight()
		return
	end
	showHighlight(character)
end

local function onInputBegan(input: InputObject, gameProcessed: boolean)
	local kind = input.UserInputType
	local isTouch = kind == Enum.UserInputType.Touch
	local isMouse = kind == Enum.UserInputType.MouseButton1
	if not isTouch and not isMouse then
		return
	end
	if isTouch then
		touches[input] = true
		lastTouchClock = os.clock()
	end
	-- 모바일은 첫 손가락에 마우스 클릭을 덧붙입니다. 그 마우스가 탭을 드래그로 만들거나 삼키지 않게 합니다.
	local mouseEcho = isMouse
		and (
			UserInputService.PreferredInput == Enum.PreferredInput.Touch
			or os.clock() - lastTouchClock < DUPLICATE_POINTER_SECONDS
			or (press ~= nil and press.IsTouch)
		)
	if mouseEcho then
		return
	end
	if isMouse and UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
		return
	end

	local active = press
	if active ~= nil then
		local mouseThenTouch = isTouch
			and not active.IsTouch
			and (
				UserInputService.PreferredInput == Enum.PreferredInput.Touch
				or os.clock() - active.StartedAt < DUPLICATE_POINTER_SECONDS
			)
		if not mouseThenTouch then
			active.Dragged = true
			hideHighlight()
			return
		end
		press = nil
	end
	-- 터치의 gameProcessed 는 화면 전체를 덮는 이동 프레임이 켭니다. 실제 버튼은 guiBlocksAt 이 가립니다.
	if (not isTouch and gameProcessed) or interactionBlocked() then
		return
	end

	local position = if isTouch then touchPosition(input) else mousePosition()
	-- 터치 Position 은 상단 인셋만큼 뷰포트보다 클 수 있습니다. 화면 밖 검사로 탭을 버리지 않습니다.
	if guiBlocksAt(position) or (not isTouch and not insideViewport(position)) then
		return
	end
	local touchedPlayer = if isTouch then pickTouch(position, false) else nil
	press = {
		Input = input,
		Start = position,
		StartedAt = os.clock(),
		IsTouch = isTouch,
		Dragged = false,
		UserId = if touchedPlayer ~= nil then touchedPlayer.UserId else nil,
	}
	local character = if touchedPlayer ~= nil then touchedPlayer.Character else nil
	if character ~= nil then
		showHighlight(character)
	end
end

local function onInputChanged(input: InputObject, _gameProcessed: boolean)
	local active = press
	if active == nil or not active.IsTouch or input ~= active.Input or active.Dragged then
		return
	end
	local position = touchPosition(input)
	if touchIsTap(active.Start, position) then
		return
	end
	-- 손을 떼는 위치만 탭인지 봅니다. 중간 이동으로 탭을 취소하지 않고 외곽선만 걷습니다.
	hideHighlight()
end

local function onInputEnded(input: InputObject, gameProcessed: boolean)
	if input.UserInputType == Enum.UserInputType.Touch then
		touches[input] = nil
	end
	local active = press
	if active == nil or active.Input ~= input then
		return
	end
	press = nil

	local isTouch = active.IsTouch
	local position = if isTouch then touchPosition(input) else mousePosition()
	-- 터치는 손의 시작과 끝만 비교합니다. Dragged 는 두 번째 손가락입니다.
	local dragged = if isTouch
		then active.Dragged or not touchIsTap(active.Start, position) or touchCount() > 0
		else active.Dragged
	local cancelled = input.UserInputState == Enum.UserInputState.Cancel
	-- 마우스는 엔진이 GUI 에서 처리한 클릭을 버립니다. 터치는 이동 프레임이 항상 처리하므로 버튼 판정만 봅니다.
	local consumedByGui = guiBlocksAt(position) or (not isTouch and gameProcessed)
	local outside = (not isTouch) and not insideViewport(position)
	if cancelled or dragged or consumedByGui or interactionBlocked() or outside then
		if isTouch then
			hideHighlight()
		else
			pollHover()
		end
		return
	end

	local player = if isTouch then pickTouch(position, true) else pickPlayer(position)
	if player == nil and isTouch then
		player = playerFromUserId(active.UserId)
	end
	local character = if player ~= nil then player.Character else nil
	local opened = if player ~= nil then LobbyPlayerListUIController.openProfileFor(player.UserId) else false
	if isTouch then
		if opened and character ~= nil then
			showHighlight(character)
			hideHighlightLater()
		else
			hideHighlight()
		end
		return
	end
	pollHover()
end

local function onPlayerRemoving(player: Player)
	local highlight = hoverHighlight
	local adornee = if highlight ~= nil then highlight.Adornee else nil
	if adornee == nil then
		return
	end
	if player.Character == adornee then
		hideHighlight()
		return
	end
	if adornee:IsA("Model") and Players:GetPlayerFromCharacter(adornee) == player then
		hideHighlight()
	end
end

local function disconnectAll()
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	unbindAdornee()
end

local function destroyHighlightFolder()
	local highlight = hoverHighlight
	hoverHighlight = nil
	if highlight ~= nil then
		highlight:Destroy()
	end
	local folder = Workspace:FindFirstChild(FOLDER_NAME)
	if folder ~= nil and folder:IsA("Folder") then
		folder:Destroy()
	end
end

function LobbyCharacterHoverController.destroy()
	if not isInitialized then
		return
	end
	isInitialized = false
	generation += 1
	press = nil
	feedbackUntil = 0
	table.clear(touches)
	disconnectAll()
	destroyHighlightFolder()
end

function LobbyCharacterHoverController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	generation += 1
	hoverDebt = 0
	press = nil
	feedbackUntil = 0
	windowFocused = true
	table.clear(touches)
	destroyStrayCharacterHighlights()

	table.insert(connections, UserInputService.InputBegan:Connect(onInputBegan))
	table.insert(connections, UserInputService.InputChanged:Connect(onInputChanged))
	table.insert(connections, UserInputService.InputEnded:Connect(onInputEnded))
	table.insert(
		connections,
		UserInputService.WindowFocused:Connect(function()
			windowFocused = true
		end)
	)
	table.insert(
		connections,
		UserInputService.WindowFocusReleased:Connect(function()
			windowFocused = false
			press = nil
			table.clear(touches)
			hideHighlight()
		end)
	)
	table.insert(connections, Players.PlayerRemoving:Connect(onPlayerRemoving))
	table.insert(
		connections,
		UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
			if not hoverEnabled() and press == nil and os.clock() >= feedbackUntil then
				hideHighlight()
			end
		end)
	)
	table.insert(
		connections,
		RunService.Heartbeat:Connect(function(dt: number)
			hoverDebt += dt
			if hoverDebt < LobbyCharacterPick.PollIntervalSeconds then
				return
			end
			hoverDebt = 0
			pollHover()
		end)
	)
end

return LobbyCharacterHoverController
