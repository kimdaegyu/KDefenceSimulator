# GhostRush 운영 구성 구현 요청

기준일: 2026-11-08. 기준 문서: `operation/composition.xlsx`의 `Keys`, `공통규칙` 시트.
이 문서는 Cursor에 전달할 구현 요청이다. 현재 게임 코드의 구현 완료를 의미하지 않는다.

## API 선택과 작업 순서

| 목적 | 사용할 API / 구조 | 선택 이유 |
|---|---|---|
| 운영 설정 읽기 | 서버 `ConfigService:GetConfigAsync()` | Creator Hub 구성의 공식 런타임 API. 전역 운영 정책에는 플레이어별 타기팅을 사용하지 않는다. |
| 설정 변경 반영 | `ConfigSnapshot.UpdateAvailable`, `Refresh()`, `GetValue()` | 실행 중 서버에서 게시된 설정을 읽고 검증 후 적용한다. |
| 장애 감지 | `pcall`, `ConfigSnapshot.Error`, `Enum.ConfigSnapshotErrorState` | 예외와 로드 실패를 키 누락과 구별한다. Error는 None / LoadFailed를 공식 문서에서 확인했다. |
| 클라이언트 UI | 기존 RemoteEvent / RemoteFunction 체계 | 화면 안내만 전달하고 최종 허용 여부는 서버가 결정한다. |
| 운영자 인증 | 서버에서 `Player.UserId` 대조 | 표시 이름이나 클라이언트가 보낸 UserId를 권한 근거로 사용하지 않는다. |
| 점검 확인 후 접속 종료 | 서버 `Player:Kick(message)` | Roblox 앱 자체 종료가 아니라 현재 경험 접속 종료이다. |
| Place 이동 | 기존 `PlaceTeleportUtil`의 `TeleportService:TeleportAsync()` | 기존 재시도·저장·로비 복귀 흐름을 보존한다. |
| 결제 확정 | 기존 `ReceiptService`의 `MarketplaceService.ProcessReceipt` | 기존 영수증 원장과 저장 확인 구조를 보존한다. 신규 BindReceiptHandler로의 마이그레이션은 이번 범위에서 제외한다. |
| 데이터 저장 | 기존 `PlayerDataService`와 세션 잠금·저장 API | 동일 데이터를 별도 DataStore 경로에서 다시 쓰지 않는다. |

추천 순서: ① 설정 해석·상태 관리 ② 서버 가드와 점검 ③ UI·권한 ④ 장애·경합·라이브 테스트.
최신 API라는 이유만으로 기존 결제 시스템을 교체하지 않는다. 공식 API 사용과 서버 검증, 저장 일관성을 함께 확보해야 한다.

## Cursor에 전달할 요청문

아래 요구사항을 분석한 뒤 실제 코드를 구현하고 검증해 주세요. 분석이나 계획 작성으로 작업을 끝내지 마세요.

### 1. 먼저 읽을 파일과 범위

- `operation/composition.xlsx`의 두 시트를 현재 버전으로 읽는다. 예시 열의 true 값은 테스트 예시이며 출시 기본값으로 복사하지 않는다.
- 적용 가능한 프로젝트 지침, Rojo 설정, 초기화 순서, 기존 Remote·팝업·로컬라이제이션·테스트 관례를 확인한다.
- `places/Lobby/src/server/LobbyInit.server.luau`, `places/Lobby/src/client/LobbyInit.client.luau`, Game 초기화와 `GameManager.server.luau`를 확인한다.
- 신규 의존성·외부 관리 서버·Open Cloud API 키를 도입하지 않는다. 게임에서 Creator Hub 설정을 수정하는 API도 만들지 않는다.
- 게임 소스에서 xlsx를 런타임에 읽지 않는다. xlsx는 명세이며 서버가 Creator Hub의 같은 이름 Key를 읽는다.
- 실제 배포·Creator Hub 게시·실결제 실행은 하지 않고, 필요한 수동 설정과 테스트를 마지막에 안내한다.

### 2. 구성 키와 기본값

