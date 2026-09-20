# Ghost Rush VFX 통합 결과

2026-09-20. 기존 Controller·CombatRemotes·투사체 이동/명중 구조를 확장했습니다. GPT Work의 xlsx와 txt는 수정하지 않았습니다.

## 최종 연결 구조

서버 CombatService/ProjectileService → 기존 CombatRemotes.WorldVFX의 Batch → VFXController → CombatVFXUtil(Impact/Area) 및 UnitFlashVFX(Hit).

기존 ProjectileVisualEvent → ProjectileVisualController → 기존 이동/회전 계산 + CombatVFXUtil(Core/Trail/Particle).

서버 StatusEffectService의 DebuffVFX 속성 → VFXController → UnitFlashVFX의 FIFO. 서버 AuraService의 AuraTypes 속성 → AuraEffectController → 머리 위 Attachment와 최대 4개 ParticleEmitter.

새 RemoteEvent나 중복 Manager는 추가하지 않았습니다. 피해·범위·명중 판정은 서버가 소유하며 Cosmetic 인스턴스는 클라이언트에서 생성합니다.

## 파일별 역할

신규 코드 및 검증 파일:

- `src/ReplicatedStorage/Shared/Data/VFXData.luau`: 9개 데이터시트 읽기, 형식·범위·참조·8속성 커버리지 검증.
- `src/ReplicatedStorage/Shared/Util/CombatVFXUtil.luau`: 파티클, Trail, Impact Burst, 실제 반경 Area, 품질, 인스턴스 풀과 수명 관리.
- `src/ReplicatedStorage/Shared/Util/UnitFlashVFX.luau`: 유닛당 Highlight 재사용, 일반 Hit 중복 무시, Debuff 우선순위, FIFO 및 실제 EndTime 기반 Pulse.
- `src/ReplicatedStorage/Shared/Tests/VFXTest.luau`: Studio 클라이언트 회귀 테스트와 100유닛/400 Aura 부하 시나리오.
- `scripts/validate-vfx.py`: xlsx/txt 대조 및 공식 Luau 실행기로 실제 모듈 로직 검증.
- `scripts/tests/vfx-engine-mock.luau`: 로컬 테스트용 엔진 어댑터.
- `scripts/tests/vfx-runtime-checks.luau`: Pulse 횟수, 품질, 풀 재사용/파괴, 유닛 식별자 재사용, 서버 만료, 잘못된 데이터 회귀 검증.
- `docs/VFX_Integration.md`: 구현 결과 및 Studio 확인 절차.

수정 파일:

- `Shared/Enums.luau`: 기존 작업에서 추가된 공용 ElementType/VFXQuality와 parser를 재사용.
- `Shared/ProjectileEnums.luau`: ProjectileElementType, DamageElement alias, ProjectileTrailStyle 및 관련 parser 제거. Shape/Move/Impact/Rotation 유지.
- `Shared/DataLoader.luau`: 이전 속성값을 공용 ElementType으로 변환. 구형 시트 컬럼은 입력 호환에만 사용.
- `Shared/Data/ProjectileData.luau`: 공용 ElementType 사용, TrailStyle/ImpactVfxKey 런타임 표현 제거.
- `Shared/Data/UnitData.luau`: 공용 ElementType 필드 사용.
- `Controllers/ProjectileVisualController.luau`: 기존 이동 유지, 데이터 기반 표현, 잔상 만료 후 풀 반환, Clear 처리.
- `Controllers/VFXController.luau`: 기존 WorldVFX 확장, 일괄 전투 이벤트, Debuff 스냅샷, Match End 정리.
- `Controllers/AuraEffectController.luau`: 기존 회전 Part/PointLight 표현을 머리 위 파티클로 교체. 로비 미리보기 유지.
- `ServerScriptService/Managers/UnitManager.luau`: 유닛 런타임 ElementType 및 모델 속성.
- `ServerScriptService/Services/CombatService.luau`: 서버 확정 Hit/Impact/Area 이벤트 묶음, 전투 종료/유닛 제거 시 상태 정리.
- `ServerScriptService/Services/ProjectileService.luau`: 피해/표현 속성 전달, 기존 스케줄러의 상태 만료 처리, Clear 전송.
- `ServerScriptService/Services/StatusEffectService.luau`: 명시적 지속시간을 받는 applyTimed/remove/getActive/clear API와 EndTime 복제.
- `ServerScriptService/Services/AuraService.luau`: 실제 적용된 AuraType만 변경 시 복제.
- `ServerScriptService/Services/UnitModelService.luau`: 풀 반환/획득 시 AuraTypes, DebuffVFX, ElementType 초기화.

