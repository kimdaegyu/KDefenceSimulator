# 속성 엘리멘탈 1001~1005 — Cursor 구현 요청

2026-10-21. 사용자의 지시에 따라 Codex는 전투 코드를 수정하지 않고 데이터·이미지·이 문서만 준비한다. 아래 동작은 Cursor에서 구현하고 Studio에서 검증한다.

## 목표

엘리멘탈은 타겟으로 돌진하는 일회성 유닛이다. 타겟 근처에서 작아지며 몸통으로 날아들고, 충돌 시 타겟 중심 반경 6에 피해·속성효과를 한 번 적용한 뒤 남은 HP를 모두 소진해 사라진다. 반복 공격과 투사체 발사는 하지 않는다.

## 준비된 데이터

- 1001: Unit1001.Name / Fire Elemental / 불 엘리멘탈 / Common / Fire. Damage 1853, Hp 400.
- 1002: Unit1002.Name / Water Elemental / 물 엘리멘탈 / Common / Water. Damage 926, Hp 800.
- 1003: Unit1003.Name / Lightning Elemental / 번개 엘리멘탈 / Common / Lightning. Damage 926, Hp 800.
- 1004: Unit1004.Name / Nature Elemental / 자연 엘리멘탈 / Rare / Nature. Damage 973, Hp 840.
- 1005: Unit1005.Name / Earth Elemental / 대지 엘리멘탈 / Rare / Earth. Damage 973, Hp 840.
- 공통: MoveType=Collision, RangeType=Melee, DamageType=TargetMulti, ProjectileDamageRange=6, AttackType=All, ReqEnergy=2, SummonUnitCount=1, Speed=25, Range=5, AggroRadius=10.
- AttackSpeed=1은 기존 스키마·UI의 0 나눗셈 등을 피하기 위한 호환 값이다. Collision의 실제 충돌 시점/피해량/공격 횟수는 이 값으로 결정하지 않는다. AttackIdleTime=0 유지.
- 기존 입력은 MoveType=Walk, RangeType=Collision이었다. Collision은 이동 타입에만 추가하며 RangeType에 추가하지 않는다. TargetMulti는 현재 로더가 요구하는 Melee를 사용한다.
- Damage·Hp는 1레벨 기준 저장값이다. 기존 StatValue 레벨 배율은 그대로 적용한다. Rare의 최초 획득 레벨은 기존 GradeDataSheet.MinLevel을 따른다.

## 테스트 스탯 산정 — 임시 가설

사용자가 1차 테스트값 입력을 승인했다. 영구 밸런스 확정값이 아니다.

- 충돌 피해 = round(200 × ReqEnergy / BattleRole / SummonUnitCount × AbilityValue/100 × 0.95 × 0.65 × 이동속도계수 × 1초).
- 이동속도계수 = max(0.75, 1 - 0.03 × max(0, Speed - 3)). Speed=25에서는 0.75.
- HP = round(2000 × ReqEnergy × BattleRole / SummonUnitCount × AbilityValue/100).
- 소환 비용 2·광역 반경 6 기준으로 재계산했다. 기존 산식에는 반경별 추가 보정이 없어 광역 반경 확대에 따른 별도 피해 보정은 적용하지 않는다.
- 전체 공격 0.95, 광역 0.65를 반영한다. Collision은 원거리 또는 Fly로 취급하지 않는다. 충돌 직전 부유 연출만으로 공중 스탯 보정을 추가하지 않는다.
- 2026-10-23 입력에 따라 Fire의 BattleRole=0.1, 나머지는 0.2를 적용했다. Fire는 피해가 높고 HP가 낮다. 속성 추가 보정은 기존 방침처럼 1.00.
- 1초분 피해는 반복 공격 유닛과의 강함 동등성을 의미하지 않는다. 일회성 광역 피해와 속성 적용의 가치를 Studio에서 검증한 뒤 Damage를 조정한다. AttackSpeed를 바꿔도 충돌 피해를 자동으로 다시 계산하지 않는다.

## 동작 요구사항

