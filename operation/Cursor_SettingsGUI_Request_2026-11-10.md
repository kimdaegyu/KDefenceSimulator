# 설정 GUI 중앙 배치 및 UserId 복사 기능 — Cursor 작업 요청

## 목표

Ghost Rush의 설정 GUI 하단에 로그인한 플레이어의 UserId와 Copy 버튼을 추가해 주세요. 모바일에서 설정 창이 왼쪽에 붙고 스크롤이 생기는 현상을 해결하여 지원하는 모든 해상도에서 안전 영역 중앙에 전체 설정 창이 보이게 해 주세요. 이번 요청서는 구현 지시이며 게임 코드는 아직 변경하지 않았습니다.

## 확인된 현재 구조와 원인

- `src/ReplicatedStorage/Shared/SettingsRules.luau`: 기본 패널은 360×376입니다. `computeScale()`에서 필요한 배율이 `SCROLL_SCALE=0.82`보다 작으면 배율을 0.82로 고정하고 scroll=true를 반환합니다.
- `src/ReplicatedStorage/Controllers/SettingsUIController.luau`의 `applyLayout()`: scroll=true일 때 스크롤을 활성화하고 패널 AnchorPoint=(0,0), Position=(12,12)로 바꿉니다. 작은 화면에서 좌측 배치되는 원인이 되는 분기입니다.
- `src/ReplicatedStorage/Controllers/SettingsUIBuilder.luau`: 패널, 탭, 스크롤 컨테이너 및 하단 버튼을 생성합니다.
- 설정 UI는 Lobby와 Game이 공유하므로 두 Place에서 검증해야 합니다. Game의 나가기 버튼과 확인창도 고려해 주세요.

## 1. UserId 표시

- 하단 공통 영역에 `UserId: 3278423173` 형태의 한 줄과 오른쪽 `Copy` 버튼을 배치합니다. 예시 숫자를 하드코딩하지 말고 `tostring(Players.LocalPlayer.UserId)`를 사용합니다.
- Username/DisplayName이나 운영툴의 테스트 대상 UserId가 아니라 현재 접속한 플레이어 본인의 Roblox UserId입니다.
- 숫자에 천 단위 쉼표, 반올림, 지수 표기, 말줄임표를 적용하지 않습니다. ID 전체를 볼 수 있어야 합니다.
- Sound/Display 어느 탭에서도 같은 하단 영역을 보여 줍니다. 기존 Defaults/Applied/나가기 영역과 겹치지 않게 별도 행을 확보합니다.
- 조회를 위한 추가 Remote나 DataStore 호출은 필요하지 않습니다. ID 표시는 계정 변경/입력 기능이 아닙니다.

## 2. Copy 버튼의 실제 동작

공식 TextBox는 텍스트 선택과 사용자의 복사 동작을 지원합니다. 일반 경험 스크립트에서 사용할 수 있는 OS 클립보드 직접 쓰기 API가 확인되지 않은 상태에서 원클릭 복사 성공을 가정하지 마세요.

