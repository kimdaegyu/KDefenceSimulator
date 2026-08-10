# Table/*.csv 변경 후 Rojo StringValue(.txt) 동기화용 파일을 갱신합니다.
$tableDir = Join-Path $PSScriptRoot "..\src\ReplicatedStorage\Shared\Table"
Copy-Item -Path (Join-Path $tableDir "UnitDataSheet.csv") -Destination (Join-Path $tableDir "UnitDataSheet.txt") -Force
Copy-Item -Path (Join-Path $tableDir "UnitModelDataSheet.csv") -Destination (Join-Path $tableDir "UnitModelDataSheet.txt") -Force
Copy-Item -Path (Join-Path $tableDir "UnitLevelDataSheet.csv") -Destination (Join-Path $tableDir "UnitLevelDataSheet.txt") -Force
Copy-Item -Path (Join-Path $tableDir "GradeDataSheet.csv") -Destination (Join-Path $tableDir "GradeDataSheet.txt") -Force
Copy-Item -Path (Join-Path $tableDir "StageDataSheet.csv") -Destination (Join-Path $tableDir "StageDataSheet.txt") -Force
Copy-Item -Path (Join-Path $tableDir "StageSummonDataSheet.csv") -Destination (Join-Path $tableDir "StageSummonDataSheet.txt") -Force
Write-Host "Synced Table/*.csv -> Table/*.txt"

# NameKey -> LocalizationTable / LocalizationKeys 동기화
& (Join-Path $PSScriptRoot "sync-localization.ps1")
