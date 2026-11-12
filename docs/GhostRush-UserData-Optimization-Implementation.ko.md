# Ghost Rush – PlayerData 저장 용량 최적화 구현

구현 범위는 DataStore에 쓰는 PlayerData의 직렬화입니다. 게임 메모리의 PlayerData, 재화·유닛·덱·스테이지·패스·레이드·운영·결제 로직은 바꾸지 않았습니다. Live 배포와 데이터 초기화는 실행하지 않았습니다.

압축 저장의 기본값은 꺼져 있습니다. 이 빌드는 기존 형식과 압축 형식을 모두 읽고, 저장은 기존 형식만 합니다.

## 1. 신규 및 수정 파일

신규

- `src/ReplicatedStorage/Shared/PlayerDataStorageCodec.luau`
- `src/ServerScriptService/Services/PlayerDataStoreProxy.luau`
- `src/ServerScriptService/Services/PlayerDataBackup.luau`
- `scripts/tests/player-data-storage-codec-test.luau`
- `scripts/tests/run-player-data-storage-tests.ps1`

수정

- `src/ReplicatedStorage/Shared/Constants.luau`
  - `PlayerData.BackupStoreName = "PlayerDataBackup_v1"`
  - `PlayerData.WriteCompressed = false`
- `src/ServerScriptService/Services/PlayerDataService.luau`
  - `PlayerData` DataStore를 프록시로 감쌉니다. `update`, 자동 저장 간격, Close, BindToClose는 그대로입니다.
- `src/ServerScriptService/Services/AdminTestSessionService.luau`
  - `AdminTestProfiles_v1`도 같은 프록시를 사용합니다.
  - 오프라인 조회 `readSavedProfile`은 저장본을 디코드한 뒤 reconcile 합니다. 디코드 실패는 `DecodeFailed`이며 기본값으로 덮지 않습니다.

변경하지 않은 저장소

- `AdminOperations_v1`
- `ReceiptAudit_v1`
- DocumentService v1.2.2 소스

## 2. 구현된 저장 포맷

저장 포맷 버전은 `1`입니다. 게임 데이터의 `PlayerData.Version`(현재 2)과는 별개입니다.

```text
{
  StorageFormat = 1,
  Units / Areas / Deck / RaidDeck / ElementDungeonDecks / Pass / ElementDungeons,
  Rest = 압축하지 않은 나머지 루트 전체
}
```

`Rest`에는 Account, Items, Achievements, Shop, RewardFly, RewardReveal, Settings, Dialogue, RaidSettled, AdminOps가 원본 구조 그대로 들어갑니다. 결제 영수증, 소탕 영수증, 레이드 정산, 운영 적용 기록, SeenIds, 업적, 대화는 여기에 포함됩니다.

필드가 원래 없던 경우에만 `UnitsAbsent` 같은 플래그를 true로 남깁니다. false는 저장하지 않습니다. 빈 압축 결과는 빼고, 디코드 때 빈 테이블로 되돌립니다. nil과 빈 테이블은 구분합니다.

기본값 생략은 넣지 않았습니다. `BGMVolume = 0`을 빼면 기본값 1로 되살아나기 때문입니다.

## 3. 최적화 대상 및 변환 구조

### Units

`Unit_101 = { Level, RemainingFragments, TotalFragments }`는 `Packed["101"] = { Level, RemainingFragments, TotalFragments }`로 저장합니다. `TotalFragments`는 유지합니다. 미보유 유닛 키는 만들지 않습니다. 세 정수 밖의 필드는 `Fields`에 두고, `Unit_` 형식이 아닌 키는 `Whole`에 둡니다.

### Areas

지역 키(`Area_1`, `Area_101`)는 유지합니다. 일반 지역과 나이트 지역은 다른 AreaId입니다. 스테이지 비트 위치는 StageId입니다. 정렬 순서를 쓰지 않으므로 스테이지를 사이에 끼워 넣어도 기존 비트는 움직이지 않습니다. 별 획득과 지역 보상 수령은 각각 비트 청크입니다. 32비트를 넘는 인덱스는 다음 청크로 넘기고, `bit32`로 다룹니다. 인덱스 상한은 4096입니다. 그 밖이거나 true가 아닌 값은 `Keep`에 남겨 지우지 않습니다.

### Deck, RaidDeck, ElementDungeonDecks

