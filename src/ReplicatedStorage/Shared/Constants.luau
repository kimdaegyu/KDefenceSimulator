--!strict
--[[
	Constants
	역할: 프로젝트 전반에서 참조하는 게임플레이 상수 모음.
]]

export type EnergyConstants = {
	Min: number,
	Max: number,
	RegenPerSecond: number,
}

export type MatchConstants = {
	DurationSeconds: number,
	FeverStartSeconds: number,
	-- Workspace.Map 및 필수 자식을 기다리는 최대 시간 (초). 항목마다 따로 기다리지 않습니다.
	MapLoadTimeoutSeconds: number,
	-- 인게임 진입 후 Ready 큐 전까지 화면 반투명만 유지하는 시간 (초)
	PrepOverlaySeconds: number,
	-- Ready 큐 표시 시간 (초)
	PrepReadySeconds: number,
	-- GO! 큐 표시 시간 (초). 종료 직후 7분 타이머가 시작됩니다.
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

local Constants = {}

Constants.Energy = {
	Min = 0,
	Max = 10,
	RegenPerSecond = 1,
} :: EnergyConstants

Constants.Match = {
	DurationSeconds = 420,
	FeverStartSeconds = 120,
	MapLoadTimeoutSeconds = 10,
	PrepOverlaySeconds = 3,
	PrepReadySeconds = 2,
	PrepGoSeconds = 1,
	BgmMatchDelayAfterGoSeconds = 2,
	AnimPreloadTimeoutSeconds = 15,
	EarlySummonPreloadSeconds = 15,
} :: MatchConstants

function Constants.getMatchPreparationDurationSeconds(): number
	return Constants.Match.PrepOverlaySeconds
		+ Constants.Match.PrepReadySeconds
		+ Constants.Match.PrepGoSeconds
end

Constants.Unit = {
	DefaultLevel = 1,
	BluePlayerTowerUnitId = 2,
} :: UnitConstants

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
} :: PlayerDataConstants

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
Constants.PlaceId = {
	Lobby = 98623438739756,
	Game = 71376658886423,
} :: PlaceIdConstants

return Constants