`Shared`와 `Controllers`는 `src/ReplicatedStorage` 하위입니다. 삭제한 파일은 없습니다. 기존 GPT Work의 VFX xlsx/txt 9쌍과 사전·가이드·검증 문서·에셋 목록은 이번 구현에서 생성하거나 재설계한 자료가 아닙니다.

## Enum 및 Migration

ElementType은 None/Fire/Water/Lightning/Nature/Earth/Light/Dark, VFXQuality는 Low/Medium/High입니다.

DataLoader의 LEGACY_ELEMENTS와 parseElementType에서 Normal→None, Poison→Nature, Ice→Water로 변환합니다. Fire→Fire, Dark→Dark는 공용 parser로 그대로 통과합니다. 최종 런타임은 공용 값만 사용합니다. 기존 Unit 시트의 DamageElement는 읽기 호환용 컬럼명으로만 남았으며 런타임 Enum/필드는 제거했습니다. 구형 TrailStyle 컬럼은 읽지 않습니다.

## 데이터 연결

VFXData가 기존 CsvParser와 Rojo StringValue를 통해 다음 9개 `*DataSheet.txt`를 읽습니다: ElementVFX, ParticleVFX, ProjectileVFX, ImpactVFX, AreaVFX, UnitFlashVFX, AuraVFX, AuraVFXBinding, VFXQuality.

AuraBinding은 HealthRegen→Nature, DamageReduction→Water, AttackBonus→Fire, AttackSpeedBonus→Light입니다. Aura의 기존 Gameplay와 AuraData 색상은 유지합니다. Unit의 속성 미지정 기본값은 None이며, 투사체 시트의 표현 속성과 피해 속성을 임의로 동일시하지 않습니다.

## 성능 및 정리

- 클라이언트 VFX, Impact/시작 효과는 Emit 기반 Burst, 파티클 속성은 생성/품질 변경 시 설정.
- 투사체는 기존 하나의 RenderStepped, Highlight는 하나의 공용 스케줄러, Aura 상태는 공용 0.1초 간격 검사. 유닛/투사체마다 Heartbeat를 만들지 않음.
- ParticleEmitter/Impact/Area 풀은 각 유휴 최대 64개, 투사체는 Shape별 유휴 최대 128개. 지속 방출 최대 512개, 동시 Burst 최대 64개.
- 먼 거리의 신규 파티클 방출은 250 studs 기준으로 생략. 이 검사는 방출 시작 시점 기준이며 카메라 이동 시 자동 재활성화 정책은 별도 튜닝 대상.
- Low는 터치 기기 기본값. Rate/Burst 배율을 적용하며 Trail/Area/Highlight는 유지.
- 유닛 InstanceId 변경 시 이전 Flash/Aura를 제거. 파티클 잔상 종료 전에 풀이 재사용되지 않도록 처리. 지연 반환 중 부모가 파괴된 Emitter는 재활용하지 않음.
- 전투 종료 시 전투 효과와 풀을 정리. 다음 매치에도 사용되는 Controller 연결은 유지하고 destroy()에서 해제.

## 자동 검증 결과

- Rojo `default.project.json` 빌드 성공.
- src 및 places의 Luau 128개 문법 컴파일 성공.
- VFXTest 53개 검사 성공, 추가 런타임 회귀 검사 성공.
- VFX xlsx/txt 9종 79행 일치, 빈 TextureAssetId 셀 40개 확인.
- git diff --check 통과.

