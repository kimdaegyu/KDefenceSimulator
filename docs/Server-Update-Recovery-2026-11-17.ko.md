# 서버 업데이트 이동 실패 복구

## 변경

- TeleportInitFailed의 새 TeleportOptions 객체를 허용한다. 서버 생성 UpdateAttemptId, 유저, 목적 Place를 검증하고 해당 옵션으로 같은 목적지에 재시도한다. 이전 시도/중복 실패는 무시한다.
- Teleport 호출 전 45초 제한시간을 등록한다. 실패 또는 미이동 시 최대 3회 시도하며 이후 Held로 전환한다. 시간초과는 미도착의 확증이 아니므로 개인전 입장 기록을 즉시 폐기하지 않는다.
- 개인전 결과창 저장 실패는 덮개를 닫고 기존 결과창에서 다시 요청할 수 있게 한다. Failed/Held 화면에는 닫기를 제공하며, 서버가 복구 가능한 상태라고 확인한 경우에만 Lobby 복귀 버튼을 제공한다.
- Lobby 복귀 요청은 서버에서 실패 상태, 요청 간격, 진행 중 전투 여부를 검사한다. 목적지는 서버가 정하며 저장 성공 후 이동한다.
- 플랫폼 재시작 복귀도 동일한 이동 추적, 비동기 실패, 시간초과 로직을 사용한다. Normal 구성 적용이 플랫폼 재시작 복귀를 취소하지 않는다.
- Lobby Drain 이동은 출발 서버별 새 ReservedServerId를 생성하고 유저들이 같은 예약 Lobby로 이동한다. 일반 공개 서버 매칭으로 구버전에 재진입하는 경로를 제거한다. Game 도착 후 버전 검사와 최대 이동 횟수 제한은 유지한다.
- Drain 중 개인전 입장 대기가 Normal로 해제되면 입장 시작을 다시 시도한다. 클라이언트가 늦게 준비되어도 현재 안내 상태를 조회한다.

## 운영 특성

업데이트 중 예약 Lobby로 이동하므로 공개 Lobby 유저와 분리될 수 있다. 기존 파티 단위 복귀는 RaidContinuationService가 계속 담당한다. 배포되지 않은 최소 버전, Roblox 장애, 저장 장애까지 접속 성공을 보장하지 않는다. MinPlaceVersion은 반드시 해당 Place에 게시된 실제 버전으로 설정한다.

먼저 Lobby/Game을 게시하고 새 서버의 버전을 확인한 후 각 MinPlaceVersion과 Drain을 적용한다. 잘못된 값의 긴급 복구는 Normal 전환으로 수행한다. 이미 Roblox에 전달된 이동 자체를 취소하는 API는 이 구현에 없다.

## 검증

- scripts/tests/run-server-update-service-tests.ps1: 실제 ServerUpdateService를 모의 Roblox 서비스와 결정적 스케줄러에서 실행한다. 복제 옵션, 중복/지연 이벤트, 시간초과, 저장 실패, 복구 권한, 전투 보호, 재시작, Normal 전환, 클라이언트 상태 조회를 검증한다.
- scripts/tests/run-server-update-tests.ps1: 기존 서버 업데이트·운영 구성 규칙 테스트.
- 변경된 Luau 파일 컴파일 검사.

실제 Roblox 서버 이동 및 모바일 GUI 렌더링은 별도 DEV 검증이 필요하다. DEV에서 구버전→신버전 이동, 진행 중 전투 유지, 결과창 저장 실패 후 재요청, 이동 실패 후 Lobby 복귀, Drain→Normal, 레이드 종료 후 파티 복귀를 확인한다.
