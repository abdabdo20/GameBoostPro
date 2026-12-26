# GameBoost Pro v3.5 — AI & Driver Diagnostics (Developer: abdol)
# Usage: irm https://raw.githubusercontent.com/abdabdo20/GameBoostPro/main/install.ps1 | iex

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$RepoOwner  = 'abdabdo20'
$RepoName   = 'GameBoostPro'
$Branch     = 'main'
$BaseUrl    = "https://raw.githubusercontent.com/$RepoOwner/$RepoName/$Branch"
$InstallDir = Join-Path $env:LOCALAPPDATA 'GameBoostPro\app'

if (-not (Test-Path $InstallDir)) {
    New-Item -Path $InstallDir -ItemType Directory -Force | Out-Null
}

Write-Host 'Downloading GameBoost Pro v3.5 (AI & Driver Diagnostics | Dev: abdol)...' -ForegroundColor Magenta

$files = @('GameBoostPro.ps1', 'Tweaks.ps1', 'AIEngine.ps1', 'Run-GameBoostPro.bat', 'README.md')
foreach ($file in $files) {
    $url = "$BaseUrl/$file"
    $dest = Join-Path $InstallDir $file
    Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
}

Write-Host 'GameBoost Pro v3.5 downloaded! Starting...' -ForegroundColor Green

$mainScript = Join-Path $InstallDir 'GameBoostPro.ps1'
Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$mainScript`""
