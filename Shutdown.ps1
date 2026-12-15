#Requires -RunAsAdministrator
param([switch]$AuditOnly,[ValidateRange(10,240)][int]$BudgetSeconds=90,[ValidateRange(1,60)][int]$ProcessTimeoutSeconds=15)
. "$PSScriptRoot\Common.ps1"
$clock=[Diagnostics.Stopwatch]::StartNew()
$mutex=[Threading.Mutex]::new($false,'Global\SessionCleanupV1')
if(-not $mutex.WaitOne(0)){exit 0}
function Remaining { [Math]::Max(0,[int]($BudgetSeconds-$clock.Elapsed.TotalSeconds)) }
function Clear-Safe([string]$Path) {
    # Valida ruta absoluta y cada antecesor: nunca atraviesa junctions/symlinks.
    $full=[IO.Path]::GetFullPath($Path)
    if($full.StartsWith('\\') -or $full.Length -lt 8){return}
    $node=$full
    while($node -and (Test-Path -LiteralPath $node)) {
        if(([IO.File]::GetAttributes($node) -band [IO.FileAttributes]::ReparsePoint) -ne 0){Write-Log "SKIP reparse $full";return}
        $node=[IO.Path]::GetDirectoryName($node)
    }
    if(-not [IO.Directory]::Exists($full)){return}
    Write-Log "CLEAR $full audit=$AuditOnly"
    if($AuditOnly){return}
    # No Directory.Delete(recursive): valida cada descendiente sin seguir enlaces.
    foreach($item in Get-ChildItem -LiteralPath $full -Force -ErrorAction SilentlyContinue) {
        if((Remaining) -le 0){return}
        try {
            if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){continue}
            if($item.PSIsContainer) {
                Clear-Safe $item.FullName
                [IO.Directory]::Delete($item.FullName,$false)
            } else { [IO.File]::SetAttributes($item.FullName,[IO.FileAttributes]::Normal);[IO.File]::Delete($item.FullName) }
        } catch {Write-Log "LOCK/ERROR $($item.FullName): $($_.Exception.Message)"}
    }
}
try {
    if($BudgetSeconds -lt 10 -or $BudgetSeconds -gt 240){throw 'BudgetSeconds: 10..240'}
    $base=Get-Content -LiteralPath "$PSScriptRoot\baseline.json" -Raw | ConvertFrom-Json
    if($base.Machine -ne $env:COMPUTERNAME -or $base.Schema -ne 1){throw 'Base incompatible'}
    $current=Get-Inventory
    $known=@{};foreach($a in $base.Apps){$known[$a.Id]=$true}
    # Comandos EXE solo con regla aprobada por administrador, nunca inferir /S.
    $rules=@(Get-Content "$PSScriptRoot\rules.json" -Raw | ConvertFrom-Json)
    foreach($a in $current.Apps) {
        if($known.ContainsKey($a.Id)){continue}
        Write-Log "NEW $($a.Id) $($a.Name) command=$($a.Command) quiet=$($a.Quiet)"
        if($AuditOnly -or (Remaining) -le 2){continue}
        if($a.Owner -ne 'Machine' -or $a.SystemComponent -eq 1 -or $a.Parent){Write-Log 'SKIP usuario/componente; requiere contexto o revision';continue}
        $exe=$null;$arguments=$null
        if($a.MSI -eq 1 -and $a.Key -match '^\{[0-9A-Fa-f-]{36}\}$') {
            $exe="$env:SystemRoot\System32\msiexec.exe";$arguments="/x $($a.Key) /qn /norestart"
        } else {
            $rule=$rules | Where-Object {$_.Id -eq $a.Id} | Select-Object -First 1
            if($rule) {
                $exe=$rule.Exe;$arguments=$rule.Arguments
                if(-not [IO.Path]::IsPathRooted($exe) -or (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ne $rule.SHA256){Write-Log 'SKIP hash/ruta';continue}
            }
        }
        if($exe){$code=Invoke-Bounded $exe $arguments ([Math]::Min($ProcessTimeoutSeconds,(Remaining)));Write-Log "UNINSTALL $($a.Name) exit=$code"}
        else {Write-Log 'SKIP sin regla silenciosa aprobada'}
    }
    $families=@{};foreach($a in $base.Appx){$families["$($a.Name)|$($a.PublisherId)"]=$true}
    foreach($a in $current.Appx) {
        if($families.ContainsKey("$($a.Name)|$($a.PublisherId)") -or $a.NonRemovable -or $a.IsFramework -or $a.IsResourcePackage){continue}
        Write-Log "NEW APPX $($a.PackageFullName)"
        if(-not $AuditOnly -and (Remaining) -gt 2) {
            $package=$a.PackageFullName.Replace("'","''")
            $code="Remove-AppxPackage -Package '$package' -AllUsers -ErrorAction Stop"
            $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
            $result=Invoke-Bounded "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" "-NoProfile -NonInteractive -EncodedCommand $encoded" ([Math]::Min($ProcessTimeoutSeconds,(Remaining)))
            Write-Log "APPX exit=$result"
        }
    }
    $paths=[Collections.Generic.List[string]]::new()
    foreach($p in @($env:TEMP,"$env:SystemRoot\Temp","$env:SystemRoot\Prefetch")){if($p){$paths.Add($p)}}
    $profiles=@(Get-Profiles | Select-Object -ExpandProperty Path)
    # Incluye perfiles no registrados que existan fisicamente en SystemDrive\Users.
    $profiles+=@(Get-ChildItem -LiteralPath "$env:SystemDrive\Users" -Directory -Force -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
    foreach($homePath in $profiles | Select-Object -Unique) {
        $paths.Add((Join-Path $homePath 'AppData\Local\Temp'))
        if([IO.Path]::GetPathRoot($homePath) -eq "$env:SystemDrive\") {
            $paths.Add((Join-Path $homePath 'Downloads'))
            # Known Folder Downloads redirigida: solo rutas locales en unidad del SO.
            $prof=Get-Profiles | Where-Object Path -eq $homePath | Select-Object -First 1
            if($prof) {
                # Hives descargadas ya no estan montadas: leer con montaje temporal.
                $loaded=Test-Path "Registry::HKEY_USERS\$($prof.Sid)"
                if(-not $loaded){& reg.exe load "HKU\$($prof.Sid)" (Join-Path $homePath 'NTUSER.DAT') 2>&1 | Out-Null}
                try {
                    $value=(Get-ItemProperty "Registry::HKEY_USERS\$($prof.Sid)\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders" -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
                    if($value){
                        $value=$value.Replace('%USERPROFILE%',$homePath).Replace('%SystemDrive%',$env:SystemDrive)
                        if($value -notmatch '%' -and [IO.Path]::IsPathRooted($value) -and [IO.Path]::GetPathRoot($value) -eq "$env:SystemDrive\" -and $value.TrimEnd('\') -ne $env:SystemDrive -and $value.TrimEnd('\') -ne $homePath.TrimEnd('\')){
                            # No aceptar rutas redirigidas arbitrarias: solo dentro del perfil.
                            if($value.StartsWith($homePath.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){$paths.Add($value)}
                        }
                    }
                } finally {if(-not $loaded){& reg.exe unload "HKU\$($prof.Sid)" 2>&1 | Out-Null}}
            }
        }
        foreach($vendor in @('Google\Chrome','Microsoft\Edge','BraveSoftware\Brave-Browser')) {
            $browser=Join-Path $homePath "AppData\Local\$vendor\User Data"
            foreach($bp in Get-ChildItem -LiteralPath $browser -Directory -ErrorAction SilentlyContinue | Where-Object {$_.Name -eq 'Default' -or $_.Name -like 'Profile *'}) {
                foreach($cache in @('Cache','Code Cache','GPUCache','Service Worker\CacheStorage','Service Worker\ScriptCache')){$paths.Add((Join-Path $bp.FullName $cache))}
            }
        }
        foreach($fp in Get-ChildItem -LiteralPath (Join-Path $homePath 'AppData\Local\Mozilla\Firefox\Profiles') -Directory -ErrorAction SilentlyContinue) {
            foreach($cache in @('cache2','startupCache')){$paths.Add((Join-Path $fp.FullName $cache))}
        }
    }
    $paths.Add("$env:SystemDrive\Users\Public\Downloads")
    foreach($path in $paths | Select-Object -Unique){if((Remaining) -le 0){break};Clear-Safe $path}
    Write-Log "END seconds=$($clock.Elapsed.TotalSeconds)"
} catch {Write-Log "FATAL $($_.Exception.Message)";exit 1}
finally {$mutex.ReleaseMutex();$mutex.Dispose()}
