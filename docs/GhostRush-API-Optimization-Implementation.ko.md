# Ghost Rush – API 호출 최적화 구현 결과

진단 문서 `GhostRush-API-Cost-Audit.ko.md`의 P1 세 항목을 반영했습니다. 결제 영수증, 파티 MemoryStore, 레이드 권한, 개인전 서버 재사용, UserData와 운영 작업 저장 형식은 바꾸지 않았습니다. 데이터 마이그레이션은 없습니다.

진단 문서와 코드가 달랐던 점은 아래에 따로 적었습니다. 수정은 진단 시점의 문장보다 현재 구현을 기준으로 했습니다.

---

## 1. 수정한 파일과 함수

### P1-1. 운영 작업 조회

| 파일 | 함수 | 내용 |
|---|---|---|
| `src/ReplicatedStorage/Shared/AdminOperationRules.luau` | `newPersistent`, `load` | 네 번째 인자 `read`가 있으면 조회는 그 함수만 사용합니다. 키가 없으면 메모리의 빈 작업으로 보고 저장소를 만들지 않습니다. `read`가 없으면 기존처럼 `update`로 빈 기록을 만듭니다. 기존 테스트가 이 경로를 씁니다. |
| 같은 파일 | `RECONCILE_SECONDS`, `WAKE_DEBOUNCE_SECONDS` | 300초, 2초 |
| `src/ServerScriptService/Services/AdminOperationStore.luau` | `getQueue` | 조회는 `GetAsync`, 선점·완료·등록·취소는 기존 `UpdateAsync` |
| `src/ServerScriptService/Services/AdminService.luau` | `publishWake`, `handleWake`, `processWake`, `init` | 기존 `AdminOpWake` 구독 하나를 유지합니다. 보정 폴링은 300초를 인원 수로 나눠 한 명씩 조회합니다. |

상태 변경은 `persistent.mutate`와 `begin`이 그대로 `UpdateAsync`를 탑니다. `GetAsync` 결과만으로 작업을 완료 처리하지 않습니다. 지급은 기존 `claim`이 `Pending` 또는 만료된 `Processing`일 때만 성공합니다.

### P1-2. 전투 진단

| 파일 | 함수 | 내용 |
|---|---|---|
| `src/ReplicatedStorage/Shared/IngameConstants.luau` | `resolveCombatDiagnostics` | Studio이거나 `AllowLive == true`일 때만 진단을 켭니다. 모듈을 읽을 때 한 번 정합니다. |
| `src/ReplicatedStorage/Shared/Util/CombatDiagnostics.luau` | `init` 안의 보고 송신 | 실제로 `FireAllClients`한 뒤에만 횟수를 셉니다. `Enabled`가 아니면 `init`이 Remote를 만들지 않고 Heartbeat도 연결하지 않습니다. |
| `scripts/tests/unit-motion-mock.luau` | `RunService:IsStudio` | 기존 진단 테스트가 Studio와 같이 원격 이벤트를 만들 수 있게 true를 반환합니다. |

`UnitMotion`의 10Hz, 정지 2초, 패킷당 20유닛, Compact, UnreliableRemoteEvent, 생략, 보간, 순간이동 상수는 그대로입니다. 진단이 꺼지면 이동 패킷은 버퍼만 보내고 진단 인자를 붙이지 않습니다.

### P1-3. 저장 경합

| 파일 | 함수 | 내용 |
|---|---|---|
| `src/ServerScriptService/Services/PlayerDataSaveGate.luau` | `begin`, `afterWrite`, `armDeferred` | 진행 중 저장과 그 뒤의 변경을 합칩니다. DataStore를 부르지 않습니다. |
| `src/ServerScriptService/Services/PlayerDataService.luau` | `update`, `saveSession`, `saveNow`, `saveNowAwait`, `closeSession`, `onGameClose` | 게이트를 세션에 붙입니다. 자동 저장 150초와 잠금 만료 600초는 `Document.luau`에 그대로 있습니다. |
| `src/ServerScriptService/Services/PlayerDataStoreProxy.luau` | `GetAsync`, `UpdateAsync` | 성공·실패 횟수만 셉니다. 저장 형식은 그대로입니다. |

