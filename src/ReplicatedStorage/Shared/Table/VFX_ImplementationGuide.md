# Ghost Rush VFX 데이터시트 완료 보고 및 구현 계약

작성일: 2026-09-20. 이번 결과물은 데이터 설계와 초기 튜닝이다. 기존 XLSX/TXT/Luau는 수정하지 않았다. 신규 데이터는 현재 런타임에 자동 적용되지 않으며 아래 Loader 및 Controller 전환이 필요하다.

## A. 기존 데이터 분석

기존 15개 XLSX를 전부 확인했다. Achievement, Area, AreaStage, AreaSummon, Aura, AuraPower, Grade, Item, Pass, Projectile, Reward, TowerTier, Unit, UnitLevel, UnitModel이다. 주요 원본은 Projectile 10행, Aura 4행, AuraPower 50행, Unit 12행이다. 별도 Damage/Combat/Debuff XLSX는 없고 전투 수치는 UnitDataSheet에 있다. StatusEffectService는 적용 기록을 남기는 골격이며 실제 만료시간 기반 Debuff 시스템은 아직 구현되어 있지 않다.

- 파일은 기능별 `*DataSheet.xlsx`, 내부는 모두 `Sheet1` 하나다. 1행은 Header이고 설명행·제목행 없이 바로 데이터가 이어진다.
- `scripts/sync-data.ps1`는 **첫 번째 Sheet만** 읽어 동명의 UTF-8 CSV 형식 `.txt`를 만든다. Rojo StringValue를 DataLoader/CsvParser가 읽는다. 따라서 다중 Sheet 통합 파일을 만들지 않았다.
- 컬럼은 대체로 PascalCase이다. 기존 예외는 `ProjectileID`, `AccessoryIDs`, `Anim_*`, `Reward.desc`다. 신규 필드는 `Id`, `ParticlePresetId`, `ColorHex`처럼 기존 일반 규칙을 따랐다.
- 숫자 Id가 일반적이나 Aura/Grade는 Enum 문자열 Id, UnitLevel은 Level PK다. AreaSummon은 Id 반복 그룹이며 Pass는 Id와 StepId 조합을 사용한다. 모든 기존 Id가 단독 유일키라고 가정하면 안 된다.
- 참조는 Unit.ProjectileID → Projectile.Id, AreaStage.AreaId → Area.Id처럼 값으로 연결한다. 신규 VFX는 Aura의 문자열 Id 선례를 따라 **Id 자체가 ElementType**이다. 같은 값의 Id/ElementType 두 열을 중복 저장하지 않았다.
- Enum은 대소문자를 구별하는 문자열이며 각 parse 함수로 검증한다. 색은 Aura/Grade의 `#RRGGBB` 문자열이다. NameKey/DescKey는 `Aura.AttackBonus.Name`, `Aura.AttackBonus.Desc` 같은 점 구분 Localization 키다. 신규 VFX는 UI 문구가 없으므로 Localization 키를 만들지 않았다.
- 숫자는 실제 숫자 셀이다. Asset 및 참조 Id 계열에는 텍스트 서식이 사용되며 동기화 스크립트는 따옴표로 보존한다. 큰 AssetId는 신규 파일에서 반드시 텍스트로 입력한다.
- 기존 15개 XLSX에 Boolean 셀/명시적 Boolean 컬럼은 없어 기존 Boolean 규칙을 단정할 수 없다. 신규 TrailEnabled는 숫자 **0/1**을 채택한다. Luau에서 `value == 1`로 변환한다. 숫자 0은 Luau에서 truthy이므로 직접 조건문에 넣지 않는다.
- 기존 필수 숫자는 누락 시 오류, 선택 문자열은 빈 값/NULL/NONE을 nil 처리한다. Unit DamageElement 누락은 Normal 기본값이다. 기존 `parseOptionalString`을 신규 ElementType에 쓰면 **None이 소실**되므로 금지한다.
- 기존 스타일은 맑은 고딕 11pt, 굵은 무채색 Header, 무채색 일반 셀, 병합/필터/고정틀 없음이다. 신규 파일은 이를 유지하고 긴 Header 너비와 1행 고정만 추가했다. 값/단위/동작 설명은 별도 데이터 사전에 둔다.

