# VFX 데이터 검증 결과

2026-09-20. 저장된 XLSX를 다시 열어 검사했다.

- 신규 XLSX 9개 / TXT 9개, Sheet1 9장, 데이터 79행.
- 자동 검사 2313개 통과. PK 유일성, FK 존재/속성 일치, Enum 대소문자, 숫자 형식/범위, Min≤Max, 색상, Boolean 0/1, Asset 텍스트 형식을 검사했다.
- 9개 XLSX와 대응 TXT의 Header 및 전체 셀 값 일치.
- Asset 빈 셀 40개. 가짜 AssetId 없음. 별도 작업 목록 작성.
- 8속성 전체 역할 커버리지, 4개 Aura FK, 공용 Attachment OffsetY, 3개 Quality 배율 검증.
- 모바일 초기값 범위 및 Area 고정 Radius 컬럼 부재 확인.
- 원본 파일 30개의 SHA-256 동일. 기존 XLSX/TXT 변경 없음.
- 수식 셀 없음. Formula error 검색 결과 0건. Header 굵기/너비, 1행 고정, 병합 없음 확인.
- 9개 Sheet 미리보기 시각 확인. 기존 무채색 맑은 고딕 형식 유지.

실행하지 않은 검증: Excel COM sync-data.ps1, Roblox Studio 로더/렌더링/Asset 접근, 실제 Hit/Debuff 큐 동작 및 모바일 실기기 성능. 신규 Luau 구현이 없으므로 데이터 검증을 런타임 검증으로 해석하면 안 된다.