### 계측

`src/ServerScriptService/Services/ApiUsageMeter.luau`의 `add`가 메모리 카운터를 올리고, 60초마다 그 모듈의 Attribute `Meter_<이름>`에 지난 구간 합계를 남깁니다. 그 구간에 없던 이름은 0으로 덮습니다. DataStore와 Remote는 쓰지 않습니다. 유저 데이터는 넣지 않습니다.

### P2에서 실제로 바꾼 것

`src/ReplicatedStorage/Controllers/DeveloperProductPrice.luau`의 `refresh`, `applyResult`. 이미 받은 가격은 600초 동안 다시 조회하지 않습니다. 실패 상태는 다음 `refresh`에서 다시 조회합니다. 조용한 갱신이 실패하면 기존 가격과 `FetchedAt`을 유지해서, 만료된 뒤에는 다시 시도합니다.

Presence 30초, 로비 명단 1초 비교, 오오라 1초 비교, 자동 저장 본문 쓰기는 코드를 바꾸지 않았습니다. 이유는 9절입니다.

### 테스트

- `scripts/tests/admin-operation-rules-test.luau`
- `scripts/tests/player-data-save-gate-test.luau`
- `scripts/tests/run-player-data-storage-tests.ps1`
- `scripts/tests/combat-diagnostics-test.luau`

---

## 2. 변경 전후 동작

### 운영 작업

이전에는 로비의 20초 루프가 접속자마다 `actionable` → `load` → `UpdateAsync`를 호출했습니다. 키가 없으면 `{Ops, Order, Requests}` 빈 기록을 만들었습니다.

이제는 대기 작업 확인이 `GetAsync`입니다. 키가 없으면 쓰기가 없고, 저장소에 빈 키도 생기지 않습니다. 작업 등록·취소·선점·완료는 기존 `UpdateAsync`와 `AdminOperations_v1` 형식입니다.

`AdminOpWake`는 원래 구독을 그대로 씁니다. 구독을 하나 더 만들지 않습니다. 등록이 성공하면 메시지를 발행하고, 대상이 그 로비 서버에 있으면 바로 처리합니다. 같은 서버로 메시지가 되돌아오면 2초 안에는 다시 처리하지 않고, 그 창에 메시지가 더 있으면 창이 끝난 뒤 한 번만 다시 읽습니다. 지급의 단일 실행은 이 간격이 아니라 기존 `claim`이 보장합니다. 접속 시 `PlayerDataService.onLoaded` 경로의 즉시 확인도 유지됩니다.

보정 폴링은 300초를 현재 인원 수로 나눈 간격으로 한 명씩 `GetAsync`합니다. 서버가 비어 있으면 300초를 한 번 쉽니다. 퇴장하면 그 유저의 Wake 시각을 지웁니다. 서버 종료 시 폴링 플래그를 끄고, 이미 들어온 한 명의 처리가 끝날 때까지 최대 25초만 기다립니다. 대기 중인 `UpdateAsync`를 `task.cancel`로 끊지 않습니다. 다음 유저부터는 조회하지 않습니다.

### 전투 진단

진단 문서에는 `CombatDiagnostics.Enabled = true`라고 되어 있습니다. 이번 작업을 시작한 트리에서는 그 값이 이미 `false`였습니다. Studio에서도 진단이 꺼지는 상태였습니다.

이제는 다음 한 규칙으로 서버와 클라이언트가 같이 결정합니다.

- `RunService:IsStudio()`가 true이면 켭니다.
- 게시된 서버는 `AllowLive`가 true일 때만 켭니다. 기본값은 false입니다.
- `IsStudio`를 읽지 못하면 끈 쪽으로 처리합니다.

꺼져 있으면 `CombatDiagnosticReport`를 만들지 않고, 0.5초 송신과 진단 통계 수집, 이동 패킷의 진단 인자가 실행되지 않습니다. `init`과 진단 함수는 꺼진 상태에서 바로 반환하므로 GUI나 이동 코드가 nil 원격에 붙지 않습니다. 전투 결과, 보상, 레이드 상태, 유닛 이동 주기는 이 플래그와 별개입니다.