1. `Enums.MoveType` 타입·값 테이블·파서에 Collision을 등록한다. DataLoader의 허용값/오류 안내와 이동 타입을 열거하는 분기를 확인한다. 이름만 추가하고 실제 이동 분기를 빠뜨리지 않는다.
2. 기존 AttackType/진영/생존 판정을 이용해 공격 타겟을 선택한다. 원거리 사거리 Range=5에 들어왔다고 멈추거나 일반 공격을 시작하지 않는다. 타겟이 없을 때는 기존 전진/목표 탐색 정책을 사용하고, 적 타워까지 정상 도달하게 한다.
3. 접근 구간은 기존 지상 이동/다리 경로를 사용하되, 타겟 주변 공격 슬롯이나 겹침 방지 때문에 거리 2에 도달하지 못하는 상황을 해결한다. Collision은 돌진 대상에 대한 일반 공격 정지 거리·타워 standoff를 그대로 적용하지 않는다.
4. 접근 전환 거리 2는 지상 접근을 위한 XZ 중심 거리로 판정한다. 거리 2 이하에 들어오면 해당 타겟을 잠그고 부유·축소 구간으로 전환한다. 이후 `UpperTorso.Position`을 매 프레임 갱신하여 추적한다.
5. UpperTorso가 없으면 Torso → HumanoidRootPart → PrimaryPart → 모델 피벗/등록된 타겟 위치 순으로 대체점을 선택한다. 타워와 비표준 모델도 충돌 가능해야 한다.
6. 부유 중 이동은 3차원이며 충돌 판정은 위 대체점을 포함한 실제 목표점과의 3D 거리 0.1 이하이다. `min(이동거리, 남은거리)` 또는 선분 도달 판정으로 Speed=25/낮은 FPS에서도 목표점을 지나쳐 진동하지 않게 한다.
7. 모델의 원래 스케일을 저장하고 부유 진행에 맞춰 지속적으로 축소한다. 추천 구현값은 원래 스케일의 5% 하한이며, 이는 0 스케일 오류 방지용이다. 전체 모델/액세서리 비율을 함께 유지한다. 타겟 사망·제거로 접근을 취소하면 원래 크기를 복구하고 재탐색한다.
8. 서버가 충돌·피해·사망을 판정한다. 부유 구간에는 일반 지상 Y 보정, Fly 고정 고도, 접촉 밀침이 추적을 덮어쓰지 않게 한다. 모델 위치 동기화에서도 Collision을 움직이는 유닛으로 처리한다. 착지 대기로 영구 정지하지 않는지도 확인한다.
9. 기절 중에는 이동·부유 진행을 멈추고 슬로우 등 기존 상태 효과의 이동속도를 반영한다. 부유만으로 피격 면역이나 Fly 판정을 얻지 않는다. 일반 공격으로 충돌 전에 죽으면 폭발하지 않는다.

## 단발 광역 피해·속성 처리

- 피해 호출 **전에** 해당 인스턴스의 충돌 완료 플래그를 설정하여 같은 프레임·다음 프레임·중복 콜백 재진입을 차단한다.
- 충돌 시 타겟 중심의 반경은 UnitDataSheet.ProjectileDamageRange(현재 6)에서 읽는다. 일반 공격 탐색 Range와 혼동하지 않는다.
- 기존 TargetMulti와 동일한 적대/공격 가능 대상 판정 및 거리 규칙을 재사용한다. 광역 대상 목록을 스냅샷으로 수집하고 ID를 중복 제거한 뒤 각 대상에 한 번씩 적용한다. 주 타겟을 별도 타격하고 광역에서 다시 타격하지 않는다.
- 기존 CombatService의 Direct 피해·속성 상성·피해 감소·속성 면역·ElementPower·상태 효과 경로를 재사용한다. 속성효과를 별도로 한 번 더 호출하지 않는다.
- Fire 추가 피해, Water 슬로우, Lightning 스턴, Nature 약화, Earth 넉백은 기존 규칙을 따른다. 면역 대상에게는 효과가 안 걸리는 것이 정상이다.
- 광역 적용을 마친 뒤 자기 남은 HP만큼 자가 소모하고 HP=0/Dead/일반 제거 처리를 수행한다. 이 자가 소모에 방어·오오라 피해 감소·속성 보너스를 적용해 살아남거나 자기 속성을 발동시키면 안 된다.
- 시전자 제거 후에도 타겟에 이미 예약된 Fire 지연 피해와 상태 효과가 정상 유지되어야 한다. 사망 처리 중 타겟 제거 콜백으로 광역 순회가 깨지지 않게 한다.
- 공격자·타겟 식별 정보와 속성/효과 정보를 필요한 시점에 캡처한다. 제거된 Model을 지연 작업에서 다시 참조하지 않는다. 충돌 상태 캐시는 유닛 제거와 매치 종료 시 정리한다.
- 충돌 피해는 저장된 Damage 한 번이다. AttackSpeed, HitTime, 반복 공격 루프, 투사체 Impact로 피해가 추가 발생하지 않게 한다. 필요하면 UI에도 DPS 대신 '충돌 피해'를 표시한다.