## B. 생성 결과와 참조 관계

아래 9개 XLSX와 각각 대응하는 TXT를 생성했다. 모두 Sheet1이며 79개 데이터 행이다. TXT는 신규 파일만 생성했고, 기존 전체 동기화 스크립트를 실행해 원본을 재작성하지 않았다.

- **ElementDataSheet**: 8행. PK Id = ElementType. 공통 ColorHex/AccentColorHex의 단일 원천.
- **ParticleVFXDataSheet**: 24행. PK Id = `{Element}_Projectile`, `{Element}_Burst`, `{Element}_Aura`. ElementType FK → ElementDataSheet.Id. 이름 접미사는 데이터 키일 뿐 신규 Enum이 아니다.
- **ProjectileVFXDataSheet**: 8행. PK/FK Id → ElementDataSheet.Id. ParticlePresetId → ParticleVFX.Id. Core 재질/투명도, Rate, Trail 표현.
- **ImpactVFXDataSheet**: 8행. PK/FK Id → ElementDataSheet.Id. ParticlePresetId → ParticleVFX.Id. 짧은 Burst 개수.
- **AreaVFXDataSheet**: 8행. PK/FK Id → ElementDataSheet.Id. ParticlePresetId → ParticleVFX.Id. Ground 표현과 중심 Burst. Radius 컬럼 없음.
- **UnitFlashVFXDataSheet**: 8행. PK/FK Id → ElementDataSheet.Id. StartBurstPresetId → ParticleVFX.Id. Hit/Debuff가 같은 Highlight 색/투명도를 공유한다.
- **AuraVFXDataSheet**: 8행. PK/FK Id → ElementDataSheet.Id. ParticlePresetId → ParticleVFX.Id. 속성별 Aura Rate와 Attachment 높이.
- **AuraVFXBindingDataSheet**: 4행. PK/FK Id → 기존 AuraDataSheet.Id. ElementType FK → AuraVFX.Id. Gameplay AuraType을 그대로 유지한다.
- **VFXQualityDataSheet**: 3행. PK Id = Low/Medium/High. Rate/Burst 배율만 저장한다.

모든 필드의 형식과 단위는 `VFX_DataDictionary.md`에 있다. PK 중복, 참조 무결성, Enum, 범위와 Min/Max를 로드 시에도 검증한다. FK가 없어졌거나 다른 Element의 Particle을 참조하면 로드 오류다. Excel 드롭다운만으로 FK 검증을 대체하지 않는다.

중복 제거: 색을 Element에 모으고 Impact/Area/Debuff는 속성별 Burst Particle 프리셋 하나를 재사용한다. 각 기능에는 개수만 둔다. Core/Trail/Ground의 기본색은 Element.ColorHex이고 Particle은 ColorHex → AccentColorHex의 ColorSequence다. Highlight Fill은 ColorHex, Outline은 AccentColorHex다. 별도 VFX 선택 Enum, Motion Enum, Burst/Continuous Enum은 추가하지 않았다. Motion은 실제 Particle 수치와 Texture로 표현한다.

## C. Enum과 현재 코드 상태

`Shared/Enums.luau`에는 이미 아래 type, 값 테이블, parse 함수가 존재한다. **재추가하지 말고 기존 정의를 사용한다.**

- ElementType: None, Fire, Water, Lightning, Nature, Earth, Light, Dark.
- VFXQuality: Low, Medium, High.

ProjectileEnums에서 유지할 타입은 ProjectileShapeType(None/Arrow/Orb/Bolt), ProjectileMoveType(Linear/Arc/Homing), ProjectileImpactMode(Target/Position/Raycast), ProjectileRotationMode(FaceVelocity/FaceTarget/Fixed/Spin)이다.

최종 제거 대상은 ProjectileElementType, DamageElement alias, ProjectileTrailStyle 및 해당 값 테이블/VALID 맵/parse 함수다. 기존 사용처를 전환한 뒤 삭제한다. CoreMaterial은 Roblox의 기존 Enum.Material 문자열이며 신규 게임 Enum이 아니다.

