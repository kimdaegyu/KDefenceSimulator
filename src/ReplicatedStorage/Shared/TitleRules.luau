--!strict
--[[
	TitleRules
	역할: 타이틀 보유·보상 멱등·착용·확인·요청 순서의 순수 규칙입니다.
	      시트 로드와 DataStore 는 호출하는 쪽이 담당합니다.
]]

export type TitleRecord = {
	ClearIds: { [string]: number },
	RewardGranted: { [string]: boolean },
	Unseen: { [string]: boolean },
	-- 이번 첫 클리어에서 지급이 끝나지 않은 타이틀. 다음 정산에서만 다시 시도합니다.
	Pending: { [string]: boolean },
	-- 연결된 로블록스 배지 지급이 확인된 타이틀.
	BadgeGranted: { [string]: boolean },
	EquippedTitle: number,
}

export type CatalogRow = {
	Id: number,
	TitleKey: string,
	Stage: number,
	RewardId: number,
}

export type GrantLine = {
	TitleId: number,
	RewardId: number,
	Kind: string,
	Id: number,
	Amount: number,
}

export type BadgeLink = {
	TitleId: number,
	BadgeId: number,
}

local TitleRules = {}

TitleRules.EQUIPPED_ATTRIBUTE = "EquippedTitleId"
TitleRules.RESULT_ATTRIBUTE = "StageClearTitleRewards"
TitleRules.RATE_WINDOW_SECONDS = 2
TitleRules.RATE_MAX_REQUESTS = 6

local KINDS = {
	Item = true,
	Unit = true,
	Fragment = true,
}

