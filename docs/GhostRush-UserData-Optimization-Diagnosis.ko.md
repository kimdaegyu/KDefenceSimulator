# Ghost Rush UserData 저장 구조 및 용량 최적화 진단

진단일: 2026-11-11  
범위: 현재 구현의 읽기 전용 진단. 저장 구조, 저장 데이터, 지급·영수증·운영 코드는 변경하지 않았다.

코드에서 이 데이터는 `UserData`가 아니라 `PlayerData`다. DataStore 이름은 `PlayerData`, 키는 유저 Id 문자열이다. 아래에서는 요청서의 UserData와 코드의 PlayerData를 같은 문서로 본다.

## 결론

저장 용량의 상한은 콘텐츠 완료 기록이 아니라, 이미 개수 제한이 있는 문자열 장부와 제한이 없는 결제 원장이다. 현재 카탈로그를 모두 완료한 장기 계정을 시뮬레이션하면 공백 없는 JSON이 약 30KB다. 요청서의 테스트 계정 약 10KB는 그 중간 상태로 설명된다. Roblox DataStore 값 한도는 4MB이므로 지금 크기만으로 한도에 닿지는 않는다.

안전하게 줄일 수 있는 부분은 메모리 안의 필드 이름을 유지한 채, DataStore에 쓰기 직전에만 유닛·지역·덱·패스 수령·속성 던전 주간 기록을 짧은 배열과 비트로 바꾸는 계층이다. 결제 원장, 소탕 영수증, 운영 적용 ID, 레이드 정산 장부, 속성 던전 마지막 정산은 압축 과정에서 항목을 지우면 안 된다.

이 계층을 넣기 전에 Lobby Place와 Game Place가 모두 옛 형식과 새 형식을 읽어야 한다. 지금 `PlayerDataSchema.reconcile`은 모르는 필드를 버리고, 유닛 배열 같은 다른 모양은 레벨 1·조각 0으로 되돌린 뒤 그 결과를 다시 저장한다. 옛 서버가 압축본을 열면 진행 기록이 덮인다.

## 1. 현재 아키텍처

프로필은 ProfileService나 ProfileStore가 아니다. `anthony0br/DocumentService` v1.2.2를 `src/ServerStorage/Packages/DocumentService`에 벤더링하고, `PlayerDataService`가 그 세션 잠금 문서를 감싼다.

한 키에 저장되는 값은 게임 데이터 자체가 아니라 잠금 봉투다.

| 봉투 필드 | 역할 |
|---|---|
| `documentServiceSchemaVersion` | DocumentService 내부 형식. 현재 상수 `0` |
| `sessionLockId` | 이 서버 세션의 UUID |
| `lockTimestamp` | 잠금 시각. 600초가 지나면 만료 |
| `isLocked` | 세션 잠금 여부. 닫을 때 `false` |
| `dataSchemaVersion` | DocumentService 마이그레이션 인덱스. `migrations`가 비어 있어 `0` |
| `lastCompatibleVersion` | 이 데이터와 호환되는 최소 서버. 비호환 마이그레이션이 없으면 `0` |
| `data` | `PlayerData` |

`PlayerData.Version`은 `2`다. `PlayerDataSchema.reconcile`이 열 때마다 이 값을 2로 다시 쓴다. 저장 포맷 버전으로는 쓰이지 않는다. 필드를 추가할 때는 버전을 올리지 않고 reconcile이 기본값을 채운다. 필드 의미나 형식을 바꿀 때만 버전을 올리고 `PlayerDataService`의 `migrations`에 변환을 넣으라고 주석이 적혀 있으나, 그 배열은 현재 빈 테이블이다.

```111:121:src/ServerScriptService/Services/PlayerDataService.luau
	local created = DocumentService.DocumentStore.new({
		dataStore = DataStoreService:GetDataStore(Constants.PlayerData.DataStoreName) :: any,
		check = PlayerDataSchema.check,
		default = PlayerDataSchema.createDefault(),
		migrations = {},
		lockSessions = true,
		bindToClose = false,
	})
```

DataStore는 Lua 테이블을 그대로 받는다. 서버가 JSON 문자열을 만들어 저장하지는 않는다. 공백 없는 JSON 크기는 Roblox가 값을 직렬화한 결과에 해당하고, 진단용 바이트 수는 `PlayerDataService.getProfileDiagnostics`가 `HttpService:JSONEncode`로 봉투 안의 `data`만 잰다.

메모리에서는 `PlayerDataService.update`가 reconcile된 사본을 고치고 `Document:SetCache`에 넣는다. 이 호출은 DataStore를 치지 않는다. 클라이언트에는 `PlayerDataSync` RemoteEvent로 같은 구조가 전달된다. 저장 전용 압축을 메모리 구조와 분리하면 로비·인게임 UI와 운영툴의 인메모리 조회는 지금 필드를 그대로 본다.

## 2. 저장·로드 코드 경로

