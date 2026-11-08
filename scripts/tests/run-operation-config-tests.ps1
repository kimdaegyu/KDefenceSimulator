param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false
$source = [System.IO.File]::ReadAllText((Join-Path $root "src\ReplicatedStorage\Shared\OperationConfigRules.luau"))
$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
$test = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "operation-config-rules-test.luau"))
$runner = Join-Path $env:TEMP "operation-config-rules-runner.luau"
[System.IO.File]::WriteAllText($runner, ($source + "`n" + $test), $utf8)
& $Luau $runner
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& (Join-Path $PSScriptRoot "run-raid-continuation-service-tests.ps1") -Luau $Luau
exit $LASTEXITCODE
