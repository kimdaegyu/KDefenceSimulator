-- PlayerData 저장 코덱 왕복, 용량, 백업 검증. DataStore에는 접속하지 않습니다.

local function fail(message: string)
	error(message, 0)
end

local function check(condition: boolean, message: string)
	if not condition then
		fail(message)
	end
end

local function copy(value)
	if typeof(value) ~= "table" then
		return value
	end
	local out = {}
	for key, child in value do
		out[key] = copy(child)
	end
	return out
end

local function stars(first: boolean, second: boolean, third: boolean, fourth: boolean, fifth: boolean)
	local map = {}
	local values = { first, second, third, fourth, fifth }
	for index, on in values do
		if on then
			map[tostring(index)] = true
		end
	end
	return map
end

local function allStars()
	return stars(true, true, true, true, true)
end

local function emptyDeck()
	return {
		MainTower = 0,
		SubTower = 0,
		UnitSlot1 = 0,
		UnitSlot2 = 0,
		UnitSlot3 = 0,
		UnitSlot4 = 0,
		UnitSlot5 = 0,
		UnitSlot6 = 0,
		UnitSlot7 = 0,
		UnitSlot8 = 0,
	}
end

local function withDeck(overrides)
	local deck = emptyDeck()
	for key, value in overrides do
		deck[key] = value
	end
	return deck
end

local function fresh()
	return {
		Version = 2,
		Account = {
			EquippedTitle = 0,
			AuraPower = 0,
			AuraType = "HealthRegen",
			RewardIds = {},
			DailyClaimedRewards = {},
			LastDailyReset = 0,
			LastRaidDailyReset = 0,
			RaidDailyClaimedCount = 0,
			ProcessedReceipts = {},
			FirstJoinDate = 0,
			LastLoginDate = 0,
			FreeOrb = 0,
			FreeOrbChargeStartUnix = 0,
			LastStageClearMatchId = "",
			EnteredArea1Stage1 = false,
			FirstUnitSummoned = false,
			FirstGachaSummoned = false,
			AcknowledgedTowerTier = 0,
			SeenCardCycleGuide = false,
			SeenKeyboardGuide = false,
			PendingAutoEquipUnitIds = {},
			SweepCount = 0,
			SweepDate = 0,
			SweepReceipts = {},
			ReceiptOutbox = {},
			AnalyticsTotalDate = 0,
			AutoShownNotificationIds = {},
		},
		Items = {
			Gold = 0,
			Ruby = 0,
			AuraShard = 0,
			CommonShardTicket = 0,
			RareShardTicket = 0,
			EpicShardTicket = 0,
			LegendaryShardTicket = 0,
			ChampionShardTicket = 0,
			Orb = 0,
			NormalSummonTicket = 0,
			SpecialSummonTicket = 0,
		},
		Achievements = { ClearIds = {}, RewardGranted = {}, Unseen = {}, Pending = {}, BadgeGranted = {} },
		Units = {},
		Areas = {},
		Pass = { Records = {}, Notices = {} },
		Shop = { Notices = {} },
		RewardFly = { SeenIds = {}, Pending = {} },
		RewardReveal = { Pending = {} },
		Settings = { BGMVolume = 1, SFXVolume = 1, ShowDamageText = true, ShowHealthNumbers = true, ReducedVFX = false },
		Deck = emptyDeck(),
		Dialogue = { SeenGroupIds = {} },
		ElementDungeons = {
			Areas = {},
			LastSettlement = {
				MatchId = "",
				WeekId = 0,
				RepeatGold = 0,
				PassXp = 0,
				OrbShortage = 0,
				DailyRewardId = 0,
				FirstRewardIds = "",
			},
		},
		ElementDungeonDecks = {},
		RaidDeck = emptyDeck(),
		RaidSettled = {},
		AdminOps = { Applied = {}, Notices = {} },
	}
end

