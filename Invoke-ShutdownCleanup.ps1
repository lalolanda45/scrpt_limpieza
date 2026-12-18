<#
.SYNOPSIS
    Limpieza integral de la estacion de trabajo Windows durante el apagado.
.DESCRIPTION
    1. Detecta y desinstala silenciosamente software nuevo instalado despues de la linea base
       (HKLM 64/32, perfiles de usuario via NTUSER.DAT/HKEY_USERS y paquetes Appx).
    2. Limpia archivos temporales del sistema, de todos los perfiles y caches de navegadores.
    3. Vacia las carpetas de Descargas de todos los perfiles y Public\Downloads en la unidad del SO.
    Soporta -DryRun para simular sin modificar el sistema y genera logs rotativos.
#>
[CmdletBinding()]
param(
    [string]$BaseDir = "",
    [switch]$DryRun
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

$swTotal      = [System.Diagnostics.Stopwatch]::StartNew()
$configPath   = Join-Path $BaseDir "config.json"
$baselinePath = Join-Path $BaseDir "baseline.json"
$logDir       = Join-Path $BaseDir "logs"

if (-not (Test-Path $logDir)) {
    New-Item -Path $logDir -ItemType Directory -Force | Out-Null
}
$logFile = Join-Path $logDir ("cleanup-{0}.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet("INFO", "WARN", "ERROR", "DRYRUN")]
        [string]$Level = "INFO"
    )
    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message
    try {
        Add-Content -Path $logFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch {}
    if ($DryRun) {
        Write-Host $line
    }
}

function Invoke-LogRotation {
    param([int]$KeepCount = 20)
    Get-ChildItem -Path $logDir -Filter "cleanup-*.log" -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -Skip $KeepCount |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

function Get-Config {
    $defaults = [pscustomobject]@{
        UninstallTimeoutSeconds    = 45
        CleanPrefetch              = $false
        CleanAppxPackages          = $true
        CleanRecycleBin            = $true
        CleanChromeSessions        = $true
        CleanChromeProfiles        = $true
        CleanNewDesktopItems       = $true
        BlockFailedAppsOnNextLogon = $true
        ResetWallpaper             = $true
        DefaultWallpaperPath       = ""
        LogRetentionCount          = 20
        WhitelistPublishers        = @("Microsoft Corporation", "Microsoft")
        WhitelistNamePatterns      = @("^Microsoft Edge.*", "^Microsoft Visual C\+\+.*", "^Windows.*")
        ExcludedProfileFolders     = @("All Users", "Default", "Default User", "Public", "defaultuser0")
    }
    if (Test-Path $configPath) {
        try {
            return Get-Content -Path $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        } catch {
            Write-Log "Error leyendo config.json, usando valores por defecto: $($_.Exception.Message)" "WARN"
        }
    }
    return $defaults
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
                QuietUninstallString = if ($props.PSObject.Properties["QuietUninstallString"]) { [string]$props.QuietUninstallString } else { "" }
                UninstallString      = if ($props.PSObject.Properties["UninstallString"]) { [string]$props.UninstallString } else { "" }
                InstallLocation      = if ($props.PSObject.Properties["InstallLocation"]) { [string]$props.InstallLocation } else { "" }
            })
        } catch {}
    }
    return $items
}

