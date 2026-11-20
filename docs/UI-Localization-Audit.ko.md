# UI Localization Audit

Studio Play 안에서만 동작하는 개발용 검사기입니다. 라이브 서버는 검사 모듈을 불러오지 않고, 플레이어 언어나 저장 데이터는 바꾸지 않습니다. 검사는 PlayerGui를 고치지 않습니다. 안전한 수정은 Rojo가 관리하는 소스에만 반영합니다.

## 실행

1. Rojo로 Lobby 또는 Game Place를 Studio에 동기화합니다.
2. Play를 누릅니다. Output에 `Ctrl+Shift+U` 안내가 한 줄 나옵니다.
3. `Ctrl+Shift+U`로 오른쪽 위 패널을 엽니다. F6, F7, F8은 그대로 둡니다.

명령 막대에서도 같은 함수를 호출할 수 있습니다.

```lua
_G.UILocalizationAudit.scanVisible()
_G.UILocalizationAudit.scanAll()
_G.UILocalizationAudit.checkTranslations()
_G.UILocalizationAudit.preview("pt-BR")
_G.UILocalizationAudit.previewAll()
_G.UILocalizationAudit.rescan()
_G.UILocalizationAudit.clear()
_G.UILocalizationAudit.printReport()
_G.UILocalizationAudit.fixPlan()
```

패널이 닫혀 있어도 명령은 동작합니다. 검사는 버튼을 누를 때만 돌고, 매 프레임 순회하지 않습니다. 경험 언어가 바뀌면 상태 줄에 안내가 나오고, Rescan은 그 언어로 다시 측정합니다.

## 버튼

| 버튼 | 하는 일 |
|---|---|
| Scan visible | 지금 보이는 GUI만 측정합니다. 닫힌 팝업은 통과로 치지 않고 Not Tested로 남깁니다. |
| Scan all states | 등록된 화면을 하나씩 열고 측정한 뒤, 가능하면 원래 화면으로 되돌립니다. CSV 번역도 함께 검사합니다. |
| Check translations | 화면 없이 번역 표만 검사합니다. |
| Preview locale | 입력한 언어의 번역을 보이는 글자에 잠깐 넣고 측정한 다음 원래 문구로 되돌립니다. |
| Preview all languages | 지금 화면을 지원 언어마다 미리 보고 되돌립니다. |
| Rescan | 직전 검사를 다시 실행합니다. Device Simulator에서 기기를 바꾼 뒤에 사용합니다. |
| Clear | 메모리의 결과만 지웁니다. |
| Print report | 마지막 결과를 Output에 다시 찍습니다. |
| Generate fix plan | 마지막 진단을 SAFE, REVIEW, MANUAL 로 나눈 수정안을 Output에 찍습니다. Play 중 PlayerGui는 바꾸지 않습니다. |

언어 코드는 CSV 열에서 읽습니다. 포르투갈어(브라질) 열은 `pt`이고, 플레이어 로케일은 `pt-br`입니다. 보고서에는 `pt-BR`로 표시합니다. 열을 추가하면 검사 코드를 고치지 않아도 대상에 포함됩니다.

## 해상도

Studio가 기기 화면을 대신 바꾸지는 못합니다. Device Simulator에서 기기를 고른 뒤 Rescan 합니다.

| 기기 | 해상도 |
|---|---|
| PC | 1920×1080 |
| 노트북 | 1366×768 |
| 태블릿 | 1024×768 |
| 모바일 | 390×844 |
| 소형 모바일 | 360×640 |

목록에 없는 크기도 측정합니다. 해상도 칸에는 실제 뷰포트가 들어갑니다. 모바일 프리셋과 맞으면 안전 영역 침범도 경고합니다.

Player Emulator에서 로케일을 바꾸면 그 언어의 실제 문구로 Scan all states를 돌릴 수 있습니다. Preview는 에뮬레이터를 바꾸지 못하는 경우를 위한 임시 적용입니다. 키와 문구가 유일하게 대응되거나, 문구 뒤에 숫자만 붙은 경우에만 바꿉니다.

## 화면 범위

Lobby에서 자동으로 여는 화면은 기본 HUD, 유닛·덱, 소환, Your Pass, 파티, 설정, 공지, 스테이지 선택, 속성 던전, 상점, 업적, 아우라, 칭호입니다. 다른 로비 유저가 있으면 프로필도 엽니다. 친구 초대는 상대가 필요해서 Not Tested로 남습니다.

