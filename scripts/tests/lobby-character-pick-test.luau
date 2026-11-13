-- Prepend LobbyCharacterPick.luau with its final `return LobbyCharacterPick` removed.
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

local hz = 1 / LobbyCharacterPick.PollIntervalSeconds
check(hz >= 10 and hz <= 20, "hover samples between 10 and 20 Hz")
check(LobbyCharacterPick.RayDistance >= 1000, "the pick ray reaches across the lobby")
check(
	LobbyCharacterPick.TouchFeedbackSeconds > 0 and LobbyCharacterPick.TouchFeedbackSeconds <= 0.3,
	"touch outline feedback is brief and is not a hold"
)
check(LobbyCharacterPick.HighlightName == "LobbyPlayerHoverHighlight", "one reused highlight name")
check(LobbyCharacterPick.FillTransparency == 1, "outline does not fill the character")
check(LobbyCharacterPick.OutlineTransparency == 0, "outline is opaque")
check(LobbyCharacterPick.DepthMode == "Occluded", "outline is hidden behind walls")
check(
	LobbyCharacterPick.OutlineRed == 255
		and LobbyCharacterPick.OutlineGreen == 255
		and LobbyCharacterPick.OutlineBlue == 255,
	"outline is white"
)

check(LobbyCharacterPick.insideViewport(0, 0, 100, 100), "viewport origin is inside")
check(LobbyCharacterPick.insideViewport(100, 100, 100, 100), "viewport far edge is inside")
check(not LobbyCharacterPick.insideViewport(-1, 10, 100, 100), "the topbar side is outside the viewport")
check(not LobbyCharacterPick.insideViewport(10, 101, 100, 100), "below the viewport is outside")

local slop = LobbyCharacterPick.TapSlopPixels
check(LobbyCharacterPick.isTap(20, 40, 20, 40), "a still touch is a tap")
check(LobbyCharacterPick.isTap(0, 0, slop, 0), "movement along the slop is still a tap")
check(not LobbyCharacterPick.isTap(0, 0, slop + 0.01, 0), "movement past the slop is a camera drag")
check(LobbyCharacterPick.isTap(5, 5, 5 + 10, 5 + 10), "a short diagonal is still a tap")
check(not LobbyCharacterPick.isTap(0, 0, slop, slop), "a long diagonal is a drag")
check(
	LobbyCharacterPick.TouchTapSlopPixels > LobbyCharacterPick.TapSlopPixels,
	"a finger tap allows more jitter than a mouse click"
)
check(
	LobbyCharacterPick.isTap(0, 0, 24, 0, LobbyCharacterPick.TouchTapSlopPixels),
	"a short finger shift is still a tap"
)
check(
	not LobbyCharacterPick.isTap(0, 0, LobbyCharacterPick.TouchTapSlopPixels + 1, 0, LobbyCharacterPick.TouchTapSlopPixels),
	"a swipe past the finger slop is a drag"
)
check(not LobbyCharacterPick.countsAsGameGui({ "TouchControlFrame", "TouchGui" }), "the full-screen touch catcher is not a game gui")
check(
	not LobbyCharacterPick.countsAsGameGui({ "DynamicThumbstickFrame", "TouchControlFrame", "TouchGui" }),
	"the thumbstick layer is not a game gui"
)
check(
	LobbyCharacterPick.countsAsGameGui({ "JumpButton", "TouchControlFrame", "TouchGui" }),
	"the jump button still blocks a character tap"
)
check(
	LobbyCharacterPick.countsAsGameGui({ "LobbyPlayerProfile", "MainDeckScreenGui" }),
	"the profile panel still blocks a character tap"
)

check(LobbyCharacterPick.userIdFromChain({}) == nil, "a miss selects nobody")
check(
	LobbyCharacterPick.userIdFromChain({ { UserId = nil }, { UserId = nil } }) == nil,
	"npcs and props select nobody"
)
check(
	LobbyCharacterPick.userIdFromChain({ { UserId = nil }, { UserId = 42 } }) == 42,
	"an accessory or piece of equipment resolves to its player"
)
check(
	LobbyCharacterPick.userIdFromChain({ { UserId = 42 }, { UserId = 7 } }) == 42,
	"the nearest player model wins when characters overlap in the hierarchy"
)

check(LobbyCharacterPick.classify(nil, 7) == "None", "empty space is not a target")
check(LobbyCharacterPick.classify(7, 7) == "Self", "the local character is not a target")
check(LobbyCharacterPick.classify(42, 7) == "Other", "another player is a target")

local clearLabel = {
	IsButton = false,
	Active = false,
	BackgroundTransparency = 1,
	HasImage = false,
	ImageTransparency = 1,
}
local button = {
	IsButton = true,
	Active = true,
	BackgroundTransparency = 1,
	HasImage = false,
	ImageTransparency = 1,
}
check(not LobbyCharacterPick.guiBlocks({}), "empty gui space does not block")
check(not LobbyCharacterPick.guiBlocks({ clearLabel }), "a transparent label does not block")
check(LobbyCharacterPick.guiBlocks({ clearLabel, button }), "a button behind a label still blocks")
check(
	not LobbyCharacterPick.guiSampleBlocks({
		IsButton = false,
		Active = true,
		BackgroundTransparency = 1,
		HasImage = false,
		ImageTransparency = 1,
	}),
	"a transparent active frame does not block a world tap"
)
check(not LobbyCharacterPick.touchAlternateWins("Other", 10, "Other", 4), "the first player hit stays")
check(not LobbyCharacterPick.touchAlternateWins("Self", 5, "Other", 30), "the local body is not clicked through")
check(LobbyCharacterPick.touchAlternateWins("Miss", 0, "Other", 20), "a missed touch ray may use another coordinate space")
check(
	LobbyCharacterPick.touchAlternateWins("World", 40, "Other", 20),
	"a player in front of a stray surface is the target"
)
check(
	not LobbyCharacterPick.touchAlternateWins("World", 10, "Other", 30),
	"a player behind the ground is not the target"
)
check(not LobbyCharacterPick.touchAlternateWins("Miss", 0, "World", 10), "ground in another coordinate space selects nobody")
check(
	LobbyCharacterPick.guiSampleBlocks({
		IsButton = false,
		Active = false,
		BackgroundTransparency = 0.04,
		HasImage = false,
		ImageTransparency = 1,
	}),
	"an opaque panel blocks the character behind it"
)
check(
	LobbyCharacterPick.guiSampleBlocks({
		IsButton = false,
		Active = false,
		BackgroundTransparency = 1,
		HasImage = true,
		ImageTransparency = 0,
	}),
	"a visible image blocks the character behind it"
)
check(
	not LobbyCharacterPick.guiSampleBlocks({
		IsButton = false,
		Active = false,
		BackgroundTransparency = 1,
		HasImage = true,
		ImageTransparency = 1,
	}),
	"a fully transparent image does not block"
)

if failures > 0 then
	error(`lobby-character-pick: {failures} failed, {passed} passed`)
end
print(`lobby-character-pick: {passed} passed`)