### 저장

이전 `saveNow`는 `session.Saving`이면 false를 반환하고 그 요청을 버렸습니다. 자동 저장은 이 플래그를 쓰지 않아서, 자동 저장과 `saveNow`는 원래부터 같이 돌 수 있었습니다. 유실 가능성은 두 `saveNow`가 겹칠 때였습니다.

이제는 한 세션의 즉시 저장이 진행 중이면 나중에 온 요청은 쓰기를 시작하지 않고 false를 반환합니다. false는 디스크 완료가 아닙니다. 진행 중 저장의 `UpdateAsync` 변환은 끝나는 시점의 `Document` 캐시를 읽습니다. 그 사이에 `update`가 캐시를 바꿨으면 같은 저장 주체가 최신 캐시로 이어서 씁니다. 이렇게 이어 쓰는 상한은 3회입니다. 그 안에 끝나지 않으면 한 번 양보한 뒤 지연 저장을 하나 예약합니다. 같은 변경을 요청마다 `UpdateAsync`로 쌓지 않습니다.

쓰기가 실패하면 게이트는 재시도하지 않습니다. `Document:Save` 안의 기존 재시도(최대 5회, 1·2·4·8초)만 유지됩니다. 실패 뒤에는 경고를 남기고, 메모리 캐시와 다음 150초 자동 저장, 퇴장 저장이 그 캐시를 다시 쓸 수 있습니다.

`saveNowAwait`는 진행 중 저장과 지연 저장이 끝날 때까지 기다립니다. 그 사이에 완료 횟수가 늘고 대기 변경이 없으면 true입니다. 직접 쓴 결과가 실패이고 더 이상 진행 중인 저장이 없으면 false입니다. 큐에 넣었다는 이유만으로 true를 반환하지 않습니다. 기본 대기는 8초입니다. 결제, 이동, 감사, 운영 작업 적용은 이 함수를 그대로 사용합니다.

스테이지 클리어는 여전히 메모리에 보상을 반영한 뒤 `task.spawn(saveNow)`입니다. 결과 루프는 DataStore를 기다리지 않습니다. 겹친 저장이 있어도 그 요청은 버려지지 않고 후속 저장에 포함됩니다. `LastStageClearMatchId` 멱등은 그대로입니다. 결과 UI를 저장 완료 신호로 바꾸지는 않았습니다. 저장이 끝나기 전에 UI가 보상을 보여주는 기존 구조는 유지되며, `saveNow`의 false를 성공으로 해석하는 코드는 없습니다.

퇴장과 서버 종료가 겹치면 `CloseStarted`인 세션은 한 번만 닫습니다. 종료 처리가 세션 표를 비운 뒤 닫으므로, 그 뒤의 `PlayerRemoving`이 같은 문서를 다시 닫지 않습니다. 닫기 전에 게이트를 막고, 진행 중 저장이 있으면 최대 20초를 기다립니다. 그다음 `Document:Close`가 최신 캐시를 쓰고 세션 잠금을 해제합니다. 이미 닫힌 문서는 `CloseAllDocuments`가 다시 열지 않습니다.

자동 저장 150초는 변경이 없어도 `Save`를 호출하고, 그 쓰기가 `lockTimestamp`를 갱신합니다. 이 주기는 바꾸지 않았습니다.

---

## 3. API 호출 감소 예상

진단 문서 11절의 세션 모델을 그대로 사용합니다. 동시 접속 10,000명, 로비 체류 약 1/6(약 1,667명), 나머지는 개인전입니다. 금액은 계산하지 않았습니다. `UpdateAsync` 1회는 읽기 예산과 쓰기 예산을 모두 1 사용합니다.

작업이 없는 로비 유저 1명은 이전에는 분당 운영 `UpdateAsync` 3회(20초)였습니다. 이제는 5분에 `GetAsync` 1회, 분당 0.2회이고 쓰기는 0회입니다.

