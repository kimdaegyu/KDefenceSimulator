-- Executes the production playAttack/playSfx bodies. Does not emulate asset audio playback.
local now, checks = 0, 0
local os = {clock=function() return now end}
local Enums = {MatchPhase={Ended='Ended'},UnitState={Attacking='Attacking'},RangeType={Melee='Melee',Ranged='Ranged'},parseSoundKey=function(key) return key end}
local isInitialized, currentPhase = true, 'Playing'
local failedAssets, modelBindings, played = {}, {}, {}
local common = {Id=18,AssetId='common',SoundKey='UnitAttackMelee'}
local specific = {Id=118,AssetId='specific',SoundKey='UnitAttackMelee'}
local SoundManager = {}
local soundDataModule = {
	resolve=function(_,unitType) return if unitType==2 then specific else common end,
	getCommon=function() return common end,
}
local function warnOnce(_,message) error(message) end
local function playResolved(row,options,_fallback)
	table.insert(played,{Row=row.Id,UnitId=options.UnitId,Position=options.Position})
	return true
end
function SoundManager.playUnitAction() error('Melee attack must not bypass common-row resolution') end
function SoundManager.playPredictedHit() end
local UnitData = {getUnit=function() return {RangeType='Melee'} end}
local function stopAttackWatch(binding) if binding.AttackWatch then binding.AttackWatch:Disconnect(); binding.AttackWatch=nil end end
local function attackSoundDelay() return 0.2 end
local function warmSwingSounds() end
local currentTrack = nil
local function findAttackTrack() return currentTrack end
local function trackReachedHit(track) return track.TimePosition >= 0.2 end
local function clipElapsed(track) return track.TimePosition end
local function modelPosition(model) return model.Position end
local target = {Position='target-position'}
local function findUnitModel() return target end
local function isTowerModel() return false end
local watches={}
local RunService={Heartbeat={Connect=function(_,fn)
	local watch={Connected=true,Callback=fn}; function watch:Disconnect() self.Connected=false end
	table.insert(watches,watch); return watch
end}}
local function tick(dt)
	now+=dt
	for _,watch in watches do if watch.Connected then watch.Callback() end end
end
local function check(ok,message) checks+=1; assert(ok,message) end
local function unit(id)
	local model={Parent=true,Position='attacker-position',Attrs={UnitType=id,UnitState='Attacking',AttackTargetId=10}}
	function model:GetAttribute(name) return self.Attrs[name] end
	local binding={LastSwing=0}; modelBindings[model]=binding
	return model,binding
end

-- INSERT PRODUCTION FUNCTIONS

local model,binding=unit(1)
playAttack(model,1,binding)
tick(0.1); check(#played==0,'no sound before hit timing')
tick(0.11); check(#played==1 and played[1].Row==18,'missing animation still uses common melee row at hit delay')
check(played[1].UnitId==1 and played[1].Position=='attacker-position','unit-specific selection and spatial origin preserved')
tick(0.5); check(#played==1,'same attack plays once')
playAttack(model,1,binding); tick(0.3); check(#played==1,'repeated swing notification ignored')
playAttack(model,2,binding); tick(0.21); check(#played==2,'next short-cycle swing is not lost to extra 0.75s wait')
local custom,customBinding=unit(2)
playAttack(custom,1,customBinding); tick(0.21)
check(played[#played].Row==118,'specific melee row remains preferred')
failedAssets.specific=true
playAttack(custom,2,customBinding); tick(0.21)
check(played[#played].Row==18,'failed specific asset can fall back to common')
local cancelled,cancelBinding=unit(1)
local count=#played
playAttack(cancelled,1,cancelBinding); cancelled.Attrs.UnitState='Idle'; tick(0.21)
check(#played==count,'cancelled attack does not produce late ghost sound')
local tracked,trackBinding=unit(1)
currentTrack={TimePosition=0}
playAttack(tracked,1,trackBinding); tick(0.05)
currentTrack.TimePosition=0.21; tick(0.02)
check(#played==count+1,'replicated animation hit timing still takes precedence')
print('OK '..checks..' melee sound regression checks (logic only; asset audibility requires Studio/live test)')
