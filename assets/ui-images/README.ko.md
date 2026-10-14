# Ghost Rush UI 에셋 납품 및 적용

2026-10-13. Mint #62EAD4 / Ghost Purple #765B9F.

## 2026-10-14 하단 HUD·오오라 적용 추가

최신 시안은 [로비 HUD v5](../../docs/assets/ui-mint-purple/01-Lobby-Hud-v5.png)와 [오오라 시스템](../../docs/assets/ui-mint-purple/09-Aura-System.png)이다. [디자인 문서](../../docs/GhostRush-UI-Mint-Purple-Design.ko.md)의 01·09절을 따른다.

- 하단 왼쪽 빠르게 걷기 버튼은 ItemIconUtil의 **10002**. ON/OFF는 배지·테두리로 구현한다.
- 오른쪽 오오라 버튼과 선택창은 **10018 공격력 / 10019 공격 속도 / 10020 피해 감소 / 10021 체력 재생**. 현재 종류에 맞는 아이콘과 공유 파워를 보여준다.
- 강화 비용은 **16 오오라 조각 / 1 골드**, 보조 기호는 **10050 닫기 / 10055 잠금 / 10057 체크**를 재사용한다.
- 타워 티어·8슬롯 덱·진행바·수치·표·상태 배지는 실제 UI로 구성한다. 기존 panel-9slice와 장식 이미지는 재사용 가능하다. 시안 속 글자와 아이콘을 잘라 새 에셋으로 만들지 않는다.
- 이번에는 검토용 전체 화면 시안 2장과 문서만 추가했다. 개별 아이콘·ItemDataSheet·런타임 아틀라스·게임 코드는 변경하지 않았다. 기존 업로드 안내는 그대로 적용한다.

## 제작 결과

- 아이템 아이콘 신규 **30종**, Id **10039~10068**. ItemDataSheet.xlsx와 txt 모두 반영했다.
- 기존 장식 아이템과 동일하게 NameKey/DescKey는 비우고 MinCount/MaxCount는 0이다. UI 그림 등록용이며 판매 상품이나 플레이어 소지품을 추가한 것이 아니다.
- 기존 원본 49종을 함께 비교했다. 금화·오브·티켓·덱·별·등급·속성·스탯은 기존 정체성과 의미색을 유지한다. 10014~10016은 원래 단색 변형이므로 보존한다.
- **10010 상점 아이콘만 재제작**했다. 영문 OPEN 간판을 제거하고 민트 조명으로 맞췄다. 이전 원본은 ../item-icons/archive/pre-mint-refresh/10010.png에 보관했다.
- 아이템 원본은 ../item-icons/source/{Id}.png, 전부 1024×1024 RGBA다. 10050~10068은 흰색 기호이며 UI의 ImageColor3로 색을 적용한다.
- 소환 메인 그림·패널·장식·연출 소재 **8종**은 source/에 있다. 상점 고해상도 그림은 item-icons/source 원본을 공유해 중복 보관하지 않는다.
- 일러스트·장식·연출 소재는 내장 image_gen으로 제작했다. 프롬프트는 production-prompts.json. 조작 기호와 9-slice 패널은 선명한 기하 형태를 위해 SVG로 제작하고 PNG로 변환했다. Robux는 제공된 SVG 원형을 보존했다.

## ID 배정

- 10039 소환 메뉴 / 10040 패스 메뉴 / 10041 유닛 조각 배지.
- 10042 골드 주머니 / 10043 골드 상자 / 10044 골드 금고 / 10045 골드 보물창고.
- 10046 오브 소량 팩 / 10047 오브 묶음 / 10048 오브 상자 / 10049 오브 보물함.
- 10050 닫기 / 10051 더하기 / 10052 왼쪽 / 10053 오른쪽 / 10054 아래 / 10055 잠금 / 10056 정보 / 10057 체크.
- 10058 일반 모드 검 / 10059 나이트 모드 달 / 10060 일일 달력 / 10061 선물 / 10062 왕관.
- 10063 설정 / 10064 음악 / 10065 스피커 / 10066 이펙트 / 10067 복원.
- 10068 Robux flat 기호.

기계 판독용 목록: ../item-icons/ui-icon-manifest.json. 이름 상수: Shared/Util/UIIconIds.luau.

## UI 원본 8종

- summon-portal-hero.png: 소환 메인 그림. 1536×1024 불투명 배경. 실제 유닛 모델·배경 월드를 대체하지 않는다.
- panel-9slice.png: 256×256. 바깥 모서리 투명, 내부 짙은 보라색 채움. SliceCenter = Rect.new(48,48,208,208), SliceScale = 1. 모서리는 유지하고 중앙과 변만 늘인다.
- ornament-cloud.png / ornament-ghost.png: 제목·패널 장식 2종. 투명 배경.
- summon-portal-ring.png / summon-glow.png / summon-sparkle.png / summon-card-back.png: 소환 연출 소재 4종. 투명 배경. 정지 소재이며 Tween·카드 뒤집기·타이밍 구현은 별도다.

## 아틀라스

