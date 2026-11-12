# Ghost Rush – Place 버전 전환 및 서버 업데이트 구조 진단

진단일: 2026-11-12  
범위: 진단과 구현 설계만. 이번 작업에서 게임 소스코드는 수정하지 않았다.  
기준: 참고 문서보다 현재 소스를 우선했다. DataStore 안정성 구현 문서의 `saveNowAwaitStatus` 계약은 현재 `PlayerDataService`에 반영되어 있다.

표기:

- **이미 구현**: 현재 서버가 그대로 수행한다.
- **재사용**: 기존 함수를 호출하거나 같은 정책 모듈에 키만 얹으면 된다.
- **신규**: 지금 코드로는 불가능하다.
- **위험**: 잘못 연결하면 데이터 유실, 중복 보상, 무한 이동, 레이드 권한 붕괴가 난다.
- **API 확인**: Roblox 공식 문서와 소스의 현재 사용을 대조한 항목이다. 라이브 전 DEV에서 한 번은 더 확인한다.

Place ID는 `Constants.PlaceId` (`src/ReplicatedStorage/Shared/Constants.luau` 299–302행)이다. Lobby `98623438739756`, Game `71376658886423`. 버전 숫자는 Place마다 따로 올라간다. Lobby 101과 Game 201을 서로 비교하면 안 된다.

---

## 1. 현재 Lobby / Game 서버 구조 요약

**이미 구현.** 두 Place는 공유 모듈을 쓰고, 켜는 진입점만 다르다.

| Place | 진입 | 실제로 하는 일 |
|---|---|---|
| Lobby | `places/Lobby/src/server/LobbyInit.server.luau` 27–60행 | 정산 수령, 패스, 스폰, 관리자, PlayerData, Config, 상점·영수증, 가차, 덱, 파티, 개인전 출발 |
| Game | `src/ServerScriptService/Managers/GameManager.server.luau` 136–165행, 323행 | PlayerData, Config, 전투, 입장 허가, 레이드 매치, 개인전 같은 서버 재시작. `places/Game`의 GameInit은 매치 기동이 아니다 |

Lobby 초기화 순서 (`LobbyInit.server.luau`):

1. `RaidSettlementService.init("Lobby")` — 접속 시각을 보상 수령 기한으로 쓴다. PlayerAdded보다 먼저다.
2. `PassService`, 스폰, 이동 속도, `AdminService`
3. `PlayerDataService.init()` — 세션 오픈, 150초 자동 저장, PlayerRemoving, BindToClose
4. `OperationConfigService.init("Lobby")` — Config 조회는 비동기
5. 상점 처리기 다음 `ReceiptService.init()`
6. 덱, 가차, 오오라, 로비 인원, `AreaTeleportService`, `RaidPartyService`

Game 초기화 순서 (`GameManager.init`):

1. `PlayerDataService.init()` 후 `OperationConfigService.init("Game")`
2. 전투 모듈, `LobbyTeleportService`, `AreaTeleportService`, `RaidSettlementService.init("Game")`, `RaidMatchService`, `PersonalMatchRestartService`
3. 별도 스레드에서 입장 판정. 레이드 매치 기록이 있으면 `runRaidPartyEntry` (55–134행). 없으면 개인 세션 허가 후 `InGameService.init` (213–319행).

**이미 구현.** 개인전은 로비에서 새 `ReservedServerId`(서버가 만든 GUID)로 예약 서버를 만들고, 그 서버 안에서는 재도전·다음 스테이지가 같은 JobId를 유지한다. 레이드 재도전은 이 경로를 쓰지 않는다 (`PersonalMatchRestartService.luau` 1–6행).

**이미 구현.** 레이드 권한은 MemoryStore다. 파티·매치·티켓은 `RaidPartyStore`, 개인 입장 기록은 `GamePlaceSessionStore`. 클라이언트 TeleportData는 세션을 찾는 힌트일 뿐이고, 입장 허용은 서버 기록의 UserId·PrivateServerId·상태로 결정한다 (`GamePlaceSessionRules.luau` 1–8행, `evaluate` 279–348행).

**이미 구현.** 버전 전환 코드는 없다. `game.PlaceVersion`은 로딩 진단의 `Build` 필드로만 기록된다 (`LoadingGateService.luau` 90행, 345행, `AreaTeleportService.luau` 69행, `LobbyTeleportService.luau` 49행).

---

## 2. ConfigService 현재 구현 상태

구현 위치: `OperationConfigService.luau`, 순수 판정은 `OperationConfigRules.luau`. 클라이언트는 `OperationConfigController.luau`가 서버가 보낸 공개 상태만 본다. 클라이언트는 ConfigService를 호출하지 않는다.

### 2.1 초기화

**이미 구현.** `OperationConfigService.init(place)` (437–540행). `initialized`가 두 번째 호출을 막는다. Lobby는 `"Lobby"`, Game은 `"Game"`을 넘긴다. 이 문자열이 나중에 어느 MinPlaceVersion을 볼지 고르는 기준이 된다.

### 2.2 GetConfigAsync 횟수

**이미 구현.** 서버당 스냅샷 하나를 `provider.fetch`에서 `GetConfigAsync()`로 얻는다 (459–470행). 플레이어마다 호출하지 않고 `GetConfigForPlayerAsync`도 쓰지 않는다 (파일 헤더 5행). 실패하면 pcall이 잡고 `"CallFailed"`로 재시도한다. 성공한 스냅샷 객체는 유지하고, 이후에는 `Refresh()`만 호출한다 (482–490행).

### 2.3 스냅샷과 Refresh

**이미 구현.** `OperationConfigRules.createRuntime` (634–758행)이 스냅샷을 보관한다.

- `start`가 기동 시 한 번 읽는다.
- `UpdateAvailable`이면 `signalUpdate` → `Refresh` → `GetValue`.
- `Outdated == true`이면 같은 루프에서 최대 3회 (`LIMITS.MaxOutdatedPasses`, 29행) 다시 읽고, 그다음은 `"Outdated"` 실패로 백오프한다.
- 갱신 중 이벤트가 또 오면 `pending`으로 한 번 더 돈다 (706–727행). 같은 갱신을 두 루프가 동시에 돌리지 않는다.

`GetValue`는 `keyOrder()`에 있는 키만 읽는다 (498–506행). 오늘 키는 `OperationConfigRules.Keys` (32–43행)의 10개다. 여기에 없는 키는 서버가 알지 못한다.

### 2.4 UpdateAvailable

**이미 구현.** 첫 성공한 스냅샷에만 연결한다 (471–478행). 연결 해제는 없다. `init`이 한 번만 실행되므로 핸들러가 쌓이지 않는다. 서버가 꺼지면 프로세스와 함께 사라진다. 별도 Disconnect를 넣지 않아도 누수는 없다.