| Key | Creator Hub 타입 | 정상 조회에서 키가 없을 때 | 의미 |
|---|---|---|---|
| robux_shop_close_all | Boolean | false | 신규 로벅스 상품 구매 전체 차단 |
| robux_shop_close_single | String | 빈 문자열 | 차단할 ShopDataSheet.Id 목록 |
| gameplace_cannot_move_all | Boolean | false | 모든 신규 전투 차단 |
| gameplace_cannot_move_single | String | 빈 문자열 | 차단할 AreaStageDataSheet.Id 목록 |
| lobby_notice | String | 빈 문자열 | 로비 순환 공지 |
| admin_user | String | 빈 문자열 | 운영자 Roblox UserId 목록 |
| maintenance | Boolean | false | 일반 유저 점검 제한 |
| gacha_off | Boolean | false | 로비 가차 차단 |
| unit_levelup_off | Boolean | false | 유닛 레벨업 차단 |
| aura_powerup_off | Boolean | false | 오오라 파워업 차단 |

문자열 목록 구분자는 `;` 한 글자다. 앞뒤 공백·빈 항목을 제거하고 중복 ID를 합친다. 작은따옴표는 구분자에 포함하지 않는다.
숫자 1/0 및 문자열 "true"/"false"를 Boolean으로 자동 변환하지 않는다. admin_user는 단일 ID여도 문자열로 등록한다.
ID는 양의 안전한 정수만 허용한다. NaN·무한대·음수·소수·지수 표기 등 비정상 입력을 거부한다. 목록 길이와 항목 수도 합리적으로 제한하고 제한값을 문서화한다.
상품·스테이지 ID는 서버 테이블에 실제 존재하는지 확인한다. ShopId와 DeveloperProductId, 시트 Id와 AreaId/StageId를 혼동하지 않는다.
한 항목이라도 잘못된 ID 목록이면 그 키의 새 목록 전체를 거부하고 이전 정상값을 유지한다. admin_user의 실패는 아래 권한 실패 규칙을 우선한다.

### 3. 설정 서비스

- 서버 전용 `OperationConfigService` 또는 기존 구조에 맞는 동등 모듈을 만든다. 파서·판정 로직은 테스트 가능한 순수 함수로 분리한다.
- 서버당 하나의 전역 스냅샷을 사용한다. 운영 스위치와 운영자 목록에는 `GetConfigForPlayerAsync()` 및 실험·타기팅을 쓰지 않는다.
- 시작 시 `GetConfigAsync()`를 pcall로 호출한다. `UpdateAvailable`에서 Refresh 후 키들을 읽고 검증한다. 중복 이벤트 연결과 동시에 여러 Refresh가 실행되는 것을 방지한다.
- 갱신 중 추가 이벤트가 오면 pending 상태로 재처리하고 Outdated 상태도 확인하여 변경을 놓치지 않는다. 갱신 전후의 값을 섞어 UI에 순차 전송하지 말고 검증된 로컬 상태를 한 번에 교체한다.
- pcall 성공만으로 로드 성공을 판정하지 말고 snapshot.Error도 확인한다. 조회 실패와 정상 조회 결과의 nil을 구별한다.
- 최초 실패: 설정 준비 상태로 두고 구매·가차·강화·신규 전투를 보류한다. 플레이어 데이터 로딩·저장·이미 결제된 영수증·보상 처리는 막지 않는다.
- 이미 정상값이 있는 일반 설정의 조회/형식 실패: 마지막 정상값 유지. Boolean 오타를 false로 바꾸거나 잘못된 목록을 빈 목록으로 바꾸지 않는다.
- 최초 로드에서 특정 필수 키의 타입이 잘못됐다면 관련 기능을 안전하게 보류하고 로그를 남긴다. 정상적으로 누락된 키는 명세의 기본값을 사용한다.
- 운영자 권한은 예외다. 관측된 설정 로드 실패 또는 admin_user 해석 실패 시 권한을 무효화한다. 저장된 과거 명단만으로 운영 명령·점검 예외를 허용하지 않는다. 정상 복구 후 재검증한다.
- 재시도는 중복 작업 없이 지수 백오프와 작은 무작위 지연을 적용한다. 권장 상한 60초. 매 프레임 또는 요청마다 ConfigService를 호출하지 않는다.
- 서버 간 전파는 비동기다. 즉시 전 서버 동시 차단을 보장한다고 표시하지 않는다. 별도 MessagingService·DataStore 폴링을 설정의 두 번째 원본으로 만들지 않는다.