- 기존 ItemIconAtlas_1.png 재생성: 79개 아이콘, 64px 셀·2px 패딩. 기존 49개 ID의 슬롯 위치는 변하지 않는다.
- ShopProducts_1.png: 골드 4종. ShopProducts_2.png: 오브 4종. 각 1024×1024 / 512px 셀 / 실제 그림 최대504px.
- UIArt_1.png: 구름·유령·카드 뒷면·포털 링. UIArt_2.png: 빛 번짐·반짝임. 각 1024×1024.
- SummonHero.png: 메인 그림의 1024px 페이지. 비율을 유지해 1016×677 영역에 배치한다.
- UIPanel.png: 256px 단독 페이지. 9-slice의 SliceCenter를 원본 기준으로 쓰기 위해 다른 그림과 섞지 않는다.

atlas/manifest.json과 Shared/Util/UIImageAtlasData.luau는 동일 좌표를 기록한다. scripts/pack-ui-images.py를 실행하면 함께 갱신된다. source 이미지 전체를 비율 유지로 축소하고 4px 이상 간격을 둔다. 일반 장식·상품은 Fit, 패널은 Slice로 사용한다.

아틀라스 공유는 텍스처 전환과 개별 이미지 로딩을 줄이기 위한 구조다. 실제 드로우콜 감소량은 ZIndex·클리핑·화면 구성에 따라 달라지므로 Studio에서 확인해야 한다. 큰 상점 그림을 60px 아이템 셀에서 확대하지 않는다.

## Studio에 적용할 단계

1. assets/item-icons/atlas/ItemIconAtlas_1.png를 업로드하고 ItemIconUtil.luau의 ATLAS_IMAGE_IDS[1]을 새 이미지 ID로 바꾼다. 현재 값은 이전 업로드 ID이며 신규 그림이 자동으로 올라가지는 않는다.
2. assets/ui-images/atlas/의 PNG 6장을 업로드한다. Shared/Util/UIImageAssetIds.luau에 파일명과 같은 키로 이미지 ID를 입력한다. 현재 0은 미업로드 상태이며 UIImageUtil.apply는 false를 반환한다.
3. 작은 아이콘은 기존 ItemIconUtil.apply(image, itemId)를 쓴다. 그림/가격 텍스트·버튼은 별개 UI로 구성한다. 새 메뉴를 실제 버튼에 연결하는 작업은 현재 UI 리디자인 단계에서 수행한다.
4. 큰 상품은 UIImageUtil.apply(image, 10042), 메인 그림은 UIImageUtil.apply(image, "summon-portal-hero"), 패널은 UIImageUtil.apply(image, "panel-9slice")로 적용한다. 먼저 image.BackgroundTransparency = 1로 설정한다.
5. 흰색 기호의 색은 ItemIconUtil.apply 이후 ImageColor3로 지정한다. 기본 apply가 흰색으로 초기화하므로 반대 순서로 하지 않는다.
6. 상점 배치는 상단 골드10042~10045, 하단 오브10046~10049. 상품 ID는 UI 그림 ID이며 Roblox Developer Product ID와 다르다.

재패킹: 아이템은 기존 scripts/pack-item-icons.ps1, 대형 UI는 scripts/pack-ui-images.py(Pillow). 기호/패널 SVG 재생성은 scripts/build-ui-symbols.mjs(Sharp). UI_NODE_MODULES에 사용할 node_modules 경로를 지정할 수 있다. 패커를 다시 실행해도 UIImageAssetIds.luau의 업로드 ID는 덮어쓰지 않는다.

## Robux

원본: [Robux 2019 Logo white.svg](https://commons.wikimedia.org/wiki/File:Robux_2019_Logo_white.svg), Roblox Corporation. 원본 SVG를 ../item-icons/vector/10068.svg에 보존했다.

사용자가 제공한 Robux Icon Usage and Guidelines v1.1.0.pdf의 flat 규칙을 적용한다. 게임 상품 가격용이므로 금색 구매 유도 그래픽으로 다시 그리지 않는다. 아이콘은 숫자 왼쪽, 가격 글자와 같은 색이며 간격은 가이드의 4pt 기준을 UI 배율에 맞춰 확보한다. 민트 버튼에서는 아이콘과 숫자를 모두 짙은 색으로 한다. 비율·방향·도형을 바꾸지 않고 아이콘 단독 구매 버튼을 만들지 않는다. 기호가 없을 때는 “49 Robux”처럼 숫자 뒤에 Robux를 쓴다.

공식 가이드는 최소16px 및 16px 전용 그림 사용을 설명한다. 이번 파일은 SVG 기반 일반 크기용이다. 16px 전용 공식 PNG를 임의 제작하지 않았으며, 여백을 제외한 실제 기호가16px 이상 보이도록 컨테이너는 최소24px 이상을 권장한다. 실제16px 기호가 필요하면 전용 공식 리소스를 별도로 적용한다.

Roblox 구현 참고: [ImageLabel](https://create.roblox.com/docs/reference/engine/classes/ImageLabel), [9-slice](https://create.roblox.com/docs/ui/9-slice).

## 검증 범위

기존 시트 값 보존, 신규 ID 연속성·중복·PNG 매핑, 알파 채널, 아틀라스 범위·겹침, 축소 미리보기, 패널 늘림 미리보기와 Lobby/Game Rojo 빌드를 확인한다. Roblox 업로드·심사·권한·실제 기기 표시 및 드로우콜 측정은 미실행이다.
