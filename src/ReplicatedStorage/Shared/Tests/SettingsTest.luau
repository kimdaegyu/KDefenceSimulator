--!strict
-- Studio Client Command Bar: require(game.ReplicatedStorage.Shared.Tests.SettingsTest).run()
local Shared = script.Parent.Parent
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local SettingsRules = require(Shared:WaitForChild("SettingsRules"))
local SettingsSync = require(Shared:WaitForChild("SettingsSync"))

local SettingsTest = {}

function SettingsTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	check(PlayerDataSchema.VERSION == 2, "schema version stays 2")
	local defaults = PlayerDataSchema.defaultSettings()
	check(defaults.BGMVolume == 1 and defaults.SFXVolume == 1, "default volumes are 100%")
	check(defaults.ShowDamageText == true and defaults.ShowHealthNumbers == true, "default display flags on")
	check(defaults.ReducedVFX == false, "reduced vfx defaults off")

	local created = PlayerDataSchema.createDefault()
	check(created.Settings.ShowHealthNumbers == true and created.Settings.ReducedVFX == false, "createDefault includes new settings")

	local kept = PlayerDataSchema.reconcile({
		Items = { Gold = 42, Ruby = 3 },
		Deck = { MainTower = 7, UnitSlot1 = 101 },
		Settings = { BGMVolume = 0.4, ShowDamageText = false },
		Units = { Unit_101 = { Level = 4, TotalFragments = 2, RemainingFragments = 1 } },
	})
	check(kept.Version == 2, "reconcile keeps version 2")
	check(kept.Items.Gold == 42 and kept.Items.Ruby == 3, "reconcile preserves currency")
	check(kept.Deck.MainTower == 7 and kept.Deck.UnitSlot1 == 101, "reconcile preserves deck")
	check(kept.Units.Unit_101 ~= nil and kept.Units.Unit_101.Level == 4, "reconcile preserves units")
	check(kept.Settings.BGMVolume == 0.4 and kept.Settings.SFXVolume == 1, "existing volume is kept and missing volume is filled")
	check(kept.Settings.ShowDamageText == false, "existing damage flag is kept")
	check(kept.Settings.ShowHealthNumbers == true and kept.Settings.ReducedVFX == false, "missing new flags are filled")

	local badBool = PlayerDataSchema.reconcile({
		Settings = { ShowHealthNumbers = "false", ReducedVFX = "true", ShowDamageText = 0 },
	})
	check(badBool.Settings.ShowHealthNumbers == true, "string false is not a boolean")
	check(badBool.Settings.ReducedVFX == false, "string true is not a boolean")
	check(badBool.Settings.ShowDamageText == true, "numeric boolean is rejected")

	local badVolume = PlayerDataSchema.reconcile({
		Settings = { BGMVolume = 0 / 0, SFXVolume = math.huge },
	})
	check(badVolume.Settings.BGMVolume == 1 and badVolume.Settings.SFXVolume == 1, "non-finite volumes fall back")

	local clampOk, clampPatch = SettingsRules.validatePatch({ BGMVolume = 1.4, SFXVolume = -0.25 })
	check(clampOk and clampPatch ~= nil and clampPatch.BGMVolume == 1 and clampPatch.SFXVolume == 0, "finite out-of-range volumes clamp")
	local roundedOk, rounded = SettingsRules.validatePatch({ BGMVolume = 0.333 })
	check(roundedOk and rounded ~= nil and rounded.BGMVolume == 0.33, "volume normalizes to 0.01")
	check(SettingsRules.volumeToPercent(1) == 100 and SettingsRules.percentToVolume(0) == 0, "percent conversion")

	check(select(1, SettingsRules.validatePatch({ BGMVolume = 0 / 0, SFXVolume = 1 })) == false, "NaN rejects the whole patch")
	check(select(1, SettingsRules.validatePatch({ ShowDamageText = "false" })) == false, "string boolean rejects the patch")
	check(select(1, SettingsRules.validatePatch({ BGMVolume = 0.5, Gold = 999 })) == false, "unknown key rejects the patch")
	check(select(1, SettingsRules.validatePatch({})) == false, "empty patch is rejected")
	local falseOk, falsePatch = SettingsRules.validatePatch({ ReducedVFX = false, ShowHealthNumbers = false })
	check(falseOk and falsePatch ~= nil and falsePatch.ReducedVFX == false and falsePatch.ShowHealthNumbers == false, "real false is preserved")

	check(SettingsRules.decideRequest(nil, 1) == "apply", "first request applies")
	check(SettingsRules.decideRequest(4, 4) == "duplicate", "same request id is a duplicate")
	check(SettingsRules.decideRequest(4, 3) == "stale", "older request id is stale")
	check(SettingsRules.decideRequest(4, 0) == "invalid", "non-positive request id is invalid")
	check(SettingsRules.decideRequest(4, 0 / 0) == "invalid", "NaN request id is invalid")

	local stamps = {}
	local limited = false
	for index = 1, 10 do
		local allowed, nextStamps = SettingsRules.allowRequest(stamps, index * 0.1)
		stamps = nextStamps
		if not allowed then
			limited = true
		end
	end
	check(limited, "request bursts are limited")
	local laterOk = SettingsRules.allowRequest(stamps, 10)
	check(laterOk == true, "rate window expires")

	local quiet = SettingsSync.create(defaults)
	check(SettingsSync.edit(quiet, "BGMVolume", 0, 0, true) == false, "edits before load are ignored")
	check(SettingsSync.status(quiet) == "loading", "status stays loading")
	SettingsSync.onSync(quiet, { BGMVolume = 0.8, SFXVolume = 0.7, ShowDamageText = true, ShowHealthNumbers = true, ReducedVFX = false }, 2)
	check(SettingsSync.effective(quiet).BGMVolume == 0.8, "loaded settings apply")
	check(SettingsSync.edit(quiet, "BGMVolume", 0, 1, true) == true, "zero volume is editable")
	local muted = SettingsSync.tick(quiet, 1)
	check(muted ~= nil and muted.patch.BGMVolume == 0, "zero volume is sent")

	local merged = SettingsSync.create(defaults)
	SettingsSync.onSync(merged, defaults, 1)
	SettingsSync.edit(merged, "BGMVolume", 0.2, 10, false)
	SettingsSync.edit(merged, "SFXVolume", 0.3, 10.1, false)
	check(SettingsSync.tick(merged, 10.2) == nil, "debounce holds rapid edits")
	local batch = SettingsSync.tick(merged, 10.4)
	check(batch ~= nil and batch.patch.BGMVolume == 0.2 and batch.patch.SFXVolume == 0.3, "rapid edits merge into one patch")

	SettingsSync.preview(merged, "BGMVolume", 0.11)
	SettingsSync.onSync(merged, {
		BGMVolume = 1,
		SFXVolume = 1,
		ShowDamageText = false,
		ShowHealthNumbers = false,
		ReducedVFX = true,
	}, 1)
	local during = SettingsSync.effective(merged)
	check(during.BGMVolume == 0.11, "preview survives a full data sync")
	check(during.SFXVolume == 0.3, "inflight volume survives a full data sync")
	check(during.ShowDamageText == false and during.ReducedVFX == true, "unlocked settings follow the sync")

	check(SettingsSync.onAck(merged, { ok = true, requestId = (batch :: any).requestId - 1, revision = 9, settings = defaults }, 11) == "stale", "old ack is ignored")
	check(SettingsSync.effective(merged).SFXVolume == 0.3, "stale ack does not restore volume")
	SettingsSync.onAck(merged, {
		ok = true,
		requestId = (batch :: any).requestId,
		revision = 3,
		settings = { BGMVolume = 0.2, SFXVolume = 0.3, ShowDamageText = false, ShowHealthNumbers = false, ReducedVFX = true },
	}, 11)
	check(SettingsSync.effective(merged).BGMVolume == 0.11, "newer preview remains after the older ack")

	local rollback = SettingsSync.create(defaults)
	SettingsSync.onSync(rollback, defaults, 1)
	SettingsSync.edit(rollback, "ShowDamageText", false, 1, true)
	local damageRequest = SettingsSync.tick(rollback, 1)
	SettingsSync.edit(rollback, "BGMVolume", 0.55, 1.05, false)
	SettingsSync.onAck(rollback, { ok = false, requestId = (damageRequest :: any).requestId, revision = 4, reason = "rejected", settings = defaults }, 1.1)
	check(SettingsSync.effective(rollback).ShowDamageText == true, "rejected flag returns to the server value")
	check(SettingsSync.effective(rollback).BGMVolume == 0.55, "newer edit survives the rejection")

	local restored = SettingsSync.create(defaults)
	SettingsSync.onSync(restored, { BGMVolume = 0.2, SFXVolume = 0.3, ShowDamageText = false, ShowHealthNumbers = false, ReducedVFX = true }, 1)
	check(SettingsSync.restoreDefaults(restored, 5) == true, "restore is allowed after load")
	local restoreRequest = SettingsSync.tick(restored, 5)
	check(restoreRequest ~= nil, "restore sends one patch")
	if restoreRequest ~= nil then
		check(restoreRequest.patch.BGMVolume == 1 and restoreRequest.patch.SFXVolume == 1, "restore resets both volumes")
		check(restoreRequest.patch.ShowDamageText == true and restoreRequest.patch.ShowHealthNumbers == true, "restore resets display flags")
		check(restoreRequest.patch.ReducedVFX == false, "restore clears reduced vfx")
		check(SettingsRules.patchCount({
			BGMVolume = restoreRequest.patch.BGMVolume :: number,
			SFXVolume = restoreRequest.patch.SFXVolume :: number,
			ShowDamageText = restoreRequest.patch.ShowDamageText :: boolean,
			ShowHealthNumbers = restoreRequest.patch.ShowHealthNumbers :: boolean,
			ReducedVFX = restoreRequest.patch.ReducedVFX :: boolean,
		}) == 5, "restore is one five-key bundle")
	end

	local retryState = SettingsSync.create(defaults)
	SettingsSync.onSync(retryState, defaults, 1)
	SettingsSync.edit(retryState, "SFXVolume", 0.4, 0, true)
	local first = SettingsSync.tick(retryState, 0)
	check(first ~= nil, "first send")
	check(SettingsSync.tick(retryState, 5) == nil, "timeout starts the 1s backoff")
	local retry1 = SettingsSync.tick(retryState, 6)
	check(retry1 ~= nil and first ~= nil and retry1.requestId == first.requestId, "first retry reuses the request id")
	check(SettingsSync.tick(retryState, 11) == nil, "second backoff is 2s")
	local retry2 = SettingsSync.tick(retryState, 13)
	check(retry2 ~= nil and first ~= nil and retry2.requestId == first.requestId, "second retry")
	check(SettingsSync.tick(retryState, 18) == nil, "third backoff is 4s")
	local retry3 = SettingsSync.tick(retryState, 22)
	check(retry3 ~= nil and first ~= nil and retry3.requestId == first.requestId, "third retry")
	check(SettingsSync.tick(retryState, 27) == nil, "exhausted retries do not send again")
	check(SettingsSync.status(retryState) == "failed", "status becomes failed")
	local manual = SettingsSync.retry(retryState, 30)
	check(manual ~= nil and manual.patch.SFXVolume == 0.4, "manual retry sends the pending value")

	local scaleA, scrollA = SettingsRules.computeScale(320, 320)
	check(scrollA == false and scaleA < 1, "320 square safe area shrinks instead of scrolling")
	check(math.abs(scaleA - ((320 - 24) / SettingsRules.PANEL_HEIGHT)) < 1e-9, "320 square uses the height fit")
	local scaleB, scrollB = SettingsRules.computeScale(800, 340)
	local compact = SettingsRules.compactLayout()
	check(SettingsRules.optionsLayout(800, 340).Name == "compact" and scrollB == false, "800x340 uses the short wide layout")
	check(math.abs(scaleB - ((340 - 24) / compact.PanelHeight)) < 1e-9, "800x340 safe area scale")
	local scaleC, scrollC = SettingsRules.computeScale(4000, 3000)
	check(scaleC == 1.6 and scrollC == false, "large safe area is capped")
	local scaleD, scrollD = SettingsRules.computeScale(200, 200)
	check(scrollD == false and scaleD * SettingsRules.PANEL_HEIGHT <= 200 - 24 + 1e-6, "tiny safe area shrinks to fit")
	local scaleEmpty, scrollEmpty = SettingsRules.computeScale(0, 0)
	check(scaleEmpty == 1 and scrollEmpty == false, "unknown size waits for a real viewport")
	check(SettingsRules.PANEL_WIDTH == 360 and SettingsRules.PANEL_HEIGHT == 468, "panel design size includes the user id row")
	check(SettingsRules.TITLE_HEIGHT <= SettingsRules.DAILY_RESET_Y, "daily reset card sits under the title")
	check(SettingsRules.DAILY_RESET_Y + SettingsRules.DAILY_RESET_HEIGHT <= SettingsRules.TAB_Y, "daily reset card ends before both tabs")
	check(SettingsRules.TAB_Y + SettingsRules.TAB_HIT <= SettingsRules.PAGE_Y, "tabs end before the shared option pages")
	check(SettingsRules.PAGE_Y + SettingsRules.PAGE_HEIGHT <= SettingsRules.FOOTER_Y, "option rows end before the footer")
	check(
		SettingsRules.FOOTER_Y + SettingsRules.FOOTER_HEIGHT + SettingsRules.USER_ID_GAP + SettingsRules.USER_ID_HEIGHT + SettingsRules.PANEL_BOTTOM
			== SettingsRules.PANEL_HEIGHT,
		"user id row fits under the footer"
	)
	check(SettingsRules.USER_ID_Y == SettingsRules.FOOTER_Y + SettingsRules.FOOTER_HEIGHT + SettingsRules.USER_ID_GAP, "user id row clears the footer")
	check(SettingsRules.knobOffset(0, 264, 24) == 0, "slider starts at the track")
	check(SettingsRules.knobOffset(1, 264, 24) == 240, "slider ends at the track")
	check(math.abs(SettingsRules.knobOffset(0.5, 200, 24) + 12 - 100) < 1e-9, "slider midpoint is the track center")
	local function fits(layoutName: string, safeWidth: number, safeHeight: number)
		local layout = SettingsRules.optionsLayout(safeWidth, safeHeight)
		local scale, scrolling = SettingsRules.computeScale(safeWidth, safeHeight)
		check(layout.Name == layoutName, `{safeWidth}x{safeHeight} uses {layoutName}`)
		check(scrolling == false, `{safeWidth}x{safeHeight} does not scroll`)
		check(scale * layout.PanelWidth <= safeWidth - SettingsRules.SAFE_GUTTER + 1e-4, `{safeWidth}x{safeHeight} width fits`)
		check(scale * layout.PanelHeight <= safeHeight - SettingsRules.SAFE_GUTTER + 1e-4, `{safeWidth}x{safeHeight} height fits`)
		check(layout.UserY >= layout.FooterY + layout.FooterHeight, `{safeWidth}x{safeHeight} user id clears the footer`)
		check(layout.UserY + layout.UserHeight + SettingsRules.PANEL_BOTTOM == layout.PanelHeight, `{safeWidth}x{safeHeight} user id stays inside`)
	end
	fits("regular", 1920, 1080)
	fits("regular", 2560, 1440)
	fits("regular", 1280, 720)
	fits("regular", 800, 600)
	fits("regular", 1024, 768)
	fits("regular", 390, 844)
	fits("regular", 375, 667)
	fits("regular", 360, 640)
	fits("compact", 667, 375)
	fits("compact", 844, 390)
	fits("compact", 915, 412)
	local titleRight = SettingsRules.DAILY_RESET_TITLE_X + SettingsRules.DAILY_RESET_TITLE_WIDTH
	local valueRight = SettingsRules.DAILY_RESET_VALUE_X + SettingsRules.DAILY_RESET_VALUE_WIDTH
	check(titleRight <= SettingsRules.DAILY_RESET_VALUE_X - 8, "daily reset title stays left of the countdown")
	check(valueRight <= SettingsRules.CONTENT_WIDTH - 8, "daily reset countdown stays inside the card")
	check(
		SettingsRules.DAILY_RESET_HINT_Y + SettingsRules.DAILY_RESET_HINT_HEIGHT <= SettingsRules.DAILY_RESET_COUNT_Y,
		"daily reset hint does not overlap the countdown"
	)
	check(
		SettingsRules.DAILY_RESET_COUNT_Y + SettingsRules.DAILY_RESET_COUNT_HEIGHT <= SettingsRules.DAILY_RESET_HEIGHT,
		"countdown fits the daily reset card"
	)
	check(SettingsRules.BUTTON_SIZE == 52, "button is square")

	local devices = {
		Vector2.new(1920, 1080),
		Vector2.new(2560, 1440),
		Vector2.new(1366, 768),
		Vector2.new(1280, 720),
		Vector2.new(1024, 768),
		Vector2.new(800, 600),
		Vector2.new(768, 1024),
		Vector2.new(915, 412),
		Vector2.new(844, 390),
		Vector2.new(667, 375),
		Vector2.new(390, 844),
		Vector2.new(375, 667),
		Vector2.new(360, 640),
	}
	for _, device in devices do
		local layout = SettingsRules.optionsLayout(device.X, device.Y)
		local scale = SettingsRules.computeScale(device.X, device.Y)
		local gear = SettingsRules.hitPixels(SettingsRules.BUTTON_SIZE, device.X, device.Y)
		local closeHit = scale * layout.TitleHeight
		local tabHit = scale * layout.TabHeight
		local rowHit = scale * layout.ToggleRowHeight
		local footerHit = scale * layout.FooterHeight
		local idHit = scale * (layout.UserHeight - layout.HintHeight)
		local touchFloor = if device.X == 360 and device.Y == 640 then 42 else 44
		check(
			gear >= 44 and closeHit >= 44 and tabHit >= 44 and rowHit >= 44 and idHit >= touchFloor and footerHit >= touchFloor,
			`touch targets on {device.X}x{device.Y}`
		)
		local _, scrolling = SettingsRules.computeScale(device.X, device.Y)
		check(scrolling == false, `listed device {device.X}x{device.Y} does not scroll`)
	end

	check(SettingsRules.applyDecorativeCount(8, false) == 8, "normal burst count is unchanged")
	check(SettingsRules.applyDecorativeCount(8, true) == 4, "reduced burst count is half")
	check(SettingsRules.applyDecorativeCount(1, true) == 0, "a single decorative particle can drop out")
	check(SettingsRules.decorativeRate(10, true) == 5, "reduced rate is half")

	if #failures > 0 then
		error(`[SettingsTest] {#failures} failed: {table.concat(failures, " | ")}`)
	end
	print("[SettingsTest] passed")
end

return SettingsTest
