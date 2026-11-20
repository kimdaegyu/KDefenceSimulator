--!strict
--[[
	IngameConstants
	역할: 인게임 매치에서 쓰는 상수. 계정 데이터와 분리합니다.
	      소탕 일일 횟수만 로비와 인게임이 같은 값을 씁니다.
]]

export type EnergyConstants = {
	-- 인게임 시작 시 유저에게 최초 지급하는 에너지
	Starting: number,
}

export type SweepConstants = {
	-- 일반·나이트 소탕을 합산한 유저당 일일 횟수. UTC 0시에 초기화합니다.
	DailyLimit: number,
}

export type AreaEntryPadConstants = {
	-- Workspace.Areas.AreaN.AreaBase 위에 서서 진입창 게이지가 가득 차기까지 걸리는 시간(초).
	StandSeconds: number,
}

export type ElementDungeonCameraConstants = {
	-- 속성 던전에서 카메라 고정을 끈 뒤 줌인할 수 있는 최대 거리.
	ZoomInMax: number,
	-- 속성 던전에서 줌아웃할 수 있는 최대 거리.
	ZoomOutMax: number,
	-- 유저 캐릭터 Orientation.Y. 카메라는 이 방향의 뒤에서 캐릭터를 봅니다.
	CharacterYawDegrees: number,
}

export type PhaseCameraConstants = {
	-- 해상도 비율에 따라 40(핸드폰 874x402)~60(패드 1376x1032)으로 클라이언트에서 할당합니다.
	FieldOfView: number,
	-- 기본 FOV 대비 줌 변화량 최소. -0.5 이면 기본 FOV 의 50%까지 줌인.
	FovChangeMinPercent: number,
	-- 기본 FOV 대비 줌 변화량 최대. 0.3 이면 기본 FOV 의 130%까지 줌아웃.
	FovChangeMaxPercent: number,
	-- Ready 문구가 뜬 뒤 기본 FOV 대비 0 -> +0.3 -> 0 을 Ease-Out-In 으로 잇는 비율.
	ReadyFovSweepPercents: { number },
	-- 위 FOV 변화가 끝나는 시간(초).
	ReadyFovSweepSeconds: number,
	-- 줌인하여 캐릭터를 따라갈 때 Camera/Focus Y에 더하는 값.
	FollowYOffset: number,
	CameraX: number,
	CameraY: number,
	FocusX: number,
	FocusY: number,
	-- Phase 가운데 X. 캐릭터 자동 이동 목표와 동일합니다.
	CenterX: number,
	-- 단일 전장의 고정 Camera/Focus Z.
	PhaseZ: { number },
	-- 하위 호환용. 단일 고정 카메라에서는 사용하지 않습니다.
	DeadZone: number,
}

export type TeamYawDegrees = {
	Blue: number,
	Red: number,
}

export type FlyConstants = {
	-- Fly 유닛 월드 Y. 지형 높이와 무관하게 고정합니다.
	Height: number,
	-- 이동/대기 시 Orientation.X. 하늘에서 약간 아래를 내려 봅니다.
	MovePitchDegrees: number,
}

export type TowerCollapseConstants = {
	DurationSeconds: number,
	TargetY: number,
	ShakeStuds: number,
	ShakeCycles: number,
}

export type VFXConstants = {
	TowerDestroy: string,
	UnitDestroy: string,
}

export type AreaLightingPreset = {
	ClockTime: number,
	Brightness: number,
	ExposureCompensation: number,
	Ambient: Color3,
	OutdoorAmbient: Color3,
	Saturation: number,
	Contrast: number,
	TintColor: Color3,
}

