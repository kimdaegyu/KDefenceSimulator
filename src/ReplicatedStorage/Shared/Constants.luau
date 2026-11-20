--!strict
--[[
	Constants
	역할: 프로젝트 전반에서 참조하는 게임플레이 상수 모음.
]]

export type EnergyConstants = {
	Min: number,
	Max: number,
}

export type MatchConstants = {
	DurationSeconds: number,
	-- 나이트·이벤트 매치 제한 시간(초). 일반 모드는 DurationSeconds, 레이드는 IngameConstants.Raid 입니다.
	NightDurationSeconds: number,
	FeverStartSeconds: number,
	-- Workspace.Map 및 필수 자식을 기다리는 최대 시간 (초). 항목마다 따로 기다리지 않습니다.
	MapLoadTimeoutSeconds: number,
	-- 인게임 진입 후 Ready 큐 전까지 화면 반투명만 유지하는 시간 (초)
	PrepOverlaySeconds: number,
	-- Ready 큐 표시 시간 (초)
	PrepReadySeconds: number,
	-- GO! 큐 표시 시간 (초). 종료 직후 일반 모드 타이머가 시작됩니다.
	PrepGoSeconds: number,
	-- Go 큐가 보인 뒤 BgmMatch 를 시작하기까지 기다리는 시간 (초).
	BgmMatchDelayAfterGoSeconds: number,
	-- Ready 이후 Go 전까지 유닛 모델·Walk/Attack 프리로드를 기다리는 최대 시간 (초)
	AnimPreloadTimeoutSeconds: number,
	-- 이 시간 이내 소환되는 유닛의 Walk/Attack 을 매치 시작 전에 받습니다.
	EarlySummonPreloadSeconds: number,
}

export type UnitConstants = {
	DefaultLevel: number,
	-- 스테이지 Blue MainTower 로 배치하는 유닛 Id. 외형은 UnitDataSheet.UnitAsset 을 따릅니다.
	BluePlayerTowerUnitId: number,
}

export type DeckConstants = {
	-- 플레이어가 장착하는 유닛 칸 수. 저장 칸 UnitSlot1부터 이 개수까지 사용합니다.
	SlotCount: number,
	-- 인게임 손패 칸 수. 나머지는 Next 대기열입니다.
	HandSlotCount: number,
}

export type SoundIds = {
	BgmMatch: number,
	UnitHit: number,
}

export type SoundConstants = {
	BgmVolume: number,
	SfxVolume: number,
	-- 동일 SFX 키당 동시에 재생 가능한 최대 Sound 인스턴스 수
	MaxConcurrentSfx: number,
	-- 동일 SFX 재호출을 무시하는 최소 간격 (초)
	SfxCooldownSeconds: number,
	Ids: SoundIds,
}

export type PlayerDataConstants = {
	DataStoreName: string,
	-- 다른 시스템이 PlayerDataService.waitFor 로 로드를 기다리는 최대 시간 (초)
	LoadTimeoutSeconds: number,
	-- 본계정 키와 분리된 원본 백업. 마이그레이션 전에만 쓰고, 게임 저장소로 쓰지 않습니다.
	BackupStoreName: string,
	-- false면 읽기는 압축본과 기존 형식을 모두 받고, 저장은 기존 형식만 합니다.
	-- 모든 서버가 이 빌드를 실행한 뒤에만 true로 바꿉니다.
	WriteCompressed: boolean,
}

export type ItemIdConstants = {
	Gold: number,
	Ruby: number,
	CommonShardTicket: number,
	RareShardTicket: number,
	EpicShardTicket: number,
	LegendaryShardTicket: number,
	ChampionShardTicket: number,
	AuraShard: number,
	Orb: number,
	NormalSummonTicket: number,
	SpecialSummonTicket: number,
}

export type PlaceIdConstants = {
	Lobby: number,
	Game: number,
}

