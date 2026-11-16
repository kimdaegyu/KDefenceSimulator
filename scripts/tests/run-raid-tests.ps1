param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false
# Extra 모듈은 Module 보다 먼저 붙습니다. 모듈 안의 `local X = require(...)` 줄은 지우고, 앞에 붙은 같은 이름의 모듈을 씁니다.
$suites = @(
	@{ Module = "src/ReplicatedStorage/Shared/RaidContinuationRules.luau"; Test = "scripts/tests/raid-continuation-test.luau"; Extra = @("src/ReplicatedStorage/Shared/RaidPartyRules.luau"); Prelude = "local IngameConstants = { Raid = { ContinuationVoteSeconds = 20 } }" },
	@{ Module = "src/ReplicatedStorage/Shared/RaidPartyRules.luau"; Test = "scripts/tests/raid-party-rules-test.luau"; Extra = @() },
	@{ Module = "src/ReplicatedStorage/Shared/RaidPartyTitleLayout.luau"; Test = "scripts/tests/raid-party-title-layout-test.luau"; Extra = @() },
	@{ Module = "src/ReplicatedStorage/Shared/RaidPartyRules.luau"; Test = "scripts/tests/raid-party-expiry-test.luau"; Extra = @() },
	@{ Module = "src/ReplicatedStorage/Shared/RaidSettlementRules.luau"; Test = "scripts/tests/raid-settlement-rules-test.luau"; Extra = @() },
	@{
		Module = "src/ReplicatedStorage/Shared/Util/RaidSoundPolicy.luau"
		Test = "scripts/tests/raid-sound-policy-test.luau"
		Extra = @("src/ReplicatedStorage/Shared/Util/SoundVoiceBudget.luau")
	},
	@{
		Module = "src/ServerScriptService/Services/RequestGate.luau"
		Test = "scripts/tests/server-cache-bounds-test.luau"
		Extra = @(
			"src/ReplicatedStorage/Shared/Util/BoundedCache.luau",
			"src/ServerScriptService/Services/DepartureLedger.luau",
			"src/ServerScriptService/Services/OpenRecordTracker.luau"
		)
	},
	@{
		Module = "src/ReplicatedStorage/Shared/Util/ThumbnailCache.luau"
		Test = "scripts/tests/thumbnail-cache-test.luau"
		Extra = @("src/ReplicatedStorage/Shared/Util/BoundedCache.luau")
	},
	@{
		Module = "src/ReplicatedStorage/Shared/ReceiptLedger.luau"
		Test = "scripts/tests/receipt-ledger-test.luau"
		Extra = @()
		Prelude = "local script = { Parent = {} }"
	}
)
$failed = 0
foreach ($suite in $suites) {
	$chunks = New-Object System.Collections.Generic.List[string]
	if ($suite.Prelude) { $chunks.Add($suite.Prelude) }
	foreach ($relative in (@($suite.Extra) + @($suite.Module))) {
		$source = [System.IO.File]::ReadAllText((Join-Path $root $relative))
		$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
		$source = [regex]::Replace($source, "(?m)^local\s+\w+\s*=\s*require\(.*\)\s*$", "")
		$chunks.Add($source)
	}
	$chunks.Add([System.IO.File]::ReadAllText((Join-Path $root $suite.Test)))
	$runner = Join-Path $env:TEMP ([System.IO.Path]::GetFileNameWithoutExtension($suite.Test) + "-runner.luau")
	[System.IO.File]::WriteAllText($runner, ($chunks -join "`n"), $utf8)
	Write-Host "== $($suite.Test)"
	& $Luau $runner
	if ($LASTEXITCODE -ne 0) { $failed += 1 }
}
if ($failed -gt 0) { exit 1 }
& (Join-Path $PSScriptRoot 'run-raid-continuation-service-tests.ps1') -Luau $Luau
if ($LASTEXITCODE -ne 0) { exit 1 }
& (Join-Path $PSScriptRoot 'run-game-place-session-tests.ps1') -Luau $Luau
if ($LASTEXITCODE -ne 0) { exit 1 }
