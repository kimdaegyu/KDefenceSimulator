# Ghost Rush – 서버 업데이트 P1 안정성 개선

시작 전 레이드 거절은 파티 단위로 되돌리고, 플랫폼 재시작으로 세션이 어긋나면 전투를 시작하지 않은 채 로비로 돌리도록 고쳤다. Immediate 모드와 전투 강제 승리·패배·중단은 넣지 않았다.

이 환경에서는 단위 테스트만 실행했다. 게시된 DEV Place 의 Teleport 와 플랫폼 재시작은 실행하지 않았다.

---

## 1. 수정한 파일 및 함수

| 파일 | 함수 |
|---|---|
| `ServerUpdateRules.luau` | `restartBlocksNewMatch`, `raidStartDisposition` |
| `RaidPartyRules.luau` | `isUnstartedFailure`, `arrivalDecision` |
| `GamePlaceSessionRules.luau` | `keepsPlayerOnReturnFailure`, `returnAction` |
| `RaidContinuationService.luau` | `abortUnstarted`, `joinAbortedReturn`, `returnTogetherToLobby` |
| `RaidMatchService.luau` | `isStarted`, `setStartFailureHandler`, `markStarted`, 종료 후 도착 |
| `RaidPartyService.luau` | `restoreMembership` |
| `GameManager.server.luau` | `runRaidPartyEntry`, `confirmAndStart` |
| `ServerUpdateService.luau` | `blocksNewMatch`, `returnAfterRestart`, `onCombatEnded`, `noteRestart` |
| `PersonalMatchRestartService.luau` | 재시작이 예약된 결과 화면 |
| `GamePlaceAdmissionService.luau` | `reject` |
| `InGameService.luau` | 전투 종료 알림 |
| `LobbyTeleportService.luau` | 재시작 복귀 Teleport 와 일반 재시도 분리 |

테스트: `server-update-rules-test.luau`, `game-place-session-rules-test.luau`, `raid-party-rules-test.luau`, `raid-continuation-service-test.luau`, `raid-continuation-service-fixture.luau`.

UserData 스키마, 파티 저장 필드, 세션 필수 필드, DataStore 는 추가하지 않았다.

---

## 2. 레이드 입장 실패

이전에는 구버전 Game 이 전투 시작 전에 Drain 이면 `markEnded("Operation")` 뒤 파티원마다 `returnToLobby` 를 호출했다. 파티는 `Departed` 로 남아 있고, 공개 로비 도착은 예약 로비 이동이 아니라서 멤버를 파티에서 뺐다. 늦게 도착한 사람은 이미 끝난 매치로 따로 돌아갔다.

지금은 전투가 시작되지 않았을 때만 `RaidContinuationService.abortUnstarted` 가 한 번 실행된다.

1. 매치가 `Active` 이거나 `StartedAt` 이 있으면 아무것도 바꾸지 않는다.
2. 아니면 기존 `updateMatch` 로 `State = Ended`, `Result = Update`, `Operation`, `Restart` 중 하나를 쓴다. `StartedAt` 은 넣지 않는다.
3. 파티는 `Departed` 를 유지하고, 기존 로비 이동과 같은 `Transfer` 하나를 `Phase = Moving` 에 커밋한다.
4. 서버에 있는 멤버는 `sendTogether` 로 그 예약 로비에 보낸다. 저장이 `Saved` 가 아니면 보내지 않고 같은 Transfer 로 다시 시도한다.
5. 같은 실패 문구를 그때 접속 중인 멤버에게 한 번만 보낸다.

`InGameService.init` 은 호출하지 않는다. 승리 보상과 오브 정산 기록도 만들지 않는다.

이미 `markStarted` 된 레이드는 `raidStartDisposition` 이 `Continue` 다. Drain 이 되어도 전투, 명단 재접속, 티켓, 정산을 취소하지 않는다.

---

## 3. 파티 상태 전이

새 매치 상태 이름은 없다. 기존 값만 쓴다.