| 단계 | 위치 |
|---|---|
| 기본값 | `PlayerDataSchema.createDefault` |
| 스타터 유닛·구슬 | `PlayerDataSchema.grantStarterContent`, `PlayerDataService.applyStarterContent`, `applyTowerTierNoticeBaseline` |
| 오픈 | `PlayerDataService.openDocument` → `DocumentStore:GetDocument(tostring(userId))` → `Document:OpenAndUpdate(PlayerDataSchema.reconcile)` |
| 세션 잠금 재시도 | `SessionLockedError`이면 `Document:Steal` 후 `OpenAndUpdate` 한 번 |
| 검증 | `PlayerDataSchema.check`. 테이블이면 `true`. DocumentService는 boolean만 사용 |
| 보정 | `PlayerDataSchema.reconcile`. 누락은 기본값, 스키마 밖 필드는 제거 |
| 인메모리 갱신 | `PlayerDataService.update` |
| 즉시 저장 | `PlayerDataService.saveNow` / `saveNowAwait` → `Document:Save` → `Document:Update` → `SaveUtil.updateAsync` → `UpdateAsync` |
| 자동 저장 | `Document`의 `AUTOSAVE_INTERVAL = 150`초 |
| 퇴장 | `Players.PlayerRemoving` → `closeSession` → `Document:Close`. 잠금을 풀며 마지막 저장 |
| 서버 종료 | `PlayerDataService.onGameClose` → `DocumentStore:CloseAllDocuments`. DocumentStore 자체의 `bindToClose`는 꺼 두었다 |
| 재시도 | `SaveUtil`이 `UpdateAsync`를 최대 5회, 대기 1·2·4·8초. 주석은 약 15초에 요청 시간을 더한 한도 |
| 키 | `AdminOperationRules.realProfileKey` = `tostring(userId)`. DataStore 이름 `Constants.PlayerData.DataStoreName` = `"PlayerData"` |
| `SetAsync` | 본계정 프로필에는 없음. 테스트 세션 표식 `AdminTestSessions_v1`만 `SetAsync` |

로드에 실패하면 `onPlayerAdded`가 유저를 킥한다. 로드 도중 나가면 `Document:Close`로 잠금을 푼다.

테스트 프로필은 같은 스키마의 다른 저장소다. `AdminTestProfiles_v1`, 키 `test:{userId}`. `AdminTestSessionService.documents`가 두 번째 `DocumentStore`를 만들고, 역시 `OpenAndUpdate(reconcile)`을 쓴다. 압축 계층은 이 저장소에도 같은 디코더가 있어야 한다.

운영 작업 원본은 `AdminOperations_v1`, 영수증 조회 상세는 `ReceiptAudit_v1`이다. 둘 다 프로필 키와 분리되어 있다.

## 3. Place 간 동기화

Lobby와 Game은 같은 `src/ServerScriptService/Services/PlayerDataService.luau`를 쓴다.

- Lobby: `places/Lobby/src/server/LobbyInit.server.luau`가 `PlayerDataService.setApplyDefaultAuraOnLoad(true)` 후 `init`
- Game: `src/ServerScriptService/Managers/GameManager.server.luau`가 같은 순서로 `init`
- Place Id: Lobby `98623438739756`, Game `71376658886423` (`Constants.PlaceId`)

이동 전에 저장을 끝낸다. 실패하면 텔레포트하지 않는다.

- 로비 → 게임: `AreaTeleportService`가 `PlayerDataService.saveNowAwait` 후 텔레포트
- 게임 → 로비: `LobbyTeleportService.teleportPlayerToLobby`가 같은 확인
- 레이드 이동: `RaidPartyService`, `RaidContinuationService`도 `saveNowAwait` (후자는 15초)

이 저장은 잠금을 풀지 않는다. 잠금 해제는 `PlayerRemoving`의 `Document:Close`다. 새 Place는 이전 서버의 Close가 끝나기 전에 `Open`을 시도할 수 있다. 그때 `SessionLockedError`가 나고, 재시도 뒤 `Steal` 한 번으로 잠금을 가져온다. `Steal`이 성공하면 새 서버는 디스크에 있는 값을 연다. `saveNowAwait`가 성공한 뒤의 추가 메모리 변경은, 이전 서버의 Close가 `SessionLockedError`로 실패하면 기록되지 않는다. 압축을 넣어도 이 경쟁은 그대로다. 인코드는 `UpdateAsync`가 쓰는 값에만 적용해야 하며, 잠금 필드를 바꾸면 안 된다.

서로 다른 서버 버전이 동시에 떠 있으면 지금 구조도 새 필드를 잃을 수 있다. 새 서버가 필드를 저장한 뒤 옛 서버가 열면 reconcile이 그 필드를 빼고, `OpenAndUpdate`가 그 결과를 다시 쓴다. 압축된 유닛 배열은 더 나쁘다. `toUnitsData`는 `Level`이 없으면 1, 조각이 없으면 0으로 만든다. 배열에는 그 필드가 없으므로 보유 유닛이 초기 상태로 저장된다.

운영툴이 접속 중 유저를 바꾸는 경로는 `AdminOperationProcessor.process`다. 로비에서 본계정 세션에만 적용하고, Game Place와 테스트 프로필에는 적용하지 않는다. 적용과 `AdminOps.Applied` 기록이 같은 `update`에 들어가고, `saveNowAwait`가 성공하고 메모리에 그 Id가 있을 때만 작업 상태를 Complete로 둔다. 오프라인 조회는 `AdminTestSessionService.readSavedProfile`이 `GetAsync`로 봉투의 `data`를 읽고 `Items`가 테이블인지 확인한 뒤 reconcile한다. 프로필 전체가 `Items` 없는 압축 봉투로 바뀌면 이 함수는 `NotFound`를 반환한다. 필드만 압축하고 `Items` 테이블은 남겨도, 디코더 없는 reconcile은 유닛 수치를 망가뜨린다.

