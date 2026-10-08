--!strict
--[[
	SettingsSync
	역할: 서버 확정값과 로컬 미리보기·대기 patch 를 나누는 순수 상태 기계.
	      원격 호출과 인스턴스는 SettingsController 가 담당합니다.
]]

local SettingsRules = require(script.Parent:WaitForChild("SettingsRules"))

export type SettingsData = SettingsRules.SettingsData
export type SettingsPatch = SettingsRules.SettingsPatch
export type Status = "loading" | "applying" | "applied" | "failed"

export type SendRequest = {
	requestId: number,
	patch: { [string]: number | boolean },
}

export type Ack = {
	ok: boolean?,
	requestId: number?,
	revision: number?,
	reason: string?,
	settings: any,
}

type Inflight = {
	requestId: number,
	patch: SettingsPatch,
	attempt: number,
	phase: "waiting" | "backoff",
	nextAt: number,
}

export type State = {
	loaded: boolean,
	confirmed: SettingsData,
	pending: SettingsPatch,
	preview: SettingsPatch,
	inflight: Inflight?,
	revision: number,
	nextRequestId: number,
	sendAt: number?,
	status: Status,
}

local SettingsSync = {}

local function copyPatch(patch: SettingsPatch): SettingsPatch
	return {
		BGMVolume = patch.BGMVolume,
		SFXVolume = patch.SFXVolume,
		ShowDamageText = patch.ShowDamageText,
		ShowHealthNumbers = patch.ShowHealthNumbers,
		ReducedVFX = patch.ReducedVFX,
	}
end

local function overlay(base: SettingsData, patch: SettingsPatch): SettingsData
	local nextSettings = SettingsRules.copySettings(base)
	if patch.BGMVolume ~= nil then
		nextSettings.BGMVolume = patch.BGMVolume
	end
	if patch.SFXVolume ~= nil then
		nextSettings.SFXVolume = patch.SFXVolume
	end
	if patch.ShowDamageText ~= nil then
		nextSettings.ShowDamageText = patch.ShowDamageText
	end
	if patch.ShowHealthNumbers ~= nil then
		nextSettings.ShowHealthNumbers = patch.ShowHealthNumbers
	end
	if patch.ReducedVFX ~= nil then
		nextSettings.ReducedVFX = patch.ReducedVFX
	end
	return nextSettings
end

function SettingsSync.isLoaded(state: State): boolean
	return state.loaded
end

function SettingsSync.status(state: State): Status
	return state.status
end

function SettingsSync.hasPending(state: State): boolean
	return SettingsRules.patchCount(state.pending) > 0
end

function SettingsSync.hasPreview(state: State): boolean
	return SettingsRules.patchCount(state.preview) > 0
end

function SettingsSync.hasUnacked(state: State): boolean
	return state.inflight ~= nil or SettingsSync.hasPending(state) or SettingsSync.hasPreview(state)
end

function SettingsSync.create(defaults: SettingsData): State
	return {
		loaded = false,
		confirmed = SettingsRules.copySettings(defaults),
		pending = {},
		preview = {},
		inflight = nil,
		revision = 0,
		nextRequestId = 1,
		sendAt = nil,
		status = "loading",
	}
end

function SettingsSync.effective(state: State): SettingsData
	local settings = SettingsRules.copySettings(state.confirmed)
	if state.inflight ~= nil then
		settings = overlay(settings, state.inflight.patch)
	end
	settings = overlay(settings, state.pending)
	return overlay(settings, state.preview)
end

local function refreshIdleStatus(state: State)
	if not state.loaded then
		state.status = "loading"
		return
	end
	if state.inflight ~= nil or SettingsSync.hasPending(state) then
		state.status = "applying"
		return
	end
	state.status = "applied"
	state.sendAt = nil
end

