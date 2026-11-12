# Ghost Rush – Normal / Drain 서버 업데이트 구현

Immediate 모드와 전투 강제 승리·패배·중단은 구현하지 않았다. 최신 버전 서버는 기존과 같이 플레이하고, 구버전 서버는 Drain 일 때만 저장이 확인된 뒤 최신 서버로 옮긴다.

이 환경에서는 Studio 규칙 테스트만 실행했다. 게시된 DEV Place 의 실제 Teleport 는 실행하지 않았다.

---

## 1. 신규 파일 및 수정 파일

### 신규

| 파일 | 역할 |
|---|---|
| `src/ReplicatedStorage/Shared/ServerUpdateRules.luau` | Active / Draining, 도착 후 재이동, 재시도 간격. Roblox API 없음 |
| `src/ServerScriptService/Services/ServerUpdateService.luau` | 버전 판정, 유저 이동 상태, 저장 확인, Teleport, 로그 |
| `src/ReplicatedStorage/Controllers/ServerUpdateController.luau` | 안내 GUI. Kick 없음 |
| `scripts/tests/server-update-rules-test.luau` | 규칙 단위 테스트 |
| `scripts/tests/run-server-update-tests.ps1` | 규칙 테스트와 운영 설정 테스트를 이어서 실행 |

### 수정

| 파일 | 변경 |
|---|---|
| `src/ReplicatedStorage/Shared/OperationConfigRules.luau` | 네 가지 키, 파서, 마지막 정상값 유지 |
| `src/ServerScriptService/Services/OperationConfigService.luau` | 기존 스냅샷 재사용, `bindApplied`, Lobby 활동 차단 |
| `scripts/tests/operation-config-rules-test.luau` | 누락·Drain·잘못된 값·장애 유지 검증 |
| `src/ServerScriptService/Services/AreaTeleportService.luau` | Draining 개인전 출발 거부, `reservePersonalMove` |
| `src/ServerScriptService/Services/PersonalMatchRestartService.luau` | Drain 이면 같은 서버 재사용을 타지 않음 |
| `src/ServerScriptService/Managers/GameManager.server.luau` | Game 초기화, 개인전 도착 재이동, 구버전 신규 레이드 시작 거부 |
| `places/Lobby/src/server/LobbyInit.server.luau` | Lobby 초기화. 기존 로드·영수증·정산·파티 순서 유지 |
| `src/ServerScriptService/Services/LobbyTeleportService.luau` | 업데이트 Teleport 의 InitFailed 를 일반 재시도와 분리 |
| `src/ServerScriptService/Services/RaidPartyService.luau` | 매치 기록 전 신규 출발·모집·가입 차단 |
| `src/ServerScriptService/Services/RaidSettlementService.luau` | 정산 진행 여부만 조회. 정산 로직은 그대로 |
| `src/ReplicatedStorage/Controllers/OperationConfigController.luau` | 거부 사유 `ServerUpdate` 문구 |
| `places/Lobby/src/client/LobbyInit.client.luau` | 안내 GUI 연결 |
| `src/StarterPlayer/StarterPlayerScripts/Client/ClientBootstrap.client.luau` | Game 안내 GUI 연결 |
| `src/ReplicatedStorage/Shared/LocalizationKeys.luau` | `UI.ServerUpdate` |
| `src/localization/KDefenceSimulator.csv` | 번역 원본 |
| `src/localization/KDefenceSimulator.rojo.csv` | BOM 없는 동기 사본 |

UserData 스키마, 코덱, DocumentService 잠금, SaveGate, 영수증, 파티 저장 형식, 세션 필수 필드는 바꾸지 않았다. 새 DataStore 와 Config 폴링은 없다.

---

## 2. ConfigService 키

기존 `OperationConfigService` 가 서버당 한 번 받은 스냅샷과 `UpdateAvailable` → Refresh 를 그대로 쓴다. `GetConfigAsync` 를 추가로 돌리지 않는다.

