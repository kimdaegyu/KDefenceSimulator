--!strict
-- 한 이벤트에 여러 유닛의 절대 좌표를 넣습니다. 유실되어도 다음 패킷만으로 복구합니다.
local UnitMotionCodec = {}
export type Entry = { Id: number, Revision: number, Pose: CFrame, Scale: number }
local HEADER = 12
local STRIDE = 60

function UnitMotionCodec.encode(epoch: number, time: number, entries: { Entry }): buffer
	local packet = buffer.create(HEADER + #entries * STRIDE)
	buffer.writeu32(packet, 0, epoch)
	buffer.writef64(packet, 4, time)
	for index, entry in entries do
		local offset = HEADER + (index - 1) * STRIDE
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

function UnitMotionCodec.decode(packet: buffer): (number?, number?, { Entry }?)
	local length = buffer.len(packet)
	if length < HEADER or (length - HEADER) % STRIDE ~= 0 then return nil, nil, nil end
	local entries: { Entry } = {}
	for offset = HEADER, length - STRIDE, STRIDE do
		local c = table.create(12, 0)
		for index = 1, 12 do c[index] = buffer.readf32(packet, offset + 8 + (index - 1) * 4) end
		table.insert(entries, {
			Id = buffer.readu32(packet, offset),
			Revision = buffer.readu32(packet, offset + 4),
			Scale = buffer.readf32(packet, offset + 56),
			Pose = CFrame.new(c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9], c[10], c[11], c[12]),
		})
	end
	return buffer.readu32(packet, 0), buffer.readf64(packet, 4), entries
end

return UnitMotionCodec
