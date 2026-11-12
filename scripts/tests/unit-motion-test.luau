local checks = 0
local function check(condition,message) checks+=1; assert(condition,message) end
local function near(a,b) return math.abs(a-b)<1e-5 end
local function entry(id,x,revision) return {Id=id,Revision=revision or 0,Pose=CFrame.new(x,2,3),Scale=1} end
local config=Constants.UnitMotion
check(config.SendRate==10 and config.InterpolationDelay==0.15 and config.MaxExtrapolation==0.2 and config.CorrectionSeconds==0.15 and config.CorrectionDecay==4 and config.StationaryRefreshSeconds==2 and config.StationaryConfirmSends==2 and config.MaxHistorySamples==8 and config.MaxVelocitySampleGap==0.3 and config.PositionSendEpsilon==0.08 and config.FacingSendDegrees==2.5 and config.PacketFormat=='Compact','requested settings')
local entries={}; for i=1,12 do table.insert(entries,entry(i,i)) end
local packet=Codec.encode(7,1.25,entries)
check(buffer.len(packet)==Codec.headerBytes()+12*Codec.bytesPerEntry() and buffer.len(packet)==400 and buffer.len(packet)<1000,'compact batch stays under the unreliable limit')
local generation,time,decoded=Codec.decode(packet)
check(generation==7 and time==1.25 and #decoded==12,'batch round trip')
check(decoded[12].Id==12 and near(decoded[12].Pose.Position.X,12) and decoded[12].Scale==1,'unit identity and position')
check(Codec.decode(buffer.create(13))==nil,'malformed packet rejected')
local forged=buffer.create(buffer.len(packet)); buffer.copy(forged,0,packet,0); buffer.writeu32(forged,0,1)
check(Codec.decode(forged)==nil,'unknown motion version rejected')
local legacy=Codec.encode(7,1.25,entries,'CFrame')
check(buffer.len(legacy)==732,'legacy format remains available')
local legacyGeneration,_,legacyDecoded=Codec.decode(legacy)
local rotated=CFrame.new(1,2,3,0,0,1,0,1,0,-1,0,0)
local _,_,rotation=Codec.decode(Codec.encode(1,0,{{Id=1,Revision=2,Pose=rotated,Scale=0.5}},'CFrame'))
check(legacyGeneration==7 and legacyDecoded[12].Pose.Position.X==12 and rotation[1].Pose.Components[6]==1 and rotation[1].Scale==0.5,'legacy orientation and scale serialized')
local history=MotionBuffer.push(nil,0,1,CFrame.new(0,0,0),1)
history=MotionBuffer.push(history,0,1.1,CFrame.new(1,0,0),0.5)
local pose,scale=MotionBuffer.sample(history,1.05,0.1)
check(near(pose.Position.X,0.5) and near(scale,0.75),'interpolation at server time')
check(near(MotionBuffer.sample(history,1.15,0.1).Position.X,1.5),'short gap prediction')
check(near(MotionBuffer.sample(history,8,0.1).Position.X,2),'prediction never exceeds 100ms')
history=MotionBuffer.push(history,0,1.05,CFrame.new(500,0,0),1)
check(#history.Samples==2,'out of order ignored')
history=MotionBuffer.push(history,1,1.2,CFrame.new(100,0,0),1)
check(#history.Samples==1 and MotionBuffer.sample(history,1.15,0.1).Position.X==100,'teleport clears history')
history=MotionBuffer.push(history,0,2,CFrame.new(-100,0,0),1)
check(history.Revision==1 and #history.Samples==1,'pre-teleport revision rejected')
for i=1,20 do history=MotionBuffer.push(history,1,2+i,CFrame.new(i,0,0),1) end
check(#history.Samples==8,'bounded history')
check(MotionBuffer.sample(history,30,0.1).Position.X==20,'long gap velocity not extrapolated')
local progress, recover=nil,false
for i=1,11 do progress,recover=MovementProgress.step(progress,0,0,0.1,1.2,0.35); check(not recover,'no early recovery') end
progress,recover=MovementProgress.step(progress,0,0,0.1,1.2,0.35)
check(recover and near(progress.Elapsed,1.2),'recovery at 1.2s')
progress,recover=MovementProgress.step(progress,0.01,0,0.1,1.2,0.35)
check(not recover and progress.Elapsed>1.2,'recovery does not reset elapsed; jitter is not progress')
for i=1,11 do progress,recover=MovementProgress.step(progress,0,0,0.1,1.2,0.35) end
check(recover,'persistent blockage retries')
progress,recover=MovementProgress.step(progress,0.4,0,0.1,1.2,0.35)
check(progress.Elapsed==0 and not recover,'actual progress resets')
local firstSlot=Movement.getAttackPosition(500,600,Vector3.new(0,0,0),Vector3.new(10,0,0),0,3,{},false,0.1)
Movement.recoverStuckUnit(500)
local nextSlot=Movement.getAttackPosition(500,600,Vector3.new(0,0,0),Vector3.new(10,0,0),0,3,{},false,0.1)
check((firstSlot-nextSlot).Magnitude>0.1,'production movement recovery avoids failed attack slot')
Movement.clearUnitPath(500)
local freshSlot=Movement.getAttackPosition(500,600,Vector3.new(0,0,0),Vector3.new(10,0,0),0,3,{},false,0.1)
check((firstSlot-freshSlot).Magnitude<0.001,'unit lifecycle clears failed slot reservations')

Service.reset()
Controller.init()
local model=child(units,'1','Model')
model:SetAttribute('IsLanded',true); model:SetAttribute('UnitState','Moving')
local serverPose=CFrame.new(0,0,0)
Service.register(1,model,function() return serverPose end,function() return true end)
local remotes=ReplicatedStorage:FindFirstChild('CombatRemotes')
local motion=remotes:FindFirstChild(config.RemoteName)
local control=remotes:FindFirstChild(config.ControlRemoteName)
local function advance(dt) clock+=dt; RunService.Heartbeat:Fire(dt); RunService.PreRender:Fire(dt); flush() end
advance(0.09); check(#motion.Sent==0,'10Hz cadence: no send at 90ms')
advance(0.02); check(#motion.Sent==1,'10Hz cadence: first batch')
serverPose=CFrame.new(1,0,0); advance(0.1)
local oldPacket=motion.Sent[#motion.Sent][1]
local pivotCount=model.Pivots
control.OnClientEvent:Fire('Remove',1,{1})
motion.OnClientEvent:Fire(oldPacket); RunService.PreRender:Fire(1/60)
check(model.Pivots==pivotCount,'late snapshot cannot revive removed unit')
Service.reset(); advance(0.1)
check(model.Pivots>pivotCount,'new epoch accepts current units')
local current=model.Pose.Position.X
motion.OnClientEvent:Fire(oldPacket); RunService.PreRender:Fire(1/60)
check(model.Pose.Position.X==current,'previous stage packet discarded')
serverPose=CFrame.new(50,0,0); Service.teleport(1); RunService.PreRender:Fire(1/60)
check(model.Pose.Position.X==50,'reliable teleport snaps without old interpolation')
model:SetAttribute('UnitState','Dead'); pivotCount=model.Pivots; advance(1/15)
check(model.Pivots==pivotCount,'dead model is not moved')
model:SetAttribute('UnitState','Moving')
for id=2,25 do local m=child(units,tostring(id),'Model'); m:SetAttribute('IsLanded',true); Service.register(id,m,function() return CFrame.new() end,function() return true end) end
local sent=#motion.Sent; advance(0.1)
check(#motion.Sent-sent==math.ceil(25/config.MaxUnitsPerPacket),'25 units split by the packet cap')
for _,sentPacket in motion.Sent do check(buffer.len(sentPacket[1])<1000,'all motion packets stay under the unreliable limit') end
Service.remove(1); Service.remove(2); local controls=#control.Sent; flush()
check(#control.Sent==controls+1 and #control.Sent[#control.Sent][3]==2,'removals coalesced into one reliable event')
sent=#motion.Sent; advance(1)
check(#motion.Sent-sent==math.ceil(23/config.MaxUnitsPerPacket),'long server frame sends latest batches only, no catch-up burst')
local late=child(units,'100','Model')
late:SetAttribute('MotionId',100); late:SetAttribute('MotionEpoch',100); late:SetAttribute('IsLanded',true)
control.OnClientEvent:Fire('Reset',100)
clock=10.2
motion.OnClientEvent:Fire(Codec.encode(100,10,{entry(100,0)}))
motion.OnClientEvent:Fire(Codec.encode(100,10.1,{entry(100,1)}))
RunService.PreRender:Fire(1/60)
check(near(late.Pose.Position.X,0.5),'150ms render delay samples the midpoint')
clock=10.7; RunService.PreRender:Fire(1/60)
check(near(late.Pose.Position.X,3),'client stops prediction after 200ms during packet silence')
motion.OnClientEvent:Fire(Codec.encode(100,10.7,{entry(100,7)}))
RunService.PreRender:Fire(1/60)
check(late.Pose.Position.X>2 and late.Pose.Position.X<6,'recovery smooths position error instead of snapping')
clock=10.9; RunService.PreRender:Fire(0.2)
check(math.abs(late.Pose.Position.X-7)<0.01,'recovery converges')
control.OnClientEvent:Fire('Teleport',100,100,1,11,CFrame.new(80,0,0),1)
motion.OnClientEvent:Fire(Codec.encode(100,11.1,{entry(100,-50,0)}))
RunService.PreRender:Fire(1/60)
check(late.Pose.Position.X==80,'late pre-teleport snapshot cannot overwrite new position')
Service.reset(true); sent=#motion.Sent; advance(1/15)
check(#motion.Sent==sent,'manager reset clears old registry')
local idle=child(units,'900','Model')
idle:SetAttribute('IsLanded',true)
local idlePose=CFrame.new(5,0,0)
Service.register(900,idle,function() return idlePose end,function() return true end)
sent=#motion.Sent
for _=1,8 do advance(0.1) end
check(#motion.Sent-sent==3,'stationary unit sends initial pose and two stop confirmations only')
sent=#motion.Sent
advance(1.5)
check(#motion.Sent==sent,'two second stationary refresh has not fired yet')
advance(0.6)
check(#motion.Sent>sent,'stationary keepalive recovers loss and late join')
sent=#motion.Sent; idlePose=CFrame.new(6,0,0); advance(0.1)
check(#motion.Sent==sent+1,'movement resumes without waiting for stationary keepalive')
local function yawPose(degrees: number): CFrame
	local radians = math.rad(degrees)
	return CFrame.new(8, 0, 0, 0, 0, -math.sin(radians), 0, 1, 0, math.sin(radians), 0, math.cos(radians))
end
idlePose = yawPose(0)
advance(0.1)
sent = #motion.Sent
for step = 1, 10 do
	idlePose = yawPose(step)
	advance(0.1)
end
local turned = #motion.Sent - sent
check(turned < 10 and turned >= 1, 'one-degree turns are coalesced but a larger turn is sent')
sent = #motion.Sent
idlePose = yawPose(30)
advance(0.1)
check(#motion.Sent == sent + 1, 'target-sized turn is not dropped')

-- Start a fresh visible epoch after the earlier stale-packet scenario.
control.OnClientEvent:Fire('Reset',101)
idle:SetAttribute('MotionEpoch',101)
motion.OnClientEvent:Fire(Codec.encode(101,clock,{entry(900,6)}))
RunService.PreRender:Fire(1/60)
local idlePivots=idle.Pivots
for _=1,20 do clock+=1/60; RunService.PreRender:Fire(1/60) end
check(idle.Pivots==idlePivots,'stationary displayed model does not repeat PivotTo')

local projectileChannel=ProjectileRemote.getOrCreate()
local delivered={}
serverMode=false
ProjectileRemote.connectClient(function(event) table.insert(delivered,event) end)
serverMode=true
for i=1,75 do ProjectileRemote.fireAllClients({Action='Spawn',InstanceId=tostring(i)}) end
flush()
check(#projectileChannel.Sent==75 and #delivered==75,'visual launches are individual unreliable events')
for i,event in delivered do check(event.InstanceId==tostring(i),'launch ordering') end
table.clear(delivered)
ProjectileRemote.fireAllClients({Action='Spawn',InstanceId='old-stage'})
ProjectileRemote.fireAllClients({Action='Clear'})
ProjectileRemote.fireAllClients({Action='Spawn',InstanceId='new-stage'})
flush()
check(#delivered==3 and delivered[1].InstanceId=='old-stage' and delivered[2].Action=='Clear' and delivered[3].InstanceId=='new-stage','clear is its own visual event and does not carry damage')
print('OK '..checks..' motion and recovery checks (engine adapter; Studio validation still required)')
