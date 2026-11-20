local EnvironmentConfig = loadConfig()

local function check(value: boolean, message: string)
	assert(value, message)
end

local LIVE_UNIVERSE = 10551032928
local DEV_UNIVERSE = 10777446307
local LIVE_LOBBY = 115588437539618
local LIVE_GAME = 71376658886423
local DEV_LOBBY = 135907758151138
local DEV_GAME = 78100010045316
local SOURCE_GAME_PLACE = 74897592282765

local function use(universeId: number, isStudio: boolean, placeId: number)
	game.GameId = universeId
	game.PlaceId = placeId
	studio = isStudio
end

use(LIVE_UNIVERSE, false, LIVE_LOBBY)
check(EnvironmentConfig.GetEnvironment() == "LIVE", "published live lobby is LIVE")
check(EnvironmentConfig.IsLive() and not EnvironmentConfig.IsDev(), "live flags")
check(EnvironmentConfig.GetLobbyPlaceId() == LIVE_LOBBY, "live lobby place")
check(EnvironmentConfig.GetGamePlaceId() == LIVE_GAME, "live game place")
check(EnvironmentConfig.IsDestinationAllowed(LIVE_GAME), "live lobby may enter live game")
check(EnvironmentConfig.IsDestinationAllowed(LIVE_LOBBY), "live may return to live lobby")
check(not EnvironmentConfig.IsDestinationAllowed(DEV_GAME), "live cannot enter dev game")
check(not EnvironmentConfig.IsDestinationAllowed(DEV_LOBBY), "live cannot enter dev lobby")
check(not EnvironmentConfig.IsDestinationAllowed(SOURCE_GAME_PLACE), "source studio place is not a live destination")

use(LIVE_UNIVERSE, false, LIVE_GAME)
check(EnvironmentConfig.GetEnvironment() == "LIVE", "published live game is LIVE")

use(DEV_UNIVERSE, false, DEV_LOBBY)
check(EnvironmentConfig.GetEnvironment() == "DEV" and EnvironmentConfig.IsDev(), "published dev lobby is DEV")
check(EnvironmentConfig.GetLobbyPlaceId() == DEV_LOBBY and EnvironmentConfig.GetGamePlaceId() == DEV_GAME, "dev places")
check(EnvironmentConfig.IsDestinationAllowed(DEV_GAME) and EnvironmentConfig.IsDestinationAllowed(DEV_LOBBY), "dev destinations")
check(not EnvironmentConfig.IsDestinationAllowed(LIVE_GAME) and not EnvironmentConfig.IsDestinationAllowed(LIVE_LOBBY), "dev cannot enter live")

use(DEV_UNIVERSE, false, DEV_GAME)
check(EnvironmentConfig.GetEnvironment() == "DEV", "published dev game is DEV")

use(0, true, SOURCE_GAME_PLACE)
check(EnvironmentConfig.GetEnvironment() == "STUDIO", "unpublished studio play is STUDIO")
check(not EnvironmentConfig.IsLive() and not EnvironmentConfig.IsDev(), "studio is not live or dev")
check(EnvironmentConfig.GetLobbyPlaceId() == nil and EnvironmentConfig.GetGamePlaceId() == nil, "studio has no published places")
check(not EnvironmentConfig.IsDestinationAllowed(LIVE_LOBBY), "studio cannot teleport to live lobby")
check(not EnvironmentConfig.IsDestinationAllowed(LIVE_GAME), "studio cannot teleport to live game")
check(not EnvironmentConfig.IsDestinationAllowed(DEV_LOBBY) and not EnvironmentConfig.IsDestinationAllowed(DEV_GAME), "studio cannot teleport to dev")
check(not EnvironmentConfig.IsDestinationAllowed(SOURCE_GAME_PLACE), "studio place id is not a cross-place destination")
check(not EnvironmentConfig.AllowsPersistentWrites() and not EnvironmentConfig.AllowsOperations(), "studio does not get live operations")

use(98623438739756, true, SOURCE_GAME_PLACE)
check(EnvironmentConfig.GetEnvironment() == "STUDIO", "original universe opened in studio is not LIVE")
check(not EnvironmentConfig.IsDestinationAllowed(LIVE_GAME), "original studio universe cannot target live game")

use(SOURCE_GAME_PLACE, false, SOURCE_GAME_PLACE)
check(EnvironmentConfig.GetEnvironment() == "UNKNOWN", "published unknown universe is not LIVE")
check(EnvironmentConfig.GetLobbyPlaceId() == nil and EnvironmentConfig.GetGamePlaceId() == nil, "unknown universe does not borrow live places")
check(not EnvironmentConfig.IsDestinationAllowed(LIVE_LOBBY) and not EnvironmentConfig.IsDestinationAllowed(LIVE_GAME), "unknown universe cannot enter live")
check(not EnvironmentConfig.IsDestinationAllowed(DEV_GAME), "unknown universe cannot enter dev")
check(not EnvironmentConfig.AllowsPersistentWrites(), "unknown universe is not a live data target")

use(LIVE_UNIVERSE, true, LIVE_LOBBY)
check(EnvironmentConfig.GetEnvironment() == "LIVE", "studio opened on the live universe stays LIVE")
check(EnvironmentConfig.IsDestinationAllowed(LIVE_GAME), "live universe keeps its own game place")

use(DEV_UNIVERSE, true, DEV_GAME)
check(EnvironmentConfig.GetEnvironment() == "DEV", "studio opened on the dev universe stays DEV")

check(not EnvironmentConfig.IsDestinationAllowed(0) and not EnvironmentConfig.IsDestinationAllowed(-1), "blank destinations are rejected")

local emit = print
local lines = {}
function print(message: string)
	table.insert(lines, message)
end
local warnings = {}
function warn(message: string)
	table.insert(warnings, message)
end

use(LIVE_UNIVERSE, false, LIVE_LOBBY)
server = true
EnvironmentConfig.logServerIdentity()
EnvironmentConfig.logServerIdentity()
check(#lines == 1, "server identity is printed once")
check(string.find(lines[1], "Environment=LIVE", 1, true) ~= nil, "log names LIVE")
check(string.find(lines[1], "UniverseId=" .. tostring(LIVE_UNIVERSE), 1, true) ~= nil, "log names the live universe")
check(string.find(lines[1], "CurrentPlaceId=" .. tostring(LIVE_LOBBY), 1, true) ~= nil, "log names the current place")
check(string.find(lines[1], "LobbyPlaceId=" .. tostring(LIVE_LOBBY), 1, true) ~= nil, "log names the live lobby")
check(string.find(lines[1], "GamePlaceId=" .. tostring(LIVE_GAME), 1, true) ~= nil, "log names the live game")

use(DEV_UNIVERSE, false, DEV_GAME)
check(EnvironmentConfig.GetEnvironment() == "DEV", "dev detection still works after the log")
check(#lines == 1, "a second environment does not print again in the same server")

emit("environment-config: ok")
