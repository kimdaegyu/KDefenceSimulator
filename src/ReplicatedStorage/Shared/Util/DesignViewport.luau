--!strict
--[[
	DesignViewport
	역할: 하단 UI 의 기준 해상도(1920x1080, window)와
	      그 비율을 다른 기기에 맞추는 스케일을 제공합니다.
]]

local DESIGN_SIZE = Vector2.new(1920, 1080)

local DesignViewport = {}

DesignViewport.Size = DESIGN_SIZE

function DesignViewport.getScale(viewport: Vector2): number
	if viewport.X <= 0 or viewport.Y <= 0 then
		return 1
	end

	return math.min(viewport.X / DESIGN_SIZE.X, viewport.Y / DESIGN_SIZE.Y)
end

function DesignViewport.isReferenceScale(scale: number): boolean
	return math.abs(scale - 1) < 1e-3
end

-- 기준 화면의 앵커 좌표를, 현재 부모 안에 하단 정렬된 16:9 캔버스 좌표로 옮깁니다.
function DesignViewport.fitOrigin(parentSize: Vector2, scale: number): Vector2
	return Vector2.new(
		(parentSize.X - DESIGN_SIZE.X * scale) * 0.5,
		parentSize.Y - DESIGN_SIZE.Y * scale
	)
end

function DesignViewport.toPixels(udim: UDim2): Vector2
	return Vector2.new(
		udim.X.Scale * DESIGN_SIZE.X + udim.X.Offset,
		udim.Y.Scale * DESIGN_SIZE.Y + udim.Y.Offset
	)
end

return DesignViewport