결제 처리는 Lobby의 `ReceiptService.init`만 `MarketplaceService.ProcessReceipt`를 등록한다. Game Place는 같은 프로필을 읽고 저장하지만 영수증 콜백은 없다. 미처리 영수증은 다음 로비 접속 때 Roblox가 다시 호출한다.

## 4. 필드별 사용과 저장 목적

사용처를 확인하지 못한 필드는 불필요로 보지 않았다. “호출 없음”은 현재 `src` 검색 결과다.

| 데이터 | 만드는 곳 | 읽고 고치는 곳 | 영구 저장 이유 | 쓰는 곳 | 비우거나 다시 만들 수 있는 조건 |
|---|---|---|---|---|---|
| Account 날짜·플래그 | `createDefault`, `applyLoginStamp` | `DailyReward.resetIfNeeded`, `ElementDungeonProgress.roll`, `Orb.reconcileChargeOnLoad` | 첫 접속, 일일·주간 경계, 튜토리얼 완료 | Lobby·Game | `false`/`0`은 현재 기본값과 같다. 날짜 정수는 유지 |
| `RewardIds` | reconcile만 확인 | 지급 코드에서 대입하는 곳을 찾지 못함 | 스키마 주석은 미수령 보상 개수 | 저장 경로만 확인 | 삭제는 보류. 빈 맵이라 용량은 작다 |
| `DailyClaimedRewards` | 일일 보상 지급 | `DailyReward` | 같은 날 중복 수령 방지 | Lobby | UTC 날짜가 바뀌면 비움 |
| `ProcessedReceipts` | `ReceiptLedger.process` | `ReceiptService.processReceipt` | 구매 Id 중복 지급 방지 | Lobby 결제, 운영 조회 | 지우면 안 된다. 개수 제한 없음 |
| `SweepReceipts` | `SweepRules.tryExecute` | `SweepService` | 같은 `RequestId` 재전송에 저장된 결과를 반환 | Lobby | 최대 8건. 넘치는 가장 오래된 건은 이미 삭제 |
| `ReceiptOutbox` | `ReceiptAuditRules.stageApplied` 등 | `ReceiptAuditService.flushPlayer` | 조회 이력 저장이 끝날 때까지의 지급 상세 | Lobby | `AuditSyncState == Synced`이고 감사 저장이 성공한 뒤 `dropSynced`. 원장 boolean은 유지 |
| `AutoShownNotificationIds` | `NotificationService` | `NotificationRules` | 자동 팝업을 다시 띄우지 않음 | Lobby | 최대 128개. 수동으로 연 공지는 넣지 않음 |
| Achievements | `TitleRules`, `TitleService` | 타이틀 UI, 배지 지급 | 보유, 보상 지급, 미확인, 재시도, 배지 | Lobby·Game | 타이틀 수는 카탈로그를 따른다. 시각은 보유 판정에만 `> 0`으로 쓰인다 |
| Units | 가차, 스테이지 보상, 운영 지급, 스타터 | `DeckService` 레벨업, 운영툴 | 레벨과 조각 | 양쪽 Place, 운영툴 | 미보유 유닛은 키가 없다. `TotalFragments`는 레벨만으로 복원 불가 |
| Areas | `PlayerDataSchema.EarnStar`, `ClaimReward` | 입장, 보상, 소탕 | 별과 지역 보상 수령 | 양쪽 | 빈 지역은 reconcile이 키를 만들지 않음 |
| Deck / RaidDeck / ElementDungeonDecks | `DeckService`, 던전 덱 모듈 | `DeckDataUtil`, `DeckRules`, 분석 이벤트 | 장착 | 양쪽. 던전 덱은 주간 초기화로 비우지 않음 | 슬롯 0이 빈 칸 |
| Dialogue | `markDialogueGroupSeen` | `DialogueCueService` | 그룹 1회 재생 | Lobby·Game | reconcile이 64개를 넘으면 앞부분을 버린다 |
| ElementDungeons | `ElementDungeonProgress`, `ElementDungeonRewardService` | 주간 클리어·수령, 같은 매치 재실행 | 주간 보상과 마지막 정산 재전송 | Game 정산, Lobby 로드 시 `roll` | `Cleared`/`Claimed`는 월요일이 바뀌면 비움. `Played`와 `LastSettlement`는 남음 |
| Items | 지급·차감 전반 | 전 모드 | 재화 | 양쪽, 운영툴 | 0은 현재 기본값과 같다 |
| Pass | `PassProgress` | 시즌 패스 UI, 구매 | 경험치, 수령, 프리미엄, 종료 정산 | Lobby 중심, 경험치는 Game 클리어에서도 증가 | 패스 기록은 시즌이 끝나도 지우지 않는다 |
| RaidSettled | `RaidSettlementRules.addSettled` | `RaidRewardService.applyGrant` | 매치 Id당 1회 지급 | Game 기록, Lobby 정산 | 최근 64건. 더 오래된 매치 Id는 장부에서 빠진다 |
| RewardFly | `RewardFlyLedger.commit` | `RewardFlyService` | HUD 연출 중복 방지 | 지급은 이미 Items·Pass에 반영된 뒤 | 대기 8건, SeenIds 32건 |
| RewardReveal | 유닛 보상 후 | `RewardRevealService` | 로비 소환 연출 대기 | Game이 넣고 Lobby가 소비 | 최대 128건. 지급 원장은 Units |
| Settings | `SettingsService` | 설정 UI | 음량·표시 옵션 | 양쪽 | 음량 0은 기본값 1과 다르다 |
| Shop | 상점 지급 | 상점 UI | 확인 전 획득 창 | Lobby | 확인하면 삭제. 최대 20건 |
| AdminOps | `AdminOperationRules.apply` | `AdminOperationProcessor`, 운영 UI | 지급·회수 명령 중복 방지와 미확인 알림 | Lobby | Applied 64건, Notices 8건 |