Creator Hub 키는 다음 네 개다.

| Key | 쓰는 Place | 기본 |
|---|---|---|
| `LobbyMinPlaceVersion` | Lobby | 0 |
| `LobbyUpdateMode` | Lobby | Normal |
| `GameMinPlaceVersion` | Game | 0 |
| `GameUpdateMode` | Game | Normal |

Lobby 서버는 Lobby 쌍만, Game 서버는 Game 쌍만 본다. 두 Place 의 PlaceVersion 을 서로 비교하지 않는다.

`MinPlaceVersion` 은 0 이상의 정수만 받는다. 키가 없으면 0 이다. 음수, 소수, 문자열, 비정상 숫자는 거절한다.

`UpdateMode` 는 `Normal` 과 `Drain` 만 받는다. 키가 없으면 `Normal` 이다. `Immediate` 를 포함한 다른 문자열은 적용하지 않고 오류 목록에 남긴다. 잘못된 값 때문에 Teleport 하지 않는다.

한 번도 정상 스냅샷을 읽지 못했으면 `Valid = false` 라서 이동하지 않는다. 이전에 정상값이 있으면 잘못된 값이나 일시적인 읽기 실패 동안 그 값을 유지한다. 읽기 실패는 이전 상태 전체를 복제하고 관리자 목록만 비운다.

---

## 3. Normal / Drain 판정

`ServerUpdateRules.serverState` 결과만 사용한다.

다음은 항상 **Active** 다.

- Studio
- `PlaceVersion == 0`
- Config 가 아직 준비되지 않음
- 업데이트 설정이 유효하지 않음
- `MinPlaceVersion <= 0` 이거나 정수가 아님
- 현재 `PlaceVersion >= MinPlaceVersion`
- 모드가 `Drain` 이 아님 (`Normal`, 그리고 파서가 버린 `Immediate`)

현재 버전이 최소 버전보다 낮고, 설정이 유효하며, 모드가 `Drain` 일 때만 **Draining** 이다.

Active 는 기존 개인전 서버 재사용과 신규 로비 활동을 허용한다. Draining 은 새 플레이를 막고, 이미 시작한 전투와 정산이 끝난 뒤 저장을 확인하고 옮긴다.

설정이 다시 Active 가 되면 아직 끝나지 않은 이동을 취소하고 안내를 닫는다. 같은 모드·최소 버전·유효성·상태면 로그와 이동을 다시 돌리지 않는다.

---

## 4. ServerUpdateService

`LobbyInit` 은 기존 PlayerData, 영수증, 레이드 정산, 파티 초기화 뒤에 `init("Lobby")` 를 호출한다. `GameManager` 는 개인전 재시작 서비스 뒤에 `init("Game")` 을 호출한다.

서비스가 하는 일은 다음뿐이다.

1. 이 서버의 Place 종류와 `game.PlaceVersion` 을 읽는다.
2. Config 적용 이벤트로 Active / Draining 을 갱신한다.
3. 유저 상태를 Idle, Migrating, Held 로 둔다.
4. 기존 Teleport 유틸을 호출한다.
5. 상태 변화, 이동 시작, 저장 결과, Teleport 성공·실패, Held 만 로그한다.

유저당 이동은 하나다. Migrating 은 45초 동안 두 번째 요청을 거절한다. Held 는 정책이 Active 로 돌아오거나 유저가 나갈 때까지 자동 이동을 하지 않는다.

로그 형식은 기존 운영 로그와 같다.

`[ServerUpdate] place= version= min= mode= state= t= actor= action= result=`

UserData 는 남기지 않는다. 프레임마다 반복하지 않는다.

클라이언트에는 `ServerUpdateRemotes.State` 로 `Prepare`, `Saving`, `Teleporting`, `Failed`, `Held` 또는 숨김만 보낸다. 버전 판단은 서버만 한다.

---

## 5. Lobby 버전 전환

