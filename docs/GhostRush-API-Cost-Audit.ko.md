# Ghost Rush – 서비스 운영 비용 및 API 호출 진단

진단일: 2026-11-11  
범위: Lobby Place, Game Place, 공유 모듈 (`src`), Place 전용 진입점 (`places/Lobby`, `places/Game`)  
이번 작업은 진단만 수행했습니다. 소스코드와 동작은 바꾸지 않았습니다.

표기:

- **확인**: 소스에서 호출 위치와 조건을 따라간 사실
- **추정**: 호출 횟수를 세션 모델로 환산한 값. 가정은 7장에 적습니다.
- Roblox 한도는 경험(유니버스) 단위의 공개 요청 한도입니다. Extended Services 가입 여부와 외부 요금표는 이 저장소에서 확인되지 않아, 월 청구액은 계산하지 않습니다.

---

## 1. 전체 진단 요약 및 출시 준비도

출시 차단급(P0)으로 볼 무한 재시도, 외부 유료 HTTP, 전투 프레임 단위 DataStore 저장은 없습니다. 결제 영수증, 스테이지 정산, Place 이동 직전 저장은 메모리 갱신과 분리되어 있고, DataStore·MemoryStore·Teleport 재시도는 횟수 상한이 있습니다.

정식 서비스 전에 손보는 편이 좋은 항목은 두 가지입니다.

1. 로비의 운영 작업 확인이 20초마다 접속자 전원에 대해 `UpdateAsync`를 호출합니다. 대기 작업이 없어도 읽고, 키가 없으면 빈 기록을 만듭니다.
2. `IngameConstants.CombatDiagnostics.Enabled`가 `true`입니다. 주석에는 테스트 배포 전용이라고 되어 있으나, Studio가 아니어도 전투 중 진단 Remote가 나갑니다.

동시 접속 10,000명이고 세션의 대부분이 개인전 서버에 있는 모델에서는 DataStore 쓰기 예산의 약 13% 수준입니다. 같은 인원이 전부 로비에서 30분 대기하면 운영 작업 폴링과 자동 저장만으로 쓰기·읽기 예산의 약 34%입니다. 한도를 바로 넘기지는 않지만, 재시도가 겹치면 여유가 줄어듭니다.

개인전은 이미 같은 Game 서버에서 재도전·다음 스테이지를 시작합니다. 스테이지마다 Teleport, 예약 서버, PlayerData 재로딩을 하지 않습니다. 이 구조가 호출량과 서버 수에서 가장 큰 절감입니다. 레이드는 파티 출발과 이어하기에서 Place 이동과 MemoryStore를 유지하며, 그 권한 구조를 느슨하게 만드는 변경은 권하지 않습니다.

---

## 2. 사용 중인 API와 Place 구분

Rojo 기준:

| 구분 | 진입 | 실제로 켜지는 서버 모듈 |
|---|---|---|
| 공유 | `src/ServerScriptService/Services`, `src/ReplicatedStorage` | 양쪽 Place 트리에 파일은 있으나, `.server`가 아닌 모듈은 `init()`이 호출될 때만 동작 |
| Lobby | `places/Lobby/src/server/LobbyInit.server.luau` | PlayerData, Pass, Admin, 상점·영수증, 가차, 덱, 파티, 로비 유저 목록, 운영 설정, 타이틀, 알림, AreaTeleport |
| Game | `src/ServerScriptService/Managers/GameManager.server.luau` | PlayerData, 전투·유닛·투사체, 덱, 오오라, AreaTeleport, 입장 허가, 레이드 매치, 개인전 재시작. 파티 서비스는 로비에서만 `init` |

Game Place의 `places/Game/src/server/GameInit.server.luau`는 시각 로그만 출력합니다. 매치 기동은 `GameManager`가 담당합니다.

### 클라우드·플랫폼 API (확인)

| API | 사용 | 직접 과금 | 한도 | 성능 |
|---|---|---|---|---|
| DataStore `UpdateAsync` | PlayerData, 운영 작업, 영수증 감사, 레이드 정산, 테스트 세션 | Extended Services를 켜면 한도 확장 비용 가능. 기본 한도 안에서는 호출당 과금 확인 안 됨 | 읽기·쓰기 예산을 둘 다 사용 | 지연, 세션 잠금 |
| DataStore `GetAsync` / `SetAsync` / `RemoveAsync` | 프록시·백업·테스트 세션. 플레이어 본계정 개방은 `UpdateAsync` | 위와 같음 | Get은 읽기, Set/Remove는 쓰기 | 백업은 운영 호출이 없음 |
| `IncrementAsync`, `GetSortedAsync`, OrderedDataStore | 호출 없음 | — | — | — |
| MemoryStore HashMap / SortedMap | 파티, 로비 Presence, 개인전 입장 세션 | 한도 확장 시에만 추가 비용 가능 | Request Unit, 경험 전체 | 파티·입장 지연 |
| MessagingService | 파티 변경 알림, 운영 작업 깨우기 | 호출당 과금 확인 안 됨 | 서버별 발행 한도 | 구독 서버 수 |
| TeleportService `TeleportAsync` | 로비↔게임, 레이드 출발·이어하기 | 호출당 과금 아님. 비용은 예약 서버의 가동 시간 | Flood, 예약 서버 수 | 서버 수, 콜드 스타트 |
| `TeleportService:ReserveServer` | 소스에 호출 없음. GUID를 `TeleportOptions.ReservedServerId`에 넣음 | — | — | 서버 1인(개인전) 또는 최대 4인(레이드) |
| MarketplaceService | `ProcessReceipt` 1곳, 상품 안내, 가격 조회, 에셋 타입 캐시 | 판매 수수료는 Roblox 정책. API 호출 단가 확인 안 됨 | 가격 조회 한도 | 상점 UI |
| AnalyticsService `LogCustomEvent` | Total / LevelUp / Aura / Stage | 호출당 과금 확인 안 됨 | 이벤트 한도 | 무시 가능 |
| BadgeService | 타이틀에 연결된 배지, 접속당 최대 4회 | 호출당 과금 확인 안 됨 | 배지 API 한도 | 접속 시 짧은 지연 |
| ConfigService | 운영 스위치 1회 + 변경 신호 | 호출당 과금 확인 안 됨 | 실패 시 최대 60초 간격 재시도 | 서버당 1스트림 |
| Players 썸네일·친구·이름 | 초대 UI, 로비 얼굴, 운영 도구 이름 조회 | 호출당 과금 확인 안 됨 | 썸네일·친구 API 한도 | 클라이언트 |
| TextService `GetTextSize` | 레이아웃 측정 | 클라우드 필터가 아님 | — | 로컬 |
| HttpService | `GenerateGUID`, `JSONEncode`/`JSONDecode`만 | 외부 HTTP 없음 | — | — |
| SocialService | 게임 초대 프롬프트 | 호출당 과금 확인 안 됨 | 초대 한도 | 버튼을 눌렀을 때 |

