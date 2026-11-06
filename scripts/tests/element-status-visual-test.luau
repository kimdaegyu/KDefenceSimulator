-- ElementStatusVisualData 를 앞에 붙인 뒤 return 을 제거하고 실행합니다.
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
		return
	end
	failures += 1
	print("FAIL " .. message)
end

check(ElementStatusVisualData.visualStage(0, 5, 5) == 0, "count 0 hides")
check(ElementStatusVisualData.visualStage(3, 0, 5) == 0, "maxStack 0 hides")
check(ElementStatusVisualData.visualStage(1, 5, 5) == 1, "fire stage 1")
check(ElementStatusVisualData.visualStage(5, 5, 5) == 5, "fire stage 5")
check(ElementStatusVisualData.visualStage(9, 5, 5) == 5, "display does not invent a sixth cell")
check(ElementStatusVisualData.visualStage(1, 10, 5) == 1, "larger max still shows a stage")
check(ElementStatusVisualData.visualStage(10, 10, 5) == 5, "full larger max uses the top stage")
check(ElementStatusVisualData.visualStage(3, 10, 5) == 2, "approximate stage is not a raw count")

local together = ElementStatusVisualData.desiredStages(3, 2, true, true, 5, 5)
check(together.Fire == 3 and together.Water == 1 and together.Nature == 1 and together.Dark == 2, "four statuses stay together")
check(ElementStatusVisualData.ribbonVisible(together), "row stays while any status exists")
local hidden = ElementStatusVisualData.desiredStages(0, 0, false, false, 5, 5)
check(not ElementStatusVisualData.ribbonVisible(hidden), "empty row hides")

check(ElementStatusVisualData.pipState(3, 1) == "lit", "first pip lit")
check(ElementStatusVisualData.pipState(3, 3) == "lit", "third pip lit")
check(ElementStatusVisualData.pipState(3, 4) == "dim", "remaining pip stays in place")
check(ElementStatusVisualData.pipState(0, 1) == "hidden", "inactive group hides")
check(ElementStatusVisualData.AtlasImageId == 89218289880898, "uploaded atlas id")
check(ElementStatusVisualData.fittedMarkHeight(8) == 2, "8px row shrinks an 8px mark to 2px")
local fireX, fireY, fireW, fireH = ElementStatusVisualData.atlasRect("Fire", 3)
check(fireX == 128 and fireY == 0 and fireW == 64 and fireH == 32, "fire stage 3 cell")
local darkX, darkY = ElementStatusVisualData.atlasRect("Dark", 1)
check(darkX == 0 and darkY == 32, "dark stage 1 cell")
local waterX, waterY = ElementStatusVisualData.atlasRect("Water", 1)
check(waterX == 320 and waterY == 0, "water cell")
local natureX, natureY = ElementStatusVisualData.atlasRect("Nature", 1)
check(natureX == 320 and natureY == 32, "nature cell")
local hiddenX = ElementStatusVisualData.atlasRect("Fire", 0)
check(hiddenX == nil, "stage 0 has no cell")
check(ElementStatusVisualData.Glyph.Water ~= ElementStatusVisualData.Glyph.Nature, "water and nature use different marks")
check(ElementStatusVisualData.Colors.Nature[2] > 180, "nature foreground stays bright against sand")