local function confirmedValue(state: State, key: string): number | boolean
	local settings = state.confirmed
	if key == "BGMVolume" then
		return settings.BGMVolume
	elseif key == "SFXVolume" then
		return settings.SFXVolume
	elseif key == "ShowDamageText" then
		return settings.ShowDamageText
	elseif key == "ShowHealthNumbers" then
		return settings.ShowHealthNumbers
	end
	return settings.ReducedVFX
end

local function inflightValue(state: State, key: string): number | boolean | nil
	local inflight = state.inflight
	if inflight == nil then
		return nil
	end
	local patch = inflight.patch
	if key == "BGMVolume" then
		return patch.BGMVolume
	elseif key == "SFXVolume" then
		return patch.SFXVolume
	elseif key == "ShowDamageText" then
		return patch.ShowDamageText
	elseif key == "ShowHealthNumbers" then
		return patch.ShowHealthNumbers
	elseif key == "ReducedVFX" then
		return patch.ReducedVFX
	end
	return nil
end

local function writePending(state: State, key: string, value: number | boolean)
	local patch = state.pending
	if key == "BGMVolume" then
		patch.BGMVolume = value :: number
	elseif key == "SFXVolume" then
		patch.SFXVolume = value :: number
	elseif key == "ShowDamageText" then
		patch.ShowDamageText = value :: boolean
	elseif key == "ShowHealthNumbers" then
		patch.ShowHealthNumbers = value :: boolean
	elseif key == "ReducedVFX" then
		patch.ReducedVFX = value :: boolean
	end
end

local function clearPendingKey(state: State, key: string)
	local patch = state.pending
	if key == "BGMVolume" then
		patch.BGMVolume = nil
	elseif key == "SFXVolume" then
		patch.SFXVolume = nil
	elseif key == "ShowDamageText" then
		patch.ShowDamageText = nil
	elseif key == "ShowHealthNumbers" then
		patch.ShowHealthNumbers = nil
	elseif key == "ReducedVFX" then
		patch.ReducedVFX = nil
	end
end

local function writePreview(state: State, key: string, value: number?)
	if key == "BGMVolume" then
		state.preview.BGMVolume = value
	elseif key == "SFXVolume" then
		state.preview.SFXVolume = value
	end
end

local function publish(state: State, key: string, value: number | boolean, now: number, immediate: boolean)
	local inflight = inflightValue(state, key)
	if inflight == nil and confirmedValue(state, key) == value then
		clearPendingKey(state, key)
	else
		writePending(state, key, value)
	end
	writePreview(state, key, nil)
	if SettingsSync.hasPending(state) then
		state.status = "applying"
		state.sendAt = if immediate then now else now + SettingsRules.DEBOUNCE_SECONDS
	else
		refreshIdleStatus(state)
	end
end

function SettingsSync.edit(state: State, key: string, value: number | boolean, now: number, immediate: boolean): boolean
	if not state.loaded then
		return false
	end
	if key == "BGMVolume" or key == "SFXVolume" then
		if typeof(value) ~= "number" or not SettingsRules.isFiniteNumber(value) then
			return false
		end
		publish(state, key, SettingsRules.normalizeVolume(value), now, immediate)
		return true
	end
	if key == "ShowDamageText" or key == "ShowHealthNumbers" or key == "ReducedVFX" then
		if typeof(value) ~= "boolean" then
			return false
		end
		publish(state, key, value, now, immediate)
		return true
	end
	return false
end

function SettingsSync.preview(state: State, key: string, value: number): boolean
	if not state.loaded or (key ~= "BGMVolume" and key ~= "SFXVolume") then
		return false
	end
	if not SettingsRules.isFiniteNumber(value) then
		return false
	end
	writePreview(state, key, SettingsRules.normalizeVolume(value))
	return true
end

function SettingsSync.commitPreview(state: State, now: number)
	if not state.loaded then
		state.preview = {}
		return
	end
	if state.preview.BGMVolume ~= nil then
		publish(state, "BGMVolume", state.preview.BGMVolume, now, true)
	end
	if state.preview.SFXVolume ~= nil then
		publish(state, "SFXVolume", state.preview.SFXVolume, now, true)
	end
	state.preview = {}