외부 Webhook, 자체 백엔드, 서드파티 분석 HTTP는 `src`와 `places`에서 찾지 못했습니다.

---

## 3. DataStore

### 3.1 PlayerData — 메모리 유지, 150초 자동 저장

확인: `PlayerDataService`가 DocumentService 세션 잠금 문서를 감쌉니다. `update()`는 캐시와 클라이언트 동기화만 하고 DataStore를 부르지 않습니다. 자동 저장 주기는 `Document.luau`의 `AUTOSAVE_INTERVAL = 150`초입니다. 세션 잠금 만료는 600초입니다.

| 함수 | 위치 | 조건 |
|---|---|---|
| 문서 개방 `UpdateAsync` | `PlayerDataService.openDocument` → `Document:OpenAndUpdate` (`PlayerDataService.luau` 587–616행, `Document.luau` 370행 근처) | 접속 1회. `SessionLockedError`이면 `Steal` 후 1회만 재개방 |
| 자동 저장 `UpdateAsync` | `Document.luau` 570–580행 | 문서가 열려 있는 동안 150초마다. 변경이 없어도 `Save()`가 `UpdateAsync`를 호출 |
| 퇴장 `Close` → `UpdateAsync` | `onPlayerRemoving` 711–722행 | 세션이 있으면 잠금 해제 저장 1회 |
| 서버 종료 | `onGameClose` 725–732행, `BindToClose` | `sessions`를 비운 뒤 `CloseAllDocuments`. 퇴장 저장과 동시에 돌면 같은 문서에 저장이 겹칠 수 있음. 무한 반복은 아님 |
| `saveNow` / `saveNowAwait` | 436–468행 | 아래 즉시 저장 표 |

재시도: `SaveUtil` `RETRY.ATTEMPTS = 5`, 대기 1·2·4·8초. 예산이 0이면 해당 시도는 실패합니다. 무제한 재시도는 없습니다. `GetAsync`는 `UseCache = false`이지만, 본계정 개방 경로는 `GetAsync`가 아니라 `UpdateAsync`입니다. `UpdateAsync` 1회가 읽기 예산과 쓰기 예산을 모두 씁니다.

즉시 저장이 있는 경로 (확인):

| 경로 | 방식 | 이유 |
|---|---|---|
| 영수증 `ReceiptService` | `saveNowAwait` | 지급 확정 전 저장 |
| 영수증 감사 flush | `saveNowAwait` | outbox가 있을 때만 |
| 로비→게임 `AreaTeleportService` 311행 | `saveNowAwait`, 실패 시 이동 안 함 | 잠금 넘김 |
| 게임→로비 `LobbyTeleportService` | `saveNowAwait` | 동일 |
| 레이드 출발·이어하기 | `saveNowAwait` | 동일 |
| 스테이지 클리어 `StageClearGoldService` 108행 | `task.spawn(saveNow)` | 결과 루프를 막지 않음 |
| 소탕, 레이드 정산, 배지 지급 기록, 일부 알림·보상 연출 | `saveNow` 또는 `saveNowAwait` | 정산·감사 |
| 유닛 레벨업, 오오라 강화, 가차, 골드 상점, 덱 편집 | `update`만 | 150초·퇴장·이동 때 반영 |

`saveNow`는 `Saving == true`이면 `false`를 반환하고 큐에 넣지 않습니다. `saveNowAwait`만 진행 중 저장이 끝난 뒤 한 번 더 씁니다. 스테이지 클리어는 `saveNow`라서, 자동 저장과 겹치면 그 호출은 건너뜁니다. 캐시는 이미 바뀌어 있으므로 다음 자동 저장(최대 150초)이 성공하면 남습니다. 그 전에 서버가 죽으면 그 클리어 보상은 디스크에 없습니다. 결제 경로는 `saveNowAwait`라 이 틈이 없습니다.

변경 없는 150초 저장을 단순히 끄면 안 됩니다. 저장이 잠금 시각 `lockTimestamp`를 갱신하고, 600초가 지나면 다른 서버가 잠금을 가져갈 수 있습니다. 줄이려면 “데이터가 같을 때는 잠금 시각만 갱신”하는 쪽이 안전합니다. 그 구현은 이번 범위 밖입니다.

