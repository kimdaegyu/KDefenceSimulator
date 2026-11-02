# Cursor 구현 요청: GhostRush 사운드 시스템

작성일: 2026-10-08 (한국 시간)

이 문서와 `src/ReplicatedStorage/Shared/Table/SoundDataSheet.xlsx`를 읽고 GhostRush 사운드 시스템을 구현해주세요. 현재 사용자 변경을 보존하고, 구현 전에 최신 코드를 다시 확인하세요. 이번 전달물은 초기 데이터와 구현 명세입니다. SoundManager 및 Enums 런타임 코드는 아직 변경하지 않았습니다.

## 목표와 초기 데이터

유령·괴물 군단이 싸우는 캐주얼 디펜스에 맞춰 짧은 공격음, 마법 소환음, 낮은 전투 BGM을 사용합니다. 과도한 비명과 반복 보이스는 피하고 UI·위험 경고·승패 결과가 전투 속에서도 들리게 합니다. 발소리, 상시 유닛 루프, 지속 피해 매 틱 사운드는 초기 범위에서 제외합니다.

데이터는 **38행: 공용 30행 + UnitId 지정 8행**, 실제 음원은 **15개**입니다. 근접 실행음은 `SoundDataSheet.UnitId` 목록에 그 유닛이 있는 행만 재생하고, 빈 칸인 Id 18은 실행음으로 쓰지 않습니다. 원거리 발사음은 UnitId 목록에 그 유닛이 있는 행을 쓰고, 없으면 공용 행 Id 19를 재생합니다.

초기 음원은 Roblox Creator Store의 APMOfficial 및 ProSoundEffects 공개 오디오 목록에서 선정했습니다. 각 행의 SourceName/SourceCreator/SourceUrl이 출처입니다. Store 목록과 설명을 확인했지만 실제 청음, GhostRush universe 권한, 로딩 성공, 루프 품질은 검증하지 않았습니다. 모든 행의 Verification=`StoreListed_StudioPending`은 이 차이를 나타냅니다. Enabled=1은 적용 의도이며 Studio 검증 완료를 의미하지 않습니다. 음색·타이밍·음량 값은 초기 튜닝안입니다.

## 파일과 변환 계약

1. 기존 `src/ReplicatedStorage/Controllers/SoundManager.luau`를 확장합니다. 병렬로 별도 SoundManager를 만들지 않습니다.
2. 필요한 enum/type/값 테이블/파서는 `src/ReplicatedStorage/Shared/Enums.luau`에 추가합니다. 기존 enum을 삭제하거나 이름을 바꾸지 않습니다.
3. `Shared/DataLoader.luau`에 SoundDataSheet 로딩을 등록하고 기존 Data 계층 규칙을 따라 `Shared/Data/SoundData.luau`를 추가합니다. 데이터 원본은 XLSX이며 SoundManager에 AssetId를 하드코딩하지 않습니다.
4. XLSX는 기존 방식대로 `Sheet1` 하나, 첫 행 헤더, 둘째 행부터 데이터입니다. 동명의 UTF-8 CSV 형식 `SoundDataSheet.txt`도 초기 스냅샷으로 제공했습니다. 이후 Excel 저장 후 `scripts/sync-data.ps1`로 갱신합니다. 스크립트는 모든 XLSX에 영향을 주므로 사용자 미저장 내용을 덮어쓰지 않고 관련 없는 변경은 보존합니다.
5. Rojo는 XLSX를 제외하고 TXT를 StringValue로 동기화합니다. Studio에서 XLSX를 직접 읽으려 하지 마세요. 게임과 로비 양쪽 Place 동기화 및 bootstrap을 확인하세요.

## 컬럼 정의

