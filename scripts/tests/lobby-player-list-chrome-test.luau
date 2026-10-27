-- Prepend LobbyPlayerListChrome.luau with its final `return LobbyPlayerListChrome` removed.
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
		return
	end
	failures += 1
	print("FAIL " .. message)
end

local state = LobbyPlayerListChrome.create()
check(not state.Expanded and not state.ProfileOpen and state.ScrollY == 0, "a new lobby session starts collapsed")

local hidden = LobbyPlayerListChrome.visibility(state, true, false)
check(not hidden.ShowToggle and not hidden.ShowList and not hidden.ShowProfile, "a modal hides the collapsed button too")

state = LobbyPlayerListChrome.expand(state)
local opened = LobbyPlayerListChrome.visibility(state, false, false)
check(opened.ShowList and not opened.ShowToggle and not opened.ShowProfile, "expand shows only the list")

state = LobbyPlayerListChrome.openProfile(state)
local beside = LobbyPlayerListChrome.visibility(state, false, false)
check(beside.ShowList and beside.ShowProfile and not beside.ShowToggle, "a profile keeps the expanded list")
local replaced = LobbyPlayerListChrome.visibility(state, true, true)
check(not replaced.ShowList and not replaced.ShowProfile and not replaced.ShowToggle, "a modal hides both panels")
local narrow = LobbyPlayerListChrome.visibility(state, false, true)
check(not narrow.ShowList and narrow.ShowProfile, "a narrow screen replaces the list with the profile")

state = LobbyPlayerListChrome.closeProfile(state)
check(state.Expanded and not state.ProfileOpen, "closing the profile keeps the list expanded")
local listed = LobbyPlayerListChrome.visibility(state, false, true)
check(listed.ShowList and not listed.ShowProfile, "closing a narrow profile returns to the list")

state = LobbyPlayerListChrome.openProfile(state)
state = LobbyPlayerListChrome.collapse(state, 128)
check(not state.Expanded and not state.ProfileOpen and state.ScrollY == 128, "collapse clears the profile and remembers scroll")
local collapsed = LobbyPlayerListChrome.visibility(state, false, false)
check(collapsed.ShowToggle and not collapsed.ShowList and not collapsed.ShowProfile, "collapse shows only the players button")

-- clearSelection 의 비동기 갱신과 입퇴장이 목록을 다시 열지 않는지 확인합니다.
local raced = LobbyPlayerListChrome.onDirectoryUpdate(state)
check(not raced.Expanded and not raced.ProfileOpen and raced.ScrollY == 128, "a directory update while collapsed stays collapsed")
local afterRace = LobbyPlayerListChrome.visibility(raced, false, false)
check(afterRace.ShowToggle and not afterRace.ShowList and not afterRace.ShowProfile, "a late snapshot does not reopen the list")

local expandedAgain = LobbyPlayerListChrome.expand(raced)
check(expandedAgain.Expanded and not expandedAgain.ProfileOpen and expandedAgain.ScrollY == 128, "expanding again does not restore the profile")

local joined = LobbyPlayerListChrome.onDirectoryUpdate(expandedAgain)
check(joined.Expanded and joined.ScrollY == 128, "joining or leaving does not collapse an open list")

local blockedOpen = LobbyPlayerListChrome.visibility(joined, true, false)
check(not blockedOpen.ShowToggle and not blockedOpen.ShowList, "closing a modal does not change expanded, it only hides")
local restored = LobbyPlayerListChrome.visibility(joined, false, false)
check(restored.ShowList and not restored.ShowToggle, "leaving a modal restores the previous expanded list")

check(LobbyPlayerListChrome.openProfile(raced) == raced, "a profile cannot open while the list is collapsed")

check(LobbyPlayerListChrome.clampScroll(-20, 300, 100) == 0, "scroll does not go above the first row")
check(LobbyPlayerListChrome.clampScroll(400, 300, 100) == 200, "scroll clamps to the last row")
check(LobbyPlayerListChrome.clampScroll(40, 80, 100) == 0, "short content does not scroll")

local kept = LobbyPlayerListChrome.resolveScroll(10, 4, 6, 32, 10, 100)
check(kept == (3 * 32 + 6), "restoring keeps the anchored row: " .. tostring(kept))
local departed = LobbyPlayerListChrome.resolveScroll(500, nil, 0, 32, 3, 90)
check(departed == LobbyPlayerListChrome.clampScroll(500, 3 * 32 + 2, 90), "a missing anchor falls back to a clamped offset")
local shrunk = LobbyPlayerListChrome.resolveScroll(40, 9, 0, 32, 4, 100)
check(shrunk == LobbyPlayerListChrome.clampScroll(40, 4 * 32 + 2, 100), "an anchor past the new row count is dropped")

if failures > 0 then
	print(`LobbyPlayerListChrome tests failed: {failures} failed, {passed} passed`)
	return
end

print(`LobbyPlayerListChrome tests passed: {passed}`)