`PlayerDataBackup`의 `GetAsync`/`SetAsync`/`UpdateAsync`는 `backupUser` 등 공개 함수에만 있고, 다른 서비스가 호출하지 않습니다. 라이브 루프에는 없습니다.

### 3.2 그 외 DataStore

| 저장소 | 위치 | 조건 | 빈도 |
|---|---|---|---|
| `AdminOperations_v1` | `AdminOperationStore` → `AdminOperationRules.load` 1169–1172행 | 로비 `AdminService.init`의 20초 루프가 접속자마다 `actionable()` 호출 (`AdminService.luau` 631–636행) | 대기 작업이 없어도 `UpdateAsync`. 키가 없으면 빈 `{Ops, Order, Requests}`를 생성 |
| `ReceiptAudit_v1` | `ReceiptAuditService` | 결제 기록, outbox가 남은 유저만 30초 flush | 평소 0 |
| 레이드 정산 | `RaidSettlementService.updateRecords` 101행 | 정산·수령. 변경이 없으면 `nil` 반환으로 쓰기 생략 | 레이드 종료·로비 수령 시 |
| `AdminTestSessions_v1` 등 | `AdminTestSessionService` | 운영 테스트 프로필 | 일반 유저 경로 아님 |

운영 작업 읽기를 `GetAsync`로 바꾸고, 키가 없을 때는 쓰지 않는 편이 호출량과 저장 용량을 같이 줄입니다. 대기 작업이 있을 때의 `mutate`/`saveNowAwait`는 그대로 두는 것이 맞습니다. 작업을 놓치지 않으려면 20초 폴링 대신 이미 구독 중인 `AdminOpWake`를 본 경로로 쓰고, 폴링은 더 긴 간격의 보정으로 남기면 됩니다.

---

## 4. MemoryStore / MessagingService

파티 상태의 권한은 MemoryStore `UpdateAsync` 안에 있습니다. MessagingService는 “바뀌었다”는 알림만 보냅니다 (`RaidPartyStore.publish`). 알림이 빠져도 하트비트와 재조회로 따라갑니다.

| 호출 | 주기·조건 | 대상 |
|---|---|---|
| Presence `SetAsync` | 로비 접속 직후, 이후 30초 (`PRESENCE_REFRESH_SECONDS`). 파티 여부 무관 | 로비에 있는 모든 유저 |
| 파티 하트비트 `UpdateAsync` | 8초 (`HeartbeatSeconds`). `SeenAt`/`AliveAt`를 항상 갱신하므로 대기 중 파티는 매번 기록 | 그 로비 서버에 멤버가 있는 파티만 |
| 파티 목록 `GetRangeAsync` | 모집 UI가 열려 있고 방에 없을 때 6초 (`LIST_REFRESH_SECONDS`). 서버는 `FetchCount = 120` | 그 UI를 연 클라이언트 1명당 1회 |
| 개인전 세션 `Set` + 서버 인덱스 `Set` | 로비에서 게임으로 갈 때 1쌍. 도착 시 `Get` 최대 5회, 도착 표시 `Update` 1회 | 개인전 입장 1회 |
| 레이드 이어하기 | Game 서버에서 8초마다 파티 `UpdateAsync` (`RaidContinuationService` 503–523행) | 레이드 예약 서버가 살아있는 동안 |
| `PublishAsync` | 파티 변경·초대·출발·정산 신호 | 변경이 있을 때. 서버별 분당 상한 `100 + 30 × 인원`으로 자름 |
| 정리 루프 30초 | 캐시 sweep, attribute 진단 | MemoryStore를 긁지 않음 |

확인된 성질:

- 모집 목록은 GUI가 닫혀 있으면 클라이언트가 `List`를 호출하지 않습니다.
- Presence는 다른 서버의 초대 가능 여부를 위해 로비를 떠나기 전까지 갱신됩니다. 로비를 떠나면 `removePresence`가 호출됩니다.
- 하트비트를 이벤트만으로 바꾸면 `StaleSeconds = 25` 판정이 깨집니다. 주기를 25초보다 충분히 짧게 유지해야 합니다.
- 전 서버가 같은 파티를 폴링하지는 않습니다. 하트비트는 로컬 멤버가 있는 파티만, 메시지는 로컬 멤버가 있을 때만 재조회합니다.
- 목록은 SortedMap 범위 조회이지, 유저 수 제곱으로 전체를 훑지 않습니다.
- TTL: Presence 90초, 파티 인덱스는 90초, 개인전 세션 3600초, 매치 3600초, 티켓 1800초. 파티 본문 TTL은 대기 최대 수명(2시간)에 여유를 더한 값이며 하트비트로 늘지 않습니다.
- MemoryStore 실패 재시도는 3회, 서버 메모리 예산으로 그 이상 호출을 막습니다. 예산 초과 시 건너뛰므로 무제한 재시도는 아닙니다. 예산 초과가 잦으면 초대·참가가 실패합니다.

개인전 서버 재사용은 스테이지마다 세션 `Set`/`Get`이 반복되지 않게 합니다. 첫 입장 1회만 남습니다.

---

## 5. 기타 API