- **Id**: 양의 정수, 행의 고유키. 시트 순서나 SoundKey 자체를 PK로 가정하지 않습니다.
- **SoundKey**: 아래 SoundKey enum 문자열. 같은 키에 공용행과 유닛별 행이 함께 존재할 수 있습니다.
- **UnitId**: `;`로 구분한 UnitDataSheet.Id 목록입니다. Excel에는 텍스트로 저장합니다. 빈 칸과 `0`은 공용 행입니다. BGM, UI, System처럼 특정 유닛이 없는 소리는 빈 칸으로 둡니다. `0`과 유닛 Id를 한 칸에 같이 적지 않습니다. 각 Id는 실제 유닛이어야 하고, 같은 SoundKey 안에서 유닛 Id는 한 행에만 속합니다.
- **Category**: `BGM`, `UI`, `System`, `Combat`. 독립 SoundGroup으로 분리합니다.
- **SpatialMode**: `Global2D`, `World3D`. 2D는 SoundService 아래에서, 3D는 Workspace의 로컬 emitter/Attachment 아래에서 재생합니다.
- **AssetId**: 숫자로만 구성된 **문자열**. Excel 텍스트 서식 유지. Loader의 기존 `id:` 및 Excel 보호 형식 정규화 후 문자열로 보관하고 `rbxassetid://`를 붙입니다. 숫자로 변환하여 다시 포맷하지 않습니다. 빈 값 또는 `0`은 재생 불가입니다.
- **Volume**: 개별 Sound 볼륨 0~1. 사용자 볼륨·그룹 볼륨과 별도로 적용합니다.
- **PlaybackSpeedMin/PlaybackSpeedMax**: 양수, Min≤Max. 호출마다 범위 내 균등 난수. 같은 값이면 고정. 피치와 재생 시간이 함께 변합니다.
- **Looped/Enabled**: 숫자 0/1. Luau에서 반드시 `== 1`로 변환합니다. 숫자 0도 truthy라는 점에 주의합니다.
- **Cooldown**: 초, 0 이상. 선택된 행 Id별 클라이언트 전체 최소 간격. 모델별이 아니므로 군집의 반복음을 줄입니다. 실패한 재생은 cooldown을 소비하지 않습니다.
- **MaxConcurrent**: 행 Id별 동시 voice 상한, 1 이상 정수. BGM의 1은 논리적 트랙 수이며 전환 중 2개를 교차 재생할 수 있습니다.
- **Priority**: 0~100 정수, 클수록 중요합니다. 전역 voice 한도 도달 시 낮은 우선순위부터 회수합니다.
- **RollOffMinDistance/RollOffMaxDistance**: studs. World3D는 0<Min<Max. Global2D는 둘 다 0이며 거리 설정을 적용하지 않습니다. Roblox `Enum.RollOffMode.InverseTapered`를 사용합니다.
- **FadeIn/FadeOut**: 초, 0 이상. BGM 전환 및 SFX 제한시간 종료에 사용합니다. 자연 종료 전에 강제로 재생 시간을 늘리지는 않습니다.
- **MaxDuration**: 실제 재생 시작 후 벽시계 초. SFX는 양수. 이 시간이 끝나기 전에 FadeOut이 완료되게 하고, 원음이 먼저 끝나면 즉시 회수합니다. BGM의 0은 시간 제한 없음입니다. 아직 로딩되지 않은 voice의 대기 타임아웃과 구분합니다.
- **SourceName/SourceCreator/SourceUrl**: 리소스 원본 이름, 업로더, 출처 URL. 런타임 동작을 결정하지 않습니다.
- **Verification**: 편집자용 검수 기록. 초기 `StoreListed_StudioPending`; 실제 universe에서 검수 후 `StudioVerified_YYYY-MM-DD`, 실패는 `StudioFailed_YYYY-MM-DD`로 기록하고 Notes에 사유를 남깁니다. 런타임 enum으로 추가할 필요는 없습니다.
- **Notes**: 사용 목적, 임시 대체음, 청음·교체 사항. 런타임에서 무시합니다.

숫자의 NaN/무한대, 알 수 없는 enum, 중복 PK/복합키, 범위를 벗어난 볼륨·시간·거리, 없는 UnitId를 검증합니다. 데이터 오류는 행 Id와 필드명을 보고합니다. Studio 검증에서는 명확하게 실패시키되, 출시 클라이언트에서는 오디오 초기화 실패가 전체 게임 bootstrap을 중단하지 않게 경계를 둡니다.

## 추가할 Enums

- `SoundCategory`: BGM / UI / System / Combat / BossSpawned
- `SoundSpatialMode`: Global2D / World3D
- `SoundKey`: BgmLobby, BgmMatch, BgmFever, UIClick, UIOpen, UIClose, UIConfirm, UIError, Reward, Upgrade, MatchReady, MatchStart, FeverStart, MatchVictory, MatchDefeat, TowerDanger, UnitSummon, UnitAttackMelee, UnitAttackRanged, UnitHit, UnitDeath, TowerHit, TowerDestroy, ImpactFire, ImpactWater, ImpactLightning, ImpactNature, ImpactEarth, ImpactLight, ImpactDark, BossSpawned2, BossSpawned1, BossSpawned