| 규모 | 이전 운영 `UpdateAsync` | 이후 유휴 운영 쓰기 | 이후 보정 `GetAsync` |
|---|---:|---:|---:|
| 로비 1명, 1분 | 3 | 0 | 0.2 |
| 로비 50명 서버, 1분 | 150 | 0 | 10 |
| 동접 1만, 로비 1,667명, 1분 | 2,500 | 0 | 약 333 |
| 동접 1만, 30분 전원 로비 | 30,000/분 | 0 | 약 2,000/분 |

전원 로비 30분의 나머지 쓰기는 자동 저장 약 4,000회/분입니다. 진단 문서의 34%에서 약 4%로 줄어드는 추정과 같습니다. 실제 운영 지급이 있으면 그 건의 `UpdateAsync`와 대상 유저 `saveNowAwait`는 그대로 남습니다.

전투 진단 Remote는 라이브에서 서버당 초당 2회에서 0회입니다. 개인전 서버는 수신자가 1명, 레이드 서버는 최대 4명이므로 송신 횟수는 서버당 2회/초였고 수신은 인원수만큼이었습니다. Studio와 `AllowLive` 서버는 이전과 같이 0.5초 보고가 나갑니다.

저장 경합 수정은 호출을 늘리기보다, 버려지던 저장을 최대 한 번의 후속 `UpdateAsync`로 바꿉니다. 겹치지 않으면 이전과 같은 1회입니다.

가격 조회는 상점을 다시 열 때 600초 안의 성공 가격이면 Marketplace `GetProductInfo`를 생략합니다. 호출량은 상점을 여는 횟수에 비례하며, 이번 측정 모델에는 넣지 않았습니다.

---

## 4. DataStore 읽기와 쓰기

유휴 로비 1명, 30분, 운영 작업 없음:

| | 이전 | 이후 |
|---|---:|---:|
| 운영 작업 읽기 | `UpdateAsync` 약 90회 (읽기 예산 90) | `GetAsync` 약 6회 |
| 운영 작업 쓰기 | 약 90회. 최초에는 빈 키 생성 | 0 |
| PlayerData 자동 저장 | `UpdateAsync` 약 12회 | 약 12회 |

동접 1만, 세션 모델, 분당 추정:

| | 이전 | 이후 |
|---|---:|---:|
| 운영 `UpdateAsync` | 2,500 | 실제 등록·선점·완료만 |
| 운영 `GetAsync` | 0 | 약 333, 여기에 접속 직후 1회와 지급 Wake가 더해짐 |
| PlayerData `UpdateAsync` | 약 7,700 | 약 7,700. 경합 시에만 후속 1회가 추가 |

빈 키를 만들지 않으므로 신규 유저의 `AdminOperations_v1` 용량도 조회만으로는 늘지 않습니다.

---

## 5. RemoteEvent 전송

| 경로 | 이전 | 이후 |
|---|---|---|
| `CombatDiagnosticReport` | 진단 문서 기준 전투 중 0.5초. 작업 시작 트리에서는 `Enabled = false`라 이미 나가지 않았을 수 있음 | 라이브 기본 0. Studio 또는 `AllowLive`에서만 0.5초 |
| UnitMotion 진단 인자 | 진단이 켜져 있으면 패킷과 함께 전달 | 라이브에서는 버퍼만 전달 |
| UnitMotion 본체 | 10Hz, 정지 2초, 최대 20유닛, Compact, Unreliable | 동일 |
| 로비 명단 | 내용이 바뀔 때만 `FireAllClients` | 동일 |

진단 보고는 클라우드 API 과금 항목이 아닙니다. 라이브에서 줄이는 것은 대역폭과 서버 Heartbeat 작업입니다.

---

## 6. 저장 경합을 푸는 방식

세션마다 `PlayerDataSaveGate`를 둡니다.

