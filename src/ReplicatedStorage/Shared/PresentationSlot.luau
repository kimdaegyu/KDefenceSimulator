--!strict
--[[
	PresentationSlot
	역할: 감정 대사와 튜토리얼이 같은 표시 자리를 쓰게 합니다.
	      대사가 튜토리얼보다 우선하고, 자리를 비운 뒤 2초 동안은 다음 튜토리얼을 시작하지 않습니다.
]]

local GAP_SECONDS = 2

local PresentationSlot = {}

local owner: string? = nil
local gapUntil = 0
local lostListeners: { [string]: { () -> () } } = {}

local function notifyLost(previous: string)
	local listeners = lostListeners[previous]
	if listeners == nil then
		return
	end
	for _, listener in listeners do
		listener()
	end
end

function PresentationSlot.acquire(nextOwner: string): boolean
	if owner == nextOwner then
		return true
	end
	if nextOwner ~= "Dialogue" and owner ~= nil then
		return false
	end
	if nextOwner == "Tutorial" and os.clock() < gapUntil then
		return false
	end

	local previous = owner
	owner = nextOwner
	if previous ~= nil and previous ~= nextOwner then
		notifyLost(previous)
	end
	return true
end

function PresentationSlot.release(current: string)
	if owner ~= current then
		return
	end
	owner = nil
	gapUntil = os.clock() + GAP_SECONDS
end

function PresentationSlot.isTutorialReady(): boolean
	return owner == nil and os.clock() >= gapUntil
end

function PresentationSlot.onLost(slotOwner: string, listener: () -> ())
	local listeners = lostListeners[slotOwner]
	if listeners == nil then
		listeners = {}
		lostListeners[slotOwner] = listeners
	end
	table.insert(listeners, listener)
end

return PresentationSlot
