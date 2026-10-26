--!strict
--[[
	NoticeBadgeUtil
	역할: HUD 알림 배지를 만듭니다. 유닛·소환·패스·오오라 버튼이 같은 모양을 씁니다.
	      민트 배경, 짙은 글자, 글자 외곽선 숨김, 둥근 테두리입니다.
	      우상단에서 4px 만 밖으로 나가며, 입력은 받지 않습니다.
]]

local TweenService = game:GetService("TweenService")

local MintTextStyle = require(script.Parent:WaitForChild("MintTextStyle"))
local TextLabelUtil = require(script.Parent:WaitForChild("TextLabelUtil"))

-- 버튼 높이 44 의 50%. 우상단에서 4px 만 밖으로 나갑니다.
local BADGE_HEIGHT = 22
local BADGE_HANG = 4
local MINT = Color3.fromRGB(98, 234, 212)
local INK = Color3.fromRGB(33, 22, 52)
local PULSE_UP = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local PULSE_DOWN = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)

export type BadgeRefs = {
	Frame: Frame,
	Label: TextLabel,
	Scale: UIScale,
	Shown: number?,
	Pulse: Tween?,
}

local NoticeBadgeUtil = {}

local function badgeText(count: number): string?
	if count <= 0 then
		return nil
	end
	if count >= 100 then
		return "99+"
	end
	return tostring(count)
end

local function badgeWidth(text: string): number
	if #text <= 1 then
		return BADGE_HEIGHT
	end
	return BADGE_HEIGHT + 8 * (#text - 1)
end

local function pulseBadge(badge: BadgeRefs)
	if badge.Pulse ~= nil then
		badge.Pulse:Cancel()
		badge.Pulse = nil
	end
	badge.Scale.Scale = 1
	local up = TweenService:Create(badge.Scale, PULSE_UP, { Scale = 1.16 })
	badge.Pulse = up
	up.Completed:Once(function(state)
		if state ~= Enum.PlaybackState.Completed or badge.Frame.Parent == nil then
			return
		end
		local down = TweenService:Create(badge.Scale, PULSE_DOWN, { Scale = 1 })
		badge.Pulse = down
		down:Play()
	end)
	up:Play()
end

function NoticeBadgeUtil.create(button: GuiButton): BadgeRefs
	local existing = button:FindFirstChild("NoticeBadge")
	if existing ~= nil then
		existing:Destroy()
	end

	local badge = Instance.new("Frame")
	badge.Name = "NoticeBadge"
	badge.AnchorPoint = Vector2.new(1, 0)
	badge.Position = UDim2.new(1, BADGE_HANG, 0, -BADGE_HANG)
	badge.Size = UDim2.fromOffset(BADGE_HEIGHT, BADGE_HEIGHT)
	badge.BackgroundColor3 = MINT
	badge.BorderSizePixel = 0
	badge.Active = false
	badge.Interactable = false
	badge.Visible = false
	badge.ZIndex = 4
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = badge
	local outline = Instance.new("UIStroke")
	outline.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	outline.Color = INK
	outline.Thickness = 1.5
	outline.Parent = badge

	local amount = TextLabelUtil.create()
	amount.Name = "Amount"
	amount.BackgroundTransparency = 1
	amount.Size = UDim2.fromScale(1, 1)
	amount.Font = Enum.Font.GothamBold
	amount.TextSize = 14
	amount.TextScaled = false
	amount.TextXAlignment = Enum.TextXAlignment.Center
	amount.TextYAlignment = Enum.TextYAlignment.Center
	amount.Text = ""
	amount.Active = false
	amount.Interactable = false
	amount.ZIndex = 5
	amount.Parent = badge
	MintTextStyle.apply(amount)

	local scale = Instance.new("UIScale")
	scale.Parent = badge
	badge.Parent = button
	return { Frame = badge, Label = amount, Scale = scale, Shown = nil, Pulse = nil }
end

function NoticeBadgeUtil.apply(badge: BadgeRefs, count: number)
	local text = badgeText(count)
	local previous = badge.Shown
	badge.Shown = count
	if text == nil then
		badge.Frame.Visible = false
		badge.Scale.Scale = 1
		return
	end
	badge.Label.Text = text
	badge.Frame.Size = UDim2.fromOffset(badgeWidth(text), BADGE_HEIGHT)
	badge.Frame.Visible = true
	if previous ~= nil and count > previous then
		pulseBadge(badge)
	end
end

return NoticeBadgeUtil
