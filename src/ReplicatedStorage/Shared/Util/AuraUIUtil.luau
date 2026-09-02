--!strict
--[[
	AuraUIUtil
	역할: Aura Frame UI(ImageButton 아이콘, UIStroke 색, PowerText) 바인딩과 PlayerData 반영.
	      MainDeckScreenGui.Aura, HudGui.Right.Aura 등 동일 구조 UI 에 공통 사용합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local AuraData = require(Data:WaitForChild("AuraData"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))

export type AuraType = Enums.AuraType

export type AuraUIRefs = {
	Frame: Frame,
	Button: ImageButton,
	PowerText: TextLabel,
	Stroke: UIStroke,
	DefaultStrokeColor: Color3,
}

local AURA_FRAME_NAME = "Aura"

local DISABLED_IMAGE_COLOR = Color3.fromRGB(115, 115, 115)

local AURA_TYPE_ITEM_IDS: { [AuraType]: number } = {
	[Enums.AuraType.AttackBonus] = 10018,
	[Enums.AuraType.AttackSpeedBonus] = 10019,
	[Enums.AuraType.DamageReduction] = 10020,
	[Enums.AuraType.HealthRegen] = 10021,
}

local AuraUIUtil = {}

local function getAuraItemId(auraType: AuraType): number
	return AURA_TYPE_ITEM_IDS[auraType] or AURA_TYPE_ITEM_IDS[Enums.AuraType.HealthRegen]
end

function AuraUIUtil.getAuraItemId(auraType: AuraType): number
	return getAuraItemId(auraType)
end

function AuraUIUtil.resolve(root: Instance, contextName: string, ancestorNames: { string }?): AuraUIRefs?
	local searchRoot = root
	if ancestorNames ~= nil then
		for _, ancestorName in ancestorNames do
			local ancestor = searchRoot:FindFirstChild(ancestorName)
			if ancestor == nil then
				return nil
			end
			searchRoot = ancestor
		end
	end

	local auraFrame = searchRoot:FindFirstChild(AURA_FRAME_NAME)
	if auraFrame == nil or not auraFrame:IsA("Frame") then
		return nil
	end

	local button = auraFrame:FindFirstChildOfClass("ImageButton")
	if button == nil then
		warn(`[{contextName}] {AURA_FRAME_NAME} ImageButton 을 찾지 못했습니다.`)
		return nil
	end

	local powerText = button:FindFirstChild("PowerText")
	if powerText == nil or not powerText:IsA("TextLabel") then
		warn(`[{contextName}] {AURA_FRAME_NAME} PowerText(TextLabel) 을 찾지 못했습니다.`)
		return nil
	end

	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke == nil then
		warn(`[{contextName}] {AURA_FRAME_NAME} ImageButton UIStroke 를 찾지 못했습니다.`)
		return nil
	end

	return {
		Frame = auraFrame,
		Button = button,
		PowerText = powerText,
		Stroke = stroke,
		DefaultStrokeColor = stroke.Color,
	}
end

function AuraUIUtil.applyIcon(button: ImageButton, auraType: AuraType, contextName: string)
	local itemId = getAuraItemId(auraType)
	local applied = ItemIconUtil.apply(button, itemId)
	if not applied then
		warn(`[{contextName}] Aura 아이템 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	button.ImageTransparency = if applied then 0 else 1
end

function AuraUIUtil.applyStroke(stroke: UIStroke, defaultColor: Color3, auraType: AuraType, contextName: string)
	local auraStats = AuraData.getAura(auraType)
	if auraStats == nil then
		warn(`[{contextName}] AuraData 를 찾지 못했습니다: {auraType}`)
		stroke.Color = defaultColor
		return
	end

	stroke.Color = auraStats.Color
end

function AuraUIUtil.apply(refs: AuraUIRefs, auraType: AuraType, auraPower: number, contextName: string)
	AuraUIUtil.applyIcon(refs.Button, auraType, contextName)
	AuraUIUtil.applyStroke(refs.Stroke, refs.DefaultStrokeColor, auraType, contextName)
	refs.PowerText.Text = tostring(auraPower)
end

function AuraUIUtil.applyListOption(button: ImageButton, auraType: AuraType, available: boolean, contextName: string)
	AuraUIUtil.applyIcon(button, auraType, contextName)
	button.ImageColor3 = if available then ColorConstants.Common.ImageTint else DISABLED_IMAGE_COLOR
	button.AutoButtonColor = available
end

return AuraUIUtil