- **배지**: `TitleService.awardLinkedBadges`. 미지급 타이틀만. 실패 시 5초·30초·120초, 이후 그 배지는 이번 접속에서 중단 (`BadgeAwardRetry`). 보유 확인은 지급 시도에 붙어 있고, 매 프레임 조회는 없습니다.
- **친구**: `GetFriendsOnline`은 레이드 초대 목록을 열 때 클라이언트에서 호출합니다. 로비 대기만으로는 돌지 않습니다.
- **썸네일**: 로비 얼굴은 60초 sweep, 파티 초상은 표시할 때. 클라우드 호출이지만 과금 항목으로 확인되지는 않았습니다.
- **가격**: `DeveloperProductPrice.refresh`는 이미 가격이 있어도 상점을 다시 열면 `GetProductInfo`를 다시 호출합니다. 실패만 재시도하는 것이 아닙니다. 한도 문제이며 청구 단가는 확인되지 않았습니다. `UnitModelBuilder`는 에셋 타입을 캐시합니다.
- **Teleport 재시도**: `PlaceTeleportUtil` 기본 3회, 간격 1초. 개인전 이동·거부 후 로비 복귀는 각 3회 후 포기 또는 Kick (`MaxTravelAttempts`, `MaxReturnAttempts`). 로비 복귀 `TeleportInitFailed`는 Flooded면 15초 후 1회, Failure면 1초 후 1회이며 그 안의 `teleportAsync`가 다시 최대 3회입니다. 루프는 아닙니다.
- **분석**: 로비 준비 후 UTC 날짜당 TotalData 1회. 날짜를 프로필에 먼저 쓰고, 실패하면 보내지 않습니다. 자정 타이머로 다시 보내지 않습니다. LevelUp·Aura는 해당 행동 1회, StageData는 매치 결과 1회. 전투 틱마다 보내지 않습니다. 이벤트 전용 DataStore는 없습니다.
- **운영 설정**: 서버당 `GetConfigAsync` 시작 1회, `UpdateAvailable`일 때만 갱신. 실패 시 지연은 최대 60초까지 늘어납니다. 플레이어별 `GetConfigForPlayerAsync`는 쓰지 않습니다.
- **디버그**: `StudioTest.Enabled = true`이지만 `GameManager`는 `RunService:IsStudio()`일 때만 사용합니다. 라이브 Place에서는 타지 않습니다. `CombatDiagnostics.Enabled = true`는 Studio 조건이 없습니다.

---

## 6. 기능별 점검

### 6.1 로비에서 30분 동안 아무 것도 하지 않을 때

유저 1명, 파티 없음, UI를 열지 않음 (확인 + 분당 추정):

| 작업 | 30분 호출 | 클라우드 |
|---|---|---|
| PlayerData 자동 저장 | 12회 `UpdateAsync` (변경 없어도) | DataStore 읽기+쓰기 |
| 운영 작업 `actionable` | 90회 `UpdateAsync` | DataStore 읽기+쓰기. 최초 1회는 빈 키 생성 |
| Presence | 60회 `SetAsync` | MemoryStore |
| 패스 종료 확인 30초 | 60회 | 메모리. 정산할 패스가 없으면 저장 없음 |
| 영수증 flush 30초 | 60회 | outbox가 비어 있으면 DataStore 없음 |
| 로비 디렉터리 1초 | 1800회 비교 | 값이 같으면 Remote 없음 |
| 오오라 Attribute 1초 | 1800회 | Attribute가 같으면 복제 없음 |
| 파티 하트비트·목록 | 0 | 파티가 없고 모집 UI가 닫힘 |
| 분석 이벤트 | 날짜당 이미 보냈으면 0 | — |

30분 대기의 지배적 비용은 전투가 아니라 운영 작업 폴링입니다. 유저 수에 선형입니다.

파티에 들어가 대기만 하면 그 파티에 8초마다 MemoryStore `UpdateAsync`가 추가됩니다 (분당 7.5회, 파티당이며 인원 수가 아닙니다).

### 6.2 게임 플레이

전투 루프(`CombatService`, `ProjectileService`, `CostManager`, 데미지)는 DataStore·MemoryStore·Http 요청을 하지 않습니다. 골드·구슬·패스 경험치는 스테이지가 끝난 뒤 `StageClearGoldService`가 메모리에 반영하고 `saveNow` 1회를 시도합니다. 클리어 매치 ID로 같은 매치의 중복 지급을 막습니다.

유닛이 늘면 늘어나는 것은 서버 CPU와 이동·연출 Remote입니다. 영속 저장 횟수는 유닛 수와 무관합니다.

개인전 재도전·다음 스테이지(`PersonalMatchRestartService`)는 예약 서버와 JobId를 유지하고, PlayerData를 다시 열지 않습니다. 이전 전투의 전투·투사체·유닛 상태를 지운 뒤 같은 서버에서 `InGameService.init`을 다시 호출합니다. 레이드 재도전은 이 경로를 쓰지 않고 파티 이동을 유지합니다.

### 6.3 Place 이동

개인전 첫 입장에서 확인되는 순서:

1. 로비 `saveNowAwait` 1회
2. MemoryStore 세션 기록 2회 (`putSession`, `setServerSession`)
3. `TeleportAsync` (실패 시 상한 안에서 재시도)
4. 로비 `PlayerRemoving` → 문서 `Close` 1회
5. 게임 서버 문서 `OpenAndUpdate` 1회 (잠금이 남아 있으면 최대 5회 후 Steal 1회)
6. 입장 기록 `Get` 후 도착 `Update` 1회

로비로 돌아갈 때도 저장 → Teleport → Close → 로비에서 다시 Open이 반복됩니다. 스테이지를 다섯 번 이어서 해도, 서버를 재사용하면 2~6은 스테이지마다 반복되지 않습니다. 반복되는 저장은 클리어 `saveNow`와 150초 자동 저장입니다.