기존 `ElementTypes`, `MatchPhase`를 재사용합니다. SoundKey는 게임의 이벤트 계약이고, 데이터 Id는 재생 설정 행 식별자입니다. 둘을 혼동하지 마세요. 기존 Enums의 strict union export/값 테이블/parse 함수 패턴을 따르세요.

## 조회 및 API

`resolve(soundKey, unitId?)`는 해당 유닛 Id가 UnitId 목록에 있고 Enabled=1이며 유효한 AssetId인 행을 먼저, 다음으로 빈 칸 또는 `0`인 공용행을 선택합니다. UnitId 미지정 호출은 공용행만 봅니다. 비활성 전용 행이나 목록에 없는 UnitId는 공용으로 복귀합니다. 선택 행의 권한·로딩 실패도 같은 키의 공용행으로 최대 한 번만 대체하며, 같은 AssetId이면 재시도하지 않습니다. 공용까지 실패하면 무음 처리하고 행/AssetId별 경고를 한 번만 냅니다. 실패 ID는 세션 내 재시도 폭주를 막도록 캐시합니다. SoundKey를 잘못 입력한 호출을 임의의 효과음으로 대체하지 마세요. 근접·원거리 공격 실행음은 공용행으로 내려가지 않고, UnitId 목록에 그 유닛이 있는 행만 재생합니다.

기존 `init`, `playBgm`, `stopBgm`, `playSfx`, `playUnitHit`, `setBgmVolume`, `setSfxVolume` 호출 형태를 유지합니다. SfxOptions에 UnitId를 추가하고 Position/Volume/PlaybackSpeed를 유지합니다. 기존 Volume 옵션은 개별 Sound 볼륨 override, PlaybackSpeed 옵션은 난수 대신 지정값으로 정의합니다. 둘 다 범위를 검사하고 사용자 mute를 우회하지 않습니다. 새 `destroy` 또는 `resetMatch`를 추가하여 재진입 정리를 명시합니다.

`playUnitHit(position, unitId?)`는 이전 호출과 호환되게 합니다. World3D 행인데 Position이 없으면 모델에서 유효 위치를 얻거나 재생을 생략합니다. 위치 없는 타격음이 모든 플레이어에게 2D로 울리지 않게 하세요.

SoundGroup 초기 권장값은 Master=1, BGM=0.45, UI=0.7, System=0.7, Combat=0.7, BossSpawned=0.7입니다. 데이터 Volume은 Sound.Volume, 사용자 음량은 그룹에 적용하여 중복 곱셈을 피합니다. 기존 setSfxVolume은 UI/System/Combat/BossSpawned를 함께 제어하고 setBgmVolume은 BGM 그룹을 제어합니다. 실행 중 음량 변경·mute가 이미 재생 중인 음원에도 즉시 적용되어야 합니다. 설정 저장은 기존 저장 구조를 확인한 뒤 필요한 필드만 추가하고, 이번 변경만으로 DataStoreName을 변경하지 마세요.

## 재생과 자원 관리

기존 풀링을 유지·개선하되 풀 키는 최종 선택된 **행 Id + SpatialMode**로 합니다. 같은 리소스를 재사용하는 서로 다른 키의 볼륨/피치/루프 설정이 섞이지 않도록 모든 속성을 acquire 때 갱신합니다. 2D와 3D voice를 명확히 분리합니다. 현재 모든 SFX에 emitter를 만드는 구조를 그대로 확장하지 마세요.

SFX 전체 활성 voice는 초기 32개, 활성+유휴 인스턴스 전체는 64개로 제한합니다. BGM은 별도 최대 2개입니다. 행 상한 초과 시 같은 행에서 가장 오래된 voice를 회수합니다. 전역 한도에서는 새 요청보다 우선순위가 낮거나 같은 voice 중 가장 낮은 우선순위·가장 오래된 순으로 회수하고, 전부 더 중요하면 새 요청을 생략합니다. 유휴 캐시는 행별 상한 및 전체 상한 내에서만 유지합니다. 먼 거리의 3D 음원은 voice 할당 전에 생략합니다.