`Account.LastStageClearMatchId`는 마지막 매치 하나만 저장한다. 스테이지 골드·패스 경험치의 중복 지급 방지는 이 필드다 (`StageClearGoldService.grantAfterStageClear`). `RewardFly.SeenIds`가 그 역할을 대신하지 않는다.

## 5. 용량과 증가

카탈로그 (`src/ReplicatedStorage/Shared/Table`):

- 지역 30개. 일반 1–12, 나이트 101–112, 속성 던전 1001–1005, 레이드 10001
- 스테이지 174행. 일반·나이트는 지역당 StageId 1–3, 간격 없음. 속성 던전은 1–20. 레이드는 1–2
- 별은 스테이지당 5개 (`AreaStageStars.StarCount`)
- 유닛 시트 47행, 그중 Id 101 이상이 45개
- 업적 5개 (Id 1–5). `ClearIds` 값은 달성 Unix 시각
- 패스 1은 StepId 1–50과 반복 999. 패스 2는 1–100과 999. 반복 행은 `ClaimedRepeat` 횟수지, 단계 맵이 아니다
- 대화 그룹 18개 (Id 1–18)

지역 키는 `Area_{id}`다. 나이트는 난이도 필드가 아니라 별도 지역 Id다. 별이 하나라도 있으면 그 스테이지는 클리어다 (`IsStageCleared`). 지역 보상 `Rewards`는 별 맵과 다른 맵이다. 둘 중 하나만 잃어도 복구되지 않는다.

계속 커지는 데이터:

| 데이터 | 한계 | 비고 |
|---|---|---|
| `ProcessedReceipts` | 없음 | 구매마다 키가 늘어난다. `ReceiptLedger.count` 주석이 TTL을 금지한다 |
| `ReceiptOutbox` | 없음. 32건이면 경고 | 감사 DataStore 동기화가 성공하면 그 항목만 삭제 |
| `RewardFly.SeenIds` | 32 | `RewardFlyLedger.MAX_SEEN`과 reconcile의 `MAX_REWARD_FLY_SEEN` |
| `SweepReceipts` | 8 | 오래된 RequestId는 재전송 시 새 소탕이 될 수 있다 |
| `AdminOps.Applied` | 64 | 작업 저장소의 완료 이력 보관은 30일 (`RETENTION_SECONDS`) |
| `RaidSettled` | 64 | 주석은 수령 기한 10분과 보관 기간보다 오래된 매치가 빠진다고 적는다 |
| `Dialogue.SeenGroupIds` | 64 | 그룹이 64를 넘으면 오래된 시청 기록이 사라져 대사가 다시 나올 수 있다 |
| `AutoShownNotificationIds` | 128 | |
| Areas, Units, Pass.Records | 콘텐츠만큼 | 패스 기록은 시즌 종료 후에도 유지 |
| ElementDungeons.Cleared/Claimed | 이번 주 스테이지 수 | 로그인과 정산의 `roll`이 지난 주를 비운다. 지역 키와 `Played`는 남는다 |

`ElementDungeons.LastSettlement`는 목록이 아니다. 마지막 매치 하나라서 무제한으로 늘지 않는다. 같은 `matchId`가 다시 들어오면 보상을 다시 주지 않고 이 스냅샷을 속성에 되돌린다 (`ElementDungeonRewardService.grantAfterVictory`).

## 6. 압축해도 게임 로직과 분리할 수 있는 데이터

조건은 모두 같다. 서버 메모리와 RemoteEvent의 구조는 지금 `PlayerData`를 유지하고, 변환은 저장 직전과 로드 직후에만 한다. 비트 위치는 정렬 순서가 아니라 안정적인 Id다. 스테이지를 중간에 끼워 넣어도 기존 Id의 비트는 그대로여야 한다. Lua number는 53비트 정수까지 안전하므로, 그 범위를 넘는 Id는 32비트 정수 여러 개로 나눈다.

### Units

`Unit_101 = { Level, RemainingFragments, TotalFragments }`를 저장 시 `"101": [6, 6, 21]`로 바꾸는 왕복은 가능하다. `unitKey`와 `AdminOperationRules.unitKey`는 모두 `Unit_` 접두사를 붙이므로, 메모리 키를 숫자로 바꾸면 덱·운영툴·레벨업이 어긋난다.