서버 재사용의 효과 (개인전, 추정):

| 항목 | 스테이지마다 새 서버 | 현재 재사용 |
|---|---|---|
| DataStore 개방·종료 | 스테이지당 Open+Close+이동 저장 | 방문당 1회, 클리어 저장은 유지 |
| MemoryStore 세션 | 스테이지당 2~4회 | 방문당 1쌍 |
| Teleport / 서버 기동 | 스테이지당 1서버 | 방문당 1서버 |
| 메모리 | 서버가 짧아 누수가 덜 보임 | 매치 종료 시 `clearPreviousMatch`가 전투 상태를 지움. 진단·모션 연결은 서비스 수명과 같이 남음 |
| CPU | 콜드 스타트 반복 | 전투 중 CPU는 동일. 로딩 스파이크가 줄어듦 |

레이드 서버 권한(예약 서버, 명단, 입장 거부, 이어하기 MemoryStore)을 개인전 재사용 방식으로 바꾸자는 제안은 하지 않습니다.

---

## 7. Analytics와 운영 로그

| 기록 | 발생 | 중복 |
|---|---|---|
| TotalData | 로비 로드 후, UTC 하루 1회. 테스트 프로필 제외 | 날짜 필드가 프로필에 있어 같은 날 재전송하지 않음. 전송 성공과 저장은 원자적이지 않아, 저장 후 전송 실패 시 그날 이벤트는 빠질 수 있음 |
| LevelUpData | 레벨업 성공, 최소 레벨 미만은 규칙에서 생략 | 호출처는 덱 레벨업 1곳 |
| AuraPowerUpData | 오오라 강화 성공 | 호출처는 오오라 1곳 |
| StageData | 일반 스테이지 시작 스냅샷 + 결과(클리어·포기) 1회 | 결과가 없으면 전송하지 않음 |
| 영수증 | `ProcessReceipt` 단일 등록, 감사 DataStore, 프로필 outbox | 구매 ID 원장. 재시도와 감사를 줄이면 중복 지급 위험이 생김 |
| 운영 도구 | 작업 저장소 + `warn` 로그. 같은 키는 15초에 한 번만 warn | 감사 저장과 별개 |

전투 프레임·유닛 단위 분석 이벤트는 없습니다. `print`/`warn`은 로비 기동, 저장 실패, 클리어 결과, 배지 지급에 남아 있습니다. Roblox 출력 한도에는 영향을 줄 수 있으나 클라우드 API 과금은 아닙니다.

---

## 8. RemoteEvent / RemoteFunction

Remote는 호출당 과금으로 보지 않습니다. 아래는 서버 CPU, 대역폭, 체감 지연입니다.

전투 중 확인된 주기 (`IngameConstants`):

| 채널 | 주기 | 크기·범위 |
|---|---|---|
| `UnitMotion` Unreliable | 이동 유닛 10Hz, 정지 유닛 2초. 패킷당 최대 20유닛, 압축 시 유닛당 32바이트+헤더 16 | 그 서버의 모든 전투 클라이언트. 개인전은 1명, 레이드는 최대 4명 |
| `UnitMotionControl` | 제거·순간이동·스냅샷 | 변화 시, 또는 입장 스냅샷 |
| 투사체 | 배치 32, Unreliable 사용 중 | 발사 수에 비례. 프레임마다 1발 1패킷은 아님 |
| `WorldVFX` | 같은 프레임 이벤트를 64개 단위로 묶음 | 타격·충돌이 많을 때 |
| `CombatDiagnosticReport` | 진단이 켜져 있으면 0.5초 | 전투 중 서버의 모든 클라이언트. 이동 패킷에도 진단 필드가 붙음 |
| 레이드 피해 | Attribute, 0.15초, 값이 바뀔 때만 | 레이드 보스전 |
| `PlayerDataSync` | `update()`마다 프로필 전체 | 클리어·성장·상점 때. 피격마다 아님 |
| 로비 디렉터리 | 내용이 바뀔 때만 `FireAllClients` | 1초 루프는 비교만 |
| 파티 Push | 상태 변경 시 해당 유저 | 8초 하트비트가 조용하면 버전을 올리지 않는 경로가 있음. 저장은 하트비트가 계속 함 |
| 운영 상태 | 설정이 바뀔 때, 입장 시 1회 | — |

이동 패킷 최적화(10Hz, 정지 2초, 20유닛 상한, Unreliable, 압축)와 충돌하는 제안은 하지 않습니다. 추가로 줄일 수 있는 것은 라이브에서의 진단 Remote입니다. 진단은 이동 생략 로직과 별개입니다.

개인전 서버는 클라이언트가 1명이라 `FireAllClients`가 사실상 1명입니다. 대역폭은 유닛 수에 비례하고, 경험 전체 인원 수에는 비례하지 않습니다. 레이드는 서버 안 인원(최대 4)만큼 곱해집니다.

---

## 9. 호출량 시뮬레이션

### 가정 (추정)

