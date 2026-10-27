# Cursor 작업 요청 — Lobby 유저리스트·유저프로필

후속 변경: 목록의 초기 상태는 모든 디바이스에서 접힘으로 변경되었습니다. 기존 구현에 대한 수정은 [기본 접힘 / 펼치기 요청서](GhostRush-Lobby-Players-Collapse-Cursor-Request.ko.md)를 우선 적용하세요.

아래 내용을 이 프로젝트에서 실제 구현해주세요. 설명이나 계획만 작성하지 말고 관련 Luau 코드, UI, 서버 공개 정보 동기화, Lobby 초기화 연결과 검증까지 완료해주세요. 이번 작업은 유저리스트·읽기 전용 프로필이며 파티 기능은 구현하지 않습니다.

## 먼저 읽을 자료

- `docs/GhostRush-Lobby-Players-Design.ko.md`: 기능·표시·동기화·완료 기준의 원본.
- `outputs/lobby-player-ui/lobby-player-preview.png`: 배치·색상·선택 상태 참고.
- `outputs/lobby-player-ui/lobby-player-preview.html`: 클릭/드래그 시안 참고. 샘플 데이터·얼굴·스크린샷을 제품 코드로 옮기지 마세요.
- `places/Lobby/default.project.json`, `places/Lobby/src/client/LobbyInit.client.luau`, `places/Lobby/src/server/LobbyInit.server.luau`.
- `src/ReplicatedStorage/Controllers/LobbyHudController.luau`, `MainDeckUIController.luau`, `GuiController.luau`, `PlayerDataController.luau`.
- `src/ServerScriptService/Services/PlayerDataService.luau`, `AuraAttributeService.luau`.
- `src/ReplicatedStorage/Shared/PlayerDataSchema.luau`, `Constants.luau`, `ColorConstants.luau`, `Localization.luau`, `LocalizationKeys.luau`.
- `src/ReplicatedStorage/Shared/Util/TowerTierUtil.luau`, `UnitIconUtil.luau`, `SafeHudPlacement.luau`.

저장소 지침과 Luau strict 스타일을 따르세요. 작업 시작 시 현재 변경 사항을 확인하고 다른 작업의 수정·신규 파일을 되돌리거나 덮어쓰지 마세요. 문서와 실제 코드가 달라졌다면 먼저 현재 코드를 확인한 뒤 요구사항을 보존하는 최소 변경으로 통합하세요.

## 1. UI 요구사항

1. Lobby에만 커스텀 목록을 표시하세요. 설정 버튼 아래에 오른쪽 정렬하며 기존 재화·옵션 버튼을 가리지 마세요. 최초에는 목록·프로필을 접고 `Players N/50` 버튼만 표시하며, 후속 변경 요청서의 펼치기·줄이기 동작을 적용하세요.
2. 고정 헤더는 `플레이어(N/50) | TowerTier | AuraPower`, 본문은 `사용자명 | 타워티어 | 오오라 파워`입니다. 같은 서버의 본인을 포함하고 입퇴장 시 N을 갱신하세요.
3. 화면 유저ID는 `Player.Name`, 내부 키는 숫자 `Player.UserId`입니다. DisplayName을 정렬/식별자로 사용하지 마세요.
4. 티어 내림차순 → 오오라 파워 내림차순 → 사용자명 소문자 오름차순 → 숫자 UserId 오름차순으로 정렬하세요. 로딩 중 행은 아래에 두고 수치를 `—`로 표시하세요.
5. 세로 스크롤바는 숨기되 휠·마우스 드래그·터치 스와이프를 지원하세요. 행 위에서 시작해도 드래그되며 6px 초과 이동한 입력은 선택으로 처리하지 마세요. 기본 스크롤과 커스텀 스크롤의 중복 적용을 막으세요.
6. 선택 시 목록 왼쪽에 프로필을 표시하고 민트 선택 행을 유지하세요. 같은 유저 재선택은 유지, 다른 유저 선택은 내용 교체, X는 닫기입니다. 선택 유저 퇴장 시 즉시 닫으세요.
7. 프로필은 실제 Roblox 얼굴, 사용자명, TowerTier, AuraPower, 장착 덱 8슬롯(4×2), 비활성 `＋ 파티 초대` 버튼으로 구성하세요. 빈 슬롯도 유지하고 슬롯 순서·유닛 레벨을 정확히 반영하세요.
8. 파티 버튼은 입력·포커스 활성화 및 서버 요청이 없어야 합니다. 초대 성공 알림이나 임시 파티 로직도 추가하지 마세요.
9. 시안의 Mint/Ghost Purple 스타일을 기존 색상 상수·아이콘·등급 표현에 통합하세요. 참조 치수를 맹목적으로 복사해 글자/입력 영역이 너무 작아지지 않게 하세요. 긴 이름·큰 숫자도 처리하세요.
10. 설정 버튼 실제 배치와 안전 영역을 기준으로 위치를 계산하세요. 좌측 프로필 공간이 없는 작은 화면에서는 목록 자리에 상세 화면을 표시하고 닫으면 이전 목록 위치로 복귀하세요. 다른 모달 표시 중에는 입력 충돌이 없어야 합니다.

## 2. 실제 데이터와 서버 연결