`TotalFragments`는 남겨야 한다. 레벨업은 `RemainingFragments`만 줄인다 (`DeckService`). 운영 회수도 남은 조각만 줄이고 누적값은 유지한다. 레벨 비용 테이블이 바뀌면 누적 조각은 레벨과 남은 조각으로 다시 계산되지 않는다.

미보유 유닛은 이미 저장하지 않는다. 새 유닛은 새 Id 키라서 옛 배열과 충돌하지 않는다. 필드를 하나 더 넣을 때는 배열 순서를 고정한 포맷 번호가 필요하다. 번호 없이 `[6, 6, 21]`의 뜻을 나중에 바꾸면 옛 수치가 다른 필드로 읽힌다.

### Areas

지역별 StageId 비트마스크가 맞다. 현재 일반·나이트 StageId는 1–3, 별은 1–5라서 스테이지당 5비트, 지역당 한 정수면 된다. 속성 던전과 레이드 별은 이 Areas 맵에 넣지 않는다. 보상 수령은 별 비트와 다른 정수로 둔다. 보상 인덱스와 별 인덱스가 달라도 서로 덮어쓰지 않는다.

한 개의 전역 비트열에 모든 지역을 넣는 방식은 지역 Id가 1, 101, 1001, 10001처럼 벌어져 있어 낭비와 재번호 위험이 있다. 지역 Id를 키로 유지한다.

시트 주석은 StageId 공백을 허용한다. 지금 데이터에는 공백이 없다. 나중에 공백이 생겨도 StageId 자체를 비트 번호로 쓰면 된다. 배열 위치로 누르면 중간에 스테이지를 추가할 때 기존 클리어가 한 칸씩 밀린다.

### Deck / RaidDeck / ElementDungeonDecks

슬롯은 `Constants.Deck.SlotCount = 8`이고 `toDeckData`가 `MainTower`, `SubTower`, `UnitSlot1`–`UnitSlot8`을 고정으로 읽는다. 저장만 `[Main, Sub, s1..s8]`로 두는 왕복은 된다. 빈 칸은 0이다. 슬롯이 9개로 늘면 배열 길이와 포맷 번호로 구분해야 한다. 옛 서버의 `toDeckData`는 모르는 슬롯 이름을 버리므로, 슬롯 추가는 압축과 같은 버전 배포 문제가 있다. 세 덱의 필드 구성은 같다. 키만 다르다. 던전 덱 키는 `Area_%d+`만 통과한다.

### Pass

`ClaimedFree`와 `ClaimedPaid`는 StepId 비트로 줄일 수 있다. 패스 2는 100단계라서 한 number에 들어가지 않는다. 32비트 청크 배열로 둔다. `XP`, `Premium`, `Settled`, `ClaimedRepeat`, `ClaimedRepeatPaid`는 비트와 별도다. 프리미엄 구매와 수령 기록은 이미 독립 필드다. 반복 보상은 단계 Id 999의 플래그가 아니라 횟수다. `Pass.Records`는 패스 Id마다 남고, 지난 시즌을 지우는 코드는 없다. 시즌을 삭제하는 최적화는 제안하지 않는다.

### ElementDungeons

`Cleared`와 `Claimed`는 스테이지당 1비트다. 20스테이지는 한 정수에 들어간다. `WeekId`와 `Played`는 각각 유지한다. `roll`은 `WeekId`가 다를 때 `Cleared`와 `Claimed`만 비운다. `Played`는 안내 던전 1001–1005의 영구 기록이다. 주간 초기화와 중복 보상은 충돌하지 않는다. 주간 맵은 “이번 주에 이 단계를 받았는가”이고, 같은 매치의 재지급 방지는 `LastStageClearMatchId`와 `LastSettlement`다. `LastSettlement`는 한 건이라 비트로 줄일 이득이 작고, 결과 재전송에 필요하므로 필드 그대로 둔다.

### Dialogue / Achievements

대화 Id가 1–18로 안정적이면 비트로 담을 수 있다. 다만 지금 구현은 64개를 넘기면 오래된 Id를 지운다. 비트셋으로 바꾸면서 그 삭제를 유지하면 용량 이득이 거의 없고, 삭제를 없애면 용량은 조금 늘고 재생 중복은 줄어든다. 용량 최적화만으로는 우선순위가 낮다.

업적 `ClearIds`는 시각이다. 보유 판정은 `> 0`만 사용하고, UI가 시각을 표시하는 코드는 찾지 못했다. 그래도 시각을 비트만으로 바꾸면 정보가 사라진다. 업적 5개의 JSON은 장기 계정에서도 300바이트 아래라서 비트셋의 이득이 작다. `RewardGranted`, `Unseen`, `Pending`, `BadgeGranted`는 서로 다른 상태다. 하나를 다른 하나의 기본값으로 보면 보상이나 배지가 다시 나간다.

## 7. 지울 수 있는 데이터와 조건

이미 구현된 정리만 유지하는 것이 맞다.

