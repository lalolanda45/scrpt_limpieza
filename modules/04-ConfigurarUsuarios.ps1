#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Lista usuarios locales y permite crear una cuenta estandar sin contrasenas hardcodeadas.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

Write-Host "`n--- 4. Configurar usuarios ---" -ForegroundColor Cyan

Write-Host "Usuarios locales actuales:" -ForegroundColor Gray
Get-LocalUser | Select-Object Name, Enabled, Description | Format-Table -AutoSize

$create = Read-Host "¿Deseas crear un nuevo usuario local estandar? (S/N)"
if ($create -notmatch '^[sS]') {
    Write-Host "Sin cambios en usuarios." -ForegroundColor Yellow
    return
}

$username = Read-Host "Nombre del usuario (ej. Alumno)"
if ([string]::IsNullOrWhiteSpace($username)) {
    Write-Warning "Nombre vacio. Operacion cancelada."
    return
}

if (Get-LocalUser -Name $username -ErrorAction SilentlyContinue) {
    Write-Warning "El usuario '$username' ya existe."
    return
}

$secPass = Read-Host "Contrasena para '$username'" -AsSecureString
New-LocalUser -Name $username -Password $secPass -Description "Usuario estandar EEST N°3" -PasswordNeverExpires | Out-Null
$usersGroup = Get-LocalGroup -SID "S-1-5-32-545" -ErrorAction SilentlyContinue
if ($usersGroup) {
    Add-LocalGroupMember -Group $usersGroup -Member $username -ErrorAction SilentlyContinue
}
Write-Host "[OK] Usuario estandar '$username' creado correctamente." -ForegroundColor Green
