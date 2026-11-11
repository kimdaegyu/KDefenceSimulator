local function check(condition, label)
	assert(condition, label)
end

local rules = loadRules()

local function notice(id, sortOrder, date, enabled, autoPopup, minTier)
	return {
		Id = id,
		Version = "1.0.0",
		Date = date,
		TitleKey = "Notification.Title." .. tostring(id),
		BodyKey = "Notification.Body." .. tostring(id),
		Enabled = enabled,
		SortOrder = sortOrder,
		AutoPopup = autoPopup,
		MinTowerTier = minTier,
	}
end

local launch = notice(1, 100, "2026-11-10", true, true, 3)
local older = notice(2, 90, "2026-11-01", true, true, 3)
local sameDay = notice(3, 90, "2026-11-01", true, true, 3)
local manualOnly = notice(4, 200, "2026-12-01", true, false, 1)
local hidden = notice(5, 300, "2026-12-02", false, true, 1)
local lowTier = notice(6, 150, "2026-11-11", true, true, 1)
local rows = { launch, older, sameDay, manualOnly, hidden, lowTier }

local sorted = rules.sortNewest(rows)
check(sorted[1].Id == 5, "disabled still sorts by the shared order")
check(sorted[2].Id == 4, "higher SortOrder comes first")
check(sorted[3].Id == 6, "next SortOrder")
check(sorted[4].Id == 1, "launch follows its SortOrder")
check(sorted[5].Id == 3 and sorted[6].Id == 2, "same sort and date uses higher Id")

local enabled = rules.enabledNotices(rows)
check(enabled[1].Id == 4, "manual notice stays in the visible list")
check(rules.findNotice(enabled, 5) == nil, "disabled notice is hidden")

local tierTwo = rules.autoCandidates(rows, 2, {})
check(#tierTwo == 1 and tierTwo[1].Id == 6, "tier 1-2 only receives notices whose minimum they meet")
check(rules.firstAutoNotice(rows, 2, {}) ~= nil and rules.firstAutoNotice(rows, 2, {}).Id == 6, "tier 2 auto chooses its only candidate")
check(rules.firstAutoNotice({ launch }, 2, {}) == nil, "launch minimum tier 3 does not auto-open at tier 2")

local tierThree = rules.autoCandidates(rows, 3, {})
check(tierThree[1].Id == 6, "newest eligible auto notice is first")
check(tierThree[2].Id == 1, "launch is the next auto notice")
check(#tierThree == 4, "manual and disabled notices are not auto candidates")

local shown = { ["1"] = true }
local afterShown = rules.autoCandidates(rows, 3, shown)
check(rules.findNotice(afterShown, 1) == nil, "shown id is not an auto candidate")
check(rules.firstAutoNotice(rows, 3, shown).Id == 6, "next entry chooses the next unshown notice")
check(rules.isShown(shown, 1) and not rules.isShown(shown, 2), "shown map is keyed by id text")

local entry = rules.candidateIdSet(rows, 3, {})
check(entry[1] == true and entry[2] == true and entry[4] ~= true, "session candidates keep every unshown auto notice")
check(not rules.shouldConfirm(false, 1, entry), "manual open does not confirm")
check(rules.shouldConfirm(true, 1, entry), "auto open can confirm a session candidate")
check(not rules.shouldConfirm(true, 4, entry), "a tab outside the session candidates is not confirmed")

local function decide(id, tier, shownMap, session, ready)
	return rules.evaluateAck(id, rows, tier, shownMap, session, ready)
end

check(decide("1", 3, {}, entry, true).Reason == "invalid-id", "string id is rejected")
check(decide(0, 3, {}, entry, true).Reason == "invalid-id", "non-positive id is rejected")
check(decide(1, 3, {}, nil, false).Reason == "profile-not-ready", "profile failure does not accept")
check(decide(4, 3, {}, entry, true).Reason == "not-in-session", "notice outside this entry is rejected")
check(decide(1, 3, {}, entry, true).Action == "accept", "displayed launch notice is accepted")
check(decide(1, 2, {}, { [1] = true }, true).Reason == "tier", "tier drop below the minimum is rejected")
check(decide(5, 3, {}, { [5] = true }, true).Reason == "disabled", "disabled notice is rejected")
check(decide(4, 3, {}, { [4] = true }, true).Reason == "not-auto", "manual-only notice is rejected")
check(decide(99, 3, {}, { [99] = true }, true).Reason == "missing", "unknown id is rejected")
check(decide(1, 3, shown, entry, true).Action == "duplicate", "repeating a saved id is idempotent")

local kept, allowed = rules.allowRate({}, 10, 2, 10)
check(allowed and #kept == 1, "first confirmation is allowed")
kept, allowed = rules.allowRate(kept, 11, 2, 10)
check(allowed and #kept == 2, "second confirmation is allowed")
local limited, blocked = rules.allowRate(kept, 12, 2, 10)
check((not blocked) and #limited == 2, "rate limit keeps the profile unchanged")
local expired, again = rules.allowRate(limited, 22, 2, 10)
check(again and #expired == 1, "old confirmations leave the window")

check(rules.formatBody("a\\n\\nb") == "a\n\nb", "notice body converts literal backslash-n")
check(rules.formatBody("plain") == "plain", "body without breaks stays intact")
check(rules.textReady("Notification.Launch.Body", "Hello") , "translated body is ready")
check(not rules.textReady("Notification.Launch.Body", "Notification.Launch.Body"), "unresolved key is not ready")
check(not rules.textReady("Notification.Launch.Title", ""), "empty text is not ready")

local relaunch = table.clone(shown)
check(rules.firstAutoNotice({ launch }, 3, relaunch) == nil, "editing or re-enabling the same id does not auto-open again")
local fresh = notice(7, 400, "2026-12-03", true, true, 3)
check(rules.firstAutoNotice({ launch, fresh }, 3, shown).Id == 7, "a new id auto-opens once")

print("notification rules: ok")