export type RaidConstants = {
	-- 레이드 매치 제한 시간(초). 3분입니다.
	DurationSeconds: number,
	-- 결과 창에서 파티장이 재도전·로비로를 고른 뒤, 파티원이 답할 수 있는 시간(초).
	ContinuationVoteSeconds: number,
	-- User1~User4. 플레이 인원과 상관없이 타워를 모두 배치합니다.
	SlotCount: number,
	-- 실제 플레이어의 기본 자리입니다. StudioTest.RaidMember 가 켜지면 User2~User4 에 봇이 섭니다.
	ActiveSlot: number,
	-- 소환 좌표는 Distance 보다 이 값만큼 원점에 가깝습니다.
	SummonInset: number,
	TowerY: number,
	-- User1~User4 MainTower Orientation.Z. 원점을 보는 Y 회전과 함께 고정합니다.
	TowerRollDegrees: number,
	SummonY: number,
	-- 바닥 충돌이 확정되기 전 유저 캐릭터를 올려 두는 높이입니다.
	CharacterSummonY: number,
	BossY: number,
	-- BlueFaction/RedFaction MainTower 를 레이드에서 숨기는 Y.
	HiddenFactionTowerY: number,
	-- 주시 대상을 바꾸는 주기(초). 대상이 한 명이면 바꾸지 않습니다.
	FocusIntervalSeconds: number,
	-- 주시 대상이 바뀌기 전에 안내를 띄우는 시간(초).
	FocusWarningSeconds: number,
	-- 레이드 시작 에너지. 보스에게 첫 피해가 들어가기 전에는 충전되지 않습니다.
	StartingEnergy: number,
	-- 주시 대상 타워 HP 게이지 위 화살표 색.
	FocusArrowColor: Color3,
	-- 주시 화살표가 위아래로 한 번 왕복하는 시간(초).
	FocusArrowBobSeconds: number,
	-- Circle180 이 월드 Y축으로 시계방향 회전하는 속도(도/초).
	CircleYawDegreesPerSecond: number,
	-- 레이드에서 오오라 이펙트 입자 크기에 곱하는 배율입니다.
	AuraParticleSizeScale: number,
	-- 레이드에서 오오라 궤도 광점 크기에 곱하는 배율입니다.
	AuraMoteSizeScale: number,
	-- 레이드에서 오오라 궤도 광점 이동 속도에 곱하는 배율입니다.
	AuraMoteMoveSpeedScale: number,
	-- 레이드에서 오오라 시트 수치에 더하는 값입니다. 공격력·공격속도·피해 감소는 %p, 체력 회복은 HP/초입니다.
	RaidBonus: {
		HealthRegen: number,
		DamageReduction: number,
		AttackBonus: number,
		AttackSpeedBonus: number,
	},
}

export type RaidPartyListConstants = {
	-- 로비 서버가 공개 파티 목록을 MemoryStore에서 다시 읽는 최소 간격(초). 유저 요청이 있을 때만 적용됩니다.
	CacheSeconds: number,
	-- 한 번의 조회에서 모든 지역·단계를 합쳐 SortedMap에서 가져오는 최대 파티 수입니다.
	FetchCount: number,
}

export type StudioTestConstants = {
	Enabled: boolean,
	AreaId: number,
	Stage: number,
	-- Studio 레이드에서 User1 과 같은 스펙의 봇을 User2~User4 에 둡니다.
	RaidMember: boolean,
	-- 1~3. User2 부터 이 수만큼 봇을 만듭니다.
	RaidBotCount: number,
}

-- Studio 의 Lobby Place 에서만 읽습니다. 라이브 서버는 Enabled 가 true 여도 실행하지 않습니다.
export type LobbyLoadTestConstants = {
	Enabled: boolean,
	Count: number,
	TowerTierMin: number,
	TowerTierMax: number,
	AuraPowerMin: number,
	AuraPowerMax: number,
	-- "Random" 이면 데이터에 있는 오오라 타입 중 캐릭터마다 고릅니다.
	AuraType: string,
	Seed: number,
	-- "Dispersed" 또는 "Crowded".
	PlacementMode: string,
	MovementEnabled: boolean,
	MoveRadius: number,
	SpawnInterval: number,
}

export type PlayerCharacterConstants = {
	-- 인게임 투명화 시 캐릭터 몸 LocalTransparencyModifier. 1이면 완전 투명.
	BodyTransparency: number,
	-- 인게임 투명화 시 Highlight 외곽선 투명도.
	OutlineTransparency: number,
}