## D. 실제 Migration 대상

ProjectileDataSheet.xlsx 및 .txt의 ElementType은 다음과 같다. 이번에는 원본을 변경하지 않았다.

- Normal → None: Id **1, 5, 9**.
- Poison → Nature: Id **2**.
- Fire → Fire: Id **3, 6, 10**.
- Ice → Water: Id **4, 7**.
- Dark → Dark: Id **8**.

모든 Projectile Id, Key는 유지한다. `Arrow_Poison`, `Arrow_Ice`, `Orb_Normal` 등은 안정적인 Key이므로 문자열 안의 단어까지 치환하지 않는다. ProjectileData.LEGACY_KEY_MAP의 Arrow/Fireball/Bomb/Bullet 호환 매핑도 유지한다.

TrailStyle은 Line 5행(Id 1,2,3,4,9), Glow 5행(Id 5,6,7,8,10)이다. 값을 신규 시트로 복사하지 않는다. 최종 Projectile 스키마에서 TrailStyle을 제거하고 `ProjectileVFX[ElementType]`의 TrailEnabled/Texture/Lifetime/Transparency/Width/LightEmission을 사용한다. 따라서 동일 Element의 Arrow와 Orb는 같은 Trail 표현을 공유한다. 모양별 이동·회전·Scale은 기존 Projectile에 남긴다.

ImpactVfxKey는 현재 10행 모두 빈 값이다. 현재 visual 종료 코드가 이 값이 있을 때만 VFXController.playAtPosition을 호출하므로 전환 후 `ImpactVFX[ElementType]` 조회로 바꾼다. 종료 사유가 실제 명중일 때만 표시하고 취소/풀 회수/수명 만료는 명중으로 취급하지 않는다. 타워 파괴 등 기존 VFXController 효과는 유지한다.

UnitDataSheet에는 **DamageElement 컬럼 자체가 없다**. DataLoader/UnitData 타입만 존재해 현재 전 Unit이 Normal을 기본값으로 받는다. 향후 Unit.ElementType을 추가할 때 호환 초기값은 전부 None이다. Projectile 시각의 Fire/Dark를 자동으로 Unit의 전투 속성으로 복사하면 게임플레이 의미가 바뀐다. 102의 Dark Projectile, 107/108의 Fire Projectile처럼 기존 시각과 전투 속성이 다른 사례는 디자이너가 별도로 확정해야 한다. 공용 Enum을 사용한다는 것과 모든 시스템 값이 항상 같다는 것은 다르다.

Damage/Debuff payload에는 공용 ElementType을 명시한다. Debuff의 효과 종류와 속성은 분리한다. Poison/Ice라는 효과 이름이나 StatusEffectId 자체를 일괄 변경하지 않는다. 기존 값 변환은 **속성 필드에만** 적용한다.

Aura 초기 제안 매핑: HealthRegen → Nature, DamageReduction → Water, AttackBonus → Fire, AttackSpeedBonus → Light. 사용자 확정 게임 디자인으로 간주하지 않는다. Aura Id, NameKey, DescKey, OpenPower, AuraPower 수치/Radius는 원본만 읽는다. Aura Particle의 색은 기존 **AuraData.ColorHex를 시작/끝 동일 색으로 주입**하여 UI와의 일관성을 보존한다. Aura Binding의 ElementType은 Texture/Motion 프리셋을 선택한다. 이 색상 override는 Aura에만 적용한다.

## E. Texture Asset 제작 목록과 빈 값 계약

총 **40개 Asset 셀**이 미정이며 모두 빈 값이다. 임의 숫자나 가짜 rbxassetid는 없다. `VFX_AssetChecklist.csv`에 파일/Id/컬럼별 40개 항목과 디자인 방향을 기록했다. 이 CSV는 `*Sheet.csv`가 아니므로 기존 동기화 스크립트의 자동 변환 대상이 아니다.

