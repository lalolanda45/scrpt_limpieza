#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Aplica configuraciones base de Windows para laboratorio escolar.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path (Split-Path $PSScriptRoot -Parent) "eest3-config.json")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

Write-Host "`n--- 2. Configurar Windows ---" -ForegroundColor Cyan

# Zona horaria
if (Test-Path -LiteralPath $ConfigPath) {
    $cfg = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($cfg.PSObject.Properties["TimeZoneId"] -and -not [string]::IsNullOrWhiteSpace($cfg.TimeZoneId)) {
        Set-TimeZone -Id $cfg.TimeZoneId -ErrorAction SilentlyContinue
        Write-Host "[OK] Zona horaria configurada: $($cfg.TimeZoneId)" -ForegroundColor Green
    }
}

# Mostrar extensiones de archivo en el perfil actual
$advKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
if (Test-Path $advKey) {
    Set-ItemProperty -Path $advKey -Name "HideFileExt" -Value 0 -Type DWord -ErrorAction SilentlyContinue
    Write-Host "[OK] Extensiones de archivo visibles (perfil actual)." -ForegroundColor Green
}

# Desactivar Inicio Rapido (recomendado para scripts de apagado GPO)
$powerKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power"
if (Test-Path $powerKey) {
    Set-ItemProperty -Path $powerKey -Name "HiberbootEnabled" -Value 0 -Type DWord -ErrorAction SilentlyContinue
    Write-Host "[OK] Inicio rapido desactivado (HiberbootEnabled=0)." -ForegroundColor Green
}

# Desactivar sugerencias y anuncios del sistema (HKLM)
$cloudKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent"
if (-not (Test-Path $cloudKey)) { New-Item -Path $cloudKey -Force | Out-Null }
Set-ItemProperty -Path $cloudKey -Name "DisableWindowsConsumerFeatures" -Value 1 -Type DWord -ErrorAction SilentlyContinue
Write-Host "[OK] Caracteristicas promocionales de consumidor desactivadas." -ForegroundColor Green

# Desactivar servicios no esenciales configurados en eest3-config.json
$services = @("DiagTrack", "dmwappushservice", "SysMain", "MapsBroker", "Fax", "RetailDemo", "WerSvc", "XblAuthManager", "XblGameSave", "XboxGipSvc", "XboxNetApiSvc")
if (Test-Path -LiteralPath $ConfigPath) {
    $cfg = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($cfg.PSObject.Properties["ServicesToDisable"] -and $cfg.ServicesToDisable) {
        $services = @($cfg.ServicesToDisable)
    }
}

Write-Host "Desactivando servicios no esenciales para ahorrar recursos..." -ForegroundColor Gray
foreach ($svcName in $services) {
    $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
    if (-not $svc) { continue }
    try {
        if ($svc.Status -ne "Stopped") {
            Stop-Service -Name $svcName -Force -ErrorAction SilentlyContinue
        }
        Set-Service -Name $svcName -StartupType Disabled -ErrorAction Stop
        Write-Host "[OK] Servicio desactivado: $svcName" -ForegroundColor Green
    } catch {
        Write-Warning "No se pudo desactivar '$svcName': $($_.Exception.Message)"
    }
}