| 상황 | 매치 | 파티 |
|---|---|---|
| 출발 직후 | `Departing` | `Departed` |
| 전투 시작 | `Active`, `StartedAt` | `InRaid` |
| 시작 전 Drain·점검·재시작 임박 | `Ended`, Result 는 `Update` / `Operation` / `Restart`, `StartedAt` 없음 | `Moving` + 로비 `Transfer` 하나 |
| 예약 로비 또는 아래 복구 도착 | 그대로 `Ended` | 첫 도착이 `Waiting` 으로 되돌림 |
| 정상 전투 종료 | `Ended` + `Victory` 또는 `Defeat` | 기존 결과 투표. 공개 로비 도착만으로 되돌리지 않음 |

실패 커밋은 `startFailed` 와 매치 트랜잭션으로 한 번이다. 두 번째 호출은 새 Transfer 와 Teleport 를 만들지 않는다.

저장이 `Pending` 이면 파티 기록은 `Moving` 으로 확정된 채 Teleport 하지 않는다. 이후 `Saved` 가 되면 같은 예약 로비로 다시 보낸다. 한 명의 실패가 나머지의 파티 기록을 지우지는 않는다. 모든 클라이언트의 Teleport 성공을 한 트랜잭션으로 보장하지는 못한다.

---

## 4. 늦게 도착한 파티원

`RaidMatchService` 는 시작 실패 처리기를 등록한다. 매치가 끝난 뒤 도착한 명단 유저는 개인 로비 Kick 경로 대신 이미 커밋된 Transfer 에 `send` 로 합류한다.

그 서버에 오지 못하고 나중에 로비에 들어오면 `restoreMembership` 이 매치를 한 번 읽는다.

- `Ended` 이고 `StartedAt` 이 없고 Result 가 `Update`, `Operation`, `Restart` 이면 공개 로비여도 파티를 `Waiting` 으로 되돌리고 멤버를 유지한다.
- 전투가 시작된 승리·패배 매치는 이전과 같다. 예약 로비 이동이 아니면 그 도착만으로 파티를 복구하지 않는다.
- 명단에 없는 유저는 넣지 않는다.

파티장이 빠져도 멤버십은 바로 지우지 않는다. 남은 인원만 먼저 이동하고, 빠진 사람은 로비에서 같은 규칙으로 다시 붙는다.

---

## 5. ServerRestartScheduled

기존 구독을 유지한다. 인자는 `restartTime`, `source`, `attributes` 로 받는다.

- `source` 가 `DeveloperUpdate` 또는 `RobloxMaintenance` 일 때만 재시작 정책에 넣는다.
- `restartTime` 이 `DateTime` 이면 `UnixTimestamp` 를 쓰고, 정수면 그 값을 유닉스 시각으로 본다. 그 외에는 시각을 추정하지 않고 `TimeUnread` 로 남긴다.
- 같은 서버에서 이벤트가 다시 오면 두 번째 Teleport 를 시작하지 않는다.
- 신호가 없으면 경고 후 기존 `BindToClose` 저장에 맡긴다. 전투 결과는 만들지 않는다.
- 전투 중이면 `RestartDuringCombat / NoForcedResult` 만 남기고 계속 둔다.

로비 서버의 이벤트는 기록만 한다. 로비에서 새 레이드를 막는 용도로는 쓰지 않는다. 새 예약 Game 서버는 그 로비 프로세스의 재시작 대상이 아니다.

---

## 6. 신규 전투 제한

재시작이 예약된 Game 서버에서만 판단한다.

남은 시간 < 해당 전투 최대 시간 + 90초 이면 새 전투를 시작하지 않는다. 90초는 정산과 저장 여유다.

| 전투 | 최대 시간 | 10분 남음 | 1분 남음 |
|---|---|---|---|
| 일반 | 300초 | 시작 가능 | 시작 금지 |
| 나이트·이벤트 | 420초 | 시작 가능 | 시작 금지 |
| 레이드 | 180초 | 시작 가능 | 시작 금지 |

시각을 읽지 못하면 새 전투만 막는다. 이미 시작한 전투는 막지 않는다.

개인전은 `confirmAndStart` 에서 막히면 전투 없이 저장 후 로비로 보낸다. 레이드는 시작 전 실패와 같은 파티 복귀를 쓴다. 진행 중 레이드의 명단 재접속은 이 분기에 들어가지 않는다.

Drain 과 동시에 걸려도 이미 시작한 전투는 유지된다. 시작 전 레이드는 한 번의 Abort 만 탄다.

