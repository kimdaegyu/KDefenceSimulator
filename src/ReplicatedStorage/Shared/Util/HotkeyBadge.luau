--!strict
--[[
	HotkeyBadge
	역할: 전투 버튼 우측 하단에 키캡 배지를 붙입니다.
	      배지는 클릭·터치·hover를 받지 않고, 같은 부모에 한 번만 만듭니다.
]]

local TweenService = game:GetService("TweenService")

local BADGE_NAME = "HotkeyBadge"
local BASE_BACKGROUND_TRANSPARENCY = 0.28
local BASE_STROKE_TRANSPARENCY = 0.45
local EMPHASIS_SECONDS = 0.7
-- 사각형만 70%. 글자 크기는 이전 TextScaled 상한 16을 유지합니다.
local BADGE_SCALE = 0.3 * 0.7
local BADGE_MIN = 16 * 0.7
local BADGE_MAX = 28 * 0.7
local TEXT_SIZE = 16

local HotkeyBadge = {}

local emphasisToken: { [TextLabel]: number } = {}

local function blockInput(gui: GuiObject)
	gui.Active = false
	gui.Interactable = false
	gui.Selectable = false
end

local function applyChrome(badge: TextLabel)
	badge.BackgroundColor3 = Color3.fromRGB(16, 12, 24)
	badge.BackgroundTransparency = BASE_BACKGROUND_TRANSPARENCY
	badge.BorderSizePixel = 0
	badge.Font = Enum.Font.GothamBold
	badge.TextColor3 = Color3.fromRGB(245, 247, 251)
	badge.TextScaled = false
	badge.TextSize = TEXT_SIZE
	badge.TextWrapped = false
	badge.TextXAlignment = Enum.TextXAlignment.Center
	badge.TextYAlignment = Enum.TextYAlignment.Center
	badge.AutoLocalize = false
	badge.ZIndex = 20
	blockInput(badge)
end

function HotkeyBadge.ensure(parent: GuiObject, keyText: string, position: UDim2?): TextLabel
	local existing = parent:FindFirstChild(BADGE_NAME)
	local badge = if existing ~= nil and existing:IsA("TextLabel") then existing else nil
	if badge == nil then
		local created = Instance.new("TextLabel")
		created.Name = BADGE_NAME
		created.AnchorPoint = Vector2.new(1, 1)
		created.Position = position or UDim2.new(1, -4, 1, -4)
		created.Size = UDim2.fromScale(BADGE_SCALE, BADGE_SCALE)
		applyChrome(created)
		created.Parent = parent

		local aspect = Instance.new("UIAspectRatioConstraint")
		aspect.AspectRatio = 1
		aspect.DominantAxis = Enum.DominantAxis.Height
		aspect.Parent = created

		local limit = Instance.new("UISizeConstraint")
		limit.Name = "SizeLimit"
		limit.MinSize = Vector2.new(BADGE_MIN, BADGE_MIN)
		limit.MaxSize = Vector2.new(BADGE_MAX, BADGE_MAX)
		limit.Parent = created

		local textLimit = Instance.new("UITextSizeConstraint")
		textLimit.MinTextSize = TEXT_SIZE
		textLimit.MaxTextSize = TEXT_SIZE
		textLimit.Parent = created

		local padding = Instance.new("UIPadding")
		padding.PaddingTop = UDim.new(0.08, 0)
		padding.PaddingBottom = UDim.new(0.08, 0)
		padding.PaddingLeft = UDim.new(0.06, 0)
		padding.PaddingRight = UDim.new(0.06, 0)
		padding.Parent = created

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 4)
		corner.Parent = created

		local stroke = Instance.new("UIStroke")
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Color = Color3.fromRGB(245, 247, 251)
		stroke.Thickness = 1
		stroke.Transparency = BASE_STROKE_TRANSPARENCY
		stroke.Parent = created

		created.Destroying:Connect(function()
			emphasisToken[created] = (emphasisToken[created] or 0) + 1
		end)
		badge = created
	else
		badge.AnchorPoint = Vector2.new(1, 1)
		badge.Size = UDim2.fromScale(BADGE_SCALE, BADGE_SCALE)
		badge.TextScaled = false
		badge.TextSize = TEXT_SIZE
		if position ~= nil then
			badge.Position = position
		end
		local limit = badge:FindFirstChildOfClass("UISizeConstraint")
		if limit ~= nil then
			limit.MinSize = Vector2.new(BADGE_MIN, BADGE_MIN)
			limit.MaxSize = Vector2.new(BADGE_MAX, BADGE_MAX)
		end
		local textLimit = badge:FindFirstChildOfClass("UITextSizeConstraint")
		if textLimit ~= nil then
			textLimit.MinTextSize = TEXT_SIZE
			textLimit.MaxTextSize = TEXT_SIZE
		end
	end

	badge.Text = keyText
	return badge
end

function HotkeyBadge.setShown(badge: TextLabel, shown: boolean)
	if badge.Parent == nil then
		return
	end
	badge.Visible = shown
end

function HotkeyBadge.emphasize(badge: TextLabel)
	if badge.Parent == nil or not badge.Visible then
		return
	end

	local token = (emphasisToken[badge] or 0) + 1
	emphasisToken[badge] = token
	local stroke = badge:FindFirstChildOfClass("UIStroke")
	badge.BackgroundTransparency = 0.08
	if stroke ~= nil then
		stroke.Transparency = 0.08
	end

	task.delay(EMPHASIS_SECONDS, function()
		if emphasisToken[badge] ~= token or badge.Parent == nil then
			return
		end

		TweenService:Create(
			badge,
			TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ BackgroundTransparency = BASE_BACKGROUND_TRANSPARENCY }
		):Play()
		if stroke ~= nil and stroke.Parent ~= nil then
			TweenService:Create(
				stroke,
				TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Transparency = BASE_STROKE_TRANSPARENCY }
			):Play()
		end
	end)
end

return HotkeyBadge
