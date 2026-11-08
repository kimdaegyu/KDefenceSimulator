--!strict
--[[
	AnalyticsEventConfig
	역할: 분석 이벤트의 수집 기준과 구간 정의입니다.
	      같은 이벤트를 보내는 동안 이 구간을 코드에서 임의로 바꾸지 않습니다.
]]

local AnalyticsEventConfig = {}

-- 유닛 레벨업은 달성 레벨이 이 값 이상일 때만 LevelUpData 를 보냅니다.
AnalyticsEventConfig.MinLevelUpLevel = 7

-- 오오라 파워. 현재 시트는 1~100 이고 100 은 더 오르지 않습니다. 100+ 는 그 상한과 그 이상을 담습니다.
AnalyticsEventConfig.AuraPowerBands = {
	{ Max = 0, Label = "0" },
	{ Max = 9, Label = "1-9" },
	{ Max = 19, Label = "10-19" },
	{ Max = 29, Label = "20-29" },
	{ Max = 39, Label = "30-39" },
	{ Max = 49, Label = "40-49" },
	{ Max = 59, Label = "50-59" },
	{ Max = 69, Label = "60-69" },
	{ Max = 79, Label = "70-79" },
	{ Max = 89, Label = "80-89" },
	{ Max = 99, Label = "90-99" },
	{ Max = math.huge, Label = "100+" },
}

-- 유닛 조각. 오오라 조각 구간과 숫자가 같아도 설정을 공유하지 않습니다.
AnalyticsEventConfig.UnitFragmentBands = {
	{ Max = 0, Label = "0" },
	{ Max = 9, Label = "1-9" },
	{ Max = 49, Label = "10-49" },
	{ Max = 99, Label = "50-99" },
	{ Max = 499, Label = "100-499" },
	{ Max = math.huge, Label = "500+" },
}

AnalyticsEventConfig.AuraShardBands = {
	{ Max = 0, Label = "0" },
	{ Max = 9, Label = "1-9" },
	{ Max = 49, Label = "10-49" },
	{ Max = 99, Label = "50-99" },
	{ Max = 499, Label = "100-499" },
	{ Max = math.huge, Label = "500+" },
}

return AnalyticsEventConfig