순서는 `MainTower, SubTower, UnitSlot1`부터 `UnitSlot8`까지 10칸입니다. 빈 슬롯의 저장 값은 0입니다. 원래 키가 없었던 슬롯은 `Missing`에 이름을 적어, 0과 nil을 다시 구분합니다. 슬롯 수가 바뀌면 저장 포맷 버전을 올리고, 버전 1은 길이 10으로만 읽습니다. 길이가 다르면 디코드가 실패하고 저장을 중단합니다.

### Pass

`ClaimedFree`와 `ClaimedPaid`만 StepId 기준 32비트 청크 배열로 저장합니다. 패스 2의 100단계는 청크 4개입니다. StepId 999 반복 보상은 비트에 넣지 않고 `FreeKeep` / `PaidKeep`에 둡니다. XP, Premium, Settled, ClaimedRepeat, ClaimedRepeatPaid, 시즌별 Records, Notices는 유지합니다. 끝난 시즌 기록은 지우지 않습니다.

### ElementDungeons

지역별 `Cleared`, `Claimed`만 스테이지 ID 비트로 저장합니다. `WeekId`, `Played`, `LastSettlement`는 그대로입니다. `Played`는 주간 초기화 대상이 아닙니다. `LastSettlement.MatchId`도 그대로라 같은 매치 재지급 방지는 유지됩니다.

## 4. 기존 포맷과 신규 포맷의 호환성

| 저장본 | 이 빌드의 읽기 | 이 빌드의 저장 (`WriteCompressed = false`) | 구버전 서버 |
| --- | --- | --- | --- |
| 기존 PlayerData | 그대로 복원 | 기존 형식 | 기존과 동일 |
| StorageFormat 1 | 기존 PlayerData로 복원 | 다시 기존 형식으로 저장 | 유닛 배열을 레벨 1로 덮어쓸 수 있음 |

구버전은 압축 배열을 유닛 레코드로 보지 못합니다. `PlayerDataSchema.reconcile`이 그 배열을 맞추는 과정에서 레벨과 조각이 초기값으로 바뀌고, `OpenAndUpdate`가 그 결과를 저장합니다. 그래서 압축 저장은 기본으로 켜지 않습니다.

이미 압축된 데이터는 `WriteCompressed = false`여도 읽습니다. 저장 스위치를 되돌려도 읽기 지원은 남습니다.

## 5. DocumentService 연동

DocumentService 소스는 수정하지 않았습니다. `PlayerDataStoreProxy`가 DataStore의 `GetAsync`, `UpdateAsync`, `RemoveAsync`를 감쌉니다.

1. 읽기 시 봉투의 `data`만 포맷을 판별해 기존 PlayerData로 디코드합니다.
2. DocumentService 콜백은 그 기존 구조를 보고, reconcile과 세션 잠금을 그대로 수행합니다.
3. 콜백이 받은 봉투와 같은 참조를 반환하면 저장 중단으로 보고, 원본 바이트를 다시 씁니다.
4. 새 봉투를 반환하면 `data`만 검증합니다. 알 수 없는 필드를 되돌린 뒤, 인코드와 디코드가 원본과 같을 때만 저장본을 바꿉니다.
5. DataStore에 쓰는 값은 압축본이지만, UpdateAsync가 DocumentService에 돌려주는 값은 콜백이 만든 기존 구조 봉투입니다. `GetCache()`와 Open 결과의 `data`는 기존 PlayerData입니다.
6. `sessionLockId`, `lockTimestamp`, `isLocked`는 콜백 결과에서 복사합니다. 프록시가 잠금을 바꾸지 않습니다.

디코드·인코드·왕복 비교가 실패하면 콜백은 원본 값을 반환한 뒤 에러를 냅니다. 키를 지우거나 기본 PlayerData로 바꾸지 않습니다. 해당 Open/Save는 실패하고, 기존 킥·저장 실패 처리를 탑니다.

`dataSchemaVersion`과 `lastCompatibleVersion`은 그대로 둡니다. 이 DocumentService는 비호환 버전 분기에서 transform이 nil을 반환하고, SaveUtil이 그 nil을 저장해 키를 지울 수 있습니다. 버전 숫자를 올려 구버전을 잠그는 방식은 쓰지 않습니다.

## 6. 저장 포맷 버전 관리

