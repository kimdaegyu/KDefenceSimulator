--!strict
--[[
	LoadingArt
	역할: 로딩 화면 배경·로고의 Roblox Asset ID.

	배경은 장소마다 따로 둡니다. 아틀라스에 넣지 않습니다.
	이 모듈이 로딩 배경 ID의 단일 원본입니다.
	  - Lobby Place: 138683463612608
	  - Game Place: 123233057519101
	로고: 117667257392870. 1024×512 투명 PNG.
	ID가 비어 있으면 단색 배경과 문구만으로 로딩이 진행됩니다.
]]

local StarterPlayer = game:GetService("StarterPlayer")

local Constants = require(script.Parent:WaitForChild("Constants"))

local LoadingArt = {
	LobbyBackgroundImage = "138683463612608",
	GameBackgroundImage = "123233057519101",
	LogoImage = "77745826127860" --"117667257392870",
}

function LoadingArt.getBackgroundImageForPlace(placeName: string): string
	if placeName == "Game" then
		return LoadingArt.GameBackgroundImage
	end
	return LoadingArt.LobbyBackgroundImage
end

function LoadingArt.getBackgroundImage(): string
	if game.PlaceId == Constants.PlaceId.Game then
		return LoadingArt.GameBackgroundImage
	end
	if game.PlaceId == Constants.PlaceId.Lobby then
		return LoadingArt.LobbyBackgroundImage
	end

	local scripts = StarterPlayer:FindFirstChild("StarterPlayerScripts")
	if scripts ~= nil and scripts:FindFirstChild("Client") ~= nil then
		return LoadingArt.GameBackgroundImage
	end
	return LoadingArt.LobbyBackgroundImage
end

return LoadingArt
