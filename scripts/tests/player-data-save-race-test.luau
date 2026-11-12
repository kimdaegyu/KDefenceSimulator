-- Models the session-lock UpdateAsync contract used by Document:Save.
-- This file is the mock, not the Roblox engine. A pass does not prove live ordering.

local passed = 0
local failed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
	else
		failed += 1
		print("FAIL " .. message)
	end
end

local function beginWrite(disk, cache, lockId)
	if disk.lock ~= nil and disk.lock ~= lockId then
		return { Kind = "Abort" }
	end
	return { Kind = "Ready", Seen = disk.version, Gold = cache.gold, LockId = lockId }
end

local function finishWrite(disk, cache, attempt)
	if attempt.Kind == "Abort" then
		return "aborted"
	end
	if disk.version ~= attempt.Seen then
		return finishWrite(disk, cache, beginWrite(disk, cache, attempt.LockId))
	end
	disk.version += 1
	disk.gold = attempt.Gold
	disk.lock = attempt.LockId
	return "ok"
end

local cache = { gold = 10 }
local disk = { version = 1, gold = 10, lock = "server-a" }
local autosave = beginWrite(disk, cache, "server-a")
check(autosave.Gold == 10, "autosave observed the cache before the reward")
cache.gold = 25
local immediate = beginWrite(disk, cache, "server-a")
check(finishWrite(disk, cache, immediate) == "ok" and disk.gold == 25, "the immediate save commits the newest cache first")
check(finishWrite(disk, cache, autosave) == "ok" and disk.gold == 25, "the late autosave reads again instead of restoring the old value")

cache.gold = 30
local second = beginWrite(disk, cache, "server-a")
cache.gold = 31
local third = beginWrite(disk, cache, "server-a")
check(finishWrite(disk, cache, third) == "ok", "the later save can commit first")
check(finishWrite(disk, cache, second) == "ok" and disk.gold == 31, "the earlier save does not overwrite the newer cache")

local stolen = { version = 4, gold = 40, lock = "server-b" }
local late = beginWrite(stolen, { gold = 1 }, "server-a")
check(finishWrite(stolen, { gold = 1 }, late) == "aborted" and stolen.gold == 40 and stolen.lock == "server-b", "a stolen lock cancels the late write")

local closing = { version = 1, gold = 5, lock = "server-a" }
local owned = { gold = 9 }
local attempt = beginWrite(closing, owned, "server-a")
check(finishWrite(closing, owned, attempt) == "ok" and closing.gold == 9, "the latest cache is what gets written")

print(string.format("player-data-save-race: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("player-data-save-race failed")
end