local function isFiniteNumber(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isPositiveInt(value: any): boolean
	return isFiniteNumber(value) and value == math.floor(value) and value >= 1
end

function TitleRules.idKey(id: number): string
	return tostring(math.floor(id))
end

function TitleRules.owns(record: TitleRecord, titleId: number): boolean
	if not isPositiveInt(titleId) then
		return false
	end
	local clearedAt = record.ClearIds[TitleRules.idKey(titleId)]
	return typeof(clearedAt) == "number" and clearedAt > 0
end

function TitleRules.rewardGranted(record: TitleRecord, titleId: number): boolean
	return isPositiveInt(titleId) and record.RewardGranted[TitleRules.idKey(titleId)] == true
end

function TitleRules.isUnseen(record: TitleRecord, titleId: number): boolean
	return TitleRules.owns(record, titleId) and record.Unseen[TitleRules.idKey(titleId)] == true
end

function TitleRules.unseenCount(record: TitleRecord): number
	local count = 0
	for key, flag in record.Unseen do
		if flag == true then
			local titleId = tonumber(key)
			if titleId ~= nil and TitleRules.owns(record, titleId) then
				count += 1
			end
		end
	end
	return count
end

function TitleRules.rowsForStage(catalog: { CatalogRow }, stageSheetId: number): { CatalogRow }
	local matches = {}
	if not isPositiveInt(stageSheetId) then
		return matches
	end
	for _, row in catalog do
		if row.Stage == stageSheetId then
			table.insert(matches, row)
		end
	end
	table.sort(matches, function(left, right)
		return left.Id < right.Id
	end)
	return matches
end

function TitleRules.hasPendingForStage(record: TitleRecord, stageSheetId: number, catalog: { CatalogRow }): boolean
	for _, row in TitleRules.rowsForStage(catalog, stageSheetId) do
		local key = TitleRules.idKey(row.Id)
		if record.Pending[key] == true and not (TitleRules.owns(record, row.Id) and TitleRules.rewardGranted(record, row.Id)) then
			return true
		end
	end
	return false
end

local function linesArePayable(lines: { GrantLine }?): boolean
	if lines == nil or #lines == 0 then
		return false
	end
	for _, line in lines do
		if not isPositiveInt(line.TitleId) or not isPositiveInt(line.RewardId) then
			return false
		end
		if KINDS[line.Kind] ~= true or not isPositiveInt(line.Id) or not isPositiveInt(line.Amount) then
			return false
		end
	end
	return true
end

--[[
	이번 스테이지 시트 Id 와 같은 타이틀만 처리합니다.
	보상 지급에 실패하면 보유·지급 완료·미확인을 기록하지 않습니다.
	이미 보유하고 보상까지 끝난 타이틀은 다시 지급하지 않습니다.
	보상 기록은 타이틀 Id 기준이며 RewardId 가 같아도 타이틀마다 한 번씩 지급합니다.
]]
function TitleRules.applyStageClear(
	record: TitleRecord,
	stageSheetId: number,
	now: number,
	catalog: { CatalogRow },
	stageExists: (number) -> boolean,
	rewardExists: (number) -> boolean,
	grant: (number, number) -> { GrantLine }?
): { GrantLine }
	local granted = {}
	if not isFiniteNumber(now) or now <= 0 then
		return granted
	end
	for _, row in TitleRules.rowsForStage(catalog, stageSheetId) do
		local key = TitleRules.idKey(row.Id)
		local owned = TitleRules.owns(record, row.Id)
		local paid = TitleRules.rewardGranted(record, row.Id)
		if owned and paid then
			record.Pending[key] = nil
			continue
		end
		if not stageExists(row.Stage) or not rewardExists(row.RewardId) then
			record.Pending[key] = true
			continue
		end
		if not paid then
			local lines = grant(row.Id, row.RewardId)
			if not linesArePayable(lines) then
				record.Pending[key] = true
				continue
			end
			record.Pending[key] = nil
			record.RewardGranted[key] = true
			for _, line in lines :: { GrantLine } do
				table.insert(granted, line)
			end
		end
		if not owned then
			record.ClearIds[key] = math.floor(now)
			record.Unseen[key] = true
		end
	end
	return granted
end

-- "ok" 는 이미 확인한 타이틀의 중복 요청도 포함합니다. 보상은 바꾸지 않습니다.
function TitleRules.acknowledge(record: TitleRecord, titleId: number): string
	if not isPositiveInt(titleId) then
		return "invalid"
	end
	if not TitleRules.owns(record, titleId) then
		return "unowned"
	end
	record.Unseen[TitleRules.idKey(titleId)] = nil
	return "ok"
end

function TitleRules.equip(record: TitleRecord, titleId: number, catalogHas: (number) -> boolean): string
	if titleId == 0 then
		record.EquippedTitle = 0
		return "ok"
	end
	if not isPositiveInt(titleId) then
		return "invalid"
	end
	if not catalogHas(titleId) then
		return "missing"
	end
	if not TitleRules.owns(record, titleId) then
		return "unowned"
	end
	record.EquippedTitle = titleId
	return "ok"
end

function TitleRules.sanitizeEquipped(record: TitleRecord, catalogHas: (number) -> boolean): boolean
	local equipped = record.EquippedTitle
	if equipped == 0 then
		return false
	end
	if not isPositiveInt(equipped) or not TitleRules.owns(record, equipped) or not catalogHas(equipped) then
		record.EquippedTitle = 0
		return true
	end
	return false
end

-- 보유 중이고 배지 번호가 있으며, 아직 지급 확인이 안 된 타이틀만 반환합니다.
function TitleRules.badgesToAward(record: TitleRecord, links: { BadgeLink }): { BadgeLink }
	local pending = {}
	for _, link in links do
		if not isPositiveInt(link.TitleId) or not isPositiveInt(link.BadgeId) then
			continue
		end
		if not TitleRules.owns(record, link.TitleId) then
			continue
		end
		if record.BadgeGranted[TitleRules.idKey(link.TitleId)] == true then
			continue
		end
		table.insert(pending, {
			TitleId = link.TitleId,
			BadgeId = link.BadgeId,
		})
	end
	table.sort(pending, function(left, right)
		return left.TitleId < right.TitleId
	end)
	return pending
end

function TitleRules.markBadgeGranted(record: TitleRecord, titleId: number): boolean
	if not TitleRules.owns(record, titleId) then
		return false
	end
	local key = TitleRules.idKey(titleId)
	if record.BadgeGranted[key] == true then
		return false
	end
	record.BadgeGranted[key] = true
	return true
end

function TitleRules.defaultSelection(sortedIds: { number }, record: TitleRecord): number?
	if record.EquippedTitle ~= 0 and TitleRules.owns(record, record.EquippedTitle) then
		for _, titleId in sortedIds do
			if titleId == record.EquippedTitle then
				return record.EquippedTitle
			end
		end
	end
	for _, titleId in sortedIds do
		if TitleRules.owns(record, titleId) then
			return titleId
		end
	end
	return sortedIds[1]
end

function TitleRules.decideRequest(lastRequestId: number?, requestId: any): string
	if not isFiniteNumber(requestId) then
		return "invalid"
	end
	local numeric = requestId :: number
	if numeric ~= math.floor(numeric) or numeric <= 0 or numeric > 1e15 then
		return "invalid"
	end
	if lastRequestId ~= nil and numeric == lastRequestId then
		return "duplicate"
	end
	if lastRequestId ~= nil and numeric < lastRequestId then
		return "stale"
	end
	return "apply"
end

function TitleRules.allowRequest(timestamps: { number }, now: number): (boolean, { number })
	local kept = {}
	if not isFiniteNumber(now) then
		return false, kept
	end
	for _, timestamp in timestamps do
		if now - timestamp < TitleRules.RATE_WINDOW_SECONDS then
			table.insert(kept, timestamp)
		end
	end
	if #kept >= TitleRules.RATE_MAX_REQUESTS then
		return false, kept
	end
	table.insert(kept, now)
	return true, kept
end

function TitleRules.formatGrants(lines: { GrantLine }): string
	local parts = {}
	for _, line in lines do
		if linesArePayable({ line }) then
			table.insert(parts, `{line.TitleId},{line.RewardId},{line.Kind},{line.Id},{line.Amount}`)
		end
	end
	return table.concat(parts, ";")
end

function TitleRules.parseGrants(value: unknown): { GrantLine }
	local lines = {}
	if typeof(value) ~= "string" or value == "" then
		return lines
	end
	for token in string.gmatch(value, "[^;]+") do
		local titleText, rewardText, kind, idText, amountText = string.match(token, "^(%d+),(%d+),([%a]+),(%d+),(%d+)$")
		local titleId = if titleText ~= nil then tonumber(titleText) else nil
		local rewardId = if rewardText ~= nil then tonumber(rewardText) else nil
		local entryId = if idText ~= nil then tonumber(idText) else nil
		local amount = if amountText ~= nil then tonumber(amountText) else nil
		if titleId == nil or rewardId == nil or entryId == nil or amount == nil or KINDS[kind] ~= true then
			continue
		end
		if titleId < 1 or rewardId < 1 or entryId < 1 or amount < 1 then
			continue
		end
		table.insert(lines, {
			TitleId = titleId,
			RewardId = rewardId,
			Kind = kind,
			Id = entryId,
			Amount = amount,
		})
	end
	return lines
end

function TitleRules.resolvedTitle(titleKey: string, translated: string?, unsetLabel: string): string
	if titleKey == "" or translated == nil or translated == "" or translated == titleKey then
		return unsetLabel
	end
	return translated
end

return TitleRules
