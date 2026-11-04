--!strict
-- Studio Client Command Bar: require(game.ReplicatedStorage.Shared.Tests.VFXTest).run()
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local Shared = script.Parent.Parent
local Enums = require(Shared:WaitForChild("Enums"))
local ProjectileEnums = require(Shared:WaitForChild("ProjectileEnums"))
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local VFXData = require(Shared:WaitForChild("Data"):WaitForChild("VFXData"))
local CombatVFXUtil = require(Shared:WaitForChild("Util"):WaitForChild("CombatVFXUtil"))
local UnitFlashVFX = require(Shared:WaitForChild("Util"):WaitForChild("UnitFlashVFX"))

local VFXTest = {}

type ElementType = "None" | "Fire" | "Water" | "Lightning" | "Nature" | "Earth" | "Light" | "Dark"
type VFXQuality = "Low" | "Medium" | "High"

local function checkElementCoverage(check: (boolean, string) -> (), element: ElementType)
	check(VFXData.Projectile[element] ~= nil and VFXData.Impact[element] ~= nil
		and VFXData.Area[element] ~= nil and VFXData.UnitFlash[element] ~= nil and VFXData.Aura[element] ~= nil, `Coverage {element}`)
end

local function pickElement(index: number): ElementType
	if index == 1 then return "None"
	elseif index == 2 then return "Fire"
	elseif index == 3 then return "Water"
	elseif index == 4 then return "Lightning"
	elseif index == 5 then return "Nature"
	elseif index == 6 then return "Earth"
	elseif index == 7 then return "Light"
	else return "Dark"
	end
end

local function dummy(parent: Instance, name: string, position: Vector3): Model
	local model = Instance.new("Model")
	model.Name = name
	local head = Instance.new("Part")
	head.Name = "Head"
	head.Anchored = true
	head.CanCollide = false
	head.Position = position
	head.Parent = model
	model.PrimaryPart = head
	model.Parent = parent
	return model
end

function VFXTest.run(): number
	assert(RunService:IsStudio() and RunService:IsClient(), "Run VFXTest on a Studio client")
	local count = 0
	local function check(condition: boolean, message: string)
		assert(condition, message)
		count += 1
	end
	local model = dummy(workspace, "VFXUnitTest", Vector3.new(0, -1000, 0))
	local oldQuality = CombatVFXUtil.getQuality()
	local ok, problem = pcall(function()
		local expected = { "None", "Nature", "Fire", "Water", "None", "Fire", "Water", "Dark", "None", "Fire" }
		local projectiles = DataLoader.loadProjectileRows()
		for id, element in expected do check(projectiles[id].ElementType == element, `Migration {id}`) end
		checkElementCoverage(check, "None")
		checkElementCoverage(check, "Fire")
		checkElementCoverage(check, "Water")
		checkElementCoverage(check, "Lightning")
		checkElementCoverage(check, "Nature")
		checkElementCoverage(check, "Earth")
		checkElementCoverage(check, "Light")
		checkElementCoverage(check, "Dark")
		check(Enums.parseElementType("Normal") == nil and Enums.parseElementType("Poison") == nil, "Strict public enum")
		for id, row in DataLoader.loadUnitRows() do
			check(Enums.parseElementType(row.ElementType) ~= nil, "Unit element must be valid")
			if id == 107 then check(row.ElementType == "Dark", "Reaper uses UnitDataSheet Dark") end
		end
		CombatVFXUtil.setQuality("Low")
		check(CombatVFXUtil.burstCount(0) == 0 and CombatVFXUtil.burstCount(1) >= 1, "Quality Low")
		CombatVFXUtil.setQuality("Medium")
		check(CombatVFXUtil.burstCount(0) == 0 and CombatVFXUtil.burstCount(1) >= 1, "Quality Medium")
		CombatVFXUtil.setQuality("High")
		check(CombatVFXUtil.burstCount(0) == 0 and CombatVFXUtil.burstCount(1) >= 1, "Quality High")
		check(math.abs(UnitFlashVFX.pulseDuration("Water", 1.3, 1) - 0.3) < 1e-6, "Truncated 1.3s pulse")
		local now = workspace:GetServerTimeNow()
		UnitFlashVFX.hit(model, now)
		local first = UnitFlashVFX.getState(model)
		assert(first ~= nil)
		local highlight = model:FindFirstChild("CombatHighlight")
		UnitFlashVFX.hit(model, now + 0.1)
		local second = UnitFlashVFX.getState(model)
		check(second ~= nil and second.HitEndTime == first.HitEndTime, "Repeated hit ignored")
		local water = { EffectInstanceId = "water", ElementType = Enums.ElementTypes.Water, AppliedAt = now, EndTime = now + 2 }
		local dark = { EffectInstanceId = "dark", ElementType = Enums.ElementTypes.Dark, AppliedAt = now + 0.5, EndTime = now + 2.5 }
		UnitFlashVFX.sync(model, { water }, now)
		UnitFlashVFX.update(now)
		local active = UnitFlashVFX.getState(model)
		check(active ~= nil and active.ActiveId == "water" and active.HitEndTime == 0, "Debuff preempts hit")
		UnitFlashVFX.sync(model, { water, dark }, now + 0.5)
		UnitFlashVFX.hit(model, now + 0.6)
		UnitFlashVFX.update(now + 1.5)
		active = UnitFlashVFX.getState(model)
		check(active ~= nil and active.ActiveId == "water" and active.QueueCount == 2, "FIFO and hit suppression")
		UnitFlashVFX.sync(model, { water, dark }, now + 1.5)
		local refreshed = UnitFlashVFX.getState(model)
		check(refreshed ~= nil and refreshed.QueueCount == 2, "Same ID refresh does not duplicate")
		UnitFlashVFX.update(now + 2)
		local nextActive = UnitFlashVFX.getState(model)
		check(nextActive ~= nil and nextActive.ActiveId == "dark", "Next debuff activates")
		UnitFlashVFX.update(now + 2.5)
		active = UnitFlashVFX.getState(model)
		check(active ~= nil and active.ActiveId == nil and active.QueueCount == 0, "Waiting did not extend EndTime")
		check(model:FindFirstChild("CombatHighlight") == highlight, "Highlight reused")
		UnitFlashVFX.sync(model, { water, { EffectInstanceId = "expired", ElementType = "Fire", AppliedAt = now, EndTime = now + 1 } }, now)
		UnitFlashVFX.update(now + 2)
		local expired = UnitFlashVFX.getState(model)
		check(expired ~= nil and expired.QueueCount == 0, "Waiting debuff expires unseen")
		UnitFlashVFX.sync(model, { water }, now)
		UnitFlashVFX.update(now)
		UnitFlashVFX.sync(model, {}, now + 0.1)
		UnitFlashVFX.update(now + 0.1)
		local removed = UnitFlashVFX.getState(model)
		check(removed ~= nil and removed.ActiveId == nil, "Early removal")
		local part = model.PrimaryPart :: BasePart
		local reusedBeam: Beam? = nil
		local previousCount = 0
		for _, shape in { ProjectileEnums.ShapeType.Arrow, ProjectileEnums.ShapeType.Orb, ProjectileEnums.ShapeType.Bolt } do
			for index = 1, 8 do
				local element = pickElement(index)
				CombatVFXUtil.applyProjectile(part, element :: Enums.ElementType, 1, shape)
				local trail = part:FindFirstChildWhichIsA("Trail")
				check(trail ~= nil and trail.Enabled, `Trail survives missing texture {element}`)
				local beam = part:FindFirstChildWhichIsA("Beam")
				assert(beam and beam.Attachment0 and beam.Attachment1)
				local extendsForward = beam.Attachment1.Position.Z < beam.Attachment0.Position.Z
				check(beam.Enabled and extendsForward == (shape == "Arrow"), `Silhouette direction {shape}/{element}`)
				local countNow = #part:GetDescendants()
				check(reusedBeam == nil or (reusedBeam == beam and previousCount == countNow), "Stable pooled effects")
				reusedBeam = beam
				previousCount = countNow
				CombatVFXUtil.stopProjectile(part, true)
				check(not beam.Enabled and trail ~= nil and not trail.Enabled, "Pooled silhouette cleared")
			end
		end
		model:Destroy()
		UnitFlashVFX.update(now + 3)
		check(UnitFlashVFX.getState(model) == nil, "Destroyed unit cleanup")
	end)
	UnitFlashVFX.remove(model)
	model:Destroy()
	CombatVFXUtil.setQuality(oldQuality :: Enums.VFXQuality)
	assert(ok, tostring(problem))
	print(`[VFXTest] {count} checks passed`)
	return count