Game에서 자동으로 여는 화면은 기본 HUD, 일시정지·설정, 승리 결과, 패배 결과입니다. 결과 창을 열 때 결과 효과음이 납니다. 재도전과 다음 스테이지 버튼은 그 결과 창 안에서 측정합니다. 레이드 이어하기 투표는 해당 상황이 필요해서 Not Tested로 남습니다.

자동으로 열지 못한 화면은 통과가 아닙니다. 그 화면을 직접 연 뒤 Scan visible을 실행합니다.

## 결과

Output에 사람용 보고서와 JSON이 같이 나옵니다.

```text
--- UILocalizationAudit JSON BEGIN ---
{ ... }
--- UILocalizationAudit JSON END ---
```

심각도는 ERROR, WARNING, INFO, NOT_TESTED 입니다. 같은 경로·언어·해상도·유형의 문제는 한 번만 나옵니다. 식별자는 `ULA-`로 시작하므로, 고친 뒤 Rescan 하면 이전 검사와 비교해 새로 생긴 문제와 사라진 문제를 표시합니다.

로비 타워티어, 머리 위 칭호, 스테이지 이름판의 자동 배치 수정은 되돌렸습니다. 게임 UI는 검진 전의 크기와 계층을 씁니다. 타워티어 문구와 숫자는 다시 `LevelLabel` 하나에 있고, 그 버튼을 누르면 설명 팝업이 열립니다. 진단 도구는 화면을 수정하지 않습니다.

좌측 메뉴 문구는 `Localization.bind`로 경험 언어가 바뀐 뒤에 다시 그립니다. 언어를 알기 전에 영어 폴백을 먼저 쓰지 않습니다.

## 자동 수정

진단 JSON을 `UILocalizationAutoFix.plan`이 읽습니다. Studio의 Generate fix plan은 수정안만 출력합니다. 소스 반영은 이 저장소에서 합니다.

| 안전도 | 처리 |
|---|---|
| SAFE | 여유 폭이 있는 타워티어 문구처럼, 대상 파일과 수정 범위가 분명한 항목입니다. 소스에 반영한 뒤 다시 진단합니다. |
| REVIEW | 스테이지 이름, 화면 밖, 글자가 너무 작음, 불확실한 겹침입니다. 수정안만 보고하고 적용하지 않습니다. |
| MANUAL | 번역문 수정, 원본 경로를 알 수 없는 항목, 열지 못한 화면입니다. 적용하지 않습니다. |

SAFE라도 다시 진단하기 전에는 성공으로 기록하지 않습니다. 다시 진단하지 않으면 `PENDING_VALIDATION`입니다. 화면 확인, 지원 언어, PC·모바일 해상도, 게임 동작 중 하나라도 확인하지 않았으면 역시 `PENDING_VALIDATION`입니다. 글자 크기가 12px 미만이 되거나 기존보다 2px를 넘겨 줄어들면 그 수정만 `FAILED_ROLLED_BACK`입니다. 기존 오류가 남거나 새 오류가 생겨도 그 수정 단위만 되돌립니다. 한 항목은 두 번까지 다시 시도합니다. 기존에 좌표로 놓인 UI에는 `UIListLayout`을 자동으로 넣지 않습니다. 부모와 자식, 장식, 아이콘 안의 숫자, `BillboardGui`, `SurfaceGui`, `allowOverlap`으로 등록한 겹침은 오류로 보지 않습니다. 이 도구는 스크린샷을 찍지 않으므로, Studio에서 같은 언어와 해상도로 보기 전에는 시각 검증을 완료로 적지 않습니다.

## 로컬 검증

Studio 밖에서는 진단 계산만 확인합니다.

```powershell
powershell -File scripts/tests/run-ui-localization-audit.ps1 -Luau $env:TEMP\luau-cli\luau.exe
```

## 이후 GUI를 만들 때

- 번역이 길어질 수 있는 문구는 고정 Offset 너비에 두지 않습니다.
- 가로로 늘어나야 하는 문구는 글자 폭을 측정해 칸을 정합니다. `AutomaticSize`가 끝난 뒤에 이웃 좌표를 읽으면 겹칩니다.
- 줄바꿈이 가능한 설명만 `TextWrapped`를 켭니다.
- `TextScaled`를 쓰면 `UITextSizeConstraint.MinTextSize`를 화면에서 12px 이상으로 둡니다.
- 숫자 배지와 문구는 서로 침범하지 않게 `UIPadding`과 간격을 둡니다.
- 화면 가장자리는 `SafeHudPlacement`와 DeviceSafeInsets 안에 둡니다.
- 장식 이미지는 이름에 Shadow, Glow, Decor, Ornament, Ghost처럼 역할을 드러냅니다. 검사기는 이런 장식을 겹침 오류로 보지 않습니다.