- ParticleVFXDataSheet.ParticleTextureAssetId: 8속성 × Projectile/Burst/Aura = 24개. Burst 하나는 Impact, Area, Debuff Start에서 공용 사용한다.
- ProjectileVFXDataSheet.TrailTextureAssetId: 8개. 빈 값은 무텍스처 Trail로 그린다.
- AreaVFXDataSheet.GroundTextureAssetId: 8개. 빈 값은 동일 반경의 단색 원형 지면으로 대체한다.

Particle Texture가 비었으면 해당 emitter를 Enabled=false, Rate=0으로 두고 Emit도 생략한다. 이 상태에서도 Core/Trail/Ground/Highlight는 유지한다. Asset 입력 후에야 Texture/Shape에 의한 속성 구별이 완성된다. 실제 업로드 파일은 게임 소유자의 권한과 콘텐츠 접근성을 Studio에서 확인해야 한다.

색·모양·움직임 디자인:

- None: 흰색/회색, Dust/Impact, 짧은 수명과 넓은 Burst 확산.
- Fire: 주황/붉은 Flame·Ember 형태, 양의 Y 가속과 좌우 스프라이트 회전으로 상승하는 인상.
- Water: 파랑/시안 Droplet·Ripple, 낮은 회전과 높은 Burst Drag, 커지는 Burst Size로 부드럽게 확산. Ice 변형은 같은 Water의 후속 프리셋으로 추가 가능.
- Lightning: 노랑/연청색 Spark·꺾인 Arc 형태, 0.10~0.20초 짧은 Particle과 넓은 방출각으로 빠르게 점멸하는 인상.
- Nature: 녹색 Leaf·Spore, 55~95deg/s 회전과 느린 상승. Poison 변형도 Nature 프리셋 안에서 다룬다.
- Earth: 갈색 Rock Fragment·Dust, -8stud/s² 가속과 작은 발광. 실제 지면 충돌/튕김은 ParticleEmitter로 보장하지 않으며 무겁게 퍼지고 떨어지는 표현을 사용한다.
- Light: 흰색/금색 Star·Rune, 작은 회전과 상승, Burst 방사 확산.
- Dark: 보라색/검은 실루엣 Wisp·Spiral, 100~160deg/s 스프라이트 회전과 상승. 검정 영역은 Texture artwork로 표현한다.

RotSpeed는 입자 그림 자체 회전이며 실제 3D 궤도 회전이나 난류가 아니다. Aura는 회전하는 그림이 위로 이동하는 방식이다. 머리 주위를 도는 실제 공전이 필요하다면 현재의 Attachment 1개/매 프레임 위치 수정 금지 조건과 별도로 요구사항을 조정해야 한다. Flame 흔들림, Lightning의 전기 모양, Dark 소용돌이 인상은 Texture 모양과 랜덤 Rotation/Speed의 조합이며 현재 빈 Texture 상태에서 완성된 효과라고 볼 수 없다.

## F. 모바일 초기 튜닝과 품질

High 기준 Projectile Rate 5~8/s, Trail 0.10~0.18초/폭 0.18stud→0, Impact Burst 4~6개, Area Burst 6~10개, Debuff Start 2~3개, Aura Rate 2/s, Aura Lifetime 0.5~0.8초다. Highlight Fill 투명도는 일반 Hit 0.55, Debuff 0.65, Outline 0.4다.

Low 배율은 0.5, Medium은 0.7, High는 1이다. 최종 Rate = baseRate × 배율. Burst는 base=0이면 0, 양수면 `max(1, floor(base * multiplier + 0.5))`. Rate는 정수로 반올림하지 않는다. Low에서도 Trail/Ground/Highlight를 끄지 않는다. Lifetime/폭/시간에는 품질 배율을 적용하지 않는다. 새 emitter 대여 시 현재 품질을 적용하고, 품질 변경 시 활성 연속 emitter들의 Rate만 한 번 갱신한다.

100유닛이 각각 Aura 4개를 표시하면 High에서 800 particles/s, 평균 수명 0.65초 기준 약 520개가 동시에 존재할 수 있다. Low는 약 260개다. 이는 추정치이며 GPU overdraw, 화면상 크기, Texture, 동시 Projectile 수에 따라 비용이 달라진다. 기본 Rate만으로 모바일 성능을 보장하지 않는다.