- `setclipboard` 같은 비공식 함수, 실행기 전용 함수, Studio/플러그인 전용 API를 사용하지 않습니다.
- Copy 버튼을 누르면 ID만 들어 있는 선택 가능한 TextBox에 포커스를 주고 전체 ID를 선택합니다. 설정 창을 여는 순간에는 포커스를 주지 않아 모바일 키보드가 자동으로 뜨지 않게 합니다.
- `ClearTextOnFocus=false`, `MultiLine=false`를 사용합니다. `CaptureFocus()`, `SelectionStart`, `CursorPosition`을 활용하되 실제 Player에서 동작을 검증합니다.
- PC 안내: Windows는 'Ctrl+C로 복사하세요', macOS는 '⌘C로 복사하세요'. 모바일 안내: 'ID를 길게 눌러 복사하세요'. 터치 기기의 기본 선택/복사 메뉴 동작은 Android와 iOS 실기기에서 확인합니다.
- TextEditable=false 상태에서 선택/복사가 제대로 작동하는지 먼저 확인합니다. 플랫폼에서 편집 가능한 TextBox가 필요하면 입력이 계정 데이터에 반영되지 않게 하고 선택 과정에 방해되지 않는 시점에 원래 ID를 복원합니다. Text 변경 이벤트마다 무조건 덮어써서 선택을 깨뜨리지 않습니다.
- 선택만 된 상태를 'Copied!' 또는 '복사 완료'라고 표시하지 않습니다. 복사 성공 여부를 알 수 없다면 안내 문구만 표시합니다.
- 닫을 때 포커스를 해제하고 키보드와 복사 안내를 정리합니다. TextBox의 포커스와 게임 입력 차단이 충돌하지 않게 합니다.
- 복사 모드에서 모바일 키보드가 열릴 경우 ID와 안내가 가려지지 않도록 작은 복사용 패널로 전환하거나 가용 영역 안에 재배치합니다. 복사 모드를 종료하면 중앙 설정 창으로 복원합니다.
- 실제 Roblox Player에서 다른 입력창에 붙여넣어 숫자만 정확히 복사되는지 검증합니다. Studio에서 선택되었다는 사실만으로 완료 판정하지 않습니다.

## 3. 중앙 정렬 및 스크롤 제거

- 화면이 작다는 이유로 좌상단 배치로 전환하는 기존 분기를 제거합니다. 패널은 항상 안전 영역 부모 기준 `AnchorPoint=Vector2.new(0.5,0.5)`, `Position=UDim2.fromScale(0.5,0.5)`를 유지합니다.
- 노치·홈 인디케이터·Roblox 상단 UI를 고려하는 기존 ScreenInsets/SafeRoot 정책을 기준으로 실제 사용 가능한 크기를 계산합니다. 이미 inset이 적용된 SafeRoot에 inset을 다시 빼지 않습니다.
- 가능하면 스크롤 컨테이너를 일반 Frame으로 교체합니다. 기존 참조 때문에 유지한다면 ScrollingEnabled=false, ScrollBarThickness=0, CanvasPosition=Vector2.zero로 처리하고 CanvasSize/AutomaticCanvasSize로 불필요한 영역이 생기지 않게 합니다. 단순히 스크롤바만 숨기거나 내용만 잘라내는 해결은 금지합니다.
- 최종 배율은 추가된 UserId 행을 포함한 실제 패널 크기를 기준으로 계산합니다.

```lua
-- 레이아웃 모드를 선택한 후 계산합니다. availableWidth/Height는 safeRoot의 유효 크기입니다.
local scale = math.min(
    preferredScale,
    (availableWidth - marginX * 2) / designWidth,
    (availableHeight - marginY * 2) / designHeight
)
```

- fit 배율보다 큰 최소 배율로 clamp하여 다시 화면을 넘치게 만들지 않습니다. 크기가 아직 0인 초기 프레임은 계산을 보류하고 AbsoluteSize 변경 시 다시 계산합니다.
- UIScale은 패널 한 단계에서 적용하며 부모·자식에 중복 적용하지 않습니다. 상단 HUD의 설정 버튼 배율과 팝업 배율은 분리해 기존 HUD 배치가 바뀌지 않게 합니다.
- 창 크기 변경, 화면 회전, SafeRoot.AbsoluteSize 변경 및 CurrentCamera 교체에 대응합니다. 재오픈/리스폰 시 이벤트 연결이 중복되지 않게 합니다.

## 4. 작은 화면 전용 배치

스크롤 없이 모든 기능을 유지하려면 패널 높이만 늘리거나 일괄 축소하는 방식만으로는 부족합니다. 모바일 가로 화면에서는 먼저 밀도를 조정해 주세요.

