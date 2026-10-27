--!strict
--[[
	TowerTierNoticePlan
	역할: 로비 타워 티어 상승 알림을 한 장으로 합칠지, 지금 장을 유지할지 정합니다.
	      표시 중인 장의 목표 티어는 그 장이 끝날 때까지 바꾸지 않습니다.
	      fromTier 와 toTier 가 대기 중에도 남으므로, 이동속도는 그 티어의 Speed 로 나중에 비교합니다.
]]

export type Card = {
	fromTier: number,
	toTier: number,
}

local TowerTierNoticePlan = {}

function TowerTierNoticePlan.card(acked: number, current: number, canShow: boolean, showing: Card?): Card?
	if showing ~= nil then
		if not canShow or current < showing.toTier or showing.toTier <= showing.fromTier then
			return nil
		end
		return showing
	end

	if not canShow or current <= acked then
		return nil
	end

	return {
		fromTier = acked,
		toTier = current,
	}
end

return TowerTierNoticePlan
