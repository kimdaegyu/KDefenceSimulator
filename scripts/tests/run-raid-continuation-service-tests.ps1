param([string]$Luau = 'C:/Users/user/AppData/Local/Temp/luau-cli/luau.exe')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '../..')
$parts = @()
foreach ($path in @('src/ReplicatedStorage/Shared/GamePlaceSessionRules.luau','src/ReplicatedStorage/Shared/RaidPartyRules.luau','src/ReplicatedStorage/Shared/RaidContinuationRules.luau','src/ServerScriptService/Services/RequestGate.luau')) {
    $parts += [regex]::Replace([IO.File]::ReadAllText((Join-Path $root $path)), 'return\s+\w+\s*\z', '')
}
$parts += [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'raid-continuation-service-fixture.luau'))
$service = [IO.File]::ReadAllText((Join-Path $root 'src/ServerScriptService/Services/RaidContinuationService.luau'))
$service = $service.Replace('require(Shared.RaidPartyRules)', 'RaidPartyRules').Replace('require(Shared.RaidContinuationRules)', 'RaidContinuationRules')
$service = $service.Replace('require(Shared.GamePlaceSessionRules)', 'GamePlaceSessionRules')
$service = $service.Replace('require(Shared.Constants)', 'mock.Constants').Replace('require(Shared.Util.TimeUtil)', 'mock.TimeUtil')
$service = $service.Replace('require(script.Parent.RequestGate)', 'RequestGate')
$service = $service.Replace('Clock = os.clock', 'Clock = function() return clock end')
$service = [regex]::Replace($service, 'require\(script.Parent.(\w+)\)', 'mock.$1')
$parts += "local function makeService()`n$service`nend"
$parts += [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'raid-continuation-service-test.luau'))
$runner = Join-Path $env:TEMP 'raid-continuation-service-runner.luau'
[IO.File]::WriteAllText($runner, ($parts -join "`n"), (New-Object Text.UTF8Encoding $false))
& $Luau $runner
exit $LASTEXITCODE
