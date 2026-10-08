--!strict
-- Run in Studio's CLIENT Command Bar during Play:
-- require(game.ReplicatedStorage.Shared.Tests.SoundAssetLoadTest).run()
-- Checks this experience's audio fetch access, not subjective sound quality.
local ContentProvider = game:GetService("ContentProvider")
local SoundService = game:GetService("SoundService")
local RunService = game:GetService("RunService")
local SoundData = require(script.Parent.Parent.Data.SoundData)

local SoundAssetLoadTest = {}

function SoundAssetLoadTest.run()
	assert(RunService:IsStudio() and RunService:IsClient(), "Run from Studio's Client Command Bar during Play")
	local results = {}
	for _, assetId in SoundData.getPreloadAssetIds() do
		local sound = Instance.new("Sound")
		sound.Name = "SoundAssetLoadTest"
		sound.Volume = 0
		sound.SoundId = assetId
		sound.Parent = SoundService
		local finished = false
		local fetchStatus = "NoCallback"
		local fetchError: string? = nil
		task.spawn(function()
			local ok, err = pcall(function()
				ContentProvider:PreloadAsync({ sound }, function(_, status)
					if not finished then
						fetchStatus = status.Name
					end
				end)
			end)
			if not finished then
				if not ok then
					fetchError = tostring(err)
				end
				finished = true
			end
		end)
		local deadline = os.clock() + 10
		while not finished and os.clock() < deadline do
			task.wait(0.05)
		end
		local timedOut = not finished
		finished = true
		local loaded = sound.IsLoaded
		local result = {
			AssetId = assetId,
			Status = if timedOut then "Timeout" else fetchStatus,
			IsLoaded = loaded,
			TimeLength = sound.TimeLength,
			Error = fetchError,
		}
		table.insert(results, result)
		print(`[SoundAssetLoadTest] {assetId} status={result.Status} IsLoaded={loaded} TimeLength={result.TimeLength} error={fetchError or "none"}`)
		sound:Destroy()
	end
	return results
end

return SoundAssetLoadTest
