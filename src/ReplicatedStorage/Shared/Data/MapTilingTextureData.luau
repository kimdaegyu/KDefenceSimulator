--!strict
--[[
	MapTilingTextureData
	역할: Game Place 지역별 Ground/Bridge 타일링 텍스처 rbxassetid.

	Studio에 이미지를 업로드한 뒤 AssetId 숫자만 넣습니다. 0 이면 해당 리소스를 적용하지 않습니다.

	제작 스펙:
	  - Ground: 512x512, 20x20 Stud 반복 → Phase1~3 Ground.Ground
	            Phase1~3 OutGround.Union 은 동일 텍스처를 20% 어둡게 적용
	  - Bridge: 256x256, 10x10 Stud 반복 → Phase1~3 Environment.Bridge
]]

export type AreaTilingTextures = {
	Ground: number,
	Bridge: number,
}

local MapTilingTextureData = {}

-- AreaDataSheet.Id → { Ground, Bridge }
MapTilingTextureData.Areas = {
	[1] = { Ground = 138700034133463, Bridge = 127209142720530 },
	[2] = { Ground = 78732717154993, Bridge = 139311014542637 },
	[3] = { Ground = 0, Bridge = 0 },
	[4] = { Ground = 0, Bridge = 0 },
	[5] = { Ground = 0, Bridge = 0 },
	[6] = { Ground = 0, Bridge = 0 },
	[7] = { Ground = 0, Bridge = 0 },
	[8] = { Ground = 0, Bridge = 0 },
	[9] = { Ground = 0, Bridge = 0 },
	[10] = { Ground = 0, Bridge = 0 },
} :: { [number]: AreaTilingTextures }

function MapTilingTextureData.get(areaId: number): AreaTilingTextures?
	return MapTilingTextureData.Areas[areaId]
end

return MapTilingTextureData