**API 확인.** 스냅샷은 그 시점의 값이다. Creator Hub에서 값을 바꿔도 자동으로 바뀌지 않고, `UpdateAvailable` 이후 `Refresh()`를 해야 한다. 공식 가이드: [Experience configs](https://create.roblox.com/docs/production/configs), [ConfigSnapshot](https://create.roblox.com/docs/reference/engine/classes/ConfigSnapshot). 전파는 서버마다 따로다. 소스 헤더 6–7행도 “동시에 막힌다고 보장하지 않는다”고 적혀 있다. DevForum의 ConfigService 답변에는 게임 서버까지 최대 약 5분이 걸릴 수 있다고 되어 있다. 운영 절차는 “버튼을 누른 즉시 전 서버 동시 전환”으로 잡으면 안 된다.

### 2.5 서버 내부 전달

**이미 구현.** 적용 결과가 바뀌면 `onChanged`가 `markFirst`, `broadcast`, `scheduleRetry`를 호출한다 (515–522행). 공개 상태는 `OperationRemotes.State`로 플레이어마다 나간다 (143–156행, 524–532행). 다른 서비스는 이벤트를 구독하지 않고, 필요할 때 `currentState()`를 읽는다. 전투 직전에는 `awaitSettled`로 첫 읽기를 최대 8초 기다린다 (`FIRST_WAIT_SECONDS`, 33행, 107–121행).

막히는 지점:

- 개인전 출발: `AreaTeleportService.teleportPlayer` 277–281행, 저장 후 315–318행, 세션 기록 후 381–388행
- 개인전 재시작: `PersonalMatchRestartService.requestRestart` 147–151행
- 레이드 출발: `RaidPartyService.depart` 962–966행, `raidEntryBlock` 601–604행
- 레이드 이어하기: `RaidContinuationService.retryBlocked` 34–40행
- 게임 입장 직전: `GameManager` 90–97행, 272–278행

### 2.6 로딩 실패와 재시도

**이미 구현.** 간격은 2초에서 두 배, 상한 60초, 0–1초 무작위 (`retryDelaySeconds` 218–227행, `scheduleRetry` 254–271행).

실패 시 `apply`는 이전 상태를 복제하고 관리자 목록만 비운다 (381–389행). 한 번도 성공한 적이 없으면 `initialState()`라 `Ready == false`다 (132–148행).

타입을 알 수 없는 불리언 키는, 이전에 정상값이 없으면 `Held = true`로 켜진 것으로 본다 (`takeFlag` 337–344행). 점검·가차 중지는 그래서 닫히는 쪽이다. 업데이트 모드에 이 규칙을 그대로 쓰면, 잘못된 문자열이 Immediate가 된다. 그렇게 하면 안 된다.

키가 없으면 `GetValue`가 nil이고 `Present = false`다. 불리언 키는 꺼짐으로 적용된다 (`takeFlag` 333–335행).

`Ready == false`이면 전투·소환·강화는 `"ConfigPending"`으로 막힌다 (`combatBlock` 505–512행, `spendBlock` 538–549행). 점검은 자동 Kick이 아니다. 클라이언트가 Leave를 보내면 저장 후 Kick한다 (`onLeave` 273–294행, `shouldKick` 472–477행).

영수증은 운영 스위치를 무시한다 (`receiptIgnoresSwitches` 234–236행). 결제 지급을 업데이트 모드로 건너뛰면 안 된다.

### 2.7 서버 종료 시 정리

**이미 구현.** Config 쪽 PlayerRemoving은 요청 제한 테이블만 지운다 (527–529행). UpdateAvailable 연결은 두지 않아도 된다. PlayerData의 종료 저장은 Config와 별도다 (834–886행).

### 2.8 불필요한 API 호출

**이미 구현.** 평상시 Config 호출은 기동 1회와 `UpdateAvailable` 때의 `Refresh`뿐이다. DataStore 폴링은 없다. 설정이 안 바뀌어도 `publish`는 호출된다 (695–703행). 클라이언트 방송이 한 번 더 나갈 수 있다. 업데이트 판정은 세대 또는 `(mode, minVersion, placeVersion)`이 같을 때 아무 일도 하지 않게 막으면 된다. 새 조회 루프는 만들지 않는다.

---

## 3. 네 가지 설정 추가 가능 여부

**재사용.** 새 ConfigService 루프와 새 DataStore는 필요 없다. `OperationConfigRules.Keys`와 `keyOrder()`, `State`, `cloneState`, `sameState`, `apply`에 네 필드를 넣고, 기존 fetch/refresh가 `GetValue`를 더 네 번 부르게 하면 된다.

Creator Hub 키 문자열은 코드와 글자까지 같아야 한다. 기존 키는 `maintenance`처럼 소문자 스네이크다. 이번에 정한 계약은 요청대로 다음 네 문자열이다.

| Creator Hub 키 | 타입 | 없을 때 | 읽는 서버 |
|---|---|---|---|
| `LobbyMinPlaceVersion` | number | 0 | Lobby만 강제 |
| `GameMinPlaceVersion` | number | 0 | Game만 강제 |
| `LobbyUpdateMode` | string | `Normal` | Lobby만 |
| `GameUpdateMode` | string | `Normal` | Game만 |

경험 전역 설정이라 두 Place가 네 키를 모두 읽지만, `init`에 넘긴 place로 자기 쌍만 적용한다. Game 서버가 Lobby 최소 버전을 보고 스스로 이사하지 않는다.

### 3.1 판정 규칙

`game.PlaceVersion`은 그 Place를 게시할 때마다 오르는 정수다.

| 조건 | 동작 |
|---|---|
| 최소 버전이 0이거나 현재 버전 이상 | `Active`. 모드가 Drain이어도 Teleport 없음 |
| 현재 버전이 최소 버전보다 작고 Normal | 기존 플레이. 이사 없음 |
| 같은 조건이고 Drain | 신규 플레이만 제한. 진행 중 전투·정산은 끝냄 |
| 같은 조건이고 Immediate | 신규 플레이 금지. 저장이 확인된 뒤 빠르게 이동 |
| Studio이거나 `PlaceVersion == 0` | 이사하지 않음. Studio Teleport는 이미 실패할 수 있다 (`PlaceTeleportUtil.formatError` 27–31행) |
| Config를 아직 못 읽음, 타입 오류, 모르는 모드 문자열 | **Normal과 최소 버전 0으로 둔다. Teleport하지 않는다** |
| 이전에 정상으로 읽은 뒤 연결이 잠깐 끊김 | 마지막 정상 모드를 유지. 실패했다고 Immediate로 올리지 않는다 |

`>=` 비교는 맞다. 같은 버전 서버를 구버전으로 보면 최신 서버끼리 계속 이동한다.

예외:

- 최소 버전을 실제 게시 버전보다 높게 넣으면 새로 만든 서버도 구버전이 된다. 이동은 버전을 올리지 못하므로 중단하고 대기한다. 7절의 반복 이동 규칙을 따른다.
- 모드를 Normal로 되돌려도 이미 게시된 코드가 이전 빌드로 돌아가지 않는다. 실행 중인 신버전 서버는 그대로 신버전이다.
- 첫 Config 성공 전의 8초 동안 전투는 기존대로 `ConfigPending`이다. 이 구간에 업데이트 Teleport를 시작하면, 설정 실패와 구버전을 구분하지 못한다.

### 3.2 상황별 반영

| 상황 | 현재 구조로 가능한가 |
|---|---|
| 서버 시작 전에 이미 값이 있음 | 가능. 첫 `GetConfigAsync`가 그 값을 읽는다. 코드를 가진 서버만 해당 |
| 실행 중 모드 변경 | 가능. `UpdateAvailable` → 기존 refresh. 구독자만 추가하면 된다 |
| 실행 중 최소 버전 증가 | 가능. 같은 경로. 현재 버전이 아직 이상이면 이동하지 않는다 |
| 다시 Normal | 가능. 대기 중인 이동은 취소하고, 이미 `TeleportAsync`가 성공한 건 되돌리지 않는다 |
| 키 누락 | 가능. nil이면 0 / Normal |
| 잘못된 타입 | **신규 파서 필요.** 기존 `takeFlag`의 Held=켜짐 규칙을 쓰면 안 된다 |
| Config 호출 실패 | 가능. 재시도는 이미 있다. 실패 중에는 이사하지 않는다 |
| 갱신 도중 연결이 끊김 | 가능. 공식 설명상 이전 스냅샷을 유지하고, 복구되면 `UpdateAvailable`이 다시 온다. 그 사이 마지막 정상값을 쓴다 |

**위험.** 설정을 못 읽었다고 Drain으로 가정하면, 일시 장애가 전 서버 재접속이 된다. 기본값은 항상 “이동하지 않음”이다.

---

## 4. 최초 도입 시 호환성 문제

**이미 구현된 버전 감지 기능은 없다.**

구버전 서버는 새 키를 `keyOrder()`에 넣기 전에는 `GetValue`를 하지 않는다. Config를 바꿔도 그 서버의 분기는 실행되지 않는다. 예시는 그대로다.

1. Lobby v100이 라이브다. 이 빌드에는 업데이트 분기가 없다.
2. 분기를 넣은 Lobby v101을 게시한다. v100 프로세스는 계속 v100이다.
3. `LobbyMinPlaceVersion = 101`로 바꿔도 v100은 그 키를 읽지 않는다.
4. v100은 만원이 되어 비거나, Creator Hub에서 구버전 서버를 재시작하기 전까지 남는다.

게시만으로는 기존 서버가 새 코드로 바뀌지 않는다. 공식 설명: [Release game updates](https://create.roblox.com/docs/en-us/projects/update-games). 재시작을 하지 않으면 구버전 서버가 빌 때까지 구버전이 남고, 그 동안 유저마다 버전이 다를 수 있다.

**API 확인.** 서버 관리의 “구버전만 재시작”은 최신 PlaceVersion이 아닌 서버를 매칭에서 빼고, 지연 후 종료하면서 유저를 최신 버전으로 옮긴다. Play 버튼 매칭은 구버전으로 가지 않지만, 지연이 끝나기 전에는 초대·Teleport·프로필 참가로 구버전에 들어갈 수 있다. 단순 게시는 `ServerRestartScheduled`를 울리지 않는다. 이 이벤트는 지연 재시작을 걸었을 때 대상 서버에서 발생한다 ([Restart Notifications](https://devforum.roblox.com/t/introducing-restart-notifications/4690885), [Release game updates](https://create.roblox.com/docs/en-us/projects/update-games)).

따라서 절차는 두 개다.

### 4.1 최초 도입

업데이트 코드를 아직 모르는 서버를 Config로 옮길 수 없다.

1. 네 키를 만들기 전에, 분기가 들어 있고 기본이 Normal·최소 버전 0인 빌드를 Lobby와 Game에 게시한다.
2. Creator Hub에서 **구버전 서버만** 재시작한다. 지연은 전투 길이보다 길게 잡는다. 일반 300초, 나이트·이벤트 420초, 레이드 180초 (`Constants.luau` 157–159행, `IngameConstants.luau` 431–432행).
3. 서버 목록에서 두 Place 모두 그 빌드만 남았는지 확인한다.
4. 그다음 Creator Hub에 네 키를 만들고 값은 0과 `Normal`로 둔다.
5. DEV에서 모드를 올려 새 코드가 반응하는지만 본다. 이때 최소 버전은 방금 게시한 버전 이하여야 한다.
6. 여기까지가 도입이다. 이 게시로는 Drain을 켜지 않는다.

이 재시작을 생략하면 v100은 영구히 반응하지 않고, 매칭이 살아있는 동안 신규 유저도 v100에 들어간다.

### 4.2 그 이후의 일반 업데이트

대상 서버는 이미 분기를 가지고 있다.

1. 새 Place를 게시하고, 새 서버의 `PlaceVersion`이 기대한 값인지 로그로 확인한다.
2. 그 값으로 해당 Place의 최소 버전만 올린다.
3. 모드를 Drain 또는 Immediate로 바꾼다.
4. 구버전 서버 로그와 서버 목록으로 감소를 확인한다.
5. 구버전이 남으면 구버전만 지연 재시작으로 뒷정리한다.
6. 최소 버전은 다음 업데이트를 위해 올려 둔다. 모드를 Normal로 되돌리는 것은 “구버전 잔존을 다시 허용”할 때만 한다.

**위험.** 최소 버전을 게시보다 먼저 올리면, 새 서버도 조건 미달이라 이동이 버전을 높이지 못한다. 게시와 버전 확인이 먼저다.

운영자가 Drain을 눈으로 보려면 서버 로그가 필요하다. 현재 OperationConfig 로그는 15초에 한 번, `place`, 시각, 동작, 결과를 찍는다 (`logEvent` 81–89행). 같은 형식으로 `placeVersion`, `minVersion`, `mode`, `state`, `redirect`를 남기면 된다. 서버 목록의 Place Version과 이 로그가 어긋나면 코드가 없는 서버가 아직 살아있는 것이다. 그 서버는 Config 로그에 업데이트 줄이 없다.

---

## 5. Normal / Drain / Immediate 적용 방식

Config의 모드와 서버 내부 상태는 별개다.

| | Config `UpdateMode` | 서버 상태 |
|---|---|---|
| 누가 정하나 | 운영자 | 서버가 자기 `PlaceVersion`과 모드로 계산 |
| 값 | Normal, Drain, Immediate | `Active`, `Draining` |
| 유저 단위 | 없음 | 이동 중 `Migrating`, 중단 후 `Held` |

`Active`는 기존 서버다. 개인전 재사용, 레이드 출발, 로비 기능이 그대로다. 최신 서버는 모드와 상관없이 `Active`다.

`Draining`은 “이 프로세스가 구버전”일 때만이다.

- Drain: 이미 시작한 전투와 정산은 끝내고, 다음 플레이는 새 서버로 보낸다.
- Immediate: 새 전투를 바로 막는다. 진행 중 전투를 유닛 위치까지 이사하지 않는다. 정산할 보상이 있으면 저장 확인 후 이동하고, 승리 이전이면 승리 보상을 만들지 않은 채 저장 후 로비로 보낸다. 패배 처리로 보상을 지어내지 않는다.

`Held`는 유저 상태다. 이동이 버전을 올리지 못했거나 재시도 한도를 넘기면 더 이상 Teleport하지 않고 안내만 보여 준다. Kick하지 않는다.

모드가 실행 중 Normal로 돌아오면 `Draining`을 `Active`로 되돌린다. 아직 나가지 않은 `Migrating` 예약만 취소한다. 이미 도착한 유저를 구버전으로 다시 부르지 않는다.

점검 모드(`maintenance`)와 업데이트 모드는 동시에 있을 수 있다. 점검은 기존처럼 전투·소비를 막고 Leave 확인 후 Kick이다. 업데이트는 저장 후 같은 Place의 새 서버로 Teleport다. 점검 GUI의 확인 버튼을 업데이트에 재사용하면 유저가 경험에서 쫓겨난다.

---

## 6. Lobby 신규 입장 및 기존 유저

### 6.1 기존 로비 유저

**재사용.** 저장 후 이동은 `LobbyTeleportService.teleportPlayerToLobby` (169–208행)와 같다. `saveNowAwait`가 `Saved`일 때만 Teleport한다 (192–195행). 목적 Place는 공개 매칭이다. `ReservedServerId`를 넣지 않는다.

**신규.** Drain/Immediate를 받은 구버전 로비는 다음을 막는다. 기존 `spendBlock`·`combatBlock`에 “구버전 로비” 이유를 더하면 된다.

- 새 상점 구매, 가차, 레벨업, 오오라 강화, 소탕, 개인전 출발, 새 레이드 출발
- 진행 중이던 `update`와 영수증 지급은 끝까지 수행한다. 영수증은 스위치와 무관해야 한다
- 파티에 있으면 로비끼리의 공개 Teleport로 PlayerRemoving이 나고, 지금은 `markDisconnected`만 한다 (`RaidPartyService` 1958–1976행). 파티 기록은 MemoryStore에 남는다. 멤버가 각자 새 로비에 들어가 하트비트로 다시 연결되면 대기 파티는 유지된다. 파티를 업데이트 때문에 해산하지 않는다
- 출발이 이미 `Departed`인 멤버는 로비 이사보다 레이드 이동이 우선이다. 로비 Drain이 레이드 예약 서버 이동을 중간에 끊으면 안 된다

저장이 `Pending` 또는 `Failed`이면 Teleport하지 않는다. 기존 150초 저장과 다음 버튼이 다시 시도한다. 무한 Teleport로 저장을 재촉하지 않는다.

Teleport 실패는 기존 `TeleportInitFailed` 재시도(Flooded 15초, Failure 1초, `LobbyTeleportService` 229–278행)를 쓰되, 업데이트 경로는 7절의 횟수에서 멈춘다. 실패해도 세션은 PlayerRemoving 전이므로 열린 채로 남는다. 데이터를 다시 열 필요가 없다.

안내 GUI는 **신규**다. `OperationMaintenance`는 “확인 후 Kick”이다 (`OperationConfigController.luau` 179–240행). 문구와 원격만 참고하고, 동작은 로딩 화면에 가깝게 “데이터를 저장한 뒤 최신 로비로 옮기는 중”으로 둔다. 클라이언트는 Config를 직접 읽지 않고 서버 상태 원격만 본다.

### 6.2 구버전 로비에 새로 들어온 유저

**이미 구현.** `PlayerAdded` 시점에 서버는 `game.PlaceVersion`을 안다. 유저 데이터보다 먼저 버전 숫자 자체는 볼 수 있다.

**위험.** 버전만 보고 초기화를 생략하면 안 된다.

- `ReceiptService`를 안 켜면 그 서버로 온 영수증이 처리되지 않는다
- `RaidSettlementService`의 접속 시각·수령을 건너뛰면, 이사 전에 열린 프로필과 수령 기한이 어긋난다
- 파티 복원(`restoreMembership`, 1940행 근처)을 생략하면 대기 중 파티원이 유령 접속으로 남는다

안전한 순서는 지금 초기화를 유지하는 것이다.

1. 기존 서비스는 모두 켠다.
2. 유저가 들어오면 Config 첫 읽기를 기다린다 (최대 8초).
3. `Active`이면 지금처럼 플레이한다.
4. `Draining`이면 전투·상점·파티 모집·출발 입력을 막는다. 데이터 오픈, 영수증, 이미 수락된 레이드 보상 수령은 그대로 둔다.
5. 수령과 영수증이 끝나면 `saveNowAwaitStatus == "Saved"`를 확인한다.
6. 그다음 같은 Lobby Place로 Teleport한다. 그 전에 일반 플레이를 시작하지 않는다.

데이터 오픈 전에 Teleport하면 세션 잠금이 이전 서버에 남거나, 반대로 잠금을 훔친 새 서버와 닫히는 구서버가 겹친다. 기존 이동도 저장이 끝난 뒤에만 보낸다. 업데이트도 그 순서를 벗어나지 않는다.

### 6.3 Game에서 Lobby로 돌아올 때

**이미 구현.** `LobbyTeleportService.resolveLobbyPlaceId` (90–101행)는 TeleportData의 `ReturnPlaceId` 또는 `Constants.PlaceId.Lobby`로 `TeleportAsync`한다. 예약 서버를 지정하지 않는다.

**API 확인.** 이 호출은 “항상 최신 로비 서버”를 보장하지 않는다. 구버전 로비가 매칭에 남아 있으면 거기에 들어갈 수 있다. 지연 재시작이 걸린 뒤에 한 Teleport는 최신 버전으로 간다는 설명이 있다. 재시작을 걸지 않은 게시만으로는 그 보장이 없다.

구버전 로비에 떨어져도, 그 로비가 업데이트 코드를 가지고 있으면 6.2의 입구 검사로 다시 보낸다. 코드가 없는 로비면 4.1의 재시작 전이다. 반복은 7절에서 자른다.

---

## 7. Game 개인전 재도전·다음 스테이지 전환

### 7.1 현재 재사용 경로

**이미 구현.** 클라이언트 `RequestRestart`가 `"Retry"` 또는 `"Next"`를 보낸다 (`PersonalMatchRestartService` 91–94행, 207–214행).

조건:

- 한 번에 하나의 재시작 (`restarting`, 95–98행)
- `EntryAdmitted == true` (99–102행)
- 매치가 끝났고 레이드가 아님 (103–118행)
- `"Next"`는 `AreaProgress.getNextSameModeAreaStage` (124–132행)
- 진행도·덱·운영 차단을 통과 (135–151행)
- `clearPreviousMatch`로 전투 객체만 지운다 (79–89행, 158–167행). 프로필 보상은 여기서 내지 않는다
- `InGameService.init`으로 **같은 서버**에서 다음 전투를 연다 (193행)

보상은 전투 종료 때 이미 메모리에 들어간다 (`InGameService` 749–799행).

- 골드: `StageClearGoldService.grantAfterStageClear`가 `Account.LastStageClearMatchId`로 같은 매치를 한 번만 처리 (72–76행, 102–103행)
- 최초 클리어: 이미 클리어한 스테이지면 빈 목록 (`StageFirstClearReward.grant` 39–41행)
- 지역 별 보상: 종료 처리 안에서 한 번. 재시작 경로는 `grantAfterStageClear`를 다시 호출하지 않는다

**위험.** 재시작 경로는 이동 전 저장을 하지 않는다. 같은 서버에서는 세션이 열려 있어 이후 자동 저장으로 남는다. 다른 서버로 보내는 순간부터는 `Saved` 확인이 필요하다. 확인 없이 보내면 새 서버가 보상 반영 전의 프로필을 연다.

### 7.2 Drain에서 갈라지는 지점

**신규.** `requestRestart`에서 운영 차단 통과 후, `clearPreviousMatch` 전에 서버 상태를 본다.

- `Active`: 지금 코드 그대로 같은 서버
- `Draining`: 로컬 `InGameService.init`을 호출하지 않는다

Draining 순서:

1. 전투는 이미 `Ended`다. 보상 `update`는 끝나 있다. 종료 처리를 다시 호출하지 않는다.
2. `saveNowAwaitStatus == "Saved"`까지 기다린다. `Pending`/`Failed`면 결과 화면을 유지하고 버튼을 다시 누를 수 있게 `restarting`을 내린다.
3. 새 GUID로 개인 세션을 만든다. 로비 출발과 같은 `GamePlaceSessionRules.createPersonal` + `GamePlaceSessionStore.putSession` + `setServerSession` (`AreaTeleportService` 339–380행).
4. `TeleportOptions.ReservedServerId`에 그 GUID만 넣는다. 지금 서버의 `PrivateServerId`는 넣지 않는다.
5. TeleportData에는 `AreaId`, `Stage`, `GameSessionId`, 업데이트 이동 횟수, 출발 `PlaceVersion`만 넣는다. 덱·오오라·난이도는 프로필에 있다. 새 서버가 프로필을 열고 `GameManager`가 세션의 AreaId·Stage로 시작한다 (220–223행, 318행).
6. 도착 서버는 기존 입장 허가(`GamePlaceAdmissionService.waitForPersonal`)를 그대로 쓴다. 허가에 실패하면 기존처럼 로비로 돌려보내되, 그 복귀는 업데이트 루프 횟수에 포함된다.

Teleport가 실패하면:

- 유저는 아직 구버전 서버에 있고 세션은 열려 있다
- 보상은 3번에서 저장된 상태다. 버튼을 다시 눌러도 `endMatch`가 다시 돌지 않으므로 같은 매치 보상이 한 번 더 나가지 않는다
- 사용하지 않은 새 세션은 `mayRetire`로 `Ended` 처리한다 (`AreaTeleportService.endUnusedSession` 174–185행)
- `restarting`을 풀어 같은 결과 화면에서 다시 시도하게 한다

**재사용.** `AreaTeleportService`의 세션 생성·저장·재시도·실패 정리. 클라이언트 `RequestTeleport` 원격으로 이 분기를 열면, 최신 서버에서도 유저가 서버를 갈아탈 수 있다. 서버가 `Draining`일 때만 내부 함수로 호출한다.

### 7.3 새 예약 서버가 최신 버전이라는 보장

**API 확인.** `TeleportOptions.ReservedServerId`는 개발자가 넣는 식별자다. 새 GUID의 첫 Teleport가 예약 서버를 만들고, 같은 ID는 그 서버로만 간다. 공식 문서: [TeleportOptions.ReservedServerId](https://create.roblox.com/docs/reference/engine/classes/TeleportOptions). 지금 개인전·레이드가 이 방식으로 GUID를 만든다 (`AreaTeleportService` 341행, `RaidPartyService.depart` 967–968행). `ReserveServer` 접근 코드는 구 기록에만 남아 있다 (`GamePlaceSessionRules.routeOf` 169–182행).

새 GUID는 만드는 시점의 게시 버전으로 서버가 뜨는 것이 정상이다. 그래도 출발 서버는 도착 서버의 `PlaceVersion`을 미리 알지 못한다. 도착 서버가 자기 버전을 검사한다.

- 도착 버전이 최소 버전 이상이면 전투를 시작한다
- 도착 버전이 출발 버전보다 높지만 아직 최소 버전 미만이면 이동이 전진한 것이다. 횟수 안에서 한 번 더 보낼 수 있다
- 도착 버전이 출발 버전 이하이면 더 새로운 서버가 없는 것이다. 최소 버전이 게시보다 높거나, 새 빌드가 아직 서버를 안 만든 경우다. **추가 Teleport를 멈춘다**

이 비교가 무한 루프를 막는 중심이다. 횟수만 세고 같은 버전으로 계속 보내면 예약 서버만 늘어난다.

### 7.4 시나리오 7·8 (재도전, 다음 스테이지)

Game v200 전투 중 v201 게시, `GameMinPlaceVersion = 201`, `GameUpdateMode = Drain`.

- v200의 현재 전투는 `Active`가 아니므로 끊지 않는다
- 종료·정산·`Saved` 확인 후 Retry/Next는 `InGameService.init`으로 가지 않는다
- 새 GUID 세션의 AreaId·Stage는 재도면 현재 스테이지, 다음이면 `getNextSameModeAreaStage` 결과다
- 덱은 저장된 프로필 그대로다
- v201 도착 서버는 `PlaceVersion >= 201`이면 기존 입장 절차로 그 스테이지를 시작한다
- v200을 재사용하지 않는다

---

## 8. 레이드 및 파티 서버 버전 전환

개인전 분기를 레이드에 복사하지 않는다. 레이드는 이미 “이어하기 = 새 예약 서버”다 (`RaidContinuationService` 383–417행이 GUID와 매치 기록을 새로 만든다). 같은 서버 재사용을 끄는 작업이 아니다. 막아야 하는 것은 **구버전 로비에서의 신규 출발**과 **정산이 끝나기 전의 이동**이다.

### 8.1 현재 권한

**이미 구현.**

- 출발은 로비 `RaidPartyService.depart` (920–1079행). 명단 검증, 운영 차단, 새 GUID, `RaidPartyStore.setMatch` / `setServerMatch`, 파티를 `Departed`로 바꾼 뒤 멤버 서버가 `handleDeparture`로 보낸다
- 전원 `Saved`가 아니면 출발하지 않는다 (`handleDeparture` 843–893행). 한도를 넘기면 파티에서 빼고 저장 실패를 알린다. 저장 실패를 성공으로 보고 보내지 않는다
- 개별 `teleportToMatch`도 보내기 직전 `saveNowAwaitStatus`가 `Saved`가 아니면 중단한다 (752–764행)
- 이어하기 재도전은 운영 차단 시 취소한다 (`retryBlocked` 34–40행, `finalize` 364–375행)
- 로비 복귀는 정산 대기 후 전원 저장이 확인된 사람만 한 번의 `TeleportAsync`로 보낸다 (`sendTogether` 213–273행). 한 명이라도 미확정이면 아무도 보내지 않는다
- 예외가 하나 있다. 로비 복귀가 시도 한도에 닿고 아직 기한 안이면, 저장이 `Saved`가 아니어도 보내고 퇴장 저장에 맡긴다 (`send` 327–331행). 업데이트 이동은 이 예외를 쓰면 안 된다
- 오브는 입장 때가 아니라 승리 정산 때 차감한다 (`RaidRewardService.applyGrant` 92–104행). 같은 `matchId`는 `AlreadyProcessed`다 (78–86행)
- 방장이 전투 중 나가면 `delegate`하고, 투표·준비 중이면 투표를 취소한다 (`RaidContinuationService` 523–536행). 이동 중 퇴장은 위임 없이 그 유저의 이동 기록만 지운다

파티원 네 명이 서로 다른 로비 서버에 있는 것은 정상이다. 파티의 기준은 각 서버 메모리가 아니라 `RaidPartyStore`다.

### 8.2 Drain

**재사용.**

- 이미 시작된 레이드 전투는 종료까지 둔다
- 승리하면 지금처럼 `recordVictory`로 회복 기록을 먼저 쓰고 `settleConnected`로 지급한다 (`InGameService` 764–779행)
- `RaidSettlementService.awaitPending` 후 전원 `Saved`를 확인하고, 이어하기 재도전은 **이미 새 GUID를 만들므로** 그 새 예약 서버가 새 Game 버전을 받게 둔다
- 파티 단위 이동(`sendTogether` / 멤버별 `send`)과 MemoryStore 버전 검사는 유지한다

**신규.** 구버전으로 판정된 **로비**에서만 `depart`를 막는다. 위치는 매치 기록을 쓰기 전인 `raidEntryBlock` 옆 (962행 근처)이다. 기록을 쓴 뒤에 막으면, 다른 로비의 멤버 서버가 이미 출발 신호를 본다.

구버전 **게임** 서버는 신규 레이드를 만들지 않는다. 레이드 생성은 로비 `depart`뿐이다. 게임 서버가 막을 일은 이어하기 재도전과, Immediate일 때의 진행 중 전투다.

구버전 예약 서버에 명단 유저가 다시 붙는 것은, 그 매치가 `InRaid`이고 도착 기한·세션 규칙이 허용하는 동안만 유지한다. 끊긴 파티원을 새 버전으로 보내 버리면 남은 세 명과 서버가 갈라진다. Drain 중 재접속은 **같은 매치의 구버전 서버**가 맞다. 매치가 끝난 뒤의 재도전만 새 버전으로 간다.

출발 티켓(`RaidPartyStore` Tickets, TTL 30분, `RaidPartyStore.luau` 33행)은 그 매치의 `ReservedServerId`로 이어진다. 진행 중 매치 티켓은 유지한다. 업데이트 때문에 티켓을 일괄 삭제하면 정상 재접속이 로비 거부로 바뀐다. 새 출발을 안 만들면 새 티켓은 생기지 않는다.

### 8.3 Immediate

**신규 정책. 개인전과 다른 종료를 쓴다.**

- 로비 `depart` 거부. 매치 기록을 만들지 않는다
- 게임에서 이어하기 `"Retry"` 거부. 이미 `retryBlocked`가 운영 차단을 보므로, 업데이트 상태를 그 차단에 포함하면 된다. `"Lobby"` 복귀는 막지 않는다
- 전투가 이기기 전이면 승리 기록과 오브 차감을 만들지 않고 전투 루프만 멈춘다. 오브는 정산 전이라 빠지지 않는다. 패배 보상을 대신 주지 않는다
- 이미 `recordVictory` / `settleConnected`가 시작됐으면 `awaitPending`과 `Saved` 전에는 이동하지 않는다. 지급 장부는 `matchId`라 저장이 두 서버에서 열려도 두 번째 지급은 `AlreadyProcessed`다. 그 보호는 “저장이 끝난 프로필”이 전제다. 미저장 프로필을 가진 채 새 서버를 열면 장부 기록이 아직 없어 이중 지급이 될 수 있다
- 로비행은 기존 `sendTogether`만 사용한다. 멤버마다 따로 개인전식 Teleport를 호출하지 않는다
- 한 명의 저장이 `Pending`이면 전원 대기. `send` 327–331행의 “한도 초과 시 저장 없이 로비 이동”은 타지 않는다

방장이 이사 도중 나가면 기존 위임·투표 취소를 그대로 둔다. 업데이트 서비스가 방장을 새로 뽑지 않는다.

이어하기 투표 중에 최소 버전이 올라가면, 재도전 확정 직전 `retryBlocked`가 다시 본다. 막히면 `Result`로 되돌리고 오류를 보낸다 (314–322행, 364–375행). 이미 만들어진 새 예약 서버 기록은 기존 실패 경로처럼 아무도 도착하지 않은 채 끝나야 한다. 도착자가 생기면 `mayRetire`가 기록을 지우지 않는다.

정산 도중 서버가 죽으면:

- 회복 기록 쓰기는 `BindToClose`에서 최대 25초 기다린다 (`RaidSettlementService` 412–417행)
- 프로필 지급 카운터 `pendingSettlements`는 이 대기 조건에 없다. 프로필 저장은 `PlayerDataService`의 `BindToClose`가 `closeSession`으로 최대 20초 기다린다 (592–615행, 848–862행)
- 플랫폼 종료 한도는 약 30초다. 두 대기가 겹치면 잘릴 수 있다
- 회복 기록만 써지고 프로필 저장이 실패하면, 로비 `claim` (230–284행)이 나중에 같은 `matchId`로 지급한다. 기록도 실패하면 기존과 같이 그 승리 보상은 없다

업데이트 경로의 종료는 이 사후 복구에 기대지 않고, 이동 전에 `awaitPending`과 `Saved`를 통과한다.

### 8.4 질문에 대한 결론

| 질문 | 결론 |
|---|---|
| 파티원 4명이 다른 상태에 놓일 수 있는가 | 있다. 로비 서버가 다르고, 이동 실패는 개인별로 `abandonDeparture`된다 (575–585행). 전투 서버는 매치당 하나다 |
| 업데이트 중 방장 퇴장 | 기존 `delegate`. 이동이 확정된 뒤에는 파티 상태가 MemoryStore의 `Moving`이다. 새 리더 선출 규칙을 만들지 않는다 |
| 이어하기 중 버전 변경 | 재도전만 취소. 로비 복귀는 저장 확인 후 진행 |
| 구버전 레이드에 신규 유저가 다시 합류 | 명단에 없으면 지금 규칙으로 거부. 명단 유저의 진행 중 재접속은 허용 |
| 구버전 레이드 재접속을 허용해야 하는가 | Drain의 진행 중 매치만 허용. 종료 후 재도전은 새 서버. Immediate에서 전투를 포기한 뒤에는 구 예약 서버로 다시 보내지 않는다 |
| 기존 입장 티켓 | 진행 중 매치 티켓은 유지. 새 출발을 막아 새 티켓을 만들지 않는다. 일괄 삭제는 하지 않는다 |
| 정산 전 서버 종료 | 회복 기록과 로비 수령이 기존 안전망. 업데이트 Teleport는 그 전에 저장을 확인한다 |

---

## 9. PlayerData 저장과 세션 잠금 안정성

이전 진단의 P1은 현재 코드에 들어가 있다.

**이미 구현.**

- `saveNowAwaitStatus`는 `"Saved" | "Failed" | "Pending"` (`PlayerDataService.luau` 509–569행)
- `saveNowAwait`는 `Saved`만 true (573–575행). `Pending`을 성공으로 보지 않는다
- 기준은 `Revision`과 `CommittedRevision`이다. 대기 중 더 최신 캐시가 있으면 `Saved`가 아니다 (`PlayerDataSaveGate.waitStatus` 108–130행)
- 저장이 겹치면 게이트가 한 번의 후속 저장으로 합친다 (`PlayerDataSaveGate.begin` 46–57행)
- 세션 잠금이 막히면 오픈 재시도 뒤 `Steal`을 한 번 한다 (717–725행). 잠금 만료는 주석 기준 10분
- 이동 전 저장은 개인 출발(311행), 로비 복귀(192행), 레이드 출발(752행, 848행), 레이드 이어하기(220행, 258행, 313행)에 있다
- 퇴장은 `closeSession`이 진행 중 저장을 최대 20초 본 뒤 `Close` (592–615행, 834–846행)
- `BindToClose`는 세션을 닫고 `CloseAllDocuments`를 호출한다 (848–862행, 886행)

**위험으로 남아 있는 것.**

- 게이트 실패 분기는 `Pending`을 지운다 (`afterWrite` 61–65행). 캐시의 값은 남고, 다음 저장이 다시 쓴다. 그 전에 프로세스가 죽으면 그 변경은 없다
- 레이드 로비 복귀의 마지막 시도는 저장 미확정이어도 보낼 수 있다 (327–331행). 업데이트 경로에서는 사용 금지
- `Steal`은 이전 서버가 아직 닫는 중인지 구분하지 못한다 (720–721행 주석). 저장을 먼저 끝내는 현재 이동 순서가 이 경쟁을 줄인다. 업데이트도 새 잠금 전달을 만들지 않고 이 순서를 쓴다
- 이사 실패 후 구버전 서버에 유저가 남아 있으면 세션을 닫지 않는다. `TeleportAsync` 실패는 PlayerRemoving이 아니다. 최신 캐시가 그 서버에 남아 있다

상황별:

| 상황 | 기대 |
|---|---|
| Drain으로 바뀐 순간 | 자동으로 전 유저를 즉시 저장하지 않는다. 전투 중인 개인전은 종료 후 저장. 로비 Immediate만 유저별 저장 후 이동. 저장 호출이 한 서버에서 동시에 터지지 않게 유저 간 간격을 둔다 |
| 정산 중 업데이트 감지 | 정산 `update`가 끝난 뒤 `Saved`를 기다린다. 정산 함수를 다시 호출하지 않는다 |
| `Pending`인 채 이동 요청 | Teleport 함수에 들어가지 않는다 |
| Teleport 실패 | 구서버 세션 유지. 저장된 보상 유지. 같은 매치 정산 금지. 세션 기록만 폐기 |
| 구버전에서 재시도 | 새 GUID. 이전 실패 세션 ID 재사용 금지 |
| 새 서버가 잠금 때문에 오픈 실패 | 기존과 같이 한 번 Steal 후 실패하면 Kick (“데이터를 불러오지 못했습니다”, 789행). 업데이트 루프를 이 Kick 대신 돌리면, 잠긴 프로필을 여러 서버가 번갈아 연다. 오픈 실패는 재이동 사유가 아니다 |

**재사용.** 새 저장 서비스는 만들지 않는다. 업데이트 Teleport는 개인전·레이드가 이미 호출하는 `saveNowAwaitStatus`만 사용한다.

---

## 10. Teleport 및 ReservedServerId

**이미 구현.**

- 공통 호출은 `PlaceTeleportUtil.teleportAsync` (36–60행). 기본 3회, 간격 1초. 호출자가 `attemptLimit`을 낮출 수 있다
- 개인 출발은 매번 새 GUID를 `ReservedServerId`와 `PrivateServerId`에 넣고 MemoryStore에 세션과 서버 인덱스를 쓴다
- 재시도는 같은 `TeleportOptions`라 같은 예약 서버로 간다 (`queueRetry` 187–236행). 최대 3회 후 세션을 버리고 유저에게 실패를 알린다 (`MaxTravelAttempts` 39행)
- 개인 재접속은 거부한다 (`evaluate` 338–339행). 레이드는 그 거부가 없다
- 입장 거부 후 로비 복귀를 3회 실패하면 Kick한다 (`returnAction` 205–209행, `GamePlaceAdmissionService.reject` 121–129행)

**신규.** 업데이트 이동 전용 횟수와 “도착 버전이 출발 버전보다 높은가” 검사. 이 검사를 입장 거부의 Kick 경로에 태우지 않는다.

**위험.** 구버전 개인 서버의 `PrivateServerId`를 다음 판의 `ReservedServerId`로 쓰면 유저는 같은 구버전 서버로 돌아온다. Drain의 의미가 사라진다.

**API 확인.** 공개 `TeleportAsync(placeId)`는 최신 버전을 보장하지 않는다. 새 `ReservedServerId`는 새 서버를 만든다. 같은 ID는 기존 서버를 유지한다. 예약 서버는 공개 매칭 대상이 아니라서, 구버전 재시작을 걸기 전까지 유저가 남아 있는 한 그 버전이 유지된다.

---

## 11. ServerRestartScheduled 연동

**이미 구현된 구독은 없다.** 게시만으로 이 이벤트가 온다고 가정하면 안 된다.

**API 확인.**

| 동작 | 공식 동작 |
|---|---|
| 게시만 | 기존 서버 유지. 새 서버부터 새 버전. 이벤트 없음 |
| 구버전만 재시작 | 최신 서버는 유지. 구버전은 매칭 제외 후 종료. 같은 서버의 유저는 하나의 대체 서버로 옮겨진다 |
| 지연 1–60분 | 대상 서버에서 `game.ServerRestartScheduled(restartTime, source, attributes)` |
| `source` | 운영 재시작은 `Enum.CloseReason.DeveloperUpdate`. 플랫폼 점검은 `Enum.CloseReason.RobloxMaintenance`. attributes는 점검 때 비어 있다 |
| 전달 | 지연 재시작의 best effort. 즉시 재시작에는 이 이벤트가 없다고 문서가 구분한다 |
| 지연 중 Teleport | 재시작이 예약된 상태에서 `TeleportAsync`하면 최신 버전으로 간다는 안내가 있다. 예약 전 공개 Teleport는 구버전에 떨어질 수 있다 |

게임 정책과 플랫폼 정책:

- Config Drain/Immediate는 코드를 가진 서버가 저장 후 스스로 이동하는 수단이다. 전투와 예약 서버를 구분할 수 있다
- 플랫폼 재시작은 코드가 없는 최초 구버전을 치우는 수단이고, 코드를 가진 서버가 이동에 실패했을 때의 뒷정리이다
- 플랫폼은 한 서버의 유저를 **같은 대체 서버**로 보낸다. 개인전 예약 서버에 이를 그대로 맡기면, 서로 다른 세션의 유저가 한 서버에 모이거나 `PrivateServerId`가 세션 기록과 달라 `GamePlaceAdmissionService`가 거부한다 (292–309행). 거부는 로비 복귀 후 3회 실패 시 Kick이다

동시 발생 시 순서:

1. `DeveloperUpdate`가 오면 서버를 `Draining`으로 본다. Config가 Normal이어도 플랫폼이 구버전을 끄려는 상황이다
2. `RobloxMaintenance`도 저장과 종료는 같게 하되, “새 버전으로의 게임 업데이트” 문구와 섞지 않는다
3. 개인전은 플랫폼이 옮기기 전에, 전투가 끝날 시간이 있으면 끝내고 `Saved` 후 **그 유저 전용 새 GUID**로 보낸다. 시간이 없으면 승리 보상을 만들지 않고 저장 후 로비로 보낸다
4. 레이드는 8.3이다. 파티를 한 명의 개인 예약 서버로 쪼개지 않는다
5. 이미 우리 Teleport가 성공하면 플랫폼 종료 시점에는 그 유저가 없다. 두 번 이동하지 않도록 유저당 `Migrating` 잠금을 둔다
6. `restartTime`까지 남은 시간이 남은 전투보다 짧으면 새 전투를 시작하지 않는다. 일반 300초, 나이트 420초, 레이드 180초가 지연 1분보다 길 수 있다

`BindToClose`는 최후 저장이다. 재시작 설계의 본 저장은 그 전에 `Saved`를 받는 것이다.

---

## 12. 무한 Redirect 및 Teleport 실패

### 12.1 버전 설정 오류

| 오류 | 동작 |
|---|---|
| 최소 버전이 게시 버전보다 높음 | 새 서버도 미달. 도착 버전이 출발 이하이면 `Held`. 로그에 운영 오류 |
| 모르는 모드 문자열 | Normal. 이동 없음 |
| Lobby 최소 버전을 Game에 적용 | place 필드로 금지 |
| Game 숫자를 Lobby 키에 입력 | 그 Place만 영향. 다른 Place는 자기 키를 본다. 운영 실수이므로 로그로 남긴다 |
| Normal로 되돌림 | 이후 이동 취소. 코드 롤백은 아님 |
| 나쁜 빌드 롤백 | 더 낮은 버전을 다시 게시해도 이미 뜬 높은 버전 프로세스는 남는다. 최소 버전을 낮추면 그 높은 서버는 `Active`로 남고, 새로 뜨는 서버는 롤백 빌드다. 두 코드가 공존한다. 데이터 필드를 그 빌드에서 추가했다면 10절 혼합 버전 규칙을 먼저 본다 |

### 12.2 Teleport 실패

기존 처리로 충분한 것: `TeleportAsync` 실패, `Flooded`(15초), `TeleportInitFailed`, 세션 MemoryStore 기록 실패 시 이동 취소, 도착 창 180초·세션 TTL 60분 (`GamePlaceSessionRules` 37–38행).

**신규로 막을 것:** 입장 허가 실패를 같은 구버전 Game으로 다시 보내는 것, 저장 `Pending`인데 재시도만 하는 것, 실패한 GUID를 다음 시도에 재사용하는 것.

예약 서버 생성이 느리면 기존 도착 대기(개인 120초, `waitForPersonal` 214행) 안에서 끝나야 한다. 그 안에 기록이 없으면 유저를 다시 구버전으로 루프하지 않고 로비 복귀 실패 경로를 타되, 업데이트 `Held`이면 Kick 대신 안내로 멈출 수 있게 입장 거부 Kick과 분리한다.

### 12.3 반복 이동

막을 고리:

- 구버전 로비 → 공개 로비 Teleport → 다시 구버전 로비
- 구버전 게임 → 새 GUID → 아직도 최소 버전 미만 → 다시 새 GUID

TeleportData에 `UpdateHops`(0부터)와 `UpdateSourceVersion`(출발 `PlaceVersion`)을 넣는다. 권한 판정에는 쓰지 않는다. 힌트다.

중단 조건 (하나라도 해당하면 `Held`):

- `UpdateHops >= 2`
- 도착 `PlaceVersion <= UpdateSourceVersion`
- Config 미준비, 타입 오류, 모드 Normal
- 같은 유저의 이전 이동이 `Migrating`이고 아직 45초가 안 지남 (중복 클릭·이중 이벤트)
- 저장이 `Saved`가 아님

재시도 간격은 기존 1초를 그대로 쓰지 않고, 업데이트 경로만 3초 다음 8초로 둔다. Flooded는 기존 15초를 유지한다. 한도를 넘기면 안내만 남긴다. “게임을 완전히 나갔다가 다시 입장”이 매칭이 구버전을 더 이상 주지 않을 때의 수동 복구다. 서버가 그 재입장을 자동으로 반복하지 않는다.

`Held`에서도 영수증과 이미 열린 프로필 저장은 계속한다. 새 전투만 막는다.

### 12.4 혼합 버전 데이터

**이미 구현.** 프로필 코덱은 스키마 밖 필드를 shadow로 붙였다가 저장 시 되돌린다 (`PlayerDataStorageCodec.captureUnknown` 442–447행, `restoreUnknown` 449–454행, 저장 직전 복원 1541행 근처). 지금 라이브에 이 코덱이 있는 빌드끼리는, 새 빌드가 필드를 추가해도 구 빌드 저장이 그 필드를 지우지 않는다.

**위험.** 코덱이 없던 더 오래된 빌드가 프로필 전체를 다시 쓰면 새 필드를 잃을 수 있다. 최초 업데이트 도입 빌드에 UserData 형식 변경을 넣지 않는다.

| 데이터 | 호환 |
|---|---|
| UserData | 위 shadow가 있는 빌드끼리 유지. 업데이트 첫 버전에 스키마 변경 금지 |
| TeleportData | 구서버는 모르는 필드를 무시한다. `UpdateHops`가 없어도 0으로 본다 |
| GamePlaceSessionStore | 기존 필드만으로 입장이 결정된다. 필수 필드를 바꾸지 않는다 |
| 파티·레이드 매치 | MemoryStore 스키마를 이번 작업에서 바꾸지 않는다. 버전은 서버 메모리 판정으로 충분하다 |
| 스테이지 진행·정산 | 프로필과 `matchId` 장부. 구버전이 신버전 장부 키를 삭제하는 쓰기를 추가하지 않는다 |
| 서버 간 메시지 | 구서버는 모르는 `K`를 무시한다. 업데이트 이동을 새 메시지 수신에 의존하지 않는다 |

---

## 13. 변경이 필요한 파일 및 함수

이번 문서는 설계만이다. 구현 시 손댈 위치는 아래다.

| 파일 | 함수 | 구분 |
|---|---|---|
| `OperationConfigRules.luau` | `Keys`, `keyOrder`, `State`, `cloneState`, `sameState`, `apply` | 신규 파서. 불리언 Held 규칙 재사용 금지 |
| `OperationConfigService.luau` | `init`의 `onChanged` (515행) | 상태 구독자 한 줄. 두 번째 `GetConfigAsync` 금지 |
| 신규 `ServerUpdateRules.luau` | 순수 함수 | 버전 비교, 모드 해석, hop 중단. 서비스 의존 없음 |
| 신규 `ServerUpdateService.luau` | `init(place)`, 유저 이동 예약 | 판정과 기존 이동 함수 호출만. 파티 트랜잭션을 여기에 쓰지 않음 |
| `places/Lobby/src/server/LobbyInit.server.luau` | 60행 근처 | `init("Lobby")` 한 줄. 기존 서비스 생략 금지 |
| `GameManager.server.luau` | `init` 165행 근처, `confirmAndStart` 272행 | 도착 즉시 버전 검사. 미달이면 `InGameService.init` 전에 중단 |
| `PersonalMatchRestartService.luau` | `requestRestart` 147행 다음 | `Active`만 같은 서버. `Draining`은 새 세션 이동 |
| `AreaTeleportService.luau` | `teleportPlayer` 내부의 세션 생성 339–431행 | 내부 함수로 분리해 재사용. 클라이언트 원격의 조건은 유지 |
| `LobbyTeleportService.luau` | `teleportPlayerToLobby` | 공개 로비 이동 재사용. hop 필드만 추가 |
| `RaidPartyService.luau` | `depart` 962행, `raidEntryBlock` | 구버전 로비의 신규 출발 거부 |
| `RaidContinuationService.luau` | `retryBlocked`, `send` 327행 | 재도전 차단에 업데이트 상태 포함. 저장 없는 로비 이동 예외는 업데이트에서 제외 |
| `OperationConfigController.luau` | 유지 | Kick형 점검 GUI는 그대로 둔다 |
| 신규 클라이언트 안내 | 작은 컨트롤러 | 서버 상태만 표시 |

`PlayerDataService`, `PlayerDataSaveGate`, `GamePlaceSessionStore`, `RaidPartyStore`의 저장·트랜잭션 본체는 바꾸지 않는다.

---

## 14. 신규 공통 서비스가 필요한지

세 가지를 비교했다.

| 안 | 평가 |
|---|---|
| `OperationConfigService`에 Teleport까지 넣기 | 파싱과 방송에 이미 책임이 있다. 개인전·레이드 이동까지 넣으면 점검 모듈이 매치 수명까지 갖게 된다. 키 해석만 여기에 둔다 |
| `AreaTeleportService`만 확장 | 개인 세션 생성은 여기가 맞다. 다만 로비에 서 있는 유저, 전투 종료 버튼, 레이드 출발 금지는 “이동 요청”이 오기 전에 결정해야 한다. Config 갱신 구독이 없다 |
| `ServerUpdateRules` + 얇은 `ServerUpdateService` | 규칙을 테스트로 고정하고, 서비스는 기존 이동 함수를 호출한다. 레이드 MemoryStore 갱신은 계속 `RaidPartyService`와 `RaidContinuationService`가 한다 |

권장안은 세 번째다. 서비스가 파티를 직접 `mutate`하지 않는 것이 조건이다.

서버 상태는 `Active`와 `Draining`만 둔다. Immediate는 `Draining`의 타이밍(전투 종료를 기다릴지, 승리 없이 정리할지)이지 별도 상태가 아니다. `Migrating`과 `Held`는 유저 맵이다.

---

## 15. API 호출량 및 서버 비용

평상시에는 호출이 늘지 않아야 한다. 그렇게 설계할 수 있다.

| 원칙 | 현재 구조와의 관계 |
|---|---|
| Config 스냅샷 재사용 | `GetConfigAsync`는 서버당 기존 1회. 키 4개의 `GetValue`만 같은 refresh에 추가 |
| 이벤트 기반 | `UpdateAvailable`만. 주기 폴링 추가 금지 |
| DataStore 폴링 금지 | 버전은 `game.PlaceVersion` |
| 서버에서만 판정 | 클라이언트 Config 호출 0 |
| 중복 처리 방지 | 모드·최소 버전·PlaceVersion이 같으면 return |
| MemoryStore | 새 개인 서버를 만들 때만 기존 `putSession` + `setServerSession`. 전투 중·Normal·최신 서버는 0 |
| Teleport 재시도 | 업데이트는 최대 2 hop, Flooded는 기존 15초 |
| 몰림 | 서버 안에서는 유저 사이 0.5–2초 간격. 서버마다 Config 도착이 이미 어긋난다 |

비용이 생기는 순간은 Drain/Immediate로 많은 구버전 서버가 동시에 유저를 옮길 때다.

- 로비: 유저당 저장 1회(이동 전과 동일한 DataStore)와 공개 Teleport 1회. 수천 서버가 같은 분에 보내면 `Flooded`가 난다. 간격과 15초 대기가 없으면 실패 재시도가 한 번 더 붙는다
- 개인전: 전투가 끝난 유저만 새 예약 서버와 MemoryStore 2회. 전투 길이가 달라 로비만큼 한 점에 모이지는 않는다. Immediate로 전원 즉시 로비 이동을 걸면 로비와 같은 Flooded가 된다
- 레이드: 신규 출발을 막으면 출발 비용은 줄어든다. 진행 중 레이드의 종료 이동은 지금 이어하기와 같은 횟수다

최신 서버와 Normal 서버에는 이 비용이 없다. 개인전 같은 서버 재사용은 `Active`에서 유지한다. 이번 설계가 그 최적화를 상시로 끄지 않는다.

---

## 16. Studio / DEV / Live 검증 시나리오

Studio Place 간 Teleport는 실패할 수 있다 (`PlaceTeleportUtil` 27–31행). 규칙 테스트는 Studio, 실제 이동은 DEV 게시, 재시작·전파 지연은 Live 직전 DEV 서버 목록으로 본다.

| 번호 | 상황 | 기대 | 어디서 |
|---|---|---|---|
| 1 | 로비 구버전 + Normal | 기존 이용, Teleport 0 | 규칙 테스트 + DEV |
| 2 | 로비 구버전 + Drain | 저장 확인 후 신버전 로비. 상점·출발 거부. 영수증은 처리 | DEV 두 버전 |
| 3 | 로비 구버전 + Immediate | 플레이를 열지 않고 저장 후 이동. Kick 없음 | DEV |
| 4 | 로비 최신 + Drain | 이동 없음, 개인전 재사용 유지 | DEV |
| 5 | 게임 구버전 + Normal | Retry/Next가 같은 JobId | DEV |
| 6 | 게임 구버전 + Drain, 전투 중 | 그 전투는 종료까지 | DEV |
| 7 | Drain, 재도전 | 새 GUID, 같은 스테이지·덱. 구 JobId 아님 | DEV |
| 8 | Drain, 다음 스테이지 | 새 GUID, 다음 스테이지 | DEV |
| 9 | 게임 최신 + Drain | 같은 서버 재시작 | DEV |
| 10 | 게임 Immediate, 전투 중 | 승리 전: 보상 없이 저장 후 로비. 종료 후: 기존 보상 저장 후 이동. 이중 정산 없음 | DEV |
| 11 | 레이드 중 Drain | 그 매치 정산·`Saved` 후 이어하기는 새 예약 서버. 파티 트랜잭션 유지 | DEV 4인 |
| 12 | 출발 직전 Immediate | `setMatch` 전에 거부. 티켓 없음 | DEV |
| 13 | Teleport 실패 | 3초·8초, 최대 2 hop, 세션 폐기, 결과 화면 유지 | 규칙 테스트 + DEV에서 Flooded는 로그 확인 |
| 14 | 저장 Pending | Teleport 호출 0 | 규칙 테스트. 기존 save gate 테스트에 케이스 추가 |
| 15 | 최소 버전이 게시보다 높음 | 도착 버전 미상승 시 `Held`. 서버가 계속 늘지 않음 | DEV에서 일부러 큰 값 |
| 16 | 지연 재시작 이벤트 | 개인전은 공유 대체 서버에 맡기지 않음. 점검 소스와 업데이트 소스 문구 분리 | DEV 서버 관리. Studio에서는 이벤트 인자만 가짜로 |
| 17 | 이동 중 퇴장 | 구서버 `Close`와 새 서버 오픈이 기존 이동과 같음. 이중 저장으로 보상이 늘지 않음 | DEV |
| 18 | 로비 구버전 + 게임 신버전 | 프로필 shadow 유지. 세션 필수 필드로 입장. 파티 스키마 변경 없음 | DEV. 코덱 테스트는 Studio |

추가 규칙 테스트 (Studio, `scripts/tests`):

- 모드 문자열, 소수·음수 최소 버전, 키 누락
- `PlaceVersion >= min`이면 모드가 Immediate여도 이동 안 함
- hop 2, 도착 버전 정체, Config 미준비
- 개인 `Active`는 `reuse`, `Draining`은 `new-server`
- 레이드 `depart`는 `Draining` 로비에서 거부, 진행 중 재접속은 허용

Live는 시나리오를 새로 짜지 않는다. 4절의 절차대로 최소 버전을 게시 버전과 같게만 올리고, 서버 목록과 로그로 구버전 서버 수가 줄어드는지만 본다. Live에서 최소 버전을 일부러 높이는 시험은 하지 않는다.

---

## 17. 배포 및 운영 절차

### 17.1 최초 도입

1. 업데이트 분기가 들어 있고 해석 실패 시 이동하지 않는 빌드를 만든다. UserData 스키마는 바꾸지 않는다.
2. Lobby와 Game을 게시한다. 네 키를 아직 올리지 않거나, 올린다면 0과 `Normal`만 넣는다.
3. Creator Hub에서 두 Place의 **구버전 서버만** 지연 재시작한다. 지연은 10분 이상을 권한다 (나이트 420초 + 정산·저장).
4. 서버 목록에 이전 버전이 0인지 확인한다. 코드가 없는 서버가 하나라도 있으면 5번으로 가지 않는다.
5. 키 네 개를 만들고 DEV에서만 최소 버전과 Drain을 올려 16절의 2·4·7·12·15를 본다.
6. Live 키는 0 / `Normal`로 둔다. 다음 일반 업데이트부터 최소 버전을 올린다.

### 17.2 일반 업데이트

1. 데이터 형식이 바뀌는 패치면, 구버전이 그 필드를 지우지 않는지 16절 18번을 먼저 본다. 코덱 shadow가 없는 빌드가 남아 있으면 그 빌드를 먼저 재시작으로 제거한다.
2. Game과 Lobby 중 데이터가 맞아야 하는 쪽을 먼저 게시한다. 서로 다른 버전 번호가 동시에 떠 있는 것은 정상이다.
3. 새 서버 로그의 `PlaceVersion`을 확인한다.
4. 그 Place의 최소 버전만 확인된 숫자로 올린다.
5. Drain으로 바꾼다. 개인전은 판이 끝날 때, 로비는 저장 후, 레이드는 매치가 끝날 때 이동한다.
6. 서버 목록에서 구버전이 줄고, 로그에 `Held`와 `Pending`이 쌓이지 않는지 본다.
7. 남은 구버전만 플랫폼 재시작으로 정리한다.
8. 구버전이 0이 된 뒤에도 최소 버전은 유지한다. 모드를 Normal로 돌리면 아직 남은 구버전이 다시 신규 전투를 받는다. 구버전이 없을 때만 Normal이 “추가 제한 없음”과 같다.

### 17.3 긴급 업데이트

1. 수정 빌드를 게시하고 새 서버 버전을 확인한다.
2. 해당 Place 최소 버전을 그 숫자로 올리고 모드를 Immediate로 한다.
3. 로비는 신규 플레이를 막고 저장 후 이동한다. 게임은 새 전투를 막고, 승리 전 전투는 보상 없이 정리한다. 레이드 신규 출발을 막는다.
4. 진행 중 레이드는 8.3이다. 파티를 개인전 이동으로 해체하지 않는다.
5. 코드가 없는 서버와, `Held`로 남은 서버는 구버전만 지연 재시작으로 마무리한다. 지연 안에 저장이 끝나도록 10분 이상을 둔다.
6. `Flooded`와 `Held` 로그가 늘면 최소 버전을 유지한 채 모드만 Normal로 내려 추가 이동을 멈추고, 플랫폼 재시작에 맡긴다. 최소 버전을 먼저 0으로 내리면 구버전이 다시 전투를 연다.

### 17.4 롤백

1. 최소 버전을 낮추고 모드를 Normal로 두면 **새로 뜨는 구버전 프로세스의 신규 전투 금지**만 풀린다.
2. 이미 실행 중인 나쁜 신버전 서버는 그 코드로 계속 돈다. 설정을 내려도 바이너리가 교체되지 않는다.
3. 나쁜 버전을 없애려면 이전 빌드를 다시 게시하고, 나쁜 PlaceVersion 서버를 서버 관리에서 재시작해야 한다. 재게시된 버전이 “최신”이 된다. 최소 버전은 그 새 게시의 `PlaceVersion`에 맞춘다.
4. 나쁜 빌드가 이미 쓴 프로필 필드는 shadow가 보존한다. 롤백 빌드가 shadow 없이 전체 저장을 하면 그 필드를 잃는다. 롤백 빌드도 현재 코덱을 포함한 빌드여야 한다.
5. 진행 중 예약 서버는 재시작 전까지 나쁜 코드를 유지한다. 개인전 재사용이 그 서버에 유저를 붙잡는다. 롤백 시에는 그 Place를 Drain 또는 재시작으로 비운 다음 Normal로 돌아온다.

---

## 18. 단계별 구현 계획

1. **규칙 모듈과 테스트.** `ServerUpdateRules`와 Config 파서. 서비스·Teleport 없음. 16절 규칙 테스트를 먼저 통과시킨다.
2. **Config 키 연결.** 기존 스냅샷에 네 키를 읽고 구독자에게 상태만 알린다. 동작은 로그만. DEV에서 키를 바꿔 로그가 오는지 본다.
3. **개인전 분기.** `Active`는 현재 `requestRestart`. `Draining`은 저장 확인 후 새 GUID. 실패 시 결과 화면 유지.
4. **로비 입구와 기존 유저.** 서비스 초기화는 유지. 신규 유저 차단, 기존 유저 저장 후 공개 로비 이동, hop 중단, 안내 GUI.
5. **레이드 출발 거부.** `depart` 앞. 이어하기 재도전은 기존 차단에 상태만 포함한다. 파티 저장 구조는 그대로 둔다.
6. **Immediate와 재시작 이벤트.** 승리 전 전투의 무보상 정리, `ServerRestartScheduled`에서 개인 예약 서버를 플랫폼 묶음 이동에 맡기지 않기.
7. **최초 도입 절차를 DEV에서 한 번 리허설.** 일부러 분기가 없는 빌드를 남기지 말고, “키를 올려도 옛 프로세스는 로그가 없다”를 서버 목록으로 확인한 뒤 구버전 재시작을 연습한다.

2단계 로그가 되기 전에 5–6을 켜지 않는다. 3과 4는 서로 버전이 달라도 프로필이 호환되는 상태에서만 Live에 올린다.

---

## 19. 우선순위

| 순위 | 항목 | 이유 |
|---|---|---|
| P0 | 해석 실패·Config 미준비 때 이동 금지 | 없으면 장애가 전 서버 재접속이 된다 |
| P0 | hop 상한과 “도착 버전이 오르지 않으면 정지” | 최소 버전 오타가 예약 서버를 무한히 만든다 |
| P0 | 모든 업데이트 Teleport 전에 `Saved` | `Pending` 이동은 보상 유실이다 |
| P0 | 최초 도입은 코드 게시 + 구버전 재시작 후 키 활성화 | 구버전은 Config를 이해 못 한다 |
| P0 | 개인 Drain은 새 GUID, 최신은 같은 서버 | 구 ID 재사용은 구버전에 남고, 최신까지 재사용을 끄면 비용 최적화가 사라진다 |
| P0 | 레이드 신규 출발만 막고 파티 트랜잭션은 유지 | 개인전 복사는 파티를 가른다 |
| P1 | 로비 신규 입장의 플레이 차단과 영수증·정산 유지 | 초기화 생략은 결제·보상 누락이다 |
| P1 | 개인전 재도전·다음 스테이지 분기 | 시나리오 7·8의 본체 |
| P1 | 레이드 Immediate의 무보상 중단과 전원 동시 로비 이동 | 이중 오브·분열 이동 |
| P1 | `ServerRestartScheduled`와 개인 예약 서버 분리 | 플랫폼 묶음 이동은 입장 거부와 Kick으로 이어진다 |
| P2 | 안내 GUI, 서버 안 이동 간격, 운영 로그 필드 | Flooded와 운영 확인 |
| P2 | 업데이트 경로에서 로비 복귀 “저장 없이 전송” 예외 제외 | 기존 레이드 예외가 새 경로로 새면 안 된다 |
| P3 | 서버 수·`Held` 수 집계 대시보드 | 로그로 초기 운영은 가능하다 |

---

## 20. 최종 권장 아키텍처

코드를 가진 서버만 Config에 반응한다. 그 전 서버는 Creator Hub 구버전 재시작으로 치운다. 그 이후부터 네 키는 지금 Config 스냅샷의 추가 필드다.

판정은 서버 로컬이다. `PlaceVersion >= 그 Place의 최소 버전`이면 아무 것도 옮기지 않는다. 미만이고 설정을 확실히 읽었을 때만 `Draining`이 된다. 확신이 없으면 옮기지 않는다.

`Active`인 개인전은 지금처럼 같은 Game 서버를 재사용한다. `Draining`인 개인전은 전투와 정산을 끝내고, `Saved`를 확인한 뒤 새 GUID 예약 서버로 Retry/Next만 보낸다. 덱과 오오라는 프로필이 옮긴다.

로비는 공개 Teleport라 최신을 보장하지 못하므로, 도착 서버가 자기 버전을 다시 본다. 버전이 오르지 않거나 두 번을 넘기면 멈춘다.

레이드는 파티 저장소를 그대로 둔다. 구버전 로비의 새 `depart`만 막고, 진행 중 매치의 명단 재접속은 구 예약 서버에 둔다. 재도전은 이미 새 예약 서버를 만들므로 그 경로를 저장 확인 뒤에 쓴다. Immediate의 미종료 레이드는 승리 처리하지 않고, 기존 동시 로비 이동으로만 나간다.

플랫폼 재시작은 게임 모드의 대체재가 아니다. 코드가 없는 서버와 이동에 실패한 서버의 종료 장치다. 개인 예약 서버 유저를 플랫폼 묶음 이동에 맡기지 않는다.

이 범위에는 새 DataStore, 새 Config 폴링, 클라이언트 Config 조회, 전투 중 유닛 상태의 서버 이전, 파티 스키마 변경이 없다.