### 4. 기존 코드에 연결할 위치

아래는 현재 저장소에서 확인한 후보이며, 실제 호출 관계를 추가 추적하고 모든 우회 경로를 포함한다.

| 영역 | 확인 및 수정 후보 |
|---|---|
| 구매 시작 | CurrencyShopUIController, UnitDeckScreenController, SeasonPassUIController의 PromptProductPurchase 경로 / ShopService / PassService |
| 영수증 보호 | ReceiptService, Shared/ReceiptLedger, Shared/ShopPurchase, PlayerDataService |
| 가차 | GachaService의 requestSummon 및 재화 차감 직전 |
| 유닛 레벨업 | DeckService.tryPurchaseOrLevelUp의 실제 레벨업 분기 |
| 오오라 강화 | AuraService.tryPowerUpAura |
| 일반 진입 | AreaTeleportService.setEntryGuard 및 실제 출발, GameManager.confirmAndStart, InGameService.init |
| 레이드 | RaidPartyService, RaidMatchService, RaidContinuationService의 출발·매치 시작·연속 전투 |
| 로비 복귀 | LobbyTeleportService / PlaceTeleportUtil |
| 요청 제한 | 기존 RequestGate 재사용 |

- 기존 덱 조건·입장 재화·진행도 검사와 가드를 합성한다. setEntryGuard를 덮어써서 기존 검사를 제거하지 않는다.
- UI만 막지 말고 서버 처리의 최종 허용 지점에서 검사한다. 데이터 로드 등 yield가 있는 경로는 복귀 후 재검사하고, 차감·지급 변경 구간과 경합하지 않게 한다.
- 레벨업과 신규 유닛 획득이 같은 함수에 있으면 unit_levelup_off의 적용 범위를 레벨업 분기로 한정한다. 로벅스 구매는 별도 구매 정책을 적용한다.
- 차단된 요청은 재화·입장권·구슬·진행도·소환 결과를 변경하지 않는다. 이미 처리에 들어간 원자적 변경은 반만 취소하지 않는다.
- 일반 전투의 하나의 스테이지/매치 내부 페이즈 전환은 다음 전투로 취급하지 않는다. 실제 매치의 준비·전투·종료 상태와 연결하여 시작 경계를 명시한다.
- 소탕은 현재 시트에 별도 키가 없다. 점검 중 로비 재화 소비 제한에는 포함하되, 일반 스테이지 차단을 소탕에도 확대하는 정책을 임의로 추가하지 않는다. 남은 범위 차이는 보고한다.

### 5. 구매 차단과 영수증 분리

- 현재 UI가 직접 호출하는 구매 시작 경로를 추적한다. 정상 구매 흐름은 서버에 ShopId 또는 허용된 상품 분류를 요청하고, 서버가 데이터·점검·전체/개별 차단·쿨다운을 검증한 후 구매 프롬프트를 열도록 통합한다.
- 클라이언트가 보내는 임의 DeveloperProductId·가격·보상·구매 승인 여부를 신뢰하지 않는다. 상품 ID 변환은 서버 테이블로 한다.
- 전체 로벅스 차단은 시즌패스 등 실제 존재하는 모든 신규 로벅스 구매 경로를 포함한다. 개별 차단은 ShopDataSheet.Id에 대응되는 상품만 적용하고, 매핑이 없는 시즌패스에 가짜 ShopId를 만들지 않는다.
- 전체 차단 OR 개별 차단이면 막는다. 운영자도 구매 차단을 우회하지 않는다.
- 기존 ReceiptService의 단일 ProcessReceipt 등록, ReceiptLedger, PlayerDataService.saveNowAwait 흐름을 보존한다. 이번 작업에서 BindReceiptHandler를 병행 등록하거나 자동 전환하지 않는다.
- 이미 처리된 PurchaseId의 중복 지급 방지, 지급과 원장 기록의 일관성, 저장 성공 후 PurchaseGranted 반환을 유지하고 회귀 테스트한다.
- PromptProductPurchaseFinished는 UI 상태 정리용이다. 지급이나 결제 성공의 근거로 사용하지 않는다.
- 판매 중지나 점검을 이유로 상품 등록을 해제하거나 이미 발생한 영수증을 폐기하지 않는다. 현재의 상한·저장 실패 보류 정책도 유지한다.
- 이 스위치는 게임의 정상 구매 시작 흐름을 제어한다. 이미 열린 구매창, 악성 클라이언트의 프롬프트, Roblox 외부 판매까지 플랫폼 차원에서 취소하는 API가 아니다. 그런 경로에서 완료된 결제도 정상 영수증 처리한다. 외부 판매 차단이 필요하면 Creator Hub 판매 설정을 별도로 확인하도록 운영 문서에 적는다.