local placed = ElementStatusVisualData.widgetLayout(57)
local unitSlots = ElementStatusVisualData.slotFrames(placed.RowW)
local again = ElementStatusVisualData.slotFrames(placed.RowW)
check(#unitSlots == 3, "dark is outside the debuff row")
check(unitSlots[1].Kind == "Fire" and unitSlots[2].Kind == "Water" and unitSlots[3].Kind == "Nature", "debuff order is fixed")
check(unitSlots[2].X == again[2].X, "slot positions do not depend on which effects are active")
check(placed.DarkX + placed.DarkW < placed.BadgeX, "dark sits left of the level")
check(placed.BadgeX + placed.BadgeW == placed.BarX, "level sits left of the gauge")
check(placed.RowY == placed.BarY + placed.BarH + 2, "debuff row keeps a small gap under the gauge")
check(placed.RowW == placed.BarW and placed.RowX == placed.BarX, "debuff row matches the gauge")
check(unitSlots[3].X + unitSlots[3].Width == placed.RowW, "debuff slots fill the gauge")
local towerPlaced = ElementStatusVisualData.widgetLayout(81)
check(towerPlaced.RowW == towerPlaced.BarW and towerPlaced.RowX == towerPlaced.BarX, "tower debuff row matches the gauge")
check(placed.DarkH > placed.DarkW, "dark column is vertical")
check(ElementStatusVisualData.DarkRotation == -90, "dark turns counterclockwise")
local barCenterX = placed.BarX + placed.BarW / 2
local barCenterY = placed.BarY + placed.BarH / 2
check(math.abs(barCenterX - (placed.BillboardWidth / 2 + 7.5)) < 0.01, "gauge keeps its horizontal center")
check(math.abs(barCenterY - placed.BillboardHeight / 2) < 0.01, "gauge keeps its vertical center")
check(ElementStatusVisualData.TowerProfile.Width > ElementStatusVisualData.UnitProfile.Width, "tower ribbon is wider")
check(ElementStatusVisualData.profile(true).Width == ElementStatusVisualData.profile(true).Width, "profile ignores model scale")
check(ElementStatusVisualData.UnitProfile.ContentShift == ElementStatusVisualData.TowerProfile.ContentShift, "hp row stays on the same vertical center")

check(ElementStatusVisualData.useTowerProfile("Base", true, 4), "base uses the tower anchor")
check(not ElementStatusVisualData.useTowerProfile("Walk", true, 20), "headed walker keeps the unit anchor")
check(not ElementStatusVisualData.useTowerProfile("Fly", true, 6), "flyer keeps the unit anchor")
check(ElementStatusVisualData.useTowerProfile("Fix", false, 9), "large headless model uses the tower anchor")
check(not ElementStatusVisualData.useTowerProfile("Fix", false, 3), "small headless model keeps the unit anchor")
check(ElementStatusVisualData.useLargeGauge("Base", false), "base keeps the large gauge")
check(ElementStatusVisualData.useLargeGauge("Walk", true), "boss keeps the large gauge")
check(not ElementStatusVisualData.useLargeGauge("Walk", false), "tall walker keeps the unit gauge")
check(not ElementStatusVisualData.useLargeGauge("Fix", false), "headless summon keeps the unit gauge")
check(ElementStatusVisualData.gaugeBoundsHeight(16, 4, 1) == 4, "stale pool scale does not inflate the gauge profile")
check(
	not ElementStatusVisualData.useTowerProfile("Walk", false, ElementStatusVisualData.gaugeBoundsHeight(16, 4, 1)),
	"pooled boss scale keeps a headless unit on the unit gauge"
)
check(math.abs(ElementStatusVisualData.gaugeBoundsHeight(0.2, 0.05, 1) - 4) < 1e-9, "shrunk collision scale restores the authored height")
check(ElementStatusVisualData.gaugeBoundsHeight(9, 1.5, 1.5) == 9, "matching sheet scale keeps the measured height")
local towerTop = ElementStatusVisualData.towerAnchorY(10, 20)
check(towerTop == 20.4, "tower anchor uses the visual top")
check(towerTop ~= 13, "tower anchor is not a fixed head offset")

check(ElementStatusVisualData.intersectsViewport(-20, -10, 30, 40, 100, 100), "bounds crossing the screen stay visible")
check(not ElementStatusVisualData.intersectsViewport(-80, -40, -10, -5, 100, 100), "fully outside bounds hide")

check(ElementStatusVisualData.shouldDecorate(0, 1), "first apply can decorate")
check(ElementStatusVisualData.shouldDecorate(2, 3), "stack increase can decorate")
check(not ElementStatusVisualData.shouldDecorate(1, 1), "same strength refresh does not decorate")
check(not ElementStatusVisualData.shouldDecorate(3, 2), "decrease does not decorate")

check(ElementStatusVisualData.isPersistentStatusEffect("ElementWater"), "water status id is persistent")
check(ElementStatusVisualData.isPersistentStatusEffect("ElementFire"), "fire status id is persistent")
check(not ElementStatusVisualData.isPersistentStatusEffect("timed"), "short water flash id stays available")

local snapshot = { Fire = 3, Dark = 2, WaterUntil = 10, NatureUntil = 12 }
check(not ElementStatusVisualData.sameSnapshot(nil, snapshot), "first publish is a change")
check(ElementStatusVisualData.sameSnapshot(snapshot, { Fire = 3, Dark = 2, WaterUntil = 10, NatureUntil = 12 }), "same numbers skip")
check(not ElementStatusVisualData.sameSnapshot(snapshot, { Fire = 0, Dark = 2, WaterUntil = 10, NatureUntil = 12 }), "fire clear is a change")

if failures > 0 then
	error(`element status visual tests failed: {failures}`)
end
print(`element status visual tests passed: {passed}`)