1. `saveNow` 또는 `saveNowAwait`가 저장을 시작합니다. 게이트의 `Saving`이 이미 true이면 새 `UpdateAsync`를 만들지 않고 `Pending`만 올리고 false를 반환합니다. 계측 이름은 `SaveCoalesced`입니다.
2. 진행 중 `Document:Save`의 변환은 끝나는 시점의 캐시를 저장합니다. 그 사이에 `update`가 돌았으면 `Pending`이 true입니다.
3. 성공 뒤에 `Pending`이면 같은 호출 안에서 최신 캐시를 다시 씁니다. 계측 이름은 `SaveFollowUp`입니다. 이 반복은 3회입니다.
4. 3회를 넘기면 게이트를 풀고 지연 저장을 하나 예약합니다. 그 저장이 다시 최신 캐시를 봅니다.
5. 실패하면 `Pending`을 지우고 반복하지 않습니다.
6. 닫기가 시작되면 새 저장과 지연 저장을 받지 않습니다. `Document:Close` 한 번이 최신 캐시와 잠금 해제를 담당합니다.

`saveNow() == true`는 그 호출이 최신 캐시까지 디스크에 반영하고 끝났다는 뜻입니다. 병합되었거나, 후속이 지연 저장으로 넘어갔거나, 쓰기가 실패하면 false입니다.

`NotificationService`는 false일 때 경고합니다. 병합으로 false가 나와도 진행 중 저장이 최신 캐시를 이어서 쓰므로, 이 경고는 실제 실패보다 넓을 수 있습니다. 경고를 성공으로 바꾸지는 않았습니다.

---

## 7. 실행한 테스트와 결과

로컬 Luau로 다음을 실행했고 모두 통과했습니다.

| 명령 | 결과 |
|---|---|
| `scripts/tests/run-admin-operation-tests.ps1` | 68 passed, 0 failed |
| `scripts/tests/run-player-data-storage-tests.ps1` | 코덱 기존 검사 통과, 저장 게이트 14 passed |
| `scripts/test-combat-diagnostics.ps1` | 56 diagnostic checks 통과 |

이번 추가 검사가 확인한 내용:

- 운영 기록이 없는 유저 조회는 읽기만 하고 쓰기와 키 생성이 없습니다.
- 작업 등록은 여전히 원자적 쓰기를 사용하고, 이후 조회가 그 작업을 선점하지 않은 채로 봅니다.
- 보정 간격 상수는 300초입니다.
- 저장이 진행 중이면 다음 요청은 병합됩니다.
- 진행 중 변경은 한 번 더 쓰고, 3회째 이후에는 지연 저장 하나만 예약합니다.
- 실패는 후속을 만들지 않습니다.
- 닫힌 게이트는 새 저장을 시작하지 않습니다.
- Studio는 진단 켜짐, 게시 서버는 꺼짐, `AllowLive`만 게시 서버에서 켭니다.
- 진단을 끈 뒤 모듈을 다시 읽어도 보고 채널을 만들지 않는 기존 검사가 유지됩니다.

---

## 8. 확인하지 못한 테스트

Studio와 라이브 서버를 띄우지 않았습니다. 아래는 라이브 또는 Studio 수동 절차입니다.

### 운영 작업

1. 로비에 30분 대기한 뒤 `ApiUsageMeter`의 `Meter_AdminUpdateOk`가 0인지, `Meter_AdminPoll`과 `Meter_AdminGetOk`만 약 6회 전후인지 봅니다.
2. 운영툴에서 아이템 또는 유닛을 지급합니다. 대상 로비에서 `Meter_AdminWakeReceived`가 늘고, 수 초 안에 인벤토리가 바뀌는지 확인합니다.
3. 같은 지급을 짧은 간격으로 두 번 합니다. 수량이 한 번씩만 늘어야 합니다. `Meter_AdminWakeDebounced`가 늘 수 있습니다.
4. 지급 직후 유저가 나가고 다시 로비에 들어옵니다. 처리되지 않은 작업은 접속 직후 처리되고, 이미 완료된 작업은 다시 지급되지 않아야 합니다.
5. MessagingService 유실을 가정하면, Wake 없이 최대 약 5분 안에 보정 폴링이 같은 유저를 읽는지 봅니다. 유실을 강제로 만들 수 있는 스위치는 넣지 않았습니다.
6. 지급 `UpdateAsync` 중에 서버를 종료합니다. 재접속 후 작업이 완료이거나, 선점 만료(90초) 뒤 한 번만 다시 처리되어야 합니다.

### 전투

