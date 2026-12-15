#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Desinstala ShutdownCleaner y revierte la configuracion de GPO y Registro.
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:ProgramData "ShutdownCleaner"),
    [switch]$RestoreFastStartup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

Write-Host "=== Desinstalando ShutdownCleaner ===" -ForegroundColor Cyan

# 1. Eliminar claves de Registro de GPO Startup y Shutdown
$gpoRegRoots = @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\Scripts\Shutdown\0",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\State\Machine\Scripts\Shutdown\0",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\Scripts\Startup\0",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\State\Machine\Scripts\Startup\0"
)
foreach ($root in $gpoRegRoots) {
    if (Test-Path $root) {
        Remove-Item -Path $root -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "[OK] Eliminada clave GPO: $root" -ForegroundColor Green
    }
}

# 2. Limpiar scripts.ini si hace referencia a ShutdownCleaner
$scriptsIniPath = Join-Path $env:SystemRoot "System32\GroupPolicy\Machine\Scripts\scripts.ini"
if (Test-Path $scriptsIniPath) {
    $content = Get-Content -Path $scriptsIniPath -Raw -ErrorAction SilentlyContinue
    if ($content -and $content -match "Invoke-ShutdownCleanup\.ps1") {
        Remove-Item -Path $scriptsIniPath -Force -ErrorAction SilentlyContinue
        Write-Host "[OK] Eliminado scripts.ini de ShutdownCleaner." -ForegroundColor Green
    }
}

# 3. Restaurar valores de Registro
$sysPolKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System"
if (Test-Path $sysPolKey) {
    Remove-ItemProperty -Path $sysPolKey -Name "MaxGPOScriptWait" -ErrorAction SilentlyContinue
}
Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control" -Name "WaitToKillServiceTimeout" -Value "5000" -Type String -ErrorAction SilentlyContinue

if ($RestoreFastStartup) {
    $powerKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power"
    if (Test-Path $powerKey) {
        Set-ItemProperty -Path $powerKey -Name "HiberbootEnabled" -Value 1 -Type DWord -ErrorAction SilentlyContinue
        Write-Host "[OK] Fast Startup (HiberbootEnabled) restaurado a 1." -ForegroundColor Green
    }
}

# 4. Eliminar carpeta de instalacion
if (Test-Path $InstallDir) {
    Remove-Item -Path $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "[OK] Carpeta eliminada: $InstallDir" -ForegroundColor Green
}

Write-Host "Desinstalacion completada." -ForegroundColor Cyan
