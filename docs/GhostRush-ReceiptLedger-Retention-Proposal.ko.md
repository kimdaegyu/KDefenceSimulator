# ProcessedReceipts 장기 보관 제안 (미적용)

상태: **제안만 있음. 코드·데이터 마이그레이션은 하지 않았습니다.**
관련 작업: `docs/GhostRush-Party-Cache-TTL-Cursor-Request.ko.md` 7절

## 1. 현재 동작

- `Account.ProcessedReceipts[PurchaseId] = true` 를 플레이어 프로필(DataStore)에 저장합니다.
- `ReceiptLedger.process` 는 지급과 처리 표시를 같은 `PlayerDataService.update` 안에서 바꿉니다. 그래서 둘은 함께 저장되거나 함께 사라집니다.
- 이 장부는 **영구 중복 방지 기록**입니다. TTL, LRU, 개수 제한으로 지우지 않습니다.
  - Roblox 는 `ProcessReceipt` 가 `PurchaseGranted` 를 받을 때까지 같은 영수증을 다시 보냅니다. 기간에 대한 공식 보장은 없습니다.
  - 따라서 오래된 PurchaseId 를 지우면 중복 지급 위험이 생깁니다.
- 결과적으로 항목 수는 구매 횟수만큼 계속 늘어납니다. 메모리 누수가 아니라 **의도된 영구 데이터 증가**입니다.

## 2. 진단 (이번 작업에서 추가)

- `ReceiptLedger.count(data)`: 장부 항목 수.
- `PlayerDataService.getProfileDiagnostics(player)`: `{ ProcessedReceipts, ProfileBytes }` 를 돌려줍니다.
  - `ProfileBytes` 는 `JSONEncode` 길이입니다. 대략적인 크기로, DataStore 의 실제 저장 크기와 다를 수 있습니다.
  - 호출할 때만 계산합니다. 주기 루프에서는 돌리지 않습니다.
- PurchaseId 는 GUID 형식 문자열이라 항목 하나가 JSON 에서 대략 45~50바이트입니다.
  - DataStore 키 한도 4MB 기준으로, 다른 데이터를 빼도 수만 건 수준에서 의미 있는 비중이 됩니다.
  - 일반 플레이어가 도달할 가능성은 낮지만 상한이 없는 것은 사실입니다.

## 3. 선택지

| 안 | 내용 | 장점 | 위험 |
|---|---|---|---|
| A. 유지 | 지금처럼 둠. 진단값만 모니터링 | 변경 없음, 중복 지급 위험 0 | 극단적 구매자의 프로필 크기 증가 |
| B. 별도 DataStore 이관 | `Receipts_{UserId}` 같은 별도 키(또는 PurchaseId 별 키)에 기록하고 프로필에서는 제거 | 프로필 크기와 분리 | 지급과 처리 표시가 서로 다른 키라 원자성이 깨짐. 2단계 기록 설계 필요 |
| C. 시간 기반 보관 + 보관소 | 최근 N일은 프로필에, 오래된 것은 B의 보관소로 옮김 | 프로필 크기 상한 | B의 위험 + 이관 중 실패 처리 |

## 4. 권장

1. **당분간 A**를 유지하고 `getProfileDiagnostics` 로 상위 사용자의 `ProcessedReceipts` 와 `ProfileBytes` 를 확인합니다.
2. 경고 기준을 정합니다(예: 항목 2,000개 또는 ProfileBytes 1MB). 이 기준을 넘는 사용자가 실제로 나올 때만 B/C 설계를 시작합니다.
3. B/C 를 할 때는 다음을 지킵니다.
   - 지급 전에 보관소와 프로필을 **모두** 확인합니다.
   - 이관은 "보관소 기록 성공 → 프로필에서 제거" 순서로만 합니다.
   - 롤백 계획과 중복 지급 회귀 테스트(`scripts/tests/receipt-ledger-test.luau` 확장)를 먼저 준비합니다.

## 5. 결정 필요

- 경고 기준값.
- 진단값을 어디서 수집할지(관리자 명령, 로그 샘플링 등).
