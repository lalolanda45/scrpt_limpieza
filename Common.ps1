# Windows PowerShell 5.1, 64 bits. Sin Win32_Product (evita reparaciones MSI).
$ErrorActionPreference = 'Stop'
$script:Root = $PSScriptRoot
function Write-Log([string]$Text) {
    Add-Content -LiteralPath "$script:Root\cleanup.log" -Value "$(Get-Date -Format o) $Text" -ErrorAction SilentlyContinue
}
function Get-Profiles {
    Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\*' |
        Where-Object { $_.PSChildName -match '^S-1-5-21-|^S-1-12-1-' } |
        ForEach-Object { [pscustomobject]@{Sid=$_.PSChildName;Path=[Environment]::ExpandEnvironmentVariables($_.ProfileImagePath)} }
}
function Get-Inventory {
    $entries = [Collections.Generic.List[object]]::new()
    $locations = [Collections.Generic.List[object]]::new()
    $locations.Add(@{Hive='LocalMachine';Prefix='';Owner='Machine'})
    $mounted = [Collections.Generic.List[string]]::new()
    try {
        foreach($p in Get-Profiles) {
            $sid=$p.Sid
            if(-not (Test-Path "Registry::HKEY_USERS\$sid")) {
                $hive=Join-Path $p.Path 'NTUSER.DAT'
                if(Test-Path -LiteralPath $hive) {
                    & "$env:SystemRoot\System32\reg.exe" load "HKU\$sid" "$hive" 2>&1 | Out-Null
                    if($LASTEXITCODE -eq 0){$mounted.Add($sid)} else {throw "No se pudo leer hive $sid"}
                } else { continue }
            }
            $locations.Add(@{Hive='Users';Prefix="$sid\";Owner=$sid})
        }
        foreach($loc in $locations) {
            foreach($view in @('Registry64','Registry32')) {
                $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::$($loc.Hive),[Microsoft.Win32.RegistryView]::$view)
                try {
                    $key=$base.OpenSubKey($loc.Prefix+'Software\Microsoft\Windows\CurrentVersion\Uninstall')
                    if($key) { try {
                        foreach($name in $key.GetSubKeyNames()) {
                            $sub=$key.OpenSubKey($name)
                            try {
                                if($sub.GetValue('DisplayName')) {
                                    $entries.Add([pscustomobject]@{Id="$($loc.Owner)|$view|$name";Owner=$loc.Owner;Key=$name;Name=$sub.GetValue('DisplayName');Version=$sub.GetValue('DisplayVersion');Quiet=$sub.GetValue('QuietUninstallString');Command=$sub.GetValue('UninstallString');MSI=$sub.GetValue('WindowsInstaller');SystemComponent=$sub.GetValue('SystemComponent');Parent=$sub.GetValue('ParentKeyName')})
                                }
                            } finally {$sub.Dispose()}
                        }
                    } finally {$key.Dispose()} }
                } finally {$base.Dispose()}
            }
        }
        $appx=@(Get-AppxPackage -AllUsers -ErrorAction Stop | Select-Object Name,PublisherId,PackageFullName,NonRemovable,IsFramework,IsResourcePackage,PackageUserInformation)
        [pscustomobject]@{Schema=1;Created=(Get-Date -Format o);Machine=$env:COMPUTERNAME;Apps=@($entries.ToArray());Appx=$appx}
    } finally {
        foreach($sid in $mounted){ & "$env:SystemRoot\System32\reg.exe" unload "HKU\$sid" 2>&1 | Out-Null }
    }
}
function Invoke-Bounded([string]$Exe,[string]$Arguments,[int]$Seconds=20) {
    $p=Start-Process -FilePath $Exe -ArgumentList $Arguments -WindowStyle Hidden -PassThru
    if(-not $p.WaitForExit($Seconds*1000)) {
        # Best effort: no matar globalmente msiexec ni servicios compartidos.
        & "$env:SystemRoot\System32\taskkill.exe" /PID $p.Id /T /F 2>&1 | Out-Null
        Write-Log "TIMEOUT pid=$($p.Id) exe=$Exe"; return -1
    }
    return $p.ExitCode
}