export type ProjectileConstants = {
	ReliableBatchSize: number,
	FallbackSpeed: number,
	UseUnreliableRemote: boolean,
	RemoteName: string,
	MinFlightTime: number,
	TargetHeightOffset: number,
	-- Trail 길이 ≈ Lifetime * 속도. 짧게 하려면 이 값을 줄입니다.
	TrailLifetime: number,
	TrailMaxLength: number,
}

export type SummonConstants = {
	-- 한 매치에서 RedTeam 개체가 실제로 공개되는 최소 간격(초).
	-- 주문 사이, 한 주문의 여러 개체, 묶음 사이에 공통으로 적용합니다.
	MinSpawnIntervalSeconds: number,
}

export type CombatBalanceConstants = {
	-- Collision 이 공중 대상에게 주는 추가 피해. 30 은 30% 이며 계산할 때 100 으로 나눕니다.
	CollisionVsAirDamageBonusPercent: number,
	-- AttackType.Tower 가 비Base 원거리 공격에게 받는 피해 감소. 위 보너스와 따로 조정합니다.
	TowerAttackerVsMobileRangedDamageReductionPercent: number,
	-- AttackType.Tower 가 보스에게 받는 피해. 150 은 150% 입니다.
	BossVsTowerAttackerDamagePercent: number,
	-- AttackType.Tower 가 보스에게 주는 피해. 50 은 50% 입니다.
	TowerAttackerVsBossDamagePercent: number,
}

local IngameConstants = {}

-- Studio 에서는 진단을 켭니다. 게시된 서버는 AllowLive 를 true 로 둔 내부 테스트만 켭니다.
-- Enabled 는 이 모듈을 읽을 때 서버와 클라이언트가 같은 규칙으로 정합니다.
IngameConstants.CombatDiagnostics = {
	AllowLive = false,
	Enabled = false,
	ReportInterval = 0.5,
	SpikeSeconds = 0.2,
	MotionGapSeconds = 0.75, -- 정지 유닛의 정상 0.5초 재전송과 구분
	CorrectionStuds = 1,
	MaxEvents = 20,
	-- 공통 서버 시각 기준 고정 구간. 길이와 보관 개수만 바꿉니다.
	BucketSeconds = 0.25,
	MaxBuckets = 24,
	-- 이동으로 추정된 유닛의 예측 소진이 이 시간 이상 이어지면 끊김 사건입니다.
	HitchPredictSeconds = 0.2,
	-- 같은 구간에 예측이 소진된 이동 유닛이 이 수 이상이면 끊김 사건입니다.
	HitchPredictUnits = 4,
	HitchNoticeSeconds = 0.75,
	HitchVisualWaitSeconds = 0.25,
	MaxHitchEvents = 8,
}

function IngameConstants.resolveCombatDiagnostics(isStudio: boolean, allowLive: boolean?): boolean
	if allowLive == true then
		return true
	end
	return isStudio == true
end

do
	local studio = false
	pcall(function()
		studio = game:GetService("RunService"):IsStudio() == true
	end)
	IngameConstants.CombatDiagnostics.Enabled = IngameConstants.resolveCombatDiagnostics(
		studio,
		IngameConstants.CombatDiagnostics.AllowLive
	)
end

-- Mode "Replicated" 는 서버 모델을 Workspace.Units 로 복제합니다.
-- "ClientVisual" 은 권한 모델을 서버에 두고 표시 모델만 클라이언트가 만듭니다.
-- VisualFidelity "Simplified" 는 표시 비교용이며 전투 규칙은 바꾸지 않습니다.
IngameConstants.UnitPresentation = {
	Mode = "ClientVisual",
	VisualFidelity = "Full",
	RemoteName = "UnitPresentation",
	SpawnBatchMax = 8,
	SpawnBatchDelay = 0.05,
	StateBatchMax = 24,
	StateBatchDelay = 0.05,
	MaxQueuedSpawns = 48,
	MaxQueuedStates = 192,
	PendingTtl = 3,
	MaxRememberedRemovals = 128,
	PoolPerType = 8,
	PoolTotal = 48,
	CreatesPerFrame = 1,
	ReusesPerFrame = 4,
	WarmPerType = 2,
	ServerPoolPerType = 12,
	ServerPoolTotal = 96,
}

