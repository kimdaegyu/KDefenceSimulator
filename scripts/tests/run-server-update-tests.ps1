param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false

function Invoke-LuauModuleTest([string]$moduleName, [string]$testName) {
	$source = [System.IO.File]::ReadAllText((Join-Path $root "src\ReplicatedStorage\Shared\$moduleName.luau"))
	$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
	$test = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot $testName))
	$runner = Join-Path $env:TEMP "$moduleName-runner.luau"
	[System.IO.File]::WriteAllText($runner, ($source + "`n" + $test), $utf8)
	& $Luau $runner
	if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

Invoke-LuauModuleTest "ServerUpdateRules" "server-update-rules-test.luau"
Invoke-LuauModuleTest "OperationConfigRules" "operation-config-rules-test.luau"
exit 0
