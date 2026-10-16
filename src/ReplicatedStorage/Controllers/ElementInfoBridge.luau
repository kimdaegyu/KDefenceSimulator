--!strict
--[[
	ElementInfoBridge
	역할: 유닛·덱 화면과 속성 정보 팝업을 잇는 연결 지점입니다. 서로를 require 하지 않도록 이 모듈만 공유합니다.
	      Open / Close 는 ElementInfoPopupController.init 이 채우고, OpenChanged 는 유닛·덱 화면이 채웁니다.
	      Latest 는 마지막으로 연 요청이며, 효과·등급 탭이 선택 유닛의 속성·등급을 읽는 데 씁니다.
]]

export type ElementInfoRequest = {
	UnitId: number,
	ElementType: string,
	Grade: string,
}

local ElementInfoBridge = {
	Latest = nil :: ElementInfoRequest?,
	Open = function(_request: ElementInfoRequest) end,
	Close = function() end,
	OpenChanged = function(_isOpen: boolean) end,
}

return ElementInfoBridge
