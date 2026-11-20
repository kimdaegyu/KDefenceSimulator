# Ghost Rush 현지화

`src/localization/KDefenceSimulator.csv`를 번역 원본으로 관리합니다.
영어는 `Source`, 번역은 `ko,ja,id,vi,th,hi,es` 열입니다.
`ja` 일본어, `id` 인도네시아어, `vi` 베트남어, `th` 태국어,
`hi` 힌디어, `es` 공통 스페인어입니다.

## 파일과 동기화

- 업로드/편집용 CSV: UTF-8 BOM.
- `KDefenceSimulator.rojo.csv`: 같은 내용의 UTF-8 no BOM. Game/Lobby에서 LocalizationService 아래 테이블로 로드합니다.
- `scripts/sync-localization.ps1`: 원본의 모든 언어 열을 보존해 Rojo CSV와 키 모듈을 갱신합니다.
- `KDefenceSimulator.generated.csv`: 원본 파일 잠금으로 동기화 실패 시 생성되는 복구용 파일입니다. 평소에는 원본 CSV를 사용합니다.

## 조회 우선순위

`Shared/Localization.luau`의 `getText`와 `getTextAsync`는 동일한 우선순위를 사용합니다.

1. 플레이어 언어에 해당하는 로컬 CSV 번역.
2. Roblox 번역(동기 함수에서는 미리 로드한 캐시).
3. 로컬 영어 Source, 이후 Roblox 영어 번역.
4. 번역 키 자체.

지역 코드가 있으면 해당 열을 먼저 찾고, 없으면 기본 언어 열을 찾습니다.
예: `ja-jp → ja`, `id-id → id`, `vi-vn → vi`, `th-th → th`,
`hi-in → hi`, `es-es/es-mx → es`, `ko-kr → ko`.
원본 언어는 Rojo 프로젝트 3개 모두 `en-us`로 명시했습니다.
언어가 변경되면 이전 언어의 클라우드 Translator 캐시를 사용하지 않습니다.
번역이 없는 언어/항목은 Roblox 번역으로 넘어갑니다.

클라이언트는 계정 `Player.LocaleId`보다 경험 언어를 우선합니다.
`GetTranslatorForPlayerAsync`가 돌려준 Translator의 `LocaleId`가 바뀌면
`Localization.onChanged`가 한 번 호출되고, 열려 있는 GUI는 그 언어로 문구만 다시 그립니다.
같은 연결을 언어가 바뀔 때마다 추가하지 않습니다. 닫혀 있는 화면은 다음에 열 때 같은 조회를 사용합니다.
`AutoLocalize`가 켜진 라벨에 이미 번역된 문구를 다시 넣지 않도록, 직접 넣는 글자는 `AutoLocalize`를 끕니다.

## 배포

1. 동기화 스크립트를 실행합니다.
2. Rojo로 Game과 Lobby를 동기화하고 각 Place를 게시합니다.
3. 대시보드의 지원 언어에 6개 언어를 추가하고 필요한 자동번역을 활성화합니다.
4. 테이블 관리에서 원본 CSV를 업로드합니다. 업로드는 로컬 파일 수정과 별도입니다.
5. Roblox 언어 설정을 바꾸어 튜토리얼, 덱, 속성 정보, 레이드, 상점을 확인합니다.

로컬 테이블에 있는 수동 번역이 클라우드보다 우선하므로, 대시보드에서만 번역을 고쳤다면
그 수정도 원본 CSV로 가져와 다시 게시해야 합니다.

## 검증

```powershell
./scripts/test-localization.ps1 -Luau <luau.exe 경로>
```

CSV의 번역 누락, 중복 키, 치환 변수, 문자 손상, Rojo 파일 일치를 검사하고
Luau 모의 환경에서 언어 선택, 클라우드 대체, 캐시 무효화, 클라이언트/서버 동작을 확인합니다.
실제 Roblox UI의 글꼴, 줄바꿈, 버튼 잘림은 Studio/Player에서 별도로 확인해야 합니다.
번역은 AI 초안이며 원어민 검수는 수행하지 않았습니다.
