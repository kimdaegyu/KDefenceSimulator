--!strict
--[[
	ElementInfoBridge
	역할: 유닛·덱 화면이 선택 유닛의 속성 정보를 넘기는 연결 지점입니다.
	      속성 정보 팝업은 아직 없습니다. Open 은 호출되지 않습니다.
]]

export type ElementInfoRequest = {
	UnitId: number,
	ElementType: string,
	Grade: string,
}

local ElementInfoBridge = {
	Latest = nil :: ElementInfoRequest?,
	Open = function(_request: ElementInfoRequest) end,
}

return ElementInfoBridge