end

-- Client-only 100-unit/400-aura load, all elements, bursts and real-radius circles.
-- Pair with existing ProjectileTestService.runAll() on the server for moving 100-projectile tests.
function VFXTest.stress(unitCount: number?): () -> ()
	assert(RunService:IsStudio() and RunService:IsClient(), "Studio client only")
	local units = workspace:FindFirstChild("Units")
	assert(units ~= nil, "Start a Game play session first")
	local camera = workspace.CurrentCamera
	local origin = if camera ~= nil then camera.CFrame.Position + camera.CFrame.LookVector * 20 else Vector3.new(0, 5, 0)
	local models: { Model } = {}
	local projectiles: { Part } = {}
	local now = workspace:GetServerTimeNow()
	for i = 1, math.clamp(unitCount or 100, 1, 200) do
		local position = origin + Vector3.new((i % 10) * 3, 0, math.floor(i / 10) * 3)
		local model = dummy(units, `VFXStress_{i}`, position)
		model:SetAttribute("AuraTypes", "AttackBonus|AttackSpeedBonus|DamageReduction|HealthRegen")
		table.insert(models, model)
		local element = pickElement((i - 1) % 8 + 1)
		model:SetAttribute("DebuffVFX", HttpService:JSONEncode({
			{ EffectInstanceId = `water_{i}`, ElementType = "Water", AppliedAt = now, EndTime = now + 2 },
			{ EffectInstanceId = `dark_{i}`, ElementType = "Dark", AppliedAt = now, EndTime = now + 2.5 },
		}))
		CombatVFXUtil.impact(element :: Enums.ElementType, position)
		if i <= 8 then CombatVFXUtil.area(element :: Enums.ElementType, position, 2) end
		local part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.Size = Vector3.one * 0.25
		part.Position = position + Vector3.new(0, 3, 0)
		part.Parent = workspace
		CombatVFXUtil.applyProjectile(part, element :: Enums.ElementType, 1)
		table.insert(projectiles, part)
	end
	local cleaned = false
	local function cleanup()
		if cleaned then return end
		cleaned = true
		for _, model in models do UnitFlashVFX.remove(model); model:Destroy() end
		for _, part in projectiles do CombatVFXUtil.stopProjectile(part, true); part:Destroy() end
	end
	task.delay(10, cleanup)
	return cleanup
end

return VFXTest