---

## 7. 전투 종료 후 로비 복귀

전투가 끝난 뒤 `onCombatEnded` 가 재시작 예약을 본다.

- 개인전: `saveNowAwaitStatus` 가 `Saved` 일 때만 로비로 보낸다. `Pending` 과 `Failed` 는 3초, 8초 뒤 다시 확인하고 그다음 멈춘다. Kick 하지 않는다. 결과 화면의 Retry / Next 도 이 서버를 재사용하지 않고 같은 로비 복귀를 쓴다.
- Drain 중이고 재시작까지 시간이 충분하면 결과 화면의 버전 이동을 그대로 둔다. 재시작이 더 가까우면 로비 복귀가 우선이다.
- 레이드: 개인 복귀를 쓰지 않는다. 매치가 끝난 뒤 `returnTogetherToLobby` 가 기존 파티 Transfer 로 함께 보낸다. 이미 투표나 이동 중이면 덮어쓰지 않는다. 보상 기록은 전투 종료 때 만든 것을 유지한다.
- 이미 Migrating 인 유저는 다시 보내지 않는다.

---

## 8. 플랫폼 자동 재접속

도착 서버가 기존 `PrivateServerId` 와 다르면 `GamePlaceSessionRules.evaluate` 가 그대로 거절한다. 전투는 시작하지 않는다.

Roblox 가 플랫폼 재배치임을 알려 주는 입장 필드는 없다. 클라이언트 값으로 재시작이라고 추정하지 않는다.

거절 사유가 `ServerMismatch`, `NotReserved`, `PlaceMismatch`, `Missing`, `Expired`, `Reconnect`, `Store`, `Ended`, `MatchEnded` 이면 로비 복귀를 최대 3회 시도하고, 실패해도 Kick 하지 않는다. 안내 문구는 남긴다.

`NotAllowed`, `Tampered`, `Capacity` 는 이전과 같이 재시도 후 Kick 한다.

복귀 TeleportData 의 `RestartReturn` 은 버전 홉과 파티 Transfer 재시도와 섞이지 않는다. 로비에서 다시 개인전·레이드를 시작하는 것은 기존 입장 경로다.

예고 이벤트 없이 프로세스가 끊기면 이 코드는 실행되지 않는다. 저장은 `BindToClose` 가 맡고, 잘못된 서버에 떨어진 유저는 위 거절 경로로 로비에 돌아간다.

---

## 9. 입장 권한

허가 조건은 바꾸지 않았다. 예약 서버, 명단, 세션 상태, 만료, 개인전 재접속 금지가 그대로다. 거절된 유저에게 `StartCombat` 을 주지 않는다. 레이드 시작 실패 복귀도 명단에 있는 멤버만 Transfer 에 태운다.

---

## 10. 저장과 보상

- 버전 이동과 재시작 복귀는 `Saved` 가 아니면 Teleport 하지 않는다.
- 시작하지 않은 레이드는 승리 기록과 오브 차감을 만들지 않는다.
- 이미 진행한 레이드의 `matchId` 정산은 그대로다.
- 개인전 보상은 매치 종료 때 지급된 상태를 유지하고, 로비 복귀에서 다시 지급하지 않는다.
- 세션 잠금, SaveGate, 150초 자동 저장, 영수증은 변경하지 않았다.
- 전투 결과를 재시작 때문에 만들거나 바꾸지 않는다.

---

## 11. API 호출량

평상시 폴링과 새 DataStore 는 없다.

시작 전 레이드 실패 때 매치 갱신 1회, 파티 갱신 1회, 도착 인원에 대한 기존 파티 Teleport 가 추가된다. 늦은 도착은 그 Transfer 를 재사용한다.

로비 복구 접속은 멤버십이 있을 때 파티와 매치를 한 번씩 더 읽는다. 주기 호출은 아니다.

재시작 이벤트는 서버당 한 번 처리한다. 레이드 쪽의 기존 1초 루프가 메모리 안의 재시작 플래그만 본다.

---

## 12. 자동화 테스트 결과

