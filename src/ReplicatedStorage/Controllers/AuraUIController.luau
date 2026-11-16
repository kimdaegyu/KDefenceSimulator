--!strict
--[[
	AuraUIController (Client)
	역할: Aura Frame UI 를 PlayerData 와 동기화합니다.
	      MainDeckScreenGui.Aura (Lobby), HudGui.Right.Aura (Game) 등 동일 구조 UI 를 공통 처리합니다.
	      로비 하단 오오라 버튼 우상단 배지는 공용 파워업이 가능할 때만 1 을 보여 줍니다.
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Util = Shared:WaitForChild("Util")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local DesignViewport = require(Shared:WaitForChild("Util"):WaitForChild("DesignViewport"))
local Enums = require(Shared:WaitForChild("Enums"))
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))
local AuraUIUtil = require(Util:WaitForChild("AuraUIUtil"))
local CombatHotkeys = require(Shared:WaitForChild("CombatHotkeys"))
local HotkeyBadge = require(Util:WaitForChild("HotkeyBadge"))
local InputMode = require(Util:WaitForChild("InputMode"))
local NoticeBadgeUtil = require(Util:WaitForChild("NoticeBadgeUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

type AuraBinding = {
	screenGuiName: string,
	contextName: string,
	markMainDeckReady: boolean,
	ancestorNames: { string }?,
}

type BoundAuraUI = {
	ContextName: string,
	ScreenName: string,
	Refs: AuraUIUtil.AuraUIRefs,
	Badge: NoticeBadgeUtil.BadgeRefs?,
	EffectLabel: TextLabel?,
	HotkeyBadge: TextLabel?,
	PressScale: UIScale?,
	PressToken: number,
}

local BINDINGS: { AuraBinding } = {
	{
		screenGuiName = "MainDeckScreenGui",
		contextName = "AuraUIController/MainDeckScreenGui",
		markMainDeckReady = true,
	},
	{
		screenGuiName = "HudGui",
		contextName = "AuraUIController/HudGui",
		markMainDeckReady = false,
		ancestorNames = { "Right" },
	},
}

local LOBBY_AURA_SCREEN = "MainDeckScreenGui"
-- 1920×1080 에서 오오라 효과 숫자. 그 이상에서는 해상도 비율만큼 커집니다.
local EFFECT_TEXT_AT_REFERENCE = 16

local AuraUIController = {}

local AURA_HOTKEY_POSITION = UDim2.new(1, -3, 0.76, -2)
local boundUIs: { BoundAuraUI } = {}
local isInitialized = false
local isPlayerDataBound = false
local lobbyBindStarted = false
local disconnectChanged: (() -> ())? = nil

-- 오오라 파워는 종류와 상관없이 Account.AuraPower 하나입니다.
-- 팝업에서 미리 고른 종류는 보지 않고, 서버가 확정한 파워와 조각만 봅니다.
local function auraNoticeCount(data: PlayerData): number
	if AuraPowerUtil.canPowerUp(data.Account.AuraPower, data.Items.AuraShard) then
		return 1
	end
	return 0
end

local function formatEffectAmount(value: number): string
	if value == math.floor(value) then
		return tostring(math.floor(value))
	end
	local text = string.format("%.2f", value)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	return text
end

local function isRaidMatch(): boolean
	local matchState = ReplicatedStorage:FindFirstChild("MatchState")
	if matchState == nil then
		return false
	end
	local areaId = matchState:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" then
		return false
	end
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Raid
end

-- 공격력·공격속도·피해 감소는 퍼센트, 체력 회복은 수치 그대로입니다.
-- 레이드에서는 전투에 더해지는 RaidBonus 까지 포함한 값을 보여 줍니다.
local function formatAuraEffect(auraType: Enums.AuraType, auraPower: number): string
	local amount = formatEffectAmount(AuraPowerUtil.getAppliedValue(auraPower, auraType, isRaidMatch()))
	if auraType == Enums.AuraType.HealthRegen then
		return amount
	end
	return `{amount}%`
end

local function currentViewport(): Vector2
	local camera = workspace.CurrentCamera
	if camera ~= nil and camera.ViewportSize.X > 0 and camera.ViewportSize.Y > 0 then
		return camera.ViewportSize
	end
	return DesignViewport.Size
end

local function effectTextSize(): number
	local viewport = currentViewport()
	local scale = DesignViewport.getScale(viewport)
	local highResolution = viewport.X >= DesignViewport.Size.X or viewport.Y >= DesignViewport.Size.Y
	local used = if highResolution then math.max(scale, 1) else scale
	return math.max(1, math.floor(EFFECT_TEXT_AT_REFERENCE * used + 0.5))
end

local function layoutEffectLabel(label: TextLabel)
	local textSize = effectTextSize()
	label.TextScaled = false
	label.TextSize = textSize
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 0, 2)
	label.Size = UDim2.new(1, -4, 0, textSize + 4)
end

local function ensureEffectLabel(button: ImageButton): TextLabel
	local existing = button:FindFirstChild("EffectValue")
	local label = if existing ~= nil and existing:IsA("TextLabel") then existing else nil
	if label == nil then
		local created = Instance.new("TextLabel")
		created.Name = "EffectValue"
		created.BackgroundTransparency = 1
		created.BorderSizePixel = 0
		created.Font = Enum.Font.GothamBold
		created.TextColor3 = ColorConstants.Common.White
		created.TextStrokeColor3 = ColorConstants.Common.Black
		created.TextStrokeTransparency = 0
		created.TextWrapped = false
		created.TextXAlignment = Enum.TextXAlignment.Center
		created.TextYAlignment = Enum.TextYAlignment.Center
		created.Text = ""
		created.ZIndex = 3
		created.Active = false
		created.Parent = button
		label = created
	end
	layoutEffectLabel(label)
	return label
end

local function applyPlayerData(data: PlayerData)
	for _, bound in boundUIs do
		if bound.Refs.Frame.Parent == nil then
			continue
		end
		local account = data.Account
		AuraUIUtil.apply(bound.Refs, account.AuraType, account.AuraPower, bound.ContextName)
		local effectLabel = bound.EffectLabel
		if effectLabel ~= nil and effectLabel.Parent ~= nil then
			effectLabel.Text = formatAuraEffect(account.AuraType, account.AuraPower)
		end
		local badge = bound.Badge
		if badge ~= nil and badge.Frame.Parent ~= nil then
			NoticeBadgeUtil.apply(badge, auraNoticeCount(data))
		end
		local hotkey = bound.HotkeyBadge
		if hotkey ~= nil and hotkey.Parent ~= nil then
			local label = CombatHotkeys.auraLabel(account.AuraType)
			hotkey.Text = if label ~= nil then label else ""
			HotkeyBadge.setShown(hotkey, label ~= nil and InputMode.isKeyboard())
		end
	end
end

local function disconnectPlayerData()
	if disconnectChanged ~= nil then
		disconnectChanged()
		disconnectChanged = nil
	end
	isPlayerDataBound = false
end

local function hudBound(): BoundAuraUI?
	for _, bound in boundUIs do
		if bound.ScreenName == "HudGui" and bound.Refs.Button.Parent ~= nil then
			return bound
		end
	end
	return nil
end

local function removeBound(bound: BoundAuraUI)
	bound.PressToken += 1
	local index = table.find(boundUIs, bound)
	if index ~= nil then
		table.remove(boundUIs, index)
	end
	if bound.ScreenName == LOBBY_AURA_SCREEN then
		lobbyBindStarted = false
	end
	if #boundUIs == 0 then
		disconnectPlayerData()
	end
end

local function bindAuraUI(playerGui: PlayerGui, binding: AuraBinding): boolean
	local screenGui = playerGui:FindFirstChild(binding.screenGuiName)
	if screenGui == nil then
		screenGui = playerGui:WaitForChild(binding.screenGuiName, 30)
	end
	if screenGui == nil then
		return false
	end

	local refs = AuraUIUtil.resolve(screenGui, binding.contextName, binding.ancestorNames)
	if refs == nil then
		return false
	end

	local badge: NoticeBadgeUtil.BadgeRefs? = nil
	if binding.screenGuiName == LOBBY_AURA_SCREEN then
		badge = NoticeBadgeUtil.create(refs.Button)
	end

	local effectLabel: TextLabel? = nil
	local hotkeyBadge: TextLabel? = nil
	local pressScale: UIScale? = nil
	if binding.screenGuiName == "HudGui" then
		effectLabel = ensureEffectLabel(refs.Button)
		hotkeyBadge = HotkeyBadge.ensure(refs.Button, "", AURA_HOTKEY_POSITION)
		local existingScale = refs.Button:FindFirstChild("PressScale")
		if existingScale ~= nil and existingScale:IsA("UIScale") then
			pressScale = existingScale
		else
			local createdScale = Instance.new("UIScale")
			createdScale.Name = "PressScale"
			createdScale.Parent = refs.Button
			pressScale = createdScale
		end
	end
	local bound: BoundAuraUI = {
		ContextName = binding.contextName,
		ScreenName = binding.screenGuiName,
		Refs = refs,
		Badge = badge,
		EffectLabel = effectLabel,
		HotkeyBadge = hotkeyBadge,
		PressScale = pressScale,
		PressToken = 0,
	}
	table.insert(boundUIs, bound)

	local screen = refs.Button:FindFirstAncestorOfClass("ScreenGui")
	if screen ~= nil then
		screen.Destroying:Connect(function()
			removeBound(bound)
		end)
	end

	if binding.markMainDeckReady then
		GuiController.markMainDeckSectionReady("AuraUI")
		refs.Button.Activated:Connect(function()
			GuiController.showAura()
		end)
	end

	local loaded = PlayerDataController.get()
	if loaded ~= nil then
		applyPlayerData(loaded)
	end

	return true
end

local function ensurePlayerDataBinding()
	if isPlayerDataBound or #boundUIs == 0 then
		return
	end

	isPlayerDataBound = true
	disconnectChanged = PlayerDataController.onChanged(function(data)
		applyPlayerData(data)
	end)

	if PlayerDataController.get() == nil then
		task.spawn(function()
			local data = PlayerDataController.waitFor()
			if data == nil then
				warn("[AuraUIController] PlayerData 로드를 기다리지 못했습니다.")
			end
		end)
	end
end

local function layoutEffectLabels()
	for _, bound in boundUIs do
		local effectLabel = bound.EffectLabel
		if effectLabel ~= nil and effectLabel.Parent ~= nil then
			layoutEffectLabel(effectLabel)
		end
	end
end

function AuraUIController.playPress()
	local bound = hudBound()
	local scale = if bound ~= nil then bound.PressScale else nil
	if bound == nil or scale == nil or not bound.Refs.Button.Visible then
		return
	end

	bound.PressToken += 1
	local token = bound.PressToken
	local half = 0.05
	local shrink = TweenService:Create(scale, TweenInfo.new(half, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Scale = 0.92,
	})
	shrink.Completed:Connect(function(playbackState: Enum.PlaybackState)
		if bound.PressToken ~= token or playbackState ~= Enum.PlaybackState.Completed or scale.Parent == nil then
			return
		end
		local restore = TweenService:Create(
			scale,
			TweenInfo.new(half, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Scale = 1 }
		)
		restore.Completed:Connect(function()
			if bound.PressToken ~= token or scale.Parent == nil then
				return
			end
			scale.Scale = 1
		end)
		restore:Play()
	end)
	shrink:Play()
end

function AuraUIController.emphasizeHotkeyBadge()
	local bound = hudBound()
	local badge = if bound ~= nil then bound.HotkeyBadge else nil
	if badge ~= nil then
		HotkeyBadge.emphasize(badge)
	end
end

local function refreshHotkeyVisibility()
	local show = InputMode.isKeyboard()
	for _, bound in boundUIs do
		local badge = bound.HotkeyBadge
		if badge ~= nil and badge.Parent ~= nil then
			local label = badge.Text
			HotkeyBadge.setShown(badge, show and label ~= "")
		end
	end
end

function AuraUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true
	InputMode.onChanged(function()
		refreshHotkeyVisibility()
	end)

	local boundMatchState: Instance? = nil
	local function refreshAppliedEffect()
		local data = PlayerDataController.get()
		if data ~= nil then
			applyPlayerData(data)
		end
	end
	local function bindMatchState(matchState: Instance)
		if boundMatchState == matchState or not matchState:IsA("Folder") then
			return
		end
		boundMatchState = matchState
		matchState:GetAttributeChangedSignal("AreaId"):Connect(refreshAppliedEffect)
		refreshAppliedEffect()
	end
	local matchState = ReplicatedStorage:FindFirstChild("MatchState")
	if matchState ~= nil then
		bindMatchState(matchState)
	end
	ReplicatedStorage.ChildAdded:Connect(function(child)
		if child.Name == "MatchState" then
			bindMatchState(child)
		end
	end)

	local cameraConnection: RBXScriptConnection? = nil
	local function bindCamera(camera: Camera)
		if cameraConnection ~= nil then
			cameraConnection:Disconnect()
		end
		cameraConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutEffectLabels)
		layoutEffectLabels()
	end
	local camera = workspace.CurrentCamera
	if camera ~= nil then
		bindCamera(camera)
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local nextCamera = workspace.CurrentCamera
		if nextCamera ~= nil then
			bindCamera(nextCamera)
		end
	end)

	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		local playerGui = player:WaitForChild("PlayerGui")
		if not playerGui:IsA("PlayerGui") then
			return
		end

		local function bindListed(binding: AuraBinding)
			if binding.screenGuiName == LOBBY_AURA_SCREEN then
				if lobbyBindStarted then
					return
				end
				for _, bound in boundUIs do
					if bound.ScreenName == LOBBY_AURA_SCREEN and bound.Refs.Frame.Parent ~= nil then
						return
					end
				end
				lobbyBindStarted = true
			end

			local boundOk = bindAuraUI(playerGui, binding)
			if binding.screenGuiName == LOBBY_AURA_SCREEN and not boundOk then
				lobbyBindStarted = false
			end
			if boundOk then
				ensurePlayerDataBinding()
			end
		end

		for _, binding in BINDINGS do
			task.spawn(function()
				bindListed(binding)
			end)
		end

		playerGui.ChildAdded:Connect(function(child)
			if child.Name ~= LOBBY_AURA_SCREEN then
				return
			end
			for _, binding in BINDINGS do
				if binding.screenGuiName == LOBBY_AURA_SCREEN then
					bindListed(binding)
					return
				end
			end
		end)
	end)
end

return AuraUIController
