#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Genera o actualiza la linea base (snapshot) de software instalado en el equipo.
.DESCRIPTION
    Recopila aplicaciones instaladas desde:
      - HKLM 64-bit y 32-bit (WOW6432Node)
      - Perfiles de usuario (HKEY_USERS cargados y NTUSER.DAT desconectados)
      - Paquetes Appx (provisionados e instalados por usuario)
    Guarda el inventario en formato JSON para ser comparado durante el apagado.
#>
[CmdletBinding()]
param(
    [string]$OutputPath = "",
    [string]$ConfigPath = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

$scriptDir = if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
    $PSScriptRoot
} elseif ($MyInvocation.MyCommand.Path) {
    Split-Path -Parent $MyInvocation.MyCommand.Path
} else {
    Join-Path $env:ProgramData "ShutdownCleaner"
}
if ([string]::IsNullOrWhiteSpace($OutputPath)) { $OutputPath = Join-Path $scriptDir "baseline.json" }
if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = Join-Path $scriptDir "config.json" }

function Get-Config {
    param([string]$Path)
    if (Test-Path $Path) {
        return Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    return [pscustomobject]@{
        ExcludedProfileFolders = @("All Users", "Default", "Default User", "Public", "defaultuser0")
    }
}

function Read-UninstallKey {
    param(
        [string]$RegistryPath,
        [string]$Scope,
        [string]$ProfileName = "MACHINE"
    )

    $items = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path $RegistryPath)) { return $items }

    Get-ChildItem -Path $RegistryPath -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            $props = Get-ItemProperty -Path $_.PSPath -ErrorAction Stop
            $displayName = $props.PSObject.Properties["DisplayName"]
            if (-not $displayName -or [string]::IsNullOrWhiteSpace($displayName.Value)) { return }

            $sysComp = $props.PSObject.Properties["SystemComponent"]
            if ($sysComp -and $sysComp.Value -eq 1) { return }

            $parentKey = $props.PSObject.Properties["ParentKeyName"]
            if ($parentKey -and -not [string]::IsNullOrWhiteSpace($parentKey.Value)) { return }

            $items.Add([pscustomobject]@{
                KeyName              = $_.PSChildName
                Scope                = $Scope
                Profile              = $ProfileName
                DisplayName          = [string]$displayName.Value
                Publisher            = if ($props.PSObject.Properties["Publisher"]) { [string]$props.Publisher } else { "" }
                DisplayVersion       = if ($props.PSObject.Properties["DisplayVersion"]) { [string]$props.DisplayVersion } else { "" }
                QuietUninstallString = if ($props.PSObject.Properties["QuietUninstallString"]) { [string]$props.QuietUninstallString } else { "" }
                UninstallString      = if ($props.PSObject.Properties["UninstallString"]) { [string]$props.UninstallString } else { "" }
            })
        } catch {
            # Ignorar subclaves inaccesibles
        }
    }
    return $items
}

