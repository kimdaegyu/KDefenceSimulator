-- Executes production modules with injected configuration/storage failures; no live data.
local checks = 0
local function check(value, message)
	assert(value, message)
	checks += 1
end
local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end
local modules = {}
local node = {}
function node:WaitForChild(name) return modules[name] or node end
node.Parent = node
local script = { Parent = node }
local function require(value) return value end
local function warn(...) end
local DateTime = {}
function DateTime.fromUniversalTime(y, m, d)
	assert(m >= 1 and m <= 12 and d >= 1 and d <= 31, "bad date")
	return {UnixTimestamp = y * 400 * 86400 + m * 32 * 86400 + d * 86400,
		ToUniversalTime = function() return {Year=y, Month=m, Day=d} end}
end
local rows, schedules
modules.DataLoader = {
	loadPassRows = function() if rows == false then error("bad CSV") end return copy(rows) end,
	loadPassMainRows = function() if schedules == false then error("duplicate ID") end return copy(schedules) end,
}
local function loadData()
-- INSERT_PASS_DATA
end
local function loadMain()
-- INSERT_PASS_MAIN
end
rows = false
check(not loadData().Available, "bad CSV must not throw")
rows = {[3]={{StepId=1,StepExp=10},{StepId=1,StepExp=20}}}
local bad = loadData()
check(not bad.Available and #bad.getNormalSteps(3)==0, "partial indices cleared")
rows = {[3]={{StepId=1,StepExp=20},{StepId=2,StepExp=10}}}
check(not loadData().Available, "nonmonotonic XP disabled")
schedules = false
check(not loadMain().Available, "bad schedule does not throw")
schedules = {[3]={StartDate=20261301,EndDate=20261302}}
check(not loadMain().Available, "invalid date disabled before runtime use")
rows = {[3]={{StepId=1,StepExp=10,StepRewardId=101,StepPaidRewardId=0},
	{StepId=2,StepExp=20,StepRewardId=102,StepPaidRewardId=0}}}
schedules = {[3]={StartDate=20261116,EndDate=20261130,PremiumProductId=0}}
modules.PassData = loadData()
modules.PassMainData = loadMain()
check(modules.PassData.Available and modules.PassMainData.Available, "valid configuration enabled")
local invalidReward, throwGrant = false, false
modules.RewardGrantUtil = {
	canGrant=function(id) return not (invalidReward and id==102) end,
	grantWithResult=function(data, id, times, source, out)
		if throwGrant and id==102 then error("injected grant failure") end
		data.Gold += times
		table.insert(out, {Source=source,Kind="Item",Id=1,Amount=times,IsNew=false})
	end,
}
modules.PlayerDataSchema = {}
modules.ConstData = {getNumber=function() return 3 end}
local function loadProgress()
-- INSERT_PROGRESS
end
modules.PassProgress = loadProgress()
local progress = modules.PassProgress
local function fresh()
	return {Gold=0,Pass={Records={["3"]={XP=20,Premium=false,Settled=false,
		ClaimedFree={},ClaimedPaid={},ClaimedRepeat=0,ClaimedRepeatPaid=0}},Notices={}}}
end
local state = fresh()
invalidReward = true
local plan, reason = progress.buildPlan(state,3,{Kind="Settle"})
check(#plan==0 and reason==progress.Reason.InvalidReward, "settlement rejects entire invalid plan")
invalidReward = false
local saves, saveOk = 0, true
modules.PlayerDataService = {
	get=function() return state end,
	update=function(_, mutate)
		local draft=copy(state)
		mutate(draft)
		state=draft
		return state
	end,
	saveNow=function() saves+=1 return saveOk end,
}
modules.ReceiptService = {}
modules.TimeUtil = {getCurrentUnixTime=function() return DateTime.fromUniversalTime(2026,12,1).UnixTimestamp end}
local game = {GetService=function(_, name)
	if name=="HttpService" then return {GenerateGUID=function() return "notice" end} end
	return node
end}
local function loadService()
-- INSERT_SERVICE
end
local service = loadService()
local player = {Name="SafetyTest"}
invalidReward=true
check(service.settleEnded(player)==0, "invalid reward contained")
check(state.Gold==0 and not state.Pass.Records["3"].Settled and saves==0, "invalid reward preserves original data")
invalidReward=false
throwGrant=true
check(service.settleEnded(player)==0, "grant exception contained")
check(state.Gold==0 and next(state.Pass.Records["3"].ClaimedFree)==nil and #state.Pass.Notices==0,
	"exception after first grant rolls back all draft changes")
throwGrant=false
saveOk=false
check(service.settleEnded(player)==1, "save failure does not throw or block")
check(state.Gold==2 and state.Pass.Records["3"].Settled and #state.Pass.Notices==1,
	"cache retains grant and claim records together for persistence retry")
check(service.settleEnded(player)==0 and state.Gold==2, "no duplicate grant on retry")
state=fresh()
state.Pass.Records["3"].XP=0
check(service.settleEnded(player)==1 and state.Gold==0, "nothing earned can settle safely")
modules.PassData.Available=false
plan, reason=progress.buildPlan(fresh(),3,{Kind="Settle"})
check(#plan==0 and reason==progress.Reason.InvalidReward, "disabled config cannot grant")
print(`Pass safety: {checks} checks passed`)
