param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false
$source = [System.IO.File]::ReadAllText((Join-Path $root "src\ReplicatedStorage\Shared\ReceiptAuditRules.luau"))
$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
$test = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "receipt-audit-rules-test.luau"))
$runner = Join-Path $env:TEMP "receipt-audit-rules-runner.luau"
[System.IO.File]::WriteAllText($runner, ($source + "`n" + $test), $utf8)
& $Luau $runner
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$ledger = [System.IO.File]::ReadAllText((Join-Path $root "src\ReplicatedStorage\Shared\ReceiptLedger.luau"))
$ledger = [regex]::Replace($ledger, "return\s+\w+\s*\z", "")
$ledger = [regex]::Replace($ledger, "(?m)^local\s+\w+\s*=\s*require\(.*\)\s*$", "")
$ledgerTest = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "receipt-ledger-test.luau"))
$ledgerRunner = Join-Path $env:TEMP "receipt-ledger-runner.luau"
[System.IO.File]::WriteAllText($ledgerRunner, ("local script = { Parent = {} }`n" + $ledger + "`n" + $ledgerTest), $utf8)
& $Luau $ledgerRunner
exit $LASTEXITCODE
