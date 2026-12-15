# Arquitectura y Flujos Críticos

## 1. Diagrama de arquitectura

```mermaid
flowchart TD
    Admin["Administrador local"] -->|"Ejecuta elevadamente"| Install["Install-ShutdownCleaner.ps1 / Install.ps1"]
    Install -->|"Copia scripts + ACL NTFS"| Dir["%ProgramData%\\ShutdownCleaner o ShutdownCleanup"]
    Install -->|"Genera snapshot inicial"| Base["baseline.json"]
    Install -->|"Registra GPO Local"| GPO["scripts.ini + Registro GPO Shutdown"]
    Install -->|"Ajusta energía/timeouts"| Reg["HiberbootEnabled=0 / MaxGPOScriptWait"]

    Event["Apagado o reinicio de Windows"] -->|"Invoca como SYSTEM"| Runner["Invoke-ShutdownCleanup.ps1 / Shutdown.ps1"]
    Runner -->|"Lee configuración y estado"| Base
    Runner -->|"Escanea HKLM 64/32, HKU/NTUSER.DAT, Appx"| Diff["Motor de comparación (Diff)"]
    Diff -->|"Desinstalación con timeout"| Uninst["msiexec.exe / Desinstalador / Remove-AppxPackage"]
    Runner -->|"Limpieza rápida"| FS["Temp, Caches de navegadores, Downloads"]
    Runner -->|"Registra eventos y códigos"| Logs["logs/cleanup-*.log / cleanup.log"]
```

## 2. Flujos críticos de ejecución

### A. Generación de línea base (`New-Baseline.ps1` / `Snapshot.ps1`)
1. Consulta claves `Uninstall` en `HKLM` de 64 bits y 32 bits (`WOW6432Node`).
2. Enumera perfiles reales en `ProfileList` / `$env:SystemDrive\Users`.
   - Si el perfil está cargado, lee directamente `Registry::HKEY_USERS\<SID>\...\Uninstall`.
   - Si está desconectado, monta temporalmente `NTUSER.DAT` con `reg.exe load`, lee la clave y ejecuta `reg.exe unload` en un bloque `finally`.
3. Enumera paquetes `Appx` con `Get-AppxPackage -AllUsers`, excluyendo frameworks y paquetes no removibles.
4. Persiste el snapshot en `baseline.json` (v1.0 usa escritura atómica vía `baseline.json.new` + `Move-Item`).

### B. Limpieza durante el apagado
1. **Control de concurrencia (v1.0):** Adquiere el mutex global `Global\SessionCleanupV1` para impedir ejecuciones paralelas.
2. **Detección de software nuevo:** Compara el inventario actual contra `baseline.json`.
   - En **v1.0 (`Shutdown.ps1`)**: solo desinstala MSI de máquina (`Owner = 'Machine'`), Appx removibles y ejecutables listados con hash SHA-256 exacto en `rules.json`.
   - En **v2.0 (`Invoke-ShutdownCleanup.ps1`)**: aplica whitelists de `config.json` y construye comandos silenciosos priorizando `QuietUninstallString`, luego `msiexec /qn`, Inno Setup (`/VERYSILENT`) y NSIS (`/S`).
3. **Ejecución acotada por tiempo:** Lanza cada proceso con `WaitForExit(timeout)`. Si expira, ejecuta `taskkill.exe /PID <pid> /T /F` para terminar el árbol de procesos.
4. **Limpieza de temporales, cachés y Descargas:**
   - `%SystemRoot%\Temp`, `%TEMP%`, y `AppData\Local\Temp` de cada perfil.
   - Cachés de Chrome, Edge, Brave (`Cache`, `Code Cache`, `GPUCache`, `Service Worker\CacheStorage`) y Firefox (`cache2`, `startupCache`) preservando contraseñas y marcadores.
   - `Downloads` de cada perfil ubicado en `$env:SystemDrive` y `Users\Public\Downloads`.
   - En v1.0, `Clear-Safe` valida que ningún antecesor ni descendiente sea un `ReparsePoint` (junction/symlink).

## 3. Autenticación, autorización y auditoría de seguridad

- **No hay autenticación de usuarios ni sesiones web.** La seguridad se basa en permisos NTFS y contexto de ejecución de Windows:
  - Carpeta de instalación protegida con ACL explícita (`SYSTEM` y `Administrators` únicamente).
  - La directiva de apagado se ejecuta como `NT AUTHORITY\SYSTEM`.
- **Protecciones implementadas:**
  - Prohibición de `Win32_Product` (evita reparaciones MSI innecesarias).
  - En v1.0: validación SHA-256 de ejecutables en `rules.json`, bloqueo de traversal por junctions/symlinks y rechazo de comandos `HKCU` bajo `SYSTEM`.
  - En v2.0: modo `-DryRun`, exclusión de `SystemComponent = 1` y `ParentKeyName`, y rotación automática de logs.

> [!WARNING]
> **Hallazgo DevSecOps en la variante v2.0 (`Invoke-ShutdownCleanup.ps1`):**
> El script lee `QuietUninstallString` y `UninstallString` desde hives de usuario (`HKCU` / `NTUSER.DAT`) y puede ejecutarlos bajo `NT AUTHORITY\SYSTEM`. En estaciones multiusuario no confiables, un usuario estándar podría modificar su propia entrada de desinstalación para escalar privilegios en el siguiente apagado.
> **Mitigación recomendada:** Usar la variante **v1.0 (`Shutdown.ps1`)** en entornos donde los usuarios estándar no sean de confianza, o restringir la ejecución automática de `Invoke-ShutdownCleanup.ps1` exclusivamente a `Scope -ne 'HKCU'`.

> [!NOTE]
> **Hallazgo menor en `Install-ShutdownCleaner.ps1`:**
> A diferencia de `Install.ps1`, `Install-ShutdownCleaner.ps1` sobrescribe `scripts.ini` directamente con `Set-Content`. Si la estación ya tiene otros scripts de apagado GPO configurados, utiliza `Install.ps1` (Win32 INI API) o fusiona manualmente `scripts.ini`.