Lobby 가 Draining 이 되면 접속 중인 유저를 0.4초 간격으로 큐에 넣는다. 한 프레임에 Teleport 를 몰지 않기 위해서다. 새로 들어온 유저도 같은 큐를 탄다. Config 첫 로딩 전에는 `isDraining()` 이 false 라서 옮기지 않는다.

순서는 다음과 같다.

1. 안내를 띄운다.
2. 새 소비와 새 출발을 막는다. 구매, 가차, 레벨업, 오오라, 소탕은 `spendBlock` 이 `ServerUpdate` 를 반환한다. 영수증 `ProcessReceipt` 는 이 경로를 타지 않는다.
3. PlayerData 로드와 진행 중인 레이드 정산이 끝날 때까지 최대 90초 기다린다.
4. 이미 레이드 출발 중인 유저는 로비 이동을 취소한다. 레이드 Teleport 가 우선이다.
5. `saveNowAwaitStatus` 가 `Saved` 인지 확인한다.
6. 같은 Lobby Place 로 공개 Teleport 한다. 도착 서버가 최신이라고 가정하지 않는다.
7. 도착 서버가 여전히 Draining 이면 홉과 출발 버전을 보고 한 번 더 옮기거나 Held 로 멈춘다.

파티는 해산하지 않는다. 이동으로 `PlayerRemoving` 이 나면 기존처럼 접속 끊김으로 표시되고, 새 Lobby 의 기존 복원이 파티를 다시 붙인다. 이동 중 파티를 새로 만들지 못하도록 아래 요청을 Draining 에서 거절한다.

- 파티 생성, 가입, 초대, 프로필 초대, 출발 코드
- 목적지 변경
- 초대 수락
- 레이드 출발 (`setMatch` / `setServerMatch` 이전)

떠나기, 준비, 상태 조회, 초대 거절은 막지 않는다.

저장이 `Saved` 가 아니면 Teleport 하지 않는다. Lobby 는 8초 뒤 최대 두 번 더 저장을 확인하고, 세 번째도 실패하면 Held 다. 개인전 버튼은 아래 6절처럼 Idle 로 돌아가 다시 누를 수 있다.

---

## 6. 개인전 Retry / Next

Active Game 은 기존 경로다. Retry 와 Next 는 `clearPreviousMatch` 후 같은 서버에서 `InGameService.init` 을 다시 호출한다. PlayerData 를 다시 열지 않고, 예약 서버를 새로 만들지 않는다.

Draining Game 은 진행 중인 전투를 끝까지 둔다. 결과 화면의 Retry / Next 만 새 서버로 보낸다.

1. 매치가 종료된 개인전인지 확인한다.
2. 기존 보상은 매치 종료 때 이미 지급된 상태를 유지한다. 이동 재시도에서 다시 지급하지 않는다.
3. `saveNowAwaitStatus` 가 `Saved` 일 때만 진행한다.
4. `GamePlaceSessionRules.createPersonal` 로 새 GUID 세션과 새 `ReservedServerId` 를 만든다.
5. `putSession`, `setServerSession` 후 기존 TeleportOptions 로 Game Place 에 보낸다.
6. 도착 서버는 기존 입장 검증으로 세션을 소비하고 전투를 시작한다.

Retry 는 현재 스테이지다. Next 는 `AreaProgress.getNextSameModeAreaStage` 결과다. 난이도, 게임 모드, 덱은 UserData 에 있으므로 페이로드로 다시 보내지 않는다.

Draining 도착 서버의 `confirmAndStart` 는 전투를 시작하지 않고 같은 개인전 이동을 다시 시도한다. 이미 시작한 매치는 이 함수에 다시 들어오지 않는다.

Teleport 가 실패하면 결과 화면과 세션을 유지한다. 사용하지 않은 세션은 `retireUnusedSession` 으로 닫는다. 버튼을 다시 누를 수 있게 Idle 로 되돌리고, 다음 시도는 새 GUID 를 쓴다. 네트워크 재시도만 같은 GUID 를 유지한다. 구버전 `PrivateServerId` 는 재사용하지 않는다.

