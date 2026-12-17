#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Permite pausar la limpieza automatica solo por esta sesion, deshabilitarla
    hasta volver a activarla, o reactivarla inmediatamente.
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:ProgramData "ShutdownCleaner")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

Write-Host "`n--- 10. Pausar / Reactivar limpieza automatica ---" -ForegroundColor Cyan

if (-not (Test-Path -LiteralPath $InstallDir)) {
    Write-Warning "ShutdownCleaner no esta instalado en '$InstallDir'. Ejecute primero la opcion 6."
    return
}

$pauseOnce = Join-Path $InstallDir "pause.once"
$pausePerm = Join-Path $InstallDir "pause.permanent"

$status = if (Test-Path -LiteralPath $pausePerm) {
    "DESHABILITADA (hasta volver a activar)"
} elseif (Test-Path -LiteralPath $pauseOnce) {
    "PAUSADA (solo para el proximo apagado)"
} else {
    "ACTIVA"
}

Write-Host "Estado actual: $status" -ForegroundColor Yellow
Write-Host ""
Write-Host "  1. Pausar solo en esta sesion (proximo apagado)"
Write-Host "  2. Deshabilitar hasta que vuelva a activarla"
Write-Host "  3. Reactivar limpieza automatica ahora"
Write-Host "  0. Volver al menu"
$sel = Read-Host "Seleccione una opcion [0-3]"

switch ($sel.Trim()) {
    "1" {
        Remove-Item -LiteralPath $pausePerm -Force -ErrorAction SilentlyContinue
        Set-Content -LiteralPath $pauseOnce -Value ((Get-Date).ToString("o")) -Encoding UTF8 -Force
        Write-Host "[OK] Limpieza pausada SOLO para el proximo apagado. Se reactivara automaticamente despues." -ForegroundColor Green
    }
    "2" {
        Remove-Item -LiteralPath $pauseOnce -Force -ErrorAction SilentlyContinue
        Set-Content -LiteralPath $pausePerm -Value ((Get-Date).ToString("o")) -Encoding UTF8 -Force
        Write-Host "[OK] Limpieza automatica DESHABILITADA hasta que la vuelvas a activar desde esta opcion." -ForegroundColor Green
    }
    "3" {
        Remove-Item -LiteralPath $pauseOnce -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $pausePerm -Force -ErrorAction SilentlyContinue
        Write-Host "[OK] Limpieza automatica REACTIVADA." -ForegroundColor Green
    }
    default {
        Write-Host "Sin cambios." -ForegroundColor Gray
    }
}