Ended, Stop, voice stealing, 로딩 실패, 시간 제한, 매치 종료에서 동일 회수 루틴을 사용합니다. callback/timeout에 voice generation 토큰을 붙여 이전 호출이 재사용된 voice를 정리하지 못하게 합니다. Ended가 발생하지 않는 로딩 실패를 대비한 5초 대기 제한을 두고, 매치 종료 후 남은 emitter, connection, task, tween을 회수합니다. destroy와 init 반복 호출은 안전해야 합니다. Units 폴더 교체·모델 removal 때 health/state listener도 해제합니다.

BGM은 두 Sound의 1.2초 진입/1초 퇴장을 기본으로 교차 전환합니다. play→stop→play가 겹쳐도 이전 fade가 새 트랙을 정지시키지 않도록 전환 토큰 또는 Tween 취소를 적용합니다. 같은 키·같은 설정이면 재시작하지 않습니다. BgmMatch와 BgmFever는 같은 AssetId지만 PlaybackSpeed가 다르므로 SoundId만 비교하여 전환을 무시하면 안 됩니다. 두 트랙이 같은 ID이면 가능한 경우 TimePosition을 이어받습니다. 로딩 실패한 새 BGM 때문에 현재 정상 트랙을 먼저 끄지 마세요.

ContentProvider:PreloadAsync는 고유 AssetId를 중복 제거해 로비/UI/BGM 우선으로 제한된 배치에서 실행합니다. callback 상태·예외를 기록하되 전체 게임 시작을 무기한 대기시키지 않습니다. 로딩 대기 취소와 반환 후 토큰 검사를 구현합니다. 맵의 모든 인스턴스나 모든 미래 콘텐츠를 일괄 프리로드하지 마세요.

## 실제 게임 연결

### 로비와 매치

로비에는 BgmLobby만 재생합니다. GamePlace에서는 BgmLobby를 재생하지 않고, Lobby Place에서는 BgmMatch와 BgmFever를 재생하지 않습니다. Playing의 BgmMatch는 Go 표시 후 2초에 시작해 매치가 끝날 때까지 루프합니다. BgmFever는 재생하지 않습니다. 이미 그 시각이 지난 진입도 BgmMatch를 이어서 재생합니다. 기존 MatchState의 phase/시간을 진실의 원천으로 합니다. 현재 `Constants.Match.DurationSeconds=420`, `FeverStartSeconds=120`이며 후자는 **잔여 120초가 아니라 시작 후 경과 120초**입니다. 현재 CostManager 규칙과 맞추고 고정 숫자를 별도 복사하지 마세요.

Ready/GO는 실제 UI 표시 시점과 연결합니다. phase 변화만으로 두 효과를 같은 시점에 재생하지 않습니다. 일반·나이트·속성 던전의 보스 등장 효과음은 서버 경과 시각이 아니라, 클라이언트가 카운트를 시작한 시각부터 재생합니다. `BossSpawned2`와 `BossSpawned1` 재생은 주석 처리되어 있고, `BossSpawned`는 `BossSpawned1` 시점(1초)에서 0.6초 뒤에 재생합니다. 클라이언트 중도 진입 시 현재 BGM 상태는 복구하되 지난 Ready/GO/피버 알림을 소급 재생하지 않습니다. 매치 식별자별 dedupe와 reset을 둡니다.

승패는 `StageEndUIController.show(isVictory, player)` 등 실제 확정 결과 전달 경로에 연결합니다. Ended만 보고 승패를 추측하지 마세요. 결과가 나오면 전투 BGM·잔여 Combat voice를 정리하고 결과음 한 번을 재생합니다. 화면 갱신·동일 결과 show 재호출로 반복되지 않게 합니다. 로비 복귀 시 결과음을 정리하고 로비 BGM을 시작합니다.

### 공격·피격·사망

