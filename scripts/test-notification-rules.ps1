param([Parameter(Mandatory = $true)][string]$Luau)
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$module = [IO.File]::ReadAllText((Join-Path $root "src/ReplicatedStorage/Shared/NotificationRules.luau"))
$tests = [IO.File]::ReadAllText((Join-Path $root "scripts/tests/notification-rules-test.luau"))
$runner = "local function loadRules()`n$module`nend`n$tests"
$path = Join-Path ([IO.Path]::GetTempPath()) ("notification-rules-" + [guid]::NewGuid().ToString("N") + ".luau")
try {
	[IO.File]::WriteAllText($path, $runner, [Text.UTF8Encoding]::new($false))
	& $Luau $path
	if ($LASTEXITCODE -ne 0) { throw "Notification rules checks failed." }
}
finally {
	Remove-Item -LiteralPath $path -Force
}
