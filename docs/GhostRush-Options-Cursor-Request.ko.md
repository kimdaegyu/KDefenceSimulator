# Cursor 구현 요청 — Ghost Rush 공통 옵션

아래 내용을 이 프로젝트에서 실제 구현해주세요. 설명이나 계획으로 끝내지 말고 관련 Luau 소스, 데이터 스키마, UI, 서버 저장 연결과 필요한 검증까지 완료해주세요.

## 먼저 읽을 자료

- `docs/GhostRush-Options-Design.ko.md`: 기능·수치·저장 정책·완료 기준의 원본입니다.
- `docs/assets/GhostRush-Options-Concept.png`: 시각적 방향입니다. 게임 화면 캡처가 아니며 치수와 기본값은 기획서를 우선합니다.
- `src/ReplicatedStorage/Shared/PlayerDataSchema.luau`
- `src/ReplicatedStorage/Controllers/PlayerDataController.luau`, `SoundManager.luau`, `HealthBarController.luau`, `VFXController.luau`, `GuiController.luau`
- `src/ServerScriptService/Services/PlayerDataService.luau`와 양방향 Place 이동 서비스
- Lobby/Game의 Rojo 매핑 및 실제 클라이언트·서버 초기화 경로

현재 작업 트리에 수정 중인 소스와 사운드 관련 신규 파일이 있습니다. 기존 변경을 되돌리거나 덮어쓰지 말고 현재 코드에 통합하세요. 저장소 지침과 Luau strict 스타일을 따르세요.

## 구현 목표

Lobby Place와 Game Place의 안전 영역 우상단에 동일한 설정 버튼을 배치하고 공통 설정 창을 사용하세요. 두 Place별 복제 구현을 만들지 마세요. 사운드/화면 두 탭, 닫기, 기본값 복원 확인, 적용 상태 표시를 구현하세요. 전투는 계속 진행되며 모달 아래의 전투 입력만 차단합니다.

### 필수 데이터 변경

PlayerDataSchema의 SettingsData, createDefault, reconcile을 모두 갱신하세요.

```luau
BGMVolume = 1.0          -- 기존, 0~1
SFXVolume = 1.0          -- 기존, 0~1
ShowDamageText = true    -- 기존
ShowHealthNumbers = true -- 신규 boolean
ReducedVFX = false       -- 신규 boolean
```

기존 유저 값을 유지하고 누락된 신규 키만 보완하세요. 필드 추가만 하므로 현 스키마 정책에 따라 VERSION=2를 유지하세요. 설정값의 기본 원본을 한 곳에 두고 기본값 복원도 이를 사용하세요. 저장 형식 0~1을 UI의 0~100 정수와 명확히 변환하세요.

### 공통 UI

1. 설정 창 기준 360×320, 9:8. 설정 버튼 52×52, 1:1. 기획서의 행·글자·슬라이더 치수를 사용하세요.
2. 안전 영역 W,H에 대해 s=min(1.6,(W-24)/360,(H-24)/320)을 사용하고 공통 UIScale로 균일 확대·축소하세요. 설정 버튼에도 같은 s를 적용하세요. 기기마다 가로·세로 비율이나 내부 글자/버튼 비율을 바꾸지 마세요.
3. ScreenGui CoreUISafeInsets, 중앙 팝업, 우상단 AnchorPoint=(1,0)을 사용하세요. 딤과 입력 레이어를 구분하고 노치·Core UI 인셋을 이중 적용하지 마세요.
4. 44×44 GUI px 이상의 클릭 영역을 확보하고 인접 영역 간 겹침을 막으세요. s<0.82의 극소 창은 기획서의 스크롤 예외를 구현하세요. 일반 해상도에서는 모든 컨트롤이 한 화면에 보여야 합니다.
5. 화면 크기·방향·CurrentCamera 변경을 처리하세요. 기존 하단 HUD용 DesignViewport를 전역 수정하거나 옵션에 중복 적용하지 마세요.
6. 슬라이더는 트랙 클릭, 마우스/터치 드래그, 포커스된 상태의 좌우 키·D-pad 1% 조절을 지원하세요. 시작한 터치만 추적하며 다른 손가락, InputEnded, 포커스 상실, 닫힘, 회전에 안전해야 합니다.
7. X/설정 버튼으로 닫고, 배경 클릭은 차단만 합니다. Esc의 Roblox 기본 메뉴 동작을 뺏지 마세요. 게임패드 B 닫기와 포커스 복구를 구현하세요.
8. 기존 모달·결과창과 충돌하지 않는 표시 순서를 구성하세요. 기존 창을 닫거나 MainDeck으로 강제 복귀시키지 마세요. 결과창이 열리면 옵션 드래그 정리·flush 후 옵션을 닫으세요.
9. 표시 문구는 기존 localization 체계를 사용하고 색상은 ColorConstants에 통합하세요. 이미지의 장식 배경 전체를 설정 창 이미지로 사용하지 마세요.

### 실제 옵션 연결