- 보상 연출을 확인한 `RewardFly.Pending`, `RewardReveal.Pending`, `Pass.Notices`, `Shop.Notices`, `AdminOps.Notices`
- 감사 저장이 끝난 `ReceiptOutbox` 항목. `ProcessedReceipts[purchaseId] = true`는 그 자리에 남긴다
- 주간이 바뀐 속성 던전의 `Cleared`/`Claimed`
- 일일 초기화 때의 `DailyClaimedRewards`
- 상한 32를 넘는 `SeenIds`, 상한 8을 넘는 소탕 영수증, 상한 64를 넘는 `Applied`와 `RaidSettled`, 상한 64를 넘는 대화 Id

`SeenIds`를 더 짧게 만드는 것은 연출 중복에만 영향이 있다. `commit`은 재화를 다시 지급하지 않고, 실제 골드·구슬 증가가 0이면 기억만 한다. 같은 매치의 재화 중복은 `LastStageClearMatchId`, `RaidSettled`, `ProcessedReceipts`, `SweepReceipts`가 막는다. SeenId를 지워도 그 장부가 남아 있으면 재화는 다시 나가지 않는다. 연출은 한 번 더 보일 수 있다.

소탕 영수증 8건은 “최근 요청의 재전송”용이다. 그 이전 RequestId는 이미 잊힌다. 상한을 더 낮추면 느린 재전송이 구슬을 한 번 더 쓸 수 있다.

`Applied` 64건 밖의 명령 Id는 프로필에서 사라진다. 작업 저장소가 그 명령을 다시 Mutate로 주면 `hasApplied`가 실패하고 재화가 한 번 더 움직일 수 있다. 상한을 줄이는 제안은 하지 않는다. 서버를 재시작해도 프로필에 Id가 남아 있으면 `AdminOperationRules.recover`가 Complete로 맞춘다.

## 8. 삭제하면 안 되는 데이터

- `ProcessedReceipts` 전체. 구매 Id를 지우면 `ReceiptService`가 다음 `ProcessReceipt`에서 다시 지급한다
- 동기화가 끝나지 않은 `ReceiptOutbox`
- `SweepReceipts`의 아직 재전송될 수 있는 최근 영수증
- `AdminOps.Applied`
- `RaidSettled`
- `ElementDungeons.LastSettlement`와 `Account.LastStageClearMatchId`
- Areas의 별과 `Rewards`
- Units의 세 숫자
- Pass의 `XP`, `Premium`, `Settled`, 수령 맵, 반복 횟수
- Achievements의 보유·보상·배지·Pending
- Items와 `FreeOrb`, 충전 시각
- 덱 세 종류
- `Played`

## 9. 결제·운영·보상 중복 처리

`ReceiptLedger.process`는 지급과 `ProcessedReceipts[purchaseId] = true`를 한 `update`에 넣는다. `saveNowAwait`가 성공한 뒤에만 `PurchaseGranted`다. 저장이 실패하면 `NotProcessedYet`이라 Roblox가 다시 호출하고, 그때는 이미 표시된 Id라서 `AlreadyProcessed`가 된다. 서버가 지급 직후 죽어도 둘은 같이 남거나 같이 없다. 아웃박스는 그 다음의 조회 이력이다. `ReceiptAuditService.flushPlayer`는 상세와 유저 인덱스가 모두 저장된 뒤에만 `dropSynced`한다. 저장 실패 시 아웃박스는 남고, 다음 로그인과 30초 주기가 다시 보낸다. `SaveState`가 `AwaitingConfirm` 또는 `Uncertain`인 항목은 디스크에서 다시 읽힌 경우에만 복구한다.

이 경로의 항목 삭제, 손실 압축, 개수 제한은 제안하지 않는다. 장기적으로 원장이 4MB에 가까워지면, 프로필 밖에 이미 있는 `ReceiptAudit_v1`을 중복 판정의 기준으로 승격하는 별도 설계가 필요하다. 그 설계는 이번 압축 계층과 섞지 않는다.

운영 명령은 프로필 잠금과 별도로 `AdminOperations_v1`의 `UpdateAsync`로 상태를 바꾼다. 프로필 저장이 확인되기 전에는 Complete로 두지 않는다. 압축 디코더가 실패해서 기본 프로필을 저장하면, 이 확인이 거짓 성공이 되거나 지급이 빈 계정에 들어갈 수 있다. 디코드 실패는 저장을 취소하고 유저 로드를 실패시켜야 한다.

## 10. 크기 비교

저장소에 테스트 유저 JSON 덤프는 없다. 아래 숫자는 Node `JSON.stringify`의 UTF-8 바이트이며, Roblox `JSONEncode`와 키 순서가 같을 때와 수십 바이트 차이 날 수 있다. DataStore에는 요청하지 않았다. 인코드 시간은 이 환경의 JSON 왕복이라 Luau 실측이 아니다.

가정:

- 신규: `createDefault`와 같은 전체 트리. 스타터 유닛을 넣기 전의 빈 스키마
- 중간: 유닛 12, 일반 지역 6곳을 별 5·보상 2, 패스 1의 무료 12·유료 6단계, SeenIds 32개의 긴 문자열, 영수증 2, 소탕 2, 레이드 정산 4, 속성 던전 1곳
- 장기: 플레이 유닛 45 전부, 일반·나이트·레이드 스테이지 전부 별 5와 보상 3, 패스 1의 50단계 양쪽 수령, 속성 던전 5곳 20단계 클리어·수령과 전용 덱, SeenIds 32, 처리 영수증 40, 아웃박스 1, 소탕 8, 레이드 정산 64, 운영 적용 64. 패스 2의 100단계 수령은 넣지 않았다
- 최적화 열: 빈 테이블 생략, 유닛 배열, 지역·주간 던전 비트, 덱 배열, 패스 수령 Id 배열. 영수증·레이드 정산·운영 적용·SeenIds 문자열은 그대로