-- Lobby Place 와 Game Place 화면 우하단에 표시하는 빌드 버전입니다.
IngameConstants.Version = "1.0.0"

-- 서버 판정 주기와 별개인 화면 위치 전송/표시 설정 (초).
IngameConstants.UnitMotion = {
	-- 움직이는 유닛의 위치 패킷 횟수. Heartbeat 매 틱이 아닙니다.
	SendRate = 10,
	-- 클라이언트 표시 시각은 서버 시각에서 이 값만큼 뒤입니다.
	InterpolationDelay = 0.15,
	-- 최신 샘플 이후로 직전 속도를 유지하는 상한.
	MaxExtrapolation = 0.2,
	-- 수신이 다시 이어질 때 위치·회전 오차를 줄이는 시간.
	CorrectionSeconds = 0.15,
	-- exp(-경과 * CorrectionDecay / CorrectionSeconds). 4면 위 시간 동안 약 e^-4까지 줄어듭니다.
	CorrectionDecay = 4,
	-- 정지 유닛의 절대 좌표 재전송 간격.
	StationaryRefreshSeconds = 2,
	-- 정지 직후 같은 좌표를 이 횟수만큼 더 보낸 다음 재전송 간격으로 줄입니다.
	StationaryConfirmSends = 2,
	-- 클라이언트 보간 이력. 넘치면 가장 오래된 샘플을 버립니다.
	MaxHistorySamples = 8,
	-- 이 간격보다 긴 두 샘플의 속도는 예측에 쓰지 않습니다.
	MaxVelocitySampleGap = 0.3,
	-- 마지막 송신 자세와의 차이가 이 값 이하면 위치 변화로 보지 않습니다.
	-- 비교 기준은 마지막 송신값이라 오차는 이 거리를 넘어 쌓이지 않습니다.
	PositionSendEpsilon = 0.08,
	-- Look/Up 모두 이 각도 이하면 미세 회전으로 보고 생략합니다. 넉백·타깃 전환처럼 더 큰 회전은 보냅니다.
	FacingSendDegrees = 2.5,
	-- "Compact" 는 위치 3실수 + 오일러 0.01도. "CFrame" 은 이전 12성분 포맷으로 되돌립니다.
	-- 좌표는 전장 범위를 정수로 자르지 않습니다. CFrame 성분과 같은 f32 입니다.
	PacketFormat = "Compact",
	-- 압축 배치 1개: 헤더 16 + 유닛당 32바이트. 12유닛은 400바이트로 비신뢰 1000바이트 안에 있습니다.
	-- 호출 횟수를 줄이려고 이 개수를 늘리지 않습니다.
	MaxUnitsPerPacket = 24,
	RemoteName = "UnitMotion",
	ControlRemoteName = "UnitMotionControl",
}

IngameConstants.MovementRecovery = {
	StuckSeconds = 1.2,
	ProgressStuds = 0.35,
	FailedSlotCooldown = 2.4,
}

IngameConstants.Energy = {
	Starting = 1,
} :: EnergyConstants

IngameConstants.Sweep = {
	DailyLimit = 20,
} :: SweepConstants

IngameConstants.AreaEntryPad = {
	StandSeconds = 1.2,
} :: AreaEntryPadConstants

-- 속성 던전만 카메라 고정을 끄고 이 거리 안에서 줌합니다.
IngameConstants.ElementDungeonCamera = {
	ZoomInMax = 15,
	ZoomOutMax = 70,
	CharacterYawDegrees = -90,
} :: ElementDungeonCameraConstants

-- 패드형 1376x1032 → FOV 60, 핸드폰형 874x402 → FOV 40. 그 사이 비율은 선형 보간합니다.
local PHASE_CAMERA_PAD_RESOLUTION = Vector2.new(1376, 1032)
local PHASE_CAMERA_PHONE_RESOLUTION = Vector2.new(874, 402)
local PHASE_CAMERA_FOV_PAD = 60
local PHASE_CAMERA_FOV_PHONE = 40