| 스위트 | 결과 |
|---|---|
| server-update-rules | 42 passed, 0 failed |
| operation-config-rules | 94 passed, 0 failed |
| raid-party-rules | 94 passed, 0 failed |
| raid-continuation (규칙) | 26 passed |
| raid-continuation-service | 49 passed |
| raid-party-expiry | 77 passed, 0 failed |
| raid-settlement-rules | 33 passed, 0 failed |
| game-place-session-rules | 46 passed |
| player-data-save-gate | 25 passed, 0 failed |
| player-data-save-race | 7 passed, 0 failed |

서비스 테스트가 고정한 경우:

- 4명이 도착한 뒤 시작 전 Abort, 한 Transfer, 중복 Abort 는 Teleport 를 늘리지 않음
- 2명만 있을 때 커밋하고, 늦은 2명은 같은 Transfer 로 합류
- 멤버 1명 또는 파티장이 빠진 뒤에도 남은 인원이 같이 이동하고 멤버십은 유지
- 전투가 시작된 레이드는 Abort 되지 않음
- 저장 Pending 이면 Teleport 없음. Saved 이후 같은 파티로 이동
- 그룹 Teleport 가 실패해도 파티 기록과 멤버십은 유지
- 세션 불일치의 로비 복귀 실패는 Stop, 권한 없음은 Kick
- 남은 재시작 10분은 신규 전투 허용, 1분과 시각 불명은 차단

Studio 는 실제 `ServerRestartScheduled` 와 예약 서버 Teleport 를 재현하지 못한다.

---

## 13. DEV Live 테스트 절차

아래는 아직 실행하지 않았다.

1. DEV Lobby 에서 2~4인 레이드를 출발시킨다.
2. 파티가 Game 에 도착하기 전에 그 Game 의 `GameMinPlaceVersion` 을 현재 PlaceVersion 보다 크게 두지 않는 선에서, 방금 만든 서버의 버전보다 높게 Drain 을 건다. 최소 버전을 게시 버전보다 높이는 운영은 금지다. 경합을 보려면 출발과 Config 반영이 겹치게 짧게 맞춘다.
3. 전원 도착 후 전투가 시작되지 않으면 같은 파티가 한 로비로 돌아오고, 대기 상태로 다시 출발할 수 있는지 본다.
4. 한 명의 Teleport 를 끊는다. 그 유저가 나중에 로비에 들어왔을 때 파티에 남아 있는지 본다.
5. 전투가 시작된 뒤에 Drain 으로 바꾼다. 전투와 정산이 끝나고, 구버전 재접속이 명단으로 되는지 본다.
6. Creator Hub 에서 해당 예약 서버만 10분 지연 재시작한다. 전투 중에는 결과가 강제로 바뀌지 않는지, 종료 후에는 로비로 먼저 가는지 본다.
7. 남은 시간이 1분에 가깝도록 짧은 지연을 잡아 새 개인전과 새 레이드가 그 서버에서 시작되지 않는지 본다.
8. 재시작 후 골드, 레이드 보상, 파티 멤버가 중복되거나 사라지지 않았는지 로비에서 확인한다.
9. 입장 세션이 맞지 않는 서버에 떨어지면 전투가 시작되지 않고, 로비 이동 실패가 Kick 으로 이어지지 않는지 로그의 `EntryRejectStop` 으로 확인한다.

---

## 14. 남은 제약

- 플랫폼이 예고 없이 프로세스를 끄면 사전 이동을 할 수 없다. `BindToClose` 저장과, 잘못된 서버에서의 전투 거절 후 로비 복귀만 남는다.
- 플랫폼 재배치와 부정 입장을 가르는 공식 신호는 없다. 세션이 맞지 않으면 전투를 시작하지 않고, 그 거절의 Kick 만 뺐다. 권한 없는 입장은 계속 Kick 한다.
- 파티 Teleport 는 인원별로 실패할 수 있다. 기록은 하나지만, 기기에 따라 로비 도착 시각은 다르다.
- 재시작 시각을 읽지 못하면 그 서버의 새 전투는 끝날 때까지 막힌다.
- 로비 프로세스의 재시작은 이미 출발한 텔레포트를 취소하지 않는다. 도착 Game 이 구버전이면 시작 전 Abort 가 파티를 되돌린다.
- 전투 중인 예약 서버를 플랫폼이 하나의 대체 서버로 모으는 것 자체는 막을 수 없다. 그 서버에서는 입장을 열지 않는다.
