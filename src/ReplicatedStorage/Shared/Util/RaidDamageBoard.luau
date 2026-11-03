--!strict
--[[
	RaidDamageBoard
	역할: 레이드 보스의 실제 체력 감소량과 누적 데미지 순위를 계산합니다.
	화면의 피격 숫자가 아니라, 감소 전후 체력 차이만 사용합니다.
]]

export type Entry = {
	Slot: number,
	UserId: number,
	Name: string,
	Damage: number,
}

local RaidDamageBoard = {}

function RaidDamageBoard.lostHealth(healthBefore: number, healthAfter: number): number
	if healthBefore <= 0 then
		return 0
	end
	return math.max(0, healthBefore - healthAfter)
end

function RaidDamageBoard.rank(entries: { Entry }): { Entry }
	local ranked = table.clone(entries)
	table.sort(ranked, function(left: Entry, right: Entry)
		if left.Damage ~= right.Damage then
			return left.Damage > right.Damage
		end
		if left.Slot ~= right.Slot then
			return left.Slot < right.Slot
		end
		return left.UserId < right.UserId
	end)
	return ranked
end

function RaidDamageBoard.format(value: number): string
	local negative = value < 0
	local rounded = math.floor(math.abs(value) + 0.5)
	local grouped = string.reverse(tostring(rounded)):gsub("(%d%d%d)", "%1,"):reverse()
	if string.sub(grouped, 1, 1) == "," then
		grouped = string.sub(grouped, 2)
	end
	if negative then
		return `-{grouped}`
	end
	return grouped
end

return RaidDamageBoard
