#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Instala y registra ShutdownCleaner como Script de Apagado de GPO Local.
.DESCRIPTION
    1. Copia los archivos a C:\ProgramData\ShutdownCleaner y restringe permisos NTFS.
    2. Genera la linea base inicial (baseline.json) ejecutando New-Baseline.ps1.
    3. Registra Invoke-ShutdownCleanup.ps1 como Script de Apagado de Directiva de Grupo Local
       (scripts.ini + claves de Registro de Group Policy\Scripts\Shutdown y State).
    4. Desactiva Fast Startup (HiberbootEnabled=0) y ajusta MaxGPOScriptWait y WaitToKillServiceTimeout.
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:ProgramData "ShutdownCleaner"),
    [ValidateSet("", "EEST3", "LaPiedad", "Windows")]
    [string]$WallpaperChoice = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Write-Host "=== Instalando ShutdownCleaner en $InstallDir ===" -ForegroundColor Cyan

# 1. Crear carpeta protegida y copiar archivos
if (-not (Test-Path $InstallDir)) {
    New-Item -Path $InstallDir -ItemType Directory -Force | Out-Null
}
New-Item -Path (Join-Path $InstallDir "logs") -ItemType Directory -Force | Out-Null

$filesToCopy = @("config.json", "New-Baseline.ps1", "Invoke-ShutdownCleanup.ps1", "Invoke-StartupRecovery.ps1")
foreach ($file in $filesToCopy) {
    $src = Join-Path $PSScriptRoot $file
    if (-not (Test-Path $src)) {
        throw "No se encontro el archivo requerido: $src"
    }
    Copy-Item -Path $src -Destination (Join-Path $InstallDir $file) -Force
}

# Seleccionar y copiar fondo de escritorio institucional a C:\Windows\Web\Wallpaper
if ([string]::IsNullOrWhiteSpace($WallpaperChoice)) {
    Write-Host ""
    Write-Host "Seleccione el fondo de escritorio predeterminado:" -ForegroundColor Cyan
    Write-Host "  1. E.E.S.T. N°3 (Dr. Rene Favaloro)"
    Write-Host "  2. Instituto Tecnico La Piedad"
    Write-Host "  3. Fondo predeterminado de Windows"
    $wpSel = Read-Host "Opcion [1-3] (Enter = 1)"
    switch ($wpSel.Trim()) {
        "2" { $WallpaperChoice = "LaPiedad" }
        "3" { $WallpaperChoice = "Windows" }
        default { $WallpaperChoice = "EEST3" }
    }
}

$winWallpaperDir = Join-Path $env:SystemRoot "Web\Wallpaper"
if (-not (Test-Path -LiteralPath $winWallpaperDir)) { New-Item -Path $winWallpaperDir -ItemType Directory -Force | Out-Null }

$installedConfigPath = Join-Path $InstallDir "config.json"
$installedConfig = Get-Content -LiteralPath $installedConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json