- 압축 형식 식별자: `StorageFormat = 1`
- 게임 스키마 버전: `PlayerData.Version`, reconcile이 관리
- DocumentService 마이그레이션 배열: 빈 배열 유지. `dataSchemaVersion`과 `lastCompatibleVersion`은 0인 채로 둡니다.
- 운영 스위치: `Constants.PlayerData.WriteCompressed`
  - `false`: 두 형식 모두 읽기, 기존 형식만 쓰기. 현재 값입니다.
  - `true`: 두 형식 모두 읽기, 저장 포맷 1로 쓰기. 왕복이 일치할 때만 바꿉니다.

스위치는 프로세스 메모리 값입니다. Lobby Place와 Game Place가 같은 모듈을 쓰므로 상수 한 곳이 양쪽 저장에 적용됩니다. 이미 떠 있는 구버전 서버에는 이 상수가 전달되지 않습니다.

로그

- 키를 처음 읽을 때 포맷, 스위치, 저장 포맷 버전을 한 번 출력합니다.
- 기존 형식에서 압축 형식으로 처음 바뀔 때 마이그레이션 한 줄을 출력합니다.
- 150초 자동 저장마다 같은 로그를 반복하지 않습니다.
- 실패는 warn으로 남기고 원본을 유지합니다.

## 7. Live 유저 5명의 마이그레이션

대규모 이전 작업은 없습니다. `WriteCompressed = true`인 서버에서 그 유저가 다음에 저장될 때 계정마다 아래 순서로 처리합니다.

```text
기존 값 로드 → 포맷 판별 → 기존 PlayerData로 정규화
→ 검증 → 인코드 → 디코드 → 값 비교 → 같을 때만 포맷 1로 저장
```

비교가 실패하면 그 계정은 기존 값 그대로 두고 저장을 실패시킵니다. 실패했다는 이유만으로 초기화하지 않습니다. 일시적인 DataStore 오류도 기존 재시도와 로드 실패 경로를 탑니다.

이 기능은 코드와 로컬 테스트까지 있습니다. Live 5명에게는 실행하지 않았습니다.

## 8. 백업 및 복구

백업 저장소는 `PlayerDataBackup_v1`입니다. `PlayerData`와 키가 겹치지 않습니다. 로그인이나 디코드 실패에서는 호출하지 않습니다.

`PlayerDataBackup.backupUser(userId)`가 하는 일

- 해당 UserId의 원본 봉투를 읽습니다.
- 백업 시각, UserId, 포맷, 바이트 수, FNV-1a 무결성, 원본 값을 한 레코드로 씁니다.
- 키는 `u:{userId}:{시각}`이고, `latest:{userId}`에 그 키를 남깁니다.
- 방금 쓴 레코드를 다시 읽어 크기와 무결성이 같을 때만 성공입니다.

복구는 `restoreUser(userId, backupKey, confirmUserId)`입니다. `confirmUserId`가 다르면 쓰지 않습니다. 복구 후에도 무결성을 다시 확인합니다.

초기화는 `resetUser(userId, reason, confirmUserId, backupKey)`입니다. 조건은 모두 필요합니다.

- 백업 레코드가 있고 무결성 검사가 통과했습니다.
- `confirmUserId`가 대상 UserId와 같습니다.
- reason이 비어 있지 않습니다.
- `reset:{userId}:{시각}` 감사 레코드를 백업 저장소에 먼저 씁니다.
- 그 키의 `data`만 기본 PlayerData로 바꾸고 `isLocked`만 해제합니다.
- 다른 UserId, 결제 감사 원장, 운영 원장은 건드리지 않습니다.

복구할 수 없는 계정만 이 함수로 초기화합니다. 게임 접속 중 오류의 처리 경로에 연결되어 있지 않습니다.

## 9. 배포 순서

