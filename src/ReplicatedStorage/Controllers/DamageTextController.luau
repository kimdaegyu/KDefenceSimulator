--!strict
--[[
	DamageTextController (Client)
	역할: 서버가 확정한 피해량만 떠오르는 숫자로 표시합니다.
	      체력 차이로 피해를 추측하지 않고, 표시 개수와 수명을 제한합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local TextLabelUtil = require(Shared:WaitForChild("Util"):WaitForChild("TextLabelUtil"))

local DamageTextController = {}

local MAX_ACTIVE = 24
local LIFETIME = 0.8
local RISE = 2.4
local DAMAGE_TEXT_SIZE = 18 * 0.7

type Floater = {
	Part: BasePart,
	Billboard: BillboardGui,
	Label: TextLabel,
	Started: number,
	Origin: Vector3,
	Active: boolean,
}

local initialized = false
local enabled = true
local heartbeat: RBXScriptConnection? = nil
local remoteConnection: RBXScriptConnection? = nil
local settingsDisconnect: (() -> ())? = nil
local pool: { Floater } = {}
local activeCount = 0

local function ensureFloater(): Floater?
	for _, floater in pool do
		if not floater.Active then
			return floater
		end
	end
	if #pool >= MAX_ACTIVE then
		return nil
	end

	local part = Instance.new("Part")
	part.Name = "DamageText"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = Vector3.new(0.2, 0.2, 0.2)

	local billboard = Instance.new("BillboardGui")
	billboard.Name = "DamageBillboard"
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.Size = UDim2.fromOffset(72, 28)
	billboard.StudsOffset = Vector3.new(0, 2, 0)
	billboard.Parent = part

	local textLabel = TextLabelUtil.create()
	textLabel.Name = "Amount"
	textLabel.BackgroundTransparency = 1
	textLabel.Size = UDim2.fromScale(1, 1)
	textLabel.Font = Enum.Font.GothamBold
	textLabel.TextSize = DAMAGE_TEXT_SIZE
	textLabel.TextScaled = false
	textLabel.TextColor3 = ColorConstants.Options.DamageNumber
	textLabel.TextStrokeTransparency = 0.2
	textLabel.TextStrokeColor3 = ColorConstants.Common.Black
	textLabel.Parent = billboard

	local floater: Floater = {
		Part = part,
		Billboard = billboard,
		Label = textLabel,
		Started = 0,
		Origin = Vector3.zero,
		Active = false,
	}
	table.insert(pool, floater)
	return floater
end

local function release(floater: Floater)
	if not floater.Active then
		return
	end
	floater.Active = false
	floater.Part.Parent = nil
	activeCount = math.max(0, activeCount - 1)
end

function DamageTextController.clear()
	for _, floater in pool do
		release(floater)
	end
end

local function showAmount(amount: number, position: Vector3)
	if not enabled or amount <= 0 or position ~= position then
		return
	end
	local floater = ensureFloater()
	if floater == nil then
		local oldest: Floater? = nil
		for _, candidate in pool do
			if candidate.Active and (oldest == nil or candidate.Started < oldest.Started) then
				oldest = candidate
			end
		end
		floater = oldest
	end
	if floater == nil then
		return
	end
	if not floater.Active then
		activeCount += 1
	end
	floater.Active = true
	floater.Started = os.clock()
	floater.Origin = position
	floater.Label.Text = tostring(math.max(1, math.floor(amount + 0.5)))
	floater.Label.TextTransparency = 0
	floater.Label.TextStrokeTransparency = 0.2
	floater.Part.CFrame = CFrame.new(position + Vector3.new(0, 2, 0))
	floater.Part.Parent = Workspace
end

local function handleEvent(event: any)
	if typeof(event) ~= "table" then
		return
	end
	if event.Action == "ClearCombat" then
		DamageTextController.clear()
		return
	end
	if event.Action == "Batch" and typeof(event.Events) == "table" then
		for _, child in event.Events do
			handleEvent(child)
		end
		return
	end
	if event.Action ~= "Hit" or typeof(event.AppliedDamage) ~= "number" or typeof(event.Position) ~= "Vector3" then
		return
	end
	showAmount(event.AppliedDamage, event.Position)
end

local function update(_dt: number)
	local matchState = ReplicatedStorage:FindFirstChild("MatchState")
	if matchState ~= nil and matchState:GetAttribute("MatchPhase") == Enums.MatchPhase.Ended then
		if activeCount > 0 then
			DamageTextController.clear()
		end
		return
	end
	if activeCount <= 0 then
		return
	end
	local now = os.clock()
	for _, floater in pool do
		if floater.Active then
			local alpha = math.clamp((now - floater.Started) / LIFETIME, 0, 1)
			floater.Part.CFrame = CFrame.new(floater.Origin + Vector3.new(0, 2 + RISE * alpha, 0))
			floater.Label.TextTransparency = alpha
			floater.Label.TextStrokeTransparency = 0.2 + (0.8 * alpha)
			if alpha >= 1 then
				release(floater)
			end
		end
	end
end

function DamageTextController.destroy()
	if heartbeat ~= nil then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	if remoteConnection ~= nil then
		remoteConnection:Disconnect()
		remoteConnection = nil
	end
	if settingsDisconnect ~= nil then
		settingsDisconnect()
		settingsDisconnect = nil
	end
	DamageTextController.clear()
	for _, floater in pool do
		floater.Part:Destroy()
	end
	table.clear(pool)
	initialized = false
end

function DamageTextController.init()
	if initialized then
		return
	end
	initialized = true

	local SettingsController = require(script.Parent:WaitForChild("SettingsController"))
	settingsDisconnect = SettingsController.onEffectiveChanged(function(settings)
		enabled = settings.ShowDamageText
		if not enabled then
			DamageTextController.clear()
		end
	end)

	heartbeat = RunService.Heartbeat:Connect(update)
	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild("CombatRemotes", 30)
		if not initialized or folder == nil then
			return
		end
		local remote = folder:WaitForChild("WorldVFX", 30)
		if not initialized or remote == nil or not remote:IsA("RemoteEvent") then
			return
		end
		remoteConnection = remote.OnClientEvent:Connect(handleEvent)
	end)
end

return DamageTextController