function Set-SchoolBranding {
    param(
        [string]$SchoolLabel,
        [string]$WallpaperSrc,
        [string]$WallpaperDstName,
        [string]$LockSrc,
        [string]$LockDstName,
        [string]$AvatarSrc,
        [string]$AvatarDstName,
        $ConfigObj
    )

    if (Test-Path -LiteralPath $WallpaperSrc) {
        $dstImg = Join-Path $winWallpaperDir $WallpaperDstName
        Copy-Item -LiteralPath $WallpaperSrc -Destination $dstImg -Force
        $ConfigObj.DefaultWallpaperPath = $dstImg
        Write-Host "[OK] Fondo $SchoolLabel configurado: $dstImg" -ForegroundColor Green
    }

    if (Test-Path -LiteralPath $LockSrc) {
        $winScreenDir = Join-Path $env:SystemRoot "Web\Screen"
        if (-not (Test-Path -LiteralPath $winScreenDir)) { New-Item -Path $winScreenDir -ItemType Directory -Force | Out-Null }
        $lockDst = Join-Path $winScreenDir $LockDstName
        Copy-Item -LiteralPath $LockSrc -Destination $lockDst -Force

        $persPolKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization"
        if (-not (Test-Path $persPolKey)) { New-Item -Path $persPolKey -Force | Out-Null }
        Set-ItemProperty -Path $persPolKey -Name "LockScreenImage"      -Value $lockDst -Type String -Force
        Set-ItemProperty -Path $persPolKey -Name "NoChangingLockScreen" -Value 1        -Type DWord  -Force

        $cspKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP"
        if (-not (Test-Path $cspKey)) { New-Item -Path $cspKey -Force | Out-Null }
        Set-ItemProperty -Path $cspKey -Name "LockScreenImagePath"   -Value $lockDst -Type String -Force
        Set-ItemProperty -Path $cspKey -Name "LockScreenImageUrl"    -Value $lockDst -Type String -Force
        Set-ItemProperty -Path $cspKey -Name "LockScreenImageStatus" -Value 1        -Type DWord  -Force

        $sysPolKey2 = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System"
        if (-not (Test-Path $sysPolKey2)) { New-Item -Path $sysPolKey2 -Force | Out-Null }
        Set-ItemProperty -Path $sysPolKey2 -Name "DisableLogonBackgroundImage"     -Value 0 -Type DWord -Force
        Set-ItemProperty -Path $sysPolKey2 -Name "DisableAcrylicBackgroundOnLogon" -Value 1 -Type DWord -Force

        $cloudPolKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent"
        if (-not (Test-Path $cloudPolKey)) { New-Item -Path $cloudPolKey -Force | Out-Null }
        Set-ItemProperty -Path $cloudPolKey -Name "DisableWindowsSpotlightFeatures" -Value 1 -Type DWord -Force

        $verInfo = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction SilentlyContinue
        $buildNum = if ($verInfo -and $verInfo.CurrentBuild) { [int]$verInfo.CurrentBuild } else { 99999 }
        if ($buildNum -lt 16299) {
            $img100 = Join-Path $winScreenDir "img100.jpg"
            $img100Bak = Join-Path $winScreenDir "img100.jpg.bak"
            if (Test-Path -LiteralPath $img100) {
                if (-not (Test-Path -LiteralPath $img100Bak)) {
                    Copy-Item -LiteralPath $img100 -Destination $img100Bak -Force -ErrorAction SilentlyContinue
                }
                $null = & takeown.exe /f $img100 /a 2>&1
                $null = & icacls.exe $img100 /grant "*S-1-5-32-544:F" 2>&1
                Copy-Item -LiteralPath $LockSrc -Destination $img100 -Force
                Write-Host "[OK] Compatibilidad Windows 10 build ${buildNum}: img100.jpg actualizado (respaldo en img100.jpg.bak)." -ForegroundColor Green
            }
        }

        try {
            [Windows.System.UserProfile.LockScreen, Windows.System.UserProfile, ContentType = WindowsRuntime] | Out-Null
            [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime] | Out-Null
            Add-Type -AssemblyName System.Runtime.WindowsRuntime
            $asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
                $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
            })[0]
            $asTaskAction = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
                $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction'
            })[0]
            $fileTask = $asTaskGeneric.MakeGenericMethod([Windows.Storage.StorageFile]).Invoke($null, @([Windows.Storage.StorageFile]::GetFileFromPathAsync($lockDst)))
            $fileTask.Wait()
            $setTask = $asTaskAction.Invoke($null, @([Windows.System.UserProfile.LockScreen]::SetImageFileAsync($fileTask.Result)))
            $setTask.Wait()
            Write-Host "[OK] Pantalla de bloqueo aplicada en tiempo real via WinRT." -ForegroundColor Green
        } catch {
            Write-Warning "WinRT LockScreen no disponible en esta sesion: $($_.Exception.Message)"
        }
        Write-Host "[OK] Pantalla de bloqueo e inicio de sesion $SchoolLabel configuradas: $lockDst" -ForegroundColor Green
    }

    if (Test-Path -LiteralPath $AvatarSrc) {
        $acctPicDir = Join-Path $env:ProgramData "Microsoft\User Account Pictures"
        if (-not (Test-Path -LiteralPath $acctPicDir)) { New-Item -Path $acctPicDir -ItemType Directory -Force | Out-Null }
        $avatarDst = Join-Path $acctPicDir $AvatarDstName
        Copy-Item -LiteralPath $AvatarSrc -Destination $avatarDst -Force

        # Guardar ruta en config.json para que SYSTEM la aplique a todos los SIDs al apagar sin PermissionDenied
        if ($ConfigObj.PSObject.Properties["DefaultAvatarPath"]) {
            $ConfigObj.DefaultAvatarPath = $avatarDst
        } else {
            $ConfigObj | Add-Member -MemberType NoteProperty -Name "DefaultAvatarPath" -Value $avatarDst -Force
        }

        $acctUsersRoot = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AccountPicture\Users"
        if (-not (Test-Path $acctUsersRoot)) { New-Item -Path $acctUsersRoot -Force -ErrorAction SilentlyContinue | Out-Null }
        $sizes = @("Image32", "Image40", "Image48", "Image96", "Image192", "Image200", "Image240", "Image448", "Image1080")

        Get-ChildItem -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList" -ErrorAction SilentlyContinue |
            Where-Object { $_.PSChildName -match '^S-1-5-21-|^S-1-12-1-' } |
            ForEach-Object {
                try {
                    $sidKey = Join-Path $acctUsersRoot $_.PSChildName
                    if (-not (Test-Path $sidKey)) { New-Item -Path $sidKey -Force -ErrorAction Stop | Out-Null }
                    foreach ($sz in $sizes) {
                        Set-ItemProperty -Path $sidKey -Name $sz -Value $avatarDst -Type String -Force -ErrorAction Stop
                    }
                } catch {
                    # Otros SIDs pertenecen a SYSTEM; se aplicaran automaticamente al apagar como SYSTEM
                }
            }
        Write-Host "[OK] Escudo $SchoolLabel configurado ($avatarDst; se aplicara a todos los usuarios)." -ForegroundColor Green
    }
}

