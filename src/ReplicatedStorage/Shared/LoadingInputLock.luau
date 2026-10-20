--!strict
--[[
	LoadingInputLock
	역할: 로딩 중 키보드·터치·게임패드·버튼 처리를 막을지 알려 줍니다.
	화면 덮개와 별도로 기존 입력 콜백이 이 값을 확인합니다.
]]

local LoadingInputLock = {}

type Listener = (boolean) -> ()

local locked = false
local listeners: { Listener } = {}

function LoadingInputLock.isLocked(): boolean
	return locked
end

function LoadingInputLock.setLocked(value: boolean)
	if locked == value then
		return
	end
	locked = value
	for _, listener in table.clone(listeners) do
		task.spawn(listener, value)
	end
end

function LoadingInputLock.onChanged(listener: Listener): () -> ()
	table.insert(listeners, listener)
	return function()
		local index = table.find(listeners, listener)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

return LoadingInputLock
