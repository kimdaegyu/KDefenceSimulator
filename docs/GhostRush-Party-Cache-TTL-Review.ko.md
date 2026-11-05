# 파티 방치 만료 및 장기 캐시 증가 검토

검토일: 2026-11-05. 현재 작업 트리 기준 정적 검토와 실제 RaidPartyRules 모듈의 시간 진행 시뮬레이션 결과다. 게임 코드 변경은 하지 않았다.

## 결론

접속 중인 유저가 파티를 생성하고 파티 조작을 하지 않아도 파티가 계속 유지된다. Parties의 2시간 TTL은 마지막 저장 갱신부터의 만료이며 생성 후 최대 수명/무활동 만료가 아니다. 8초 하트비트가 계속 저장하므로 이 TTL만으로 방치 파티를 종료할 수 없다.

서버 Lua 테이블에는 MemoryStore TTL이 적용되지 않는다. 종료된 파티·성공한 출발·퇴장 유저 로딩 기록에 실제 정리 누락이 있다. 모든 데이터에 TTL을 붙이는 것보다, 데이터별 종료 시 삭제 + 만료 정리 + 개수 제한을 적용해야 한다.

## 확인된 문제

### 1. [P1] 대기 파티의 무활동 만료 없음

근거:
- RaidPartyStore.luau:27, 143~147 — Parties는 매 UpdateAsync에 2시간 TTL 적용.
- RaidPartyService.luau:1461~1501, 1523~1541 — 접속 중 로컬 파티를 8초마다 updateParty; 사용자 행동이 없어도 party 반환.
- RaidPartyRules.luau:452~499 — heartbeat는 SeenAt 갱신, normalize는 연결 끊김/빈 파티만 처리. 무활동 시간이나 최대 수명 판정 없음.

재현: 실제 RaidPartyRules.newParty로 1인 파티를 만들고, 8초 간격 heartbeat/normalize를 24시간 가상 진행했다. 결과 `State=Waiting, members=1, UpdatedAt=0, SeenAt=86400, normalizations=0`. 실제 MemoryStore 호출 없이 순수 규칙을 검증한 결과다.

영향: AFK/방치 파티가 무기한 대기할 수 있으며, 저장 TTL이 있다는 이유로 자동 해산된다고 판단하면 안 된다. 정상 접속 중 동시 파티 수는 유저 수에 제한되지만 불필요한 방·공유 저장소 갱신 비용은 지속된다.

권장: 별도 LastActivityAt/IdleExpiresAt과 MaxWaitingExpiresAt을 도입한다. 하트비트·목록 조회·프로필 조회·수동 새로고침은 활동으로 인정하지 않는다. 서버가 승인한 가입·준비 변경·목적지 변경 등 의미 있는 파티 동작만 갱신한다. 출발 완료 파티에는 대기 만료 규칙을 적용하지 않는다.

### 2. [P1] 검증 전 action 문자열이 요청 제한 캐시에 누적

근거: RaidPartyService.luau:1155~1181. typeof(action)==string만 확인한 후 allowAction 호출. allowAction은 임의 action을 lastActionAt[player][action] 키로 저장한다. 이후에 지원하는 액션 분기를 검사한다.

재현 조건: 한 클라이언트가 서로 다른 미지원 액션 이름을 연속 전송하면 매번 새 키가 생긴다. 등록되지 않은 이름별 cooldown은 각각 비어 있어 전체 요청 제한 역할도 못 한다. 퇴장하면 정리되지만 접속을 유지하는 동안 상한이 없다.

권장: 고정된 액션 허용 목록과 길이 검증을 먼저 수행한다. 그 뒤 유저 전체 요청 예산 및 지원 액션별 cooldown을 적용한다. 잘못된 요청은 캐시에 키를 만들지 않는다. 이 항목은 일반 TTL보다 입력 검증과 고정 크기 구조가 우선이다.

### 3. [P2] 종료된 파티 및 성공한 출발 기록이 서버 메모리에 남음

근거: RaidPartyService.luau:72,79,196~200,217~218,287~295,411~415,1439~1458,1560~1566.

