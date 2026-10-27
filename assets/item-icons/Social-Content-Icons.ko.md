# 파티·랭킹·콘텐츠 아이콘 추가

2026-10-27. ID 10071~10078. ItemDataSheet.xlsx와 런타임 txt를 함께 갱신했다.

- 10071 Player: 플레이어 / 1인 플레이
- 10072 Party: 파티 / 협동
- 10073 Ranking: 랭킹 트로피
- 10074 ElementDungeon: 속성 던전
- 10075 EndlessBattlefield: 무한의 전장
- 10076 Raid: 레이드
- 10077 PartyLeader: 파티장 깃발
- 10078 Leave: 나가기

원본은 `source/{Id}.png`, 모두 1024×1024 RGBA 투명 배경이다. 10071·10072·10077·10078은 기존 단색 UI 기호 체계를 확장한 SVG 원본을 vector/에 함께 보관한다. 흰색 기호의 색은 ItemIconUtil.apply 이후 ImageColor3로 지정한다. 나머지 4개는 내장 image_gen으로 제작했다. 최종 프롬프트는 social-content-generation.json에 기록했다.

UI 전용 등록 항목이므로 NameKey/DescKey는 비우고 MinCount/MaxCount는 0이다. 소지품·입장권·판매 상품을 추가하지 않았다. UIIconIds와 ui-icon-manifest.json에 신규 항목을 등록했다.

## 아틀라스

scripts/pack-item-icons.ps1로 ItemIconAtlas_1.png를 갱신했다. 1024×1024, 셀 64×64, 내부 이미지 60×60, 여백 2px를 유지한다. 기존 81개 셀은 이전 아틀라스와 픽셀 단위로 동일하다. 전체 89개 아이콘이다.

신규 슬롯은 0-based 81~88, 행 5 / 열 1~8이다. 각 이미지 시작 좌표는 (66,322), (130,322), (194,322), (258,322), (322,322), (386,322), (450,322), (514,322)이다. 런타임은 기존 ItemData의 정렬된 ID 순서로 계산한다.

## 게임 반영

1. 갱신한 atlas/ItemIconAtlas_1.png를 Roblox에 업로드한다.
2. src/ReplicatedStorage/Shared/Util/ItemIconUtil.luau의 ATLAS_IMAGE_IDS[1]을 새 AssetId로 교체한다. 이번 로컬 작업에서는 기존 업로드 ID를 그대로 보존했다.
3. ItemIconUtil.apply(image, UIIconIds.Party) 등으로 사용한다.
4. Studio에서 권한·이미지 로딩·실제 표시를 확인한다. 업로드와 Studio 실행은 이번 작업에 포함되지 않았다.

## 검증

- 기존 시트 81개 레코드 값 보존, 신규 ID 중복 없음, xlsx/txt 전체 값 일치.
- 신규 8종의 크기·RGBA·투명 알파 및 아틀라스 셀 존재 확인.
- 기존 81개 셀 픽셀 동일 확인.
- previews/UI-Icons-10071-10078.png에서 원본 축소와 아틀라스 실제 60px 표시를 검토했다.