1. Studio 개인전에서 진단 패널과 `CombatDiagnosticReport`가 생기는지 확인합니다.
2. 게시된 개인전과 레이드에서 그 Remote가 없는지, `Meter_CombatDiagnosticReport`가 0인지 확인합니다.
3. 개인전 5회 재도전, 다음 스테이지, 유닛을 많이 소환한 전투, 보상 지급이 이전과 같은지 확인합니다. 재도전은 같은 서버를 재사용해야 합니다.

### 저장

1. 자동 저장 로그가 나온 직후 스테이지를 클리어합니다. 골드가 다음 입장에도 남아 있어야 합니다.
2. 클리어 저장 중에 다른 보상이 메모리에 들어가면, 이후 데이터에 둘 다 있어야 합니다.
3. 저장 중에 로비로 이동하면 이동이 `saveNowAwait` 성공 뒤에만 일어나야 합니다.
4. 저장 중에 퇴장하거나 서버를 종료하면 재접속 데이터가 최신 캐시와 같아야 하고, 다른 서버가 세션 잠금에 막히지 않아야 합니다.
5. DataStore 실패를 일부러 만들 수 있으면, 실패 로그 뒤에 무제한 즉시 재시도가 없고 다음 자동 저장이나 퇴장 저장이 캐시를 다시 쓰는지 확인합니다.
6. 영수증 처리와 자동 저장이 겹쳐도 영수증이 한 번만 지급되고 감사 기록이 남아야 합니다.

가격 캐시의 600초 만료와 Presence는 자동 테스트가 없습니다. Presence는 코드를 바꾸지 않았습니다.

---

## 9. 남은 위험과 P2 검토

### 남은 위험

- 스테이지 보상은 메모리 반영 뒤 비동기로 저장됩니다. 결과 화면은 저장 완료를 기다리지 않습니다. 정상 퇴장과 `BindToClose`는 최신 캐시를 씁니다. 그 저장이 끝나기 전에 프로세스가 `BindToClose` 없이 죽으면 그 판의 보상은 이전과 같이 잃을 수 있습니다. 결과 루프를 `saveNowAwait`로 바꾸면 이 구간은 줄어들지만 결과 UI가 DataStore 지연을 기다립니다. 이번 작업에서는 그 대기를 넣지 않았습니다.
- 지연 저장은 서버 양보 한 번 뒤에 실행됩니다. 그 전에 프로세스가 죽으면 같은 유실 창이 있습니다.
- Wake가 빠지고 보정 폴링도 그 유저를 보기 전이면 운영 지급은 최대 약 5분 늦습니다. 중복 지급은 `claim`이 막습니다.
- 같은 서버의 Wake 반향은 2초 뒤 조회를 한 번 더 할 수 있습니다. 쓰기는 남은 작업이 있을 때만 발생합니다.
- 공지 확인의 `saveNow`가 병합되면 실패 경고가 남을 수 있습니다. 데이터는 진행 중 저장의 후속으로 기록됩니다.
- 자동 저장과 즉시 저장이 동시에 `UpdateAsync`를 타면, 나중에 끝나는 변환이 그 시점의 캐시를 남깁니다. 캐시가 최신이면 보상이 남습니다. 이 경로는 벤더 `Document.luau`를 수정하지 않고 유지했습니다.
- 계측 Attribute는 서버 안에서만 보입니다. 60초 안에 서버가 종료되면 그 구간은 Attribute에 남지 않을 수 있습니다.

### P2-A. 상품 가격

적용했습니다. `Ready`이고 `FetchedAt`이 600초 안이면 `refresh`가 `GetProductInfo`를 호출하지 않습니다. `Failed`는 매번 다시 시도합니다. 조용한 갱신이 실패하면 보여 주던 가격을 지우지 않고, 성공하거나 가격이 같을 때만 `FetchedAt`을 갱신합니다. 상품 가격이 바뀌면 최대 600초 뒤에 반영됩니다. 더 짧은 만료가 필요하면 `FRESH_SECONDS`만 조정하면 됩니다.

### P2-B. Presence

