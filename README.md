# Shutdown Cleanup — Automatización de Limpieza en Apagado para Windows

Solución liviana y nativa en **Windows PowerShell 5.1 (x64)** sin servicios residentes ni consumo de CPU/RAM durante la sesión del usuario. Ejecuta limpieza de archivos temporales, cachés de navegadores, carpetas de Descargas y desinstalación de software instalado durante la sesión exclusivamente durante el **evento de apagado/reinicio** mediante **Directiva de Grupo Local (GPO)**.

> [!NOTE]
> Este repositorio no utiliza servidores web, bases de datos SQL ni dependencias externas (`npm`, `pip`, `composer`). Su despliegue es **nativo en estaciones de trabajo Windows 10/11 Pro, Education o Enterprise**.

## Visión general

El repositorio contiene **dos variantes completas** coexistentes:

1. **`ShutdownCleanup` v1.0 (`Install.ps1` / `Shutdown.ps1` / `Snapshot.ps1` / `Common.ps1`):** Enfoque conservador de seguridad estricta. Solo desinstala automáticamente paquetes MSI nuevos de máquina (`HKLM`) y paquetes Appx removibles; los desinstaladores `.exe` requieren aprobación explícita con hash **SHA-256** en `rules.json`. No ejecuta comandos `HKCU` bajo `SYSTEM` y evita atravesar enlaces simbólicos/junctions.
2. **`ShutdownCleaner` v2.0 (`Install-ShutdownCleaner.ps1` / `Invoke-ShutdownCleanup.ps1` / `New-Baseline.ps1` / `Uninstall-ShutdownCleaner.ps1`):** Enfoque configurable con `config.json`, lista blanca por editor/nombre, inferencia automática de flags silenciosos (`/qn`, `/VERYSILENT`, `/S`), modo simulación `-DryRun`, rotación de logs en `logs/` y desinstalador automatizado.

### Roles y flujo operativo
- **Administrador de estación:** Instala la solución, define la línea base de software aprobado, mantiene `config.json` o `rules.json`, audita logs y desinstala cuando corresponde.
- **Usuario estándar:** Trabaja normalmente sin impacto en rendimiento y sin permisos de escritura sobre `%ProgramData%\ShutdownCleanup` ni `%ProgramData%\ShutdownCleaner`.
- **Cuenta `NT AUTHORITY\SYSTEM`:** Ejecuta el script de limpieza al apagarse o reiniciarse el equipo vía GPO Local.

## Stack tecnológico

| Componente | Tecnología / Versión recomendada |
|---|---|
| Sistema operativo | Windows 10 / 11 Pro, Education o Enterprise (64 bits) |
| Runtime | Windows PowerShell 5.1 (`powershell.exe` x64) |
| APIs / Librerías nativas | .NET Framework (`System.IO`, `System.Diagnostics`, `Microsoft.Win32.RegistryKey`, `Threading.Mutex`), Win32 `kernel32.dll` (P/Invoke en `Install.ps1`) |
| Utilidades del sistema | `reg.exe`, `icacls.exe`, `taskkill.exe`, `gpupdate.exe`, `msiexec.exe`, `cmd.exe` |
| Persistencia de estado | Archivos JSON locales (`baseline.json`, `config.json`, `rules.json`, `installation.json`) |
| Mecanismo de disparo | Directiva de Grupo Local (`scripts.ini`, `gpt.ini` y claves de Registro `Group Policy\Scripts\Shutdown`) |

## Guía de inicio rápido (Quickstart)

### Opción A: `ShutdownCleaner` (configuración flexible con `-DryRun`)

Abrir **Windows PowerShell 5.1 (x64) como Administrador** en la raíz del repositorio:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force

# 1. Instalar en C:\ProgramData\ShutdownCleaner y generar linea base
.\Install-ShutdownCleaner.ps1

# 2. Probar en modo simulacion (no borra ni desinstala)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:ProgramData\ShutdownCleaner\Invoke-ShutdownCleanup.ps1" -DryRun

# 3. Renovar linea base tras instalar software que si debe conservarse
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:ProgramData\ShutdownCleaner\New-Baseline.ps1"

# 4. Desinstalar y opcionalmente restaurar Inicio Rapido
.\Uninstall-ShutdownCleaner.ps1 -RestoreFastStartup
```

### Opción B: `ShutdownCleanup` (modo endurecido por hash SHA-256)

```powershell
# Recomendado en primer despliegue: solo auditoria sin borrado
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -BudgetSeconds 90 -AuditOnly

# Despliegue activo
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -BudgetSeconds 90

# Renovar linea base explicitamente
& "$env:ProgramData\ShutdownCleanup\Snapshot.ps1" -Replace
```

## Mapa del repositorio

```text
scrpt_limpieza/
├── README.md                        # Documentación principal (este archivo)
├── CHANGELOG.md                     # Bitácora histórica bajo Keep a Changelog / SemVer
├── .env.example                     # Plantilla de parámetros/variables operativas de ejemplo
├── .gitignore                       # Exclusiones de seguridad (bases, logs, secretos, binarios)
├── LEEME.md                         # Guía técnica original de la variante v1.0 (ShutdownCleanup)
├── docs/
│   ├── SERVER_SETUP_AND_DEPLOYMENT.md  # Despliegue en estaciones/servidores Windows, GPO y troubleshooting
│   ├── ARCHITECTURE.md                 # Diagrama Mermaid, flujos críticos y auditoría de seguridad
│   ├── DATABASE.md                     # Esquema JSON y modelo de estado local (no SQL)
│   └── CONTRIBUTING_AND_WORKFLOW.md    # Convenciones, flujo Git y política de cambios
├── Common.ps1                       # [v1.0] Funciones compartidas: log, perfiles, inventario y timeout
├── Snapshot.ps1                     # [v1.0] Generador de baseline.json atómico (-Replace)
├── Shutdown.ps1                     # [v1.0] Script de apagado endurecido con Clear-Safe y Mutex
├── Install.ps1                      # [v1.0] Instalador GPO con Win32 INI API, backups y gpupdate
├── rules.json                       # [v1.0] Lista blanca de desinstaladores EXE con SHA-256
├── config.json                      # [v2.0] Configuración de timeouts, whitelists y exclusiones
├── New-Baseline.ps1                 # [v2.0] Generador de baseline.json de software Win32 y Appx
├── Invoke-ShutdownCleanup.ps1       # [v2.0] Script de apagado con -DryRun y logs rotativos
├── Install-ShutdownCleaner.ps1      # [v2.0] Instalador GPO con permisos NTFS y HiberbootEnabled=0
└── Uninstall-ShutdownCleaner.ps1    # [v2.0] Desinstalador y reversión de GPO/Registro
```
