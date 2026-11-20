param([string]$Luau = 'C:/Users/user/AppData/Local/Temp/luau-cli/luau.exe')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '../..')
$source = [IO.File]::ReadAllText((Join-Path $root 'src/ReplicatedStorage/Shared/EnvironmentConfig.luau'))
$tests = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'environment-config-test.luau'))
$harness = @'
local studio = false
local server = true
local game = { GameId = 0, PlaceId = 0 }
function game:GetService(name)
	if name == "RunService" then
		return {
			IsStudio = function()
				return studio
			end,
			IsServer = function()
				return server
			end,
		}
	end
	error("unexpected service " .. tostring(name))
end
local function loadConfig()
'@
$runner = Join-Path $env:TEMP 'environment-config-runner.luau'
[IO.File]::WriteAllText($runner, ($harness + "`n" + $source + "`nend`n" + $tests), (New-Object Text.UTF8Encoding $false))
& $Luau $runner
exit $LASTEXITCODE