function Get-CurrentWin32Software {
    param([string[]]$ExcludedFolders)

    $list = New-Object System.Collections.Generic.List[object]
    foreach ($e in (Read-UninstallKey -RegistryPath "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall" -Scope "HKLM64")) { $list.Add($e) }
    foreach ($e in (Read-UninstallKey -RegistryPath "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall" -Scope "HKLM32")) { $list.Add($e) }

    $usersRoot = Join-Path $env:SystemDrive "Users"
    if (Test-Path $usersRoot) {
        $loadedSids = @{}
        Get-ChildItem -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList" -ErrorAction SilentlyContinue | ForEach-Object {
            $sid = $_.PSChildName
            $imgPath = (Get-ItemProperty -Path $_.PSPath -Name "ProfileImagePath" -ErrorAction SilentlyContinue).ProfileImagePath
            if ($imgPath) { $loadedSids[$imgPath.TrimEnd('\').ToLowerInvariant()] = $sid }
        }

        $profiles = Get-ChildItem -Path $usersRoot -Directory -ErrorAction SilentlyContinue |
            Where-Object { $ExcludedFolders -notcontains $_.Name }

        foreach ($prof in $profiles) {
            $profPathKey = $prof.FullName.TrimEnd('\').ToLowerInvariant()
            $sid = $loadedSids[$profPathKey]

            if ($sid -and (Test-Path "Registry::HKEY_USERS\$sid")) {
                $uPath = "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Uninstall"
                foreach ($e in (Read-UninstallKey -RegistryPath $uPath -Scope "HKCU" -ProfileName $prof.Name)) { $list.Add($e) }
            } else {
                $ntUserDat = Join-Path $prof.FullName "NTUSER.DAT"
                if (Test-Path $ntUserDat) {
                    $tempHive = "HKU\SC_CLN_$($prof.Name -replace '[^a-zA-Z0-9]', '_')"
                    $null = & reg.exe load $tempHive $ntUserDat 2>&1
                    if ($LASTEXITCODE -eq 0) {
                        try {
                            $uPath = "Registry::HKEY_USERS\$($tempHive.Substring(4))\Software\Microsoft\Windows\CurrentVersion\Uninstall"
                            foreach ($e in (Read-UninstallKey -RegistryPath $uPath -Scope "HKCU" -ProfileName $prof.Name)) { $list.Add($e) }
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
    }
    return $list
}

function Test-IsWhitelisted {
    param($App, $Config)

    if ($Config.WhitelistPublishers -and $App.Publisher) {
        foreach ($pub in $Config.WhitelistPublishers) {
            if ($App.Publisher -eq $pub) { return $true }
        }
    }
    if ($Config.WhitelistNamePatterns -and $App.DisplayName) {
        foreach ($pattern in $Config.WhitelistNamePatterns) {
            if ($App.DisplayName -match $pattern) { return $true }
        }
    }
    return $false
}

function Build-SilentUninstallCommand {
    param($App)

    $raw = if (-not [string]::IsNullOrWhiteSpace($App.QuietUninstallString)) {
        $App.QuietUninstallString.Trim()
    } elseif (-not [string]::IsNullOrWhiteSpace($App.UninstallString)) {
        $App.UninstallString.Trim()
    } else {
        return $null
    }

    # Caso 1: Windows Installer (MSI)
    if ($raw -match '(?i)msiexec(\.exe)?') {
        if ($raw -match '(\{[0-9A-Fa-f\-]{36}\})') {
            return @{ FilePath = "msiexec.exe"; Arguments = "/x $($Matches[1]) /qn /norestart" }
        }
        $cleanArgs = ($raw -replace '(?i)^"?.*msiexec(\.exe)?"?\s*', '') -replace '(?i)/i\b', '/x'
        if ($cleanArgs -notmatch '(?i)/q') { $cleanArgs += " /qn /norestart" }
        return @{ FilePath = "msiexec.exe"; Arguments = $cleanArgs.Trim() }
    }

    # Separar ejecutable y argumentos
    $exe = ""
    $argStr = ""
    if ($raw.StartsWith('"')) {
        $endQuote = $raw.IndexOf('"', 1)
        if ($endQuote -gt 1) {
            $exe = $raw.Substring(1, $endQuote - 1)
            $argStr = $raw.Substring($endQuote + 1).Trim()
        }
    } else {
        $exeIdx = $raw.IndexOf('.exe', [System.StringComparison]::OrdinalIgnoreCase)
        if ($exeIdx -gt 0) {
            $exe = $raw.Substring(0, $exeIdx + 4)
            $argStr = $raw.Substring($exeIdx + 4).Trim()
        } else {
            return @{ FilePath = "cmd.exe"; Arguments = "/c $raw" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($App.QuietUninstallString)) {
        # Inferir flags silenciosos si proviene de UninstallString
        if ($exe -match '(?i)unins\d+\.exe$') {
            if ($argStr -notmatch '(?i)/VERYSILENT') { $argStr = "$argStr /VERYSILENT /SUPPRESSMSGBOXES /NORESTART".Trim() }
        } elseif ($exe -match '(?i)Update\.exe$' -and $argStr -match '(?i)--uninstall') {
            if ($argStr -notmatch '(?i)\s-s\b') { $argStr = "$argStr -s".Trim() }
        } elseif ($argStr -notmatch '(?i)(/S|/silent|/quiet|/qn|--silent|-s)\b') {
            $argStr = "$argStr /S".Trim()
        }
    }

    return @{ FilePath = $exe; Arguments = $argStr }
}

function Remove-AppRegistryKey {
    param($App)

    $regPath = switch ($App.Scope) {
        "HKLM64" { "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$($App.KeyName)" }
        "HKLM32" { "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\$($App.KeyName)" }
        default  { $null }
    }
    if ($regPath -and (Test-Path -LiteralPath $regPath)) {
        Remove-Item -LiteralPath $regPath -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Clave de Registro eliminada: $regPath"
    }
}

function Invoke-AppDataFallbackCleanup {
    param(
        $App,
        [string]$UninstallerExe,
        [switch]$Simulate
    )

    if ([string]::IsNullOrWhiteSpace($UninstallerExe)) { return $false }
    if ($UninstallerExe -notmatch '(?i)\\AppData\\(Roaming|Local)\\([^\\]+)\\') { return $false }

    $appFolder = $UninstallerExe.Substring(0, $Matches[0].Length).TrimEnd('\')
    # Seguridad: verificar que no sea la raiz de Roaming/Local ni carpetas de Microsoft/Windows
    $folderName = Split-Path -Leaf $appFolder
    if ($folderName -match '(?i)^(Microsoft|Windows|Google|Mozilla|Packages|Temp)$') { return $false }

    if ($Simulate) {
        Write-Log "Simulacion respaldo AppData: eliminar carpeta '$appFolder' y clave '$($App.KeyName)'" "DRYRUN"
        return $true
    }

    Write-Log "Aplicando respaldo AppData para '$($App.DisplayName)': eliminando '$appFolder'..." "WARN"
    # Detener procesos que corran desde esa carpeta
    Get-Process -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($appFolder, [System.StringComparison]::OrdinalIgnoreCase) } catch { $false }
    } | Stop-Process -Force -ErrorAction SilentlyContinue

    Clear-DirectoryFast -Path $appFolder
    Remove-Item -LiteralPath $appFolder -Recurse -Force -ErrorAction SilentlyContinue

    # Si es TLauncher, limpiar tambien .minecraft en el mismo Roaming
    if ($App.DisplayName -match '(?i)TLauncher') {
        $parentDir = Split-Path -Parent $appFolder
        $mcDir = Join-Path $parentDir ".minecraft"
        if (Test-Path -LiteralPath $mcDir) {
            Write-Log "Eliminando carpeta asociada de TLauncher: '$mcDir'"
            Clear-DirectoryFast -Path $mcDir
            Remove-Item -LiteralPath $mcDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Remove-AppRegistryKey -App $App
    return $true
}

function Block-FailedAppExecutionForUsers {
    param(
        $App,
        $Cmd,
        $UserProfiles,
        $ProfileSids,
        [switch]$Simulate
    )

    # Recopilar nombres de .exe de la carpeta de la aplicacion (sin bloquear binarios de Windows ni desinstaladores)
    $candidateDirs = New-Object System.Collections.Generic.List[string]
    if ($App.PSObject.Properties["InstallLocation"] -and -not [string]::IsNullOrWhiteSpace($App.InstallLocation)) {
        $il = $App.InstallLocation.Trim('"').TrimEnd('\')
        if (($il.Length -gt 10) -and ($il -notmatch '(?i)^[A-Z]:\\(Windows|Program Files( \(x86\))?|Users)$') -and (Test-Path -LiteralPath $il)) {
            $candidateDirs.Add($il)
        }
    }
    if ($Cmd -and $Cmd.FilePath -and (Test-Path -LiteralPath $Cmd.FilePath)) {
        $cmdDir = (Split-Path -Parent $Cmd.FilePath).TrimEnd('\')
        if (($cmdDir.Length -gt 10) -and ($cmdDir -notmatch '(?i)^[A-Z]:\\(Windows|Windows\\System32|Program Files( \(x86\))?|Users)$')) {
            $candidateDirs.Add($cmdDir)
        }
    }

    $safeExclusions = '^(msiexec|cmd|powershell|pwsh|rundll32|regsvr32|explorer|svchost|conhost|uninstall|uninst|unins\d+|setup)\.exe$'
    $exeNames = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($dir in ($candidateDirs | Select-Object -Unique)) {
        Get-ChildItem -LiteralPath $dir -Filter "*.exe" -File -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.Name -notmatch $safeExclusions) {
                $null = $exeNames.Add($_.Name)
            }
        }
    }

    if ($exeNames.Count -eq 0) {
        Write-Log "No se encontraron ejecutables bloqueables para '$($App.DisplayName)'." "WARN"
        return
    }

    $exeList = @($exeNames)
    if ($Simulate) {
        Write-Log "Simulacion DisallowRun para '$($App.DisplayName)': bloquear $($exeList -join ', ')" "DRYRUN"
        return
    }

    foreach ($prof in $UserProfiles) {
        # No bloquear en cuentas administrativas para que el docente pueda administrar/desinstalar
        if ($prof.Name -match '(?i)^(admin|administrador|administrator)$') { continue }

        $sid = $ProfileSids[$prof.FullName.TrimEnd('\').ToLowerInvariant()]
        $hiveRoot = $null
        $mountedTemp = $false
        $tempHiveName = $null

        if ($sid -and (Test-Path "Registry::HKEY_USERS\$sid")) {
            $hiveRoot = "Registry::HKEY_USERS\$sid"
        } else {
            $ntUserDat = Join-Path $prof.FullName "NTUSER.DAT"
            if (Test-Path -LiteralPath $ntUserDat) {
                $tempHiveName = "SC_BLK_$($prof.Name -replace '[^a-zA-Z0-9]', '_')"
                $null = & reg.exe load "HKU\$tempHiveName" $ntUserDat 2>&1
                if ($LASTEXITCODE -eq 0) {
                    $mountedTemp = $true
                    $hiveRoot = "Registry::HKEY_USERS\$tempHiveName"
                }
            }
        }

        if (-not $hiveRoot) { continue }

        try {
            $expPolKey = Join-Path $hiveRoot "Software\Microsoft\Windows\CurrentVersion\Policies\Explorer"
            if (-not (Test-Path $expPolKey)) { New-Item -Path $expPolKey -Force | Out-Null }
            Set-ItemProperty -Path $expPolKey -Name "DisallowRun" -Value 1 -Type DWord -Force

            $disKey = Join-Path $expPolKey "DisallowRun"
            if (-not (Test-Path $disKey)) { New-Item -Path $disKey -Force | Out-Null }

            $existingValues = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
            $maxIdx = 0
            $props = Get-ItemProperty -Path $disKey -ErrorAction SilentlyContinue
            if ($props) {
                foreach ($p in $props.PSObject.Properties) {
                    if ($p.Name -match '^\d+$') {
                        $idx = [int]$p.Name
                        if ($idx -gt $maxIdx) { $maxIdx = $idx }
                        $null = $existingValues.Add([string]$p.Value)
                    }
                }
            }

            foreach ($exe in $exeList) {
                if (-not $existingValues.Contains($exe)) {
                    $maxIdx++
                    Set-ItemProperty -Path $disKey -Name "$maxIdx" -Value $exe -Type String -Force
                }
            }
            Write-Log "Bloqueo DisallowRun aplicado a '$($prof.Name)' para '$($App.DisplayName)': $($exeList -join ', ')"
        } catch {
            Write-Log "Error aplicando DisallowRun en '$($prof.Name)': $($_.Exception.Message)" "WARN"
        } finally {
            if ($mountedTemp -and $tempHiveName) {
                [gc]::Collect()
                [gc]::WaitForPendingFinalizers()
                Start-Sleep -Milliseconds 150
                $null = & reg.exe unload "HKU\$tempHiveName" 2>&1
            }
        }
    }

    # Registrar en blocked-apps.txt para visibilidad del administrador
    $blockedFile = Join-Path $BaseDir "blocked-apps.txt"
    $entry = "{0} | {1} | {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $App.DisplayName, ($exeList -join ", ")
    Add-Content -Path $blockedFile -Value $entry -Encoding UTF8 -ErrorAction SilentlyContinue
}

function Invoke-AlternateSilentFallback {
    param(
        $App,
        $Cmd,
        [int]$TimeoutSeconds = 30
    )

    # Intento 1: probar flags alternativos (/quiet /norestart) si /S fallo por timeout
    if ($Cmd.FilePath -and ($Cmd.FilePath -notmatch '(?i)msiexec') -and ($Cmd.Arguments -match '(?i)/S\b')) {
        $altArgs = ($Cmd.Arguments -replace '(?i)/S\b', '/quiet /norestart').Trim()
        Write-Log "Reintento silencioso alternativo para '$($App.DisplayName)': $($Cmd.FilePath) $altArgs" "WARN"
        $code2 = Invoke-ProcessWithTimeout -FilePath $Cmd.FilePath -Arguments $altArgs -TimeoutSeconds $TimeoutSeconds
        Write-Log "Resultado reintento '$($App.DisplayName)': ExitCode=$code2"
        if ($code2 -eq 0) { return $true }
    }

    # Intento 2: probar winget uninstall si esta disponible en el equipo
    if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
        Write-Log "Intentando desinstalacion via winget para '$($App.DisplayName)'..." "WARN"
        $wCode = Invoke-ProcessWithTimeout -FilePath "winget.exe" -Arguments "uninstall --name `"$($App.DisplayName)`" --silent --accept-source-agreements --disable-interactivity" -TimeoutSeconds $TimeoutSeconds
        Write-Log "Resultado winget '$($App.DisplayName)': ExitCode=$wCode"
        if ($wCode -eq 0) { return $true }
    }

    Write-Log "No se pudo desinstalar automaticamente '$($App.DisplayName)' (posible autodefensa de antivirus o instalador interactivo)." "WARN"
    return $false
}

function Invoke-ProcessWithTimeout {
    param(
        [string]$FilePath,
        [string]$Arguments,
        [int]$TimeoutSeconds = 45
    )

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden

    $proc = [System.Diagnostics.Process]::Start($psi)
    if (-not $proc) { return -1 }

    $exited = $proc.WaitForExit($TimeoutSeconds * 1000)
    if (-not $exited) {
        Write-Log "Timeout ($TimeoutSeconds s) alcanzado para PID $($proc.Id) ($FilePath). Terminando arbol de procesos..." "WARN"
        $null = & taskkill.exe /PID $proc.Id /T /F 2>&1
        return -2
    }
    return $proc.ExitCode
}

function Clear-DirectoryFast {
    param(
        [string]$Path,
        [switch]$Simulate
    )

    if (-not (Test-Path -LiteralPath $Path)) { return }

    if ($Simulate) {
        $count = (Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | Measure-Object).Count
        Write-Log "Simulacion: vaciar '$Path' ($count elementos de primer nivel)." "DRYRUN"
        return
    }

    try {
        $di = [System.IO.DirectoryInfo]::new($Path)
        foreach ($file in $di.EnumerateFiles()) {
            try {
                $file.Attributes = [System.IO.FileAttributes]::Normal
                $file.Delete()
            } catch {}
        }
        foreach ($sub in $di.EnumerateDirectories()) {
            try {
                $sub.Delete($true)
            } catch {
                # Fallback rapido con cmd /c rmdir para rutas largas o atributos rebeldes
                $null = & cmd.exe /c "rmdir /s /q `"$($sub.FullName)`"" 2>&1
            }
        }
    } catch {
        Write-Log "No se pudo recorrer '$Path': $($_.Exception.Message)" "WARN"
    }
}

function Get-ProfileRedirectedFolders {
    param(
        [string]$ProfileName,
        [string]$ProfilePath,
        [string]$Sid
    )

    $result = @{
        Desktop   = @()
        Downloads = @()
    }

    $defDesktop   = Join-Path $ProfilePath "Desktop"
    $defDownloads = Join-Path $ProfilePath "Downloads"
    if (Test-Path -LiteralPath $defDesktop)   { $result.Desktop   += $defDesktop }
    if (Test-Path -LiteralPath $defDownloads) { $result.Downloads += $defDownloads }

    $hiveRoot = $null
    $mountedTemp = $false
    $tempHiveName = $null

    if ($Sid -and (Test-Path "Registry::HKEY_USERS\$Sid")) {
        $hiveRoot = "Registry::HKEY_USERS\$Sid"
    } else {
        $ntUserDat = Join-Path $ProfilePath "NTUSER.DAT"
        if (Test-Path -LiteralPath $ntUserDat) {
            $tempHiveName = "SC_SF_$($ProfileName -replace '[^a-zA-Z0-9]', '_')"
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
            if ($usf) {
                foreach ($pair in @(
                    @{ Key = "Desktop"; Target = "Desktop" },
                    @{ Key = "{374DE290-123F-4565-9164-39C4925E467B}"; Target = "Downloads" }
                )) {
                    if ($usf.PSObject.Properties[$pair.Key] -and $usf.($pair.Key)) {
                        $resolved = [string]$usf.($pair.Key)
                        $resolved = $resolved -replace '(?i)%USERPROFILE%', $ProfilePath
                        $resolved = [Environment]::ExpandEnvironmentVariables($resolved)
                        $trimmed = $resolved.TrimEnd('\')
                        # Seguridad: nunca aceptar raiz de unidad (ej. C:\ o D:\) ni carpeta Windows
                        if (($resolved -notmatch '%') -and ($trimmed.Length -gt 3) -and ($trimmed -notlike "$env:SystemRoot*") -and (Test-Path -LiteralPath $resolved)) {
                            $result[$pair.Target] += $resolved
                        }
                    }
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

    $result.Desktop   = @($result.Desktop   | Select-Object -Unique)
    $result.Downloads = @($result.Downloads | Select-Object -Unique)
    return $result
}

function Resolve-DefaultWallpaper {
    param([string]$ConfiguredPath)

    if (-not [string]::IsNullOrWhiteSpace($ConfiguredPath) -and (Test-Path -LiteralPath $ConfiguredPath)) {
        return $ConfiguredPath
    }

    $candidates = @(
        (Join-Path $env:SystemRoot "Web\Wallpaper\Windows\img0.jpg"),
        (Join-Path $env:SystemRoot "Web\Wallpaper\Windows\img19.jpg")
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }

    $winWallDir = Join-Path $env:SystemRoot "Web\Wallpaper\Windows"
    if (Test-Path -LiteralPath $winWallDir) {
        $first = Get-ChildItem -LiteralPath $winWallDir -Filter "*.jpg" -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($first) { return $first.FullName }
    }
    return $null
}

function Reset-DesktopWallpaperForProfile {
    param(
        [string]$ProfileName,
        [string]$ProfilePath,
        [string]$Sid,
        [string]$WallpaperPath,
        [switch]$Simulate
    )

    if ($Simulate) {
        Write-Log "Simulacion fondo de escritorio: restablecer '$ProfileName' -> '$WallpaperPath'" "DRYRUN"
        return
    }

    $hiveRoot = $null
    $mountedTemp = $false
    $tempHiveName = $null

    if ($Sid -and (Test-Path "Registry::HKEY_USERS\$Sid")) {
        $hiveRoot = "Registry::HKEY_USERS\$Sid"
    } else {
        $ntUserDat = Join-Path $ProfilePath "NTUSER.DAT"
        if (Test-Path -LiteralPath $ntUserDat) {
            $tempHiveName = "SC_WP_$($ProfileName -replace '[^a-zA-Z0-9]', '_')"
            $null = & reg.exe load "HKU\$tempHiveName" $ntUserDat 2>&1
            if ($LASTEXITCODE -eq 0) {
                $mountedTemp = $true
                $hiveRoot = "Registry::HKEY_USERS\$tempHiveName"
            } else {
                Write-Log "No se pudo montar NTUSER.DAT para restablecer fondo de '$ProfileName'." "WARN"
                return
            }
        } else {
            return
        }
    }

    try {
        # 1. Restablecer claves de fondo de escritorio en Control Panel\Desktop
        $desktopKey = Join-Path $hiveRoot "Control Panel\Desktop"
        if (-not (Test-Path $desktopKey)) { New-Item -Path $desktopKey -Force | Out-Null }
        Set-ItemProperty -Path $desktopKey -Name "WallPaper"      -Value $WallpaperPath -Type String -Force
        Set-ItemProperty -Path $desktopKey -Name "WallpaperStyle" -Value "10"           -Type String -Force
        Set-ItemProperty -Path $desktopKey -Name "TileWallpaper"  -Value "0"            -Type String -Force
        Remove-ItemProperty -Path $desktopKey -Name "TranscodedImageCache" -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path $desktopKey -Name "TranscodedImageCount" -ErrorAction SilentlyContinue

        # 2. Restablecer tipo de fondo a Imagen (BackgroundType = 0) en Explorer\Wallpapers
        $wpExplorerKey = Join-Path $hiveRoot "Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers"
        if (-not (Test-Path $wpExplorerKey)) { New-Item -Path $wpExplorerKey -Force | Out-Null }
        Set-ItemProperty -Path $wpExplorerKey -Name "BackgroundType" -Value 0 -Type DWord -Force

        # 3. Limpiar cache visual de temas para forzar recarga en el proximo inicio de sesion
        $themesDir = Join-Path $ProfilePath "AppData\Roaming\Microsoft\Windows\Themes"
        $transcoded = Join-Path $themesDir "TranscodedWallpaper"
        if (Test-Path -LiteralPath $transcoded) {
            Remove-Item -LiteralPath $transcoded -Force -ErrorAction SilentlyContinue
        }
        $cachedFilesDir = Join-Path $themesDir "CachedFiles"
        if (Test-Path -LiteralPath $cachedFilesDir) {
            Clear-DirectoryFast -Path $cachedFilesDir
        }

        Write-Log "Fondo de escritorio restablecido para '$ProfileName' -> '$WallpaperPath'"
    } catch {
        Write-Log "Error restableciendo fondo de '$ProfileName': $($_.Exception.Message)" "WARN"
    } finally {
        if ($mountedTemp -and $tempHiveName) {
            [gc]::Collect()
            [gc]::WaitForPendingFinalizers()
            Start-Sleep -Milliseconds 150
            $null = & reg.exe unload "HKU\$tempHiveName" 2>&1
        }
    }
}

# ==============================================================================
# INICIO DE EJECUCION
# ==============================================================================
$config = Get-Config
Write-Log "=== Inicio de ShutdownCleaner (DryRun=$DryRun, SystemDrive=$env:SystemDrive) ==="

# Verificar banderas de pausa (solo esta sesion o pausa permanente)
$pausePerm = Join-Path $BaseDir "pause.permanent"
$pauseOnce = Join-Path $BaseDir "pause.once"
$dirtyFlag = Join-Path $BaseDir "session.dirty"

if (Test-Path -LiteralPath $pausePerm) {
    Write-Log "Limpieza omitida: pausa permanente activa (pause.permanent)." "WARN"
    if (-not $DryRun -and (Test-Path -LiteralPath $dirtyFlag)) {
        Remove-Item -LiteralPath $dirtyFlag -Force -ErrorAction SilentlyContinue
    }
    exit 0
}
if (Test-Path -LiteralPath $pauseOnce) {
    Write-Log "Limpieza omitida por esta sesion (pause.once). Se reactivara automaticamente en el proximo apagado." "WARN"
    if (-not $DryRun) {
        Remove-Item -LiteralPath $pauseOnce -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $dirtyFlag) {
            Remove-Item -LiteralPath $dirtyFlag -Force -ErrorAction SilentlyContinue
        }
    }
    exit 0
}

$usersRoot = Join-Path $env:SystemDrive "Users"
$userProfiles = @()
if (Test-Path $usersRoot) {
    $userProfiles = @(Get-ChildItem -Path $usersRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { $config.ExcludedProfileFolders -notcontains $_.Name })
}
$profileSids = @{}
Get-ChildItem -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList" -ErrorAction SilentlyContinue | ForEach-Object {
    $sid = $_.PSChildName
    $imgPath = (Get-ItemProperty -Path $_.PSPath -Name "ProfileImagePath" -ErrorAction SilentlyContinue).ProfileImagePath
    if ($imgPath) { $profileSids[$imgPath.TrimEnd('\').ToLowerInvariant()] = $sid }
}
$allDesktopDirs = New-Object System.Collections.Generic.List[string]

# 1. DESINSTALACION DE SOFTWARE NUEVO
if (Test-Path $baselinePath) {
    try {
        $baseline = Get-Content -Path $baselinePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $baseKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $baseNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        foreach ($b in $baseline.Win32) {
            $null = $baseKeys.Add("$($b.Scope)|$($b.Profile)|$($b.KeyName)")
            $null = $baseNames.Add("$($b.Scope)|$($b.Profile)|$($b.DisplayName)")
        }

        $currentWin32 = Get-CurrentWin32Software -ExcludedFolders $config.ExcludedProfileFolders
        $newApps = foreach ($app in $currentWin32) {
            $kId = "$($app.Scope)|$($app.Profile)|$($app.KeyName)"
            $nId = "$($app.Scope)|$($app.Profile)|$($app.DisplayName)"
            if (-not $baseKeys.Contains($kId) -and -not $baseNames.Contains($nId)) {
                if (Test-IsWhitelisted -App $app -Config $config) {
                    Write-Log "Omitido por whitelist: $($app.DisplayName) [$($app.Publisher)]"
                } else {
                    $app
                }
            }
        }

        foreach ($app in $newApps) {
            $cmd = Build-SilentUninstallCommand -App $app
            if (-not $cmd) {
                Write-Log "Sin cadena de desinstalacion para: $($app.DisplayName)" "WARN"
                continue
            }
            if ($DryRun) {
                Write-Log "Simulacion desinstalacion: '$($app.DisplayName)' -> $($cmd.FilePath) $($cmd.Arguments)" "DRYRUN"
            } else {
                Write-Log "Desinstalando '$($app.DisplayName)' ($($app.Scope)/$($app.Profile)): $($cmd.FilePath) $($cmd.Arguments)"
                $code = Invoke-ProcessWithTimeout -FilePath $cmd.FilePath -Arguments $cmd.Arguments -TimeoutSeconds $config.UninstallTimeoutSeconds
                Write-Log "Resultado '$($app.DisplayName)': ExitCode=$code"
                if ($code -ne 0) {
                    $handledAppData = Invoke-AppDataFallbackCleanup -App $app -UninstallerExe $cmd.FilePath -Simulate:$DryRun
                    if (-not $handledAppData) {
                        $altOk = Invoke-AlternateSilentFallback -App $app -Cmd $cmd -TimeoutSeconds ([Math]::Min(30, $config.UninstallTimeoutSeconds))
                        $blockEnabled = if ($config.PSObject.Properties["BlockFailedAppsOnNextLogon"]) { [bool]$config.BlockFailedAppsOnNextLogon } else { $true }
                        if ((-not $altOk) -and $blockEnabled) {
                            Block-FailedAppExecutionForUsers -App $app -Cmd $cmd -UserProfiles $userProfiles -ProfileSids $profileSids -Simulate:$DryRun
                        }
                    }
                }
            }
        }

        # Paquetes Appx nuevos (con proteccion contra baseline vacio y paquetes criticos del sistema)
        $baseAppxCount = if ($baseline.PSObject.Properties["AppxNames"] -and $baseline.AppxNames) { @($baseline.AppxNames).Count } else { 0 }
        if ($config.CleanAppxPackages -and $baseAppxCount -gt 0) {
            $baseAppx = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($n in $baseline.AppxNames) { $null = $baseAppx.Add([string]$n) }

            $protectedAppxPattern = '^(Microsoft\.Windows\.|Microsoft\.LockApp|Microsoft\.AAD\.|Microsoft\.AccountsControl|Microsoft\.CredDialogHost|Microsoft\.ECApp|Windows\.|windows\.)'
            $currentAppx = Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue |
                Where-Object {
                    $isFw = if ($_.PSObject.Properties["IsFramework"]) { [bool]$_.IsFramework } else { $false }
                    $nonRem = if ($_.PSObject.Properties["NonRemovable"]) { [bool]$_.NonRemovable } else { $false }
                    (-not $isFw) -and (-not $nonRem) -and ($_.Name -notmatch $protectedAppxPattern)
                }

            foreach ($pkg in $currentAppx) {
                if (-not $baseAppx.Contains($pkg.Name)) {
                    if ($DryRun) {
                        Write-Log "Simulacion Appx: remover '$($pkg.PackageFullName)'" "DRYRUN"
                    } else {
                        Write-Log "Removiendo paquete Appx nuevo: $($pkg.PackageFullName)"
                        Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction SilentlyContinue
                    }
                }
            }
        } elseif ($config.CleanAppxPackages -and $baseAppxCount -eq 0) {
            Write-Log "Se omite limpieza Appx porque baseline.json tiene 0 paquetes Appx (proteccion de sistema)." "WARN"
        }
    } catch {
        Write-Log "Error en fase de desinstalacion: $($_.Exception.Message)" "ERROR"
    }
} else {
    Write-Log "No existe baseline.json en '$baselinePath'. Se omite la desinstalacion de software." "WARN"
}

# 2. LIMPIEZA DE TEMPORALES Y CACHES DE NAVEGADORES
Write-Log "Iniciando limpieza de archivos temporales y caches..."
Clear-DirectoryFast -Path (Join-Path $env:SystemRoot "Temp") -Simulate:$DryRun
if ($env:TEMP) { Clear-DirectoryFast -Path $env:TEMP -Simulate:$DryRun }
if ($config.CleanPrefetch) {
    Clear-DirectoryFast -Path (Join-Path $env:SystemRoot "Prefetch") -Simulate:$DryRun
}

foreach ($prof in $userProfiles) {
    $p = $prof.FullName

    # Temp del usuario
    Clear-DirectoryFast -Path (Join-Path $p "AppData\Local\Temp") -Simulate:$DryRun

    # Caches de navegadores Chromium (Chrome, Edge, Brave) - solo cache, sin tocar marcadores/claves
    $chromiumBases = @(
        (Join-Path $p "AppData\Local\Google\Chrome\User Data"),
        (Join-Path $p "AppData\Local\Microsoft\Edge\User Data"),
        (Join-Path $p "AppData\Local\BraveSoftware\Brave-Browser\User Data")
    )
    foreach ($cBase in $chromiumBases) {
        if (-not (Test-Path $cBase)) { continue }
        $subProfiles = Get-ChildItem -Path $cBase -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -eq "Default" -or $_.Name -like "Profile *" }
        foreach ($sp in $subProfiles) {
            foreach ($cacheRel in @("Cache\Cache_Data", "Cache", "Code Cache", "GPUCache", "Service Worker\CacheStorage")) {
                Clear-DirectoryFast -Path (Join-Path $sp.FullName $cacheRel) -Simulate:$DryRun
            }
        }
    }

    # Cerrar sesiones abiertas de Google Chrome (cookies, sesiones, pestanas y tokens de inicio)
    $cleanChrome = if ($config.PSObject.Properties["CleanChromeSessions"]) { [bool]$config.CleanChromeSessions } else { $true }
    if ($cleanChrome) {
        $chromeUserData = Join-Path $p "AppData\Local\Google\Chrome\User Data"
        if (Test-Path -LiteralPath $chromeUserData) {
            if (-not $DryRun) {
                Get-Process -Name "chrome" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            }
            $chromeProfiles = Get-ChildItem -LiteralPath $chromeUserData -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq "Default" -or $_.Name -like "Profile *" }
            foreach ($cp in $chromeProfiles) {
                foreach ($relDir in @("Sessions", "Session Storage", "Local Storage")) {
                    Clear-DirectoryFast -Path (Join-Path $cp.FullName $relDir) -Simulate:$DryRun
                }
                foreach ($relFile in @(
                    "Network\Cookies", "Network\Cookies-journal",
                    "Cookies", "Cookies-journal",
                    "Login Data", "Login Data-journal",
                    "Login Data For Account", "Login Data For Account-journal",
                    "Web Data", "Web Data-journal",
                    "Current Session", "Current Tabs", "Last Session", "Last Tabs"
                )) {
                    $targetFile = Join-Path $cp.FullName $relFile
                    if (Test-Path -LiteralPath $targetFile) {
                        if ($DryRun) {
                            Write-Log "Simulacion sesion Chrome: eliminar '$targetFile'" "DRYRUN"
                        } else {
                            Remove-Item -LiteralPath $targetFile -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
            }
            # Eliminar perfiles adicionales de Chrome (Profile *, Guest Profile) y limpiar Local State
            $cleanChromeProfiles = if ($config.PSObject.Properties["CleanChromeProfiles"]) { [bool]$config.CleanChromeProfiles } else { $true }
            if ($cleanChromeProfiles) {
                $extraProfiles = @(Get-ChildItem -LiteralPath $chromeUserData -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -like "Profile *" -or $_.Name -eq "Guest Profile" })
                foreach ($ep in $extraProfiles) {
                    if ($DryRun) {
                        Write-Log "Simulacion perfil Chrome: eliminar '$($ep.FullName)'" "DRYRUN"
                    } else {
                        Write-Log "Eliminando perfil adicional de Chrome: $($ep.FullName)"
                        try {
                            Remove-Item -LiteralPath $ep.FullName -Recurse -Force -ErrorAction Stop
                        } catch {
                            $null = & cmd.exe /c "rmdir /s /q `"$($ep.FullName)`"" 2>&1
                        }
                    }
                }

                # Limpiar referencias a perfiles eliminados en 'Local State' para evitar perfiles fantasma
                $localStatePath = Join-Path $chromeUserData "Local State"
                if ((Test-Path -LiteralPath $localStatePath) -and ($extraProfiles.Count -gt 0)) {
                    if ($DryRun) {
                        Write-Log "Simulacion Chrome Local State: limpiar $($extraProfiles.Count) perfiles de '$localStatePath'" "DRYRUN"
                    } else {
                        try {
                            $lsJson = Get-Content -LiteralPath $localStatePath -Raw -Encoding UTF8 | ConvertFrom-Json
                            if ($lsJson.PSObject.Properties["profile"]) {
                                $profObj = $lsJson.profile
                                if ($profObj.PSObject.Properties["info_cache"] -and $profObj.info_cache) {
                                    foreach ($ep in $extraProfiles) {
                                        if ($profObj.info_cache.PSObject.Properties[$ep.Name]) {
                                            $profObj.info_cache.PSObject.Properties.Remove($ep.Name)
                                        }
                                    }
                                }
                                if ($profObj.PSObject.Properties["last_active_profiles"]) {
                                    $profObj.last_active_profiles = @("Default")
                                }
                                if ($profObj.PSObject.Properties["last_used"]) {
                                    $profObj.last_used = "Default"
                                }
                                $lsJson | ConvertTo-Json -Depth 20 -Compress | Set-Content -LiteralPath $localStatePath -Encoding UTF8 -Force
                                Write-Log "Chrome Local State actualizado (solo perfil Default)."
                            }
                        } catch {
                            Write-Log "No se pudo actualizar Chrome Local State: $($_.Exception.Message)" "WARN"
                        }
                    }
                }
            }
        }
    }

    # Cache de Firefox
    $ffProfilesRoot = Join-Path $p "AppData\Local\Mozilla\Firefox\Profiles"
    if (Test-Path $ffProfilesRoot) {
        Get-ChildItem -Path $ffProfilesRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            Clear-DirectoryFast -Path (Join-Path $_.FullName "cache2") -Simulate:$DryRun
            Clear-DirectoryFast -Path (Join-Path $_.FullName "startupCache") -Simulate:$DryRun
        }
    }

    # 3. LIMPIEZA DE DESCARGAS DEL PERFIL (incluye rutas redirigidas en User Shell Folders, ej. D:\...)
    $sid = $profileSids[$p.TrimEnd('\').ToLowerInvariant()]
    $shellFolders = Get-ProfileRedirectedFolders -ProfileName $prof.Name -ProfilePath $p -Sid $sid
    foreach ($dlDir in $shellFolders.Downloads) {
        Clear-DirectoryFast -Path $dlDir -Simulate:$DryRun
    }
    foreach ($dtDir in $shellFolders.Desktop) {
        $allDesktopDirs.Add($dtDir)
    }
}

# Descargas publicas en la unidad del sistema operativo
Clear-DirectoryFast -Path (Join-Path $env:SystemDrive "Users\Public\Downloads") -Simulate:$DryRun

# 3.5. VACIAR PAPELERA DE RECICLAJE DE TODOS LOS USUARIOS EN TODAS LAS UNIDADES FIJAS (C:, D:, etc.)
$cleanRecycle = if ($config.PSObject.Properties["CleanRecycleBin"]) { [bool]$config.CleanRecycleBin } else { $true }
if ($cleanRecycle) {
    $fixedDrives = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq [System.IO.DriveType]::Fixed -and $_.IsReady }
    foreach ($drv in $fixedDrives) {
        $recycleRoot = Join-Path $drv.RootDirectory.FullName '$Recycle.Bin'
        if (Test-Path -LiteralPath $recycleRoot) {
            Write-Log "Vaciando Papelera de reciclaje en '$recycleRoot'..."
            Get-ChildItem -LiteralPath $recycleRoot -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
                Clear-DirectoryFast -Path $_.FullName -Simulate:$DryRun
            }
        }
    }
    if (-not $DryRun -and (Get-Command Clear-RecycleBin -ErrorAction SilentlyContinue)) {
        try {
            Clear-RecycleBin -Force -ErrorAction SilentlyContinue
        } catch {}
    }
}

# 3.6. ELIMINAR ARCHIVOS Y CARPETAS NUEVOS DEL ESCRITORIO (respecto a baseline.json)
$cleanDesktop = if ($config.PSObject.Properties["CleanNewDesktopItems"]) { [bool]$config.CleanNewDesktopItems } else { $true }
if ($cleanDesktop -and (Test-Path -LiteralPath $baselinePath)) {
    try {
        $baseObj = Get-Content -LiteralPath $baselinePath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($baseObj.PSObject.Properties["DesktopItems"]) {
            $baseDesktopSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($item in $baseObj.DesktopItems) { $null = $baseDesktopSet.Add([string]$item) }

            $desktopDirs = New-Object System.Collections.Generic.List[string]
            foreach ($d in $allDesktopDirs) { $desktopDirs.Add($d) }
            $desktopDirs.Add((Join-Path $env:SystemDrive "Users\Public\Desktop"))

            foreach ($dDir in ($desktopDirs | Select-Object -Unique)) {
                if (-not (Test-Path -LiteralPath $dDir)) { continue }
                Get-ChildItem -LiteralPath $dDir -Force -ErrorAction SilentlyContinue | ForEach-Object {
                    if ($_.Name -ieq "desktop.ini") { return }
                    if (-not $baseDesktopSet.Contains($_.FullName)) {
                        if ($DryRun) {
                            Write-Log "Simulacion Escritorio: eliminar nuevo elemento '$($_.FullName)'" "DRYRUN"
                        } else {
                            Write-Log "Eliminando elemento nuevo del Escritorio: $($_.FullName)"
                            try {
                                if ($_.PSIsContainer) {
                                    Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop
                                } else {
                                    [System.IO.File]::SetAttributes($_.FullName, [System.IO.FileAttributes]::Normal)
                                    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
                                }
                            } catch {
                                $null = & cmd.exe /c "rmdir /s /q `"$($_.FullName)`"" 2>&1
                            }
                        }
                    }
                }
            }
        } else {
            Write-Log "baseline.json no contiene DesktopItems. Ejecute New-Baseline.ps1 para activar limpieza de Escritorio." "WARN"
        }
    } catch {
        Write-Log "Error en limpieza de Escritorio: $($_.Exception.Message)" "WARN"
    }
}

# 4. RESTABLECER FONDO DE ESCRITORIO PREDETERMINADO DE WINDOWS
$resetWpEnabled = if ($config.PSObject.Properties["ResetWallpaper"]) { [bool]$config.ResetWallpaper } else { $true }
if ($resetWpEnabled) {
    $configuredWp = if ($config.PSObject.Properties["DefaultWallpaperPath"]) { [string]$config.DefaultWallpaperPath } else { "" }
    $defaultWp = Resolve-DefaultWallpaper -ConfiguredPath $configuredWp
    if ($defaultWp) {
        Write-Log "Iniciando restablecimiento de fondo de escritorio ($defaultWp)..."
        $profileSids = @{}
        Get-ChildItem -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList" -ErrorAction SilentlyContinue | ForEach-Object {
            $sid = $_.PSChildName
            $imgPath = (Get-ItemProperty -Path $_.PSPath -Name "ProfileImagePath" -ErrorAction SilentlyContinue).ProfileImagePath
            if ($imgPath) { $profileSids[$imgPath.TrimEnd('\').ToLowerInvariant()] = $sid }
        }
        foreach ($prof in $userProfiles) {
            $sid = $profileSids[$prof.FullName.TrimEnd('\').ToLowerInvariant()]
            Reset-DesktopWallpaperForProfile -ProfileName $prof.Name -ProfilePath $prof.FullName -Sid $sid -WallpaperPath $defaultWp -Simulate:$DryRun
        }
    } else {
        Write-Log "No se encontro imagen de fondo predeterminada de Windows en '$env:SystemRoot\Web\Wallpaper\Windows'." "WARN"
    }
}

# 4.5. ACTUALIZAR CACHE DE PANTALLA DE BLOQUEO EN SystemData (ejecutando como SYSTEM, compatible con Win10 Pro 1703)
try {
    $persKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization"
    $lockImg = (Get-ItemProperty -Path $persKey -Name "LockScreenImage" -ErrorAction SilentlyContinue).LockScreenImage
    if ($lockImg -and (Test-Path -LiteralPath $lockImg)) {
        $sysDataRoot = Join-Path $env:ProgramData "Microsoft\Windows\SystemData"
        if (Test-Path -LiteralPath $sysDataRoot) {
            $lockFiles = @(Get-ChildItem -LiteralPath $sysDataRoot -Recurse -File -Filter "LockScreen*.jpg" -ErrorAction SilentlyContinue)
            foreach ($lf in $lockFiles) {
                if ($DryRun) {
                    Write-Log "Simulacion SystemData LockScreen: reemplazar '$($lf.FullName)' con '$lockImg'" "DRYRUN"
                } else {
                    try {
                        [System.IO.File]::SetAttributes($lf.FullName, [System.IO.FileAttributes]::Normal)
                        Copy-Item -LiteralPath $lockImg -Destination $lf.FullName -Force -ErrorAction Stop
                        Write-Log "Cache de pantalla de bloqueo actualizada: $($lf.FullName)"
                    } catch {
                        Write-Log "No se pudo actualizar '$($lf.FullName)': $($_.Exception.Message)" "WARN"
                    }
                }
            }
        }
    }
} catch {
    Write-Log "Error actualizando cache SystemData de pantalla de bloqueo: $($_.Exception.Message)" "WARN"
}

# 4.6. APLICAR IMAGEN DE PERFIL INSTITUCIONAL A TODOS LOS USUARIOS (ejecutando como SYSTEM)
try {
    $avatarPath = if ($config.PSObject.Properties["DefaultAvatarPath"]) { [string]$config.DefaultAvatarPath } else { "" }
    if (-not [string]::IsNullOrWhiteSpace($avatarPath) -and (Test-Path -LiteralPath $avatarPath)) {
        $acctUsersRoot = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AccountPicture\Users"
        if (-not (Test-Path $acctUsersRoot)) { New-Item -Path $acctUsersRoot -Force | Out-Null }
        $sizes = @("Image32", "Image40", "Image48", "Image96", "Image192", "Image200", "Image240", "Image448", "Image1080")

        Get-ChildItem -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList" -ErrorAction SilentlyContinue |
            Where-Object { $_.PSChildName -match '^S-1-5-21-|^S-1-12-1-' } |
            ForEach-Object {
                $sid = $_.PSChildName
                if ($DryRun) {
                    Write-Log "Simulacion imagen de perfil: asignar '$avatarPath' a SID $sid" "DRYRUN"
                } else {
                    try {
                        $sidKey = Join-Path $acctUsersRoot $sid
                        if (-not (Test-Path $sidKey)) { New-Item -Path $sidKey -Force | Out-Null }
                        foreach ($sz in $sizes) {
                            Set-ItemProperty -Path $sidKey -Name $sz -Value $avatarPath -Type String -Force
                        }
                    } catch {
                        Write-Log "No se pudo asignar avatar a SID ${sid}: $($_.Exception.Message)" "WARN"
                    }
                }
            }
    }
} catch {
    Write-Log "Error aplicando imagen de perfil institucional: $($_.Exception.Message)" "WARN"
}

# Marcar apagado limpio eliminando la bandera de sesion activa
if (-not $DryRun) {
    $dirtyFlag = Join-Path $BaseDir "session.dirty"
    if (Test-Path -LiteralPath $dirtyFlag) {
        Remove-Item -LiteralPath $dirtyFlag -Force -ErrorAction SilentlyContinue
        Write-Log "Bandera session.dirty eliminada (apagado limpio confirmado)."
    }
}

$swTotal.Stop()
Write-Log ("=== Limpieza finalizada en {0:N2} segundos ===" -f $swTotal.Elapsed.TotalSeconds)
Invoke-LogRotation -KeepCount $config.LogRetentionCount