local function mid()
	local data = fresh()
	data.Items.Gold = 1200
	data.Items.Ruby = 40
	data.Settings.BGMVolume = 0
	data.Account.LastStageClearMatchId = "match-mid"
	data.Account.FutureFlag = true
	data.Account.ProcessedReceipts["receipt-1"] = true
	data.Account.ReceiptOutbox = {
		{
			PurchaseId = "receipt-1",
			UserId = 101,
			ProductId = 1001,
			ProductKind = "Currency",
			ShopId = 3,
			PassId = 0,
			ProductNameSnapshot = "Ruby",
			MappingVersion = 1,
			CurrencySpent = 80,
			CurrencyType = "Robux",
			ProductPurchaseChannel = "InExperience",
			PlaceIdWherePurchased = 1,
			ProcessingPlaceId = 1,
			JobId = "job",
			FirstReceivedAt = 11,
			LastReceivedAt = 11,
			AttemptCount = 1,
			LastAttemptId = "attempt",
			Grants = { { Kind = "Item", DataId = 2, EntitlementKey = "", PassId = 0, NameSnapshot = "Ruby", Amount = 80, Before = 0, After = 80, Conversion = false } },
			Legacy = false,
			SaveState = "Granted",
		},
	}
	for id = 101, 112 do
		data.Units["Unit_" .. tostring(id)] = {
			Level = (id % 6) + 1,
			RemainingFragments = id % 5,
			TotalFragments = id,
		}
	end
	data.Units.Unit_101.Favorite = true
	for areaId = 1, 8 do
		local stages = {}
		for stageId = 1, 3 do
			stages[tostring(stageId)] = stars(true, stageId == 1, false, false, stageId == 3)
		end
		local rewards = { ["1"] = true }
		if areaId % 2 == 0 then
			rewards["3"] = true
		end
		data.Areas["Area_" .. tostring(areaId)] = {
			Stages = stages,
			Rewards = rewards,
		}
	end
	data.Areas.Area_1 = {
		Stages = { ["1"] = allStars(), ["2"] = stars(true, true, false, false, false) },
		Rewards = { ["1"] = true, ["3"] = true },
	}
	data.Areas.Area_101 = {
		Stages = { ["1"] = stars(true, false, false, false, true), ["3"] = allStars() },
		Rewards = {},
	}
	data.Deck = withDeck({ MainTower = 1, SubTower = 2, UnitSlot1 = 121, UnitSlot2 = 122 })
	data.RaidDeck = withDeck({ MainTower = 1, UnitSlot1 = 101 })
	data.ElementDungeonDecks.ElementDungeonDeck_1001 = withDeck({ MainTower = 1, UnitSlot1 = 101, UnitSlot8 = 121 })
	data.Pass.Records["1"] = {
		XP = 40,
		Premium = false,
		Settled = false,
		ClaimedFree = { ["1"] = true, ["2"] = true },
		ClaimedPaid = {},
		ClaimedRepeat = 0,
		ClaimedRepeatPaid = 0,
	}
	data.Pass.Records["2"] = {
		XP = 900,
		Premium = true,
		Settled = false,
		ClaimedFree = { ["1"] = true, ["32"] = true, ["33"] = true, ["100"] = true, ["999"] = true },
		ClaimedPaid = { ["100"] = true },
		ClaimedRepeat = 2,
		ClaimedRepeatPaid = 1,
	}
	data.ElementDungeons.Areas.Area_1001 = {
		WeekId = 20261109,
		Played = true,
		Cleared = { ["1"] = true, ["20"] = true },
		Claimed = { ["1"] = true },
	}
	data.ElementDungeons.LastSettlement = {
		MatchId = "element-1",
		WeekId = 20261109,
		RepeatGold = 0,
		PassXp = 10,
		OrbShortage = 0,
		DailyRewardId = 0,
		FirstRewardIds = "1",
	}
	data.RewardFly.SeenIds = { "fly-1", "fly-2" }
	data.RaidSettled = { { MatchId = "raid-1", SettledAt = 11 } }
	data.AdminOps.Applied = { { Id = "op-1", At = 11 } }
	data.Achievements.ClearIds["1"] = 11
	data.Dialogue.SeenGroupIds = { "Intro" }
	return data
end

