# Changelog

Todos los cambios notables de este proyecto se documentarán en este archivo.

El formato está basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y este proyecto sigue [Semantic Versioning](https://semver.org/lang/es/).

> **Nota:** El repositorio no contaba con historial Git previo; las fechas fueron reconstruidas a partir de las marcas de tiempo de los archivos del workspace.

## [2.0.0] - 2026-12-15

### Agregado
- Variante modular y configurable `ShutdownCleaner`:
  - `config.json` con timeouts, listas blancas de editores/nombres y perfiles excluidos.
  - `New-Baseline.ps1` para generación de línea base Win32 (`HKLM` 64/32, `HKCU` vía `HKEY_USERS` y `NTUSER.DAT`) y paquetes `Appx`.
  - `Invoke-ShutdownCleanup.ps1` con soporte `-DryRun`, inferencia de flags silenciosos (`msiexec`, Inno Setup, NSIS), `taskkill /T /F`, limpieza de cachés de Chrome/Edge/Brave/Firefox y rotación de logs.
  - `Install-ShutdownCleaner.ps1` con despliegue en `C:\ProgramData\ShutdownCleaner`, ACL NTFS restrictiva, registro GPO, desactivación de *Fast Startup* y ajuste de timeouts.
  - `Uninstall-ShutdownCleaner.ps1` para reversión limpia de GPO, Registro y carpeta de instalación.
- Documentación empresarial completa: `README.md`, `CHANGELOG.md`, `.env.example`, `.gitignore` y carpeta `docs/` (`SERVER_SETUP_AND_DEPLOYMENT.md`, `ARCHITECTURE.md`, `DATABASE.md`, `CONTRIBUTING_AND_WORKFLOW.md`).

### Cambiado
- `CleanPrefetch` pasa a `false` por defecto en `config.json` para evitar degradar tiempos de arranque.

## [1.0.0] - 2026-12-10

### Agregado
- Variante endurecida `ShutdownCleanup` para Windows PowerShell 5.1 (x64):
  - `Common.ps1`, `Snapshot.ps1`, `Shutdown.ps1`, `Install.ps1`, `rules.json` y `LEEME.md`.
  - Validación SHA-256 de desinstaladores EXE en `rules.json`, bloqueo de traversal por reparse points/junctions (`Clear-Safe`) y `Global\SessionCleanupV1` Mutex.
  - Registro seguro en GPO Local mediante Win32 INI API (`scripts.ini` + `gpt.ini`) con backups previos y `gpupdate`.
  - Modo `-AuditOnly` y respaldo de configuración previa en `installation.json`.
