--!strict
--[[
	ResultRewardCells
	역할: 인게임 결과창과 로비 소탕 결과가 같은 보상 칸을 만듭니다.
	      전투 상태와 이동은 만들지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local TextLabelUtil = require(Shared:WaitForChild("Util"):WaitForChild("TextLabelUtil"))

local ResultRewardCells = {}

ResultRewardCells.PassXpItemId = 10069
ResultRewardCells.CellWidth = 112
ResultRewardCells.CellHeight = 124

export type Fill = (ImageLabel, TextLabel, UIStroke?) -> ()

local function corner(parent: Instance, radius: number)
	local existing = parent:FindFirstChildOfClass("UICorner")
	local uiCorner = if existing ~= nil then existing else Instance.new("UICorner")
	uiCorner.CornerRadius = UDim.new(0, radius)
	uiCorner.Parent = parent
end

function ResultRewardCells.mount(
	parent: Instance,
	template: Frame,
	name: string,
	layoutOrder: number,
	caption: string,
	fill: Fill
): Frame?
	local cell = Instance.new("Frame")
	cell.Name = name
	cell.BackgroundColor3 = Color3.fromRGB(33, 28, 48)
	cell.BackgroundTransparency = 0.1
	cell.BorderSizePixel = 0
	cell.LayoutOrder = layoutOrder
	cell.Size = UDim2.fromOffset(ResultRewardCells.CellWidth, ResultRewardCells.CellHeight)
	cell.Parent = parent
	corner(cell, 12)

	local captionLabel = TextLabelUtil.create()
	captionLabel.Name = "Caption"
	captionLabel.BackgroundTransparency = 1
	captionLabel.AnchorPoint = Vector2.new(0.5, 0)
	captionLabel.Position = UDim2.new(0.5, 0, 0, 6)
	captionLabel.Size = UDim2.new(1, -8, 0, 34)
	captionLabel.Font = Enum.Font.GothamBold
	captionLabel.Text = caption
	captionLabel.TextColor3 = Color3.fromRGB(245, 247, 251)
	captionLabel.TextScaled = true
	captionLabel.TextSize = 13
	captionLabel.TextWrapped = true
	captionLabel.TextXAlignment = Enum.TextXAlignment.Center
	captionLabel.ZIndex = 2
	captionLabel.Parent = cell
	local captionSize = Instance.new("UITextSizeConstraint")
	captionSize.MaxTextSize = 15
	captionSize.MinTextSize = 12
	captionSize.Parent = captionLabel

	local slot = template:Clone()
	slot.Name = "Slot"
	slot.Visible = true
	slot.AnchorPoint = Vector2.new(0.5, 1)
	slot.Position = UDim2.new(0.5, 0, 1, -8)
	slot.Size = UDim2.new(1, -16, 1, -48)
	slot.Parent = cell

	local count = slot:FindFirstChild("Count")
	local icon = slot:FindFirstChild("Icon")
	if count == nil or not count:IsA("TextLabel") or icon == nil or not icon:IsA("ImageLabel") then
		cell:Destroy()
		return nil
	end

	local stroke = slot:FindFirstChildOfClass("UIStroke")
	fill(icon, count, stroke)
	return cell
end

return ResultRewardCells