- TowerTier는 서버에서 `TowerTierUtil.getTowerTier(data)`로 계산하세요. 장착 덱 합계나 안내 확인 기록을 사용하지 마세요.
- AuraPower는 `data.Account.AuraPower`입니다. 덱은 `data.Deck.UnitSlot1..UnitSlot8`, 레벨은 대상의 `data.Units`를 사용하세요. 던전 덱이나 전투 손패로 대체하지 마세요.
- `Constants.Deck.SlotCount`는 현재 8입니다. 기존 저장 구조를 재사용하고 이번 기능만을 위해 저장 스키마/별도 DataStore를 추가하지 마세요.
- 현재 PlayerData의 본인 전용 sync를 전체 방송으로 변경하지 마세요. 전체 PlayerData, 보유 유닛 전체, 재화·설정·구매 정보를 다른 사용자에게 보내지 마세요.
- Lobby 전용 공개 정보 서비스를 추가하세요. 권장 DTO는 UserId, Username, Loaded, TowerTier, AuraPower, 8개 DeckSlots(SlotIndex/UnitId/Level)입니다. 원본 저장 객체 참조를 그대로 노출하지 마세요.
- 권장 구현: 서버 캐시를 1초 간격으로 읽고 공개 DTO가 변경된 경우에만 revision이 있는 공개 스냅샷을 전달하세요. 입퇴장은 즉시 처리하세요. 매 프레임 요청이나 DataStore 읽기/쓰기를 하지 마세요.
- 초기 이벤트 구독 후 snapshot fetch를 수행하고 revision으로 오래된 응답을 무시하세요. 재시도는 제한하고 로딩 실패 상태에서 무한 대기하지 마세요. DTO와 Players의 현 접속자를 대조해 퇴장 행이 복원되지 않게 하세요.
- 조회 요청은 호출자별 빈도를 제한하세요. 클라이언트가 제출한 능력치·덱을 신뢰하거나 임의 오프라인 UserId 조회 API를 만들지 마세요.
- 기존 AuraAttributeService는 유지하세요. UI는 같은 revision의 공개 정보로 목록·정렬·프로필을 함께 갱신해 다른 갱신 주기의 값이 섞이지 않게 하세요.

## 3. 상태·수명주기

- 공개 정보/선택 상태와 UI 렌더링을 분리하세요. 명세의 DirectoryService, DirectoryController, ListUIController 구성을 참고하되 기존 구조에 맞춰 책임을 나누세요.
- 로딩 완료 전 클릭은 로딩 상태 프로필을 표시하고, 데이터 도착 시 실제 내용으로 갱신하세요. 기본값을 실제 정보처럼 보여주지 마세요.
- 얼굴 조회는 비동기·캐시·실패 폴백을 적용하고 선택 세대를 검사하세요. A→B 빠른 선택 시 A 응답이 B 얼굴을 덮지 않게 하세요.
- 선택을 UserId로 유지하고 데이터 변경 시 해당 행/프로필만 필요한 만큼 갱신하세요. 드래그 중 정렬 변경은 종료 후 반영하고 스크롤 기준 행을 유지하세요.
- 패널 밖 포인터 해제, 포커스 상실, 터치 취소, 모달 열림, 회전, destroy 때 드래그 상태를 해제하세요. 키보드·게임패드 선택과 닫기 후 포커스 복구도 구현하세요.
- Lobby 클라이언트/서버 초기화에 연결하세요. 이미 접속한 플레이어와 이후 접속자를 모두 처리하세요. 중복 init/리스폰에서도 UI와 리스너가 중복되지 않게 하세요.
- Lobby에서 기본 Roblox 플레이어 목록과 겹치지 않게 처리하고 Game에는 영향을 주지 마세요. 종료 시 이전 상태 복원과 제한된 초기화 재시도를 구현하세요.
- 현재 GUI 생성/관리 방식을 먼저 확인하세요. 필요한 경우 UIBuilder를 사용하되 `.rbxlx`에만 수동으로 넣어 소스에서 재현되지 않는 구현은 피하세요. Rojo 매핑 누락을 확인하세요.

## 4. 검증과 완료 보고

기존 테스트 실행 방법을 확인하고 정렬·공개 DTO 필터링·빈 슬롯/8슬롯 순서·오래된 revision 무시에는 의미 있는 검증을 추가하세요. UI에 대한 불필요한 구현 복제 테스트는 만들지 마세요.

Studio에서 최소 2명으로 다음을 확인하세요:

- 본인과 상대 정보, 1명/50명 목록, 입퇴장 및 로딩 실패.
- 동점 정렬, 실제 레벨업/오오라 변경/덱 교체 반영.
- 클릭과 드래그 구분, 패널 밖 해제, 휠·터치, 스크롤 유지.
- 빠른 대상 전환·얼굴 실패·대상 퇴장·초기 fetch와 이벤트 역순.
- 빈 덱/부분 덱/8슬롯, 긴 이름, 큰 숫자, 비활성 파티 버튼.
- PC/휴대폰 가로·세로/작은 화면의 위치·안전 영역·모달 충돌.
- 리스폰·중복 초기화·Lobby 재입장·Game 이동 영향.
- 네트워크 payload에 공개 필드만 포함되는지, 요청 빈도 제한이 있는지.

Studio나 게시 Experience를 실행할 수 없다면 검증한 것으로 보고하지 말고 남은 절차를 명시하세요. 실제 서버 정원 50은 게시 설정에서도 확인하고 수동 설정이 필요하면 정확한 경로/대상 Place를 보고하세요.

최종 보고에는 수정 파일, 주요 구현, 실행한 테스트와 결과, 미검증 항목, 남은 Studio/게시 설정 작업을 정리해주세요. 문서 작성만으로 종료하지 말고 구현 결과를 남겨주세요.
