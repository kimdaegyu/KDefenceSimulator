-- PlayerDataSaveGate. Concatenated after the module return is removed.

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

local gate = PlayerDataSaveGate.new()
check(PlayerDataSaveGate.begin(gate) == "own" and gate.Saving == true, "the first save owns the write")
check(PlayerDataSaveGate.begin(gate) == "merge" and gate.Pending == true, "a second save while writing is merged")
PlayerDataSaveGate.note(gate)
check(PlayerDataSaveGate.afterWrite(gate, true) == "again", "a change during the write needs one follow-up")
check(PlayerDataSaveGate.afterWrite(gate, true) == "done" and gate.Completed == 1 and gate.Saving == false, "a quiet follow-up finishes the chain")

local hot = PlayerDataSaveGate.new()
PlayerDataSaveGate.begin(hot)
for _ = 1, PlayerDataSaveGate.maxChain() - 1 do
	hot.Pending = true
	check(PlayerDataSaveGate.afterWrite(hot, true) == "again", "changes inside the chain stay on the same save")
end
hot.Pending = true
check(PlayerDataSaveGate.afterWrite(hot, true) == "defer" and hot.Saving == false and hot.Pending == true, "the chain stops and remembers the newest change")
check(PlayerDataSaveGate.armDeferred(hot) == true and hot.Deferred == true and hot.Pending == false, "one deferred save is armed")
check(PlayerDataSaveGate.armDeferred(hot) == false, "the deferred save is not armed twice")
PlayerDataSaveGate.clearDeferred(hot)
check(PlayerDataSaveGate.begin(hot) == "own", "the deferred save can run after the chain yields")

local broken = PlayerDataSaveGate.new()
PlayerDataSaveGate.begin(broken)
broken.Pending = true
check(PlayerDataSaveGate.afterWrite(broken, false) == "fail" and broken.Saving == false and broken.Pending == false, "a failed write does not schedule another attempt")
check(PlayerDataSaveGate.armDeferred(broken) == false, "a failed write does not arm a follow-up")

local closing = PlayerDataSaveGate.new()
PlayerDataSaveGate.block(closing)
check(PlayerDataSaveGate.begin(closing) == "closed", "a session that is closing does not start another save")
closing.Pending = true
check(PlayerDataSaveGate.armDeferred(closing) == false, "a closing session does not keep a deferred save")

check(PlayerDataSaveGate.committedFloor(1, 4, false) == 1, "a failed write does not advance the committed revision")
check(PlayerDataSaveGate.committedFloor(1, 4, true) == 4, "a successful write includes the revision it started with")
check(PlayerDataSaveGate.committedFloor(6, 4, true) == 6, "a later commit is not moved backwards")
check(PlayerDataSaveGate.waitStatus(4, 4, 4, true, false, true, true, false) == "Saved", "saved only when the newest cache is committed")
check(PlayerDataSaveGate.waitStatus(4, 4, 5, false, false, false, false, false) == "Failed", "an older commit does not cover a newer cache")
check(PlayerDataSaveGate.waitStatus(3, 4, 4, true, false, false, true, false) == "Pending", "timeout while saving is not a failure")
check(PlayerDataSaveGate.waitStatus(3, 4, 4, false, true, false, true, false) == "Pending", "timeout while a deferred save remains is not a failure")
check(PlayerDataSaveGate.waitStatus(3, 4, 4, false, false, false, true, false) == "Failed", "timeout after the save has stopped is a failure")
check(PlayerDataSaveGate.waitStatus(3, 4, 4, false, false, false, false, true) == "Pending", "leaving before the commit is confirmed stays unresolved")
check(PlayerDataSaveGate.waitStatus(3, 4, 4, false, false, false, false, false) == "Failed", "an idle gap can start a save")
check(PlayerDataSaveGate.waitStatus(3, 4, 4, true, false, false, false, false) == "Pending", "an in-flight save stays pending before the deadline")

print(string.format("player-data-save-gate: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("player-data-save-gate failed")
end