| 시나리오 | 프로필 JSON | 잠금 봉투 포함 | 위 최적화 후 | 절감 |
|---|---:|---:|---:|---:|
| 신규 (시뮬) | 1,720 | 1,908 | 1,157 | 563바이트, 33% |
| 중간 (시뮬) | 6,571 | 6,759 | 3,985 | 2,586바이트, 39% |
| 장기 (시뮬) | 29,552 | 29,740 | 18,042 | 11,510바이트, 39% |

중간 시뮬의 큰 필드: SeenIds가 들어 있는 RewardFly 1,466바이트, Areas 1,231, Account 1,007, Units 793. 최적화 후에도 RewardFly 1,453과 Account 889가 남는다. 문자열 장부를 그대로 두면 구조 압축의 체감은 지역·유닛 비중이 큰 장기 계정에서 나온다.

요청서의 약 10KB는 중간 시뮬보다 지역과 유닛이 더 많은 상태로 본다. 중간 시뮬의 지역 단가와 유닛 단가를 일반·나이트 24지역, 유닛 24개로 늘리면 약 11KB다. 이 11KB는 선형 확장이며 실측 덤프가 아니다.

장기 시뮬에서 최적화가 거의 못 줄이는 부분: RaidSettled 5,249, Account 4,460(영수증 문자열), AdminOps 3,213, RewardFly 1,453. 합하면 최적화 후 18KB의 대부분이다.

봉투 오버헤드는 약 190바이트다. 저장·로드 요청 횟수는 바뀌지 않는다. 자동 저장 150초, 이동·결제·소탕·정산의 `saveNow`가 그대로다. 추가 메모리는 저장 시점의 변환 테이블과 짧은 JSON이며, 30KB 프로필에서 서버 메모리 대비 무시할 수준이다. 구조 변환의 CPU는 DataStore 왕복(수십~수백 ms)보다 작다. 이번 진단은 Studio에서 `JSONEncode` 시간을 재지 않았다.

전체 JSON을 한 번 더 gzip하는 방식은 추천하지 않는다. DataStore 문자열은 올바른 UTF-8이어야 해서 바이너리는 Base64가 되고, 10–30KB JSON에서는 스키마 압축보다 호환 비용이 크다.

## 11. 마이그레이션과 롤백

게임 데이터 버전과 저장 포맷 버전을 나눈다.

- `PlayerData.Version = 2`는 게임 스키마 라벨이다. reconcile이 항상 2로 덮으므로 포맷 판별에 쓸 수 없다
- DocumentService의 `dataSchemaVersion` / `lastCompatibleVersion`이 저장 포맷 자물쇠로 이미 있다. 비호환 마이그레이션이 올라간 데이터를 옛 서버가 열면 `BackwardsCompatibilityError`로 실패하고, 그 실패는 값을 다시 쓰지 않는다. 유저는 킥되고 데이터는 남는다

권장 순서:

1. 공통 모듈이 옛 테이블과 새 테이블을 모두 정규 `PlayerData`로 복원한다. 쓰는 쪽은 아직 옛 테이블이다. Lobby와 Game, 테스트 프로필 저장소, `readSavedProfile`이 이 모듈을 거친다
2. 두 Place가 그 빌드만 남았는지 확인한 뒤 쓰기를 켠다. 같은 저장에서 `lastCompatibleVersion`을 올려 디코더가 없는 서버가 열지 못하게 한다
3. 왕복 검사는 구현 단계에서 한다. 같은 값, 신규 생성, 기존 로그인, Lobby → Game → Lobby, 인코드 실패 시 저장 취소, 운영툴 조회, 결제 중 프로세스 종료는 그 단계의 완료 조건이다. 이번 진단은 그 시험을 실행하지 않았다

모르는 필드는 지금 reconcile이 매 로그인마다 지운다. 압축 계층은 reconcile 전에 그 필드를 봉투의 보존 영역에 빼 두고, 저장할 때 다시 붙일 수 있다. 디코더가 없는 서버가 열면 그 보존 영역도 사라진다. 그래서 쓰기 활성화는 2단계 뒤여야 한다.

디코드가 실패하면 `createDefault`로 대체하지 않는다. `UpdateAsync` 변환을 중단해 이전 값을 유지하고, 로드는 실패로 끝낸다. 쓰기를 끄는 플래그가 롤백이다. 이미 새 형식으로 저장된 값은 디코더가 남아 있는 동안 옛 메모리 구조로 돌아온다. 디코더까지 제거하려면 그 전에 다시 옛 형식으로 저장하는 마이그레이션이 필요하다. Roblox 키 버전 이력은 사고 복구용으로 남겨 두고, 게임 코드가 그 이력을 자동으로 되돌리게 하지는 않는다.

