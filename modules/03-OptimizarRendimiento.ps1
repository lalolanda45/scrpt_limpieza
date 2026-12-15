#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Aplica optimizaciones basicas y seguras de rendimiento para Windows.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path (Split-Path $PSScriptRoot -Parent) "eest3-config.json")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

Write-Host "`n--- 3. Optimizar rendimiento ---" -ForegroundColor Cyan

# Plan de energia
$planName = "HighPerformance"
if (Test-Path -LiteralPath $ConfigPath) {
    $cfg = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($cfg.PSObject.Properties["PowerPlan"] -and $cfg.PowerPlan) {
        $planName = [string]$cfg.PowerPlan
    }
}

$planGuid = switch ($planName) {
    "HighPerformance" { "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c" }
    "Balanced"        { "381b4222-f694-41f0-9685-ff5bb260df2e" }
    default           { "381b4222-f694-41f0-9685-ff5bb260df2e" }
}
& powercfg.exe /setactive $planGuid 2>&1 | Out-Null
if ($LASTEXITCODE -eq 0) {
    Write-Host "[OK] Plan de energia activado: $planName ($planGuid)." -ForegroundColor Green
} else {
    Write-Warning "No se pudo cambiar el plan de energia a $planName."
}

# Limpieza rapida de temporales del sistema
foreach ($dir in @($env:TEMP, (Join-Path $env:SystemRoot "Temp"))) {
    if ($dir -and (Test-Path -LiteralPath $dir)) {
        Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "[OK] Temporales limpiados: $dir" -ForegroundColor Green
    }
}

# Deshabilitar aplicaciones en segundo plano para perfil actual (opcional no destructivo)
$bgKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications"
if (-not (Test-Path $bgKey)) { New-Item -Path $bgKey -Force | Out-Null }
Set-ItemProperty -Path $bgKey -Name "GlobalUserDisabled" -Value 1 -Type DWord -ErrorAction SilentlyContinue
Write-Host "[OK] Aplicaciones en segundo plano desactivadas (perfil actual)." -ForegroundColor Green
