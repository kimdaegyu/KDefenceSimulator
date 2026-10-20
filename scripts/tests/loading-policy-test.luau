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

if failures > 0 then
	print(`LoadingPolicy tests failed: {failures} failed, {passed} passed`)
	return
end

print(`LoadingPolicy tests passed: {passed}`)