export type TowerTierNoticeConstants = {
	-- 등장 연출이 최종 크기로 정착한 뒤 유지하는 시간(초).
	HoldSeconds: number,
	-- 유지가 끝난 뒤 사라지는 시간(초).
	FadeSeconds: number,
	-- 작게 시작한 팝업이 최대 크기까지 커지는 시간(초).
	IntroGrowSeconds: number,
	-- 최대 크기에서 최종 크기로 돌아오는 시간(초).
	IntroSettleSeconds: number,
	-- 등장 시작 배율. 1이 최종 크기입니다.
	IntroStartScale: number,
	-- 빠르게 커지는 순간의 배율.
	IntroPeakScale: number,
	-- 정착 배율.
	IntroSettleScale: number,
	-- ReducedVFX일 때 확대 없이 페이드만 하는 시간(초).
	ReducedIntroSeconds: number,
	-- 유령 폭죽 개수. 터치 기기는 기존 낮은 품질 배율을 곱합니다.
	BurstCount: number,
	-- ReducedVFX에서는 폭죽을 생략합니다.
	BurstReducedCount: number,
	-- 폭죽 전체가 사라지기까지의 시간(초). 유지 시간과 따로 계산합니다.
	BurstSeconds: number,
	-- 유령마다 어긋나는 생성 지연의 최대 시간(초).
	BurstSpawnWindow: number,
	BurstMinSize: number,
	BurstMaxSize: number,
	-- 기준 화면의 짧은 변 780px일 때 퍼지는 거리(px).
	BurstTravel: number,
}

export type TitleOverheadConstants = {
	-- 기본 자세의 머리 중심에서 이름 하단까지의 거리(스터드). 작을수록 몸통에 가깝습니다.
	BodyClearance: number,
}

export type LoadingConstants = {
	FadeOutSeconds: number,
	LobbyDataTimeoutSeconds: number,
	LobbyHudTimeoutSeconds: number,
	ServerDataTimeoutSeconds: number,
	ServerAreaTimeoutSeconds: number,
	ReplicationTimeoutSeconds: number,
	ContentTimeoutSeconds: number,
	StreamingTimeoutSeconds: number,
	ClientSystemsTimeoutSeconds: number,
	-- 서버 지역·유닛 준비가 끝난 뒤 매치 오너의 준비 신호를 기다리는 시간(초).
	OwnerReadyTimeoutSeconds: number,
	-- 최초 시도를 포함한 콘텐츠 로딩 횟수. 시간 초과는 성공으로 세지 않습니다.
	MaxContentAttempts: number,
	StatusDotIntervalSeconds: number,
	-- 레이드 이동 전 클라이언트가 로딩 화면을 올렸다는 응답을 기다리는 시간입니다.
	-- 이 시간이 지나도 이동은 계속합니다.
	TeleportGuiAckSeconds: number,
}

local LoadingPolicy = require(script.Parent:WaitForChild("LoadingPolicy"))
local IngameConstants = require(script.Parent:WaitForChild("IngameConstants"))

local Constants = {}

Constants.Energy = {
	Min = 0,
	Max = 10,
} :: EnergyConstants

Constants.Match = {
	DurationSeconds = 300,
	NightDurationSeconds = 420,
	FeverStartSeconds = 120,
	MapLoadTimeoutSeconds = 10,
	PrepOverlaySeconds = 3,
	PrepReadySeconds = 2,
	PrepGoSeconds = 1,
	BgmMatchDelayAfterGoSeconds = 2,
	AnimPreloadTimeoutSeconds = 15,
	EarlySummonPreloadSeconds = 15,
} :: MatchConstants

function Constants.getMatchDurationSeconds(areaType: string?): number
	if areaType == "Raid" then
		return IngameConstants.Raid.DurationSeconds
	end
	if areaType == "Night" or areaType == "Event" then
		return Constants.Match.NightDurationSeconds
	end
	return Constants.Match.DurationSeconds
end

function Constants.getMatchPreparationDurationSeconds(): number
	return Constants.Match.PrepOverlaySeconds
		+ Constants.Match.PrepReadySeconds
		+ Constants.Match.PrepGoSeconds
end

Constants.Unit = {
	DefaultLevel = 1,
	BluePlayerTowerUnitId = 2,
} :: UnitConstants

Constants.Deck = {
	SlotCount = 8,
	HandSlotCount = 4,
} :: DeckConstants

-- 재생 음원과 행 설정은 SoundDataSheet 가 담당합니다. Ids 는 이전 자리이며 런타임에서 읽지 않습니다.
Constants.Sound = {
	BgmVolume = 0.45,
	SfxVolume = 0.7,
	MaxConcurrentSfx = 4,
	SfxCooldownSeconds = 0.04,
	Ids = {
		BgmMatch = 0,
		UnitHit = 0,
	},
} :: SoundConstants

-- DataStoreName 을 바꾸면 기존 저장 데이터와 분리됩니다. 운영 중에는 변경하지 마세요.
Constants.PlayerData = {
	DataStoreName = "PlayerData",
	LoadTimeoutSeconds = 30,
	BackupStoreName = "PlayerDataBackup_v1",
	WriteCompressed = true,
} :: PlayerDataConstants

