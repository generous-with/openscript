#Requires -Version 5.1
<#
.SYNOPSIS
  Hermes Desktop Windows one-click installer (China network)
#>

param(
  [string]$InstallDir = "$env:LOCALAPPDATA\hermes",
  [switch]$SkipBuild,
  [switch]$NoShortcut
)

$ErrorActionPreference = "Stop"
$Host.UI.RawUI.WindowTitle = "Hermes Installer (China)"

function Write-Info  { Write-Host "[INFO] $args" -ForegroundColor Cyan }
function Write-Step  { Write-Host "`n>> $args" -ForegroundColor Yellow; Write-Host "" }
function Write-Ok    { Write-Host "  [OK] $args" -ForegroundColor Green }
function Write-Warn  { Write-Host "[WARN] $args" -ForegroundColor Magenta }
function Write-Err   { Write-Host "[ERR]  $args" -ForegroundColor Red }

$env:PIP_INDEX_URL       = "https://mirrors.aliyun.com/pypi/simple/"
$env:PIP_TRUSTED_HOST    = "mirrors.aliyun.com"
$env:npm_config_registry = "https://registry.npmmirror.com"
$env:ELECTRON_MIRROR     = "https://npmmirror.com/mirrors/electron/"

Clear-Host
Write-Host "  ================================================" -ForegroundColor Green
Write-Host "    Hermes Desktop Windows Installer (China)" -ForegroundColor Green
Write-Host "  ================================================" -ForegroundColor Green

function Test-Cmd($name) { return [bool](Get-Command $name -ErrorAction SilentlyContinue) }

Write-Step "[0/6] Checking environment"

$hasGit    = Test-Cmd "git"
$hasPython = Test-Cmd "python"
$hasUv     = Test-Cmd "uv"
$hasNode   = Test-Cmd "node"
$hasNpm    = Test-Cmd "npm"

if (-not $hasGit)    { Write-Warn "Git not found (scoop install git)" }
else                 { Write-Ok "Git found" }

if (-not $hasPython) { Write-Warn "Python 3.11+ not found" }
else                 { $ver = & python --version 2>&1; Write-Ok "Python $ver" }

if (-not $hasUv) {
  Write-Warn "uv not found, installing via pip..."
  & pip install uv --index-url $env:PIP_INDEX_URL --trusted-host $env:PIP_TRUSTED_HOST
  if ($LASTEXITCODE -ne 0) { Write-Err "uv install failed"; exit 1 }
  Write-Ok "uv installed"
} else {
  $ver = & uv --version 2>&1
  Write-Ok "uv $ver"
}

if (-not $hasNode)   { Write-Warn "Node.js not found" }
else                 { $ver = & node --version; Write-Ok "Node.js $ver" }

if (-not $hasNpm)    { Write-Warn "npm not found" }
else                 { $ver = & npm --version; Write-Ok "npm $ver" }

Write-Host ""
$answer = Read-Host "Continue installation? (Y/n)"
if ($answer -eq "n" -or $answer -eq "N") { Write-Info "Cancelled"; exit 0 }

$repoDir = "$InstallDir\hermes-agent"
Write-Step "[1/6] Cloning source code (GitCode mirror)"

if (Test-Path -LiteralPath $repoDir) {
  Push-Location $repoDir
  & git pull
  Pop-Location
} else {
  New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
  & git clone "https://gitcode.com/GitHub_Trending/he/hermes-agent.git" $repoDir
  if ($LASTEXITCODE -ne 0) {
    Write-Warn "GitCode failed, trying ghfast.top..."
    & git clone "https://ghfast.top/https://github.com/NousResearch/hermes-agent.git" $repoDir
    if ($LASTEXITCODE -ne 0) { Write-Err "Clone failed"; exit 1 }
  }
}
Write-Ok "Source code ready: $repoDir"

Write-Step "[2/6] Preparing uv binary"
$uvTargetDir = "$InstallDir\bin"
New-Item -ItemType Directory -Path $uvTargetDir -Force | Out-Null

$uvCmd = Get-Command "uv" -ErrorAction SilentlyContinue
if ($uvCmd) {
  $uvSrc = $uvCmd.Source
  if ($uvSrc -match "shim") {
    $scoopUv = "$env:USERPROFILE\scoop\apps\uv\current\uv.exe"
    if (Test-Path -LiteralPath $scoopUv) { Copy-Item $scoopUv "$uvTargetDir\uv.exe" -Force }
    else { Copy-Item $uvCmd.Path "$uvTargetDir\uv.exe" -Force }
  } else { Copy-Item $uvSrc "$uvTargetDir\uv.exe" -Force }
  Write-Ok "uv binary ready"
} else { Write-Err "uv not found"; exit 1 }

$null = & "$uvTargetDir\uv.exe" --version 2>&1
if ($LASTEXITCODE -ne 0) { Write-Err "uv binary broken"; exit 1 }
Write-Ok "uv binary verified"

