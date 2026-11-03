--!strict
--[[
	RaidFocusOrder
	역할: 레이드 보스 주시 순서를 피해를 준 순서로 유지합니다.
	순서는 던전이 끝날 때까지 바뀌지 않고, 타워가 파괴된 유저만 빠집니다.
	남은 유저는 그 순서를 반복합니다. 대상이 한 명이면 그 유저를 유지합니다.
]]

export type FocusOrder = {
	current: number?,
	sequence: { number },
	rotating: boolean,
}

local RaidFocusOrder = {}

local function indexOf(sequence: { number }, userId: number?): number?
	if userId == nil then
		return nil
	end
	for index, id in sequence do
		if id == userId then
			return index
		end
	end
	return nil
end

local function livingSequence(sequence: { number }, living: { number }): { number }
	local allowed: { [number]: boolean } = {}
	for _, id in living do
		allowed[id] = true
	end
	local kept = {}
	for _, id in sequence do
		if allowed[id] == true then
			table.insert(kept, id)
		end
	end
	return kept
end

local function finish(sequence: { number }, current: number?): FocusOrder
	if #sequence == 0 or current == nil or indexOf(sequence, current) == nil then
		return {
			current = nil,
			sequence = sequence,
			rotating = false,
		}
	end
	return {
		current = current,
		sequence = sequence,
		rotating = #sequence > 1,
	}
end

function RaidFocusOrder.empty(): FocusOrder
	return {
		current = nil,
		sequence = {},
		rotating = false,
	}
end

function RaidFocusOrder.record(order: FocusOrder, userId: number): FocusOrder
	local sequence = table.clone(order.sequence)
	if indexOf(sequence, userId) == nil then
		table.insert(sequence, userId)
	end
	local current = if order.current ~= nil then order.current else userId
	return finish(sequence, current)
end

function RaidFocusOrder.advance(order: FocusOrder, living: { number }): FocusOrder
	local sequence = livingSequence(order.sequence, living)
	if #sequence == 0 then
		return RaidFocusOrder.empty()
	end
	if #sequence == 1 then
		return finish(sequence, sequence[1])
	end
	local currentIndex = indexOf(sequence, order.current) or 0
	local nextIndex = currentIndex % #sequence + 1
	return finish(sequence, sequence[nextIndex])
end

function RaidFocusOrder.without(order: FocusOrder, userId: number, living: { number }): FocusOrder
	local removedIndex = indexOf(order.sequence, userId)
	local sequence = livingSequence(order.sequence, living)
	local kept = {}
	for _, id in sequence do
		if id ~= userId then
			table.insert(kept, id)
		end
	end
	if #kept == 0 then
		return RaidFocusOrder.empty()
	end
	if order.current ~= userId and indexOf(kept, order.current) ~= nil then
		return finish(kept, order.current)
	end
	local nextId = kept[1]
	if removedIndex ~= nil then
		for index = removedIndex + 1, #order.sequence do
			local candidate = order.sequence[index]
			if indexOf(kept, candidate) ~= nil then
				nextId = candidate
				break
			end
		end
	end
	return finish(kept, nextId)
end

return RaidFocusOrder
