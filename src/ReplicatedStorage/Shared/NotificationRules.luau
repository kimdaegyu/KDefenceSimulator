--!strict
--[[
	NotificationRules
	역할: 공지 정렬, 자동 표시 후보, 본문 줄바꿈, 표시 확인 판정.
	      프로필을 고치지 않고, 화면과 서버가 같은 규칙을 쓰게 합니다.
]]

export type Notice = {
	Id: number,
	Version: string,
	Date: string,
	TitleKey: string,
	BodyKey: string,
	Enabled: boolean,
	SortOrder: number,
	AutoPopup: boolean,
	MinTowerTier: number,
}

export type ShownMap = { [string]: boolean }

export type AckAction = "accept" | "duplicate" | "reject"

export type AckDecision = {
	Action: AckAction,
	Reason: string,
}

local NotificationRules = {}

NotificationRules.RATE_LIMIT = 6
NotificationRules.RATE_WINDOW_SEC = 10

local function compareNewest(left: Notice, right: Notice): boolean
	if left.SortOrder ~= right.SortOrder then
		return left.SortOrder > right.SortOrder
	end
	if left.Date ~= right.Date then
		return left.Date > right.Date
	end
	return left.Id > right.Id
end

function NotificationRules.formatBody(text: string): string
	return (string.gsub(text, "\\n", "\n"))
end

function NotificationRules.textReady(key: string, text: string): boolean
	return text ~= "" and text ~= key
end

function NotificationRules.isShown(shown: ShownMap?, id: number): boolean
	if shown == nil then
		return false
	end
	return shown[tostring(id)] == true
end

function NotificationRules.sortNewest(notices: { Notice }): { Notice }
	local copy: { Notice } = table.clone(notices)
	table.sort(copy, compareNewest)
	return copy
end

function NotificationRules.enabledNotices(notices: { Notice }): { Notice }
	local enabled: { Notice } = {}
	for _, notice in notices do
		if notice.Enabled then
			table.insert(enabled, notice)
		end
	end
	return NotificationRules.sortNewest(enabled)
end

function NotificationRules.isAutoCandidate(notice: Notice, towerTier: number, shown: ShownMap?): boolean
	if not notice.Enabled or not notice.AutoPopup then
		return false
	end
	if towerTier < notice.MinTowerTier then
		return false
	end
	return not NotificationRules.isShown(shown, notice.Id)
end

function NotificationRules.autoCandidates(notices: { Notice }, towerTier: number, shown: ShownMap?): { Notice }
	local candidates: { Notice } = {}
	for _, notice in notices do
		if NotificationRules.isAutoCandidate(notice, towerTier, shown) then
			table.insert(candidates, notice)
		end
	end
	return NotificationRules.sortNewest(candidates)
end

function NotificationRules.candidateIdSet(notices: { Notice }, towerTier: number, shown: ShownMap?): { [number]: boolean }
	local set: { [number]: boolean } = {}
	for _, notice in NotificationRules.autoCandidates(notices, towerTier, shown) do
		set[notice.Id] = true
	end
	return set
end

function NotificationRules.firstAutoNotice(notices: { Notice }, towerTier: number, shown: ShownMap?): Notice?
	local candidates = NotificationRules.autoCandidates(notices, towerTier, shown)
	return candidates[1]
end

function NotificationRules.findNotice(notices: { Notice }, id: number): Notice?
	for _, notice in notices do
		if notice.Id == id then
			return notice
		end
	end
	return nil
end

function NotificationRules.evaluateAck(
	id: unknown,
	notices: { Notice },
	towerTier: number,
	shown: ShownMap?,
	sessionCandidates: { [number]: boolean }?,
	sessionReady: boolean
): AckDecision
	if typeof(id) ~= "number" or id ~= math.floor(id) or id < 1 or id == math.huge then
		return { Action = "reject", Reason = "invalid-id" }
	end
	if NotificationRules.isShown(shown, id) then
		return { Action = "duplicate", Reason = "duplicate" }
	end
	if not sessionReady or sessionCandidates == nil then
		return { Action = "reject", Reason = "profile-not-ready" }
	end
	if sessionCandidates[id] ~= true then
		return { Action = "reject", Reason = "not-in-session" }
	end

	local notice = NotificationRules.findNotice(notices, id)
	if notice == nil then
		return { Action = "reject", Reason = "missing" }
	end
	if not notice.Enabled then
		return { Action = "reject", Reason = "disabled" }
	end
	if not notice.AutoPopup then
		return { Action = "reject", Reason = "not-auto" }
	end
	if towerTier < notice.MinTowerTier then
		return { Action = "reject", Reason = "tier" }
	end
	return { Action = "accept", Reason = "accept" }
end

-- 이번 창이 자동으로 열렸고, 그 공지를 실제로 그릴 수 있을 때만 서버에 확인을 보냅니다.
function NotificationRules.shouldConfirm(openedByAuto: boolean, id: number, sessionCandidates: { [number]: boolean }?): boolean
	return openedByAuto and sessionCandidates ~= nil and sessionCandidates[id] == true
end

function NotificationRules.allowRate(previous: { number }, now: number, limit: number, windowSec: number): ({ number }, boolean)
	local kept: { number } = {}
	for _, stamp in previous do
		if now - stamp < windowSec then
			table.insert(kept, stamp)
		end
	end
	if #kept >= limit then
		return kept, false
	end
	table.insert(kept, now)
	return kept, true
end

return NotificationRules