function Get-AllUserUninstallEntries {
    param([string[]]$ExcludedFolders)

    $results = New-Object System.Collections.Generic.List[object]
    $usersRoot = Join-Path $env:SystemDrive "Users"
    if (-not (Test-Path $usersRoot)) { return $results }

    # Mapear perfiles cargados actualmente en HKEY_USERS mediante ProfileList
    $loadedSids = @{}
    $profileListPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList"
    Get-ChildItem -Path $profileListPath -ErrorAction SilentlyContinue | ForEach-Object {
        $sid = $_.PSChildName
        $imgPath = (Get-ItemProperty -Path $_.PSPath -Name "ProfileImagePath" -ErrorAction SilentlyContinue).ProfileImagePath
        if ($imgPath) {
            $loadedSids[$imgPath.TrimEnd('\').ToLowerInvariant()] = $sid
        }
    }

    $profiles = Get-ChildItem -Path $usersRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { $ExcludedFolders -notcontains $_.Name }

    foreach ($prof in $profiles) {
        $profPathKey = $prof.FullName.TrimEnd('\').ToLowerInvariant()
        $sid = $loadedSids[$profPathKey]

        if ($sid -and (Test-Path "Registry::HKEY_USERS\$sid")) {
            $uPath = "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Uninstall"
            foreach ($entry in (Read-UninstallKey -RegistryPath $uPath -Scope "HKCU" -ProfileName $prof.Name)) {
                $results.Add($entry)
            }
        } else {
            $ntUserDat = Join-Path $prof.FullName "NTUSER.DAT"
            if (Test-Path $ntUserDat) {
                $tempHive = "HKU\SC_TEMP_$($prof.Name -replace '[^a-zA-Z0-9]', '_')"
                $null = & reg.exe load $tempHive $ntUserDat 2>&1
                if ($LASTEXITCODE -eq 0) {
                    try {
                        $uPath = "Registry::HKEY_USERS\$($tempHive.Substring(4))\Software\Microsoft\Windows\CurrentVersion\Uninstall"
                        foreach ($entry in (Read-UninstallKey -RegistryPath $uPath -Scope "HKCU" -ProfileName $prof.Name)) {
                            $results.Add($entry)
                        }
                    } finally {
                        [gc]::Collect()
                        [gc]::WaitForPendingFinalizers()
                        Start-Sleep -Milliseconds 150
                        $null = & reg.exe unload $tempHive 2>&1
                    }
                }
            }
        }
    }
    return $results
}

Write-Host "[ShutdownCleaner] Generando linea base de software..." -ForegroundColor Cyan
$config = Get-Config -Path $ConfigPath

$win32 = New-Object System.Collections.Generic.List[object]
foreach ($entry in (Read-UninstallKey -RegistryPath "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall" -Scope "HKLM64")) {
    $win32.Add($entry)
}
foreach ($entry in (Read-UninstallKey -RegistryPath "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall" -Scope "HKLM32")) {
    $win32.Add($entry)
}
foreach ($entry in (Get-AllUserUninstallEntries -ExcludedFolders $config.ExcludedProfileFolders)) {
    $win32.Add($entry)
}

$appxNames = @()
try {
    $appxNames = @(
        Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue |
            Where-Object {
                $isFw = if ($_.PSObject.Properties["IsFramework"]) { [bool]$_.IsFramework } else { $false }
                $nonRem = if ($_.PSObject.Properties["NonRemovable"]) { [bool]$_.NonRemovable } else { $false }
                (-not $isFw) -and (-not $nonRem)
            } |
            Select-Object -ExpandProperty Name -Unique
    )
} catch {
    Write-Warning "No se pudieron enumerar paquetes Appx: $($_.Exception.Message)"
}

function Get-ProfileShellDesktopPath {
    param(
        [string]$ProfileName,
        [string]$ProfilePath,
        [string]$Sid
    )

    $paths = New-Object System.Collections.Generic.List[string]
    $defaultDesktop = Join-Path $ProfilePath "Desktop"
    if (Test-Path -LiteralPath $defaultDesktop) { $paths.Add($defaultDesktop) }

    $hiveRoot = $null
    $mountedTemp = $false
    $tempHiveName = $null

    if ($Sid -and (Test-Path "Registry::HKEY_USERS\$Sid")) {
        $hiveRoot = "Registry::HKEY_USERS\$Sid"
    } else {
        $ntUserDat = Join-Path $ProfilePath "NTUSER.DAT"
        if (Test-Path -LiteralPath $ntUserDat) {
            $tempHiveName = "SC_BD_$($ProfileName -replace '[^a-zA-Z0-9]', '_')"
            $null = & reg.exe load "HKU\$tempHiveName" $ntUserDat 2>&1
            if ($LASTEXITCODE -eq 0) {
                $mountedTemp = $true
                $hiveRoot = "Registry::HKEY_USERS\$tempHiveName"
            }
        }
    }

    if ($hiveRoot) {
        try {
            $usfPath = Join-Path $hiveRoot "Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders"
            $usf = Get-ItemProperty -Path $usfPath -ErrorAction SilentlyContinue
            if ($usf -and $usf.PSObject.Properties["Desktop"] -and $usf.Desktop) {
                $resolved = [string]$usf.Desktop
                $resolved = $resolved -replace '(?i)%USERPROFILE%', $ProfilePath
                $resolved = [Environment]::ExpandEnvironmentVariables($resolved)
                if (($resolved -notmatch '%') -and (Test-Path -LiteralPath $resolved)) {
                    $paths.Add($resolved)
                }
            }
        } catch {}
        finally {
            if ($mountedTemp -and $tempHiveName) {
                [gc]::Collect()
                [gc]::WaitForPendingFinalizers()
                Start-Sleep -Milliseconds 150
                $null = & reg.exe unload "HKU\$tempHiveName" 2>&1
            }
        }
    }
    return ($paths | Select-Object -Unique)
}

$desktopItems = New-Object System.Collections.Generic.List[string]
$usersRoot = Join-Path $env:SystemDrive "Users"
if (Test-Path -LiteralPath $usersRoot) {
    $profileSids = @{}
    Get-ChildItem -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList" -ErrorAction SilentlyContinue | ForEach-Object {
        $sid = $_.PSChildName
        $imgPath = (Get-ItemProperty -Path $_.PSPath -Name "ProfileImagePath" -ErrorAction SilentlyContinue).ProfileImagePath
        if ($imgPath) { $profileSids[$imgPath.TrimEnd('\').ToLowerInvariant()] = $sid }
    }

    $desktopDirs = New-Object System.Collections.Generic.List[string]
    Get-ChildItem -LiteralPath $usersRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { $config.ExcludedProfileFolders -notcontains $_.Name } |
        ForEach-Object {
            $sid = $profileSids[$_.FullName.TrimEnd('\').ToLowerInvariant()]
            foreach ($dp in (Get-ProfileShellDesktopPath -ProfileName $_.Name -ProfilePath $_.FullName -Sid $sid)) {
                $desktopDirs.Add($dp)
            }
        }
    $desktopDirs.Add((Join-Path $usersRoot "Public\Desktop"))

    foreach ($dDir in ($desktopDirs | Select-Object -Unique)) {
        if (Test-Path -LiteralPath $dDir) {
            Get-ChildItem -LiteralPath $dDir -Force -ErrorAction SilentlyContinue | ForEach-Object {
                $desktopItems.Add($_.FullName)
            }
        }
    }
}

$baseline = [pscustomobject]@{
    GeneratedAt  = (Get-Date).ToString("o")
    Computer     = $env:COMPUTERNAME
    SystemDrive  = $env:SystemDrive
    Win32        = $win32
    AppxNames    = $appxNames
    DesktopItems = @($desktopItems)
}

$outDir = Split-Path -Path $OutputPath -Parent
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -Path $outDir -ItemType Directory -Force | Out-Null
}

$baseline | ConvertTo-Json -Depth 5 | Set-Content -Path $OutputPath -Encoding UTF8
Write-Host "[ShutdownCleaner] Linea base guardada en: $OutputPath ($($win32.Count) apps Win32, $($appxNames.Count) paquetes Appx, $($desktopItems.Count) elementos de Escritorio)." -ForegroundColor Green
