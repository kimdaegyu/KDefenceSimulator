# Table/*.csv 변경 후 Rojo StringValue(.txt) 동기화용 파일을 갱신합니다.
$tableDir = Join-Path $PSScriptRoot "..\src\ReplicatedStorage\Shared\Table"
Get-ChildItem -Path $tableDir -Filter "*Sheet.csv" | ForEach-Object {
	$txtPath = Join-Path $tableDir ($_.BaseName + ".txt")
	Copy-Item -Path $_.FullName -Destination $txtPath -Force
}
Write-Host "Synced Table/*.csv -> Table/*.txt"

# NameKey / DescKey / TitleKey -> LocalizationTable / LocalizationKeys 동기화
& (Join-Path $PSScriptRoot "sync-localization.ps1")
