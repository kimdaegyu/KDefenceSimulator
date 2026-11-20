--!strict
--[[
	EnvironmentConfig
	역할: 실행 중인 Experience 의 UniverseId(game.GameId)로 LIVE / DEV 를 정합니다.

	환경은 서버와 클라이언트가 각자 DataModel 의 GameId 만 읽습니다.
	리모트, TeleportData, 플레이어 속성은 환경이나 목적지를 바꾸지 못합니다.
	등록되지 않은 Universe 는 LIVE 로 바꾸지 않습니다.
	Studio 에서 원본 개발 Place 를 직접 실행하면 STUDIO 이며, LIVE/DEV Place 로 이동하지 않습니다.
]]

local RunService = game:GetService("RunService")

local LIVE_UNIVERSE_ID = 10551032928
local DEV_UNIVERSE_ID = 10777446307

local PLACES: { [string]: { Lobby: number, Game: number } } = {
	LIVE = {
		Lobby = 115588437539618,
		Game = 71376658886423,
	},
	DEV = {
		Lobby = 135907758151138,
		Game = 78100010045316,
	},
}

export type EnvironmentName = "LIVE" | "DEV" | "STUDIO" | "UNKNOWN"

local EnvironmentConfig = {}

local identityLogged = false

local function universeId(): number
	local id = game.GameId
	if typeof(id) ~= "number" or id ~= math.floor(id) or id < 0 then
		return 0
	end
	return id
end

local function inStudio(): boolean
	local ok, value = pcall(function()
		return RunService:IsStudio()
	end)
	return ok and value == true
end

function EnvironmentConfig.GetUniverseId(): number
	return universeId()
end

function EnvironmentConfig.GetEnvironment(): EnvironmentName
	local id = universeId()
	if id == LIVE_UNIVERSE_ID then
		return "LIVE"
	end
	if id == DEV_UNIVERSE_ID then
		return "DEV"
	end
	if inStudio() then
		return "STUDIO"
	end
	return "UNKNOWN"
end

function EnvironmentConfig.IsLive(): boolean
	return EnvironmentConfig.GetEnvironment() == "LIVE"
end

function EnvironmentConfig.IsDev(): boolean
	return EnvironmentConfig.GetEnvironment() == "DEV"
end

function EnvironmentConfig.IsStudioLocal(): boolean
	return EnvironmentConfig.GetEnvironment() == "STUDIO"
end

local function placesFor(environment: EnvironmentName): { Lobby: number, Game: number }?
	if environment ~= "LIVE" and environment ~= "DEV" then
		return nil
	end
	return PLACES[environment]
end

function EnvironmentConfig.GetLobbyPlaceId(): number?
	local places = placesFor(EnvironmentConfig.GetEnvironment())
	if places == nil then
		return nil
	end
	return places.Lobby
end

function EnvironmentConfig.GetGamePlaceId(): number?
	local places = placesFor(EnvironmentConfig.GetEnvironment())
	if places == nil then
		return nil
	end
	return places.Game
end

-- 서버 이동 전용. 현재 환경의 Lobby/Game 만 허용하고, 다른 환경의 Place 는 거부합니다.
function EnvironmentConfig.IsDestinationAllowed(placeId: number): boolean
	if typeof(placeId) ~= "number" or placeId <= 0 or placeId ~= math.floor(placeId) then
		return false
	end
	local places = placesFor(EnvironmentConfig.GetEnvironment())
	if places == nil then
		return false
	end
	return placeId == places.Lobby or placeId == places.Game
end

-- LIVE 와 DEV 만 이 Experience 의 DataStore 에 저장합니다. 이름은 환경마다 바꾸지 않습니다.
-- Roblox 가 Universe 단위로 저장소를 나누므로 DEV 기록이 LIVE 저장소로 들어가지 않습니다.
function EnvironmentConfig.AllowsPersistentWrites(): boolean
	local environment = EnvironmentConfig.GetEnvironment()
	return environment == "LIVE" or environment == "DEV"
end

function EnvironmentConfig.AllowsOperations(): boolean
	return EnvironmentConfig.AllowsPersistentWrites()
end

function EnvironmentConfig.logServerIdentity()
	if identityLogged then
		return
	end
	local ok, isServer = pcall(function()
		return RunService:IsServer()
	end)
	if not ok or isServer ~= true then
		return
	end
	identityLogged = true
	local environment = EnvironmentConfig.GetEnvironment()
	local lobbyPlaceId = EnvironmentConfig.GetLobbyPlaceId()
	local gamePlaceId = EnvironmentConfig.GetGamePlaceId()
	print(string.format(
		"[Environment] Environment=%s UniverseId=%s CurrentPlaceId=%s LobbyPlaceId=%s GamePlaceId=%s",
		environment,
		tostring(universeId()),
		tostring(game.PlaceId),
		if lobbyPlaceId ~= nil then tostring(lobbyPlaceId) else "none",
		if gamePlaceId ~= nil then tostring(gamePlaceId) else "none"
	))
	if environment == "STUDIO" then
		print("[Environment] Studio local test. Place teleport to LIVE/DEV is blocked. Data stays in this Studio universe.")
	elseif environment == "UNKNOWN" then
		warn("[Environment] Unknown UniverseId. LIVE fallback, place teleport, and cross-experience access are blocked.")
	end
end

return EnvironmentConfig
