--!strict
--[[
	BossRules
	역할: 일반·나이트·속성·레이드 던전 보스 소환 조건, 스탯 배수, 소환 위치, 스테이지 클리어 판정.
	      HP·피해는 그 레벨의 성장값을 구한 뒤 등급 배율을 곱합니다.
	      이동·공격 주기는 UnitDataSheet 기본값에 등급 배율을 곱합니다.
	      공격 사거리·광역 반경·시야는 그 보스의 BossGradeDataSheet 값을 씁니다.
	      모델 크기는 UnitModelDataSheet.Scale 에 등급 Scale 을 곱합니다.
]]

local BossRules = {}

-- Radius is a world-space radius, independent of the model's visual scale.
BossRules.AttackInset = 3
BossRules.AttackSpacing = 3

function BossRules.targetRadius(radius: number, isBoss: boolean): number
	return math.max(0, radius - (if isBoss then BossRules.AttackInset else 0))
end

function BossRules.collisionBoundary(radius: number, isBoss: boolean, previousDistance: number, standoff: number): number
	if isBoss and previousDistance < radius then return 0 end
	return radius + standoff
end

BossRules.HealthThreshold = 0.9
BossRules.SpawnDelaySeconds = 2
BossRules.CalloutStepSeconds = 1
BossRules.SummonXOffset = 12
-- 일반 유닛 HP 게이지 대비 배수입니다.
BossRules.GaugeScale = 1.3
-- ItemDataSheet 프리미엄 왕관.
BossRules.IconItemId = 10062

function BossRules.shouldArm(areaType: string, bossId: number): boolean
	if bossId <= 0 then
		return false
	end
	-- 일반·나이트·속성·레이드 던전은 BossId·BossGrade 가 있으면 같은 등장 카운트를 사용합니다.
	return areaType == "Normal" or areaType == "Night" or areaType == "Element" or areaType == "Raid"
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

-- 광역 반경이 등급 AreaDamageRange 보다 작으면 그 값으로 올립니다. 더 크면 그대로 둡니다.
function BossRules.areaRadius(radius: number, areaDamageRange: number): number
	if radius < areaDamageRange then
		return areaDamageRange
	end

	return radius
end

function BossRules.areaDamage(
	damageType: string,
	rangeType: string,
	radius: number,
	areaDamageRange: number
): (string, number?)
	if damageType == "Single" then
		if rangeType == "Melee" then
			return "TargetMulti", BossRules.areaRadius(radius, areaDamageRange)
		end
		if rangeType == "Ranged" then
			return "Multi", BossRules.areaRadius(radius, areaDamageRange)
		end

		return damageType, nil
	end

	if damageType == "Multi" or damageType == "TargetMulti" then
		return damageType, BossRules.areaRadius(radius, areaDamageRange)
	end

	return damageType, nil
end

-- 보스도 일반 소환과 같이 SummonUnitCount 마리입니다. 0 이하는 1마리로 봅니다.
function BossRules.summonCount(sheetCount: number): number
	if sheetCount ~= sheetCount or sheetCount < 1 then
		return 1
	end

	return math.floor(sheetCount)
end

-- Ground 보스는 공중을 포함한 모든 대상을 공격합니다. All 과 Tower 는 시트 값 그대로입니다.
function BossRules.attackType(sheetAttackType: string): string
	if sheetAttackType == "Ground" then
		return "All"
	end

	return sheetAttackType
end

-- 보스 공격 사거리. 시트 Range 에 등급 AttackRangeBonus 를 더합니다.
function BossRules.attackRange(sheetRange: number, attackRangeBonus: number): number
	return sheetRange + attackRangeBonus
end

-- 보스 시야. 시트 AggroRadius 가 등급 값보다 작으면 등급 값으로 올립니다.
function BossRules.aggroRadius(sheetRadius: number, aggroRadius: number): number
	if sheetRadius < aggroRadius then
		return aggroRadius
	end

	return sheetRadius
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