- 세션 30분 = 로비 5분 + 개인전 25분(스테이지 5분 × 5). 스테이지 사이는 서버 재사용.
- 로비에 있는 비율 5/30, 게임에 있는 비율 25/30. 30분 전원 로비 대기는 별도 줄.
- 로비 서버 정원은 코드의 `LobbyPlayerDirectory.Capacity = 50`. 실제 Place 설정이 다르면 서버 수만 달라지고 API 총량은 인원에 비례합니다.
- 개인전 Game 서버는 1명. 레이드 비율은 이 표에서 0으로 두고, 레이드가 늘면 MemoryStore는 파티·서버당 분당 약 7.5회로 추가됩니다.
- 재시도·예산 대기는 평균에 넣지 않았습니다. 장애 시 최대 5배(DataStore) 또는 3배(MemoryStore)까지 순간 증가할 수 있습니다.
- 한도 숫자는 Roblox 공개 한도(경험 전체, 분당)를 기준으로 한 것입니다. `UpdateAsync`는 읽기 한도와 쓰기 한도를 둘 다 1씩 사용합니다.
  - DataStore 읽기: `60 + 10 × 동시 접속`
  - DataStore 쓰기: `60 + 10 × 동시 접속`
  - MemoryStore Request Unit: `1000 + 100 × 동시 접속` (작은 값 1KB 미만을 1 unit으로 가정)
- “플레이어 1명당 분당”은 그 장소에 있는 동안의 값입니다. “전체”는 위 세션 비율을 적용한 경험 전체입니다.

### 동시 접속별 DataStore `UpdateAsync` (추정, 회/분)

쓰기 예산과 같은 횟수만큼 읽기 예산도 씁니다.

| 동시 접속 | 쓰기 예산 | 운영 폴링 (로비 1/6) | 자동 저장 (전원) | 클리어 저장 (게임 5/6, 5분당 1회) | 입장·퇴장 왕복 (30분당 약 6회) | 합계 | 예산 대비 |
|---|---:|---:|---:|---:|---:|---:|---:|
| 10 | 160 | 2.5 | 4 | 1.7 | 2 | 10 | 6% |
| 100 | 1,060 | 25 | 40 | 17 | 20 | 102 | 10% |
| 1,000 | 10,060 | 250 | 400 | 167 | 200 | 1,017 | 10% |
| 10,000 | 100,060 | 2,500 | 4,000 | 1,667 | 2,000 | 10,167 | 10% |

30분 전원 로비 대기, 동시 접속 10,000명: 운영 폴링 30,000 + 자동 저장 4,000 = 34,000. 예산의 34%. 파티·결제·레이드 정산·5회 재시도는 여기에 더해집니다.

### API별 요약

| API 및 함수 | 호출 위치 | 조건 | 1명당 분당 | 서버 1개당 분당 | 전체 (동접 10,000, 세션 모델) | 무료 기본 한도 | 추가 과금 | 과부하 | 최적화 |
|---|---|---|---|---|---|---|---|---|---|
| DataStore `UpdateAsync` 운영 작업 조회 | `AdminService` 631행, `AdminOperationRules.load` | 로비 전원, 20초 | 3 | 로비 50명이면 150 | 2,500 (로비 1,667명) | 쓰기 `60+10×CCU`, 읽기도 동일 소모 | 한도 확장 시 가능 | 중. 전원 로비면 높음 | 높음. 조회는 Get, 빈 키는 생성하지 않기 |
| DataStore `UpdateAsync` 자동 저장 | `Document` 570행 | 열린 문서, 150초, 변경 무관 | 0.4 | 인원×0.4 | 4,000 | 同上 | 同上 | 낮음 | 중간. 잠금 갱신은 유지하고 본문 비교 |
| DataStore `UpdateAsync` 개방·종료·이동·클리어 | `PlayerDataService`, Teleport, `StageClearGoldService` | 입장·퇴장·클리어·결제 | 세션당 약 8회 수준 (추정) | 개인전 서버는 클리어 시 0.2 | 약 3,700 | 同上 | 同上 | 낮음 | 낮음. 결제·이동 저장은 유지 |
| MemoryStore Presence `SetAsync` | `RaidPartyService.refreshPresence` | 로비 30초 | 2 | 로비 50명이면 100 | 3,334 | `1000+100×CCU` unit | 한도 확장 시 가능 | 낮음 | 중간. 45–60초로 늘리면 Stale 90초 TTL 안 |
| MemoryStore 파티 하트비트 | `heartbeatParty` | 대기 파티 8초 | 파티당 7.5, 인원당 아님 | 그 서버의 파티 수×7.5 | 파티 비율에 비례. 전원 무파티면 0 | 同上 | 同上 | 파티가 매우 많을 때 중간 | 낮음. 25초 Stale보다 짧게 유지 |
| MemoryStore 목록 `GetRangeAsync` | `RaidPartyStore.indexList` | 모집 UI 6초 | UI를 연 동안 10 | 연 사람 수×10 | UI를 연 비율만큼 | 同上 | 同上 | UI를 켜 둔 대량 접속 시 중간 | 이미 UI에 묶여 있음 |
| MemoryStore 개인전 세션 | `GamePlaceSessionStore` | 입장 1회 | 세션당 2~4 | 입장 순간만 | 10,000/30분 ≈ 333 입장/분 × 3 ≈ 1,000 | 同上 | 同上 | 낮음 | 재사용으로 스테이지 반복분은 이미 제거 |
| Messaging `PublishAsync` | `RaidPartyStore.publish` | 파티 변경 | 변경당 1 | 상한 `100+30×인원` | 파티 활동에 비례 | 서버별 발행 한도 (코드 주석: 150+60×인원) | 확인 안 됨 | 낮음 | 낮음. 상태 원본을 메시지로 옮기지 말 것 |
| TeleportAsync | `PlaceTeleportUtil` | 로비↔게임, 레이드 | 세션당 2 (개인전) | 해당 서버 1 | 약 667/분 (10,000명이 30분마다 왕복 1회) | Flood. 호출 과금 아님 | 서버 가동 시간 | 서버 수 | 개인전 재사용이 이미 적용됨 |
| Analytics `LogCustomEvent` | `AnalyticsEventService.transmit` | 하루 1 + 성장·스테이지 결과 | 세션당 수 회 | 동일 | 스테이지 5회면 입장당 약 6이벤트 | 플랫폼 이벤트 한도 | 확인 안 됨 | 낮음 | 낮음 |
| Badge `Award`/`UserHasBadge` | `TitleService` | 미지급 배지, 최대 4회 | 접속당 소수 | 동일 | 미지급 유저만 | 배지 한도 | 확인 안 됨 | 낮음 | 낮음 |
| Marketplace `GetProductInfo` | `DeveloperProductPrice.refresh` | 상점 재오픈마다, 가격이 있어도 | UI에 비례 | 클라이언트 | 상점을 자주 열면 한도 | 조회 한도 | 확인 안 됨 | 낮음~중간 | 중간. Ready면 재조회 생략 |
| `CombatDiagnosticReport` | `CombatDiagnostics` Heartbeat | `Enabled`이고 전투 중 0.5초 | 전투 중 2 | 개인전 2, 레이드 최대 8 송신 | 게임 인원 거의 전부 | Remote 과금 아님 | 없음 | CPU·대역폭 중간 | 높음. 라이브에서 끄기 |
| 유닛 이동 Unreliable | `UnitMotionService` | 전투 중 10Hz / 정지 2초 | 유닛 수에 비례 | 개인전: 이동 20유닛이면 약 10패킷/초 | 서버마다 독립 | Remote 과금 아님 | 없음 | 유닛이 많을 때 중간 | 이미 최적화됨. 더 낮추면 체감이 나빠짐 |

