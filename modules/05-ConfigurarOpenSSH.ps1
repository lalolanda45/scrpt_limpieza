#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Instala y habilita OpenSSH Server con regla de firewall para administracion remota.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path (Split-Path $PSScriptRoot -Parent) "eest3-config.json")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

Write-Host "`n--- 5. Configurar OpenSSH ---" -ForegroundColor Cyan

$port = 22
if (Test-Path -LiteralPath $ConfigPath) {
    $cfg = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($cfg.PSObject.Properties["OpenSSH"] -and $cfg.OpenSSH.PSObject.Properties["FirewallPort"]) {
        $port = [int]$cfg.OpenSSH.FirewallPort
    }
}

$cap = Get-WindowsCapability -Online -Name "OpenSSH.Server~~~~0.0.1.0" -ErrorAction SilentlyContinue
if (-not $cap -or $cap.State -ne "Installed") {
    Write-Host "Instalando OpenSSH Server..." -ForegroundColor Gray
    Add-WindowsCapability -Online -Name "OpenSSH.Server~~~~0.0.1.0" | Out-Null
}

Set-Service -Name sshd -StartupType Automatic -ErrorAction SilentlyContinue
Start-Service -Name sshd -ErrorAction SilentlyContinue
Write-Host "[OK] Servicio sshd configurado en Automatico e iniciado." -ForegroundColor Green

$ruleName = "OpenSSH-Server-In-TCP"
if (-not (Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name $ruleName -DisplayName "OpenSSH Server (sshd)" -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort $port | Out-Null
    Write-Host "[OK] Regla de firewall creada para TCP/$port." -ForegroundColor Green
} else {
    Enable-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue
    Write-Host "[OK] Regla de firewall '$ruleName' habilitada." -ForegroundColor Green
}
