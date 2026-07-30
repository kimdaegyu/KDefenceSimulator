--!strict
--[[
	AnimationController
	역할: 유닛·타워 애니메이션 재생 등 클라이언트 연출을 담당합니다.
]]

local AnimationController = {}

function AnimationController.init()
	-- TODO: Animator 캐시, 공통 애니메이션 트랙 로드
end

function AnimationController.playUnitAnimation(_unitModel: Model, _animationId: string)
	-- TODO: 유닛 이동/공격/사망 애니메이션 재생
end

return AnimationController