## 확인할 코드 위치

- `src/ReplicatedStorage/Shared/Enums.luau`: MoveType 타입/상수/파서.
- `src/ReplicatedStorage/Shared/DataLoader.luau`: 이동 타입 검증. RangeType=Melee와 TargetMulti의 기존 검증은 유지.
- `src/ServerScriptService/Services/CombatService.luau`: stepUnit, 일반 공격 분기, applyMeleeDamage/Direct 경로, 접촉 밀침, 프레임 끝 모델 동기화, 제거 콜백.
- `src/ServerScriptService/Services/MovementService.luau`: 접근/경로/점유·충돌 회피.
- `src/ServerScriptService/Managers/UnitManager.luau`: 착지, 위치/방향 동기화, 모델 제거.
- `src/ServerScriptService/Services/ElementService.luau`: 이동 가능 타입 열거, 상태 효과, Fire 지연 피해의 시전자 사망 처리.
- 로비/인게임 소환 경로와 UI의 MoveType 열거·DPS 표시도 검색하여 누락을 확인한다.

## 이미지와 이름

- 포트레이트: `assets/unit-portraits/source/1001.png`~`1005.png`.
- 얼굴 아이콘: `assets/unit-icons/source/1001.png`~`1005.png`.
- 갱신 아틀라스: `assets/unit-portraits/atlas/UnitPortraitAtlas_3.png`, `assets/unit-icons/atlas/UnitIconAtlas_1.png`.
- 슬롯은 UnitModelDataSheet.Id 오름차순이며 기존 42종 뒤에 5종이 붙는다. 새 ID를 하드코딩한 별도 순서로 매핑하지 않는다.
- 초상화 1001~1005는 3번 아틀라스의 로컬 슬롯 10~14(0부터)이다. 기존 1·2번 아틀라스는 유지한다.
- `src/localization/KDefenceSimulator.csv`의 기존 Unit1001.Name~Unit1005.Name 자리표시자를 영어/한국어 이름으로 갱신한다. 동일 키를 중복 추가하지 않는다.
- PNG 갱신만으로 Roblox 서버 이미지가 바뀌지는 않는다. 변경된 아틀라스 2장을 Roblox에 업로드한 뒤 UnitPortraitUtil의 [3], UnitIconUtil의 [1]에 새 AssetId를 연결한다. 이 작업에서 임의의 AssetId를 입력하거나 기존 Luau 파일을 변경하지 않았다.

## 완료 판정

- 5종 모두 로비/인게임에서 소환되고 이름과 아이콘이 맞는다.
- 거리 2 전환, 연속 축소, UpperTorso 추적, 거리 0.1 충돌을 일반 유닛·Fly·타워·UpperTorso 없는 모델에서 확인한다.
- 30/60 FPS 및 큰 deltaTime에서 목표점을 통과하지 않고 한 번만 폭발한다.
- 반경 6 안/밖, 아군 제외, 주 타겟 중복 피격 없음, 다중 타겟 사망, 각 속성의 면역을 확인한다.
- 충돌 후 남은 HP가 0이 되고 공격자는 제거된다. Fire 지연 피해는 계속 적용된다.
- 접근 중 사망은 폭발하지 않는다. 접근 중 타겟 사망은 크기 복원/재탐색, 기절/슬로우는 정상 동작한다.
- 전투 일시정지·종료·재시작 때 이동/피해/상태 캐시가 남지 않는다.
- 기존 Walk/Fly/Fire, 근접/원거리/TargetMulti 유닛 동작에 회귀가 없다.

## 이미지 생성 기록

내장 imagegen으로 각 속성 포트레이트 1장씩 생성한 뒤, 각 원본을 참조해 얼굴 중심 아이콘을 만들었다. 공통 프롬프트는 'Ghost Rush용 정사각형 애니메이션풍 판타지 포트레이트, 귀엽고 사나운 비인간형 부유 정령, 큰 표정과 빛나는 눈, 작은 몸과 꼬리형 잔상, 속성에 맞는 어두운 배경, 작은 크기에서도 읽히는 얼굴, 글자·테두리·워터마크 없음'이다. 불은 주황·붉은 불꽃, 물은 청록·파란 물결, 번개는 황금색 전기·번개 볏, 자연은 녹색 잎·덩굴, 대지는 황토색 바위 볏을 지정했다. 아이콘은 '원본의 동일한 얼굴·눈 색·속성 재질·그림체를 유지하고 얼굴이 정사각형의 약 85%를 채우도록 확대, 몸통 최소화, 60px에서도 읽히게'로 요청했다.