local function allUnits()
	local data = fresh()
	for id = 101, 145 do
		data.Units["Unit_" .. tostring(id)] = {
			Level = (id % 10) + 1,
			RemainingFragments = id % 7,
			TotalFragments = id * 3,
		}
	end
	return data
end

local function allAreas()
	local data = fresh()
	local function fill(areaId: number)
		local stages = {}
		for stageId = 1, 3 do
			stages[tostring(stageId)] = allStars()
		end
		data.Areas["Area_" .. tostring(areaId)] = {
			Stages = stages,
			Rewards = { ["1"] = true, ["2"] = true, ["3"] = true },
		}
	end
	for areaId = 1, 12 do
		fill(areaId)
		fill(areaId + 100)
	end
	for areaId = 1001, 1005 do
		local stages = {}
		for stageId = 1, 20 do
			stages[tostring(stageId)] = allStars()
		end
		data.Areas["Area_" .. tostring(areaId)] = { Stages = stages, Rewards = { ["1"] = true } }
	end
	data.Areas.Area_10001 = {
		Stages = { ["1"] = allStars(), ["2"] = allStars() },
		Rewards = {},
	}
	return data
end

local function allPass()
	local data = fresh()
	local function claims(maxStep: number)
		local claimed = {}
		for step = 1, maxStep do
			claimed[tostring(step)] = true
		end
		claimed["999"] = true
		return claimed
	end
	data.Pass.Records["1"] = {
		XP = 500,
		Premium = true,
		Settled = true,
		ClaimedFree = claims(50),
		ClaimedPaid = claims(50),
		ClaimedRepeat = 4,
		ClaimedRepeatPaid = 4,
	}
	data.Pass.Records["2"] = {
		XP = 2000,
		Premium = true,
		Settled = false,
		ClaimedFree = claims(100),
		ClaimedPaid = claims(100),
		ClaimedRepeat = 7,
		ClaimedRepeatPaid = 3,
	}
	return data
end

local function manyRecords()
	local data = mid()
	local outbox = {}
	for index = 1, 40 do
		local id = "receipt-" .. tostring(index)
		data.Account.ProcessedReceipts[id] = true
		outbox[index] = {
			PurchaseId = id,
			UserId = 101,
			ProductId = 1000 + index,
			ProductKind = "Currency",
			ShopId = 3,
			PassId = 0,
			ProductNameSnapshot = "Ruby",
			MappingVersion = 1,
			CurrencySpent = 10 * index,
			CurrencyType = "Robux",
			ProductPurchaseChannel = "InExperience",
			PlaceIdWherePurchased = 1,
			ProcessingPlaceId = 1,
			JobId = "job",
			FirstReceivedAt = 1000 + index,
			LastReceivedAt = 1000 + index,
			AttemptCount = 1,
			LastAttemptId = "attempt-" .. tostring(index),
			Grants = { { Kind = "Item", DataId = 2, EntitlementKey = "", PassId = 0, NameSnapshot = "Ruby", Amount = 10 * index, Before = 0, After = 10 * index, Conversion = false } },
			Legacy = false,
			SaveState = "Granted",
		}
	end
	data.Account.ReceiptOutbox = outbox
	local settled = {}
	for index = 1, 64 do
		settled[index] = { MatchId = "raid-" .. tostring(index), SettledAt = 2000 + index }
	end
	data.RaidSettled = settled
	local applied = {}
	for index = 1, 30 do
		applied[index] = { Id = "op-" .. tostring(index), At = 3000 + index }
	end
	data.AdminOps.Applied = applied
	local seen = {}
	for index = 1, 32 do
		seen[index] = "fly-" .. tostring(index)
	end
	data.RewardFly.SeenIds = seen
	return data
end

local function veteran()
	local data = allAreas()
	data.Units = allUnits().Units
	data.Pass = allPass().Pass
	local records = manyRecords()
	data.Account = records.Account
	data.Items = records.Items
	data.Deck = records.Deck
	data.RaidDeck = records.RaidDeck
	data.ElementDungeonDecks = records.ElementDungeonDecks
	data.ElementDungeons = records.ElementDungeons
	data.RaidSettled = records.RaidSettled
	data.AdminOps = records.AdminOps
	data.RewardFly = records.RewardFly
	data.Settings = records.Settings
	return data
