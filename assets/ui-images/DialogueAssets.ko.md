# 진 다이얼로그 이미지

첫 번째 컨셉의 하얀 불꽃 유령, 보라 망토와 민트 안감으로 제작했습니다.

## 원본

표정 PNG는 모두 1024×1024 RGBA이며 배경은 투명합니다. 같은 정사각형 ImageLabel에 표시하고 `ScaleType=Fit`, `BackgroundTransparency=1`을 사용합니다.

- `source/jin-neutral.png`: Neutral — 편안한 기본 표정. 키 `jin-neutral`.
- `source/jin-concerned.png`: Concerned — 걱정하며 공감. 키 `jin-concerned`.
- `source/jin-curious.png`: Curious — 궁금함과 발견. 키 `jin-curious`.
- `source/jin-joyful.png`: Joyful — 기쁨과 축하. 키 `jin-joyful`.
- `source/dialogue-panel-9slice.png`: 256×256, 보라 바탕·민트 모서리 대화창. 키 `dialogue-panel-9slice`.

표정은 별도 일러스트이므로 미세한 실루엣 변화가 있습니다. 같은 위치에서 짧게 교체하고 확대·축소 연출을 중복 적용하지 않습니다. 이름·대사·다음/건너뛰기 버튼은 이미지에 포함하지 않았으며 실제 UI와 로컬키로 표시합니다.

## 아틀라스 연결

- `atlas/JinPortraits.png`: 1024×1024. 좌상 Neutral, 우상 Concerned, 좌하 Curious, 우하 Joyful. 각 영역 504×504, 각 셀 가장자리 4px 여백.
- `atlas/DialoguePanel.png`: 256×256 독립 페이지. `SliceCenter=Rect.new(48,48,208,208)`, `ScaleType=Slice`.
- 좌표는 `atlas/manifest.json` 및 `UIImageAtlasData.luau`에 등록되어 있습니다.
- Roblox에 위 두 페이지를 업로드한 다음 `UIImageAssetIds.luau`의 `JinPortraits`, `DialoguePanel`에 발급된 ID를 넣습니다. 현재 0은 미업로드 상태입니다.
- 기존 `UIImageUtil.apply(imageLabel, "jin-neutral")` / `UIImageUtil.apply(panel, "dialogue-panel-9slice")` 사용이 가능합니다. 실제 대화 UI의 연결은 별도 구현 작업입니다.

`DialogueLineDataSheet.Expression` 값을 위 네 키로 매핑합니다. 캐릭터와 대사는 서로 겹치지 않게 배치하고 대사 영역에는 좌우 최소 24px 여백을 둡니다. 표정은 동일한 AnchorPoint/Position/Size로 전환합니다.

## 재생성

`scripts/pack-dialogue-ui-images.py`를 Pillow 환경에서 실행하면 새 대화 페이지와 좌표만 갱신합니다. 기존 UI 페이지를 재생성하지 않습니다. 전체 `scripts/pack-ui-images.py`에도 대화 페이지 생성이 연결되어 있습니다.

패널의 편집 가능한 원본은 `vector/dialogue-panel-9slice.svg`입니다. 표정은 내장 image_gen으로 제작했고 생성 조건은 `jin-production-prompts.json`에 기록합니다.
