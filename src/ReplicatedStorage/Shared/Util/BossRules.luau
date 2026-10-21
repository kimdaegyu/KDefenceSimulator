--!strict
--[[
	BossRules
	역할: 일반 모드 보스 소환 조건, 스탯 배수, 소환 위치, 스테이지 클리어 판정.
	      HP·피해·이동·공격 주기는 UnitDataSheet 기본값에 등급 배율을 곱합니다.
	      모델 크기는 UnitModelDataSheet.Scale 에 등급 Scale 을 곱합니다.
]]

local BossRules = {}

BossRules.HealthThreshold = 0.9
BossRules.SpawnDelaySeconds = 2
BossRules.CalloutStepSeconds = 1
BossRules.SummonXOffset = 10
-- 일반 유닛 HP 게이지 대비 배수입니다.
BossRules.GaugeScale = 2
-- ItemDataSheet 프리미엄 왕관.
BossRules.IconItemId = 10062
-- Single 보스가 광역으로 바뀔 때 쓰는 반경.
BossRules.AreaDamageRange = 4

function BossRules.shouldArm(areaType: string, bossId: number): boolean
	return areaType == "Normal" and bossId > 0
end

function BossRules.healthAtOrBelowThreshold(health: number, maxHealth: number): boolean
	if maxHealth <= 0 then
		return false
	end

	return health <= maxHealth * BossRules.HealthThreshold
end

function BossRules.spawnX(summonX: number): number
	return summonX + BossRules.SummonXOffset
end

-- 일시정지 중인 구간은 빼서, 서버 소환과 화면 문구가 같은 경과 시간을 봅니다.
function BossRules.elapsedSeconds(now: number, startedAt: number, pausedFor: number, pauseBegan: number): number
	local held = 0
	if pauseBegan > 0 then
		held = math.max(0, now - pauseBegan)
	end

	return now - startedAt - pausedFor - held
end

-- 0초 "2", 1초 "1", 2초 "BOSS!". 3초가 지나면 문구를 올립니다.
function BossRules.calloutText(elapsed: number): string?
	local step = BossRules.CalloutStepSeconds
	if elapsed < step then
		return "2"
	end
	if elapsed < step * 2 then
		return "1"
	end
	if elapsed < step * 3 then
		return "BOSS!"
	end

	return nil
end

-- "BOSS!" 로 바뀌는 순간과 같습니다.
function BossRules.shouldSpawn(elapsed: number): boolean
	return elapsed >= BossRules.SpawnDelaySeconds
end

-- Single 보스는 사거리에 따라 광역이 됩니다. 이미 광역인 타입은 시트 값을 유지합니다.
-- 두 번째 값이 nil 이면 ProjectileDamageRange 를 바꾸지 않습니다.
function BossRules.areaDamage(damageType: string, rangeType: string): (string, number?)
	if damageType ~= "Single" then
		return damageType, nil
	end
	if rangeType == "Melee" then
		return "TargetMulti", BossRules.AreaDamageRange
	end
	if rangeType == "Ranged" then
		return "Multi", BossRules.AreaDamageRange
	end

	return damageType, nil
end

function BossRules.applyRates(
	hp: number,
	damage: number,
	speed: number,
	attackSpeed: number,
	scale: number,
	hpRate: number,
	damageRate: number,
	speedRate: number,
	attackSpeedRate: number,
	scaleRate: number
): (number, number, number, number, number)
	return hp * hpRate, damage * damageRate, speed * speedRate, attackSpeed * attackSpeedRate, scale * scaleRate
end

-- 타워와 보스를 모두 쓰러뜨려야 클리어입니다. 보스가 없는 스테이지는 타워만으로 클리어됩니다.
function BossRules.stageCleared(bossRequired: boolean, towerDestroyed: boolean, bossDefeated: boolean): boolean
	if not towerDestroyed then
		return false
	end
	if bossRequired and not bossDefeated then
		return false
	end

	return true
end

return BossRules
