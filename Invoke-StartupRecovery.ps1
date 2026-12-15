<#
.SYNOPSIS
    Recuperacion al inicio ante apagados abruptos (corte de energia, boton de encendido o BSOD).
.DESCRIPTION
    Verifica si existe la marca 'session.dirty' de la sesion anterior.
    - Si existe: significa que Invoke-ShutdownCleanup.ps1 NO se ejecuto al apagar;
      ejecuta la limpieza inmediatamente antes del inicio de sesion.
    - Si no existe: la PC se apago correctamente y no ejecuta ninguna limpieza.
    Finalmente crea una nueva marca 'session.dirty' para monitorear la sesion actual.
#>
[CmdletBinding()]
param(
    [string]$BaseDir = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

if ([string]::IsNullOrWhiteSpace($BaseDir)) {
    $BaseDir = if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $PSScriptRoot
    } elseif ($MyInvocation.MyCommand.Path) {
        Split-Path -Parent $MyInvocation.MyCommand.Path
    } else {
        Join-Path $env:ProgramData "ShutdownCleaner"
    }
}

$dirtyFlag    = Join-Path $BaseDir "session.dirty"
$cleanupPath  = Join-Path $BaseDir "Invoke-ShutdownCleanup.ps1"
$logDir       = Join-Path $BaseDir "logs"

if (-not (Test-Path -LiteralPath $logDir)) {
    New-Item -Path $logDir -ItemType Directory -Force | Out-Null
}
$recoveryLog = Join-Path $logDir "startup-recovery.log"

function Write-RecoveryLog {
    param([string]$Message)
    $line = "{0} [STARTUP] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
    Add-Content -Path $recoveryLog -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
}

if (Test-Path -LiteralPath $dirtyFlag) {
    Write-RecoveryLog "Se detecto apagado abrupto (existe session.dirty). Ejecutando limpieza de recuperacion..."
    if (Test-Path -LiteralPath $cleanupPath) {
        & $cleanupPath -BaseDir $BaseDir
        Write-RecoveryLog "Limpieza de recuperacion finalizada."
    } else {
        Write-RecoveryLog "ERROR: No se encontro $cleanupPath"
    }
} else {
    Write-RecoveryLog "Apagado anterior limpio (sin session.dirty). No se requiere limpieza al inicio."
}

# Marcar la nueva sesion como activa (se eliminara al completarse un apagado limpio)
Set-Content -LiteralPath $dirtyFlag -Value ((Get-Date).ToString("o")) -Encoding UTF8 -Force