-- 운영 작업과 테스트 프로필은 유저 본계정 저장소와 키를 공유하지 않습니다.
Constants.AdminData = {
	OperationStoreName = "AdminOperations_v1",
	TestProfileStoreName = "AdminTestProfiles_v1",
	TestSessionStoreName = "AdminTestSessions_v1",
	ReceiptAuditStoreName = "ReceiptAudit_v1",
}

-- 공통 로딩. 고정 대기나 game:IsLoaded() 로 준비 완료를 판단하지 않습니다.
-- 매치는 한 명만 이동하는 솔로 세션입니다. 준비 신호는 매치 오너만 필요하며,
-- 다른 플레이어가 응답하지 않아도 오너 제한 시간 안에 시작합니다. 오너가 없으면 시작하지 않습니다.
Constants.Loading = {
	FadeOutSeconds = 0.3,
	LobbyDataTimeoutSeconds = 30,
	LobbyHudTimeoutSeconds = 20,
	-- 문서 열기 재시도 두 패스(첫 개방과 SessionLocked 후 Steal 1회)의 유한 한도입니다.
	ServerDataTimeoutSeconds = LoadingPolicy.documentOpenBudgetSeconds(),
	ServerAreaTimeoutSeconds = 40,
	ReplicationTimeoutSeconds = 30,
	ContentTimeoutSeconds = 20,
	StreamingTimeoutSeconds = 15,
	ClientSystemsTimeoutSeconds = 20,
	OwnerReadyTimeoutSeconds = 50,
	MaxContentAttempts = 2,
	StatusDotIntervalSeconds = 0.4,
	TeleportGuiAckSeconds = 3,
} :: LoadingConstants

-- 로비 타워 티어 상승 알림. 컨트롤러에 시간·배율·개수를 다시 적지 않습니다.
Constants.TowerTierNotice = {
	HoldSeconds = 5,
	FadeSeconds = 0.5,
	IntroGrowSeconds = 0.16,
	IntroSettleSeconds = 0.12,
	IntroStartScale = 0.55,
	IntroPeakScale = 1.1,
	IntroSettleScale = 1,
	ReducedIntroSeconds = 0.12,
	BurstCount = 48,
	BurstReducedCount = 0,
	BurstSeconds = 0.85 / 1.5,
	BurstSpawnWindow = 0.08,
	BurstMinSize = 30,
	BurstMaxSize = 54,
	BurstTravel = 252,
} :: TowerTierNoticeConstants

-- 로비 머리 위 이름·타이틀. 몸통 기본 자세의 머리 중심에서 이름까지 띄우는 거리입니다.
Constants.TitleOverhead = {
	BodyClearance = 1.5,
} :: TitleOverheadConstants

-- ItemDataSheet.Id
Constants.ItemId = {
	Gold = 1,
	Ruby = 2,
	CommonShardTicket = 11,
	RareShardTicket = 12,
	EpicShardTicket = 13,
	LegendaryShardTicket = 14,
	ChampionShardTicket = 15,
	AuraShard = 16,
	Orb = 17,
	NormalSummonTicket = 18,
	SpecialSummonTicket = 19,
} :: ItemIdConstants

-- PlayerData.Items 에 저장되는 ItemDataSheet.Id 인지 확인합니다.
function Constants.isStoredItemId(itemId: number): boolean
	return itemId == Constants.ItemId.Gold
		or itemId == Constants.ItemId.Ruby
		or itemId == Constants.ItemId.CommonShardTicket
		or itemId == Constants.ItemId.RareShardTicket
		or itemId == Constants.ItemId.EpicShardTicket
		or itemId == Constants.ItemId.LegendaryShardTicket
		or itemId == Constants.ItemId.ChampionShardTicket
		or itemId == Constants.ItemId.AuraShard
		or itemId == Constants.ItemId.Orb
		or itemId == Constants.ItemId.NormalSummonTicket
		or itemId == Constants.ItemId.SpecialSummonTicket
end

-- Play 버튼·결과창 OK 가 오가는 Place ID.
-- 값은 EnvironmentConfig 가 현재 Universe 로 정합니다. 등록되지 않은 Universe 는 0 이라 이동하지 않습니다.
local EnvironmentConfig = require(script.Parent:WaitForChild("EnvironmentConfig"))
local lobbyPlaceId = EnvironmentConfig.GetLobbyPlaceId()
local gamePlaceId = EnvironmentConfig.GetGamePlaceId()
Constants.PlaceId = {
	Lobby = if typeof(lobbyPlaceId) == "number" then lobbyPlaceId else 0,
	Game = if typeof(gamePlaceId) == "number" then gamePlaceId else 0,
} :: PlaceIdConstants

return Constants