end

local function content()
	local data = allAreas()
	data.Units = allUnits().Units
	data.Pass = allPass().Pass
	data.Deck = withDeck({
		MainTower = 1,
		SubTower = 2,
		UnitSlot1 = 121,
		UnitSlot2 = 122,
		UnitSlot3 = 123,
		UnitSlot4 = 124,
		UnitSlot5 = 125,
		UnitSlot6 = 126,
		UnitSlot7 = 127,
		UnitSlot8 = 128,
	})
	data.ElementDungeons = mid().ElementDungeons
	return data
end

local function assertStorable(value, path: string)
	local kind = typeof(value)
	if kind == "number" then
		check(value == value and value ~= math.huge and value ~= -math.huge, `{path} 숫자`)
		return
	end
	if kind ~= "table" then
		check(kind == "string" or kind == "boolean", `{path} 타입`)
		return
	end
	local indexType = nil
	local maxIndex = 0
	local count = 0
	for key, child in value do
		local keyType = typeof(key)
		if indexType == nil then
			indexType = keyType
		end
		check(indexType == keyType, `{path} 키 종류`)
		if keyType == "number" then
			check(key >= 1 and key == math.floor(key), `{path} 배열 인덱스`)
			count += 1
			if key > maxIndex then
				maxIndex = key
			end
		else
			check(keyType == "string", `{path} 키`)
		end
		assertStorable(child, `{path}.{key}`)
	end
	if indexType == "number" then
		check(maxIndex == count, `{path} 배열 구멍`)
	end
end

local function roundTrip(name: string, data)
	PlayerDataStorageCodec.setWriteCompressed(true)
	local ok, err, encodeMs, decodeMs = PlayerDataStorageCodec.roundTrip(data)
	check(ok == true, `{name} 왕복 실패: {err}`)
	local encoded = PlayerDataStorageCodec.encode(data)
	assertStorable(encoded, name)
	return { encodeMs = encodeMs, decodeMs = decodeMs }
end

local sizes = {}

local function measure(name: string, data)
	local result = roundTrip(name, data)
	local compressed, raw, err = PlayerDataStorageCodec.estimateSize(data)
	check(err == nil and compressed ~= nil and raw ~= nil, `{name} 크기 측정 실패: {err}`)
	local saved = raw - compressed
	local ratio = if raw > 0 then math.floor((saved * 1000) / raw) / 10 else 0
	table.insert(sizes, {
		name = name,
		raw = raw,
		compressed = compressed,
		saved = saved,
		ratio = ratio,
		encodeMs = result.encodeMs,
		decodeMs = result.decodeMs,
	})
end

check(PlayerDataStorageCodec.isWriteCompressed() == false, "기본 저장은 기존 형식")

measure("fresh", fresh())
measure("mid", mid())
measure("all-units", allUnits())
measure("all-areas", allAreas())
measure("all-pass", allPass())
measure("many-records", manyRecords())
measure("veteran", veteran())
measure("content", content())

local sparse = fresh()
sparse.Deck = { MainTower = 1, UnitSlot1 = 7 }
sparse.Areas.Area_9 = {
	Stages = { ["1"] = { ["1"] = true, ["4"] = false }, ["20"] = { ["2"] = true } },
	Rewards = { ["2"] = false },
}
roundTrip("sparse-false", sparse)

