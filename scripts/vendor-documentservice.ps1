# DocumentService 라이브러리를 src/ServerStorage/Packages 로 내려받아 Roblox 용으로 변환합니다.
#
# 업스트림(anthony0br/DocumentService)은 Lune 과 Roblox 를 함께 지원하기 위해
# Luau 문자열 require 와 `_G.IS_ROBLOX` 플래그를 사용하고, 배포 시 darklua 로
# 이를 치환한 target/roblox 를 만들도록 되어 있습니다. 이 저장소에는 darklua
# 툴체인이 없으므로 동일한 치환을 여기서 수행합니다.
#
# 라이브러리를 갱신할 때는 $Version 만 올리고 이 스크립트를 다시 실행하세요.

$ErrorActionPreference = "Stop"

$Version = "v1.2.2"
$Files = @(
	"DeepFreeze.luau",
	"Document.luau",
	"DocumentStore.luau",
	"Retry.luau",
	"SaveUtil.luau",
	"Signal.luau",
	"Types.luau",
	"init.luau"
)

$destDir = Join-Path $PSScriptRoot "..\src\ServerStorage\Packages\DocumentService"
New-Item -ItemType Directory -Force -Path $destDir | Out-Null

# Luau 는 BOM 으로 시작하는 파일을 파싱하지 못하므로 BOM 없이 씁니다.
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

foreach ($file in $Files) {
	$url = "https://raw.githubusercontent.com/anthony0br/DocumentService/$Version/src/$file"
	$source = Invoke-RestMethod -Uri $url -Headers @{ "User-Agent" = "vendor-documentservice" }

	# init.luau 는 패키지 ModuleScript 자신이 되고 나머지 파일은 그 자식이 됩니다.
	$requireRoot = if ($file -eq "init.luau") { "script" } else { "script.Parent" }
	$source = [regex]::Replace($source, 'require\("\./([A-Za-z0-9_]+)"\)', "require($requireRoot.`$1)")

	# darklua 가 Roblox 빌드에서 상수 true 로 치환하는 플래그입니다.
	$source = $source -replace '_G\.IS_ROBLOX', 'true'

	# Roblox ModuleScript 는 nil 을 반환할 수 없습니다.
	# Types 는 타입만 내보내고 반환값은 어디서도 쓰지 않으므로 빈 테이블로 바꿉니다.
	if ($file -eq "Types.luau") {
		$source = $source -replace '(?m)^return nil\s*$', 'return {}'
	}

	$header = "-- Vendored from anthony0br/DocumentService $Version." + [Environment]::NewLine +
		"-- Do not edit by hand: run scripts/vendor-documentservice.ps1 instead." + [Environment]::NewLine

	$destPath = [System.IO.Path]::GetFullPath((Join-Path $destDir $file))
	[System.IO.File]::WriteAllText($destPath, $header + $source, $utf8NoBom)
}

Write-Host "Vendored DocumentService $Version -> src/ServerStorage/Packages/DocumentService"
