// Run the production reward modules against deterministic currency/time/store adapters.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const cp = require('node:child_process');
const root = path.resolve(__dirname, '../..');
const moduleSource = (file, name) => `local ${name} = (function()\n${fs.readFileSync(path.join(root, file), 'utf8')
  .replace(/^local \w+ = require\(.*\)\r?$/gm, '')
  .replace(/^local (Shared|Data|Util|ReplicatedStorage) = .*\r?$/gm, '')}\nend)()\n`;
const prelude = `
local ConstData = { getNumber = function(key) return if key == "RAID_DAILY_REWARD_STEP_3" then 103 else 101 end }
local RewardData = { getReward = function(id) return { RewardValue = if id == 103 then 3000 else 1000 } end }
local TimeUtil = { dateStampFromUnix = function(unix) return math.floor(unix / 86400) end }
local AreaData = { getArea = function() return { AreaType = 4 } end }
local Enums = { AreaType = { Raid = 4 } }
local AreaStageData = { getStage = function() return { RewardGold = 350 } end }
local Constants = { ItemId = { Orb = 2, Gold = 1 } }
local PlayerDataSchema = { areaKey = tostring }
local AreaStageStars = { grantEarnedStars = function() end }
local StageFirstClearReward = { grant = function() return {} end }
local AreaReward = { formatGrantedRewardIdsAttribute = function() return "" end }
local Orb = { getReqOrb = function() return 50 end, reconcileChargeOnLoad = function() end }
local RewardGrantUtil = {
 MinusItem = function(data, _, amount) if data.Orb < amount then return false end data.Orb -= amount return true end,
 AddItem = function(data, _, amount) data.Gold += amount end,
}
local PassProgress = { addRaidClearXp = function(data) data.Xp += 5 return nil, 5 end }
local flyGold = {}
local RewardFlyLedger = {
 capture = function(data) return data.Gold, data.Orb end,
 commit = function(data, id, _, goldBefore) flyGold[id] = data.Gold - goldBefore end,
}
local RewardRevealLedger = { grantReward = function(data, id) data.Gold += RewardData.getReward(id).RewardValue return true end }
local RaidSettlementRules = {
 hasSettled = function(ledger, id) return ledger[id] == true end,
 addSettled = function(ledger, id) ledger[id] = true end,
}
`;
const tests = `
local function profile()
 return { Account = { LastRaidDailyReset = 0, RaidDailyClaimedCount = 0, LastDailyReset = 123, DailyClaimedRewards = { ["101"] = 1 } }, RaidSettled = {}, Gold = 0, Orb = 1000, Xp = 0 }
end
local data = profile()
local day = 86400 * 100
for index, expected in {101, 101, 103, 0} do
 local result = RaidRewardService.applyGrant(data, 10001, 1, tostring(index), day)
 assert(result.DailyRewardId == expected, "daily step " .. index)
 assert(result.Gold == 350, "daily gold must not be double-counted as base gold")
 assert(flyGold["raid:" .. index] == 350, "fly keeps base gold separate from the daily bonus")
end
assert(data.Gold == 6400 and data.Orb == 800 and data.Xp == 20)
assert(data.Account.RaidDailyClaimedCount == 3)
assert(data.Account.LastDailyReset == 123 and data.Account.DailyClaimedRewards["101"] == 1, "normal daily isolated")
local duplicate = RaidRewardService.applyGrant(data, 10001, 1, "1", day)
assert(duplicate.AlreadyProcessed and data.Gold == 6400 and data.Orb == 800, "reconnect duplicate")
assert(RaidDailyReward.getClaimedCount(data, day + 86400) == 0, "UI midnight reset")
local nextDay = RaidRewardService.applyGrant(data, 10001, 1, "nextDay", day + 86400)
assert(nextDay.DailyRewardId == 101 and data.Account.RaidDailyClaimedCount == 1)
local poor = profile()
poor.Orb = 49
local shortage = RaidRewardService.applyGrant(poor, 10001, 1, "shortage", day)
assert(not shortage.OrbSpent and shortage.DailyRewardId == 0 and poor.Account.RaidDailyClaimedCount == 0)
assert(poor.Gold == 0 and poor.Orb == 49 and poor.Xp == 0)
local otherStage = RaidRewardService.applyGrant(data, 10002, 2, "otherStage", day + 86400)
assert(otherStage.DailyRewardId == 101 and data.Account.RaidDailyClaimedCount == 2, "shared across stages")
local attributes = {}
RaidRewardService.publishResult({ SetAttribute = function(_, key, value) attributes[key] = value end }, otherStage)
assert(attributes.StageClearDailyRewardId == 101, "result UI reward")
print("PASS raid daily rewards: same-ID steps, cap, UTC reset, duplicate, shortage, independent normal daily, cross-stage, result UI")
`;
const file = path.join(os.tmpdir(), `raid-daily-${process.pid}.luau`);
try {
  fs.writeFileSync(file, prelude + moduleSource('src/ReplicatedStorage/Shared/RaidDailyReward.luau', 'RaidDailyReward') + moduleSource('src/ServerScriptService/Services/RaidRewardService.luau', 'RaidRewardService') + tests);
  const result = cp.spawnSync(process.argv[2] || 'luau', [file], { stdio: 'inherit' });
  if (result.error) throw result.error;
  process.exitCode = result.status ?? 1;
} finally { fs.rmSync(file, { force: true }); }
