# 소환 중립 효과 아틀라스

- UIArt_2.png (1024×1024): 기존 glow/sparkle 위치 유지. 하단에 summon-glow-neutral, summon-sparkle-neutral 추가.
- UIArt_3.png (1024×1024): 좌상단에 summon-burst-neutral 추가.
- 기존 512px 셀 및 4px 여백 규칙 사용. 512px 원본은 504px로 축소 배치하며, sparkle 원본은 128px 크기를 유지한다.
- 좌표는 atlas/manifest.json 및 UIImageAtlasData.luau에 자동 등록되어 있다.
- scripts/pack-ui-images.py 재실행 시 같은 배치로 재생성된다.

## Roblox 적용

1. 변경된 UIArt_2.png를 업로드하고 UIImageAssetIds.luau의 UIArt_2를 새 이미지 ID로 갱신한다. 현재 값은 기존 이미지 ID이므로 새 중립 효과는 업로드 전에는 표시되지 않는다.
2. UIArt_3.png를 업로드하고 UIArt_3의 0을 발급받은 이미지 ID로 변경한다.
3. UIImageUtil.apply에 summon-glow-neutral / summon-sparkle-neutral / summon-burst-neutral 키를 전달한다.
4. UIImageUtil.apply는 ImageColor3를 흰색으로 초기화하므로 등급 색상은 apply 호출 후 설정한다.

실제 Roblox 업로드는 아직 수행하지 않았다.