- 일반 화면: 제목 → Daily Reset → Sound/Display 탭 → 선택 탭의 옵션 → Defaults/상태/나가기 → UserId·Copy.
- 높이가 낮고 가로 여유가 있는 화면: 패널 폭을 활용하고 제목/리셋 정보와 옵션 카드의 여백을 줄입니다. Sound의 두 옵션은 필요하면 좌우 2열로 배치하고 Display 항목도 같은 가용 크기 기준으로 재배치합니다.
- UserId·Copy 행, 닫기, 기존 설정 항목을 화면 밖으로 밀거나 숨기지 않습니다.
- 글자는 읽을 수 있는 크기를 유지하고 터치 버튼은 가급적 44px 이상의 실제 입력 영역을 확보합니다. 입력 영역을 넓힐 경우 인접 버튼/슬라이더와 겹치지 않게 합니다.
- 좁고 긴 화면에서는 1열 배치를 사용하고 긴 번역 문구는 적절히 줄바꿈합니다. 해상도별 하드코딩 위치를 계속 추가하기보다 안전 영역의 폭·높이·종횡비로 모드를 선택합니다.
- 극단적으로 작은 임의 창 크기까지 가독성과 모든 터치 크기를 동시에 보장한다고 주장하지 않습니다. 아래 검증 범위에서 스크롤 없이 전체 조작이 가능한 것을 완료 기준으로 하고, 한계가 남는 크기는 보고합니다.

## 5. 기존 동작 유지 및 번역

- 음악/효과음 슬라이더, Display 토글, Defaults, 저장 상태, Game의 나가기/확인창 동작을 유지합니다.
- 설정 창이 열려 있을 때 기존 배치·소환·카메라 입력 차단 정책을 유지하고 닫으면 해제합니다. 설정창으로 전투가 정지되게 바꾸지 않습니다.
- 새 레이아웃에서 슬라이더 노브의 기존 고정 폭 계산(`264 - 24`)도 확인하여 실제 트랙 폭과 좌표에 맞게 수정합니다. 모바일 터치와 UIScale 적용 후 0%, 50%, 100% 위치가 정확해야 합니다.
- `KDefenceSimulator.csv`에 UserId 라벨, Copy, PC/모바일 복사 안내용 키를 추가하고 기존 번역 파이프라인으로 반영합니다. 공통 키가 있으면 재사용합니다. ID 숫자는 번역하지 않습니다.

## 6. 검증 및 완료 보고

- PC: 1920×1080, 2560×1440, 1280×720, 800×600.
- 모바일 가로: 667×375, 844×390, 915×412 및 첨부 이미지와 같은 노치가 있는 기기. 크기는 UI 가용 뷰포트 기준으로 확인하고 물리 픽셀과 혼동하지 않습니다.
- 세로 지원 시: 375×667, 390×844. 태블릿: 1024×768. 키보드가 열린 복사 모드는 별도 확인합니다.
- 모든 기준 크기에서 안전 영역 중앙 배치, 스크롤 없음, 창 외부 잘림 없음, 모든 버튼/슬라이더와 UserId 행 접근 가능.
- Sound/Display 탭, Lobby/Game, 나가기 확인창, 긴 번역, 창 크기 변경, 재오픈 및 리스폰을 확인합니다.
- PC/Android/iOS Player에서 UserId 전체 선택·복사·붙여넣기를 확인하고 검증하지 못한 플랫폼은 명시합니다.
- 변경 파일, 기존 좌측 배치 원인과 수정 내용, 해상도별 검증 결과, 모바일 스크린샷을 보고해 주세요. 원클릭 OS 클립보드 복사를 구현했다고 허위로 보고하지 않습니다.

## 공식 참고 문서

- TextBox 선택/복사: https://create.roblox.com/docs/reference/engine/classes/TextBox
- SelectionStart: https://create.roblox.com/docs/reference/engine/classes/TextBox/SelectionStart
- KeyboardService는 경험 스크립트용 멤버를 노출하지 않음: https://create.roblox.com/docs/reference/engine/classes/KeyboardService
