--!strict
--[[
	SettingsRules
	역할: 옵션 키, 0~1 저장값과 0~100 UI 값의 변환, 요청 검증, 안전 영역 배율.
	      기본값 원본은 PlayerDataSchema.defaultSettings 한 곳입니다.
]]

local PlayerDataSchema = require(script.Parent:WaitForChild("PlayerDataSchema"))

export type SettingsData = PlayerDataSchema.SettingsData

export type SettingsPatch = {
	BGMVolume: number?,
	SFXVolume: number?,
	ShowDamageText: boolean?,
	ShowHealthNumbers: boolean?,
	ReducedVFX: boolean?,
}

local SettingsRules = {}

SettingsRules.PANEL_WIDTH = 360
SettingsRules.PANEL_HEIGHT = 468
SettingsRules.CONTENT_X = 16
SettingsRules.CONTENT_WIDTH = 328
SettingsRules.TITLE_HEIGHT = 48
SettingsRules.DAILY_RESET_Y = 48
SettingsRules.DAILY_RESET_HEIGHT = 48
SettingsRules.DAILY_RESET_TITLE_X = 14
SettingsRules.DAILY_RESET_TITLE_WIDTH = 148
SettingsRules.DAILY_RESET_VALUE_X = 178
SettingsRules.DAILY_RESET_VALUE_WIDTH = 136
SettingsRules.DAILY_RESET_HINT_Y = 4
SettingsRules.DAILY_RESET_HINT_HEIGHT = 16
SettingsRules.DAILY_RESET_COUNT_Y = 20
SettingsRules.DAILY_RESET_COUNT_HEIGHT = 24
SettingsRules.TAB_Y = 104
SettingsRules.PAGE_Y = 156
SettingsRules.PAGE_HEIGHT = 160
SettingsRules.FOOTER_Y = 328
SettingsRules.FOOTER_HEIGHT = 46
SettingsRules.USER_ID_GAP = 8
SettingsRules.USER_ID_Y = 382
SettingsRules.USER_ID_HEIGHT = 74
SettingsRules.USER_ID_HINT_HEIGHT = 28
SettingsRules.PANEL_BOTTOM = 12
SettingsRules.BUTTON_SIZE = 52
SettingsRules.CLOSE_HIT = 48
SettingsRules.TAB_HIT = 52
SettingsRules.ROW_HIT = 48
SettingsRules.SLIDER_HIT = 48
SettingsRules.MAX_SCALE = 1.6
-- SafeRoot 는 이미 ScreenInsets 가 빠진 영역입니다. 이 값은 좌우(또는 상하) 여백의 합이며, 인셋을 한 번 더 빼지 않습니다.
SettingsRules.SAFE_GUTTER = 24
SettingsRules.DEBOUNCE_SECONDS = 0.3
SettingsRules.ACK_TIMEOUT_SECONDS = 5
SettingsRules.RETRY_DELAYS = { 1, 2, 4 }
SettingsRules.MAX_RETRIES = 3
SettingsRules.MAX_PATCH_KEYS = 5
SettingsRules.DECORATIVE_FACTOR = 0.5
SettingsRules.MIN_TOUCH_PIXELS = 44
SettingsRules.RATE_WINDOW_SECONDS = 2
SettingsRules.RATE_MAX_REQUESTS = 8

export type OptionsLayout = {
	Name: string,
	Columns: number,
	PanelWidth: number,
	PanelHeight: number,
	ContentX: number,
	ContentWidth: number,
	TitleHeight: number,
	DailyY: number,
	DailyHeight: number,
	DailyTitleX: number,
	DailyTitleWidth: number,
	DailyValueX: number,
	DailyValueWidth: number,
	TabY: number,
	TabHeight: number,
	PageY: number,
	PageHeight: number,
	FooterY: number,
	FooterHeight: number,
	UserY: number,
	UserHeight: number,
	HintHeight: number,
	SliderRowHeight: number,
	ToggleRowHeight: number,
	RowGap: number,
	KnobSize: number,
}

local VOLUME_KEYS = {
	BGMVolume = true,
	SFXVolume = true,
}

local BOOLEAN_KEYS = {
	ShowDamageText = true,
	ShowHealthNumbers = true,
	ReducedVFX = true,
}

