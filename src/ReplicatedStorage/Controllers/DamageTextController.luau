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
local BOSS_MAX_ACTIVE = 3
-- 파트 높이 2와 StudsOffset 2를 더한 값입니다. 숫자의 시작 위치와 같습니다.
local HOVER = 4
-- 화면 모델 몸 상단에서 숫자 파트만큼 띄웁니다.
local BODY_CLEARANCE = 0.8

type Floater = {
	Part: BasePart,
	Billboard: BillboardGui,
	Label: TextLabel,
	Started: number,
	Origin: Vector3,
	Active: boolean,
	TargetId: number?,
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
	billboard.MaxDistance = 10000
	billboard.Size = UDim2.fromOffset(72, 28)
	-- StudsOffset 은 파트가 메시 안에 있으면 빌보드까지 같이 가려집니다. 높이는 파트 위치로만 줍니다.
	billboard.StudsOffset = Vector3.zero
	billboard.StudsOffsetWorldSpace = Vector3.zero
	billboard.Adornee = part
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

local function showAmount(amount: number, position: Vector3, bossId: number?)
	if not enabled or amount <= 0 or position ~= position then
		return
	end
	local floater: Floater? = nil
	if bossId ~= nil then
		local count = 0
		local oldest: Floater? = nil
		for _, candidate in pool do
			if candidate.Active and candidate.TargetId == bossId then
				count += 1
				if oldest == nil or candidate.Started < oldest.Started then oldest = candidate end
			end
		end
		if count >= BOSS_MAX_ACTIVE then floater = oldest end
	end
	if floater == nil then floater = ensureFloater() end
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
	floater.TargetId = bossId
	floater.Started = os.clock()
	floater.Origin = position
	floater.Label.Text = tostring(math.max(1, math.floor(amount + 0.5)))
	floater.Label.TextTransparency = 0
	floater.Label.TextStrokeTransparency = 0.2
	floater.Part.CFrame = CFrame.new(position)
	floater.Part.Parent = Workspace
end

local function findUnitModel(id: number): Model?
	local units = Workspace:FindFirstChild("Units")
	if units == nil then
		return nil
	end
	local model = units:FindFirstChild(tostring(id))
	if model ~= nil and model:IsA("Model") then
		return model
	end
	return nil
end

-- 화면 모델의 몸 상단입니다. 머리나 서버 판정 높이는 쓰지 않습니다.
local function aboveUnit(model: Model): Vector3
	local ok, boxCFrame, boxSize = pcall(model.GetBoundingBox, model)
	if ok and typeof(boxCFrame) == "CFrame" and typeof(boxSize) == "Vector3" then
		return boxCFrame.Position + Vector3.new(0, boxSize.Y * 0.5 + BODY_CLEARANCE, 0)
	end
	return model:GetPivot().Position + Vector3.new(0, BODY_CLEARANCE, 0)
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
	if not enabled or event.AppliedDamage <= 0 then return end
	local bossId = if event.TargetIsBoss == true and typeof(event.TargetId) == "number" then event.TargetId else nil
	-- 타워는 구조물 밖 빈 공간이라 서버 위치에서 그대로 올라갑니다.
	-- 일반 유닛은 화면 모델의 몸 상단에서 같은 높이로 올라갑니다.
	local position = event.Position + Vector3.new(0, HOVER, 0)
	if event.IsTower ~= true and typeof(event.TargetId) == "number" then
		local model = findUnitModel(event.TargetId)
		if model ~= nil then
			position = aboveUnit(model)
		end
	end
	showAmount(event.AppliedDamage, position, bossId)
end

local function update(_dt: number)
	local matchState = ReplicatedStorage:FindFirstChild("MatchState")
	if matchState ~= nil and matchState:GetAttribute("MatchPhase") == Enums.MatchPhase.Ended then
		if activeCount > 0 then
			DamageTextController.clear()
		end
		return
	end
	local now = os.clock()
	if activeCount <= 0 then
		return
	end
	for _, floater in pool do
		if floater.Active then
			local alpha = math.clamp((now - floater.Started) / LIFETIME, 0, 1)
			floater.Part.CFrame = CFrame.new(floater.Origin + Vector3.new(0, RISE * alpha, 0))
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
