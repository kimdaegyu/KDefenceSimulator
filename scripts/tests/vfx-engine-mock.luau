-- Test-only engine adapter. No rendering claims: verifies real module logic and lifecycle calls.
local sources, sheets, cache = {}, {}, {}
local clock = 100
local signals = {}
local tweenLog = {}
local function signal()
	local callbacks = {}
	local s = {}
	function s:Connect(callback)
		local connection = { Connected = true }
		function connection:Disconnect() self.Connected = false end
		table.insert(callbacks, { Connection = connection, Callback = callback })
		return connection
	end
	function s:Fire(dt)
		for _, entry in table.clone(callbacks) do
			if entry.Connection.Connected then entry.Callback(dt) end
		end
	end
	table.insert(signals, s)
	return s
end
local renderSteps = {}
local function advance(dt)
	clock += dt
	for _, s in signals do s:Fire(dt) end
	for _, callback in renderSteps do callback(dt) end
end
local Vector3 = {}
local vectorMeta = {}
function Vector3.new(x, y, z) return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, vectorMeta) end
function vectorMeta.__add(a, b) return Vector3.new(a.X+b.X, a.Y+b.Y, a.Z+b.Z) end
function vectorMeta.__sub(a, b) return Vector3.new(a.X-b.X, a.Y-b.Y, a.Z-b.Z) end
function vectorMeta.__mul(a, b)
	if type(a) == "number" then a, b = b, a end
	return Vector3.new(a.X*b, a.Y*b, a.Z*b)
end
function vectorMeta.__div(a, b) return a * (1/b) end
function vectorMeta.__index(a, key)
	if key == "Magnitude" then return math.sqrt(a.X*a.X+a.Y*a.Y+a.Z*a.Z) end
	if key == "Unit" then return a / a.Magnitude end
	if key == "Dot" then return function(_, b) return a.X*b.X+a.Y*b.Y+a.Z*b.Z end end
	if key == "Cross" then return function(_, b) return Vector3.new(a.Y*b.Z-a.Z*b.Y, a.Z*b.X-a.X*b.Z, a.X*b.Y-a.Y*b.X) end end
end
Vector3.one, Vector3.zero = Vector3.new(1,1,1), Vector3.new()
Vector3.xAxis, Vector3.yAxis, Vector3.zAxis = Vector3.new(1,0,0), Vector3.new(0,1,0), Vector3.new(0,0,1)
local CFrame = {}
function CFrame.new(x, y, z) return { Position = if type(x) == "table" then x else Vector3.new(x,y,z) } end
local cfMeta = { __mul = function(a, b) return a end }
local originalCFrameNew = CFrame.new
function CFrame.new(x, y, z) return setmetatable(originalCFrameNew(x,y,z), cfMeta) end
function CFrame.Angles() return CFrame.new() end
function CFrame.fromMatrix(position) return CFrame.new(position) end
local Instance = {}
local methods = {}
local instanceMeta = {}
function instanceMeta.__index(self, key)
	if methods[key] then return methods[key] end
	if key == "WorldPosition" then return self._props.WorldCFrame.Position end
	return self._props[key]
end
function instanceMeta.__newindex(self, key, value)
	if key == "Parent" then
		assert(not self._destroyed or value == nil, "Cannot reparent a destroyed Instance")
		local old = self._props.Parent
		if old then for i, child in old._children do if child == self then table.remove(old._children, i); break end end end
		if value then table.insert(value._children, self) end
	end
	self._props[key] = value
end
function Instance.new(class)
	return setmetatable({ _props = { ClassName = class, Name = class, Size = Vector3.one, Position = Vector3.zero,
		CFrame = CFrame.new(), WorldCFrame = CFrame.new(), Texture = "", Enabled = false, Rate = 0 },
		_children = {}, _attributes = {}, _destroyed = false }, instanceMeta)
end
function methods:IsA(class) return self.ClassName == class or (class == "BasePart" and self.ClassName == "Part") end
function methods:GetChildren() return table.clone(self._children) end
function methods:GetDescendants()
	local result = {}
	for _, child in self._children do
		table.insert(result, child)
		for _, descendant in child:GetDescendants() do table.insert(result, descendant) end
	end
	return result
end
function methods:FindFirstChild(name)
	for _, child in self._children do if child.Name == name then return child end end
	return nil
end
function methods:FindFirstChildWhichIsA(class)
	for _, child in self._children do if child:IsA(class) then return child end end
	return nil
end
function methods:IsDescendantOf(parent)
	local current = self.Parent
	while current do if current == parent then return true end; current = current.Parent end
	return false
end
function methods:GetAttribute(name) return self._attributes[name] end
function methods:SetAttribute(name, value) self._attributes[name] = value end
function methods:GetPivot() return CFrame.new(self.PrimaryPart.Position) end
function methods:Clear() self.ClearCount = (self.ClearCount or 0) + 1 end
function methods:Emit(count) self.EmitCount = (self.EmitCount or 0) + count end
function methods:FindFirstChildOfClass(class)
	for _, child in self:GetChildren() do if child.ClassName == class then return child end end
	return nil
