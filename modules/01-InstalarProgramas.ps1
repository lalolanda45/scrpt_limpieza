#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Instala los programas base definidos en eest3-config.json usando Winget.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path (Split-Path $PSScriptRoot -Parent) "eest3-config.json")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

Write-Host "`n--- 1. Instalar programas ---" -ForegroundColor Cyan

if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
    Write-Warning "Winget no esta disponible en este equipo. Instale 'Instalador de aplicacion' desde Microsoft Store o actualice Windows."
    return
}

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    Write-Warning "No se encontro $ConfigPath"
    return
}

$cfg = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$packages = @($cfg.WingetPackages)
if ($packages.Count -eq 0) {
    Write-Host "No hay paquetes definidos en WingetPackages." -ForegroundColor Yellow
    return
}

foreach ($pkg in $packages) {
    Write-Host "Instalando/verificando: $pkg ..." -ForegroundColor Gray
    & winget.exe install --id $pkg --exact --silent --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] $pkg" -ForegroundColor Green
    } else {
        Write-Warning "Winget devolvio codigo $LASTEXITCODE para $pkg (puede ya estar instalado)."
    }
}
