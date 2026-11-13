param([string]$Luau = 'C:/Users/user/AppData/Local/Temp/luau-cli/luau.exe')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '../..')
$source = [IO.File]::ReadAllText((Join-Path $root 'src/ServerScriptService/Services/PlaceTeleportUtil.luau'))
$fixture = @'
local calls, waits = 0, 0
local failure = nil
local game = {}
function game:GetService(name)
    if name == "RunService" then return {IsStudio = function() return false end} end
    return {TeleportAsync = function()
        calls += 1
        if failure then error(failure) end
    end}
end
local task = {wait = function() waits += 1 end}
'@
$tests = @'
local util = makeUtil()
assert(util.isInvalidDestination("The Destination Universe is invalid."))
assert(not util.isInvalidDestination("temporary failure"))
failure = "The Destination Universe is invalid."
local ok, err = util.teleportAsync(1, {}, nil)
assert(not ok and err ~= nil and calls == 1 and waits == 0, "invalid destination stops immediately")
failure = "temporary failure"; calls = 0; waits = 0
ok = util.teleportAsync(1, {}, nil)
assert(not ok and calls == 3 and waits == 2, "transient errors retain bounded retries")
calls = 0; waits = 0
ok = util.teleportAsync(1, {}, nil, 1)
assert(not ok and calls == 1 and waits == 0, "caller-owned retry budget is respected")
failure = nil; calls = 0; waits = 0
ok = util.teleportAsync(1, {}, nil)
assert(ok and calls == 1 and waits == 0, "successful travel is not repeated")
print("place-teleport-util: 6 passed")
'@
$runner = Join-Path $env:TEMP 'place-teleport-util-tests.luau'
[IO.File]::WriteAllText($runner, "$fixture`nlocal function makeUtil()`n$source`nend`n$tests", (New-Object Text.UTF8Encoding $false))
& $Luau $runner
exit $LASTEXITCODE
