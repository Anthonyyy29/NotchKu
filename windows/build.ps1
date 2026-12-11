# Build NotchKu buat Windows
#   .\build.ps1          -> build installer (.exe & .msi)
#   .\build.ps1 -Dev     -> jalanin mode development (buat ngetes cepat)
#
# Kalau muncul error "running scripts is disabled", jalanin dulu:
#   Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
param([switch]$Dev)

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

function Need($cmd, $hint) {
    if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
        Write-Host "X  $cmd belum terinstall. $hint" -ForegroundColor Red
        exit 1
    }
}

Need "cargo" "Install Rust dari https://rustup.rs (pilih default), lalu buka ulang PowerShell."
Need "npx"   "Install Node.js LTS dari https://nodejs.org, lalu buka ulang PowerShell."

if ($Dev) {
    Write-Host "-> Mode development..." -ForegroundColor Cyan
    npx --yes @tauri-apps/cli@^2 dev
    exit $LASTEXITCODE
}

Write-Host "-> Build installer (pertama kali bisa 5-10 menit)..." -ForegroundColor Cyan
npx --yes @tauri-apps/cli@^2 build 2>&1 | Tee-Object -FilePath build.log
if ($LASTEXITCODE -ne 0) {
    Write-Host "X  BUILD GAGAL - cek build.log" -ForegroundColor Red
    exit 1
}

$out = Join-Path $PSScriptRoot "src-tauri\target\release\bundle"
Write-Host ""
Write-Host "OK BUILD SUKSES" -ForegroundColor Green
Get-ChildItem "$out\nsis\*.exe", "$out\msi\*.msi" -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "   $($_.FullName)" }
explorer "$out"
