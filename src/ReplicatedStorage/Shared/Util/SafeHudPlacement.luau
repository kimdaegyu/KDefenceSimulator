--!strict
--[[
	SafeHudPlacement
	역할: DeviceSafeInsets 가 이미 적용된 ScreenGui 안에서
	      우상단 버튼의 위치와 로비 TopBar 와 같은 배율을 계산합니다.
	      호출부는 inset 을 다시 더하거나 빼지 않습니다.
]]

local SafeHudPlacement = {}

SafeHudPlacement.Edge = 12
SafeHudPlacement.RefWidth = 1400
SafeHudPlacement.RefHeight = 780
SafeHudPlacement.TopBarFactor = 0.8
SafeHudPlacement.SettingsDesignSize = 48

function SafeHudPlacement.topRight(): UDim2
	return UDim2.new(1, -SafeHudPlacement.Edge, 0, SafeHudPlacement.Edge)
end

function SafeHudPlacement.groupScale(width: number, height: number): number
	if width <= 0 or height <= 0 then
		return 1
	end

	local scale = math.min(width / SafeHudPlacement.RefWidth, height / SafeHudPlacement.RefHeight)
	return math.clamp(scale, 0.72, 1.45)
end

function SafeHudPlacement.fitScale(width: number, height: number, fits: (number) -> boolean): number
	local scale = SafeHudPlacement.groupScale(width, height)
	local guard = 0
	while not fits(scale) and scale > 0.5 and guard < 40 do
		scale -= 0.03
		guard += 1
	end
	return scale
end

function SafeHudPlacement.settingsScale(width: number, height: number): number
	return SafeHudPlacement.groupScale(width, height) * SafeHudPlacement.TopBarFactor
end

return SafeHudPlacement
