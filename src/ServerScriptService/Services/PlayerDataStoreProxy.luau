--!strict
--[[
	PlayerDataStoreProxy
	역할: DocumentService가 보는 값은 기존 PlayerData이고, DataStore에 쓰는 data만 코덱을 거칩니다.
	      sessionLockId, lockTimestamp, isLocked는 DocumentService가 만든 값을 그대로 둡니다.
	      디코드·인코드·왕복 비교가 실패하면 원본 값을 다시 쓰고 저장을 실패로 끝냅니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PlayerDataStorageCodec = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("PlayerDataStorageCodec"))
local ServerScriptService = game:GetService("ServerScriptService")
local ApiUsageMeter = require(ServerScriptService:WaitForChild("Services"):WaitForChild("ApiUsageMeter"))

local PlayerDataStoreProxy = {}

export type Store = {
	UpdateAsync: (any, string, (any, any) -> any) -> (any, any),
	GetAsync: (any, string, any?) -> (any, any),
	RemoveAsync: (any, string) -> (any, any),
}

local Proxy = {}
Proxy.__index = Proxy

function PlayerDataStoreProxy.wrap(store: Store, label: string)
	return setmetatable({
		_inner = store,
		_label = label,
		_announced = {},
	}, Proxy)
end

local function announce(self, key: string, format: string)
	if self._announced[key] == true then
		return
	end
	self._announced[key] = true
	print(
		`[PlayerDataStorage] {self._label} key={key} format={format} writeCompressed={tostring(PlayerDataStorageCodec.isWriteCompressed())} storageFormat={PlayerDataStorageCodec.getStorageFormatVersion()}`
	)
end

function Proxy:GetAsync(key: string, options: any): (any, any)
	local ok, stored, info = pcall(function()
		return self._inner:GetAsync(key, options)
	end)
	if not ok then
		ApiUsageMeter.add("DataStoreGetFail")
		error(stored)
	end
	ApiUsageMeter.add("DataStoreGetOk")
	if stored == nil then
		return nil, info
	end
	local view, err = PlayerDataStorageCodec.viewStored(stored)
	if err ~= nil then
		warn(`[PlayerDataStorage] {self._label} key={key} 읽기 실패. 원본은 유지합니다. {err}`)
		error(err)
	end
	announce(self, key, view.format)
	return view.envelope, info
end

function Proxy:UpdateAsync(key: string, callback: (any, any) -> any): (any, any)
	local fail = nil
	local meta = nil
	local ok, result, info = pcall(function()
		return self._inner:UpdateAsync(key, function(stored, keyInfo)
		fail = nil
		meta = nil
		local view, viewErr = PlayerDataStorageCodec.viewStored(stored)
		if viewErr ~= nil then
			fail = viewErr
			return stored
		end
		announce(self, key, view.format)
		local returned = callback(view.envelope, keyInfo)
		if returned == view.envelope then
			meta = { unchanged = true, read = view.format }
			return stored
		end
		local committed, commitErr = PlayerDataStorageCodec.commitStored(returned, view)
		if commitErr ~= nil then
			fail = commitErr
			return stored
		end
		meta = committed
		meta.visible = returned
		if committed.delete == true then
			return nil
		end
		return committed.envelope
	end)
	end)
	if not ok then
		ApiUsageMeter.add("DataStoreUpdateFail")
		error(result)
	end
	ApiUsageMeter.add("DataStoreUpdateOk")
	if fail ~= nil then
		warn(`[PlayerDataStorage] {self._label} key={key} 저장을 중단합니다. 원본은 유지합니다. {fail}`)
		error(fail)
	end
	if meta ~= nil and meta.migrated == true then
		print(`[PlayerDataStorage] {self._label} key={key} 마이그레이션 {meta.read} -> {meta.wrote}`)
	end
	if meta ~= nil and meta.visible ~= nil and meta.delete ~= true and meta.unchanged ~= true then
		return meta.visible, info
	end
	return result, info
end

function Proxy:RemoveAsync(key: string): (any, any)
	return self._inner:RemoveAsync(key)
end

return PlayerDataStoreProxy
