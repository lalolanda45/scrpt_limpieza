<#
.SYNOPSIS
    Actualiza el repositorio local desde origin usando git pull --ff-only.
#>
[CmdletBinding()]
param(
    [string]$RepoRoot = (Split-Path $PSScriptRoot -Parent)
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

Write-Host "`n--- 8. Actualizar scripts ---" -ForegroundColor Cyan

if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) {
    Write-Warning "Git no esta instalado en este equipo."
    return
}

if (-not (Test-Path (Join-Path $RepoRoot ".git"))) {
    Write-Warning "El directorio '$RepoRoot' no es un repositorio Git."
    return
}

Push-Location $RepoRoot
try {
    & git.exe pull --ff-only
    if ($LASTEXITCODE -eq 0) {
        $latest = & git.exe log --oneline -n 1
        Write-Host "[OK] Scripts actualizados. Ultimo commit: $latest" -ForegroundColor Green
    } else {
        Write-Warning "No se pudo actualizar con fast-forward (revise cambios locales o conectividad)."
    }
} finally {
    Pop-Location
}
