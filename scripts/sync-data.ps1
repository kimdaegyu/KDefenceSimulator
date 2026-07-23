# TowerDataSheet.csv / EnemyDataSheet.csv 변경 후 Rojo StringValue(.txt) 동기화용 파일을 갱신합니다.
$sharedDir = Join-Path $PSScriptRoot "..\src\shared"
Copy-Item -Path (Join-Path $sharedDir "TowerDataSheet.csv") -Destination (Join-Path $sharedDir "TowerDataSheet.txt") -Force
Copy-Item -Path (Join-Path $sharedDir "EnemyDataSheet.csv") -Destination (Join-Path $sharedDir "EnemyDataSheet.txt") -Force
Write-Host "Synced TowerDataSheet.csv -> TowerDataSheet.txt, EnemyDataSheet.csv -> EnemyDataSheet.txt"