local encoded, encodeErr = PlayerDataStorageCodec.encode(mid())
check(encodeErr == nil and encoded ~= nil, "샘플 인코드 실패")
check(encoded.StorageFormat == 1, "저장 포맷 버전")
check(encoded.Units.Packed["101"][1] == 6, "유닛 레벨")
check(encoded.Units.Packed["101"][3] == 101, "누적 조각")
check(encoded.Units.Fields["101"].Favorite == true, "추가 유닛 필드")
check(encoded.Pass.Records["2"].FreeKeep["999"] == true, "반복 보상은 비트에서 제외")
check(encoded.Pass.Records["2"].ClaimedFree[5] == nil, "100단계까지만 청크")
check(encoded.Pass.Records["2"].ClaimedFree[1] ~= nil, "32단계 비트")
check(encoded.Pass.Records["2"].ClaimedFree[2] ~= nil, "33단계 다음 청크")
check(encoded.Pass.Records["2"].ClaimedFree[4] ~= nil, "100단계 청크")
check(encoded.Areas.Area_101.Stages["1"].Stars ~= nil, "불연속 스테이지")
check(encoded.Areas.Area_101.Stages["3"] ~= nil, "스테이지 3")
check(encoded.Areas.Area_101.Stages["2"] == nil, "비어 있는 스테이지는 저장하지 않음")
check(encoded.Deck.Slots[1] == 1 and encoded.Deck.Slots[2] == 2 and encoded.Deck.Slots[3] == 121, "덱 순서")
check(encoded.Deck.Slots[10] == 0, "빈 슬롯")
check(encoded.Rest.Account.ProcessedReceipts["receipt-1"] == true, "영수증은 그대로")
check(encoded.Rest.Account.ReceiptOutbox[1].PurchaseId == "receipt-1", "영수증 상세는 그대로")
check(encoded.ElementDungeons.Areas["Area_1001"].Played == true, "Played 유지")
check(encoded.ElementDungeons.Areas["Area_1001"].WeekId == 20261109, "WeekId 유지")
check(encoded.ElementDungeons.LastSettlement.MatchId == "element-1", "같은 매치 정산 기록")
check(encoded.Rest.Settings.BGMVolume == 0, "0 볼륨 유지")
check(encoded.Rest.Account.FutureFlag == true, "알 수 없는 계정 필드")

local legacy = fresh()
legacy.Units.Unit_7 = { Level = 2, RemainingFragments = 0, TotalFragments = 4 }
check(PlayerDataStorageCodec.detectFormat(legacy) == "legacy", "기존 포맷 감지")
local decodedLegacy, legacyErr = PlayerDataStorageCodec.decode(legacy)
check(legacyErr == nil and PlayerDataStorageCodec.deepEqual(decodedLegacy, legacy), "기존 포맷 읽기")

local corrupt = copy(encoded)
corrupt.Units.Packed["101"] = { 6, 6 }
local bad, badErr = PlayerDataStorageCodec.decode(corrupt)
check(bad == nil and badErr ~= nil, "손상 데이터 거부")

local envelope = {
	documentServiceSchemaVersion = 0,
	sessionLockId = "lock-a",
	lockTimestamp = 10,
	isLocked = true,
	dataSchemaVersion = 0,
	lastCompatibleVersion = 0,
	data = mid(),
}
local view, viewErr = PlayerDataStorageCodec.viewStored(envelope)
check(viewErr == nil and view.format == "legacy", "봉투 읽기")
local same, sameErr = PlayerDataStorageCodec.commitStored(view.envelope, view)
check(sameErr == nil and same.unchanged == true, "중단 반환은 원본 유지")

local cleaned = copy(view.envelope)
cleaned.data.Account.FutureFlag = nil
cleaned.data.Units.Unit_101.Favorite = nil
cleaned.sessionLockId = "lock-b"
cleaned.lockTimestamp = 20
PlayerDataStorageCodec.setWriteCompressed(false)
local legacyWrite, legacyWriteErr = PlayerDataStorageCodec.commitStored(cleaned, view)
check(legacyWriteErr == nil and legacyWrite.wrote == "legacy", "1단계는 기존 형식으로 저장")
check(legacyWrite.envelope.sessionLockId == "lock-b", "잠금 값 유지")
check(legacyWrite.envelope.data.Account.FutureFlag == true, "저장 전 알 수 없는 필드 복원")
check(legacyWrite.envelope.data.StorageFormat == nil, "기존 형식에는 저장 포맷 표식 없음")

PlayerDataStorageCodec.setWriteCompressed(true)
local compressedWrite, compressedErr = PlayerDataStorageCodec.commitStored(cleaned, view)
check(compressedErr == nil and compressedWrite.migrated == true and compressedWrite.wrote == "compressed", "2단계 마이그레이션")
check(compressedWrite.envelope.sessionLockId == "lock-b" and compressedWrite.envelope.isLocked == true, "압축 저장의 잠금")
local again, againErr = PlayerDataStorageCodec.viewStored(compressedWrite.envelope)
check(againErr == nil and again.format == "compressed", "압축 데이터 재읽기")
check(PlayerDataStorageCodec.deepEqual(again.envelope.data, envelope.data), "마이그레이션 후 값 동일")

