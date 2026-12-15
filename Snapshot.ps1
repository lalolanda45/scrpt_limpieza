# Ejecutar como administrador al instalar; repetir solo para aceptar un nuevo estado base.
# Una base fija evita aceptar como permanente una instalacion cuyo borrado fallo.
#Requires -RunAsAdministrator
param([switch]$Replace)
. "$PSScriptRoot\Common.ps1"
$dest=Join-Path $PSScriptRoot 'baseline.json'
if((Test-Path $dest) -and -not $Replace){throw 'La base ya existe. Use -Replace para renovarla expresamente.'}
$snapshot=Get-Inventory
$snapshot | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath "$dest.new" -Encoding UTF8
Move-Item -LiteralPath "$dest.new" -Destination $dest -Force
Write-Log 'BASELINE creada'