end
function methods:Destroy()
	for _, child in self:GetChildren() do child:Destroy() end
	self.Parent = nil
	rawset(self, "_destroyed", true)
end
local workspace = Instance.new("Workspace")
function methods:GetServerTimeNow() return clock end
local units = Instance.new("Folder")
units.Name, units.Parent = "Units", workspace

local enumItemMeta = { __index = function(_self, key) if key == "Value" then return 0 end end }
local enumMeta = { __index = function(self, key)
	local item = setmetatable({ Name = key, Value = 0 }, enumItemMeta)
	rawset(self, key, item)
	return item
end }
local Enum = setmetatable({}, { __index = function(self, key) local value = setmetatable({}, enumMeta); rawset(self,key,value); return value end })
local Color3 = {}
local function makeColor(r, g, b)
	local color = { r, g, b, R = r, G = g, B = b }
	function color:Lerp(other, alpha)
		local or_ = other.R or other[1] or 0
		local og = other.G or other[2] or 0
		local ob = other.B or other[3] or 0
		return makeColor(self.R + (or_ - self.R) * alpha, self.G + (og - self.G) * alpha, self.B + (ob - self.B) * alpha)
	end
	return color
end
function Color3.new(r, g, b) return makeColor(r, g, b) end
function Color3.fromHex(hex) return makeColor(1, 0, 0) end
function Color3.fromRGB(r, g, b) return makeColor(r / 255, g / 255, b / 255) end
local TweenService = {}
function TweenService:Create(target, info, props)
	local tween = { Duration = info.Duration, Target = target, Props = props }
	function tween:Play() self.Played = true; table.insert(tweenLog, self) end
	function tween:Cancel() self.Cancelled = true end
	return tween
end
local nodeMeta = {}
function nodeMeta.__index(node, key)
	if key == "Parent" then return node end
	if key == "WaitForChild" or key == "FindFirstChild" then return function(_, name)
		return setmetatable({ Name = name }, nodeMeta)
	end end
	if key == "IsA" then return function(_, class) return class == "StringValue" and sheets[node.Name] ~= nil end end
	if key == "Value" then return sheets[node.Name] end
end
local services = {
	RunService = {
		Heartbeat = signal(),
		IsStudio = function() return true end,
		IsClient = function() return true end,
		BindToRenderStep = function(_, name, _priority, callback) renderSteps[name] = callback end,
		UnbindFromRenderStep = function(_, name) renderSteps[name] = nil end,
	},
	TweenService = TweenService, UserInputService = { TouchEnabled = false }, Workspace = workspace,
	Players = { GetPlayers = function() return {} end },
	ReplicatedStorage = setmetatable({ Name = "ReplicatedStorage" }, nodeMeta),
	HttpService = { JSONEncode = function(_, effects) return tostring(#effects) end },
}
local game = { GetService = function(_, name) assert(services[name], name); return services[name] end }
local env = {
	UDim = { new = function(scale, offset) return {Scale=scale,Offset=offset} end },
	UDim2 = { fromOffset = function(x,y) return {X=x,Y=y} end, fromScale = function(x,y) return {X=x,Y=y} end },
	RaycastParams = { new = function() return {} end },
	game = game, workspace = workspace, Instance = Instance, Enum = Enum, Color3 = Color3,
	Vector3 = Vector3, CFrame = CFrame, Vector2 = { new = function(x,y) return {X=x,Y=y} end },
	NumberRange = { new = function(a,b) return {Min=a,Max=b or a} end },
	NumberSequenceKeypoint = { new = function(t,v,e) return {Time=t,Value=v,Envelope=e or 0} end },
	NumberSequence = { new = function(values) return {Keypoints=values} end },
	ColorSequenceKeypoint = { new = function(t,c) return {Time=t,Value=c} end },
	ColorSequence = { new = function(a,b) return if b ~= nil then {a,b} else a end },
	TweenInfo = { new = function(duration) return {Duration=duration} end },
	task = { delay = function() end }, warn = print,
	os = { clock = function() return clock end },
}
setmetatable(env, { __index = getfenv() })
local function requireModule(node)
	local name = if type(node) == "string" then node else node.Name
	if cache[name] ~= nil then return cache[name] end
	if name == "AuraData" then
		local rows = requireModule("DataLoader").loadAuraRows()
		for _, row in rows do
			row.Color = Color3.fromHex(row.ColorHex)
		end
		cache[name] = { Auras = rows, getAura = function(key) return rows[key] end }
		return cache[name]
	end
	assert(sources[name], "Missing mock module: " .. name)
	local fn = assert(loadstring(sources[name], name))
	local moduleEnv = setmetatable({ script = setmetatable({Name=name},nodeMeta), require = requireModule }, { __index = env })
	setfenv(fn, moduleEnv)
	cache[name] = fn()
	return cache[name]
end
