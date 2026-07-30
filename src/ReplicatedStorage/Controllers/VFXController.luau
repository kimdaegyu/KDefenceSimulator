--!strict
--[[
	VFXController
	역할: 이펙트(VFX), 피격·스폰 연출 등 클라이언트 VFX를 담당합니다.
]]

local VFXController = {}

function VFXController.init()
	-- TODO: VFX Prefab 캐시 로드
end

function VFXController.playAtPosition(_effectId: string, _position: Vector3)
	-- TODO: 지정 위치에 VFX 재생
end

return VFXController