Write-Step "[3/6] Creating venv + pip install"
Push-Location $repoDir
if (-not (Test-Path -LiteralPath "venv")) {
  & "$uvTargetDir\uv.exe" venv venv --python 3.11
  if ($LASTEXITCODE -ne 0) { Write-Err "venv failed"; Pop-Location; exit 1 }
  Write-Ok "venv created"
} else { Write-Ok "venv exists" }

$null = & ".\venv\Scripts\python.exe" -m ensurepip --upgrade 2>&1
Write-Ok "pip ready"

Write-Info "Installing Python dependencies..."
& ".\venv\Scripts\python.exe" -m pip install --index-url $env:PIP_INDEX_URL --trusted-host $env:PIP_TRUSTED_HOST -e "."
if ($LASTEXITCODE -ne 0) { Write-Err "pip install failed"; Pop-Location; exit 1 }
Write-Ok "Python dependencies installed"
Pop-Location

Write-Step "[4/6] Creating bootstrap marker"
Push-Location $repoDir
$commit = & git rev-parse HEAD
$marker = @{ schemaVersion=1; pinnedCommit=$commit.Trim(); pinnedBranch="main"; completedAt=(Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ss.fffZ") }
$json = $marker | ConvertTo-Json -Compress
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$utf8NoBom.GetBytes($json) | Set-Content -Path "$repoDir\.hermes-bootstrap-complete" -Encoding Byte
Write-Ok "Bootstrap marker created"
Pop-Location

if (-not $SkipBuild) {
  Write-Step "[5/6] Installing npm deps + building Desktop"
  Push-Location $repoDir
  Write-Info "Installing root npm deps..."
  & npm install --registry=https://registry.npmmirror.com
  Pop-Location

  $desktopDir = "$repoDir\apps\desktop"
  if (Test-Path -LiteralPath $desktopDir) {
    Push-Location $desktopDir
    Write-Info "Installing Desktop npm deps..."
    & npm install --registry=https://registry.npmmirror.com
    if ($LASTEXITCODE -eq 0) {
      Write-Info "Building Desktop..."
      & npm run build
      if ($LASTEXITCODE -eq 0) {
        Write-Ok "Desktop build success"
        $exePath = "$desktopDir\release\win-unpacked\Hermes.exe"
        if (Test-Path -LiteralPath $exePath) { Write-Ok "Desktop: $exePath" }
      } else { Write-Warn "Desktop build failed, CLI still works" }
    } else { Write-Warn "Desktop npm install failed, CLI still works" }
    Pop-Location
  } else { Write-Warn "Desktop directory not found, skipping build" }
} else { Write-Step "[5/6] Skipping Desktop build" }

Write-Step "[6/6] Creating PATH launcher + shortcut"
$batPath = "$env:USERPROFILE\.local\bin\hermes.cmd"
$batDir = Split-Path $batPath -Parent
New-Item -ItemType Directory -Path $batDir -Force | Out-Null
$batLines = @(
  "@echo off",
  '"%LOCALAPPDATA%\hermes\hermes-agent\venv\Scripts\hermes.exe" %*'
)
$batLines -join "`r`n" | Out-File -FilePath $batPath -Encoding ascii

$userPath = [Environment]::GetEnvironmentVariable("Path", "User")
if ($userPath -notmatch [regex]::Escape($batDir)) {
  [Environment]::SetEnvironmentVariable("Path", "$userPath;$batDir", "User")
  Write-Ok "hermes added to PATH"
}

if (-not $NoShortcut) {
  $exePath = "$repoDir\apps\desktop\release\win-unpacked\Hermes.exe"
  if (Test-Path -LiteralPath $exePath) {
    $shell = New-Object -ComObject WScript.Shell
    $sc = $shell.CreateShortcut("$([Environment]::GetFolderPath('Desktop'))\Hermes.lnk")
    $sc.TargetPath = $exePath
    $sc.Save()
    Write-Ok "Desktop shortcut created"
  }
}

Write-Ok "PATH launcher created (restart terminal for hermes command)"

Write-Host "  ================================================" -ForegroundColor Green
Write-Host "    Hermes Installation Complete!" -ForegroundColor Green
Write-Host "  ================================================" -ForegroundColor Green
Write-Host "  Install dir: $repoDir" -ForegroundColor Cyan
Write-Host "  CLI: $repoDir\venv\Scripts\hermes.exe" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Next: Configure model provider" -ForegroundColor Yellow
Write-Host "    hermes config set model.provider minimax" -ForegroundColor White
Write-Host "    hermes config set model minimax/minimax-m2.7" -ForegroundColor White
Write-Host "    hermes setup" -ForegroundColor White
Write-Host ""
Write-Host "  Verify:" -ForegroundColor Yellow
Write-Host "    hermes --version" -ForegroundColor White
Write-Host "    hermes" -ForegroundColor White
Write-Host "    hermes dashboard" -ForegroundColor White
