--!strict
--[[
	LocalizationKeys
	역할: LocalizationTable CSV의 Key 컬럼과 1:1로 대응하는 상수 모음.
	      표시용 문자열을 코드에 직접 작성하지 말고, 반드시 이 모듈의 키를 사용하세요.

	규칙:
	  - 새 UI/데이터 텍스트 추가 시 CSV(KDefenceSimulator.csv)에 Key·번역을 먼저 등록
	  - 이 파일에 동일 Key 문자열 상수 추가
	  - 화면/로그 출력은 Localization.getText / getTextAsync 로만 조회
]]

local LocalizationKeys = {
	Tower = {
		Basic = {
			Name = "Tower.Basic.Name",
		},
		Sniper = {
			Name = "Tower.Sniper.Name",
		},
	},

	Enemy = {
		Grunt = {
			Name = "Enemy.Grunt.Name",
		},
		Runner = {
			Name = "Enemy.Runner.Name",
		},
	},

	UI = {
		HUD = {
			Gold = "UI.HUD.Gold",
			Wave = "UI.HUD.Wave",
		},
		Placement = {
			Cancel = "UI.Placement.Cancel",
		},
	},
}

return LocalizationKeys
