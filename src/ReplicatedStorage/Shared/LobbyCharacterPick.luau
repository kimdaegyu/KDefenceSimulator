--!strict
--[[
	LobbyCharacterPick (Shared)
	역할: Lobby 에서 다른 유저 캐릭터를 고르는 판정.
	      인스턴스와 입력 장치를 만들지 않아 scripts/tests 에서 그대로 검증합니다.

	레이캐스트가 가까운 표면에서 멈추므로, 벽·NPC·소품 뒤의 유저는 이 모듈까지 오지 않습니다.
	액세서리와 장비는 캐릭터 Model 의 자식이라, 조상 중에서 첫 Player 캐릭터를 그 유저로 봅니다.
]]

export type PickKind = "None" | "Self" | "Other"
export type TouchRayKind = "Miss" | "Self" | "World" | "Other"

export type ChainNode = {
	UserId: number?,
}

export type GuiSample = {
	IsButton: boolean,
	Active: boolean,
	BackgroundTransparency: number,
	HasImage: boolean,
	ImageTransparency: number,
}

local LobbyCharacterPick = {}

-- 10~20Hz. 커서가 가만히 있어도 캐릭터와 카메라가 움직이므로 이 간격으로 한 번만 레이를 쏩니다.
LobbyCharacterPick.PollIntervalSeconds = 1 / 15
-- 이보다 멀리 움직인 터치는 카메라 드래그입니다. 프로필을 열지 않습니다.
LobbyCharacterPick.TapSlopPixels = 16
-- 손가락은 가만히 있어도 흔들리고, 로비 기본 카메라는 탭 중에도 조금 돌아갑니다.
LobbyCharacterPick.TouchTapSlopPixels = 64
LobbyCharacterPick.RayDistance = 2000
-- 탭이 아주 짧아도 외곽선이 한 박자 보이도록 하는 시간입니다. 누르고 있어야 열리는 지연이 아닙니다.
LobbyCharacterPick.TouchFeedbackSeconds = 0.15

LobbyCharacterPick.HighlightName = "LobbyPlayerHoverHighlight"
LobbyCharacterPick.OutlineRed = 255
LobbyCharacterPick.OutlineGreen = 255
LobbyCharacterPick.OutlineBlue = 255
LobbyCharacterPick.FillTransparency = 1
LobbyCharacterPick.OutlineTransparency = 0
LobbyCharacterPick.DepthMode = "Occluded"

function LobbyCharacterPick.insideViewport(x: number, y: number, width: number, height: number): boolean
	return x >= 0 and y >= 0 and x <= width and y <= height
end

function LobbyCharacterPick.isTap(
	startX: number,
	startY: number,
	endX: number,
	endY: number,
	slopPixels: number?
): boolean
	local dx = endX - startX
	local dy = endY - startY
	local slop = if slopPixels ~= nil then slopPixels else LobbyCharacterPick.TapSlopPixels
	return dx * dx + dy * dy <= slop * slop
end

-- 기본 이동 터치층(TouchGui)은 화면 전체를 덮지만 게임 GUI 가 아닙니다. 점프 버튼은 남깁니다.
function LobbyCharacterPick.countsAsGameGui(ancestorNames: { string }): boolean
	for _, name in ancestorNames do
		if name == "JumpButton" then
			return true
		end
		if name == "TouchGui" then
			return false
		end
	end
	return true
end

-- 히트 지점에서 루트로 올라간 순서입니다. 먼저 만나는 Player 캐릭터가 가장 가까운 모델입니다.
function LobbyCharacterPick.userIdFromChain(chain: { ChainNode }): number?
	for _, node in chain do
		if node.UserId ~= nil then
			return node.UserId
		end
	end
	return nil
end

function LobbyCharacterPick.classify(hitUserId: number?, localUserId: number): PickKind
	if hitUserId == nil then
		return "None"
	end
	if hitUserId == localUserId then
		return "Self"
	end
	return "Other"
end

-- 보이는 버튼·패널·이미지만 막습니다. Active 만 켜진 투명 프레임은 월드 탭을 삼키지 않습니다.
function LobbyCharacterPick.guiSampleBlocks(sample: GuiSample): boolean
	if sample.IsButton then
		return true
	end
	if sample.BackgroundTransparency < 1 then
		return true
	end
	return sample.HasImage and sample.ImageTransparency < 1
end

-- 첫 레이가 다른 유저를 맞히면 그 결과를 유지합니다. 자신이면 몸을 통과하지 않습니다.
-- 첫 레이가 빗나가면 다른 좌표계의 유저를 쓰고, 땅·NPC 를 맞히면 그보다 앞에 있는 유저만 씁니다.
function LobbyCharacterPick.touchAlternateWins(
	primaryKind: TouchRayKind,
	primaryDistance: number,
	alternateKind: TouchRayKind,
	alternateDistance: number
): boolean
	if alternateKind ~= "Other" or primaryKind == "Other" or primaryKind == "Self" then
		return false
	end
	if primaryKind == "Miss" then
		return true
	end
	return alternateDistance + 0.05 < primaryDistance
end

function LobbyCharacterPick.guiBlocks(samples: { GuiSample }): boolean
	for _, sample in samples do
		if LobbyCharacterPick.guiSampleBlocks(sample) then
			return true
		end
	end
	return false
end

return LobbyCharacterPick