10 / 100 / 1,000명도 위 표와 같이 인원에 거의 선형입니다. 예산도 인원에 선형(`10×CCU`, `100×CCU`)이라, 세션 모델의 DataStore 비율은 약 10%로 비슷합니다. 위험이 커지는 경우는 비율이 아니라 “전원이 로비에서 운영 폴링을 맞는 시간”과 “재시도 폭주”입니다.

---

## 10. 우선순위

### P0 — 출시 전 반드시 해결

해당 없음.

확인 범위 안에서 데이터 유실을 구조적으로 확정하는 무한 재시도, 결제 이중 지급 경로, 외부 유료 API, 동접 1만의 세션 모델에서 기본 한도를 넘는 호출은 없었습니다. 결제·이동 실패 시 저장이 끝나기 전에는 진행하지 않고, 영수증 처리기는 한 곳입니다.

### P1 — 출시 전 개선 권장

1. **운영 작업 20초 `UpdateAsync`**  
   줄일 수 있는 양: 로비 체류 시간의 분당 3회 × 로비 인원. 동접 1만·로비 1/6이면 분당 약 2,500회, 전원 로비면 30,000회.  
   부작용: 폴링을 없애고 메시지만 남기면 메시지 유실 시 작업이 늦어집니다. `AdminOpWake`를 유지하고, 조회는 `GetAsync`로, 빈 키는 만들지 말고, 보정 주기를 수분 단위로 두면 감사 기록은 남습니다.

2. **라이브 전투 진단**  
   `CombatDiagnostics.Enabled = true`를 테스트 빌드에서만 켜면 전투 중 0.5초 Remote와 이동 패킷의 진단 필드가 사라집니다. 이동 생략·압축 로직과 별개입니다.  
   부작용: 라이브에서 전투 끊김 수치가 결과창으로 오지 않습니다. 수집이 필요하면 표본 서버나 짧은 기간으로 제한합니다.

3. **`saveNow`가 진행 중 저장과 겹치면 버려짐**  
   스테이지 클리어·일부 보상은 `task.spawn(saveNow)`입니다. 자동 저장이 `Saving`인 동안 호출되면 그 즉시 저장은 실패하고, 캐시는 다음 150초 저장을 기다립니다.  
   부작용 없이 막으려면 `saveNowAwait`처럼 한 줄로 합치면 됩니다. 저장 횟수를 늘리자는 뜻이 아닙니다. 놓친 최신 캐시를 진행 중 저장 다음에 한 번만 다시 쓰면 됩니다. 결제 경로의 대기 저장은 유지합니다.

### P2 — 성장에 따라

- 자동 저장 150초의 무변경 본문 기록. 잠금 시각 갱신 없이는 600초 세션 잠금이 위험합니다. 줄이면 분당 `0.4 × CCU`의 일부가 감소합니다.
- Presence 30초. 90초 TTL과 초대 판정을 유지하는 범위에서 45–60초로 늘릴 수 있습니다. 파티에 없는 유저도 초대를 받으려면 Presence 자체는 필요합니다.
- `DeveloperProductPrice.refresh`의 성공 가격 재조회.
- 로비 1초 디렉터리 비교, 오오라 Attribute 1초 비교. API는 아니지만 인원이 50인 서버에서 CPU를 조금 씁니다. 변경 이벤트로 옮겨도 동작은 같습니다.
- 서버 종료 시 `PlayerRemoving`과 `BindToClose`가 겹치면 같은 문서 저장이 두 번 갈 수 있습니다. 횟수 상한은 있습니다.

### P3 — 유지