1. 이 빌드를 `WriteCompressed = false`인 채로 Lobby Place와 Game Place에 배포합니다.
2. 두 Place의 이전 서버가 모두 종료됐는지 확인합니다. 압축 저장을 읽는 코드가 없는 서버가 하나라도 남아 있으면 다음 단계로 가지 않습니다.
3. Live 5명에 대해 `backupUser`를 실행하고, 반환 성공과 백업 키를 확인합니다. 결제 감사 원장은 별도로 조회만 합니다.
4. 그 다음에만 `Constants.PlayerData.WriteCompressed`를 true로 바꿔 두 Place를 다시 배포합니다.
5. 유저가 로그인하며 저장이 성공할 때 계정별로 포맷 1이 됩니다. 마이그레이션 로그를 확인합니다.
6. 문제가 있으면 상수를 false로 되돌립니다. 이미 압축된 데이터는 이 빌드가 계속 읽습니다. 구버전 서버를 다시 올리지 않습니다.
7. 변환이 불가능한 UserId가 확인된 경우에만, 그 계정의 백업이 검증된 뒤 `resetUser`를 수동 호출합니다.

## 10. 테스트 항목과 결과

자동 테스트는 `scripts/tests/run-player-data-storage-tests.ps1`입니다. DataStore에는 접속하지 않습니다. 결과는 성공입니다.

통과한 항목

- 신규 계정, 중간 계정, 전체 유닛, 전체 지역, 전체 패스, 영수증·운영·레이드 기록이 많은 계정, 콘텐츠를 모두 채운 계정의 인코드 후 디코드가 모든 필드와 값에서 동일
- 별이 1과 4만 있거나 4가 false인 경우, 스테이지 1과 20, 슬롯 키가 없는 덱의 nil과 0 구분
- `TotalFragments`, `BGMVolume = 0`, 영수증, 아웃박스, StepId 999, `Played`, `LastSettlement.MatchId` 유지
- 기존 형식 감지와 무변경 디코드
- 유닛 배열 길이가 2인 손상 데이터 거부. 기본값 대체 없음
- 알 수 없는 `Account.FutureFlag`와 유닛 `Favorite`가 reconcile로 지워진 뒤 저장 직전에 복원
- 저장 스위치가 꺼져 있으면 기존 형식 기록, 켜져 있으면 포맷 1로 이전
- 스위치를 꺼도 압축본을 읽고, 그때의 저장은 다시 기존 형식
- 중단 반환은 원본 유지
- 백업 재읽기 검증, 복구, 다른 UserId 불변
- 이유 없음·확인 UserId 불일치 초기화 거부
- 지정 계정만 초기화하고 감사 사유를 남김
- 압축 결과에 섞인 키나 구멍 난 배열이 없음

실행하지 않은 항목

- Live DataStore 읽기·쓰기·백업·초기화
- 실제 Robux 결제
- Lobby ↔ Game, 파티, 레이드, 이탈, 서버 종료의 실서버 이동
- 운영툴 UI의 실서버 조회

이 항목은 아래 체크리스트로 배포 전에 확인합니다. 세션 잠금 구조 자체는 바꾸지 않았습니다.

## 11. 최적화 전후 크기

측정은 로컬 Luau에서 키를 정렬한 공백 없는 JSON 바이트입니다. Roblox `JSONEncode`의 키 순서와 바이트가 완전히 같지는 않습니다. 앞뒤는 같은 방식으로 재었으므로 절감 비율은 이 기준의 값입니다. 인코드·디코드 시간은 이 로컬 실행의 값이며 1ms 미만입니다. 저장 요청 횟수와 150초 주기는 바꾸지 않았고, Live 로드 시간은 측정하지 않았습니다.

| 데이터 | 압축 전 | 압축 후 | 절감 | 비율 |
| --- | ---: | ---: | ---: | ---: |
| 신규 계정 | 1,720 | 1,446 | 274 | 15.9% |
| 중간 계정 | 4,853 | 3,648 | 1,205 | 24.8% |
| 전체 유닛 | 4,738 | 2,191 | 2,547 | 53.7% |
| 전체 지역 | 12,408 | 5,929 | 6,479 | 52.2% |
| 패스 전부 수령 | 4,965 | 1,897 | 3,068 | 61.7% |
| 유닛·지역·패스를 모두 채운 계정 | 18,802 | 7,248 | 11,554 | 61.4% |
| 결제·운영·레이드 기록이 많은 계정 | 31,254 | 30,049 | 1,205 | 3.8% |
| 콘텐츠와 기록을 함께 채운 계정 | 46,041 | 34,403 | 11,638 | 25.2% |