PlayerDataStorageCodec.setWriteCompressed(false)
local rollback, rollbackErr = PlayerDataStorageCodec.viewStored(compressedWrite.envelope)
check(rollbackErr == nil and rollback.format == "compressed", "저장을 꺼도 압축 데이터는 읽음")
local kept, keptErr = PlayerDataStorageCodec.commitStored(cleaned, rollback)
check(keptErr == nil and kept.wrote == "legacy" and kept.envelope.data.Units.Unit_101.Level == 6, "롤백 저장은 기존 형식")

local badView, badViewErr = PlayerDataStorageCodec.viewStored({
	documentServiceSchemaVersion = 0,
	data = corrupt,
	sessionLockId = "lock-a",
	lockTimestamp = 10,
	isLocked = true,
	dataSchemaVersion = 0,
	lastCompatibleVersion = 0,
})
check(badView == nil and badViewErr ~= nil, "손상 봉투는 기본값으로 바꾸지 않음")

PlayerDataBackup._setCodec(PlayerDataStorageCodec)
local userId = 101
local otherId = 202
local playerRows = {
	["101"] = envelope,
	["202"] = { data = fresh(), sessionLockId = "other", isLocked = false },
}
local backups = {}
local function io()
	return {
		readPlayer = function(key)
			return playerRows[key]
		end,
		writeBackup = function(key, value)
			backups[key] = value
		end,
		readBackup = function(key)
			return backups[key]
		end,
		updatePlayer = function(key, transform)
			playerRows[key] = transform(playerRows[key])
			return playerRows[key]
		end,
	}
end

local backed, backupKey = PlayerDataBackup.backup(userId, io(), 500)
check(backed == true, `백업 실패: {backupKey}`)
local verified = PlayerDataBackup.verifyRecord(userId, backups[backupKey])
check(verified == true, "백업 무결성")
playerRows["101"] = { data = fresh(), sessionLockId = "changed", isLocked = true }
local restored, restoreStatus = PlayerDataBackup.restore(userId, backupKey, userId, io())
check(restored == true and restoreStatus == "Restored", "복구")
check(playerRows["101"].data.Units.Unit_101.Level == 6, "복구된 유닛")
check(playerRows["202"].data.Items.Gold == 0, "다른 유저는 그대로")
check(playerRows["101"].data.Account.ProcessedReceipts["receipt-1"] == true, "복구된 영수증")

local refused, refuseStatus = PlayerDataBackup.reset(userId, "", userId, backupKey, io(), fresh(), 600)
check(refused == false and refuseStatus == "ReasonRequired", "이유 없는 초기화 거부")
local wrong, wrongStatus = PlayerDataBackup.reset(userId, "손상", otherId, backupKey, io(), fresh(), 600)
check(wrong == false and wrongStatus == "UserMismatch", "다른 UserId 확인값 거부")
local resetOk, auditKey = PlayerDataBackup.reset(userId, "변환 불가", userId, backupKey, io(), fresh(), 600)
check(resetOk == true, "지정 계정 초기화")
check(playerRows["101"].data.Units.Unit_101 == nil and playerRows["101"].isLocked == false, "초기화 결과")
check(playerRows["202"].sessionLockId == "other", "초기화는 다른 키를 건드리지 않음")
check(backups[auditKey].Reason == "변환 불가", "초기화 사유")
check(playerRows["101"].sessionLockId == "lock-a", "봉투의 잠금 식별자는 유지하고 잠금만 해제")

print("PLAYER_DATA_STORAGE_OK")
for _, row in sizes do
	print(`SIZE {row.name} raw={row.raw} compressed={row.compressed} saved={row.saved} ratio={row.ratio} encodeMs={row.encodeMs} decodeMs={row.decodeMs}`)
end