클라이언트가 새 서버를 직접 요청하는 리모트는 추가하지 않았다. `reservePersonalMove` 는 서버 업데이트 경로만 호출한다. Draining 서버의 일반 개인전 출발 리모트는 거절한다.

---

## 7. 레이드 및 파티

구버전 Lobby 의 신규 출발은 `RaidPartyStore.setMatch` 앞에서 `ServerUpdate` 로 거절한다. 기록을 만든 뒤 막으면 다른 Lobby 가 이미 출발할 수 있기 때문이다.

이미 시작한 레이드는 그대로 둔다. Drain 으로 바뀌어도 승리·패배, 보상, 오브, `matchId` 중복 방지를 취소하지 않는다. 구버전 예약 서버의 명단 재접속도 기존 입장 규칙을 유지한다. 티켓을 일괄 삭제하지 않는다.

이어하기는 기존 `RaidContinuationService` 가 새 GUID 와 새 예약 서버를 만든다. Draining 이라고 이 재시도를 막지 않는다. 다만 도착한 Game 서버가 이미 Draining 이고 전투를 아직 시작하지 않았으면 `InGameService.init` 을 호출하지 않고 로비로 돌려보낸다. 늦게 도착하는 파티원도 도착 대기 시간 동안 같이 돌려보낸다. 전투가 이미 시작된 서버는 이 분기를 다시 타지 않는다.

Game 만 Draining 이고 Lobby 는 Active 인 경우, 끝난 레이드의 이어하기는 새 Game 서버로 가고 로비 복귀는 기존 파티 이동을 쓴다. 로비 복귀의 “저장이 미확정이어도 한도를 넘기면 보낸다” 예외는 레이드 복귀에만 남겨 두었고, 버전 이동에는 적용하지 않았다.

버전 이동은 `Saved` 가 아니면 실행하지 않는다. 파티 단위 이어하기·로비 복귀의 기존 저장 확인은 유지한다.

---

## 8. PlayerData 저장

버전 이동은 `saveNowAwaitStatus` 가 `Saved` 일 때만 Teleport 한다. `Pending` 은 한 번 더 기다리고, `Failed` 와 그 뒤의 실패는 Teleport 하지 않는다.

Teleport 실패는 `PlayerRemoving` 이 아니므로 세션을 닫지 않는다. 자동 저장 150초, 세션 잠금, BindToClose 저장은 그대로다.

Lobby 저장 실패는 8초 간격으로 다시 확인하고 세 번째에 Held 다. 개인전은 버튼을 다시 누를 수 있게 Idle 과 실패 안내로 되돌린다. 같은 매치 보상을 다시 지급하지 않는다.

---

## 9. Teleport 실패와 Redirect Loop

TeleportData 의 `UpdateHops`, `UpdateSourceVersion` 은 힌트다. 입장 허가와 보안 판단에 쓰지 않는다. 형식이 잘못되면 0 으로 본다.

- 버전 전환은 최대 2홉이다. 그 이상이면 Held (`HopLimit`).
- 도착 `PlaceVersion` 이 출발 버전 이하이면 추가 이동을 멈추고 Held (`VersionStalled`).
- Config 가 준비되지 않았거나 유효하지 않으면 이동하지 않는다.
- 일반 Teleport 재시도(1초 간격)와 업데이트 재시도를 분리했다. 업데이트 InitFailed 는 Lobby 일반 재시도가 다시 잡지 않는다.
- 업데이트 네트워크 실패는 3초, 다음 8초, 그 다음 중단이다. Flooded 는 15초다.
- 저장이 `Saved` 가 아니면 이동하지 않는다.
- Held 는 자동 Teleport 와 Kick 반복을 하지 않는다.