- 유닛 생성이 확정되면 UnitSummon. 본진 초기 생성과 기존 모델의 최초 스캔은 일반 소환 효과 대상에서 제외합니다. 스트리밍 재등장도 신규 소환으로 취급하지 않습니다.
- 근접 공격 실행음은 SoundKey가 UnitAttackMelee이고 UnitId 목록에 공격 유닛이 있는 행입니다. 목록은 `106;116`처럼 `;`로 나눕니다. 빈 칸인 Id 18은 공용 행이지만 실행음으로는 재생하지 않습니다. 서버에서 재생돼 복제된 공격 클립이 실제로 보이기 시작한 뒤, TimePosition이 `길이 × HitTime`에 닿는 프레임에 재생합니다. 첫 공격은 클립 길이가 0인 동안에도 그 시작을 기준으로 하고, 피격음은 휘두르는 동안 미리 불러 둡니다. 원거리이고 ProjectileFireDelay가 0보다 크면 그 재생 시각을 사용합니다. 다음 AttackSwing이 오거나 Attacking이 끝나면 내지 않습니다.
- 원거리 발사음은 SoundKey가 UnitAttackRanged이고 UnitId 목록에 공격 유닛이 있는 행입니다. 그 행이 없으면 공용 행 Id 19를 재생합니다. 시점은 발사체 복제가 아니라 위와 같은 복제 클립의 타격 프레임이며, 발사 위치에서 한 번 재생합니다.
- 피격음은 한 종만 재생합니다. 근접은 같은 타격 프레임에, 원거리는 발사체가 보이는 도착 시각에 재생합니다. 맞은 대상이 타워(MoveType Base 또는 Fix)이면 TowerHit만 재생합니다. 그 외에는 UnitHit 행의 UnitId 목록에 공격 유닛이 있으면 그 행만 재생합니다. 없으면 None 또는 알 수 없는 속성은 Id 20(UnitHit), Fire/Water/Lightning/Nature/Earth/Light/Dark는 Id 24~30입니다. 죽이는 타격에도 이 임팩트를 재생합니다. UnitDeath와 TowerDestroy는 서버가 확정한 뒤에 추가로 재생합니다. 지속 피해(FireBonus)는 매 틱 소리를 내지 않습니다.
- 속성 명중을 연결할 때 Health 감소 감시로 피격음을 만들지 않습니다. 회복, 최초 baseline, 단순 모델 삭제에는 피격·사망음을 내지 않습니다.
- 현 `ProjectileRemote.VisualDespawnPayload`에는 InstanceId만 있습니다. 따라서 visual 소멸을 명중으로 단정하지 마세요. 서버가 판정한 실제 명중 정보를 사용합니다. 피해 계산은 기존 서버에 남깁니다.
- 서버는 이벤트를 알리고 실제 Sound는 각 클라이언트에서 재생합니다. 클라이언트가 임의 AssetId를 다른 플레이어에게 전송하는 Remote를 만들지 마세요. 네트워크 지연·누락이 게임플레이에 영향을 주면 안 됩니다.
- TowerDanger는 아군 본진만 대상으로 현재 HP/최대 HP가 25%를 하향 통과할 때, 최초 관측이 이미 25% 이하이면 한 번 경고합니다. 35% 이상 회복해야 다시 허용합니다. 타워 사망 및 매치 종료 시 해제합니다.

### UI

기존 GuiController/UIController 및 각 UI controller의 공통 버튼 처리 지점을 찾아 중복 없이 연결하세요. UIClick은 Activated 기반으로 모바일·키보드도 지원합니다. 성공/거절 결과가 나중에 오는 작업은 UIConfirm/UIError를 실제 응답에 연결합니다. Reward/Upgrade는 확정 성공 때 한 번만 재생합니다. 주기적인 UI repaint나 보상 슬롯 생성은 재생 트리거가 아닙니다.

## 음원 검수와 직접 업로드

현재 38행 모두 AssetId가 있으므로 **초기 구동을 위해 별도 다운로드·재업로드가 필요한 항목은 없습니다**. Creator Store 오디오를 원본 ID로 참조하세요. 공용 무료 사용 안내는 외부 배포·다운로드·재업로드에 대한 포괄적 허락으로 해석하지 않습니다.

선택 개선 항목은 밴시의 짧은 유령 보이스(UnitId=124), 골렘 금속 질감(UnitId=116), 화염 전용 ImpactFire, GhostRush 전용 로고/승리·패배 징글입니다. 현재 공용 대체음으로 동작하며 전용 파일을 확보한 상태가 아닙니다. 특정 다운로드 파일이나 라이선스가 검증되지 않았으므로 가짜 AssetId 또는 불확실한 무료 다운로드 링크를 넣지 마세요.

직접 제작 또는 게임 사용·Roblox 업로드 권리가 명시된 음원을 선택할 경우 다음 작업을 개발자가 수행합니다.