IngameConstants.PhaseCamera = {
	FieldOfView = PHASE_CAMERA_FOV_PHONE,
	FovChangeMinPercent = -0.5,
	FovChangeMaxPercent = 0.3,
	ReadyFovSweepPercents = { 0, 0.3, 0 },
	ReadyFovSweepSeconds = 2,
	FollowYOffset = -5,
	CameraX = -55,
	CameraY = 37,
	FocusX = 0,
	FocusY = 8,
	CenterX = 0,
	PhaseZ = { 0 },
	DeadZone = 4,
} :: PhaseCameraConstants

function IngameConstants.applyPhaseCameraFieldOfView(viewportSize: Vector2)
	if viewportSize.X <= 0 or viewportSize.Y <= 0 then
		return
	end

	local padAspect = PHASE_CAMERA_PAD_RESOLUTION.X / PHASE_CAMERA_PAD_RESOLUTION.Y
	local phoneAspect = PHASE_CAMERA_PHONE_RESOLUTION.X / PHASE_CAMERA_PHONE_RESOLUTION.Y
	local aspect = viewportSize.X / viewportSize.Y
	local span = phoneAspect - padAspect
	local alpha = 0
	if span ~= 0 then
		alpha = math.clamp((aspect - padAspect) / span, 0, 1)
	end

	IngameConstants.PhaseCamera.FieldOfView = PHASE_CAMERA_FOV_PAD
		+ (PHASE_CAMERA_FOV_PHONE - PHASE_CAMERA_FOV_PAD) * alpha
end

-- 세로 시야각과 화면 높이에서 카메라 깊이 1픽셀이 차지하는 월드 높이입니다.
function IngameConstants.verticalStudsPerPixel(depth: number, fieldOfViewDegrees: number, viewportY: number): number
	if depth <= 0 or viewportY < 1 then
		return 0
	end
	return (2 * depth * math.tan(math.rad(fieldOfViewDegrees) * 0.5)) / viewportY
end

-- 디바이스 시뮬레이터에서 맞춰 둔 패드 화면입니다.
-- 실제 폰은 세로가 더 짧아 같은 픽셀 게이지가 유닛을 더 많이 덮습니다.
function IngameConstants.referenceVerticalStudsPerPixel(depth: number): number
	return IngameConstants.verticalStudsPerPixel(depth, PHASE_CAMERA_FOV_PAD, PHASE_CAMERA_PAD_RESOLUTION.Y)
end

IngameConstants.TeamYawDegrees = {
	Blue = 0,
	Red = 180,
} :: TeamYawDegrees

IngameConstants.Fly = {
	Height = 8,
	MovePitchDegrees = -30,
} :: FlyConstants

-- Normal / Event 는 같은 낮 조명입니다. Element 는 같은 낮 조명에 ClockTime 0 입니다.
-- Raid 는 Element 와 같은 조명을 씁니다. Night 는 나이트 모드 조명입니다.
local DAY_AREA_LIGHTING: AreaLightingPreset = {
	ClockTime = 14.5,
	Brightness = 2,
	ExposureCompensation = 0,
	Ambient = Color3.fromRGB(110, 110, 110),
	OutdoorAmbient = Color3.fromRGB(150, 150, 150),
	Saturation = 0,
	Contrast = 0,
	TintColor = Color3.fromRGB(255, 255, 255),
}

local ELEMENT_AREA_LIGHTING: AreaLightingPreset = {
	ClockTime = 0,
	Brightness = 3.5,
	ExposureCompensation = DAY_AREA_LIGHTING.ExposureCompensation,
	Ambient = Color3.fromRGB(200, 200, 200),
	OutdoorAmbient = Color3.fromRGB(180, 180, 180),
	Saturation = DAY_AREA_LIGHTING.Saturation,
	Contrast = DAY_AREA_LIGHTING.Contrast,
	TintColor = DAY_AREA_LIGHTING.TintColor,
}

local NIGHT_AREA_LIGHTING: AreaLightingPreset = {
	ClockTime = 2,
	Brightness = 0,
	ExposureCompensation = -0.1,
	Ambient = Color3.fromRGB(10, 10, 10),
	OutdoorAmbient = Color3.fromRGB(95, 110, 145),
	Saturation = -0.08,
	Contrast = 0.05,
	TintColor = Color3.fromRGB(205, 220, 255),
}