switch ($WallpaperChoice) {
    "EEST3" {
        Set-SchoolBranding `
            -SchoolLabel "E.E.S.T. N°3" `
            -WallpaperSrc (Join-Path $PSScriptRoot "assets\wallpaper-eest3.jpg") `
            -WallpaperDstName "EEST3-Wallpaper.jpg" `
            -LockSrc (Join-Path $PSScriptRoot "assets\lockscreen-eest3.jpg") `
            -LockDstName "EEST3-LockScreen.jpg" `
            -AvatarSrc (Join-Path $PSScriptRoot "assets\avatar-eest3.jpg") `
            -AvatarDstName "EEST3-Avatar.jpg" `
            -ConfigObj $installedConfig
    }
    "LaPiedad" {
        Set-SchoolBranding `
            -SchoolLabel "Instituto Tecnico La Piedad" `
            -WallpaperSrc (Join-Path $PSScriptRoot "assets\wallpaper-lapiedad.jpg") `
            -WallpaperDstName "LaPiedad-Wallpaper.jpg" `
            -LockSrc (Join-Path $PSScriptRoot "assets\lockscreen-lapiedad.jpg") `
            -LockDstName "LaPiedad-LockScreen.jpg" `
            -AvatarSrc (Join-Path $PSScriptRoot "assets\avatar-lapiedad.jpg") `
            -AvatarDstName "LaPiedad-Avatar.jpg" `
            -ConfigObj $installedConfig
    }
    "Windows" {
        $installedConfig.DefaultWallpaperPath = ""
        Write-Host "[OK] Configurado fondo predeterminado de Windows." -ForegroundColor Green
    }
}
$installedConfig | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $installedConfigPath -Encoding UTF8 -Force

