local checks = 0
local function check(ok, message) checks += 1; assert(ok, message) end
local bossCenter = Vector3.new(60,0,0)
local bossSlots = {}
for i = 1, 12 do
	local id = 700 + i
	local goal = Movement.getAttackPosition(id,800,Vector3.new(80,0,i),bossCenter,10,5,{},false,0.1,true)
	check(Movement.hasAttackSlot(id),'boss attacker obtains a reserved slot')
	local radius = (goal-bossCenter).Magnitude
	check(radius > 10 and radius <= 12,'boss slot is outside Radius and within Range five')
	for _, other in bossSlots do
		check((goal-other).Magnitude >= 3-0.001,'boss attack slots maintain three stud spacing')
	end
	local same = Movement.getAttackPosition(id,800,goal,bossCenter,10,5,{},false,0.1,true)
	check((same-goal).Magnitude < 0.001,'attacking unit keeps its boss slot')
	table.insert(bossSlots,goal)
end
Movement.releaseTargetAttackSlots(800)
for i = 1,12 do
	check(not Movement.hasAttackSlot(700+i),'boss removal frees attack slots')
	Movement.clearUnitPath(700+i)
end
local rangedGoal = Movement.getAttackPosition(750,800,Vector3.new(90,0,0),bossCenter,10,20,{},false,0.1,true,true)
check((rangedGoal-bossCenter).Magnitude > 20,'ranged boss attacker stays behind melee ring')
Movement.clearUnitPath(750)
local waiting = false
for i = 1,30 do
	local origin = Vector3.new(90,0,i)
	local goal = Movement.getAttackPosition(900+i,999,origin,bossCenter,3,5,{},false,0.1,true)
	if not Movement.hasAttackSlot(900+i) then
		check((goal-origin).Magnitude < 0.001,'full boss rings wait without piling into occupied slots')
		waiting = true
	end
end
check(waiting,'finite boss rings reach capacity')
Movement.releaseTargetAttackSlots(999)
for i = 1,30 do Movement.clearUnitPath(900+i) end
print("Boss spacing checks passed: " .. checks)
