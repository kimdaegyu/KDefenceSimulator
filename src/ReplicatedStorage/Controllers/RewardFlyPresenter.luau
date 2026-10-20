--!strict
--[[
	RewardFlyPresenter (Client)
	역할: 확정된 골드·구슬·패스 XP 아이콘을 HUD 까지 옮기는 연출입니다.
	      실제 지급과 F6 테스트가 같은 경로를 씁니다. 수량은 바꾸지 않습니다.
]]

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Util = Shared:WaitForChild("Util")

local Constants = require(Shared:WaitForChild("Constants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local LeftMenuUIController = require(Controllers:WaitForChild("LeftMenuUIController"))
local LobbyHudController = require(Controllers:WaitForChild("LobbyHudController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))

local ITEM_ID_PASS_XP = 10069
local ICON_SIZE = 28
local FLIGHT_SECONDS = 0.62
local STAGGER = 0.08
local ICON_STAGGER = 0.035

export type Request = {
	Gold: number,
	Orb: number,
	PassXp: number,
	GoldStart: number?,
	GoldEnd: number?,
	OrbStart: number?,
	OrbEnd: number?,
	GoldBaseline: number?,
	OrbBaseline: number?,
	Test: boolean,
	StillGold: (() -> boolean)?,
	StillOrb: (() -> boolean)?,
	OnDone: (completed: boolean) -> (),
}

local RewardFlyPresenter = {}

local function centerOf(gui: GuiObject): Vector2?
	if gui.Parent == nil or gui.AbsoluteSize.X < 1 or gui.AbsoluteSize.Y < 1 then
		return nil
	end
	return gui.AbsolutePosition + gui.AbsoluteSize / 2
end

local function bezier(a: Vector2, b: Vector2, c: Vector2, t: number): Vector2
	local u = 1 - t
	return a * (u * u) + b * (2 * u * t) + c * (t * t)
end

local function rewardIconCount(amount: number, perIcon: number, maxCount: number, reduced: boolean, testMax: boolean): number
	if amount <= 0 then
		return 0
	end
	if reduced then
		return 1
	end
	if testMax then
		return maxCount
	end
	return math.clamp(math.floor(amount / perIcon), 1, maxCount)
end

local function makeIcon(parent: Instance, itemId: number, zIndex: number): ImageLabel
	local icon = Instance.new("ImageLabel")
	icon.Name = "RewardFlyIcon"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Size = UDim2.fromOffset(ICON_SIZE, ICON_SIZE)
	icon.Active = false
	icon.Interactable = false
	icon.ZIndex = zIndex
	ItemIconUtil.apply(icon, itemId)
	icon.Parent = parent
	return icon
end

local function pulseAt(layer: Instance, itemId: number, point: Vector2, place: (GuiObject, Vector2) -> ())
	local icon = makeIcon(layer, itemId, 6)
	place(icon, point)
	local scale = Instance.new("UIScale")
	scale.Scale = 1
	scale.Parent = icon
	local up = TweenService:Create(scale, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Scale = 1.22,
	})
	local down = TweenService:Create(scale, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Scale = 1,
	})
	up.Completed:Connect(function()
		if icon.Parent ~= nil then
			down:Play()
		end
	end)
	down.Completed:Connect(function()
		icon:Destroy()
	end)
	up:Play()
end

local function gainLabel(
	layer: Instance,
	point: Vector2,
	text: string,
	keepStroke: boolean,
	place: (GuiObject, Vector2) -> (),
	below: boolean?
): TextLabel
	local label = TextLabelUtil.create()
	label.Name = "RewardFlyGain"
	label.BackgroundTransparency = 1
	if below == true then
		label.AnchorPoint = Vector2.new(0.5, 0)
		place(label, point)
	else
		label.AnchorPoint = Vector2.new(0.5, 1)
		place(label, point - Vector2.new(0, 18))
	end
	label.Size = UDim2.fromOffset(160, 22)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 16
	label.Text = text
	label.TextColor3 = Color3.fromRGB(245, 247, 251)
	label.TextStrokeColor3 = Color3.fromRGB(20, 16, 32)
	label.TextStrokeTransparency = if keepStroke then 0.35 else 1
	label.Active = false
	label.Interactable = false
	label.ZIndex = 7
	label.Parent = layer
	return label
end

function RewardFlyPresenter.play(request: Request): () -> ()
	local cancelled = false
	local goldIcon = LeftMenuUIController.getGoldIcon()
	local hud = if goldIcon ~= nil then goldIcon:FindFirstAncestorOfClass("ScreenGui") else nil
	local screen = Instance.new("Frame")
	screen.Name = "RewardFlyLayer"
	screen.BackgroundTransparency = 1
	screen.BorderSizePixel = 0
	screen.Size = UDim2.fromScale(1, 1)
	screen.Position = UDim2.fromScale(0, 0)
	screen.AnchorPoint = Vector2.zero
	screen.ZIndex = 20
	screen.Active = false
	screen.Interactable = false
	screen.ClipsDescendants = false
	if hud ~= nil then
		screen.Parent = hud
	end

	local reduced = false
	local settingsOk, settings = pcall(function()
		return SettingsController.getEffective()
	end)
	if settingsOk and settings ~= nil then
		reduced = settings.ReducedVFX == true
	end

	local settled = false
	local function settle(completed: boolean)
		if settled then
			return
		end
		settled = true
		cancelled = true
		LeftMenuUIController.setGoldPresentation(nil, nil)
		LobbyHudController.setOrbPresentation(nil, nil)
		if screen.Parent ~= nil then
			screen:Destroy()
		end
		request.OnDone(completed)
	end

	local function cancel()
		settle(false)
	end

	task.spawn(function()
		if screen.Parent == nil then
			settle(false)
			return
		end
		RunService.Heartbeat:Wait()
		-- HUD ScreenGui 의 안전 영역과 효과 레이어의 원점이 해상도마다 다르다.
		-- 아이콘의 화면 좌표에서 레이어 원점을 빼야 같은 픽셀에 도착한다.
		local function place(gui: GuiObject, screenPoint: Vector2)
			local localPoint = screenPoint - screen.AbsolutePosition
			gui.Position = UDim2.fromOffset(localPoint.X, localPoint.Y)
		end
		local function clusterOrigin(): Vector2
			local size = screen.AbsoluteSize
			return screen.AbsolutePosition + Vector2.new(size.X * 0.5, math.max(36, size.Y - 56))
		end
		local origin = clusterOrigin()
		local goldTarget = LeftMenuUIController.getGoldIcon()
		local orbTarget = LobbyHudController.getOrbIcon()
		local passTarget = LeftMenuUIController.getPassIcon()

		type Flight = {
			Icon: ImageLabel,
			ItemId: number,
			Target: GuiObject,
			StartAt: number,
			Origin: Vector2,
			Arrived: boolean,
		}
		local flights: { Flight } = {}
		local function queue(itemId: number, target: GuiObject?, amount: number, slot: number, perIcon: number, maxCount: number)
			if amount <= 0 or target == nil then
				return
			end
			local count = rewardIconCount(amount, perIcon, maxCount, reduced, request.Test)
			local spreadStep = if count <= 1 then 0 else math.min(8, 120 / (count - 1))
			local iconStagger = if count <= 1 then 0 else math.min(ICON_STAGGER, 0.42 / (count - 1))
			for index = 1, count do
				local icon = makeIcon(screen, itemId, 5)
				local spread = (index - (count + 1) / 2) * spreadStep
				place(icon, Vector2.new(origin.X + (slot - 2) * 34 + spread, origin.Y))
				table.insert(flights, {
					Icon = icon,
					ItemId = itemId,
					Target = target,
					StartAt = slot * STAGGER + (index - 1) * iconStagger,
					Origin = Vector2.new(origin.X + (slot - 2) * 34 + spread, origin.Y),
					Arrived = false,
				})
			end
		end
		-- 골드 20당 1개(최대 25), 오브 10당 1개(최대 20), 패스 경험치 3당 1개(최대 20). 획득이 있으면 최소 1개.
		queue(Constants.ItemId.Gold, goldTarget, request.Gold, 0, 20, 25)
		queue(Constants.ItemId.Orb, orbTarget, request.Orb, 1, 10, 20)
		queue(ITEM_ID_PASS_XP, passTarget, request.PassXp, 2, 3, 20)

		if request.Test then
			local bannerText = Localization.getTextAsync(LocalizationKeys.UI.RewardFly.TestBanner)
			if bannerText == LocalizationKeys.UI.RewardFly.TestBanner then
				bannerText = "연출 테스트 · 실제 지급 없음"
			end
			local banner = gainLabel(screen, origin + Vector2.new(0, -46), bannerText, true, place)
			banner.Size = UDim2.fromOffset(280, 22)
			banner.TextSize = 13
		end

		pcall(function()
			SoundManager.playSfx("Reward")
		end)

		local started = os.clock()
		local goldTweaned = false
		local orbTweaned = false
		local passShown = false
		local goldGainShown = false
		local orbGainShown = false
		local closing = false
		local arrived = 0
		local function localized(key: string, fallback: string, args: { [string]: string | number }?): string
			local text = Localization.getTextAsync(key, nil, args)
			if text == key or string.find(text, "{", 1, true) ~= nil then
				return fallback
			end
			return text
		end
		local function showGain(target: GuiObject, amount: number)
			local point = centerOf(target)
			if point == nil or amount <= 0 then
				return
			end
			local amountText = CurrencyUtil.format(amount)
			local label = gainLabel(
				screen,
				point + Vector2.new(0, target.AbsoluteSize.Y / 2 + 2),
				localized(LocalizationKeys.UI.RewardFly.Gain, `+{amountText}`, { amount = amountText }),
				true,
				place,
				true
			)
			task.delay(0.5, function()
				if label.Parent == nil then
					return
				end
				local fade = TweenService:Create(label, TweenInfo.new(0.25), { TextTransparency = 1, TextStrokeTransparency = 1 })
				fade.Completed:Connect(function()
					label:Destroy()
				end)
				fade:Play()
			end)
		end
		local connection: RBXScriptConnection? = nil
		connection = RunService.Heartbeat:Connect(function()
			if cancelled or screen.Parent == nil then
				if connection ~= nil then
					connection:Disconnect()
				end
				return
			end
			local now = os.clock() - started
			local alive = 0
			for _, flight in flights do
				if flight.Icon.Parent == nil then
					continue
				end
				local point = centerOf(flight.Target)
				if point == nil then
					flight.Icon:Destroy()
					continue
				end
				local t = math.clamp((now - flight.StartAt) / FLIGHT_SECONDS, 0, 1)
				if t <= 0 then
					flight.Icon.Visible = false
					alive += 1
					continue
				end
				flight.Icon.Visible = true
				local control = Vector2.new((flight.Origin.X + point.X) / 2, math.min(flight.Origin.Y, point.Y) - 72)
				local pos = bezier(flight.Origin, control, point, t)
				place(flight.Icon, pos)
				if t >= 1 then
					if not flight.Arrived then
						flight.Arrived = true
						arrived += 1
						pulseAt(screen, flight.ItemId, point, place)
						flight.Icon:Destroy()
						if flight.ItemId == Constants.ItemId.Gold and not goldGainShown then
							goldGainShown = true
							showGain(flight.Target, request.Gold)
						elseif flight.ItemId == Constants.ItemId.Orb and not orbGainShown then
							orbGainShown = true
							showGain(flight.Target, request.Orb)
						elseif flight.ItemId == ITEM_ID_PASS_XP and not passShown then
							passShown = true
							showGain(flight.Target, request.PassXp)
						end
					end
				else
					alive += 1
				end
			end

			local function tweenNumber(fromValue: number, toValue: number, baseline: number?, apply: (number, number?) -> ())
				local alpha = math.clamp((now - 0.45) / 0.4, 0, 1)
				local shown = math.floor(fromValue + (toValue - fromValue) * alpha + 0.5)
				apply(shown, baseline)
			end

			if request.GoldStart ~= nil and request.GoldEnd ~= nil and not goldTweaned then
				if request.StillGold ~= nil and not request.StillGold() then
					LeftMenuUIController.setGoldPresentation(nil, nil)
					goldTweaned = true
				else
					tweenNumber(request.GoldStart, request.GoldEnd, request.GoldBaseline, LeftMenuUIController.setGoldPresentation)
					if now >= 0.85 then
						LeftMenuUIController.setGoldPresentation(request.GoldEnd, request.GoldBaseline)
						goldTweaned = true
					end
				end
			end
			if request.OrbStart ~= nil and request.OrbEnd ~= nil and not orbTweaned then
				if request.StillOrb ~= nil and not request.StillOrb() then
					LobbyHudController.setOrbPresentation(nil, nil)
					orbTweaned = true
				else
					tweenNumber(request.OrbStart, request.OrbEnd, request.OrbBaseline, LobbyHudController.setOrbPresentation)
					if now >= 0.9 then
						LobbyHudController.setOrbPresentation(request.OrbEnd, request.OrbBaseline)
						orbTweaned = true
					end
				end
			end
			if not closing and alive == 0 and now >= 1.25 then
				closing = true
				if connection ~= nil then
					connection:Disconnect()
				end
				task.delay(if request.Test then 0.45 else 0.05, function()
					local completed = arrived > 0 or (request.Gold <= 0 and request.Orb <= 0 and request.PassXp <= 0)
					settle(completed)
				end)
			end
		end)
	end)

	return cancel
end

return RewardFlyPresenter