end

function SettingsSync.restoreDefaults(state: State, now: number): boolean
	if not state.loaded then
		return false
	end
	local defaults = SettingsRules.defaultSettings()
	state.preview = {}
	publish(state, "BGMVolume", defaults.BGMVolume, now, true)
	publish(state, "SFXVolume", defaults.SFXVolume, now, true)
	publish(state, "ShowDamageText", defaults.ShowDamageText, now, true)
	publish(state, "ShowHealthNumbers", defaults.ShowHealthNumbers, now, true)
	publish(state, "ReducedVFX", defaults.ReducedVFX, now, true)
	return true
end

local function takePending(state: State, now: number): SendRequest?
	if state.inflight ~= nil or not SettingsSync.hasPending(state) then
		return nil
	end
	if state.sendAt == nil or now < state.sendAt then
		return nil
	end

	local requestId = state.nextRequestId
	state.nextRequestId += 1
	local patch = copyPatch(state.pending)
	state.pending = {}
	state.sendAt = nil
	state.inflight = {
		requestId = requestId,
		patch = patch,
		attempt = 0,
		phase = "waiting",
		nextAt = now + SettingsRules.ACK_TIMEOUT_SECONDS,
	}
	state.status = "applying"
	return {
		requestId = requestId,
		patch = SettingsRules.packPatch(patch),
	}
end

local function failInflight(state: State)
	local inflight = state.inflight
	state.inflight = nil
	if inflight ~= nil then
		local patch = inflight.patch
		if state.pending.BGMVolume == nil and patch.BGMVolume ~= nil then
			state.pending.BGMVolume = patch.BGMVolume
		end
		if state.pending.SFXVolume == nil and patch.SFXVolume ~= nil then
			state.pending.SFXVolume = patch.SFXVolume
		end
		if state.pending.ShowDamageText == nil and patch.ShowDamageText ~= nil then
			state.pending.ShowDamageText = patch.ShowDamageText
		end
		if state.pending.ShowHealthNumbers == nil and patch.ShowHealthNumbers ~= nil then
			state.pending.ShowHealthNumbers = patch.ShowHealthNumbers
		end
		if state.pending.ReducedVFX == nil and patch.ReducedVFX ~= nil then
			state.pending.ReducedVFX = patch.ReducedVFX
		end
	end
	state.sendAt = nil
	state.status = "failed"
end

local function beginBackoff(state: State, now: number): SendRequest?
	local inflight = state.inflight
	if inflight == nil then
		return nil
	end
	if inflight.attempt >= SettingsRules.MAX_RETRIES then
		failInflight(state)
		return nil
	end
	local delay = SettingsRules.RETRY_DELAYS[inflight.attempt + 1]
	inflight.phase = "backoff"
	inflight.nextAt = now + delay
	state.status = "applying"
	return nil
end

function SettingsSync.tick(state: State, now: number): SendRequest?
	local inflight = state.inflight
	if inflight ~= nil and now >= inflight.nextAt then
		if inflight.phase == "waiting" then
			return beginBackoff(state, now)
		end
		inflight.attempt += 1
		inflight.phase = "waiting"
		inflight.nextAt = now + SettingsRules.ACK_TIMEOUT_SECONDS
		state.status = "applying"
		return {
			requestId = inflight.requestId,
			patch = SettingsRules.packPatch(inflight.patch),
		}
	end
	return takePending(state, now)
end

function SettingsSync.flush(state: State, now: number): SendRequest?
	SettingsSync.commitPreview(state, now)
	if state.inflight ~= nil then
		if SettingsSync.hasPending(state) then
			state.sendAt = now
			state.status = "applying"
		end
		return nil
	end
	if SettingsSync.hasPending(state) then
		state.sendAt = now
	end
	return SettingsSync.tick(state, now)
