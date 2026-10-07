# 속성 상태 띠 아틀라스 제작 요청

대상: GhostRush 전투 유닛 체력바 아래의 지속 상태 표시.  
납품물: 투명 배경 PNG 한 장. 코드는 이 이미지를 아직 읽지 않으며, 지금 화면의 사각·물결·꺾인 도형을 이 그림으로 교체하기 위한 원본이다.

화면에서 상태 줄 높이는 8px, 일반 유닛 줄 폭은 72px, 타워 줄 폭은 96px이다. 원본은 그 크기보다 크게 그려 축소한다. 맵마다 다른 색 버전은 만들지 않는다.

## 파일

| 항목 | 값 |
| --- | --- |
| 파일 이름 | `ElementStatusRibbonAtlas.png` |
| 형식 | PNG, 알파 포함, sRGB |
| 시트 크기 | 512×64px |
| 셀 크기 | 64×32px |
| 배치 | 가로 6칸, 세로 2칸. 사용한 영역은 왼쪽 384×64px |
| 오른쪽 128px | x=384~511, 완전히 투명 |
| 셀 안쪽 여백 | 각 셀 가장자리에서 2px. 문양은 그 안에 둔다 |
| 배경 | 셀 안도 투명. 어두운 바탕과 외곽선은 UI가 그린다 |

칸 순서는 고정이다. 숫자를 그림 안에 넣지 않는다.

| 위치 | x | y | 내용 |
| --- | ---: | ---: | --- |
| 1행 1열 | 0 | 0 | Fire 1단계 |
| 1행 2열 | 64 | 0 | Fire 2단계 |
| 1행 3열 | 128 | 0 | Fire 3단계 |
| 1행 4열 | 192 | 0 | Fire 4단계 |
| 1행 5열 | 256 | 0 | Fire 5단계 |
| 1행 6열 | 320 | 0 | Water |
| 2행 1열 | 0 | 32 | Dark 1단계 |
| 2행 2열 | 64 | 32 | Dark 2단계 |
| 2행 3열 | 128 | 32 | Dark 3단계 |
| 2행 4열 | 192 | 32 | Dark 4단계 |
| 2행 5열 | 256 | 32 | Dark 5단계 |
| 2행 6열 | 320 | 32 | Nature |

## 색

| 상태 | RGB | 용도 |
| --- | --- | --- |
| Fire | 255, 107, 40 `#FF6B28` | 밝은 칸 |
| Dark | 169, 121, 219 `#A979DB` | 밝은 칸 |
| Water | 69, 207, 255 `#45CFFF` | 물결 전체 |
| Nature | 214, 230, 92 `#D6E65C` | 꺾인 줄기 전체 |
| 흐린 칸 | 같은 색, 불투명도 38% | Fire·Dark의 아직 차지 않은 칸 |
| 외곽 | 28, 26, 22 `#1C1A16` | 문양 가장자리 1px |

흐린 칸의 38%는 불투명도다. 투명도 62%로 만들지 않는다.

## 문양

Fire와 Dark는 다섯 칸이 한 셀에 모두 들어 있다. 단계가 오르면 왼쪽부터 밝은 칸이 늘어난다. 1단계는 왼쪽 1칸만 밝고 오른쪽 4칸은 흐리다. 5단계는 다섯 칸이 모두 밝다. 빈 칸을 지워서 줄 길이를 바꾸지 않는다.

칸 위치는 모든 단계에서 같다. 셀 원점 기준 8×8px, 칸 간격 4px, 가로 시작 4px, 세로 시작은 1행 기준 12px, 2행 기준 44px.

- Fire: 모서리가 약간 둥근 사각형. 불꽃 사진, 입자, 불똥을 그리지 않는다.
- Dark: 같은 칸 크기 안의 마름모. 사각형을 45도 돌린 형태이며, 칸 밖으로 나가지 않는다.
- Water: 셀 가운데의 가로 물결 세 줄. 길이는 대략 36px, 24px, 36px, 두께 3px. 고리, 원, 얼음 감옥을 그리지 않는다.
- Nature: 셀 가운데에서 아래로 한 번 꺾이는 굵은 줄기. 복잡한 잎, 덩굴 다발, 회복용 밝은 초록, 갈색을 그리지 않는다.

선 굵기와 모서리 느낌은 12칸이 한 세트로 보이게 맞춘다. 유령, 저주, 마력 분위기의 단순한 문양이다. 글로우, 그라데이션, 그림자, 점멸 프레임, 글자, 숫자는 넣지 않는다.

## 확인할 것

- 시트는 512×64px이고, x=384 이후는 투명하다.
- 12칸의 위치와 순서가 위 표와 같다.
- Fire 3단계는 왼쪽 3칸만 밝고, 나머지 2칸은 같은 자리에 흐르게 남아 있다. Dark도 같다.
- Water와 Nature는 색을 빼도 가로 물결과 아래로 꺾인 줄기로 구분된다.
- 셀 경계와 문양이 이웃 셀로 넘어가지 않는다.

## 이미지 생성에 붙일 요청

아래 블록만 복사해서 전달한다.

```text
Create one game UI sprite atlas PNG, 512 by 64 pixels, sRGB, transparent background.

Use only the left 384 by 64 pixels. Keep x=384 through 511 fully transparent. No grid lines, labels, numbers, letters, glow, gradient, shadow, or extra frames.

Cells are 64 by 32. Row 1 at y=0, row 2 at y=32. Columns at x=0, 64, 128, 192, 256, 320.

Row 1 left to right: Fire stage 1, 2, 3, 4, 5, then one Water symbol.
Row 2 left to right: Dark stage 1, 2, 3, 4, 5, then one Nature symbol.

Keep a 2px empty margin inside every cell.

Fire and Dark each show exactly five marks in fixed positions. Mark size 8 by 8 px. Horizontal gaps 4 px. First mark starts 4 px from the cell's left edge. Vertical start is 12 px in row 1 and 44 px in row 2. Do not remove empty marks or change spacing between stages.

Fire marks are slightly rounded squares, color #FF6B28. Dark marks are diamonds made from squares rotated 45 degrees, contained inside the same 8 by 8 boxes, color #A979DB. Stage N has the left N marks fully opaque and the remaining marks at 38% opacity in the same color. Stage 5 has all five opaque. Add a 1px #1C1A16 outline.

Water, centered in its cell: three horizontal rounded bars, about 36, 24, and 36 px wide and 3 px thick, color #45CFFF, 1px #1C1A16 outline. It is a wave, not a ring or circle.

Nature, centered in its cell: one thick two-segment stem that bends downward, color #D6E65C, 1px #1C1A16 outline. It is not leaves, vines, a plus sign, or a heal sparkle.

Style: flat, crisp, ghost-curse magic UI icons, same stroke weight across all 12 cells. Pixel edges stay inside their own cells.
```