1. 원본 파일, 제작자, 다운로드 URL, 라이선스·취득일, 필요한 표시 문구를 보관합니다. 소유한 원본으로 편집하며 Store 음원을 무단 추출하지 않습니다.
2. 짧은 SFX는 mono, BGM은 stereo를 권장합니다. 최신 Roblox 업로드 형식·용량 조건은 아래 공식 문서를 다시 확인합니다.
3. Studio Asset Manager 또는 Creator Dashboard에서 올바른 개인/그룹 소유자로 업로드하고 moderation 완료를 기다립니다.
4. 대상 GhostRush experience에 사용 권한을 부여합니다. 로비와 게임이 서로 다른 universe이면 각각 확인합니다.
5. 발급된 ID를 AssetId 텍스트 셀에 넣고 SourceName/SourceCreator/SourceUrl/Notes에 실제 출처와 라이선스를 기록합니다. 신규 음원은 검증 전 `Verification=UploadPending_StudioPending`로 표시합니다.
6. XLSX 저장→TXT 갱신→Rojo→대상 Studio 및 게시된 비공개 테스트 서버에서 확인한 다음 StudioVerified 날짜로 갱신합니다. 실패하면 공용 대체행을 유지하고 원인을 기록합니다.

Studio에서 15개 고유 ID 각각의 권한·로드·길이·음량을 확인하고, BGM loop 경계, wind/ice의 시작부, 결과음 첫 5~6초와 종료 fade를 청음합니다. Store의 표시 길이와 설명 길이가 다른 사례가 있으므로 원문 길이를 런타임 타임아웃으로 신뢰하지 않습니다. 실제 duration과 플레이 테스트를 기준으로 튜닝합니다.

공식 참고: [오디오 자산·무료 음원 검색·업로드](https://create.roblox.com/docs/audio/assets), [Creator Store 안내](https://en.help.roblox.com/hc/en-us/articles/206580683-The-Creator-Store). 개별 출처는 XLSX SourceUrl 열에 있습니다.

## 완료 검증

1. XLSX/TXT 38행·24열 일치, AssetId 문자열 보존, (SoundKey,UnitId) 유일성, 참조 UnitId, enum 값, 시간·볼륨·거리 범위를 검사합니다.
2. 근접 실행음은 UnitAttackMelee 행의 UnitId 목록에 그 유닛이 있을 때만, 클라이언트가 보는 공격 애니의 HitTime에 재생합니다. 빈 칸인 Id 18은 실행음으로 쓰지 않습니다. 원거리 발사음은 같은 시각에 UnitAttackRanged 행의 UnitId 목록에 그 유닛이 있으면 그 행을, 없으면 공용 행 Id 19를 재생합니다. 명중 임팩트는 한 종입니다. 근접은 HitTime에, 원거리는 발사체 도착에 재생합니다. 타워는 TowerHit만 재생합니다. 그 외에는 UnitHit 목록에 있는 공격 유닛은 그 행만, 없으면 속성에 따라 Id 20 또는 24~30을 재생합니다. 그 타격으로 죽어도 임팩트는 재생합니다. UnitDeath와 TowerDestroy는 서버 확정 후에 추가로 재생합니다.
3. 같은 프레임 100회 호출에서 cooldown·행별 상한·32개 전역 상한·64개 인스턴스 상한이 유지되는지, UI/결과음이 중요도가 낮은 전투음에 밀리지 않는지 검사합니다. 이전 Ended/timeout이 새 voice를 회수하지 않는 경합 테스트를 포함합니다.
4. 2D/3D 풀 분리, 원거리 cull, 같은 ID의 Match→Fever 전환, 빠른 BGM play/stop/play, 재생 중 음량 변경·mute, 0초 fade를 검증합니다.
5. Preparation→Playing→Fever→Ended→로비, 재시작, 중도 입장, 결과 UI 중복 호출, 104/114/135 묶음 소환, 타워 파괴, 모델 스트리밍 및 Units 교체를 확인합니다. 공격·피격·속성·사망 중복음이 없어야 합니다.
6. 사운드 preload 실패/지연이 기존 애니메이션 프리로드와 매치 시작을 멈추지 않는지 확인합니다. 실제 플레이 성능 및 반복 매치 후 Sound/emitter/connection 수를 계측합니다.

최종 보고에는 수정 파일과 역할, 자동 테스트 결과, Studio 청음·권한 검수 결과, 미실행 검증, 교체한 AssetId와 출처, 남은 튜닝 항목을 적어주세요. Studio를 실행하지 못했다면 재생 확인 완료라고 보고하지 마세요.
