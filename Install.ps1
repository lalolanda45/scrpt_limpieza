#Requires -RunAsAdministrator
param([ValidateRange(20,240)][int]$BudgetSeconds=90,[switch]$AuditOnly,[switch]$SetServiceTimeout)
$ErrorActionPreference='Stop'
if(-not [Environment]::Is64BitProcess){throw 'Ejecute Windows PowerShell de 64 bits.'}
if((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID -match '^Core'){throw 'Se requiere Windows Pro, Education o Enterprise con directiva local.'}
$dest=Join-Path $env:ProgramData 'ShutdownCleanup'
if(Test-Path $dest){throw "Ya existe $dest. Revise la instalacion anterior antes de reemplazarla."}
New-Item -ItemType Directory -Path $dest | Out-Null
# Asegura codigo/base/reglas: usuarios comunes no pueden alterarlos.
& icacls.exe $dest /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
if($LASTEXITCODE -ne 0){throw 'No se pudieron asegurar permisos'}
foreach($file in @('Common.ps1','Snapshot.ps1','Shutdown.ps1','rules.json')){Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $dest}
$policy=Join-Path $env:SystemRoot 'System32\GroupPolicy'
$scripts=Join-Path $policy 'Machine\Scripts'
New-Item -ItemType Directory -Path $scripts -Force | Out-Null
# API INI: conserva otras entradas de directiva. UTF-16LE para scripts.ini.
Add-Type @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class CleanupIni {
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode)] public static extern uint GetPrivateProfileString(string s,string k,string d,StringBuilder b,uint n,string f);
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] public static extern bool WritePrivateProfileString(string s,string k,string v,string f);
}
'@
function Read-Ini($file,$section,$key){$b=[Text.StringBuilder]::new(32768);[void][CleanupIni]::GetPrivateProfileString($section,$key,'',$b,32768,$file);$b.ToString()}
function Write-Ini($file,$section,$key,$value){if(-not [CleanupIni]::WritePrivateProfileString($section,$key,$value,$file)){throw "Error escribiendo $file"}}
$ini=Join-Path $scripts 'scripts.ini';$gpt=Join-Path $policy 'gpt.ini'
foreach($f in @($ini,$gpt)){if(Test-Path $f){Copy-Item -LiteralPath $f -Destination (Join-Path $dest ([IO.Path]::GetFileName($f)+'.backup'))}else{[IO.File]::WriteAllText($f,'',[Text.Encoding]::Unicode)}}
& "$dest\Snapshot.ps1"
$ps="$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$arguments="-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$dest\Shutdown.ps1`" -BudgetSeconds $BudgetSeconds"
if($AuditOnly){$arguments+=' -AuditOnly'}
$index=0;while(Read-Ini $ini Shutdown "${index}CmdLine"){$index++}
Write-Ini $ini Shutdown "${index}CmdLine" $ps
Write-Ini $ini Shutdown "${index}Parameters" $arguments
$ext=Read-Ini $gpt General gPCMachineExtensionNames
$pair='[{42B5FAAE-6536-11D2-AE5A-0000F87571E3}{40B6664F-4972-11D1-A7CA-0000F87571E3}]'
if($ext -notlike '*42B5FAAE-6536-11D2-AE5A-0000F87571E3*'){Write-Ini $gpt General gPCMachineExtensionNames ($ext+$pair)}
$versionText=Read-Ini $gpt General Version
$version=0L;if($versionText){$version=[long]$versionText}
Write-Ini $gpt General Version ([string](($version -band 0xFFFF0000L) -bor (($version+1) -band 0xFFFF)))
# Registra tambien cache de Scripts solicitada; no sobrescribe otras GPO.
$reg='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\Scripts\Shutdown'
$slot=0;while(Test-Path "$reg\$slot"){$slot++}
$key="$reg\$slot";New-Item "$key\0" -Force | Out-Null
foreach($kv in @{'GPO-ID'='LocalGPO';'SOM-ID'='Local';FileSysPath=(Join-Path $policy 'Machine');DisplayName='Local Group Policy';GPOName='Local Group Policy'}.GetEnumerator()){New-ItemProperty $key -Name $kv.Key -Value $kv.Value -PropertyType String -Force | Out-Null}
New-ItemProperty "$key\0" -Name Script -Value $ps -PropertyType String -Force | Out-Null
New-ItemProperty "$key\0" -Name Parameters -Value $arguments -PropertyType String -Force | Out-Null
New-ItemProperty "$key\0" -Name IsPowershell -Value 0 -PropertyType DWord -Force | Out-Null
$settings=@(
 @{Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System';Name='MaxGPOScriptWait';Value=($BudgetSeconds+30);Type='DWord'},
 @{Path='HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power';Name='HiberbootEnabled';Value=0;Type='DWord'}
)
if($SetServiceTimeout){$settings+=@{Path='HKLM:\SYSTEM\CurrentControlSet\Control';Name='WaitToKillServiceTimeout';Value='10000';Type='String'}}
$previous=@()
foreach($s in $settings){
    $old=Get-ItemProperty -LiteralPath $s.Path -Name $s.Name -ErrorAction SilentlyContinue
    $previous+=@{Path=$s.Path;Name=$s.Name;Existed=($null -ne $old);Value=$(if($old){$old.($s.Name)});Type=$s.Type}
}
@{Settings=$previous;RegistrySlot=$key;IniIndex=$index;Installed=(Get-Date -Format o)} | ConvertTo-Json -Depth 6 | Set-Content "$dest\installation.json" -Encoding UTF8
foreach($s in $settings){New-Item $s.Path -Force | Out-Null;New-ItemProperty -LiteralPath $s.Path -Name $s.Name -Value $s.Value -PropertyType $s.Type -Force | Out-Null}
& gpupdate.exe /target:computer /force /wait:15
Write-Host "Instalado en $dest. Revise gpedit.msc > Configuracion del equipo > Configuracion de Windows > Scripts > Apagado."
Write-Host 'No se ejecuto ninguna limpieza durante la instalacion. Reinicie para aplicar y validar la directiva.'