end

function SettingsSync.retry(state: State, now: number): SendRequest?
	if state.status ~= "failed" then
		return nil
	end
	state.status = "applying"
	state.sendAt = now
	return SettingsSync.tick(state, now)
end

function SettingsSync.nextWake(state: State): number?
	local inflight = state.inflight
	if inflight ~= nil then
		return inflight.nextAt
	end
	if SettingsSync.hasPending(state) then
		return state.sendAt
	end
	return nil
end

local function acceptConfirmed(state: State, settings: any, revision: number?)
	if typeof(revision) == "number" and revision == revision and revision >= state.revision then
		state.revision = revision
		state.confirmed = SettingsRules.readSettings(settings)
	end
end

function SettingsSync.onAck(state: State, ack: any, now: number): string
	if typeof(ack) ~= "table" or typeof(ack.requestId) ~= "number" then
		return "ignored"
	end
	local inflight = state.inflight
	if inflight == nil or ack.requestId ~= inflight.requestId then
		return "stale"
	end

	if ack.ok == true then
		acceptConfirmed(state, ack.settings, ack.revision)
		state.inflight = nil
		if SettingsSync.hasPending(state) then
			state.status = "applying"
			if state.sendAt == nil or state.sendAt < now then
				state.sendAt = now
			end
		else
			state.status = "applied"
			state.sendAt = nil
		end
		return "ok"
	end

	local reason = if typeof(ack.reason) == "string" then ack.reason else "rejected"
	if reason == "rate" or reason == "loading" then
		beginBackoff(state, now)
		return reason
	end

	acceptConfirmed(state, ack.settings, ack.revision)
	state.inflight = nil
	if SettingsSync.hasPending(state) then
		state.status = "applying"
		if state.sendAt == nil or state.sendAt < now then
			state.sendAt = now
		end
	else
		state.status = "applied"
		state.sendAt = nil
	end
	return reason
end

local function syncLocked(state: State, key: string): boolean
	if inflightValue(state, key) ~= nil then
		return true
	end
	local pending = state.pending
	local preview = state.preview
	if key == "BGMVolume" then
		return pending.BGMVolume ~= nil or preview.BGMVolume ~= nil
	elseif key == "SFXVolume" then
		return pending.SFXVolume ~= nil or preview.SFXVolume ~= nil
	elseif key == "ShowDamageText" then
		return pending.ShowDamageText ~= nil
	elseif key == "ShowHealthNumbers" then
		return pending.ShowHealthNumbers ~= nil
	elseif key == "ReducedVFX" then
		return pending.ReducedVFX ~= nil
	end
	return false
end

function SettingsSync.onSync(state: State, settings: any, revision: number)
	local incoming = SettingsRules.readSettings(settings)
	local incomingRevision = if typeof(revision) == "number" and revision == revision then revision else state.revision
	if not state.loaded then
		state.loaded = true
		state.confirmed = incoming
		state.revision = incomingRevision
		refreshIdleStatus(state)
		return
	end
	if incomingRevision < state.revision then
		return
	end
	state.revision = incomingRevision
	local merged = SettingsRules.copySettings(state.confirmed)
	if not syncLocked(state, "BGMVolume") then
		merged.BGMVolume = incoming.BGMVolume
	end
	if not syncLocked(state, "SFXVolume") then
		merged.SFXVolume = incoming.SFXVolume
	end
	if not syncLocked(state, "ShowDamageText") then
		merged.ShowDamageText = incoming.ShowDamageText
	end
	if not syncLocked(state, "ShowHealthNumbers") then
		merged.ShowHealthNumbers = incoming.ShowHealthNumbers
	end
	if not syncLocked(state, "ReducedVFX") then
		merged.ReducedVFX = incoming.ReducedVFX
	end
	state.confirmed = merged
end

return SettingsSync