### 6. 점검 동작

- maintenance=true 적용 시 일반 유저의 새 전투·매칭·로비 재화 소비를 즉시 서버에서 막는다. 클라이언트 확인 버튼을 기다렸다가 차단하지 않는다.
- 로비 신규 접속자와 기존 유저에게 최상위 점검 팝업을 한 번 표시한다. 확인 버튼은 서버에 자신의 접속 종료 요청만 보낸다.
- 서버는 현재 점검 여부·본인·운영자 예외를 다시 검사한다. 다른 유저 ID를 받아 Kick하지 않는다. 필요한 기존 저장 절차를 따르고 본인 Player:Kick으로 현재 경험 접속을 종료한다. Roblox 앱 종료를 구현하려 하지 않는다.
- 점검이 해제되면 팝업과 차단 상태를 해제한다. 이전 팝업의 늦은 확인 요청으로 정상 유저를 퇴장시키지 않는다.
- 이미 시작한 전투는 끝까지 플레이하고 결과·보상·저장을 완료한다. 현재 전투의 유닛 소환과 필요한 조작을 유지한다.
- 다음 스테이지·재도전·자동 반복·레이드 연속 진행은 새 전투이므로 차단한다. 로비로 돌아가는 경로는 항상 허용하고 복귀 후 점검 팝업을 표시한다.
- 텔레포트 출발 전뿐 아니라 도착 서버에서 실제 전투 시작 전에도 검증한다. 출발 후 점검이 켜졌다면 시작하지 않고 안내·로비 복귀 처리한다. 이미 차감된 입장 비용은 기존 환급/미시작 복구 규칙으로 중복 없이 처리한다.
- 레이드 파티는 호스트만 검사하지 않는다. 점검 예외는 각 참여자의 UserId로 판단한다. 일반 유저가 섞여 있는 새 전투는 시작시키지 않고 대기·출발 예약 상태를 일관되게 정리한다.
- 운영자 예외는 점검 제한에만 적용한다. 별도 전체/개별 차단 및 가차·강화 중지는 운영자에게도 적용한다.

### 7. 공지·운영자 GUI·보안

- lobby_notice는 로비에서 공지별 10초, 한 순회 후 10초 공백으로 반복한다. 빈 값이면 숨긴다. 갱신 시 기존 타이머를 취소해 반복 루프가 누적되지 않게 한다.
- 기존 팝업 스타일·안전 영역·PC/모바일 레이아웃·로컬라이제이션 경로를 재사용한다. 수동 입력 공지가 자동 번역된다고 가정하지 않는다.
- 설정 전체나 admin_user 명단을 클라이언트에 복제하지 않는다. 필요한 공개 UI 상태와 본인의 운영자 여부만 전달한다. 늦게 접속한 클라이언트에도 현재 상태를 전송한다.
- 운영자 여부는 서버의 실제 Player.UserId와 유효 명단으로 결정한다. 권한 제거/실패 시 GUI와 서버 권한을 즉시 갱신한다.
- 운영 GUI는 F8로 열되 명세에 없는 재화 지급·밴·임의 코드 실행 명령을 새로 만들지 않는다. 기존 라이브 운영 기능이 없으면 상태 조회 중심 GUI와 권한 검증 기반을 구현하고, 미정 명령을 결과에 명시한다.
- StudioCheatService는 Studio 전용이다. IsStudio 조건을 제거하여 라이브 관리자 도구로 전환하지 않는다.
- 모든 신규 Remote에 타입·길이·허용 액션·요청 빈도 제한을 적용한다. 서버→클라이언트 안내에 InvokeClient를 사용하여 서버 흐름을 기다리게 하지 않는다.
- 설정 오류와 운영 요청의 실행자·대상·시각·결과를 기록한다. 동일 오류 로그를 제한하고 경고가 반복해서 폭증하지 않게 한다.

