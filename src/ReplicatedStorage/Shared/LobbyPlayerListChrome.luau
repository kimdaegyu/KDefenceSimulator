--!strict
--[[
	LobbyPlayerListChrome (Shared)
	역할: Lobby 유저리스트의 접힘/펼침 표시 결정과 스크롤 복원.
	      UI 인스턴스를 만들지 않아 scripts/tests 에서 그대로 검증합니다.

	expanded 는 클라이언트 로컬 상태입니다. 데이터 갱신·입퇴장은 이 값을 바꾸지 않고,
	접힌 동안에는 프로필을 다시 열지 않습니다.
]]

export type ChromeState = {
	Expanded: boolean,
	ProfileOpen: boolean,
	ScrollY: number,
}

export type Visibility = {
	ShowToggle: boolean,
	ShowList: boolean,
	ShowProfile: boolean,
}

local LobbyPlayerListChrome = {}

function LobbyPlayerListChrome.create(): ChromeState
	return {
		Expanded = false,
		ProfileOpen = false,
		ScrollY = 0,
	}
end

-- 다시 펼쳐도 프로필은 자동으로 열지 않습니다.
function LobbyPlayerListChrome.expand(state: ChromeState): ChromeState
	return {
		Expanded = true,
		ProfileOpen = false,
		ScrollY = state.ScrollY,
	}
end

function LobbyPlayerListChrome.rememberScroll(state: ChromeState, scrollY: number): ChromeState
	return {
		Expanded = state.Expanded,
		ProfileOpen = state.ProfileOpen,
		ScrollY = scrollY,
	}
end

function LobbyPlayerListChrome.collapse(state: ChromeState, scrollY: number): ChromeState
	return {
		Expanded = false,
		ProfileOpen = false,
		ScrollY = scrollY,
	}
end

function LobbyPlayerListChrome.openProfile(state: ChromeState): ChromeState
	if not state.Expanded then
		return state
	end
	return {
		Expanded = true,
		ProfileOpen = true,
		ScrollY = state.ScrollY,
	}
end

function LobbyPlayerListChrome.closeProfile(state: ChromeState): ChromeState
	return {
		Expanded = state.Expanded,
		ProfileOpen = false,
		ScrollY = state.ScrollY,
	}
end

-- 공개 스냅샷·입퇴장 알림은 펼침 상태를 유지합니다. 접혀 있으면 선택도 다시 열지 않습니다.
function LobbyPlayerListChrome.onDirectoryUpdate(state: ChromeState): ChromeState
	if state.Expanded then
		return state
	end
	return {
		Expanded = false,
		ProfileOpen = false,
		ScrollY = state.ScrollY,
	}
end

function LobbyPlayerListChrome.visibility(
	state: ChromeState,
	blocked: boolean,
	replaceMode: boolean
): Visibility
	if blocked then
		return { ShowToggle = false, ShowList = false, ShowProfile = false }
	end
	if not state.Expanded then
		return { ShowToggle = true, ShowList = false, ShowProfile = false }
	end
	local profileOpen = state.ProfileOpen
	return {
		ShowToggle = false,
		ShowList = not (replaceMode and profileOpen),
		ShowProfile = profileOpen,
	}
end

function LobbyPlayerListChrome.clampScroll(y: number, contentHeight: number, windowHeight: number): number
	return math.clamp(y, 0, math.max(0, contentHeight - windowHeight))
end

-- 기준 행이 아직 있으면 그 행으로, 없으면 기억한 픽셀을 유효 범위로 되돌립니다.
function LobbyPlayerListChrome.resolveScroll(
	savedY: number,
	anchorIndex: number?,
	anchorOffset: number,
	rowHeight: number,
	rowCount: number,
	windowHeight: number
): number
	local contentHeight = rowCount * rowHeight + 2
	local y = savedY
	if anchorIndex ~= nil and anchorIndex >= 1 and anchorIndex <= rowCount then
		y = (anchorIndex - 1) * rowHeight + anchorOffset
	end
	return LobbyPlayerListChrome.clampScroll(y, contentHeight, windowHeight)
end

return LobbyPlayerListChrome