기본값 생략은 포맷 버전에 묶인 기본값 테이블을 기준으로만 한다. 지금 reconcile은 없는 숫자와 깨진 값을 0으로, 없는 boolean을 `false` 또는 지정 기본값으로 합친다. 따라서 “키가 없음”과 “0”과 “명시적 false”는 이미 대부분 구별되지 않는다. 구별되는 경우는 남긴다. 설정 음량 0은 기본값 1과 다르므로 생략하면 소리가 켜진다. `Premium = false`와 키 없음은 현재 둘 다 미구매다. 나중에 신규 유저 기본 골드를 바꾸면, 0을 생략했던 옛 유저에게 그 기본 골드가 채워진다. 생략 규칙은 포맷이 만들어진 시점의 기본값에 고정한다.

## 12. 우선순위

등급은 효과, 수정 범위, 데이터 손실·중복 지급, 기존 데이터 호환, 콘텐츠 추가, CPU·메모리를 함께 본 결과다.

| 후보 | 등급 | 이유 |
|---|---|---|
| 저장 직전에만 유닛을 `[Level, Remaining, Total]`로 기록하고 로드 후 `Unit_{id}`로 복원 | A | 장기 시뮬에서 유닛 3,111 → 816바이트. `TotalFragments`를 유지하면 손실이 없다. 포맷 번호가 있으면 필드 추가도 가능하다 |
| 지역별 StageId·별 인덱스 비트, 보상 비트는 별도 | A | 장기 시뮬 Areas 5,331 → 약 800바이트. 클리어와 수령이 둘 다 남는다. Id를 비트 번호로 쓰면 중간 삽입에 안전하다 |
| 덱 3종을 길이 10 배열로 저장 | A | 계정 전체에서 수백 바이트. 슬롯 0 유지. 슬롯 추가는 포맷 번호로 처리 |
| 패스 수령 맵을 StepId 비트 청크로, XP·프리미엄·반복 횟수는 유지 | A | 장기 패스 2,132 → 약 600바이트. 시즌 기록은 지우지 않는다 |
| 속성 던전 `Cleared`/`Claimed` 비트. `WeekId`, `Played`, `LastSettlement` 유지 | A | 주간 데이터라 상한이 있고, 중복 지급 키는 그대로다 |
| 빈 테이블과, 포맷 버전 기본값과 같은 값만 생략 | B | 신규에서 약 0.5KB. 기본 골드나 음량 기본이 바뀌면 옛 유저가 따라 바뀐다. 버전별 기본값 표가 있을 때만 |
| `SeenIds`를 더 짧은 토큰으로 | B | 중간 계정에서 가장 큰 단일 필드(약 1.5KB). 재화 중복 키는 아니다. 토큰 충돌 시 연출이 건너뛰어질 수 있어 해시 설계가 필요하다 |
| 대화 시청을 비트로 바꾸고 64개 삭제를 유지 | C | 18개 그룹에서 이득이 거의 없다. 삭제는 용량 문제가 아니라 재생 중복 문제다 |
| 업적 시각을 비트만으로 | C | 5개 업적에서 절감이 작고, 시각이 사라진다 |
| 프로필 전체 gzip/Base64 | C | 작은 JSON에서 이득이 불안정하고, 옛 서버가 열면 손상된다 |
| `ProcessedReceipts`, 아웃박스, 소탕 영수증, `Applied`, `RaidSettled` 삭제 또는 상한 축소 | C | 중복 지급 또는 중복 차감으로 이어진다 |
| 메모리 구조의 키 이름을 숫자·배열로 변경 | C | 덱, 운영툴, 레벨업, 클라이언트 동기화가 함께 바뀌어야 한다. 저장 계층으로 같은 절감이 된다 |

## 13. 이후 구현 단계

이번 문서는 설계까지만 확정한다. 구현 요청이 오면 아래 순서가 안전하다.

1. `ReplicatedStorage`에 순수 함수 코덱을 둔다. 입력 테이블을 바꾸지 않고, 왕복 뒤 값이 같은지 보는 오프라인 테스트를 둔다. DataStore와 운영 중 유저는 건드리지 않는다
2. `PlayerDataService.getDocumentStore`와 `AdminTestSessionService`의 두 `DocumentStore`, 그리고 `readSavedProfile`의 `GetAsync`가 같은 디코더를 통과하게 한다. 이 단계의 쓰기는 옛 형식만 유지한다
3. Lobby와 Game을 그 빌드로 맞춘 뒤, 비호환 `lastCompatibleVersion`과 함께 쓰기를 켠다. 디코드 실패는 기본값 저장 없이 로드 실패로 끝낸다
4. `getProfileDiagnostics`의 바이트로 중간·장기 계정을 실측해 이 문서의 시뮬과 비교한다
5. 영수증·운영·레이드·소탕 장부에는 손대지 않는다

삽입 위치는 DocumentService 소스를 고치는 방식보다 DataStore 프록시가 맞다. `UpdateAsync`로 넘어온 봉투에서 `data`만 디코드하고, 저장할 때 `data`만 인코드하면 `sessionLockId`와 `Steal` 경로는 그대로다. `PlayerDataService.update`와 클라이언트 동기화는 정규 구조를 계속 본다.