최소 버전을 게시 버전보다 높게 두면 새 서버도 Draining 이 되고, 홉 또는 버전 정체로 Held 에서 멈춘다. 예약 서버 GUID 를 무한히 만들지는 않는다. 개인전은 버튼이나 도착 재이동이 제한 횟수 안에서만 세션을 만든다.

---

## 10. ServerRestartScheduled

Roblox `game.ServerRestartScheduled` 가 이 런타임에 있으면 `DateTime` 재시작 시각과 `CloseReason` 을 로그한다. Place 게시만으로 이 이벤트가 온다고 가정하지 않는다.

`DeveloperUpdate` 와 `RobloxMaintenance` 만 처리한다. 그 외 원인은 로그만 남긴다.

- 개인전 또는 레이드 전투가 진행 중이면 결과를 만들지 않고 Teleport 도 하지 않는다. 로그는 `RestartDuringCombat / NoForcedResult` 다.
- Game 에서 전투가 이미 끝났고 업데이트 이동 중이 아니면, 플랫폼이 서로 다른 예약 서버 유저를 하나의 대체 서버로 모으기 전에 `returnToLobby` 를 시도한다.
- Lobby 는 로그만 남긴다. Drain 이동과 겹치면 Migrating 유저는 다시 보내지 않는다.
- 신호를 읽지 못하면 경고 한 번을 남기고 기존 BindToClose 저장에 맡긴다. 없는 API 를 가정해 호출하지 않는다.

### 한계

전투 중인 개인전 예약 서버는 일부러 옮기지 않는다. 플랫폼이 종료 시점에 그 유저들을 하나의 공개 대체 서버로 넣으면, 기존 입장 검증이 개인전 세션과 맞지 않아 거절할 수 있고, 거절이 반복되면 기존 입장 실패 Kick 까지 갈 수 있다. 이번 구현은 그 강제 재배치를 막지 못한다.

복구는 다음이다.

- BindToClose 와 레이드 정산 대기가 종료 전 저장을 시도한다.
- 거절된 유저는 로비에서 다시 개인전이나 레이드에 입장한다. 이미 지급된 매치 보상은 `matchId` 로 다시 지급되지 않는다.
- 전투를 끝내야 할 서버는 Creator Hub 의 지연 재시작을 전투 길이보다 길게 잡는다. 일반전 300초, 야간·이벤트 420초, 레이드 180초이므로 최초 도입의 지연 재시작은 10분 이상을 권한다.
- 전투 중 재시작이 입장을 거절한 경우는 서버 로그의 `RestartDuringCombat` 과 입장 거절 로그로 확인한다.

---

## 11. 안내 GUI 와 현지화

점검 GUI 는 확인 시 Kick 이 있으므로 재사용하지 않았다. `ServerUpdate` 는 화면을 덮고 상태만 보여 준다. DisplayOrder 는 320 이다.

| 상태 | 문구 |
|---|---|
| Prepare | 새로운 버전으로 업데이트 중입니다. |
| Saving | 게임 데이터를 저장하고 있습니다. |
| Teleporting | 최신 서버로 이동하고 있습니다. |
| Failed | 서버 이동에 실패했습니다. 다시 시도해 주세요. |
| Held | 자동 이동을 완료하지 못했습니다. 게임을 다시 실행해 주세요. |

키는 `UI.ServerUpdate.Title`, `Prepare`, `Saving`, `Teleporting`, `Failed`, `Held` 다. 영어 원문과 ko, ja, id, vi, th, hi, es 를 CSV 두 파일에 넣었다. 패널 너비는 화면의 86%, 최대 480px 이다.

로비의 구매·가차·강화 거절 토스트도 같은 Prepare 문구를 쓴다.

---

## 12. 기존 기능에 대한 영향