실기기에서 100+ 유닛, 4 Aura/유닛, 집중 사격, 동시 AoE 상황의 프레임 시간/메모리/overdraw를 측정한다. ParticleRate, BurstCount, Lifetime, TrailLifetime/Width, Highlight 투명도, Aura Rate/Lifetime을 우선 조정한다. 전역 emitter/particle 예산과 거리·화면 밖 cosmetic 입자 생략을 구현하되 중요한 Trail/Ground/Highlight의 판독성을 유지한다. 성능 제한 수치는 기기 측정 후 결정한다.

## G. Codex 구현 계약

### Loader 및 조회

1. DataLoader.DATA_INSTANCES에 신규 9개 StringValue를 등록하고 각 load 함수를 추가하거나 별도 VFXDataLoader 모듈을 만든다. 기존 XLSX→TXT→StringValue→CsvParser 흐름을 유지한다.
2. VFXData는 `Element`, `Particle`, `Projectile`, `Impact`, `Area`, `UnitFlash`, `Aura`, `AuraBinding`, `Quality` 사전으로 분리한다. 예: `Projectile[Enums.ElementType.Fire]` → ParticlePresetId → `Particle[id]`. 사전 키는 문자열이며 숫자 parseId를 쓰지 않는다.
3. ElementType/Quality는 Enums의 기존 parse 함수로 엄격 검증한다. 알 수 없는 문자열을 None으로 조용히 치환하지 않는다. None은 정상 값이며 빈 값과 다르다. 숫자는 유한값/범위/Min≤Max 검증, 색은 `^#[0-9A-Fa-f]{6}$`, Asset은 빈 값 또는 숫자 문자열만 허용한다.
4. Asset은 숫자로 변환하지 않고 원문 문자열을 보존한 채 사용 시 `rbxassetid://`를 붙인다. 빈 Asset만 nil을 허용한다. 나머지 필드는 필수다. 0은 명시적인 값이고 빈 셀을 0으로 바꾸지 않는다.
5. Particle는 Lifetime/Speed/Rotation/RotSpeed를 NumberRange, Size/Transparency를 t=0/1 NumberSequence로 생성한다. Element 색상은 ColorSequence로 변환한다. Acceleration=(0,Y,0), SpreadAngle=(X,Y), Drag/LightEmission은 대응 속성에 할당한다.
6. 고정 구현 기본값: Particle EmissionDirection=Top, Orientation=FacingCamera, LightInfluence=0, VelocityInheritance=0, LockedToPart=false, Brightness=1, WindAffectsDrag=false, TimeScale=1, Flipbook 비활성. Attachment 방출이므로 불필요한 Shape 선택 컬럼을 만들지 않았다. Attachment 축은 월드 위쪽 기준으로 생성/설정한다. 모양은 Texture가 담당한다. 매 프레임 Particle 속성을 다시 쓰지 않는다.
7. Burst emitter는 항상 Enabled=false, Rate=0이며 필요한 이벤트에서만 Emit 한다. Projectile/Aura emitter만 각각의 Rate로 연속 방출한다. 풀에서 대여할 때 모든 관련 상태를 초기화하여 이전 역할의 Rate/Color/Texture가 남지 않게 한다.

### Projectile / Impact / Area

`ProjectileData.luau`와 DataLoader.loadProjectileRows에서 Element 타입을 Enums.ElementType으로 교체한다. ShapeType/MoveType/ImpactMode/RotationMode/DefaultSpeed/ArcHeight/Scale/MaxLifeTime/Id/Key는 유지한다. Homing 등 현재 동작의 구현 범위는 변경하지 않는다.

`ProjectileVisualController.applyElementStyle`의 하드코딩 색/TrailStyle 분기를 VFXData 조회로 교체한다. CoreColor=Element.ColorHex, Material/Transparency는 ProjectileVFX를 적용한다. Particle Attachment 1개 및 Trail용 Attachment 2개를 템플릿/풀에 확보한다. `TrailWidthStart/End`는 실제 stud 단위다. Attachment 간격=TrailWidthStart×visualScale, WidthScale=NumberSequence(1, TrailWidthEnd/TrailWidthStart). 시작 폭 0이면 Trail을 비활성화하여 0 나눗셈을 막는다. Trail.TextureMode=Stretch, FaceCamera=true. 기존 Template 크기/Scale과 폭 배율을 두 번 곱하지 않는다.

