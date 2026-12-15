#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Muestra estado de red y permite aplicar DNS configurados o limpiar cache DNS.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path (Split-Path $PSScriptRoot -Parent) "eest3-config.json"),
    [switch]$NonInteractive
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

Write-Host "`n--- 7. Configurar red ---" -ForegroundColor Cyan

Get-NetIPConfiguration |
    Where-Object { $_.NetAdapter.Status -eq "Up" } |
    Select-Object InterfaceAlias, @{N="IPv4";E={$_.IPv4Address.IPAddress -join ", "}}, @{N="Gateway";E={$_.IPv4DefaultGateway.NextHop}}, @{N="DNS";E={$_.DNSServer.ServerAddresses -join ", "}} |
    Format-Table -AutoSize

& ipconfig.exe /flushdns | Out-Null
Write-Host "[OK] Cache DNS vaciada." -ForegroundColor Green

if ($NonInteractive) { return }

$applyDns = Read-Host "¿Deseas aplicar los servidores DNS de eest3-config.json a los adaptadores activos? (S/N)"
if ($applyDns -match '^[sS]' -and (Test-Path -LiteralPath $ConfigPath)) {
    $cfg = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $dns = @($cfg.Network.DnsServers)
    if ($dns.Count -gt 0) {
        Get-NetAdapter | Where-Object { $_.Status -eq "Up" } | ForEach-Object {
            Set-DnsClientServerAddress -InterfaceIndex $_.ifIndex -ServerAddresses $dns -ErrorAction SilentlyContinue
            Write-Host "[OK] DNS ($($dns -join ', ')) aplicado a '$($_.Name)'." -ForegroundColor Green
        }
    }
}