IngameConstants.AreaLighting = {
	Normal = DAY_AREA_LIGHTING,
	Event = DAY_AREA_LIGHTING,
	Night = NIGHT_AREA_LIGHTING,
	Element = ELEMENT_AREA_LIGHTING,
	Raid = ELEMENT_AREA_LIGHTING,
} :: { [string]: AreaLightingPreset }

IngameConstants.RaidPartyList = {
	CacheSeconds = 4,
	FetchCount = 120,
} :: RaidPartyListConstants

IngameConstants.Raid = {
	DurationSeconds = 180,
	ContinuationVoteSeconds = 20,
	SlotCount = 4,
	ActiveSlot = 1,
	SummonInset = 8,
	TowerY = 1.5,
	TowerRollDegrees = -90,
	SummonY = 0.5,
	CharacterSummonY = 10,
	BossY = 0,
	HiddenFactionTowerY = -50,
	FocusIntervalSeconds = 35,
	FocusWarningSeconds = 5,
	StartingEnergy = 10,
	FocusArrowColor = Color3.fromRGB(255, 30, 30),
	FocusArrowBobSeconds = 0.3,
	CircleYawDegreesPerSecond = 3,
	AuraParticleSizeScale = 2,
	AuraMoteSizeScale = 5,
	AuraMoteMoveSpeedScale = 5,
	RaidBonus = {
		HealthRegen = 1500,
		DamageReduction = 20,
		AttackBonus = 20,
		AttackSpeedBonus = 20,
	},
} :: RaidConstants

IngameConstants.VFX = {
	TowerDestroy = "TowerDestroy",
	UnitDestroy = "UnitDestroy",
} :: VFXConstants

IngameConstants.TowerCollapse = {
	DurationSeconds = 1,
	TargetY = -4.0,
	ShakeStuds = 1.25,
	ShakeCycles = 12,
} :: TowerCollapseConstants

-- Studio 단독 실행 시 Lobby TeleportData 대신 사용합니다.
IngameConstants.StudioTest = {
	Enabled = true,
	AreaId = 1001,
	Stage = 11,
	RaidMember = true,
	RaidBotCount = 3,
} :: StudioTestConstants

-- Studio Lobby 가상 캐릭터 부하 테스트. 값을 바꾼 뒤 Play 하거나, 실행 중 이 테이블을 고치고 start 를 다시 호출합니다.
-- 라이브 서버는 LobbyLoadTestService 가 이 값을 무시합니다.
IngameConstants.LobbyLoadTest = {
	Enabled = false,
	Count = 45,
	TowerTierMin = 1,
	TowerTierMax = 10,
	AuraPowerMin = 1,
	AuraPowerMax = 20,
	AuraType = "Random",
	Seed = 20261116,
	PlacementMode = "Dispersed",
	MovementEnabled = false,
	MoveRadius = 12,
	SpawnInterval = 0.05,
} :: LobbyLoadTestConstants

IngameConstants.PlayerCharacter = {
	BodyTransparency = 0.99,
	OutlineTransparency = 0.425,
} :: PlayerCharacterConstants

IngameConstants.Summon = {
	MinSpawnIntervalSeconds = 0.2,
} :: SummonConstants

IngameConstants.Combat = {
	CollisionVsAirDamageBonusPercent = 30,
	TowerAttackerVsMobileRangedDamageReductionPercent = 30,
	BossVsTowerAttackerDamagePercent = 150,
	TowerAttackerVsBossDamagePercent = 50,
} :: CombatBalanceConstants

IngameConstants.Projectile = {
	ReliableBatchSize = 32,
	FallbackSpeed = 20,
	UseUnreliableRemote = true,
	RemoteName = "ProjectileVisualEvent",
	MinFlightTime = 0.05,
	TargetHeightOffset = 2,
	TrailLifetime = 0.03,
	TrailMaxLength = 2,
} :: ProjectileConstants

return IngameConstants