### 8. 검증 및 완료 기준

1. Boolean·ID 목록·공백·중복·없는 ID·형식 오류·정상 키 누락의 파서 테스트.
2. 최초 조회 실패 시 기능 보류, 이후 장애 시 마지막 정상값 유지, 운영자 권한 실패 시 거부, 정상 복구 시 회복.
3. 전체 차단과 개별 차단의 OR 규칙. 다른 상품·다른 스테이지는 정상 동작.
4. 가차·레벨업·오오라 차단 시 재화와 결과가 변하지 않음. 전투 소환은 정상 유지.
5. UI를 우회해 Remote를 직접 호출해도 차단. 잘못된 인자와 과도한 요청 거부.
6. 점검 도중 시작된 설정 갱신 경합, 준비 상태, 텔레포트 중, 전투 중, 보상 저장 중을 각각 테스트.
7. 전투 완료와 보상 저장은 성공하고 다음/재도전/자동 반복/레이드 연속은 차단. 로비 복귀 성공.
8. 점검 확인을 누르지 않아도 서버 작업 불가. 점검 해제 후 늦은 확인은 Kick하지 않음.
9. 운영자 등록·삭제·잘못된 명단·혼합 레이드 파티. Studio 테스트 UserId 예외가 라이브 권한을 넓히지 않음.
10. 판매 중지 전 이미 열린 구매의 영수증, 중복 PurchaseId, 저장 실패/재시도, 미등록 상품의 기존 정책 회귀 테스트.
11. 공지 변경·삭제·빠른 재변경·늦은 접속에서 중복 루프와 누락 없음.
12. 테스트 값은 ConfigService:SetTestingValue / ClearTestingValue로 사용한다. 반드시 서버·세션 한정임을 명시하고 라이브 기본값/관리자 우회 코드로 남기지 않는다.
13. 네트워크 실패는 의존성 주입/모의 provider로 검증한다. 오류 테스트를 위해 라이브 데이터나 설정을 망가뜨리지 않는다.
14. Teleport는 게시된 테스트 경험에서 별도 검증한다. Studio에서 확인하지 못한 항목을 통과로 보고하지 않는다.

완료 시 변경 파일, 서버 가드가 연결된 실제 경로, 테스트 결과, 미실행 항목, Creator Hub 등록 타입·기본값·게시 절차를 정리한다. 로비와 Game Place가 같은 경험인지 확인하고, 다른 경험이면 각 경험별 설정이 필요함을 명시한다.

## 공식 참고 문서

확인일 2026-11-08. 아래는 API 계약 근거이며, 재시도 간격·모듈 구성·권한 실패 정책은 GhostRush 명세와 구현 설계이다.

- Experience configs: https://create.roblox.com/docs/production/configs
- ConfigService: https://create.roblox.com/docs/reference/engine/classes/ConfigService
- ConfigSnapshot: https://create.roblox.com/docs/reference/engine/classes/ConfigSnapshot
- ConfigSnapshotErrorState: https://create.roblox.com/docs/reference/engine/enums/ConfigSnapshotErrorState
- 클라이언트/서버 경계 검증: https://create.roblox.com/docs/scripting/security/client-server-boundary
- MarketplaceService: https://create.roblox.com/docs/reference/engine/classes/MarketplaceService
- 구매·플레이어 데이터 설계: https://create.roblox.com/docs/cloud-services/data-stores/player-data-purchasing
- Player:Kick: https://create.roblox.com/docs/reference/engine/classes/Player#Kick
- TeleportService: https://create.roblox.com/docs/reference/engine/classes/TeleportService

공식 문서에는 BindReceiptHandler도 제공되어 있으나, 기존 프로젝트의 ProcessReceipt를 교체해야만 안전해지는 것은 아니다. 현재 작업은 기존 단일 영수증 처리 경로와 영속 저장의 일관성을 보존하는 방식으로 수행한다.