- partyCache는 조회한 파티와 Closed/Departed 파티도 저장한다. 로컬 멤버가 없어졌다는 이유로 삭제하지 않는다. 종료 후 localParty가 비면 해당 파티에 대한 하트비트도 중단되어 applyPartyLocally(id,nil) 정리 경로를 다시 타지 않는다.
- fetchParty는 저장소에서 성공적으로 nil을 읽어도 이전 캐시를 지우지 않는다. 이후 저장소 오류 시 예전 캐시를 반환할 수 있다.
- handledDepartures는 성공한 출발에 true를 기록한다. nil 초기화는 매치 조회 실패 경로만 확인되며 정상 출발 완료/파티 정리에 대한 삭제 경로가 없다.

영향: 장시간 유지되는 로비 서버에서 생성·조회·해산·출발한 서로 다른 파티 ID 수만큼 캐시가 누적된다. MemoryStore 데이터가 만료되어도 이 메모리 참조는 사라지지 않는다.

권장: 로컬 참가자가 없는 파티 캐시는 짧은 유예 후 삭제; Closed는 즉시 퇴거. fallback 캐시에 저장 시각과 짧은 유효시간·최대 개수를 둔다. 성공적 nil 조회 시 캐시를 삭제한다. handledDepartures는 진행 중 처리와 완료 중복 방지 기록을 분리하고, 완료 기록에는 출발/재시도 유효기간과 일치하는 만료 및 주기적 정리를 둔다. 살아 있는 출발 작업을 임의 TTL로 제거해 중복 이동을 발생시키지 않도록 한다.

### 4. [P2] 퇴장 유저의 PlayerData 로딩 기록이 누적

근거: PlayerDataService.luau:88,235~251,548~585,603~615. openRecords[player]를 생성·종결하지만 PlayerRemoving은 sessions만 제거한다. openRecords 삭제 또는 주기적 정리는 확인되지 않았다.

영향: 동일 로비 서버의 누적 입장 횟수에 따라 Player 참조와 로딩 상태 레코드가 남는다. 전체 프로필 데이터를 보관하는 테이블은 아니지만 현재 접속자 수로 제한되지 않는 장기 증가다.

권장: 로딩 완료된 퇴장 유저의 기록을 삭제한다. 로드 도중 퇴장과 비동기 완료 경합에서는 대기자에게 Left 결과를 전달한 뒤 정리하고, 늦은 finishOpenRecord가 퇴장 유저 기록을 재생성하지 않게 한다. 단순히 PlayerRemoving 한 곳에 nil을 넣는 것으로 끝내지 않는다.

### 5. [P2] 얼굴 이미지 캐시의 만료·개수 제한 없음

근거:
- LobbyPlayerListUIController.luau:234~236,763~799,2193~2209 — faceCache/faceFailed; destroy에서도 이 두 테이블 초기화 없음.
- RaidPartyUIController.luau:183,310~322 — thumbnailCache 저장, 퇴거 경로 없음.

영향: 클라이언트가 같은 세션에서 다른 유저 프로필/파티를 계속 보면 서로 다른 UserId만큼 URL·실패 기록이 증가한다. 서버 전체 누적과는 별개인 클라이언트 세션 문제다. 실패 기록은 재시도도 영구 차단할 수 있다.

권장: 성공 캐시 TTL + LRU 최대 개수(예: 128개), 실패 캐시는 짧은 재시도 TTL(예: 30초). 현재 화면에서 쓰는 이미지는 유지하고 destroy 때 clear한다. 늦은 비동기 조회가 종료 후 다시 캐시를 채우지 않게 세대 검증한다.

### 6. [P2] 정산 기록 prune만 발생하면 삭제가 저장되지 않음

근거: RaidSettlementService.luau:99~119, RaidSettlementRules.luau:137~147. updateRecords는 transform의 changed를 먼저 얻고 prune을 호출하지만, transform이 false이고 old가 있으면 nil을 반환해 쓰기를 취소한다. prune 자체는 삭제 여부를 반환하지 않는다.