- Active 이고 최소 버전이 0 이면 이동, 차단, 추가 저장이 없다.
- 개인전 같은 서버 재사용은 Active 에서만 유지된다.
- 레이드 진행, 정산, 재접속 명단은 유지된다. 구버전 Lobby 의 새 출발만 막는다.
- 영수증과 감사 기록, 매치 보상 멱등, 파티 저장 형식, 세션 필수 필드는 그대로다.
- 운영 점검 모드와 점검 Kick GUI 는 그대로다. Drain 은 점검 플래그를 켜지 않는다.
- Studio 는 항상 Active 라서 플레이 중 자동 Teleport 가 없다.

---

## 13. API 호출량

평상시에는 Config 추가 호출, DataStore 폴링, 클라이언트 Config 접근이 없다.

Drain 이 된 서버에서만 늘어난다.

- 이동하는 유저당 저장 확인 1회와 Teleport 1회. 실패하면 3초·8초 재시도 후 중단.
- Lobby 는 유저 사이 0.4초 간격을 둔다. Flooded 는 15초를 기다린다.
- 개인전 Retry / Next 가 새 서버로 갈 때만 세션 MemoryStore 쓰기 2회가 추가된다. Active 재사용 경로에는 없다.
- 레이드 이어하기의 GUID·MemoryStore 는 기존 횟수와 같다.

Config 반영은 서버마다 지연된다. 모든 서버가 같은 순간에 Drain 으로 바뀌지 않는다.

---

## 14. 자동화 테스트 결과

`scripts/tests/run-server-update-tests.ps1`

- `server-update-rules`: 32 passed, 0 failed
- `operation-config-rules`: 94 passed, 0 failed

규칙 테스트가 고정한 내용:

- 구버전 + Normal → Active
- 구버전 + Drain → Draining
- 최신 + Drain → Active
- 최소 버전 0, Studio, PlaceVersion 0, Config 미준비, 잘못된 모드 → Active
- 홉 2회, 도착 버전이 출발 이하, 저장 전 이동 거절에 해당하는 도착 판정
- 재시도 3초, 8초, 그 다음 중단, Flooded 15초
- 설정 누락은 0 / Normal, 첫 잘못된 값은 이동 불가, 이후 잘못된 값과 읽기 실패는 마지막 Drain 유지

서비스 모듈은 Roblox API 에 붙어 있어 이 실행기에서 Teleport 까지 돌리지 않았다.

---

## 15. DEV Live 에서 아직 필요한 테스트

아래는 게시된 DEV Place 에서 확인해야 한다. 이번 작업에서는 실행하지 않았다.

| 상황 | 기대 |
|---|---|
| Lobby 구버전 + Normal | 정상 플레이, 이동 없음 |
| Lobby 구버전 + Drain | 로드·정산·Saved 후 최신 Lobby. 파티 유지 |
| Lobby 최신 + Drain | 이동 없음 |
| 신규 유저가 구버전 Lobby 에 입장 | 영수증·정산 유지 후 이동 |
| Game 구버전 + Normal | Retry / Next 가 같은 서버 |
| Game 구버전 + Drain | 현재 전투는 종료까지 진행 |
| Drain + Retry | 같은 스테이지의 새 예약 서버 |
| Drain + Next | 다음 스테이지의 새 예약 서버 |
| Game 최신 + Drain | 같은 서버 재사용 |
| Teleport 실패 | 결과 화면 유지, 새 GUID 로 재시도, 보상 중복 없음 |
| 같은 유저 연타 | 이동 하나 |
| 도착 서버도 구버전 | 최대 2홉 후 Held. 무한 이동 없음 |
| 최소 버전을 잘못 올린 뒤 Normal / 올바른 값으로 복구 | 이동 중단, 이후 정상 |
| Config 를 읽지 못함 | 새 Teleport 없음. 마지막 정상값 유지 |
| 2~4인 레이드 도중 Drain | 전투·정산 유지. 새 출발은 구버전 Lobby 에서 거절 |
| 진행 중 구버전 레이드 재접속 | 기존 명단으로 같은 예약 서버 |
| 레이드 종료 후 이어하기 | 새 Game 서버. 구버전 서버에서 새 전투 시작 없음 |
| 저장 Pending / Failed | Teleport 없음 |
| 플랫폼 지연 재시작 | 전투 중에는 결과 조작 없음. 끝난 개인전은 로비로 먼저 이동 시도 |