- SoundManager의 setBgmVolume / setSfxVolume을 활용해 즉시 반영하세요. 음량 배율을 이중 적용하거나 BGM을 매번 재시작하지 마세요.
- SoundManager.bindPlayerData의 현재 무조건적인 음량 재적용은 pending 편집과 충돌합니다. 볼륨 구독을 공통 SettingsController의 effective settings로 전환하되 레벨업·보상 사운드 로직은 보존하세요. 순환 require를 만들지 마세요.
- ShowHealthNumbers는 HealthBarController의 HealthValueLabel 가시성에 연결하세요. 기존 숫자 갱신 로직, 체력바와 상태 아이콘은 유지하세요. 옵션 변경 즉시 기존 객체와 이후 생성 객체에 모두 반영하세요.
- ShowDamageText의 실제 렌더러를 먼저 찾으세요. 없다면 기존 서버 확정 전투 이벤트에 연결되는 경량 렌더러를 추가하세요. 클라이언트 체력 차이로 피해량을 추측하지 마세요. 표시 개수와 수명을 제한하고 clear/combat 종료 시 정리하세요. 기존 이벤트에 필요한 값이 없다면 최소한의 표시용 데이터만 서버에서 제공하고 피해 계산은 변경하지 마세요.
- ReducedVFX는 장식 효과에만 적용하세요. 필수 투사체·범위·상태이상·위험 경고를 유지하고, Emit·Rate·풀 재사용·기존 실행 중 효과의 원래 값을 복원할 수 있게 하세요. 감소 정책과 적용한 효과 목록을 문서에 남기세요.

### 서버 검증과 저장

SettingsController / SettingsUIController / SettingsUIBuilder / SettingsService 또는 기존 구조에 맞는 동등한 모듈로 책임을 나누세요.

- PlayerData 로딩 전 편집은 잠그고 임시 기본값을 저장하지 마세요.
- 로컬 preview와 서버 확정 상태를 분리하세요. 즉시 미리 보기 후 드래그 종료/300ms debounce/닫기 flush로 변경 키만 전송하세요. 매 프레임 원격 호출이나 DataStore 쓰기를 하지 마세요.
- 서버는 플레이어별 요청 빈도를 제한하고, 허용 키·정확한 타입·유한수·범위·크기를 검증하세요. 잘못된 요청은 전체 거절, 유한한 범위 밖 음량은 clamp 및 0.01 정규화하세요. 전체 PlayerData 교체 요청은 받지 마세요.
- 기존 PlayerDataService.update의 yield 없는 mutate로 Settings만 변경하세요. 새 저장소를 만들지 마세요.
- requestId와 로컬 편집 세대, 단일 진행 요청 및 다음 patch 병합, 서버 revision 또는 동등한 순서 보장을 사용하세요. 늦은 응답이나 전체 PlayerData sync가 새 입력을 덮지 않게 하세요.
- 5초 타임아웃, 1/2/4초 최대 세 번 재시도, 수동 재시도와 실패 문구를 구현하세요. 승인·거절·중복 처리의 계약을 정의하세요. 전체 PlayerData 재동기화도 local pending 필드는 유지해야 합니다.
- 하단 ‘적용됨’은 서버 세션 반영 상태입니다. 영구 쓰기 확인 없이 ‘저장 완료’로 표시하지 마세요.
- 기존 자동/종료 저장을 이용하고 양방향 이동 전에 pending 승인 및 최신 데이터 flush를 보장하세요. saveNow의 진행 중 false와 실제 실패를 구분하여 기다림/재시도를 처리하고 실패를 무시하지 마세요. TeleportData는 영구 원본이 아닙니다.

### 초기화와 수명주기

LobbyInit.client.luau 및 Game의 실제 ClientBootstrap.client.luau에 연결하고 두 Place의 서버에서도 서비스 초기화를 확인하세요. init 중복 호출이 UI나 연결을 중복 생성하지 않아야 합니다. destroy/리스폰/Place 전환 시 연결, 드래그, 타이머, 인스턴스를 정리하세요. 설정 버튼이 다른 ScreenGui 토글 때문에 사라지지 않게 하세요.

## 검증과 완료 보고

기획서 9장의 수용 기준을 전부 확인하세요. 특히 다음을 빠뜨리지 마세요.

1. 기존 데이터 보정과 잘못된 네트워크 payload 거절, 다른 PlayerData 필드 보존.
2. 조절 중 골드 등 전체 데이터 갱신, 오래된 응답, 빠른 연속 변경, 0% 무음, 기본값 복원.
3. 휴대폰 가로/세로·패드·PC 에뮬레이터에서 비율, 실제 터치 크기, 안전 영역, HUD 겹침.
4. 터치 고착·모달 뒤 입력 전파·결과창 전환·중복 init.
5. 옵션 변경 후 재접속 및 로비↔게임 왕복 유지, 저장 중 이동과 실패 처리.
6. ReducedVFX에서 전투 판정과 필수 시각 정보 유지, 효과 복원.

기존 테스트 실행 방식을 먼저 확인하고 스키마·요청 검증·동기화 경합에는 의미 있는 회귀 검증을 추가하세요. Studio와 게시된 테스트 Experience가 필요한 검증은 실제 실행 가능할 때 수행하고, 불가능하면 미검증 항목을 명시하세요. 완료 보고에는 수정 파일, 주요 동작, 실행한 검증, 미검증 사항, Studio 수동 작업이 남았다면 정확한 절차를 적어주세요.
