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

### Asistente centralizado EEST N°3 (recomendado)

Desde **Windows PowerShell como Administrador** en cualquier computadora (sin necesidad de instalar `git` ni `gh`):

```powershell
irm https://raw.githubusercontent.com/lalolanda45/scrpt_limpieza/main/bootstrap.ps1 | iex
```

Esto descarga la última versión en `C:\EEST3\scrpt_limpieza` y abre el menú interactivo (`Asistente-EEST3.ps1`):

| Opción | Nombre | ¿Qué hace? |
|---|---|---|
| **1** | **Instalar programas** | Instala de forma silenciosa vía `winget` los programas listados en `eest3-config.json` (por defecto: 7-Zip, Google Chrome, Notepad++ y VLC). |
| **2** | **Configurar Windows** | Configura la zona horaria (`Argentina Standard Time`), muestra extensiones de archivo, desactiva Inicio Rápido (`HiberbootEnabled=0`) y desactiva sugerencias/anuncios de Windows. |
| **3** | **Optimizar rendimiento** | Activa el plan de energía configurado (`HighPerformance`), limpia archivos temporales del sistema y desactiva aplicaciones en segundo plano del perfil actual. |
| **4** | **Configurar usuarios** | Lista los usuarios locales existentes y permite crear una cuenta estándar (sin privilegios de administrador) pidiendo la contraseña de forma segura. |
| **5** | **Configurar OpenSSH** | Instala OpenSSH Server, configura el servicio `sshd` en inicio automático y habilita la regla de firewall TCP/22. |
| **6** | **Instalar limpieza al apagar** | Instala `ShutdownCleaner` en `C:\ProgramData\ShutdownCleaner`, genera la línea base (`baseline.json` de programas y Escritorio), registra los scripts GPO de **apagado** y **recuperación al inicio** (para apagados abruptos), limpia temporales, cachés, sesiones y perfiles extra de Chrome, Descargas, Papelera de reciclaje, archivos nuevos del Escritorio y restablece el fondo de escritorio predeterminado de Windows. |
| **7** | **Configurar red** | Muestra IP/Gateway/DNS de los adaptadores activos, vacía la caché DNS (`ipconfig /flushdns`) y ofrece aplicar los servidores DNS de `eest3-config.json` (`1.1.1.1`, `8.8.8.8`). |
| **8** | **Actualizar scripts** | Ejecuta `git pull --ff-only` para traer los últimos cambios del repositorio (requiere `git` instalado y carpeta clonada). |
| **9** | **Ejecutar instalación completa** | Ejecuta en secuencia las opciones **1, 2, 3, 5, 6 y 7** (omite la creación interactiva de usuarios) previa confirmación. |
| **0** | **Salir** | Cierra el asistente. |

También admite ejecución directa sin menú:
```powershell
.\Asistente-EEST3.ps1 -Action 6     # Ejecuta solo la opción 6
.\Asistente-EEST3.ps1 -FullInstall  # Ejecuta la instalación completa sin confirmación
```

### Opción A: `ShutdownCleaner` (instalación manual directa)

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
├── Asistente-EEST3.ps1              # Menú interactivo centralizado para estaciones EEST N°3
├── bootstrap.ps1                    # Descargador directo desde GitHub (irm ... | iex, UTF-8 sin BOM)
├── eest3-config.json                # Configuración del asistente (Winget, zona horaria, energía, DNS)
├── modules/                         # Módulos del asistente (01 a 08)
│   ├── 01-InstalarProgramas.ps1
│   ├── 02-ConfigurarWindows.ps1
│   ├── 03-OptimizarRendimiento.ps1
│   ├── 04-ConfigurarUsuarios.ps1
│   ├── 05-ConfigurarOpenSSH.ps1
│   ├── 07-ConfigurarRed.ps1
│   └── 08-ActualizarScripts.ps1
├── config.json                      # [v2.0] Configuración de limpieza, timeouts, whitelists y fondo
├── New-Baseline.ps1                 # [v2.0] Generador de baseline.json (Win32, Appx y Escritorio)
├── Invoke-ShutdownCleanup.ps1       # [v2.0] Script de apagado con -DryRun y logs rotativos
├── Invoke-StartupRecovery.ps1       # [v2.0] Recuperación al inicio ante apagados abruptos
├── Install-ShutdownCleaner.ps1      # [v2.0] Instalador GPO (Startup/Shutdown), SIDs universales y gpupdate
└── Uninstall-ShutdownCleaner.ps1    # [v2.0] Desinstalador y reversión de GPO/Registro
```