로컬 엔진 모형은 실제 Roblox 렌더링/네트워크 복제/모바일 프레임 성능을 검증하지 않습니다. 전체 Roblox 타입 검증과 Studio 실기 테스트는 아직 수행하지 않았습니다. 기존 투사체 이동·판정 계산은 유지했으며 아래 Studio 회귀 절차로 실 동작을 확인해야 합니다.

## 데이터가 더 필요한 항목

8개 속성 모두에 대해 다음 텍스처가 비어 있습니다:

- ParticleVFX: 각 속성의 `_Projectile`, `_Burst`, `_Aura` 24개. 투사체 Particle/Impact Burst/Area Burst/Debuff 시작 Burst/Aura Particle은 텍스처 등록 전 방출 생략.
- ProjectileVFX: TrailTextureAssetId 8개. 기본 무텍스처 Trail로 표시.
- AreaVFX: GroundTextureAssetId 8개. 색상 원판으로 표시.

기존 `Shared/Table/VFX_AssetChecklist.csv`를 참고해 Roblox 텍스처를 등록하고 원본 시트의 정식 내보내기 흐름으로 반영해야 합니다. 이번 코드 작업에서 xlsx는 수정하지 않았습니다.

현재 기존 Debuff Gameplay는 적용 로그만 기록하며 효과별 지속시간 데이터가 없습니다. 따라서 기존 apply()를 임의의 Slow/Poison 효과로 바꾸지 않았습니다. 실제 Gameplay가 지속시간을 결정한 시점에 applyTimed(targetId, statusEffectId, attackerId, element, duration)를 호출해야 전투에서 Debuff VFX가 활성화됩니다. 이 API가 이동속도 감소/지속 피해 자체를 구현하는 것은 아닙니다.

## Roblox Studio 확인 순서

1. Rojo로 동기화하고 Game 플레이를 시작합니다. Output에서 데이터/require 오류가 없는지 확인합니다.
2. Client Command Bar에서 `require(game.ReplicatedStorage.Shared.Tests.VFXTest).run()`을 실행합니다. 53 checks passed를 확인합니다.
3. Server Command Bar에서 `require(game.ServerScriptService.Services.ProjectileTestService).runAll()`을 실행합니다. 기존 화살/Orb/AoE/표적 제거/동시 100발 시나리오와 HP 변화를 확인합니다. Bolt 및 Homing 설정도 별도로 확인합니다.
4. 살아 있는 유닛의 실제 InstanceId를 확인한 후 Server에서 아래를 실행합니다. Water가 2초 먼저 표시되고 Dark는 남은 0.5초만 표시되는지 확인합니다. 일반 공격을 동시에 받아도 Debuff 색상이 유지되어야 합니다.

```lua
local status = require(game.ServerScriptService.Services.StatusEffectService)
local unitId = 123 -- 현재 살아 있는 유닛 InstanceId로 교체
status.applyTimed(unitId, "VFXWaterTest", 0, "Water", 2)
task.wait(0.5)
status.applyTimed(unitId, "VFXDarkTest", 0, "Dark", 2)
```

5. duration을 1.3으로 바꾸어 0.5+0.5+0.3초 Pulse를 확인합니다. status.remove(unitId, 반환된ID)로 조기 제거도 확인합니다.
6. 실제 Aura 범위 출입에 따라 AuraTypes가 바뀌는지 확인합니다. 텍스처 등록 후 머리 위 최대 4개 방출과 제거를 확인합니다.
7. Client에서 `require(game.ReplicatedStorage.Shared.Tests.VFXTest).stress(100)`을 실행합니다. 100유닛/400 Aura 슬롯/100투사체 표현/Impact/Area/FIFO를 생성하며 10초 뒤 자동 정리합니다. 텍스처가 비어 있으면 실제 파티클 GPU 부하는 측정할 수 없습니다.
8. Client에서 `require(game.ReplicatedStorage.Controllers.VFXController).setQuality("Low")`를 실행한 뒤 Medium/High와 비교합니다. Trail/범위/Highlight 가독성과 모바일 프레임 시간을 확인합니다.
9. 유닛 사망·빠른 재소환·Match End를 반복합니다. 이전 Highlight/Aura가 새 유닛에 남지 않는지, ClientCombatVFX 잔상과 활성 투사체가 정리되는지 확인합니다.
