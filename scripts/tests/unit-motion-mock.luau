-- Translation/serialization adapter, not a Roblox physics or rendering emulator.
local debug = {profilebegin=function() end, profileend=function() end}
local Vector3, vectorMeta = {}, {}
function Vector3.new(x, y, z) return setmetatable({X=x or 0,Y=y or 0,Z=z or 0}, vectorMeta) end
function vectorMeta.__add(a,b) return Vector3.new(a.X+b.X,a.Y+b.Y,a.Z+b.Z) end
function vectorMeta.__sub(a,b) return Vector3.new(a.X-b.X,a.Y-b.Y,a.Z-b.Z) end
function vectorMeta.__mul(a,b) return Vector3.new(a.X*b,a.Y*b,a.Z*b) end
function vectorMeta.__index(a,k)
	if k == 'Magnitude' then return math.sqrt(a.X*a.X+a.Y*a.Y+a.Z*a.Z) end
	if k == 'Dot' then return function(_,b) return a.X*b.X+a.Y*b.Y+a.Z*b.Z end end
end
Vector3.zero = Vector3.new()
local Vector2 = {new = function(x,y) return {X=x,Y=y} end}
local Color3 = {fromRGB = function(...) return {...} end, new = function(...) return {...} end}
local CFrame, cfMeta = {}, {}
function CFrame.new(...)
	local c = {...}
	if #c == 0 then c = {0,0,0} end
	if #c == 3 then for _, value in {1,0,0,0,1,0,0,0,1} do table.insert(c,value) end end
	return setmetatable({Components=c,Position=Vector3.new(c[1],c[2],c[3])},cfMeta)
end
function cfMeta.__index(a,k)
	if k == 'GetComponents' then return function() return table.unpack(a.Components) end end
	if k == 'Lerp' then return function(_,b,t)
		local c = {}; for i,v in a.Components do c[i] = v + (b.Components[i]-v)*t end
		return CFrame.new(table.unpack(c))
	end end
	if k == 'Rotation' then return CFrame.identity end
	if k == 'LookVector' then return Vector3.new(-a.Components[6],-a.Components[9],-a.Components[12]) end
	if k == 'UpVector' then return Vector3.new(a.Components[5],a.Components[8],a.Components[11]) end
	if k == 'ToAxisAngle' then return function() return Vector3.new(1,0,0),0 end end
	if k == 'ToEulerAnglesYXZ' then return function() return 0, 0, 0 end end
	if k == 'Inverse' then return function() return CFrame.identity end end
end
function cfMeta.__add(a,v)
	local c = table.clone(a.Components); c[1]+=v.X; c[2]+=v.Y; c[3]+=v.Z
	return CFrame.new(table.unpack(c))
end
function cfMeta.__mul(a,_) return a end
function cfMeta.__eq(a,b)
	for i,v in a.Components do if v~=b.Components[i] then return false end end
	return true
end
CFrame.identity = CFrame.new()
function CFrame.fromEulerAnglesYXZ() return CFrame.identity end
local function signal()
	local listeners = {}
	return {Connect=function(_,fn) table.insert(listeners,fn); return {Disconnect=function() end} end,
		Fire=function(_,...) for _,fn in listeners do fn(...) end end}
end
local clock, deferred, modules = 0, {}, {}
local task = {spawn=function(fn) fn() end, defer=function(fn) table.insert(deferred,fn) end}
local function flush() local pending=deferred; deferred={}; for _,fn in pending do fn() end end
local objectMeta, methods = {}, {}
local Instance = {}
function Instance.new(class)
	return setmetatable({ClassName=class,Children={},Attributes={},ChildAdded=signal(),ChildRemoved=signal(),OnClientEvent=signal(),OnServerEvent=signal(),Sent={},Scale=1,Pose=CFrame.new(),Pivots=0},objectMeta)
end
function objectMeta.__index(a,k) return methods[k] or (if k=='Parent' then rawget(a,'_parent') else nil) end
function objectMeta.__newindex(a,k,v)
	if k=='Parent' then
		local previous=rawget(a,'_parent')
		if previous then previous.Children[a.Name]=nil; previous.ChildRemoved:Fire(a) end
		rawset(a,'_parent',v)
		if v then v.Children[a.Name]=a; v.ChildAdded:Fire(a) end
	else rawset(a,k,v) end
end
function methods:IsA(class) return self.ClassName==class end
function methods:FindFirstChild(name) return self.Children[name] end
function methods:WaitForChild(name) return assert(self.Children[name], name) end
function methods:GetChildren() local result={}; for _,child in self.Children do table.insert(result,child) end; return result end
function methods:GetAttribute(name) return self.Attributes[name] end
function methods:SetAttribute(name,value) self.Attributes[name]=value end
function methods:GetScale() return self.Scale end
function methods:ScaleTo(scale) self.Scale=scale end
function methods:PivotTo(pose) self.Pose=pose; self.Pivots+=1 end
function methods:FireAllClients(...) table.insert(self.Sent,{...}); self.OnClientEvent:Fire(...) end
function methods:FireClient(...) table.insert(self.Sent,{...}) end
function methods:FireServer(...) end
local Workspace, ReplicatedStorage = Instance.new('Workspace'), Instance.new('ReplicatedStorage')
function Workspace:GetServerTimeNow() return clock end
local RunService = {Heartbeat=signal(),PreRender=signal()}
local serverMode = true
function RunService:IsServer() return serverMode end
function RunService:IsStudio() return true end
local game = {GetService=function(_,name) return ({Workspace=Workspace,ReplicatedStorage=ReplicatedStorage,RunService=RunService})[name] end}
local function child(parent,name,class) local item=Instance.new(class or 'Folder'); item.Name=name; item.Parent=parent; return item end
local shared=child(ReplicatedStorage,'Shared'); local util=child(shared,'Util')
child(shared,'IngameConstants','ModuleScript')
child(shared,'Enums','ModuleScript'); child(util,'MapLayoutUtil','ModuleScript')
child(util,'UnitMotionCodec','ModuleScript'); child(util,'UnitMotionBuffer','ModuleScript')
child(util,'CombatDiagnostics','ModuleScript')
child(util,'RaidSpawnFacing','ModuleScript')
child(util,'CollisionRules','ModuleScript')
child(util,'BossRules','ModuleScript')
modules.CombatDiagnostics = {init=function() end,motion=function() end}
local units=child(Workspace,'Units')
local function require(module) return assert(modules[module.Name], module.Name) end
