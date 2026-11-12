--!strict
--[[
	PlayerDataBackup
	역할: 지정한 UserId의 PlayerData 원본을 별도 DataStore에 남기고, 읽어서 무결성을 확인합니다.
	      초기화는 백업이 확인된 그 UserId만, 호출자가 이유를 적은 경우에만 수행합니다.
	      로그인 실패나 디코드 실패에서는 호출하지 않습니다.
]]

local PlayerDataBackup = {}

local injectedCodec = nil

function PlayerDataBackup._setCodec(codec)
	injectedCodec = codec
end

local function storageCodec()
	if injectedCodec ~= nil then
		return injectedCodec
	end
	local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
	return require(Shared:WaitForChild("PlayerDataStorageCodec"))
end

local function constants()
	local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
	return require(Shared:WaitForChild("Constants"))
end

export type Io = {
	readPlayer: (string) -> any,
	writeBackup: (string, any) -> (),
	readBackup: (string) -> any,
	updatePlayer: (string, (any) -> any) -> any,
}

local function playerKey(userId: number): string
	return tostring(userId)
end

local function payloadOf(stored: any): any
	if typeof(stored) == "table" and typeof(stored.data) == "table" then
		return stored.data
	end
	return stored
end

function PlayerDataBackup.buildRecord(userId: number, stored: any, now: number): (any?, string?)
	if typeof(userId) ~= "number" or userId ~= math.floor(userId) or userId <= 0 then
		return nil, "BadUserId"
	end
	if typeof(stored) ~= "table" then
		return nil, "NoData"
	end
	local payload = payloadOf(stored)
	local codec = storageCodec()
	local format = codec.detectFormat(payload)
	local size, sizeErr = codec.jsonSize(stored)
	if sizeErr ~= nil or size == nil then
		return nil, sizeErr or "Size"
	end
	local hash, hashErr = codec.integrity(stored)
	if hashErr ~= nil or hash == nil then
		return nil, hashErr or "Integrity"
	end
	return {
		UserId = userId,
		BackedUpAt = now,
		Format = format,
		StorageFormatVersion = if format == "compressed" then codec.getStorageFormatVersion() else 0,
		ByteSize = size,
		Integrity = hash,
		Data = stored,
	}, nil
end

function PlayerDataBackup.verifyRecord(userId: number, record: any): (boolean, string?)
	if typeof(record) ~= "table" or record.UserId ~= userId or typeof(record.Data) ~= "table" then
		return false, "RecordShape"
	end
	local hash, hashErr = storageCodec().integrity(record.Data)
	if hashErr ~= nil then
		return false, hashErr
	end
	if hash ~= record.Integrity then
		return false, "IntegrityMismatch"
	end
	local size, sizeErr = storageCodec().jsonSize(record.Data)
	if sizeErr ~= nil or size ~= record.ByteSize then
		return false, sizeErr or "SizeMismatch"
	end
	return true, nil
end

function PlayerDataBackup.backup(userId: number, io: Io, now: number): (boolean, string, any?)
	local key = playerKey(userId)
	local stored = io.readPlayer(key)
	local record, buildErr = PlayerDataBackup.buildRecord(userId, stored, now)
	if buildErr ~= nil or record == nil then
		return false, buildErr or "Build", nil
	end
	local backupKey = `u:{key}:{now}`
	io.writeBackup(backupKey, record)
	io.writeBackup(`latest:{key}`, { BackupKey = backupKey, UserId = userId, BackedUpAt = now })
	local saved = io.readBackup(backupKey)
	local ok, verifyErr = PlayerDataBackup.verifyRecord(userId, saved)
	if not ok then
		return false, verifyErr or "Verify", nil
	end
	return true, backupKey, saved
end

function PlayerDataBackup.restore(userId: number, backupKey: string, confirmUserId: number, io: Io): (boolean, string)
	if confirmUserId ~= userId then
		return false, "UserMismatch"
	end
	local record = io.readBackup(backupKey)
	local ok, verifyErr = PlayerDataBackup.verifyRecord(userId, record)
	if not ok then
		return false, verifyErr or "Verify"
	end
	io.updatePlayer(playerKey(userId), function(_current)
		return record.Data
	end)
	local written = io.readPlayer(playerKey(userId))
	local hash = storageCodec().integrity(written)
	if hash ~= record.Integrity then
		return false, "RestoreMismatch"
	end
	return true, "Restored"
end

function PlayerDataBackup.reset(userId: number, reason: string, confirmUserId: number, backupKey: string, io: Io, defaultData: any, now: number): (boolean, string)
	if confirmUserId ~= userId then
		return false, "UserMismatch"
	end
	if typeof(reason) ~= "string" or reason == "" then
		return false, "ReasonRequired"
	end
	if typeof(defaultData) ~= "table" then
		return false, "DefaultRequired"
	end
	local record = io.readBackup(backupKey)
	local ok, verifyErr = PlayerDataBackup.verifyRecord(userId, record)
	if not ok then
		return false, verifyErr or "BackupMissing"
	end
	local auditKey = `reset:{playerKey(userId)}:{now}`
	io.writeBackup(auditKey, {
		UserId = userId,
		Reason = reason,
		BackupKey = backupKey,
		ResetAt = now,
	})
	io.updatePlayer(playerKey(userId), function(current)
		local nextValue = {}
		if typeof(current) == "table" then
			for field, value in current do
				if field ~= "data" then
					nextValue[field] = value
				end
			end
		end
		nextValue.data = defaultData
		nextValue.isLocked = false
		if nextValue.documentServiceSchemaVersion == nil then
			nextValue.documentServiceSchemaVersion = 0
			nextValue.sessionLockId = ""
			nextValue.lockTimestamp = 0
			nextValue.dataSchemaVersion = 0
			nextValue.lastCompatibleVersion = 0
		end
		return nextValue
	end)
	return true, auditKey
end

local function liveIo(): Io
	local DataStoreService = game:GetService("DataStoreService")
	local names = constants().PlayerData
	local playerStore = DataStoreService:GetDataStore(names.DataStoreName)
	local backupStore = DataStoreService:GetDataStore(names.BackupStoreName)
	return {
		readPlayer = function(key)
			return playerStore:GetAsync(key)
		end,
		writeBackup = function(key, value)
			backupStore:SetAsync(key, value)
		end,
		readBackup = function(key)
			return backupStore:GetAsync(key)
		end,
		updatePlayer = function(key, transform)
			return playerStore:UpdateAsync(key, transform)
		end,
	}
end

function PlayerDataBackup.backupUser(userId: number): (boolean, string, any?)
	return PlayerDataBackup.backup(userId, liveIo(), os.time())
end

function PlayerDataBackup.restoreUser(userId: number, backupKey: string, confirmUserId: number): (boolean, string)
	return PlayerDataBackup.restore(userId, backupKey, confirmUserId, liveIo())
end

function PlayerDataBackup.resetUser(userId: number, reason: string, confirmUserId: number, backupKey: string): (boolean, string)
	local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
	local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
	return PlayerDataBackup.reset(userId, reason, confirmUserId, backupKey, liveIo(), PlayerDataSchema.createDefault(), os.time())
end

return PlayerDataBackup
