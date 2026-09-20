local tests = requireModule("VFXTest")
tests.run()

local data = requireModule("VFXData")
local util = requireModule("CombatVFXUtil")
local flash = requireModule("UnitFlashVFX")
-- A pooled model may return as a different unit between scheduler ticks.
do
	local model = Instance.new("Model")
	model.Parent = workspace
	model:SetAttribute("InstanceId", 101)
	flash.hit(model, clock)
	model:SetAttribute("InstanceId", 102)
	flash.update(clock)
	assert(flash.getState(model) == nil, "Pooled unit identity clears old flash")
	flash.hit(model, clock)
	model:SetAttribute("InstanceId", 103)
	flash.hit(model, clock + 0.1)
	assert(flash.getState(model).HitEndTime == clock + 0.6, "New identity accepts hit immediately")
	flash.remove(model)
	model:Destroy()
end
-- Count real calls to TweenService: 2.0s -> 4 pulses, 1.3s -> 3 with a 0.3s tail.
for _, duration in { 2, 1.3 } do
	local model = Instance.new("Model")
	local part = Instance.new("Part")
	part.Parent = model
	model.PrimaryPart, model.Parent = part, workspace
	local start = clock
	local before = #tweenLog
	flash.sync(model, {{ EffectInstanceId="timed", ElementType="Water", AppliedAt=start, EndTime=start+duration }}, start)
	for t = 0, duration, 0.5 do flash.update(start+t) end
	assert(#tweenLog - before == math.ceil(duration / 0.5), "Pulse count")
	assert(math.abs(tweenLog[#tweenLog].Duration - (if duration == 1.3 then 0.3 else 0.5)) < 1e-6, "Final pulse")
	flash.remove(model)
	model:Destroy()
end

-- Empty assets skip emission; quality changes update live emitters once; destroyed instances never reenter pools.
local part = Instance.new("Part")
part.Parent = workspace
local origin = Instance.new("Attachment")
origin.Parent = part
local emitter = util.acquireEmitter(origin, "Fire_Aura", 2)
assert(not emitter.Enabled and emitter.Rate == 0, "Empty texture must not emit")
-- Test-local override only; source workbooks are untouched.
local original = data.Particle.Fire_Aura.ParticleTextureAssetId
data.Particle.Fire_Aura.ParticleTextureAssetId = "123"
util.configureEmitter(emitter, "Fire_Aura")
util.startEmitter(emitter, 2)
util.setQuality("Low")
assert(emitter.Rate == 1 and emitter.Enabled, "Low quality live rate")
util.releaseEmitter(emitter)
assert(not emitter.Enabled and util.getCounts().Leases == 1, "Deferred return")
advance(1)
assert(util.getCounts().Leases == 0, "Expiry returns pooled emitter")
local reused = util.acquireEmitter(origin, "Water_Aura", 2)
assert(reused == emitter and reused.Texture == "" and not reused.Enabled, "Pool clears old texture/rate")
part:Destroy()
util.releaseEmitter(reused, true)
local newOrigin = Instance.new("Attachment")
newOrigin.Parent = workspace
local nextEmitter = util.acquireEmitter(newOrigin, "Water_Aura", 2)
assert(nextEmitter ~= reused, "Destroyed emitter not recycled")
util.releaseEmitter(nextEmitter, true)
newOrigin:Destroy()
data.Particle.Fire_Aura.ParticleTextureAssetId = original
local retiringPart = Instance.new("Part")
retiringPart.Parent = workspace
local retiringOrigin = Instance.new("Attachment")
retiringOrigin.Parent = retiringPart
local retiringEmitter = util.acquireEmitter(retiringOrigin, "Water_Aura", 2)
util.releaseEmitter(retiringEmitter)
retiringPart:Destroy()
advance(1)
assert(util.getCounts().Leases == 0, "Destroyed parent during deferred release is safe")
util.clear()
assert(util.getCounts().Continuous == 0 and util.getCounts().Leases == 0, "Pool cleanup")

-- Server owns independent EndTimes, refresh identity and early removal.
local status = requireModule("StatusEffectService")
status.init()
local id = status.applyTimed(1, "Slow", 2, "Water", 2)
advance(0.5)
local darkId = status.applyTimed(1, "Curse", 2, "Dark", 2)
local rows = status.getActive(1)
assert(#rows == 2 and rows[2].EndTime - rows[1].EndTime == 0.5, "Independent EndTimes")
status.applyTimed(1, "Slow", 2, "Water", 1.3, id)
assert(#status.getActive(1) == 2, "Refresh keeps identity")
status.remove(1, id)
assert(status.getActive(1)[1].EffectInstanceId == darkId, "Early removal")
advance(2)
status.step()
assert(#status.getActive(1) == 0, "Server expiry")

-- Mutate only the in-memory StringValue fixture to exercise strict loader failures.
local originalSheet = sheets.ParticleVFXDataSheet
for _, mutation in {
	string.gsub(originalSheet, "None_Projectile,None", "None_Projectile,Normal", 1),
	string.gsub(originalSheet, "0.22,0.4", "0.5,0.4", 1),
	string.gsub(originalSheet, 'None_Projectile,None,""', 'None_Projectile,None,"bad-id"', 1),
} do
	sheets.ParticleVFXDataSheet = mutation
	cache.VFXData = nil
	assert(not pcall(requireModule, "VFXData"), "Invalid data must fail")
end
sheets.ParticleVFXDataSheet = originalSheet
cache.VFXData = nil
assert(requireModule("VFXData").Element.None ~= nil)
print("[VFXRuntime] pulse counts, pooling, quality, status expiry and invalid-data checks passed")