재현 조건: 2일 지난 Accepted 레코드처럼 상태 변경은 없고 prune만 필요한 레코드. 로컬 결과에서는 사라져도 DataStore에는 남을 수 있다. 다른 변경이 있는 후속 쓰기에서는 정리될 수 있으므로 항상 영구 누적된다고 단정할 수는 없다.

권장: prune이 삭제 여부를 반환하고 transformChanged OR pruned로 저장을 결정한다. 정산 DataStore의 유저별 키는 자체 TTL이 아니며 갱신 시 지연 정리다. 오랫동안 재접속/갱신하지 않는 키는 시간만 지났다고 물리 삭제되지 않는다. 회계/보상 복구 요구에 맞춰 별도 보존 정책을 정의한다.

## TTL과 관련된 추가 정합성 문제

### 파티와 멤버 점유 TTL의 갱신 불일치

Parties와 Members는 둘 다 2시간이지만 하트비트는 Parties만 갱신한다. claimMember는 claimFor를 통해 가입/생성 시 호출되고 주기 갱신은 없다(RaidPartyStore:169, RaidPartyService:327,1032,1089).

따라서 대기 파티가 2시간 이상 유지되면 파티 본문에는 멤버가 있지만 Members의 점유 키는 만료될 수 있다. 다른 로비로 재접속하거나 새 멤버십을 검사하는 경로에서 소속 복원/중복 가입 방지가 어긋날 위험이 있다. 무활동 종료뿐 아니라 활동 중 장기 파티도 고려해 점유 lease를 파티 유효기간과 일치시켜야 한다. 갱신은 다른 PartyId를 덮어쓰지 않는 조건부 방식이어야 한다.

### 공개 목록에서 안 보이는 것과 파티 해산은 다름

RaidPartyRules:578은 summary.UpdatedAt가 45초 이상 오래되면 목록에서 제외한다. heartbeat는 SeenAt만 갱신하고 normalize/profile 변경이 없으면 UpdatedAt를 갱신하지 않는다. 그래서 파티는 살아 있는데 공개 목록에서는 안 보일 수 있다. 목록 생존 시각과 실제 사용자 활동 시각을 분리해야 한다.

## 이미 제한되는 데이터와 영구 데이터

- MemoryStore: Parties/Members 2시간, Index/Presence 90초, Invites 120초(일반)/600초(LaunchCode), InviteDedupe 120초(실제 claimInviteSlot 호출은 Config.InviteSeconds 사용; InviteResendSeconds=15는 이 경로에서 사용하지 않음), Tickets 30분, Matches/ServerMatch 1시간. 갱신이 멈춘 키에는 저장소 TTL이 있다. 갱신이 계속되면 수명은 연장된다.
- candidateCache는 유저당 최대 24명 결과를 덮어쓰며 퇴장 시 삭제한다. listCache는 한 스냅샷을 덮어쓰고 indexList는 최대 200개로 제한한다. 읽기 유효기간만 있고 즉시 메모리 퇴거가 없더라도 이것만으로 무제한 증가는 아니다.
- RaidPartyService의 presenceAt/pushedVersion/departingPlayers/lastActionAt/candidateCache는 PlayerRemoving에서 제거된다. 단 lastActionAt 내부 임의 action 증가는 위 2번 문제다.
- SettingsService 요청/응답 캐시와 SweepService busy/waiters는 퇴장 시 정리된다.
- SmartSummonService는 history 시간 창, waveLog 12개 제한 및 상태 reset 경로가 있다. 데이터 테이블 기반 ID 캐시는 고정된 게임 데이터 집합과 사용자 생성 ID 캐시를 구분해서 판단한다.
- PlayerDataSchema는 레이드 정산 장부 64개, 소탕 영수증 8개, 패스 알림 20개, 보상 표시 대기 128개 등 개수 제한을 둔다. TTL이 없다는 사실만으로 누수로 보지 않는다.
- `Account.ProcessedReceipts`는 ReceiptLedger.luau:33에서 구매 PurchaseId마다 true를 추가하고 PlayerDataSchema:1478은 전체 FlagMap을 보존한다. 구매 누적 횟수에 비례해 늘어나는 영구 중복 지급 방지 장부다. 일반 캐시처럼 TTL 삭제하면 재처리 시 중복 지급 위험이 있으므로 별도 영수증 저장 설계·보존 정책이 필요하다. 우선 프로필 직렬화 크기와 항목 수를 계측한다.