`ProjectileService`의 ImpactContext 및 `ProjectileRemote`의 spawn/impact 데이터에 필요 시 ElementType/실제 Damage Radius/명중 위치를 전달한다. Projectile 이동은 기존 구조를 유지하고 일반 Hit/Area는 서버에서 확정된 피해 이벤트로 클라이언트에 알린다. 클라이언트 예상 도착과 서버 확정 명중을 모두 표시하지 않도록 InstanceId/이벤트 Id로 중복을 제거한다.

Ground 지름은 **실제 Damage Radius × 2 × scale**이다. 현재 StartScale/EndScale 모두 1이라 끝까지 피해 범위와 일치한다. Radius≤0이면 Area는 생략한다. Damage 중심에서 지면을 구하고 법선에 정렬한 얇은 원형 효과를 약 0.03stud 띄워 z-fighting을 피한다. Texture가 있으면 pooled 지면 quad 위 SurfaceGui/ImageLabel의 Image를 사용하고, 없으면 수평 얇은 원통으로 원형을 표시한다. BillboardGui처럼 카메라를 향하도록 만들지 않는다. Duration 동안 Transparency를 tween하고 중심 Attachment에서 Burst 한 번만 Emit 한다. Ground 수명과 Particle 수명은 별도로 회수한다. VFX Radius를 Unit/Projectile의 장식 Scale로 늘리지 않는다.

### Hit / Debuff 상태 처리

Unit마다 재사용 Highlight 하나. Adornee=Unit Model, DepthMode=Occluded. 일반 Hit는 None 행을 읽어 즉시 보이고 FlashDuration=0.5초 동안 완전히 투명해지는 단발 tween을 한다. 이미 Hit가 켜졌으면 신규 Hit는 무시한다. Debuff가 도착하면 Hit tween을 취소하고 Debuff를 즉시 우선 표시한다. Debuff 중 받은 일반 Hit를 큐에 저장하지 않는다.

Debuff 이벤트 계약은 TargetId, EffectInstanceId, ElementType, AppliedAt, EndTime이며 서버 시간 기준이다. 효과 종류/중첩/재적용 규칙은 gameplay가 결정하고 VFX는 EndTime을 수정하지 않는다. 타이브레이크는 수신 순서/안정적 event sequence로 정한다.

- 도착 시 만료되지 않은 인스턴스를 적용 순서 FIFO에 넣는다. 큐의 앞에서 EndTime≤now 항목을 계속 버린다.
- 최초 실제 화면 표시 시에만 StartBurst를 1회 Emit하고 해당 EffectInstanceId에 표시 이력을 남긴다. 대기 중 만료되면 Burst도 없다. 같은 Element의 독립 EffectInstanceId는 별도 효과이고, 같은 Id의 갱신은 순서를 바꾸거나 Burst를 반복하지 않는다.
- Pulse 시작 시 남은 시간 r=EndTime−now. 표시 길이는 `min(FlashDuration, PulseInterval, r)`. 기본 두 값은 0.5초다. 시작 Fill/Outline 투명도에서 1까지 tween한다. 다음 Pulse는 직전 시작+PulseInterval에서 예약한다.
- 2.0초 즉시 표시: t=0,0.5,1.0,1.5에서 4회. 1.3초: t=0,0.5,1.0에서 3회이며 마지막 0.3초. 늦게 수신한 이벤트는 EndTime-now만 표시한다.
- Water가 t=0에 2초, Dark가 t=0.5에 3초라면 Water 종료 t=2 이후 Dark는 EndTime=3.5까지 **1.5초만** 표시한다. Dark가 대기 중 t=1.5에 만료됐다면 출력하지 않는다.
- 조기 해제/Unit 사망/Despawn 시 활성 tween을 취소하고 큐 및 Highlight를 정리한다. 만료 callback이 풀 재사용 객체를 건드리지 않도록 generation token 또는 EffectInstanceId로 검증한다.
- 중앙 scheduler/만료 큐 하나로 처리하고 Unit마다 Heartbeat를 만들지 않는다.