유닛, 지역, 패스, 속성 던전처럼 압축 대상이 본문인 계정은 50%를 넘습니다. 목표로 둔 30~40%보다 큽니다. 영수증 아웃박스와 레이드 정산, 운영 기록이 대부분인 계정은 그 부분을 일부러 줄이지 않았으므로 비율이 낮습니다. 절감 바이트는 콘텐츠 쪽과 같고, 원장은 한 바이트도 빠지지 않습니다.

## 12. 남아 있는 위험 및 추가 작업

- 구버전 서버가 포맷 1을 읽으면 유닛이 초기화될 수 있습니다. 스위치만으로는 이미 떠 있는 서버가 안전해지지 않습니다.
- DocumentService의 비호환·검증 실패 분기는 여전히 nil을 반환할 수 있고, 그 경우 키가 지워질 수 있습니다. 이번 작업으로 그 분기를 타게 만들지 않았습니다. 잠금 구조 개편은 별도 작업입니다.
- `saveNowAwait` 이후 `Close`의 잠금 경쟁은 재현 테스트를 배포 체크리스트에 남겼고, 구조는 바꾸지 않았습니다.
- SeenIds, 업적, 대화 기록은 그대로입니다.
- 기본값 생략은 제외했습니다.
- 백업 무결성은 이 모듈의 정렬 JSON 해시입니다. Roblox 내부 체크섬과 다르며, 백업 레코드를 다시 읽어 같은 해시인지를 확인합니다.
- 크기 숫자는 로컬 측정입니다. Live 5명의 실제 저장본 크기는 백업 레코드의 `ByteSize`로 확인하면 됩니다.

## 13. 운영 반영 체크리스트

배포 전

- [ ] Lobby Place와 Game Place가 같은 이 빌드입니다.
- [ ] `Constants.PlayerData.WriteCompressed`가 false입니다.
- [ ] 이전 서버를 모두 종료할 창구가 있습니다.
- [ ] `PlayerDataBackup.backupUser`로 5명의 백업이 성공했고, 백업 키를 기록했습니다.
- [ ] 결제 감사 원장과 운영 원장은 조회만 했고 수정하지 않았습니다.

압축 저장을 켜기 전

- [ ] 두 Place에 이 빌드만 남아 있습니다.
- [ ] 기존 계정 로드, 재화·유닛·덱·스테이지가 그대로입니다.
- [ ] 운영툴 오프라인 조회가 기존 형식을 읽습니다.
- [ ] Lobby → Game → Lobby, 파티, 레이드 입장·종료, 게임 중 이탈, 서버 종료 후 재접속에서 같은 UserId가 유지됩니다.
- [ ] Place 이동 전 저장이 끝나기 전에 이동하지 않습니다.
- [ ] 저장 실패 시 이동이 막힙니다.
- [ ] 세션 잠금이 해제됩니다.

압축 저장을 켠 뒤

- [ ] 상수만 true로 바꿔 두 Place를 다시 배포했습니다.
- [ ] 로그인 로그에 `legacy -> compressed`가 계정마다 한 번 보입니다.
- [ ] 다음 로그인에서 재화, 유닛 레벨, `TotalFragments`, 덱 10칸, 별, 보상 수령, 패스 XP·Premium·999 반복 횟수, 속성 던전 WeekId·Played·LastSettlement가 같습니다.
- [ ] 같은 영수증을 다시 받아도 재지급되지 않습니다.
- [ ] 운영 작업을 같은 Id로 다시 실행해도 한 번만 적용됩니다.
- [ ] 디코드 오류가 나면 그 유저는 로드에 실패하고, 저장소의 원본은 남습니다.

수동으로 남긴 결제 확인

- [ ] 정상 구매 후 `ProcessedReceipts`와 `ReceiptOutbox`가 남습니다.
- [ ] 같은 영수증 재전송은 중복 지급하지 않습니다.
- [ ] 지급 후 저장 실패, 저장 중 서버 종료, 아웃박스 재처리에서 원장이 비지 않습니다.
- [ ] 포맷 1로 저장된 뒤 결제 재시도를 해도 기존 `ProcessedReceipts`가 유지됩니다.

초기화가 필요할 때

- [ ] 대상 UserId 한 명만 지정했습니다.
- [ ] 그 계정의 백업 검증이 끝난 키를 넣었습니다.
- [ ] 확인 UserId와 사유를 넣었습니다.
- [ ] 다른 유저와 결제 원장은 변경되지 않았습니다.
