<#
.SYNOPSIS
    Descarga la ultima version de EEST N°3 desde GitHub (sin requerir Git)
    y ejecuta el asistente interactivo Asistente-EEST3.ps1.
.EXAMPLE
    irm https://raw.githubusercontent.com/lalolanda45/scrpt_limpieza/main/bootstrap.ps1 | iex
#>
$ErrorActionPreference = "Stop"

# Verificar privilegios de Administrador
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw "Ejecute Windows PowerShell como Administrador antes de correr este comando."
}

$repoOwner  = "lalolanda45"
$repoName   = "scrpt_limpieza"
$branch     = "main"
$zipUrl     = "https://github.com/$repoOwner/$repoName/archive/refs/heads/$branch.zip"
$installDir = Join-Path $env:SystemDrive "EEST3\$repoName"
$tempZip    = Join-Path $env:TEMP "$repoName-$branch.zip"
$tempExt    = Join-Path $env:TEMP "$repoName-extract"

Write-Host "Descargando $repoOwner/$repoName ($branch) desde GitHub..." -ForegroundColor Cyan
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -Uri $zipUrl -OutFile $tempZip -UseBasicParsing

if (Test-Path -LiteralPath $tempExt) {
    Remove-Item -LiteralPath $tempExt -Recurse -Force
}
Expand-Archive -LiteralPath $tempZip -DestinationPath $tempExt -Force

$extractedRoot = Join-Path $tempExt "$repoName-$branch"
if (-not (Test-Path -LiteralPath $extractedRoot)) {
    throw "No se encontro el contenido extraido en $extractedRoot"
}

if (-not (Test-Path -LiteralPath $installDir)) {
    New-Item -Path $installDir -ItemType Directory -Force | Out-Null
}
Copy-Item -Path (Join-Path $extractedRoot "*") -Destination $installDir -Recurse -Force

# Limpiar temporales de descarga
Remove-Item -LiteralPath $tempZip -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $tempExt -Recurse -Force -ErrorAction SilentlyContinue

Set-Location -LiteralPath $installDir
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
& (Join-Path $installDir "Asistente-EEST3.ps1")
