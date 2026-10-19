--!strict
--[[
	AreaEntranceStyle
	역할: 로비 지역 발판의 공통 기본색, 전환 시간, 완료 빛.
	      지역별 색은 AreaDataSheet 의 EntranceLockedColor /
	      EntranceAvailableColor / EntranceClearedColor 를 씁니다.
]]

local AreaEntranceStyle = {}

-- 시트 값이 비었거나 잘못됐을 때의 공통 색.
AreaEntranceStyle.DefaultLockedColor = Color3.fromRGB(86, 80, 104)
AreaEntranceStyle.DefaultAvailableColor = Color3.fromRGB(118, 104, 148)
AreaEntranceStyle.DefaultClearedColor = Color3.fromRGB(186, 160, 224)

-- 상태 전환. 최초 복원에는 쓰지 않습니다.
AreaEntranceStyle.TransitionSeconds = 0.4

-- 완료 발판에만 켜는 짧은 빛. 밝은 로비에서 하얗게 날아가지 않게 낮춥니다.
AreaEntranceStyle.GlowName = "EntranceGlow"
AreaEntranceStyle.GlowBrightness = 0.22
AreaEntranceStyle.GlowRange = 8

return AreaEntranceStyle
