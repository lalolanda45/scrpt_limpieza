# Modelo de Datos y Esquemas JSON

> [!NOTE]
> Este proyecto **no utiliza bases de datos relacionales ni NoSQL** (MySQL, PostgreSQL, SQLite, etc.). El estado persistente se almacena en archivos JSON locales dentro del directorio de instalación (`%ProgramData%\ShutdownCleaner\` o `%ProgramData%\ShutdownCleanup\`). No existe ningún archivo `*.sql` ni datos reales en el repositorio.

## 1. Diagrama de relaciones de datos (Mermaid)

```mermaid
erDiagram
    CONFIG_JSON ||--o{ BASELINE_V2 : "define exclusiones"
    BASELINE_V2 ||--o{ WIN32_ENTRY_V2 : "contiene"
    BASELINE_V2 ||--o{ APPX_NAME_V2 : "lista"

    BASELINE_V1 ||--o{ APP_ENTRY_V1 : "contiene"
    BASELINE_V1 ||--o{ APPX_ENTRY_V1 : "contiene"
    RULES_JSON }o--|| APP_ENTRY_V1 : "autoriza SHA-256 por Id"
    INSTALLATION_JSON ||--o{ REGISTRY_BACKUP : "respalda valores previos"
```

## 2. Diccionario de archivos JSON

### `config.json` (configuración operativa v2.0)

| Campo | Tipo | Valor actual | Descripción |
|---|---|---|---|
| `UninstallTimeoutSeconds` | `integer` | `45` | Timeout por proceso de desinstalación (segundos). |
| `MaxGPOScriptWaitSeconds` | `integer` | `180` | Límite global en Registro para `MaxGPOScriptWait`. |
| `WaitToKillServiceTimeoutMs` | `integer` | `10000` | Límite de espera para cierre de servicios (ms). |
| `CleanPrefetch` | `boolean` | `false` | Controla si se limpia `%SystemRoot%\Prefetch`. |
| `CleanAppxPackages` | `boolean` | `true` | Controla la remoción de paquetes Appx nuevos. |
| `LogRetentionCount` | `integer` | `20` | Cantidad de archivos de log retenidos. |
| `WhitelistPublishers` | `string[]` | 5 editores | Editores excluidos de desinstalación automática. |
| `WhitelistNamePatterns` | `string[]` | 7 patrones regex | Nombres excluidos de desinstalación automática. |
| `ExcludedProfileFolders` | `string[]` | 5 carpetas | Directorios de sistema omitidos en `Users\`. |

### `baseline.json` (generado en tiempo de instalación — excluido de Git)

**Esquema v2.0 (`New-Baseline.ps1`):**
- `GeneratedAt` (`string`, ISO-8601): fecha de creación del snapshot.
- `Computer` (`string`): nombre NetBIOS de la estación (`$env:COMPUTERNAME`).
- `SystemDrive` (`string`): unidad del sistema operativo (`$env:SystemDrive`).
- `Win32[]`: objetos con `KeyName`, `Scope` (`HKLM64`/`HKLM32`/`HKCU`), `Profile`, `DisplayName`, `Publisher`, `DisplayVersion`, `QuietUninstallString`, `UninstallString`.
- `AppxNames[]`: lista única de nombres de paquetes Appx base.

**Esquema v1.0 (`Snapshot.ps1`):**
- `Schema` (`integer`): versión del esquema (`1`).
- `Created` (`string`, ISO-8601), `Machine` (`string`).
- `Apps[]`: `Id` (`Owner|View|Key`), `Owner`, `Key`, `Name`, `Version`, `Quiet`, `Command`, `MSI`, `SystemComponent`, `Parent`.
- `Appx[]`: `Name`, `PublisherId`, `PackageFullName`, `NonRemovable`, `IsFramework`, `IsResourcePackage`, `PackageUserInformation`.

### `rules.json` (reglas aprobadas v1.0)
Arreglo de objetos JSON con ejecutables permitidos para desinstalación silenciosa:
- `Id` (`string`): identificador exacto `Machine|Registry64|<Clave>`.
- `Exe` (`string`): ruta absoluta al desinstalador.
- `Arguments` (`string`): parámetros silenciosos confirmados por el fabricante.
- `SHA256` (`string`): hash SHA-256 en mayúsculas obtenido con `Get-FileHash`.

### `installation.json` (respaldo de instalación v1.0 — generado localmente)
- `Settings[]`: valores previos de Registro (`Path`, `Name`, `Existed`, `Value`, `Type`).
- `RegistrySlot` (`string`): subclave exacta registrada en GPO.
- `IniIndex` (`integer`): índice escrito en `scripts.ini`.
- `Installed` (`string`, ISO-8601).

## 3. Inicialización limpia

No se requiere importar archivos SQL. Para inicializar un estado limpio desde cero en una estación nueva:

```powershell
# Variante v2.0
.\New-Baseline.ps1 -OutputPath "$env:ProgramData\ShutdownCleaner\baseline.json" -ConfigPath "$env:ProgramData\ShutdownCleaner\config.json"

# Variante v1.0
& "$env:ProgramData\ShutdownCleanup\Snapshot.ps1" -Replace
```
