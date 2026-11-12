-- Prepend LoadingPolicy.luau with its final `return LoadingPolicy` removed.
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

local mesh = { Id = "rbxassetid://1", Required = true, Kind = "Mesh" :: LoadingPolicy.ContentKind }
local portrait = { Id = "rbxassetid://2", Required = false, Kind = "Portrait" :: LoadingPolicy.ContentKind }
local sound = { Id = "rbxassetid://3", Required = false, Kind = "Sound" :: LoadingPolicy.ContentKind }
local animation = { Id = "rbxassetid://4", Required = true, Kind = "Animation" :: LoadingPolicy.ContentKind }

check(LoadingPolicy.isRequiredKind("Mesh"), "mesh is required kind")
check(not LoadingPolicy.isRequiredKind("Portrait"), "portrait is optional kind")
check(not LoadingPolicy.isRequiredKind("Sound"), "sound is optional kind")
check(not LoadingPolicy.isRequiredKind("LoadingArt"), "loading art is optional kind")

local deduped = LoadingPolicy.dedupeContent({
	{ Id = "rbxassetid://9", Required = false, Kind = "Portrait" },
	{ Id = "rbxassetid://9", Required = true, Kind = "Mesh" },
	{ Id = "rbxassetid://9", Required = false, Kind = "Sound" },
})
check(#deduped == 1 and deduped[1].Required and deduped[1].Kind == "Mesh", "duplicate content keeps the required kind")

local ids = {}
local seen = {}
LoadingPolicy.addUnique(ids, seen, 2)
LoadingPolicy.addUnique(ids, seen, 2)
LoadingPolicy.addUnique(ids, seen, 11)
check(#ids == 2 and ids[1] == 2 and ids[2] == 11, "unit ids are deduped")

local ready, missing = LoadingPolicy.replicationReady({ 2, 11 }, { ["2"] = true })
check(not ready and missing[1] == "11", "missing unit model is not replicated")
check(not LoadingPolicy.portraitSatisfiesModel(true, false), "portrait success does not satisfy the model")
check(LoadingPolicy.portraitSatisfiesModel(false, true), "model presence satisfies replication")

local success = LoadingPolicy.evaluatePreload({ mesh, portrait, sound }, {
	["rbxassetid://1"] = "Success",
	["rbxassetid://3"] = "Failure",
}, false)
check(success.Ok and success.Failed == 0, "optional sound failure still passes")

local contentFail = LoadingPolicy.evaluatePreload({ mesh, animation }, {
	["rbxassetid://1"] = "Success",
	["rbxassetid://4"] = "Failure",
}, false)
check(not contentFail.Ok and contentFail.Reason == "LD-CONTENT", "required failure blocks start")
check(contentFail.FailedIds[1] == "rbxassetid://4", "failed asset id is recorded")

local timedOut = LoadingPolicy.evaluatePreload({ mesh }, {
	["rbxassetid://1"] = "Success",
}, true)
check(not timedOut.Ok and timedOut.Reason == "LD-TIMEOUT", "timeout is not success")

local callReturned = LoadingPolicy.evaluatePreload({ mesh }, {}, false)
check(not callReturned.Ok and callReturned.Reason == "LD-CONTENT", "missing status is not success")

local claim = {
	EntryId = "entry-a",
	CurrentEntryId = "entry-a",
	MatchToken = 3,
	CurrentMatchToken = 3,
	PlayerUserId = 10,
	OwnerUserId = 10,
	AlreadyStarted = false,
	AlreadyFailed = false,
	ServerDataReady = true,
	ServerAreaReady = true,
	UnitsReplicated = true,
}
local approved, reason = LoadingPolicy.canApproveStart(claim)
check(approved and reason == "", "owner ready claim can approve")

claim.EntryId = "entry-old"
local stale = LoadingPolicy.canApproveStart(claim)
check(not stale, "stale entry is ignored")
claim.EntryId = "entry-a"
claim.PlayerUserId = 99
check(not LoadingPolicy.canApproveStart(claim), "other player cannot approve")
check(not LoadingPolicy.ownerMustReady(99, 10), "only the owner is required")
claim.PlayerUserId = 10
claim.ServerDataReady = false
check(not LoadingPolicy.canApproveStart(claim), "client ready does not bypass server data")
claim.ServerDataReady = true
claim.AlreadyStarted = true
check(not LoadingPolicy.canApproveStart(claim), "late ready after start is ignored")

check(LoadingPolicy.allowContentAttempt(1, 2) and LoadingPolicy.allowContentAttempt(2, 2), "two content attempts are allowed")
check(not LoadingPolicy.allowContentAttempt(3, 2), "third content attempt is blocked")
check(not LoadingPolicy.allowNewTravelRequest(true), "in-progress travel rejects a new request")
check(LoadingPolicy.allowNewTravelRequest(false), "finished travel can be requested again")

local code, message = LoadingPolicy.splitError("LD-SAVE|데이터 저장에 실패했습니다.")
check(code == "LD-SAVE" and message == "데이터 저장에 실패했습니다.", "error payload splits")
check(LoadingPolicy.streamingBlocksStart(true, false), "streaming timeout blocks start")
check(not LoadingPolicy.streamingBlocksStart(false, false), "streaming off does not block")

local budget = LoadingPolicy.documentOpenBudgetSeconds()
check(budget == 90, "document open budget is two finite passes")
check(budget > 30, "budget outlasts the old 30 second data wait")
check(budget < 600, "budget does not wait out the 10 minute lock")
check(LoadingPolicy.documentOpenBackoffSeconds(5, 1) == 15, "five attempts back off for 15 seconds")

local deadline = budget
check(LoadingPolicy.openFinishedInTime(31, deadline), "data ready after 30 seconds is still inside the budget")
check(not LoadingPolicy.openFinishedInTime(budget + 1, deadline), "data after the budget is not admitted")
check(not LoadingPolicy.openFinishedInTime(nil, deadline), "an unfinished open is not admitted")

check(LoadingPolicy.canAdmitOpenedData("Opened", true), "an opened document can be judged")
check(not LoadingPolicy.canAdmitOpenedData("Opened", false), "an open without data is not ready")
check(LoadingPolicy.dataFailureCode("Timeout", false) == "LD-DATA", "timeout is LD-DATA")
check(LoadingPolicy.dataFailureCode("Failed", false) == "LD-DATA", "explicit open failure is LD-DATA")
check(LoadingPolicy.dataFailureCode("Left", false) == "LD-DATA", "leaving during data wait is LD-DATA")
check(LoadingPolicy.dataFailureCode("Pending", false) == "LD-DATA", "pending data is not a new account")
check(LoadingPolicy.dataFailureCode("Opened", true) == nil, "opened data has no data-failure code")

check(not LoadingPolicy.canContinueEntry("entry-a", "entry-a", true, true), "a failed entry does not resume when data arrives late")
check(not LoadingPolicy.canContinueEntry("entry-old", "entry-a", false, true), "a stale entry does not resume")
check(not LoadingPolicy.canContinueEntry("entry-a", "entry-a", false, false), "a departed player does not resume")
check(LoadingPolicy.canContinueEntry("entry-a", "entry-a", false, true), "the current entry can continue")

local confirmedArea, confirmedStage = LoadingPolicy.resolveConfirmedEntry(6, 3, true, nil, 1, 1)
check(confirmedArea == 6 and confirmedStage == 3, "an allowed area 6 stage 3 stays unchanged")
confirmedArea, confirmedStage = LoadingPolicy.resolveConfirmedEntry(6, 3, false, 2, 1, 1)
check(confirmedArea == 6 and confirmedStage == 2, "a locked stage stays inside the open area")
confirmedArea, confirmedStage = LoadingPolicy.resolveConfirmedEntry(6, 3, false, nil, 1, 1)
check(confirmedArea == 1 and confirmedStage == 1, "a loaded profile whose area is locked uses the default entry")

local firstEntry = {
	Approved = true,
	Failed = false,
	EntryId = "entry-a",
	CurrentEntryId = "entry-a",
	OwnerUserId = 10,
	PlayerUserId = 10,
	PlayerPresent = true,
	AreaId = 1,
	Stage = 1,
}
check(LoadingPolicy.shouldRecordFirstStageEntry(firstEntry), "an approved area 1 stage 1 records the first entry")
firstEntry.Approved = false
check(not LoadingPolicy.shouldRecordFirstStageEntry(firstEntry), "a failed init before approval does not record")
firstEntry.Approved = true
firstEntry.AreaId = 6
firstEntry.Stage = 3
check(not LoadingPolicy.shouldRecordFirstStageEntry(firstEntry), "an approved area 6 stage 3 does not record the first-entry flag")
firstEntry.AreaId = 1
firstEntry.Stage = 1
firstEntry.Failed = true
check(not LoadingPolicy.shouldRecordFirstStageEntry(firstEntry), "a failed entry does not record")
firstEntry.Failed = false
firstEntry.PlayerPresent = false
check(not LoadingPolicy.shouldRecordFirstStageEntry(firstEntry), "a departed owner does not record")
firstEntry.PlayerPresent = true
firstEntry.EntryId = "entry-old"
check(not LoadingPolicy.shouldRecordFirstStageEntry(firstEntry), "a late entry id does not record")

check(not LoadingPolicy.assetNeedsFetch("Success"), "success does not need another fetch")
check(LoadingPolicy.assetNeedsFetch("None"), "none still needs a fetch")
check(LoadingPolicy.assetNeedsFetch("Failure"), "failure needs a retry fetch")
local urls = LoadingPolicy.dedupeAssetUrls({ "rbxassetid://1", "", "rbxassetid://1", "rbxassetid://2" })
check(#urls == 2 and urls[1] == "rbxassetid://1" and urls[2] == "rbxassetid://2", "asset urls are deduped")
check(LoadingPolicy.backgroundDecision("") == "skip", "an empty area background is not required")
check(LoadingPolicy.backgroundDecision("rbxassetid://121617017382856") == "load", "a numeric area background is loaded")
check(LoadingPolicy.backgroundDecision("rbxassetid://0") == "invalid", "a zero background is not a loadable asset")
check(LoadingPolicy.backgroundDecision("folder/name") == "invalid", "a non-asset background is invalid")
check(LoadingPolicy.imageLoadStatus("Failure", "", false) == "None", "string fetch failure alone is not a final image failure")
check(LoadingPolicy.imageLoadStatus("Failure", "Failure", false) == "Failure", "callback failure rejects the image")
check(LoadingPolicy.imageLoadStatus("Failure", "Failure", true) == "Success", "a loaded image label counts as success")
check(LoadingPolicy.imageLoadStatus("None", "Success", false) == "Success", "callback success counts as success")
check(LoadingPolicy.imageLoadStatus("Success", "", false) == "Success", "fetch success counts as success")
check(LoadingPolicy.imageLoadStatus("Loading", "", false) == "Loading", "an in-progress image stays loading")

if failures > 0 then
	print(`LoadingPolicy tests failed: {failures} failed, {passed} passed`)
	return
end

print(`LoadingPolicy tests passed: {passed}`)
