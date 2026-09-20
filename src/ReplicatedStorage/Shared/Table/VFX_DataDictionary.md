# VFX 데이터 사전

모든 파일은 Sheet1, 1행 Header, 2행부터 값. 수식 없음. 초기값은 모바일 실기기 테스트 전 제안값이다.

## ElementVFXDataSheet.xlsx

공통 속성 색상. 모든 역할에서 참조. 8행.

- **Id** — ElementType; 단위 —. PK이며 공용 ElementType 값 자체. 동일 값의 ElementType 열을 중복 저장하지 않음.
- **ColorHex** — color; 단위 RGB hex. 기본 Core/Particle/Trail/Ground/Highlight Fill 색
- **AccentColorHex** — color; 단위 RGB hex. Particle 끝 색 및 Highlight Outline 색

## ParticleVFXDataSheet.xlsx

공용 ParticleEmitter 프리셋. Burst는 Impact/Area/Debuff에서 재사용. 24행.

- **Id** — string; 단위 —. PK. Element_Projectile, Element_Burst, Element_Aura
- **ElementType** — ElementType; 단위 —. ElementVFXDataSheet.Id FK 및 색상 참조
- **ParticleTextureAssetId** — asset; 단위 —. 미정은 빈 셀. 숫자로만 된 AssetId 문자열
- **LifetimeMin** — number; 단위 s. ParticleEmitter.Lifetime NumberRange
- **LifetimeMax** — number; 단위 s. ParticleEmitter.Lifetime NumberRange
- **SpeedMin** — number; 단위 stud/s. ParticleEmitter.Speed NumberRange
- **SpeedMax** — number; 단위 stud/s. ParticleEmitter.Speed NumberRange
- **SizeStart** — number; 단위 stud. 정규화 수명 0/1에서 Size NumberSequence
- **SizeEnd** — number; 단위 stud. 정규화 수명 0/1에서 Size NumberSequence
- **TransparencyStart** — number; 단위 0..1. 정규화 수명 0/1에서 Transparency NumberSequence
- **TransparencyEnd** — number; 단위 0..1. 정규화 수명 0/1에서 Transparency NumberSequence
- **RotationMin** — number; 단위 deg. ParticleEmitter.Rotation NumberRange
- **RotationMax** — number; 단위 deg. ParticleEmitter.Rotation NumberRange
- **RotSpeedMin** — number; 단위 deg/s. ParticleEmitter.RotSpeed. 궤도 회전이 아닌 스프라이트 회전
- **RotSpeedMax** — number; 단위 deg/s. ParticleEmitter.RotSpeed. 궤도 회전이 아닌 스프라이트 회전
- **AccelerationY** — number; 단위 stud/s². Acceleration = Vector3.new(0, value, 0), 월드 Y
- **Drag** — number; 단위 1/s. ParticleEmitter.Drag
- **SpreadAngleX** — number; 단위 deg. SpreadAngle.X
- **SpreadAngleY** — number; 단위 deg. SpreadAngle.Y
- **LightEmission** — number; 단위 0..1. 입자 자체 발광 혼합, PointLight 생성 금지

## ProjectileVFXDataSheet.xlsx

속성별 Core + Trail + 연속 Particle. 8행.

- **Id** — ElementType; 단위 —. PK이며 공용 ElementType 값 자체. 동일 값의 ElementType 열을 중복 저장하지 않음.
- **ParticlePresetId** — string; 단위 —. ParticleVFXDataSheet.Id 외래 키
- **ParticleRate** — number; 단위 particles/s. High 기준 연속 방출률
- **CoreMaterial** — material; 단위 —. Enum.Material 이름
- **CoreTransparency** — number; 단위 0..1. Core 투명도
- **TrailEnabled** — boolean; 단위 0/1. 1=true, 0=false
- **TrailTextureAssetId** — asset; 단위 —. 빈 값이면 Texture=""인 무텍스처 Trail
- **TrailLifetime** — number; 단위 s. Trail.Lifetime
- **TrailTransparencyStart** — number; 단위 0..1. Trail.Transparency 시작
- **TrailTransparencyEnd** — number; 단위 0..1. Trail.Transparency 끝
- **TrailWidthStart** — number; 단위 stud. visualScale=1에서 실제 폭
- **TrailWidthEnd** — number; 단위 stud. visualScale=1에서 실제 끝 폭
- **TrailLightEmission** — number; 단위 0..1. Trail.LightEmission