function SettingsRules.isFiniteNumber(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

function SettingsRules.defaultSettings(): SettingsData
	return PlayerDataSchema.defaultSettings()
end

function SettingsRules.copySettings(settings: SettingsData): SettingsData
	return {
		BGMVolume = settings.BGMVolume,
		SFXVolume = settings.SFXVolume,
		ShowDamageText = settings.ShowDamageText,
		ShowHealthNumbers = settings.ShowHealthNumbers,
		ReducedVFX = settings.ReducedVFX,
	}
end

function SettingsRules.readSettings(value: any): SettingsData
	local defaults = PlayerDataSchema.defaultSettings()
	local source = if typeof(value) == "table" then value else {}
	local bgm = source.BGMVolume
	local sfx = source.SFXVolume
	return {
		BGMVolume = if SettingsRules.isFiniteNumber(bgm)
			then SettingsRules.normalizeVolume(bgm)
			else defaults.BGMVolume,
		SFXVolume = if SettingsRules.isFiniteNumber(sfx)
			then SettingsRules.normalizeVolume(sfx)
			else defaults.SFXVolume,
		ShowDamageText = if typeof(source.ShowDamageText) == "boolean"
			then source.ShowDamageText
			else defaults.ShowDamageText,
		ShowHealthNumbers = if typeof(source.ShowHealthNumbers) == "boolean"
			then source.ShowHealthNumbers
			else defaults.ShowHealthNumbers,
		ReducedVFX = if typeof(source.ReducedVFX) == "boolean" then source.ReducedVFX else defaults.ReducedVFX,
	}
end

function SettingsRules.normalizeVolume(value: number): number
	local clamped = math.clamp(value, 0, 1)
	return math.floor(clamped * 100 + 0.5) / 100
end

function SettingsRules.volumeToPercent(volume: number): number
	return math.floor(SettingsRules.normalizeVolume(volume) * 100 + 0.5)
end

function SettingsRules.percentToVolume(percent: number): number
	return SettingsRules.normalizeVolume(percent / 100)
end

function SettingsRules.emptyPatch(): SettingsPatch
	return {}
end

function SettingsRules.patchCount(patch: SettingsPatch): number
	local count = 0
	if patch.BGMVolume ~= nil then
		count += 1
	end
	if patch.SFXVolume ~= nil then
		count += 1
	end
	if patch.ShowDamageText ~= nil then
		count += 1
	end
	if patch.ShowHealthNumbers ~= nil then
		count += 1
	end
	if patch.ReducedVFX ~= nil then
		count += 1
	end
	return count
end

function SettingsRules.packPatch(patch: SettingsPatch): { [string]: number | boolean }
	local packed: { [string]: number | boolean } = {}
	if patch.BGMVolume ~= nil then
		packed.BGMVolume = patch.BGMVolume
	end
	if patch.SFXVolume ~= nil then
		packed.SFXVolume = patch.SFXVolume
	end
	if patch.ShowDamageText ~= nil then
		packed.ShowDamageText = patch.ShowDamageText
	end
	if patch.ShowHealthNumbers ~= nil then
		packed.ShowHealthNumbers = patch.ShowHealthNumbers
	end
	if patch.ReducedVFX ~= nil then
		packed.ReducedVFX = patch.ReducedVFX
	end
	return packed
end

--[[
	허용된 다섯 키만 받습니다. 알 수 없는 키, 잘못된 타입, 비유한 음량, 빈 요청은
	전체 거절입니다. 유한한 범위 밖 음량은 거절하지 않고 0~1, 0.01 단위로 맞춥니다.
]]
function SettingsRules.validatePatch(payload: any): (boolean, SettingsPatch?, string?)
	if typeof(payload) ~= "table" then
		return false, nil, "type"
	end

	local count = 0
	local patch: SettingsPatch = {}
	for key, value in payload do
		count += 1
		if typeof(key) ~= "string" then
			return false, nil, "key"
		end
		if count > SettingsRules.MAX_PATCH_KEYS then
			return false, nil, "size"
		end
		if VOLUME_KEYS[key] == true then
			if not SettingsRules.isFiniteNumber(value) then
				return false, nil, "volume"
			end
			local volume = SettingsRules.normalizeVolume(value)
			if key == "BGMVolume" then
				patch.BGMVolume = volume
			else
				patch.SFXVolume = volume
			end
		elseif BOOLEAN_KEYS[key] == true then
			if typeof(value) ~= "boolean" then
				return false, nil, "boolean"
			end
			if key == "ShowDamageText" then
				patch.ShowDamageText = value
			elseif key == "ShowHealthNumbers" then
				patch.ShowHealthNumbers = value
			else
				patch.ReducedVFX = value
			end
		else
			return false, nil, "key"
		end
	end

	if count == 0 then
		return false, nil, "empty"
	end

	return true, patch, nil
end

function SettingsRules.regularLayout(): OptionsLayout
	return {
		Name = "regular",
		Columns = 1,
		PanelWidth = SettingsRules.PANEL_WIDTH,
		PanelHeight = SettingsRules.PANEL_HEIGHT,
		ContentX = SettingsRules.CONTENT_X,
		ContentWidth = SettingsRules.CONTENT_WIDTH,
		TitleHeight = SettingsRules.TITLE_HEIGHT,
		DailyY = SettingsRules.DAILY_RESET_Y,
		DailyHeight = SettingsRules.DAILY_RESET_HEIGHT,
		DailyTitleX = SettingsRules.DAILY_RESET_TITLE_X,
		DailyTitleWidth = SettingsRules.DAILY_RESET_TITLE_WIDTH,
		DailyValueX = SettingsRules.DAILY_RESET_VALUE_X,
		DailyValueWidth = SettingsRules.DAILY_RESET_VALUE_WIDTH,
		TabY = SettingsRules.TAB_Y,
		TabHeight = SettingsRules.TAB_HIT,
		PageY = SettingsRules.PAGE_Y,
		PageHeight = SettingsRules.PAGE_HEIGHT,
		FooterY = SettingsRules.FOOTER_Y,
		FooterHeight = SettingsRules.FOOTER_HEIGHT,
		UserY = SettingsRules.USER_ID_Y,
		UserHeight = SettingsRules.USER_ID_HEIGHT,
		HintHeight = SettingsRules.USER_ID_HINT_HEIGHT,
		SliderRowHeight = 76,
		ToggleRowHeight = SettingsRules.ROW_HIT,
		RowGap = 8,
		KnobSize = 24,
	}
end

-- 높이가 낮고 가로가 넉넉하면 같은 내용을 두 열로 눌러 담습니다. 스크롤로 넘기지 않습니다.
function SettingsRules.compactLayout(): OptionsLayout
	local width = 620
	local contentX = 12
	local contentWidth = width - contentX * 2
	local titleHeight = 44
	local dailyY = 44
	local dailyHeight = 32
	local tabY = 80
	local tabHeight = 44
	local pageY = 128
	local pageHeight = 96
	local footerY = 228
	local footerHeight = 44
	local userY = 276
	local userHeight = 63
	local valueWidth = 160
	local valueX = contentWidth - valueWidth - 8
	return {
		Name = "compact",
		Columns = 2,
		PanelWidth = width,
		PanelHeight = userY + userHeight + SettingsRules.PANEL_BOTTOM,
		ContentX = contentX,
		ContentWidth = contentWidth,
		TitleHeight = titleHeight,
		DailyY = dailyY,
		DailyHeight = dailyHeight,
		DailyTitleX = 12,
		DailyTitleWidth = valueX - 22,
		DailyValueX = valueX,
		DailyValueWidth = valueWidth,
		TabY = tabY,
		TabHeight = tabHeight,
		PageY = pageY,
		PageHeight = pageHeight,
		FooterY = footerY,
		FooterHeight = footerHeight,
		UserY = userY,
		UserHeight = userHeight,
		HintHeight = 19,
		SliderRowHeight = 76,
		ToggleRowHeight = 44,
		RowGap = 8,
		KnobSize = 24,
	}
end

function SettingsRules.fitScale(safeWidth: number, safeHeight: number, designWidth: number, designHeight: number): number
	if not SettingsRules.isFiniteNumber(safeWidth) or not SettingsRules.isFiniteNumber(safeHeight) then
		return 1
	end
	if not SettingsRules.isFiniteNumber(designWidth) or not SettingsRules.isFiniteNumber(designHeight) then
		return 1
	end
	if designWidth <= 0 or designHeight <= 0 or safeWidth < 1 or safeHeight < 1 then
		return 1
	end
	local innerWidth = safeWidth - SettingsRules.SAFE_GUTTER
	local innerHeight = safeHeight - SettingsRules.SAFE_GUTTER
	if innerWidth <= 0 or innerHeight <= 0 then
		return math.min(SettingsRules.MAX_SCALE, safeWidth / designWidth, safeHeight / designHeight)
	end
	return math.min(SettingsRules.MAX_SCALE, innerWidth / designWidth, innerHeight / designHeight)
end

function SettingsRules.optionsLayout(safeWidth: number, safeHeight: number): OptionsLayout
	local regular = SettingsRules.regularLayout()
	if not SettingsRules.isFiniteNumber(safeWidth) or not SettingsRules.isFiniteNumber(safeHeight) then
		return regular
	end
	if safeWidth < 1 or safeHeight < 1 then
		return regular
	end
	local shortWide = safeHeight <= 520 and safeWidth >= safeHeight * 1.35
	if not shortWide then
		return regular
	end
	local compact = SettingsRules.compactLayout()
	local regularScale = SettingsRules.fitScale(safeWidth, safeHeight, regular.PanelWidth, regular.PanelHeight)
	local compactScale = SettingsRules.fitScale(safeWidth, safeHeight, compact.PanelWidth, compact.PanelHeight)
	if compactScale > regularScale then
		return compact
	end
	return regular
end

-- 배율이 안전 영역보다 커지는 하한을 두지 않습니다. 예전 0.82 하한이 창을 왼쪽 위로 밀고 스크롤을 켰습니다.
function SettingsRules.computeScale(safeWidth: number, safeHeight: number): (number, boolean)
	local layout = SettingsRules.optionsLayout(safeWidth, safeHeight)
	return SettingsRules.fitScale(safeWidth, safeHeight, layout.PanelWidth, layout.PanelHeight), false
end

-- 0 은 손잡이 왼쪽이 트랙 시작, 1 은 손잡이 오른쪽이 트랙 끝, 0.5 는 손잡이 중심이 트랙 중심입니다.
function SettingsRules.knobOffset(ratio: number, trackWidth: number, knobSize: number): number
	if not SettingsRules.isFiniteNumber(trackWidth) or trackWidth <= 0 then
		return 0
	end
	local knob = if SettingsRules.isFiniteNumber(knobSize) then math.max(knobSize, 0) else 0
	local travel = math.max(trackWidth - knob, 0)
	local clamped = if SettingsRules.isFiniteNumber(ratio) then math.clamp(ratio, 0, 1) else 0
	return clamped * travel
end

function SettingsRules.buttonMargin(scale: number): number
	return math.max(12, 16 * scale)
end

function SettingsRules.hitPixels(designPixels: number, safeWidth: number, safeHeight: number): number
	local scale = SettingsRules.computeScale(safeWidth, safeHeight)
	return designPixels * scale
end

--[[
	ReducedVFX 일 때 이미 품질 배율이 반영된 입자 수를 50% 이하로 내립니다.
	0개까지 허용해 장식 섬광을 줄입니다. 끄면 호출 전 개수를 그대로 반환합니다.
]]
function SettingsRules.applyDecorativeCount(count: number, reduced: boolean): number
	if not SettingsRules.isFiniteNumber(count) or count <= 0 then
		return 0
	end
	if not reduced then
		return count
	end
	return math.max(0, math.floor(count * SettingsRules.DECORATIVE_FACTOR))
end

function SettingsRules.decideRequest(lastRequestId: number?, requestId: any): string
	if not SettingsRules.isFiniteNumber(requestId) then
		return "invalid"
	end
	local numeric = requestId :: number
	if numeric ~= math.floor(numeric) or numeric <= 0 or numeric > 1e15 then
		return "invalid"
	end
	if lastRequestId ~= nil and numeric == lastRequestId then
		return "duplicate"
	end
	if lastRequestId ~= nil and numeric < lastRequestId then
		return "stale"
	end
	return "apply"
end

function SettingsRules.allowRequest(timestamps: { number }, now: number): (boolean, { number })
	local kept = {}
	for _, timestamp in timestamps do
		if now - timestamp < SettingsRules.RATE_WINDOW_SECONDS then
			table.insert(kept, timestamp)
		end
	end
	if #kept >= SettingsRules.RATE_MAX_REQUESTS then
		return false, kept
	end
	table.insert(kept, now)
	return true, kept
end

function SettingsRules.decorativeRate(rate: number, reduced: boolean): number
	if not SettingsRules.isFiniteNumber(rate) or rate <= 0 then
		return 0
	end
	if not reduced then
		return rate
	end
	return rate * SettingsRules.DECORATIVE_FACTOR
end

return SettingsRules
