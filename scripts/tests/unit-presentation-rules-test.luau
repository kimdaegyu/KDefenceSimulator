local checked = 0
local function check(ok, message)
	checked += 1
	assert(ok, message)
end

check(Rules.generationAction(5, 5) == "accept", "current generation is accepted")
check(Rules.generationAction(6, 5) == "ignore", "previous generation is ignored")
check(Rules.generationAction(0, 5) == "hold", "early event waits for the match generation")

local items = {}
local dropped
items, dropped = Rules.upsertState(items, { Id = 1, Name = "Health", Value = 10 }, 2)
items, dropped = Rules.upsertState(items, { Id = 1, Name = "Health", Value = 4 }, 2)
check(#items == 1 and items[1].Value == 4 and dropped == 0, "state keeps the latest value")
items, dropped = Rules.upsertState(items, { Id = 2, Name = "Health", Value = 9 }, 2)
items, dropped = Rules.upsertState(items, { Id = 3, Name = "Health", Value = 8 }, 2)
check(#items == 2 and items[1].Id == 2 and dropped == 1, "state queue has a fixed cap")
check(#Rules.dropId(items, 2) == 1, "removed unit leaves the state queue")

check(Rules.shouldFlush(8, 0, 0.01, 8, 0.05) == true, "full batch flushes immediately")
check(Rules.shouldFlush(2, 0, 0.05, 8, 0.05) == true, "short batch flushes after the wait")
check(Rules.shouldFlush(2, 0, 0.01, 8, 0.05) == false, "short batch waits")

local removed = Rules.rememberRemoval({}, 7, 10, 2, 3)
removed = Rules.rememberRemoval(removed, 8, 10, 2, 3)
removed = Rules.rememberRemoval(removed, 9, 10, 2, 3)
check(Rules.removalTime(removed, 7, 10, 3) == nil, "removal memory has a fixed cap")
check(Rules.removalTime(removed, 9, 10, 3) == 10, "recent removal is remembered")
check(Rules.removalTime(removed, 9, 14, 3) == nil, "expired removal does not block a later id")

check(Rules.canStore(8, 10, 8, 48) == false, "per-type pool cap")
check(Rules.canStore(1, 48, 8, 48) == false, "total pool cap")
check(Rules.canStore(1, 1, 8, 48) == true, "pool has room")

local jobs = {
	{ Kind = "Spawn", NeedsClone = true, Id = 1 },
	{ Kind = "Spawn", NeedsClone = false, Id = 2 },
	{ Kind = "Spawn", NeedsClone = false, Id = 3 },
	{ Kind = "Warm", NeedsClone = true, Id = nil },
	{ Kind = "Spawn", NeedsClone = true, Id = 4 },
}
local take, rest = Rules.planFrame(jobs, { Creates = 1, Reuses = 4 })
check(#take == 3 and take[1].Id == 2 and take[2].Id == 3 and take[3].Id == 1, "reuses pass a clone and only one create runs")
check(#rest == 2 and rest[1].Kind == "Warm", "warm waits behind a spawn create")

local packed = Rules.pack("ok")
check(packed ~= nil and packed.Value == "ok", "small values are replicated")
check(Rules.pack(string.rep("x", 2001)) == nil, "oversized strings are not queued")
check(Rules.pack(nil).Clear == true, "clears survive a remote that drops nil")

print("OK " .. checked .. " presentation rule checks")
