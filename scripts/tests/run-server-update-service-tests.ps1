param([string]$Luau = 'C:/Users/user/AppData/Local/Temp/luau-cli/luau.exe')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '../..')
$rules = [IO.File]::ReadAllText((Join-Path $root 'src/ReplicatedStorage/Shared/ServerUpdateRules.luau'))
$rules = [regex]::Replace($rules, 'return\s+ServerUpdateRules\s*\z', '')
$fixture = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'server-update-service-fixture.luau'))
$service = [IO.File]::ReadAllText((Join-Path $root 'src/ServerScriptService/Services/ServerUpdateService.luau'))
$service = $service.Replace('os.clock()', 'clock')
$tests = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'server-update-service-test.luau'))
$runner = Join-Path $env:TEMP 'server-update-service-runner.luau'
[IO.File]::WriteAllText($runner, ($rules + "`n" + $fixture + "`nlocal function makeService()`n" + $service + "`nend`n" + $tests), (New-Object Text.UTF8Encoding $false))
& $Luau $runner
exit $LASTEXITCODE
