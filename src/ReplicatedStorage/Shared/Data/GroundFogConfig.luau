--!strict
--[[
	GroundFogConfig
	역할: Workspace.VisualFX.GroundFog.FogPlane 에 적용할 독구름(Toxic Fog) 연출 설정값.

	FogPlane 위 Texture 2장을 서로 다른 타일 크기 · 속도 · 방향으로 흘려서
	ParticleEmitter 없이도 흐르는 안개처럼 보이게 합니다.

	애니메이션은 RunService.Heartbeat에서 deltaTime 기반으로 OffsetStudsU/V를
	직접 누적 후 StudsPerTile로 모듈로(%) 감싸는 방식입니다. (TweenService의
	무한 반복(RepeatCount = -1)은 루프 경계에서 간헐적으로 끊기는 현상이 있어 사용하지 않습니다.)
	이 방식은 모듈로로 매 프레임 값을 감싸기 때문에 Direction이 정수가 아니어도
	항상 매끄럽게 반복됩니다.
]]

export type GroundFogLayer = {
	Name: string,
	StudsPerTile: number,
	Transparency: number,
	Color: Color3,
	Direction: Vector2, -- 임의의 방향 벡터 (내부적으로 정규화됩니다)
	Speed: number, -- studs per second
}

local GroundFogConfig = {}

-- Studio에 512x512 seamless toxic fog PNG를 업로드한 뒤 AssetId만 교체하세요.
GroundFogConfig.TextureAssetId = "rbxassetid://115478917026489"

-- GamePlace 가 약 600x600 이므로 가장자리까지 덮도록 여유를 둡니다.
GroundFogConfig.PlaneSize = Vector3.new(800, 0.5, 1200)
GroundFogConfig.PlaneHeight = -3.5 -- 바닥 기준 Y 오프셋 (Z-fighting 방지)

GroundFogConfig.LayerA = {
	Name = "FogLayerA",
	StudsPerTile = 100,
	Transparency = 0.75,
	Color = Color3.fromRGB(255, 255, 255),
	Direction = Vector2.new(1, 0),
	Speed = 3,
} :: GroundFogLayer

GroundFogConfig.LayerB = {
	Name = "FogLayerB",
	StudsPerTile = 65,
	Transparency = 0.85,
	Color = Color3.fromRGB(255, 255, 255),
	Direction = Vector2.new(-1, 1),
	Speed = 2,
} :: GroundFogLayer

return GroundFogConfig
