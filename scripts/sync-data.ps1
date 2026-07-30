# Table/*.csv 변경 후 Rojo StringValue(.txt) 동기화용 파일을 갱신합니다.
$tableDir = Join-Path $PSScriptRoot "..\src\ReplicatedStorage\Shared\Table"
Copy-Item -Path (Join-Path $tableDir "TowerDataSheet.csv") -Destination (Join-Path $tableDir "TowerDataSheet.txt") -Force
Copy-Item -Path (Join-Path $tableDir "TowerLevelDataSheet.csv") -Destination (Join-Path $tableDir "TowerLevelDataSheet.txt") -Force
Copy-Item -Path (Join-Path $tableDir "EnemyDataSheet.csv") -Destination (Join-Path $tableDir "EnemyDataSheet.txt") -Force
Copy-Item -Path (Join-Path $tableDir "GradeDataSheet.csv") -Destination (Join-Path $tableDir "GradeDataSheet.txt") -Force
Write-Host "Synced Table/*.csv -> Table/*.txt"
