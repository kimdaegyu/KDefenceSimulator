--!strict
--[[
	개인전 결과의 재도전·다음 스테이지를 같은 Game 서버에서 시작합니다.
	예약 서버와 JobId 는 유지하고, 매치 식별자만 새로 만듭니다.
	레이드 재도전은 이 경로를 쓰지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local GamePlaceSessionRules = require(Shared:WaitForChild("GamePlaceSessionRules"))
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local DeckRules = require(Shared:WaitForChild("Util"):WaitForChild("DeckRules"))

local Services = ServerScriptService:WaitForChild("Services")
local Managers = ServerScriptService:WaitForChild("Managers")
local InGameService = require(Services:WaitForChild("InGameService"))
local LoadingGateService = require(Services:WaitForChild("LoadingGateService"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))
local CombatService = require(Services:WaitForChild("CombatService"))
local ProjectileService = require(Services:WaitForChild("ProjectileService"))
local StatusEffectService = require(Services:WaitForChild("StatusEffectService"))
local ElementService = require(Services:WaitForChild("ElementService"))
local TargetingService = require(Services:WaitForChild("TargetingService"))
local UnitPresentationService = require(Services:WaitForChild("UnitPresentationService"))
local RaidMatchService = require(Services:WaitForChild("RaidMatchService"))
local ServerMatchDiagnostics = require(Services:WaitForChild("ServerMatchDiagnostics"))
local CostManager = require(Managers:WaitForChild("CostManager"))
local DeckManager = require(Managers:WaitForChild("DeckManager"))
local UnitManager = require(Managers:WaitForChild("UnitManager"))

local PersonalMatchRestartService = {}

local REMOTE_FOLDER_NAME = "PersonalMatchRemotes"
local REMOTE_NAME = "RequestRestart"
local restarting = false
local remote: RemoteEvent? = nil

local function ensureRemote(): RemoteEvent
	local existingRemote = remote
	if existingRemote ~= nil then
		return existingRemote
	end
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil or not folder:IsA("Folder") then
		local created = Instance.new("Folder")
		created.Name = REMOTE_FOLDER_NAME
		created.Parent = ReplicatedStorage
		folder = created
	end
	local found = folder:FindFirstChild(REMOTE_NAME)
	if found ~= nil and found:IsA("RemoteEvent") then
		remote = found
		return found
	end
	local created = Instance.new("RemoteEvent")
	created.Name = REMOTE_NAME
	created.Parent = folder
	remote = created
	return created
end

local function reject(player: Player, message: string)
	local requestRemote = remote
	if requestRemote == nil or player.Parent == nil then
		return
	end
	requestRemote:FireClient(player, {
		Ok = false,
		Message = message,
	})
end

local function clearPreviousMatch()
	CombatService.stop()
	ProjectileService.stop()
	StatusEffectService.clearAll()
	ElementService.clearAll()
	TargetingService.reset()
	CostManager.stopMatch()
	DeckManager.clearMatch()
	UnitManager.clearAll()
	UnitPresentationService.reset()
end

local function requestRestart(player: Player, action: unknown)
	if typeof(action) ~= "string" or (action ~= "Retry" and action ~= "Next") then
		return
	end
	if restarting then
		reject(player, "다음 전투를 준비 중입니다.")
		return
	end
	if player.Parent == nil or player:GetAttribute("EntryAdmitted") ~= true then
		reject(player, "이 서버에서 다음 전투를 시작할 수 없습니다.")
		return
	end
	if InGameService.IsMatchActive or RaidMatchService.isPartyMatch() then
		reject(player, "지금은 전투를 다시 시작할 수 없습니다.")
		return
	end
	local matchState = ReplicatedStorage:FindFirstChild("MatchState")
	local phase = if matchState ~= nil then matchState:GetAttribute("MatchPhase") else nil
	if phase ~= Enums.MatchPhase.Ended then
		reject(player, "전투 결과가 확정된 뒤에 다시 시작할 수 있습니다.")
		return
	end
	local currentAreaId = InGameService.CurrentAreaId
	local currentStage = InGameService.CurrentStage
	local area = AreaData.getArea(currentAreaId)
	if area == nil or not GamePlaceSessionRules.isPersonalAreaType(area.AreaType) then
		reject(player, "개인전에서만 이 서버를 다시 사용합니다.")
		return
	end

	restarting = true
	local nextAreaId = currentAreaId
	local nextStage = currentStage
	if action == "Next" then
		local resolvedAreaId, resolvedStage = AreaProgress.getNextSameModeAreaStage(currentAreaId, currentStage)
		if resolvedAreaId == nil or resolvedStage == nil then
			restarting = false
			reject(player, "다음 스테이지가 없습니다.")
			return
		end
		nextAreaId = resolvedAreaId
		nextStage = resolvedStage
	end

	local playerData = PlayerDataService.get(player)
	if playerData == nil or not AreaProgress.canEnter(playerData, nextAreaId, nextStage) then
		restarting = false
		reject(player, "다음 스테이지에 입장할 수 없습니다.")
		return
	end
	if not DeckRules.allowsEntry(playerData, nextAreaId) then
		restarting = false
		local required, equipped = DeckRules.entryCounts(playerData, nextAreaId)
		reject(player, DeckRules.entryBlockToken(required, equipped))
		return
	end
	local blocked = OperationConfigService.combatBlockReason(player, nextAreaId, nextStage)
	if blocked ~= nil then
		restarting = false
		reject(player, "지금은 전투를 시작할 수 없습니다.")
		return
	end
	local ServerUpdateService = require(script.Parent.ServerUpdateService)
	if ServerUpdateService.isRestartScheduled() and not ServerUpdateService.isDraining() then
		restarting = false
		task.spawn(ServerUpdateService.returnAfterRestart, player)
		return
	end
	local owned = ServerUpdateService.tryPersonalMigration(player, nextAreaId, nextStage, function(message: string?)
		restarting = false
		if message ~= nil and message ~= "" then
			reject(player, message)
		end
	end)
	if owned then
		return
	end

	local started = os.clock()
	if matchState ~= nil then
		matchState:SetAttribute("MatchResultPhase", "PreparingNextMatch")
	end
	local cleared, clearError = pcall(clearPreviousMatch)
	if not cleared then
		restarting = false
		if matchState ~= nil then
			matchState:SetAttribute("MatchResultPhase", "Result")
		end
		warn(`[PersonalMatchRestart] 이전 전투를 정리하지 못했습니다: {clearError}`)
		reject(player, "이전 전투를 정리하지 못했습니다.")
		return
	end

	local token = LoadingGateService.openEntry(player, nextAreaId, nextStage, true)
	local requestRemote = ensureRemote()
	requestRemote:FireClient(player, {
		Ok = true,
		Epoch = LoadingGateService.getEpoch(),
		EntryId = LoadingGateService.getEntryId(),
		Action = action,
	})
	ServerMatchDiagnostics.noteRestart()
	ServerMatchDiagnostics.record("RestartBegin", "", nextAreaId, nextStage, os.clock() - started)

	task.spawn(function()
		local ok, err = pcall(function()
			local outcome = PlayerDataService.waitForOpen(player, Constants.Loading.ServerDataTimeoutSeconds)
			if player.Parent == nil or not LoadingGateService.completeDataWait(token, player, outcome) or outcome.Data == nil then
				return
			end
			local confirmedAreaId, confirmedStage = AreaProgress.resolveMatchEntry(outcome.Data, nextAreaId, nextStage)
			if player.Parent == nil or not LoadingGateService.confirmEntry(token, player, confirmedAreaId, confirmedStage) then
				if not LoadingGateService.isFailed() then
					LoadingGateService.fail(token, "LD-AREA", "다음 전투 지역을 확정하지 못했습니다.")
				end
				return
			end
			if InGameService.init(confirmedAreaId, confirmedStage, player, token) ~= true and not LoadingGateService.isFailed() then
				LoadingGateService.fail(token, "LD-AREA", "다음 전투를 시작하지 못했습니다.")
			end
		end)
		if not ok then
			warn(`[PersonalMatchRestart] 재시작에 실패했습니다: {err}`)
			if not LoadingGateService.isFailed() then
				LoadingGateService.fail(token, "LD-AREA", "다음 전투를 시작하지 못했습니다.")
			end
		end
		restarting = false
	end)
end

function PersonalMatchRestartService.init()
	local requestRemote = ensureRemote()
	requestRemote.OnServerEvent:Connect(function(player: Player, action: unknown)
		if player == nil or not player:IsA("Player") then
			return
		end
		requestRestart(player, action)
	end)
end

return PersonalMatchRestartService