DEV 절차는 최소 버전을 방금 게시한 그 Place 의 PlaceVersion 과 같게 두고, 그보다 높게 두지 않는다. Lobby 와 Game 은 따로 올린다.

---

## 16. 최초 배포

지금 살아있는 구버전 프로세스에는 이 서비스가 없다. Config 를 Drain 으로 바꿔도 그 서버는 움직이지 않는다.

1. Lobby 와 Game 에 이 코드를 게시한다. Config 는 0 / Normal 그대로 둔다.
2. Creator Hub 에서 구버전 서버만 지연 재시작한다. 지연은 10분 이상을 권한다.
3. 서버 목록이 새 코드로만 남았는지 확인한다.
4. DEV 에서만 Drain 을 검증한다.
5. Live 는 다음 업데이트까지 Normal 을 유지한다.

UserData 저장 형식은 이 배포에서 바꾸지 않는다. 코드 롤백은 Config 를 Normal 로 되돌리는 것과 별개다. 이미 실행 중인 프로세스는 게시만으로 코드가 바뀌지 않는다.

---

## 17. 일반 업데이트

1. 새 Lobby 또는 Game 을 게시한다.
2. 새 서버 로그의 `version=` 으로 그 Place 의 PlaceVersion 을 확인한다.
3. **그 값보다 높은 MinPlaceVersion 을 넣지 않는다.** 높게 두면 새 서버까지 Draining 이 되고 이동은 Held 에서 멈춘다.
4. 해당 Place 의 MinPlaceVersion 을 확인한 버전으로 두고 UpdateMode 를 Drain 으로 바꾼다. Lobby 와 Game 은 따로 한다.
5. 구버전 로그에서 `Active->Draining`, `Move`, `Teleport`, `Held` 를 본다. 반영은 서버마다 늦을 수 있다.
6. 전투가 남은 서버는 Creator Hub 지연 재시작으로 비운다.
7. 구버전 서버가 없어진 뒤 Normal 로 되돌린다. 최소 버전은 다음 업데이트 전까지 올려 둔 채 Normal 이어도 이동은 없다. 다음 게시 전에 최소 버전을 새 PlaceVersion 으로 다시 맞춘다.

---

## 18. 남은 위험과 한계

- 최초 배포 전에 떠 있는 서버는 Drain 을 이해하지 못한다. 지연 재시작 없이는 비워지지 않는다.
- 공개 Lobby Teleport 와 새 예약 서버가 항상 최신 PlaceVersion 이라는 보장은 없다. 도착 후 최대 2홉으로 확인하고, 버전이 내려가거나 같으면 멈춘다.
- 최소 버전을 게시 버전보다 높게 두면 전 서버가 막힌다. 설정 복구 전까지 Held 다.
- 전투 중 플랫폼 재시작은 유저를 미리 빼지 않는다. 플랫폼이 하나의 대체 서버로 모으면 개인전 입장 검증이 거절할 수 있다. 강제 정산으로 이를 막지 않았다.
- 구버전 Game 에 새 레이드 예약이 만들어지고, 그 서버가 전투 시작 전에 Drain 이면 전투를 시작하지 않고 로비로 보낸다. 이미 시작된 전투와 그 서버로의 재접속은 유지한다. 로비로 돌아가는 경로는 파티 단위 Teleport 가 아니라 개인 로비 복귀다.
- Studio 에서는 자동 Teleport 가 없으므로 실제 이동, Flooded, 예약 서버 입장 검증은 DEV 게시 테스트가 필요하다.
- Config 전파가 느리면 같은 Place 안에서도 어떤 서버는 아직 Active 다. 그 사이 구버전 Lobby 에서 레이드가 출발할 수 있다. 출발 시점의 그 서버 상태를 기준으로 막는다.