### Aura / Pool 전환

AuraData.Id → AuraBinding.ElementType → AuraVFX.Id → ParticleVFX.Id 순으로 조회한다. 활성 AuraType당 emitter 하나, 최대 4개. Head 기준 Attachment 하나를 공유하고 OffsetY는 모든 Aura 행이 동일한지 검증한다. Head 없는 모델은 PrimaryPart/RootPart 상단으로 fallback하며 모델 상단 높이를 반영한다. Particle 자체 Rotation/RotSpeed/Speed/Acceleration으로 회전하면서 상승하는 그림을 표현한다. Aura 종료 시 Enabled=false로 두고 마지막 입자 수명 후 풀에 반환한다.

현재 AuraEffectController는 별도 복합 지면/모트/빛 연출이다. 새 머리 위 emitter 방식으로 전환할 때 같은 Aura에 기존 효과와 신규 효과가 동시에 켜지지 않게 한 경로만 활성화한다. AuraUIController 등의 기존 Color/Name/OpenPower 표시와 AuraService/AuraPower 게임플레이 계산은 유지한다.

Projectile/Particle/Trail/Ground/Highlight를 client-side pool로 재사용한다. Particle은 마지막 Emit 또는 Rate 중지 뒤 LifetimeMax까지, Trail은 Lifetime까지 잔상을 유지한 다음 반환한다. 재대여 시 Clear, 상태 초기화, 이전 tween 취소를 수행한다. 서버는 피해와 상태/시간만 전송하며 cosmetic animation, PointLight, 반복 Clone/Destroy는 추가하지 않는다.

### 안전한 전환 순서

1. 신규 Loader 및 검증 추가 후 미사용 상태로 데이터 로드 확인.
2. 임시 legacy 속성 어댑터를 **입력 경계 한 곳**에 둔다: Normal→None, Poison→Nature, Fire→Fire, Ice→Water, Dark→Dark. 새로운 Enums 파서를 구값 허용으로 오염시키지 않는다.
3. 신규 Projectile/Impact/Area/Hit/Debuff/Aura Controller와 event 계약 연결. 공용 Enums를 사용하도록 관련 타입을 바꾼다.
4. Projectile XLSX/TXT ElementType 실제 변환, TrailStyle/ImpactVfxKey 열 제거. 기존 Id/Key는 유지. Unit/Damage/Debuff는 의미를 확인한 후 명시적 ElementType을 도입한다.
5. 구 consumer가 없어졌는지 검색하고 ProjectileEnums의 제거 대상 3개를 삭제한다. 전환 완료 후 임시 어댑터도 삭제한다. 기존 색/Trail 상수는 다른 소비자가 없는 항목만 정리한다.
6. Studio에서 실명중/취소/만료/동시 Debuff/재적용/Unit Despawn/품질 변경/Asset 누락/Low 판독성/100+ Unit을 검증한다. 이번 작업은 Studio 및 모바일 성능 테스트를 실행하지 않았다.

## 검증 결과와 참고

실제 자동 검사 결과는 `VFX_ValidationReport.md`에 기록한다. Excel과 TXT 값 일치, 79행 PK/FK/Enum, 자산 빈 값, 초기 튜닝 범위, 원본 파일 해시 보존을 검사한다. 모든 신규 Sheet의 미리보기를 확인했다. Excel COM 기반 기존 sync-data 자체의 실행 검증은 하지 않았다.

Roblox 속성 확인에 사용한 공식 문서:

- ParticleEmitter: https://create.roblox.com/docs/reference/engine/classes/ParticleEmitter
- Particle 이동 및 Attachment 방출: https://create.roblox.com/docs/reference/engine/classes/ParticleEmitter/Speed
- Trail Attachment 및 폭: https://create.roblox.com/docs/reference/engine/classes/Trail/Texture

이 문서의 게임별 기본값, 큐 처리, fallback 및 pooling 계약은 본 프로젝트를 위한 설계 제안이며 Roblox 공식 기본값이라는 뜻이 아니다.