30초를 유지했습니다. Presence TTL은 90초이고, 초대 대상은 `At`이 90초보다 오래되면 Offline입니다. 새로 고침을 60초로 늘리면 한 번의 `SetAsync` 실패가 다음 성공 전에 키를 만료시켜, 다른 서버의 초대 목록이 그 유저를 Offline으로 볼 수 있습니다. 30초는 한 번 실패해도 다음 주기가 90초 안에 들어옵니다.

파티 접속 판정은 이 값과 별개입니다. 파티 하트비트는 8초이고, 멤버를 오래된 것으로 보는 시간은 25초입니다. 유저 퇴장 시 Presence를 지우는 기존 처리도 그대로입니다.

### P2-C. 분석만 한 항목

- 150초 자동 저장은 캐시가 그대로여도 `UpdateAsync`로 본문과 `lockTimestamp`를 같이 씁니다. 잠금 만료가 600초이므로 이 쓰기를 빼면 잠금이 끊깁니다. 본문만 생략하려면 잠금 전용 쓰기가 필요하고, 그건 `Document.luau` 변경입니다. 이번 작업에서 하지 않았습니다.
- 로비 명단은 1초마다 메모리 목록을 비교하고, 같을 때는 Remote를 보내지 않습니다. 클라우드 API가 아닙니다.
- 오오라 Attribute도 1초마다 비교하고, 값이 같을 때는 `SetAttribute`를 하지 않습니다. 클라우드 API가 아닙니다.
- 서버 종료의 중복 저장은 `CloseStarted`와 세션 표를 비운 뒤 닫기로 줄였습니다. `Close` 자체는 잠금 해제를 위해 남아 있습니다. 진행 중 저장이 이미 최신을 썼더라도 닫기 쓰기가 한 번 더 있을 수 있습니다.

---

## 10. 라이브에서 호출량을 보는 방법

게임 서버의 `ServerScriptService.Services.ApiUsageMeter` Attribute를 봅니다. 이름은 `Meter_`로 시작합니다. 값은 직전 60초 합계이고, 유저 식별자나 UserData는 없습니다. 이 값을 다시 DataStore나 Remote로 보내지 않습니다.

| Attribute | 의미 |
|---|---|
| `Meter_DataStoreGetOk` / `Meter_DataStoreGetFail` | PlayerData 프록시 `GetAsync` |
| `Meter_DataStoreUpdateOk` / `Meter_DataStoreUpdateFail` | PlayerData 프록시 `UpdateAsync`. 자동 저장과 즉시 저장이 여기 포함됩니다. |
| `Meter_AdminGetOk` / `Meter_AdminGetFail` | 운영 작업 `GetAsync` |
| `Meter_AdminUpdateOk` / `Meter_AdminUpdateFail` | 운영 작업 `UpdateAsync` |
| `Meter_AdminWakeReceived` | `AdminOpWake` 수신 |
| `Meter_AdminWakeDebounced` | 2초 창 때문에 미룬 수신 |
| `Meter_AdminWakeHandled` | 대상이 이 서버에 있어 처리한 Wake |
| `Meter_AdminPoll` | 보정 폴링이 유저 한 명을 확인한 횟수 |
| `Meter_SaveCoalesced` | 진행 중 저장에 합쳐 새 쓰기를 만들지 않은 `saveNow` |
| `Meter_SaveFollowUp` | 경합 때문에 최신 캐시를 다시 써야 했던 횟수 |
| `Meter_CombatDiagnosticReport` | 진단 보고 송신. 라이브 기본 설정에서는 0이어야 합니다. |

본계정 개방은 `GetAsync`가 아니라 `UpdateAsync`라서 `Meter_DataStoreGetOk`는 대부분의 플레이에서 0에 가깝습니다. 운영 조회가 없는 로비에서는 `Meter_AdminUpdateOk`가 0이고 `Meter_AdminPoll`만 인원과 5분 간격에 맞게 늘어야 합니다.

예산 자체는 기존 진단 방법대로 `DataStoreService:GetRequestBudgetForRequestType`을 1분 간격으로 보면 됩니다. 그 조회는 이번 계측에 넣지 않았습니다. 넣으면 계측이 예산 API를 추가로 호출하기 때문입니다.