## 권장 만료 정책 초안

다음 수치는 구현된 값이 아니라 운영 정책 제안이다.

1. Waiting 파티: 의미 있는 파티 활동이 15분 없으면 해산, 종료 1분 전 안내. 필요하면 서버 제한을 둔 명시적 '대기 연장' 동작을 제공한다. 이동/카메라 입력이나 자동 조회는 연장 근거로 쓰지 않는다.
2. Waiting 최대 수명: 생성 후 60분. 의미 있는 활동으로도 무한 연장되지 않는 상한. 파티 상태·기획에 맞춰 조정 가능하게 설정화한다.
3. Connected 생존 확인: 기존 SeenAt heartbeat 유지. 사용자 무활동 시각과 절대 분리한다.
4. 만료는 서버의 원자적 상태 변경으로 Closed/IdleExpired 또는 MaxAgeExpired 처리한다. 같은 순간의 가입/출발과 경쟁해도 하나의 결과만 확정해야 한다.
5. 종료 시 공개 인덱스 제거, 해당 파티 소속일 때만 멤버 점유 해제, 로컬 캐시 퇴거, UI 알림·초대 거절을 함께 수행한다. 오프라인 멤버도 포함한다.
6. 논리적 만료는 매 요청과 heartbeat에서 검사한다. 저장소 TTL은 서버 장애 후 물리적 잔여물 제거용으로 사용하고, 만료 시각을 넘겨 TTL이 재연장되지 않게 한다. Closed tombstone은 동시 요청 정합성에 필요한 짧은 기간만 보관한다.
7. Departed 파티/티켓/정산은 재접속·보상 정책에 맞는 별도 수명을 유지한다. 대기 파티 15분 정책을 적용하면 안 된다.
8. 서버/클라이언트 캐시는 종료 이벤트 즉시 제거에 더해 30~60초 주기 sweep과 최대 개수를 둔다. 핀된 진행 작업과 삭제 가능한 완료 캐시를 구분한다.

## 수정 순서와 검증

우선순위: 미지원 action 검증 → 방치 파티 만료/멤버 lease 정합성 → partyCache/handledDepartures/openRecords 정리 → 얼굴 캐시 → 정산 prune 저장 → 영수증 보존 구조 검토.

필요한 회귀 검증:
- 시간 주입으로 15분 무활동·유효 활동 연장·60분 최대 수명·출발 직전 만료 경쟁.
- 생성/해산/출발 1,000회 후 캐시 수가 기준치로 회복되는지.
- 유저 입퇴장/로드 중 퇴장 반복 후 openRecords와 Player 참조가 남지 않는지.
- 임의 action 10,000개 입력 후 요청 캐시 키 수가 지원 액션 수 이하인지.
- 2시간 이상 활동 파티/다른 서버 재접속에서 점유 키와 파티 소속 일치.
- MemoryStore 오류 후 TTL 지난 fallback이 부활하지 않는지.
- prune만 발생한 정산 갱신이 실제 저장되는지, 보상은 중복 지급되지 않는지.
- 성공/실패 얼굴 요청을 반복하고 destroy 이후 비동기 완료에도 캐시 한도를 지키는지.

이번 실행 검증은 실제 RaidPartyRules의 24시간 가상 시뮬레이션 1건이다. 나머지는 코드 경로로 확인했다. Studio 다중 클라이언트, 실제 MemoryStore/DataStore, 운영 서버 장시간 부하·메모리 계측은 실행하지 않았다. 현재 작업 트리의 수정 중인 코드는 변경하지 않았다. 외부 패키지 내부와 모든 GUI/VFX 풀의 전체 수명주기까지 누수 없음으로 보증하는 검토는 아니다.

공식 TTL 의미 참고: https://create.roblox.com/docs/reference/engine/classes/MemoryStoreHashMap
