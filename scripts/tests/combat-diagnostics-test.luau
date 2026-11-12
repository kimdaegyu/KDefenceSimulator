local checked=0
local function check(ok,message) checked+=1; assert(ok,message) end
check(constants.resolveCombatDiagnostics(true, false) == true, "studio keeps combat diagnostics")
check(constants.resolveCombatDiagnostics(false, false) == false, "live disables combat diagnostics")
check(constants.resolveCombatDiagnostics(false, true) == true, "explicit allow-live enables diagnostics")
local function lineCount(text)
	if text=='' then return 0 end
	local n=1
	for _ in string.gmatch(text,'\n') do n+=1 end
	return n
end
local aggregate=stats.new()
stats.record(aggregate,'MotionGap',0.5,1,0.75,20)
check(#aggregate.Events==0,'normal stationary refresh is not a spike')
for i=1,40 do stats.record(aggregate,'MotionGap',1,i,0.75,20) end
check(#aggregate.Events==20 and aggregate.Count.MotionGap==40,'bounded events retain aggregate count')
check(aggregate.Events[1].Time==21,'old events evicted')
local burst=stats.new()
stats.record(burst,'FrameGap',0.3,1,0.2,20)
for i=1,30 do stats.record(burst,'MotionGap',1,5,0.75,20) end
check(burst.Events[1].Key=='FrameGap','a delayed burst does not evict the earlier context')
check(#burst.Events==2 and burst.Events[2].Repeat==30,'same-time spikes coalesce instead of filling the log')
check(burst.Count.MotionGap==30 and burst.Histogram.MotionGap[6]==30,'histogram and count keep every sample')
local match=child(ReplicatedStorage,'MatchState')
match:SetAttribute('MatchGeneration',1); match:SetAttribute('MatchPhase','Playing')
local diag=loadDiagnostics()
diag.init()
local remote=ReplicatedStorage:FindFirstChild('CombatDiagnosticReport')
check(remote~=nil,'enabled creates server reporting channel')
local started=diag.beginTick(); diag.endTick(started)
diag.motion(1); diag.motion(1)
clock=1; RunService.Heartbeat:Fire(1)
local report=remote.Sent[#remote.Sent][1]
check(report.Ticks==1 and report.MotionBatches==1,'multi-packet motion tick counted once')
local sent=#remote.Sent
clock=1.1; RunService.Heartbeat:Fire(0.1)
check(#remote.Sent==sent,'diagnostic traffic throttled')
match:SetAttribute('PresentationPaused',true)
check(diag.beginTick()==nil,'intentional pause not counted as combat')
match:SetAttribute('MatchGeneration',2)
match:SetAttribute('PresentationPaused',false)
clock=2; RunService.Heartbeat:Fire(1)
report=remote.Sent[#remote.Sent][1]
check(report.Generation==2 and report.Ticks==0 and #report.Stats.Events==0,'new match clears diagnostics')
serverMode=false
local client=loadDiagnostics(); client.init()
remote.OnClientEvent:Fire(report)
local metadata=diag.packetSent()
clock+=1
client.frame(8,3,12,0.004)
client.packetReceived(metadata)
client.correction(2.5,77)
client.frame(8,3,12,0.005)
client.receiveWork(0.006,732)
local text=client.summary()
check(string.find(text,'2.50 studs')~=nil,'correction uses studs instead of milliseconds')
check(string.find(text,'이동=8/12')~=nil and string.find(text,'예측소진=3')~=nil,'delay event captures last-known movement context')
check(string.find(text,'1000ms')~=nil,'send-to-callback delay measured')
check(string.find(text,'6ms')~=nil,'client callback work measured separately')
client.packetReceived(metadata)
check(string.find(client.summary(),'역순·중복 배치 1')~=nil,'duplicate sequence tracked without claiming packet loss')
check(string.find(client.summary(),'미수집')~=nil,'missing samples do not report zero')
remote.OnClientEvent:Fire({Generation=1,Serial=999})
check(string.find(client.summary(),'서버 완료 틱 0')~=nil,'old-match report ignored')
diag.noteSpawn({Prepare=0.012,Parent=0.004,Descendants=18,Kind='Reuse',Replicated=false,Queue=2})
for i=1,6 do diag.noteSpawn({Prepare=0.002,Parent=0.001,Descendants=18,Kind='Clone',Replicated=false}) end
clock+=1
RunService.Heartbeat:Fire(1)
local spawnText=client.summary()
check(lineCount(spawnText)==10,'lag log is ten lines')
check(string.find(spawnText,'풀재사용')==nil and string.find(spawnText,'자손수')==nil,'spawn pool detail stays off the ten-line log')
diag.packetSent(120, 2)
check(string.find(diag.summary(),'120B')~=nil,'exact buffer length is not a table size')
clock=39.5
client.frame(1,0,1,0.001)
check(client.hitchCount()==0,'prediction remaining is not a hitch')
clock=40
client.frame(6,6,6,0.001)
clock=40.05
client.frame(0,0,6,0.001)
check(client.hitchCount()==1,'simultaneous prediction loss opens one hitch')
check(string.find(client.summary(),'PredictBurst')~=nil and lineCount(client.summary())==10,'burst hitch is named without opening the window essay')
for i=1,25 do
	clock=41+i*0.3
	client.packetReceived({Generation=2,Sequence=5000+i,SentAt=clock-0.8,SendGap=0.8})
end
check(string.find(client.summary(),'PredictBurst')~=nil and client.hitchCount()==1,'late packets do not erase the saved hitch')
remote.OnClientEvent:Fire({Generation=2,Serial=80,SentAt=clock,Ticks=4,MotionBatches=4,Stats={Max={},Count={},Events={},Histogram={},Buckets={{Start=40,Max={TickGap=0.04,TickWork=0.01},Count={MotionSends=3,MotionEntries=18,MotionBytes=972}}}}})
check(string.find(client.summary(),'972B')~=nil,'late server buckets merge onto the hitch by time')
clock=50
client.frame(2,2,2,0.001)
clock=50.25
client.frame(2,2,2,0.001)
clock=50.3
client.frame(0,0,2,0.001)
check(string.find(client.summary(),'PredictHold')~=nil,'sustained starvation is recorded separately')
local beforeEnd=client.hitchCount()
match:SetAttribute('MatchPhase','Ended')
clock=60
client.frame(9,9,9,0.001)
check(client.hitchCount()==beforeEnd,'match end does not create a hitch')
match:SetAttribute('MatchPhase','Playing')
clock=70
client.noteVisual({NoticeAge=1.1,Queue=2})
check(string.find(client.summary(),'SpawnNotice')~=nil,'late spawn notice is a hitch')
match:SetAttribute('MatchGeneration',4)
clock=80
client.frame(1,0,1,0.001)
check(client.hitchCount()==0,'new match clears hitch records')
clock=81
client.noteReceive('Combat',{Kind='Combat',Generation=4,Sequence=1,SentAt=clock-4.051},4,0.004,clock,nil)
client.noteReceive('Projectile',{Kind='Projectile',Generation=4,Sequence=1,SentAt=clock-0.04},2,0.001,clock,nil)
local split=client.summary()
check(string.find(split,'4051ms',1,true)~=nil,'combat delivery keeps its own age')
check(string.find(split,'위치 전달 4051',1,true)==nil,'position max is not the combat sample')
check(string.find(split,'전투 전달 4051ms',1,true)~=nil,'combat age names its event')
check(string.find(split,'투사체 전달 40ms',1,true)~=nil,'projectile age stays on its own channel')
check(string.find(split,'사건 연결 불가',1,true)~=nil,'an unmatched maximum is not assigned to an incident')
client.noteReceive('Combat',{Kind='Combat',Generation=3,Sequence=9,SentAt=clock-9},1,0.001,clock,nil)
check(string.find(client.summary(),'4051ms',1,true)~=nil,'stale generation does not replace the combat maximum')
check(string.find(client.summary(),'오래된 세대 1',1,true)~=nil,'stale generation is counted separately')
client.noteReceive('Projectile',{Kind='Projectile',Generation=4,Sequence=1,SentAt=clock-8},1,0.001,clock,nil)
check(string.find(client.summary(),'8000ms',1,true)==nil,'reordered delivery does not become the channel maximum')
clock=91
client.frame(4,4,4,0.001)
clock=91.3
match:SetAttribute('MatchPhase','Ended')
client.frame(1,1,1,0.001)
check(client.hitchCount()==1,'match end keeps the open hitch')
check(string.find(client.summary(),'직후 구간 없음',1,true)~=nil,'a hitch closed by match end says the tail is missing')
check(lineCount(client.summary())==10,'lag log stays ten lines after hitch close')
local longText=string.rep('한줄진단로그\n',40)
check(client.estimateCanvas(longText,160,13)>220,'long text grows the scroll canvas')
check(client.estimateCanvas('한줄',160,13)<80,'short text stays within one view')
check(client.keptScroll(180,800,200)==180,'a log refresh keeps the scroll offset')
check(client.keptScroll(500,400,200)==200,'scroll offset clamps to the new canvas')
check(client.keptScroll(40,100,200)==0,'short content does not keep a stale offset')
local place=client.placeLog(0,0,390,844,20,760,350,48)
check(place.X>=0 and place.X+place.W<=390,'log stays inside a narrow screen')
check(place.Y>=0 and place.Y+place.H<=844,'log stays inside the screen height')
check(place.H>=72,'log keeps a readable height')
check(client.overlaps(place.X,place.Y,place.W,place.H,20,760,350,48)==false,'log does not cover the result buttons')
local cramped=client.placeLog(0,0,390,320,16,250,358,48)
check(client.overlaps(cramped.X,cramped.Y,cramped.W,cramped.H,16,250,358,48)==false,'log stays above buttons on a short screen')
constants.CombatDiagnostics.Enabled=false
local off=loadDiagnostics()
local heartbeatCount=#remote.Sent
off.init(); off.motion(20)
check(off.beginTick()==nil and off.summary()=='','disabled collector is inert')
check(#remote.Sent==heartbeatCount,'disabled init sends nothing')
print('OK '..checked..' diagnostic checks; result GUI rendering requires Studio verification')