- 영수증 `ProcessReceipt` + 감사 DataStore + `saveNowAwait`
- 배지 최대 4회 재시도
- Teleport 3회 상한, 거부 후 Kick
- 파티 `UpdateAsync` 안의 규칙, 메시지와 저장소의 역할 분리, 서버별 예산
- 개인전 서버 재사용, 레이드 예약 서버 권한
- 분석 이벤트 (하루 1회 Total, 행동당 1회)
- 전투 중 메모리 보상과 스테이지 종료 1회 저장
- 유닛 이동 10Hz / 정지 2초 / Unreliable
- 외부 HTTP 없음
- `PlayerDataBackup`은 라이브 루프에 연결되어 있지 않음

---

## 11. 최적화 전후 호출량 (추정)

동시 접속 10,000, 세션 모델(로비 1/6). P1의 운영 조회를 `GetAsync`로 바꾸고 빈 키 생성을 없애며, 보정 주기를 5분으로 늘리고, 전투 진단을 끈다고 가정합니다. 자동 저장과 결제·이동·클리어 저장은 그대로입니다.

| 항목 | 현재 | 개선 후 | 비고 |
|---|---:|---:|---|
| 운영 작업 `UpdateAsync` /분 | 2,500 | 0 | 쓰기가 필요한 실제 작업만 남음 |
| 운영 작업 `GetAsync` /분 | 0 | 약 333 | 로비 1,667명 × 0.2회/분 |
| PlayerData `UpdateAsync` /분 | 약 7,700 | 약 7,700 | 자동 저장·개방·클리어·이동 |
| DataStore 쓰기 예산 점유 | 약 10% | 약 8% | 읽기는 Get이 운영분만큼 남음 |
| 전원 로비 30분일 때 쓰기 | 약 34,000/분 (34%) | 약 4,000/분 (4%) | 자동 저장만 |
| 전투 진단 Remote | 전투 중 2회/초/서버 | 0 | 이동 패킷 최적화는 유지 |
| 개인전 스테이지 반복의 Teleport·Open | 이미 0에 가까움 | 동일 | 추가 절감은 클리어 `saveNow`를 없앨 때만 생기고, 그건 보상 유실 위험이 있어 권하지 않음 |

MemoryStore Presence를 60초로 늘리면 로비 인원 분당 2회가 1회가 됩니다. 동접 1만 세션 모델에서 약 3,300 unit이 1,700 unit으로 줄어 예산(약 1,000,000) 대비로는 여전히 작습니다.

---

## 12. 실측 방법

코드 추정과 라이브를 맞추려면 아래만 추가하면 됩니다. 이번 진단에서는 계측 코드를 넣지 않았습니다.

1. **DataStore**: 서버에서 `DataStoreService:GetRequestBudgetForRequestType`을 1분마다 남겨, `UpdateAsync`와 `GetAsync` 예산 소모를 봅니다. 운영 폴링 전후를 비교하면 P1 효과가 바로 나옵니다.
2. **호출 지점 카운터**: `PlayerDataStoreProxy.UpdateAsync`, `AdminOperationStore`의 update, `RaidPartyStore.call`, `GamePlaceSessionStore.call`, `AnalyticsEventService.transmit`에 분당 성공·실패·건너뜀을 서버 attribute로 올립니다. 이미 파티 서비스는 `Diag_*` attribute를 60초마다 갱신합니다. 유저 데이터는 넣지 않습니다.
3. **MemoryStore**: Presence, 파티 Update, 목록 Range를 우선순위(`high`/`low`)별로 집계합니다. 예산 거절 warn(`[RaidPartyStore] ... 요청 예산 초과`) 건수를 같이 봅니다.
4. **Remote**: 기존 `CombatDiagnostics`를 Studio 또는 내부 서버에서만 켜고, `MotionBatches`와 진단 보고서 간격을 확인합니다. 라이브 상시 전송은 끄더라도 이 계측 경로 자체는 유효합니다.
5. **세션**: 개인전 재시작 전후에 `game.JobId`, `game.PrivateServerId`, PlayerData 개방 횟수가 스테이지마다 늘지 않는지 확인합니다. `ServerMatchDiagnostics`가 재시작을 기록합니다.
6. **저장 경합**: `saveNow`가 `Saving` 때문에 `false`를 반환한 횟수를 집계합니다. 0이 아니면 P1의 병합이 실제로 필요합니다.
7. **한도**: Creator Dashboard의 DataStore·MemoryStore·Messaging 사용량과 서버 수를 출시 첫 주에 위 표와 비교합니다. 예산 숫자가 공개 한도와 다르면 표의 “예산 대비”만 다시 계산하면 됩니다.

---

## 13. 출시 전 반드시 수정해야 하는 항목

P0에 해당하는 수정 의무 항목은 없습니다.

출시 직후 인원이 로비에 오래 머물거나 동시 접속이 수천을 넘기 전에 처리하는 것이 좋은 항목은 10장의 P1 세 가지입니다. 그중 효과와 위험의 비가 가장 큰 것은 운영 작업 조회를 전원 `UpdateAsync`에서 빼는 일과, 라이브 전투 진단 Remote를 끄는 일입니다.

유지해야 하는 것:

- 영수증은 지금처럼 한 처리기와 `saveNowAwait`, 감사 저장
- Place 이동 전 저장 실패 시 이동 중단
- 세션 잠금과 유한한 Steal 1회
- 파티 규칙의 MemoryStore 트랜잭션과 레이드 서버 명단 검사
- 개인전 서버 재사용과, 스테이지 클리어 보상의 매치 ID 멱등
- 유닛 이동 패킷의 현재 생략·압축·Unreliable 설정
