#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Asistente centralizado de configuracion para computadoras de la EEST N°3.
.DESCRIPTION
    Presenta un menu interactivo para administrar programas, Windows, rendimiento,
    usuarios, OpenSSH, limpieza en apagado, red y actualizacion de scripts desde Git.
    Tambien permite ejecucion directa con -Action (1..9) o -FullInstall.
#>
[CmdletBinding()]
param(
    [ValidateRange(0, 10)]
    [int]$Action = -1,
    [switch]$FullInstall
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

$repoRoot    = $PSScriptRoot
$modulesDir  = Join-Path $repoRoot "modules"
$configPath  = Join-Path $repoRoot "eest3-config.json"

function Show-Menu {
    Clear-Host
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host "   ASISTENTE DE CONFIGURACIÓN EEST N°3" -ForegroundColor White
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "1. Instalar programas"
    Write-Host "2. Configurar Windows"
    Write-Host "3. Optimizar rendimiento"
    Write-Host "4. Configurar usuarios"
    Write-Host "5. Configurar OpenSSH"
    Write-Host "6. Instalar limpieza al apagar"
    Write-Host "7. Configurar red"
    Write-Host "8. Actualizar scripts"
    Write-Host "9. Ejecutar instalación completa"
    Write-Host "10. Pausar / Reactivar limpieza automática"
    Write-Host "0. Salir"
    Write-Host "========================================" -ForegroundColor Cyan
}

function Invoke-Option {
    param([int]$Choice)

    switch ($Choice) {
        1 { & (Join-Path $modulesDir "01-InstalarProgramas.ps1") -ConfigPath $configPath }
        2 { & (Join-Path $modulesDir "02-ConfigurarWindows.ps1") -ConfigPath $configPath }
        3 { & (Join-Path $modulesDir "03-OptimizarRendimiento.ps1") -ConfigPath $configPath }
        4 { & (Join-Path $modulesDir "04-ConfigurarUsuarios.ps1") }
        5 { & (Join-Path $modulesDir "05-ConfigurarOpenSSH.ps1") -ConfigPath $configPath }
        6 {
            Write-Host "`n--- 6. Instalar limpieza al apagar ---" -ForegroundColor Cyan
            & (Join-Path $repoRoot "Install-ShutdownCleaner.ps1")
        }
        7 { & (Join-Path $modulesDir "07-ConfigurarRed.ps1") -ConfigPath $configPath }
        8 { & (Join-Path $modulesDir "08-ActualizarScripts.ps1") -RepoRoot $repoRoot }
        9 {
            Write-Host "`n--- 9. Instalación completa EEST N°3 ---" -ForegroundColor Cyan
            $confirm = if ($FullInstall) { "S" } else { Read-Host "Se ejecutaran los pasos 1, 2, 3, 5, 6 y 7 (sin crear usuarios). ¿Continuar? (S/N)" }
            if ($confirm -notmatch '^[sS]') {
                Write-Host "Instalacion completa cancelada." -ForegroundColor Yellow
                return
            }
            & (Join-Path $modulesDir "01-InstalarProgramas.ps1") -ConfigPath $configPath
            & (Join-Path $modulesDir "02-ConfigurarWindows.ps1") -ConfigPath $configPath
            & (Join-Path $modulesDir "03-OptimizarRendimiento.ps1") -ConfigPath $configPath
            & (Join-Path $modulesDir "05-ConfigurarOpenSSH.ps1") -ConfigPath $configPath
            & (Join-Path $repoRoot "Install-ShutdownCleaner.ps1")
            & (Join-Path $modulesDir "07-ConfigurarRed.ps1") -ConfigPath $configPath -NonInteractive
            Write-Host "`n[OK] Instalacion completa finalizada." -ForegroundColor Green
        }
        10 { & (Join-Path $modulesDir "10-PausarLimpieza.ps1") }
        0 { Write-Host "Saliendo..." -ForegroundColor Gray }
        default { Write-Warning "Opcion no valida: $Choice" }
    }
}

# Modo no interactivo
if ($FullInstall) {
    Invoke-Option -Choice 9
    exit 0
}
if ($Action -ge 0) {
    Invoke-Option -Choice $Action
    exit 0
}

# Modo menu interactivo
do {
    Show-Menu
    $raw = Read-Host "Seleccione una opción"
    $parsed = -1
    if ([int]::TryParse($raw, [ref]$parsed)) {
        if ($parsed -eq 0) { break }
        Invoke-Option -Choice $parsed
    } else {
        Write-Warning "Ingrese un número del 0 al 10."
    }
    Write-Host ""
    [void](Read-Host "Presione Enter para volver al menú")
} while ($true)