## ImpactVFXDataSheet.xlsx

명중 위치의 짧은 Emit Burst. 8행.

- **Id** — ElementType; 단위 —. PK이며 공용 ElementType 값 자체. 동일 값의 ElementType 열을 중복 저장하지 않음.
- **ParticlePresetId** — string; 단위 —. ParticleVFXDataSheet.Id 외래 키
- **BurstCount** — integer; 단위 particles/event. High 기준 Emit 개수

## AreaVFXDataSheet.xlsx

피해 반경 기반 Ground Circle + 중앙 Burst. 8행.

- **Id** — ElementType; 단위 —. PK이며 공용 ElementType 값 자체. 동일 값의 ElementType 열을 중복 저장하지 않음.
- **GroundTextureAssetId** — asset; 단위 —. 미정이면 빈 값. 무텍스처 원형 지면 대체 효과 사용
- **Duration** — number; 단위 s. 지면 효과 지속
- **StartScale** — number; 단위 ratio. Damage Radius * 2에 곱함
- **EndScale** — number; 단위 ratio. 최종 지름 배율; 초기값 1
- **GroundTransparencyStart** — number; 단위 0..1. 지면 효과 시작 투명도
- **GroundTransparencyEnd** — number; 단위 0..1. 지면 효과 끝 투명도
- **ParticlePresetId** — string; 단위 —. ParticleVFXDataSheet.Id 외래 키
- **BurstCount** — integer; 단위 particles/event. 중심에서 한 번만 Emit

## UnitFlashVFXDataSheet.xlsx

Hit/Debuff 공용 Highlight. 일반 Hit는 None 행만 사용. 8행.

- **Id** — ElementType; 단위 —. PK이며 공용 ElementType 값 자체. 동일 값의 ElementType 열을 중복 저장하지 않음.
- **HighlightFillTransparency** — number; 단위 0..1. FillColor는 Element.ColorHex
- **HighlightOutlineTransparency** — number; 단위 0..1. OutlineColor는 Element.AccentColorHex
- **FlashDuration** — number; 단위 s. Hit 지속 및 Debuff pulse 표시 길이 상한. 일반 Hit는 None 행만 사용
- **PulseInterval** — number; 단위 s. Debuff pulse 주기
- **StartBurstPresetId** — string; 단위 —. ParticleVFXDataSheet.Id FK
- **StartBurstCount** — integer; 단위 particles/first display. Debuff 인스턴스가 실제 최초 표시될 때만 Emit

## AuraVFXDataSheet.xlsx

8속성의 머리 위 Particle 프리셋. 8행.

- **Id** — ElementType; 단위 —. PK이며 공용 ElementType 값 자체. 동일 값의 ElementType 열을 중복 저장하지 않음.
- **ParticlePresetId** — string; 단위 —. ParticleVFXDataSheet.Id 외래 키
- **Rate** — number; 단위 particles/s. 활성 AuraType 하나당 방출률
- **OffsetY** — number; 단위 stud. Head 중심 기준 공용 Attachment 높이. 모든 행 동일해야 함

## AuraVFXBindingDataSheet.xlsx

기존 Aura Id → VFX 속성 연결. 초기 제안 매핑. 4행.

- **Id** — AuraType; 단위 —. PK이자 AuraDataSheet.Id FK. Gameplay AuraType 그대로 유지
- **ElementType** — ElementType; 단위 —. AuraVFXDataSheet.Id FK

## VFXQualityDataSheet.xlsx

복제 없이 공용 배율 적용. 3행.

- **Id** — VFXQuality; 단위 —. PK
- **ParticleRateMultiplier** — number; 단위 ratio. 연속 Projectile/Aura Rate에 곱함
- **BurstCountMultiplier** — number; 단위 ratio. Impact/Area/Debuff BurstCount에 곱함

