param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false
$source = [System.IO.File]::ReadAllText((Join-Path $root "src\ReplicatedStorage\Shared\AdminOperationRules.luau"))
$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
$test = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "admin-operation-rules-test.luau"))
$runner = Join-Path $env:TEMP "admin-operation-rules-runner.luau"
[System.IO.File]::WriteAllText($runner, ($source + "`n" + $test), $utf8)
& $Luau $runner
exit $LASTEXITCODE
