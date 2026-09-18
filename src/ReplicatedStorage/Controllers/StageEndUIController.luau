--!strict
--[[
	StageEndUIController (Client)
	역할: StarterGui StageEndGui 를 매치 결과에 맞게 구성하고 표시합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Constants = require(Shared:WaitForChild("Constants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local AreaReward = require(Shared:WaitForChild("AreaReward"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local ItemIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("ItemIconUtil"))

local SCREEN_GUI_NAME = "StageEndGui"
local MAIN_PANEL_NAME = "MainPanel"
local UI_FOLDER_NAME = "ui"
local REWARD_TEMPLATE_NAME = "RewardTemplate"
local MATCH_STATE_NAME = "MatchState"
local STAGE_CLEAR_REWARD_ATTRIBUTE = "StageClearDailyRewardId"
local STAGE_CLEAR_AREA_REWARD_ATTRIBUTE = "StageClearAreaRewardIds"
local STAGE_CLEAR_GOLD_ATTRIBUTE = "StageClearRewardGold"
local STAGE_CLEAR_ORB_CONSUMED_ATTRIBUTE = "StageClearOrbConsumed"
local MATCH_EARNED_STARS_ATTRIBUTE = "MatchEarnedStars"
local STAR_COUNT = AreaStageStars.StarCount
local ITEM_ID_STAR_EARNED = 10011
local ITEM_ID_STAR_UNEARNED = 10012

local TELEPORT_REMOTE_FOLDER_NAME = "AreaTeleportRemotes"
local TELEPORT_REQUEST_REMOTE_NAME = "RequestTeleport"
local LOBBY_TELEPORT_REMOTE_FOLDER_NAME = "LobbyTeleportRemotes"
local LOBBY_TELEPORT_REQUEST_REMOTE_NAME = "RequestReturnToLobby"

local VICTORY_TITLE_COLOR = ColorConstants.HealthBar.FillBlue
local DEFEAT_TITLE_COLOR = ColorConstants.HealthBar.FillRed

type StageEndUIRefs = {
	ScreenGui: ScreenGui,
	TitleLabel: TextLabel,
	ClearRewardFrame: Frame,
	RewardFrame: Frame,
	ButtonFrame: Frame,
	ButtonTemplate: TextButton,
	StarFrame: Frame?,
	StarIcons: { ImageLabel },
	DefaultClearRewardBackgroundTransparency: number,
	DefaultClearRewardStrokeTransparency: number?,
}

local StageEndUIController = {}

local uiRefs: StageEndUIRefs? = nil
local isInitialized = false
local buttonConnections: { RBXScriptConnection } = {}
local rewardCells: { Frame } = {}
local isTeleportingToGame = false
local isReturningToLobby = false
local gameTeleportRemote: RemoteEvent? = nil
local lobbyTeleportRemote: RemoteEvent? = nil

local function disconnectButtonConnections()
	for _, connection in buttonConnections do
		connection:Disconnect()
	end
	table.clear(buttonConnections)
end

local function asTextLabel(instance: Instance?, contextName: string): TextLabel?
	if instance == nil or not instance:IsA("TextLabel") then
		warn(`[StageEndUIController] {contextName} TextLabel 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function asTextButton(instance: Instance?, contextName: string): TextButton?
	if instance == nil or not instance:IsA("TextButton") then
		warn(`[StageEndUIController] {contextName} TextButton 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function asFrame(instance: Instance?, contextName: string): Frame?
	if instance == nil or not instance:IsA("Frame") then
		warn(`[StageEndUIController] {contextName} Frame 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function applyItemIcon(icon: ImageLabel, itemId: number, contextName: string)
	local applied = ItemIconUtil.apply(icon, itemId)
	if not applied then
		warn(`[StageEndUIController] {contextName} 아이템 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	icon.ImageTransparency = if applied then 0 else 1
end

local function resolveStarIcons(starFrame: Frame): { ImageLabel }?
	local stars: { ImageLabel } = {}
	for starIndex = 1, STAR_COUNT do
		local star = starFrame:FindFirstChild(`Star{starIndex}`)
		if star == nil or not star:IsA("ImageLabel") then
			warn(`[StageEndUIController] StarFrame.Star{starIndex} ImageLabel 을 찾지 못했습니다.`)
			return nil
		end

		table.insert(stars, star)
	end

	return stars
end

local function parseEarnedStarsAttribute(value: unknown): { [number]: boolean }
	local earned: { [number]: boolean } = {}
	if typeof(value) ~= "string" or value == "" then
		return earned
	end

	for token in string.gmatch(value, "[^,]+") do
		local starIndex = tonumber(token)
		if starIndex ~= nil and starIndex >= 1 and starIndex <= STAR_COUNT then
			earned[math.floor(starIndex)] = true
		end
	end

	return earned
end

local function resolveRewardTemplate(template: Frame): boolean
	local count = template:FindFirstChild("Count")
	local icon = template:FindFirstChild("Icon")
	if count == nil or not count:IsA("TextLabel") then
		warn("[StageEndUIController] RewardTemplate.Count TextLabel 을 찾지 못했습니다.")
		return false
	end
	if icon == nil or not icon:IsA("ImageLabel") then
		warn("[StageEndUIController] RewardTemplate.Icon ImageLabel 을 찾지 못했습니다.")
		return false
	end

	return true
end

local function waitForRewardTemplate(): Frame?
	local uiFolder = Shared:WaitForChild(UI_FOLDER_NAME, 30)
	if uiFolder == nil then
		warn(`[StageEndUIController] Shared.{UI_FOLDER_NAME} 를 찾지 못했습니다.`)
		return nil
	end

	local template = uiFolder:WaitForChild(REWARD_TEMPLATE_NAME, 30)
	if template == nil or not template:IsA("Frame") then
		warn(`[StageEndUIController] Shared.{UI_FOLDER_NAME}.{REWARD_TEMPLATE_NAME} Frame 을 찾지 못했습니다.`)
		return nil
	end

	if not resolveRewardTemplate(template) then
		return nil
	end

	template.Visible = false
	return template
end

local rewardTemplate: Frame? = nil

local function resolveStageEndUI(root: Instance): StageEndUIRefs?
	if not root:IsA("ScreenGui") then
		warn("[StageEndUIController] StageEndGui ScreenGui 형식이 올바르지 않습니다.")
		return nil
	end

	local mainPanel = asFrame(root:FindFirstChild(MAIN_PANEL_NAME), MAIN_PANEL_NAME)
	if mainPanel == nil then
		return nil
	end

	local titleLabel = asTextLabel(mainPanel:FindFirstChild("TitleLabel"), "TitleLabel")
	local clearRewardFrame = asFrame(mainPanel:FindFirstChild("ClearRewardFrame"), "ClearRewardFrame")
	local buttonFrame = asFrame(mainPanel:FindFirstChild("ButtonFrame"), "ButtonFrame")
	if titleLabel == nil or clearRewardFrame == nil or buttonFrame == nil then
		return nil
	end

	local rewardFrame = asFrame(clearRewardFrame:FindFirstChild("RewardFrame"), "ClearRewardFrame.RewardFrame")
	local buttonTemplate = asTextButton(buttonFrame:FindFirstChild("ButtonTemplate"), "ButtonTemplate")
	if rewardFrame == nil or buttonTemplate == nil then
		return nil
	end

	local clearRewardStroke = clearRewardFrame:FindFirstChildOfClass("UIStroke")

	local starFrame = asFrame(mainPanel:FindFirstChild("StarFrame"), "StarFrame")
	local starIcons: { ImageLabel } = {}
	if starFrame ~= nil then
		local resolvedStars = resolveStarIcons(starFrame)
		if resolvedStars == nil then
			starFrame = nil
		else
			starIcons = resolvedStars
		end
	end

	return {
		ScreenGui = root,
		TitleLabel = titleLabel,
		ClearRewardFrame = clearRewardFrame,
		RewardFrame = rewardFrame,
		ButtonFrame = buttonFrame,
		ButtonTemplate = buttonTemplate,
		StarFrame = starFrame,
		StarIcons = starIcons,
		DefaultClearRewardBackgroundTransparency = clearRewardFrame.BackgroundTransparency,
		DefaultClearRewardStrokeTransparency = if clearRewardStroke ~= nil then clearRewardStroke.Transparency else nil,
	}
end

local function waitForStageEndUI(): StageEndUIRefs?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if screenGui == nil then
		warn("[StageEndUIController] StageEndGui 를 찾지 못했습니다.")
		return nil
	end

	return resolveStageEndUI(screenGui)
end

local function getMatchState(): Folder?
	local existing = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	return nil
end

local function readMatchAreaStage(): (number?, number?)
	local matchState = getMatchState()
	if matchState == nil then
		return nil, nil
	end

	local areaId = matchState:GetAttribute("AreaId")
	local stage = matchState:GetAttribute("Stage")
	if typeof(areaId) ~= "number" or areaId <= 0 then
		return nil, nil
	end
	if typeof(stage) ~= "number" or stage <= 0 then
		return areaId, 1
	end

	return areaId, stage
end

local function clearRewardDisplay()
	for _, cell in rewardCells do
		cell:Destroy()
	end
	table.clear(rewardCells)
end

local function populateGoldReward(amount: number, layoutOrder: number)
	local refs = uiRefs
	local template = rewardTemplate
	if refs == nil or template == nil then
		return
	end

	local frame = template:Clone()
	frame.Name = "StageClearReward_Gold"
	frame.Visible = true
	frame.LayoutOrder = layoutOrder
	frame.Parent = refs.RewardFrame

	local count = frame:FindFirstChild("Count")
	local icon = frame:FindFirstChild("Icon")
	if count == nil or not count:IsA("TextLabel") or icon == nil or not icon:IsA("ImageLabel") then
		frame:Destroy()
		return
	end

	count.Visible = true
	count.Text = `x{amount}`
	applyItemIcon(icon, Constants.ItemId.Gold, "StageClearGold")
	table.insert(rewardCells, frame)
end

local function populateOrbConsumed(layoutOrder: number)
	local refs = uiRefs
	local template = rewardTemplate
	if refs == nil or template == nil then
		return
	end

	local frame = template:Clone()
	frame.Name = "StageClearReward_Orb"
	frame.Visible = true
	frame.LayoutOrder = layoutOrder
	frame.Parent = refs.RewardFrame

	local count = frame:FindFirstChild("Count")
	local icon = frame:FindFirstChild("Icon")
	if count == nil or not count:IsA("TextLabel") or icon == nil or not icon:IsA("ImageLabel") then
		frame:Destroy()
		return
	end

	count.Visible = true
	count.Text = "-1"
	applyItemIcon(icon, Constants.ItemId.Orb, "StageClearOrb")
	table.insert(rewardCells, frame)
end

local function populateClearReward(rewardId: number, layoutOrder: number)
	local refs = uiRefs
	local template = rewardTemplate
	if refs == nil or template == nil then
		return
	end

	local frame = template:Clone()
	frame.Name = `StageClearReward_{rewardId}`
	frame.Visible = true
	frame.LayoutOrder = layoutOrder
	frame.Parent = refs.RewardFrame

	local count = frame:FindFirstChild("Count")
	local icon = frame:FindFirstChild("Icon")
	if count == nil or not count:IsA("TextLabel") or icon == nil or not icon:IsA("ImageLabel") then
		frame:Destroy()
		return
	end

	local stroke = frame:FindFirstChildOfClass("UIStroke")
	DailyReward.applySlot(icon, count, rewardId, false, stroke, if stroke ~= nil then stroke.Color else nil)
	table.insert(rewardCells, frame)
end

local function applyClearRewardFrame(isVictory: boolean, player: Player)
	local refs = uiRefs
	if refs == nil then
		return
	end

	local clearRewardFrame = refs.ClearRewardFrame
	local stroke = clearRewardFrame:FindFirstChildOfClass("UIStroke")
	clearRewardDisplay()

	if not isVictory then
		clearRewardFrame.BackgroundTransparency = 1
		if stroke ~= nil then
			stroke.Transparency = 1
		end
		return
	end

	clearRewardFrame.BackgroundTransparency = refs.DefaultClearRewardBackgroundTransparency
	if stroke ~= nil then
		stroke.Transparency = refs.DefaultClearRewardStrokeTransparency or stroke.Transparency
	end

	local rewardIdValue = player:GetAttribute(STAGE_CLEAR_REWARD_ATTRIBUTE)
	local layoutOrder = 1
	local goldAmount = player:GetAttribute(STAGE_CLEAR_GOLD_ATTRIBUTE)
	if typeof(goldAmount) == "number" and goldAmount > 0 then
		populateGoldReward(math.floor(goldAmount), layoutOrder)
		layoutOrder += 1
	end

	local orbConsumed = player:GetAttribute(STAGE_CLEAR_ORB_CONSUMED_ATTRIBUTE)
	if typeof(orbConsumed) == "number" and orbConsumed > 0 then
		populateOrbConsumed(layoutOrder)
		layoutOrder += 1
	end

	if typeof(rewardIdValue) == "number" and rewardIdValue > 0 then
		populateClearReward(math.floor(rewardIdValue), layoutOrder)
		layoutOrder += 1
	end

	for _, rewardId in AreaReward.parseGrantedRewardIdsAttribute(
		player:GetAttribute(STAGE_CLEAR_AREA_REWARD_ATTRIBUTE)
	) do
		populateClearReward(rewardId, layoutOrder)
		layoutOrder += 1
	end
end

local function applyStarFrame(isVictory: boolean, player: Player)
	local refs = uiRefs
	if refs == nil then
		return
	end

	local starFrame = refs.StarFrame
	if starFrame == nil then
		return
	end

	if not isVictory then
		starFrame.Visible = false
		return
	end

	starFrame.Visible = true

	local earnedThisMatch = parseEarnedStarsAttribute(player:GetAttribute(MATCH_EARNED_STARS_ATTRIBUTE))
	for starIndex, icon in refs.StarIcons do
		local earned = earnedThisMatch[starIndex] == true
		applyItemIcon(
			icon,
			if earned then ITEM_ID_STAR_EARNED else ITEM_ID_STAR_UNEARNED,
			`Star{starIndex}`
		)
	end
end

local function clearResultButtons(refs: StageEndUIRefs)
	disconnectButtonConnections()

	for _, child in refs.ButtonFrame:GetChildren() do
		if child:IsA("TextButton") and child ~= refs.ButtonTemplate and string.sub(child.Name, 1, 7) == "Result_" then
			child:Destroy()
		end
	end
end

local function applyButtonText(button: TextButton, text: string)
	button.AutoLocalize = false
	button.Text = text
	button.TextTransparency = 0

	local namedLabel = button:FindFirstChild("Label") or button:FindFirstChild("Text")
	if namedLabel ~= nil and namedLabel:IsA("TextLabel") then
		namedLabel.AutoLocalize = false
		namedLabel.Text = text
		namedLabel.TextTransparency = 0
		return
	end

	for _, descendant in button:GetDescendants() do
		if descendant:IsA("TextLabel") then
			descendant.AutoLocalize = false
			descendant.Text = text
			descendant.TextTransparency = 0
		end
	end
end

local function createResultButton(
	refs: StageEndUIRefs,
	nameSuffix: string,
	text: string,
	backgroundColor: Color3,
	layoutOrder: number,
	onActivated: () -> ()
)
	local button = refs.ButtonTemplate:Clone()
	button.Name = `Result_{nameSuffix}`
	button.Visible = true
	button.LayoutOrder = layoutOrder
	applyButtonText(button, text)
	button.BackgroundColor3 = backgroundColor
	button.AutoButtonColor = true
	button.Active = true
	button.TextTransparency = 0
	button.Parent = refs.ButtonFrame

	table.insert(buttonConnections, button.Activated:Connect(onActivated))
end

local function teleportToGame(areaId: number, stage: number)
	if isTeleportingToGame then
		return
	end

	local requestRemote = gameTeleportRemote
	if requestRemote == nil then
		warn("[StageEndUIController] 인게임 Place 이동 RemoteEvent 를 찾지 못했습니다.")
		return
	end

	isTeleportingToGame = true
	requestRemote:FireServer(areaId, stage)
end

local function teleportToLobby()
	if isReturningToLobby then
		return
	end

	local requestRemote = lobbyTeleportRemote
	if requestRemote == nil then
		warn("[StageEndUIController] Lobby Place 이동 RemoteEvent 를 찾지 못했습니다.")
		return
	end

	isReturningToLobby = true
	requestRemote:FireServer()
end

local function populateButtons(isVictory: boolean, player: Player)
	local refs = uiRefs
	if refs == nil then
		return
	end

	clearResultButtons(refs)
	refs.ButtonTemplate.Visible = false

	Localization.preloadAsync(player)

	local areaId, stage = readMatchAreaStage()
	if areaId == nil or stage == nil then
		warn("[StageEndUIController] MatchState AreaId / Stage 를 읽지 못했습니다.")
		return
	end

	local playAgainText = Localization.getTextAsync(LocalizationKeys.UI.Result.PlayAgain, player)
	local confirmText = Localization.getTextAsync(LocalizationKeys.UI.Result.Confirm, player)
	local layoutOrder = 1

	createResultButton(refs, "PlayAgain", playAgainText, ColorConstants.Button.Play, layoutOrder, function()
		teleportToGame(areaId, stage)
	end)
	layoutOrder += 1

	if isVictory then
		local playerData = PlayerDataController.get()
		local nextAreaId, nextStage = AreaProgress.getNextPlayableAreaStage(playerData, areaId, stage, true)
		if nextAreaId ~= nil and nextStage ~= nil then
			local playNextText = Localization.getTextAsync(LocalizationKeys.UI.Result.PlayNext, player)
			createResultButton(refs, "PlayNext", playNextText, ColorConstants.Button.Play, layoutOrder, function()
				teleportToGame(nextAreaId, nextStage)
			end)
			layoutOrder += 1
		end
	end

	createResultButton(refs, "Confirm", confirmText, ColorConstants.Button.Confirm, layoutOrder, teleportToLobby)
end

function StageEndUIController.hide()
	local refs = uiRefs
	if refs == nil then
		return
	end

	clearResultButtons(refs)
	clearRewardDisplay()
	refs.ScreenGui.Enabled = false
end

function StageEndUIController.show(isVictory: boolean, player: Player)
	local refs: StageEndUIRefs
	if uiRefs ~= nil then
		refs = uiRefs
	else
		local loadedRefs = waitForStageEndUI()
		if loadedRefs == nil then
			return
		end
		uiRefs = loadedRefs
		loadedRefs.ButtonTemplate.Visible = false
		if loadedRefs.ButtonTemplate.Parent == loadedRefs.ButtonFrame then
			loadedRefs.ButtonTemplate.Parent = loadedRefs.ScreenGui
		end
		refs = loadedRefs
	end

	refs.TitleLabel.Text = if isVictory
		then Localization.getTextAsync(LocalizationKeys.UI.Result.StageClear, player)
		else Localization.getTextAsync(LocalizationKeys.UI.Result.Defeated, player)
	refs.TitleLabel.TextColor3 = if isVictory then VICTORY_TITLE_COLOR else DEFEAT_TITLE_COLOR

	applyClearRewardFrame(isVictory, player)
	applyStarFrame(isVictory, player)
	populateButtons(isVictory, player)
	refs.ScreenGui.Enabled = true
end

function StageEndUIController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	task.spawn(function()
		local remotesFolder = ReplicatedStorage:WaitForChild(TELEPORT_REMOTE_FOLDER_NAME, 30)
		if remotesFolder ~= nil then
			local requestRemote = remotesFolder:WaitForChild(TELEPORT_REQUEST_REMOTE_NAME, 30)
			if requestRemote ~= nil and requestRemote:IsA("RemoteEvent") then
				gameTeleportRemote = requestRemote
				requestRemote.OnClientEvent:Connect(function(err: unknown)
					isTeleportingToGame = false
					warn(`[StageEndUIController] 인게임 Place 이동에 실패했습니다: {err}`)
				end)
			else
				warn(`[StageEndUIController] {TELEPORT_REQUEST_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
			end
		else
			warn(`[StageEndUIController] {TELEPORT_REMOTE_FOLDER_NAME} 을 찾지 못했습니다.`)
		end
	end)

	task.spawn(function()
		local remotesFolder = ReplicatedStorage:WaitForChild(LOBBY_TELEPORT_REMOTE_FOLDER_NAME, 30)
		if remotesFolder ~= nil then
			local requestRemote = remotesFolder:WaitForChild(LOBBY_TELEPORT_REQUEST_REMOTE_NAME, 30)
			if requestRemote ~= nil and requestRemote:IsA("RemoteEvent") then
				lobbyTeleportRemote = requestRemote
				requestRemote.OnClientEvent:Connect(function(err: unknown)
					isReturningToLobby = false
					warn(`[StageEndUIController] Lobby Place 이동에 실패했습니다: {err}`)
				end)
			else
				warn(`[StageEndUIController] {LOBBY_TELEPORT_REQUEST_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
			end
		else
			warn(`[StageEndUIController] {LOBBY_TELEPORT_REMOTE_FOLDER_NAME} 을 찾지 못했습니다.`)
		end
	end)

	task.spawn(function()
		rewardTemplate = waitForRewardTemplate()
		local refs = waitForStageEndUI()
		if refs == nil then
			return
		end

		uiRefs = refs
		refs.ButtonTemplate.Visible = false
		if refs.ButtonTemplate.Parent == refs.ButtonFrame then
			refs.ButtonTemplate.Parent = refs.ScreenGui
		end
		refs.ScreenGui.Enabled = false
	end)
end

return StageEndUIController
