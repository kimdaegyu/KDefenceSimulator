--!strict
-- 절대 자세 스냅샷입니다. 유실돼도 다음 패킷만으로 복구합니다.
-- PacketFormat "CFrame" 은 헤더 12 + 유닛 60바이트입니다.
-- "Compact" 는 헤더 16 + 유닛 32바이트입니다. 위치는 f32, 회전은 0.01도 오일러입니다.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IngameConstants")).UnitMotion

local UnitMotionCodec = {}
export type Entry = { Id: number, Revision: number, Pose: CFrame, Scale: number }

local LEGACY_HEADER = 12
local LEGACY_STRIDE = 60
-- 세대 번호와 겹치지 않는 식별자입니다. 이전 포맷의 첫 4바이트는 작은 epoch 입니다.
local COMPACT_MAGIC = 0x4D4F5402
local COMPACT_HEADER = 16
local COMPACT_STRIDE = 32

local function wrapDegrees(degrees: number): number
	degrees = (degrees + 180) % 360 - 180
	return degrees
end

local function packAngle(radians: number): number
	local centi = math.floor(wrapDegrees(math.deg(radians)) * 100 + 0.5)
	return math.clamp(centi, -32768, 32767)
end

local function unpackAngle(centi: number): number
	return math.rad(centi / 100)
end

local function encodeLegacy(epoch: number, time: number, entries: { Entry }): buffer
	local packet = buffer.create(LEGACY_HEADER + #entries * LEGACY_STRIDE)
	buffer.writeu32(packet, 0, epoch)
	buffer.writef64(packet, 4, time)
	for index, entry in entries do
		local offset = LEGACY_HEADER + (index - 1) * LEGACY_STRIDE
		buffer.writeu32(packet, offset, entry.Id)
		buffer.writeu32(packet, offset + 4, entry.Revision)
		buffer.writef32(packet, offset + 56, entry.Scale)
		local components = { entry.Pose:GetComponents() }
		for component, value in components do
			buffer.writef32(packet, offset + 8 + (component - 1) * 4, value)
		end
	end
	return packet
end

local function encodeCompact(epoch: number, time: number, entries: { Entry }): buffer
	local packet = buffer.create(COMPACT_HEADER + #entries * COMPACT_STRIDE)
	buffer.writeu32(packet, 0, COMPACT_MAGIC)
	buffer.writeu32(packet, 4, epoch)
	buffer.writef64(packet, 8, time)
	for index, entry in entries do
		local offset = COMPACT_HEADER + (index - 1) * COMPACT_STRIDE
		local position = entry.Pose.Position
		local pitch, yaw, roll = entry.Pose:ToEulerAnglesYXZ()
		buffer.writeu32(packet, offset, entry.Id)
		buffer.writeu32(packet, offset + 4, entry.Revision)
		buffer.writef32(packet, offset + 8, position.X)
		buffer.writef32(packet, offset + 12, position.Y)
		buffer.writef32(packet, offset + 16, position.Z)
		buffer.writei16(packet, offset + 20, packAngle(yaw))
		buffer.writei16(packet, offset + 22, packAngle(pitch))
		buffer.writei16(packet, offset + 24, packAngle(roll))
		buffer.writeu16(packet, offset + 26, 0)
		buffer.writef32(packet, offset + 28, entry.Scale)
	end
	return packet
end

function UnitMotionCodec.bytesPerEntry(format: string?): number
	local kind = format or Config.PacketFormat
	return if kind == "CFrame" then LEGACY_STRIDE else COMPACT_STRIDE
end

function UnitMotionCodec.headerBytes(format: string?): number
	local kind = format or Config.PacketFormat
	return if kind == "CFrame" then LEGACY_HEADER else COMPACT_HEADER
end

function UnitMotionCodec.encode(epoch: number, time: number, entries: { Entry }, format: string?): buffer
	if (format or Config.PacketFormat) == "CFrame" then
		return encodeLegacy(epoch, time, entries)
	end
	return encodeCompact(epoch, time, entries)
end

local function decodeLegacy(packet: buffer): (number?, number?, { Entry }?)
	local length = buffer.len(packet)
	if length < LEGACY_HEADER or (length - LEGACY_HEADER) % LEGACY_STRIDE ~= 0 then
		return nil, nil, nil
	end
	local entries: { Entry } = {}
	for offset = LEGACY_HEADER, length - LEGACY_STRIDE, LEGACY_STRIDE do
		local c = table.create(12, 0)
		for index = 1, 12 do
			c[index] = buffer.readf32(packet, offset + 8 + (index - 1) * 4)
		end
		table.insert(entries, {
			Id = buffer.readu32(packet, offset),
			Revision = buffer.readu32(packet, offset + 4),
			Scale = buffer.readf32(packet, offset + 56),
			Pose = CFrame.new(c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9], c[10], c[11], c[12]),
		})
	end
	return buffer.readu32(packet, 0), buffer.readf64(packet, 4), entries
end

local function decodeCompact(packet: buffer): (number?, number?, { Entry }?)
	local length = buffer.len(packet)
	if length < COMPACT_HEADER or (length - COMPACT_HEADER) % COMPACT_STRIDE ~= 0 then
		return nil, nil, nil
	end
	if buffer.readu32(packet, 0) ~= COMPACT_MAGIC then
		return nil, nil, nil
	end
	local entries: { Entry } = {}
	for offset = COMPACT_HEADER, length - COMPACT_STRIDE, COMPACT_STRIDE do
		local yaw = unpackAngle(buffer.readi16(packet, offset + 20))
		local pitch = unpackAngle(buffer.readi16(packet, offset + 22))
		local roll = unpackAngle(buffer.readi16(packet, offset + 24))
		table.insert(entries, {
			Id = buffer.readu32(packet, offset),
			Revision = buffer.readu32(packet, offset + 4),
			Scale = buffer.readf32(packet, offset + 28),
			Pose = CFrame.new(buffer.readf32(packet, offset + 8), buffer.readf32(packet, offset + 12), buffer.readf32(packet, offset + 16))
				* CFrame.fromEulerAnglesYXZ(pitch, yaw, roll),
		})
	end
	return buffer.readu32(packet, 4), buffer.readf64(packet, 8), entries
end

function UnitMotionCodec.decode(packet: buffer): (number?, number?, { Entry }?)
	local length = buffer.len(packet)
	if length >= COMPACT_HEADER and (length - COMPACT_HEADER) % COMPACT_STRIDE == 0 and buffer.readu32(packet, 0) == COMPACT_MAGIC then
		return decodeCompact(packet)
	end
	if length >= LEGACY_HEADER and (length - LEGACY_HEADER) % LEGACY_STRIDE == 0 then
		return decodeLegacy(packet)
	end
	return nil, nil, nil
end

return UnitMotionCodec