# Restringir permisos NTFS usando SIDs universales (independiente del idioma de Windows)
$acl = Get-Acl -Path $InstallDir
$acl.SetAccessRuleProtection($true, $false)
$adminSid   = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")
$systemSid  = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-18")
$adminRule  = New-Object System.Security.AccessControl.FileSystemAccessRule($adminSid, "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow")
$systemRule = New-Object System.Security.AccessControl.FileSystemAccessRule($systemSid, "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow")
$acl.SetAccessRule($adminRule)
$acl.SetAccessRule($systemRule)
Set-Acl -Path $InstallDir -AclObject $acl
Write-Host "[OK] Archivos copiados y permisos NTFS aplicados." -ForegroundColor Green

# Leer configuracion
$config = Get-Content -Path (Join-Path $InstallDir "config.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$maxGpoWait = if ($config.MaxGPOScriptWaitSeconds) { [int]$config.MaxGPOScriptWaitSeconds } else { 180 }
$waitToKill = if ($config.WaitToKillServiceTimeoutMs) { [string]$config.WaitToKillServiceTimeoutMs } else { "10000" }

# 2. Generar linea base inicial
& (Join-Path $InstallDir "New-Baseline.ps1") `
    -OutputPath (Join-Path $InstallDir "baseline.json") `
    -ConfigPath (Join-Path $InstallDir "config.json")

# 3. Registrar Scripts de Inicio (recuperacion) y Apagado en Directiva de Grupo Local (GPO)
$scriptExe    = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$shutdownArgs = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$InstallDir\Invoke-ShutdownCleanup.ps1`""
$startupArgs  = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$InstallDir\Invoke-StartupRecovery.ps1`""

$gpoScriptsDir  = Join-Path $env:SystemRoot "System32\GroupPolicy\Machine\Scripts"
$gpoShutdownDir = Join-Path $gpoScriptsDir "Shutdown"
$gpoStartupDir  = Join-Path $gpoScriptsDir "Startup"
if (-not (Test-Path $gpoShutdownDir)) { New-Item -Path $gpoShutdownDir -ItemType Directory -Force | Out-Null }
if (-not (Test-Path $gpoStartupDir))  { New-Item -Path $gpoStartupDir  -ItemType Directory -Force | Out-Null }

# Actualizar scripts.ini (formato Unicode/UTF-16LE requerido por Windows)
$scriptsIniPath = Join-Path $gpoScriptsDir "scripts.ini"
$iniContent = @"
[Startup]
0CmdLine=$scriptExe
0Parameters=$startupArgs
[Shutdown]
0CmdLine=$scriptExe
0Parameters=$shutdownArgs
"@
Set-Content -Path $scriptsIniPath -Value $iniContent -Encoding Unicode

# Actualizar gpt.ini (requerido para que Windows procese scripts.ini al apagar)
$gptIniPath = Join-Path $env:SystemRoot "System32\GroupPolicy\gpt.ini"
$cseGuidPair = "[{42B5FAAE-6536-11D2-AE5A-0000F87571E3}{40B6664F-4972-11D1-A7CA-0000F87571E3}]"
$version = 1
$extNames = $cseGuidPair
if (Test-Path -LiteralPath $gptIniPath) {
    $gptLines = Get-Content -LiteralPath $gptIniPath -ErrorAction SilentlyContinue
    foreach ($line in $gptLines) {
        if ($line -match '^\s*Version\s*=\s*(\d+)') {
            $curVer = [int64]$Matches[1]
            $version = ($curVer -band 0xFFFF0000) -bor (($curVer + 1) -band 0xFFFF)
        }
        if ($line -match '^\s*gPCMachineExtensionNames\s*=\s*(.+)$') {
            $existingExt = $Matches[1].Trim()
            if ($existingExt -notlike "*42B5FAAE-6536-11D2-AE5A-0000F87571E3*") {
                $extNames = "$existingExt$cseGuidPair"
            } else {
                $extNames = $existingExt
            }
        }
    }
}
$gptContent = @"
[General]
gPCMachineExtensionNames=$extNames
Version=$version
"@
Set-Content -Path $gptIniPath -Value $gptContent -Encoding ASCII

# Registrar en ambas ramas del Registro de GPO (Configuracion y Estado) para Startup y Shutdown
$gpoRegistrations = @(
    @{ Root = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\Scripts\Shutdown\0";                 Args = $shutdownArgs },
    @{ Root = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\State\Machine\Scripts\Shutdown\0";   Args = $shutdownArgs },
    @{ Root = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\Scripts\Startup\0";                  Args = $startupArgs },
    @{ Root = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\State\Machine\Scripts\Startup\0";    Args = $startupArgs }
)

foreach ($reg in $gpoRegistrations) {
    $root = $reg.Root
    if (-not (Test-Path $root)) { New-Item -Path $root -Force | Out-Null }
    Set-ItemProperty -Path $root -Name "GPO-ID"          -Value "LocalGPO" -Type String
    Set-ItemProperty -Path $root -Name "SOM-ID"          -Value "Local" -Type String
    Set-ItemProperty -Path $root -Name "FileSysPath"     -Value "$env:SystemRoot\System32\GroupPolicy\Machine" -Type String
    Set-ItemProperty -Path $root -Name "DisplayName"     -Value "Local Group Policy" -Type String
    Set-ItemProperty -Path $root -Name "GPOName"         -Value "Local Group Policy" -Type String
    Set-ItemProperty -Path $root -Name "PSScriptOrder"   -Value 1 -Type DWord

    $slot0 = Join-Path $root "0"
    if (-not (Test-Path $slot0)) { New-Item -Path $slot0 -Force | Out-Null }
    Set-ItemProperty -Path $slot0 -Name "Script"         -Value $scriptExe -Type String
    Set-ItemProperty -Path $slot0 -Name "Parameters"     -Value $reg.Args -Type String
    Set-ItemProperty -Path $slot0 -Name "IsPowershell"   -Value 0 -Type DWord
    Set-ItemProperty -Path $slot0 -Name "ExecTime"       -Value ([byte[]](0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)) -Type Binary
}

# Crear bandera inicial de sesion activa (si se apaga abruptamente ahora, se recuperara al iniciar)
Set-Content -LiteralPath (Join-Path $InstallDir "session.dirty") -Value ((Get-Date).ToString("o")) -Encoding UTF8 -Force
Write-Host "[OK] Scripts de inicio (recuperacion) y apagado registrados en Directiva de Grupo Local (GPO)." -ForegroundColor Green

# 4. Ajustes del sistema para ejecucion confiable al apagar
# Desactivar Fast Startup (HiberbootEnabled = 0)
$powerKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power"
if (Test-Path $powerKey) {
    Set-ItemProperty -Path $powerKey -Name "HiberbootEnabled" -Value 0 -Type DWord
    Write-Host "[OK] Fast Startup (HiberbootEnabled) desactivado para garantizar ejecucion en apagado." -ForegroundColor Green
}

# Configurar tiempo maximo para scripts de GPO (MaxGPOScriptWait)
$sysPolKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System"
if (-not (Test-Path $sysPolKey)) { New-Item -Path $sysPolKey -Force | Out-Null }
Set-ItemProperty -Path $sysPolKey -Name "MaxGPOScriptWait" -Value $maxGpoWait -Type DWord

# Configurar WaitToKillServiceTimeout
$ctrlKey = "HKLM:\SYSTEM\CurrentControlSet\Control"
Set-ItemProperty -Path $ctrlKey -Name "WaitToKillServiceTimeout" -Value $waitToKill -Type String
Write-Host "[OK] Timeouts ajustados (MaxGPOScriptWait=${maxGpoWait}s, WaitToKillServiceTimeout=${waitToKill}ms)." -ForegroundColor Green

# Forzar actualizacion de directiva local de equipo
$null = & gpupdate.exe /target:computer /force /wait:15 2>&1
Write-Host "[OK] Directiva de grupo local actualizada (gpupdate)." -ForegroundColor Green

Write-Host ""
Write-Host "Instalacion completada. Para probar sin borrar ni desinstalar nada, ejecuta:" -ForegroundColor Yellow
Write-Host "  powershell -ExecutionPolicy Bypass -File `"$InstallDir\Invoke-ShutdownCleanup.ps1`" -DryRun" -ForegroundColor White
