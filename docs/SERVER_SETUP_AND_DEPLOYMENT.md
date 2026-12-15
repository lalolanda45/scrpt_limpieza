# Despliegue en Estación de Trabajo / Servidor Windows

> [!IMPORTANT]
> Este proyecto **no despliega servicios web ni servidores HTTPS (Nginx/Apache/Certbot)**. El entorno destino es una estación o servidor **Windows 10/11 Pro, Education o Enterprise (64 bits)** usando **Directiva de Grupo Local (GPO)** y **PowerShell 5.1**.

## 1. Requisitos de infraestructura y red

| Requisito | Detalle |
|---|---|
| Sistema operativo | Windows 10/11 Pro, Education o Enterprise (x64). **Windows Home (`Core`) no incluye directiva de grupo local.** |
| Privilegios | Administrador local para instalar/desinstalar; ejecución automática bajo `NT AUTHORITY\SYSTEM`. |
| Hardware | Mínimo estándar de Windows. Sin consumo residente en segundo plano; impacto breve solo durante el apagado/reinicio. |
| Red / Puertos | **No requiere puertos entrantes ni salida a Internet.** Todas las operaciones son locales. |
| Políticas de dominio | En equipos unidos a Active Directory, verificar que ninguna GPO de dominio sobrescriba `Scripts\Shutdown` ni `MaxGPOScriptWait` (`gpresult /h report.html`). |

## 2. Instalación paso a paso

### Clonar o copiar el repositorio

```powershell
git clone <URL_DEL_REPOSITORIO> C:\Temp\scrpt_limpieza
cd C:\Temp\scrpt_limpieza
```

### Instalar `ShutdownCleaner` (v2.0)

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
.\Install-ShutdownCleaner.ps1
```

Acciones automáticas realizadas:
1. Crea `C:\ProgramData\ShutdownCleaner` y `C:\ProgramData\ShutdownCleaner\logs`.
2. Copia `config.json`, `New-Baseline.ps1` e `Invoke-ShutdownCleanup.ps1`.
3. Aplica ACL NTFS restrictiva (solo `BUILTIN\Administrators` y `NT AUTHORITY\SYSTEM` con `FullControl`).
4. Ejecuta `New-Baseline.ps1` para generar `baseline.json`.
5. Registra el script en:
   - `%SystemRoot%\System32\GroupPolicy\Machine\Scripts\scripts.ini` (UTF-16LE / Unicode).
   - `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\Scripts\Shutdown\0`.
   - `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\State\Machine\Scripts\Shutdown\0`.
6. Configura el Registro del sistema:
   - `HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power\HiberbootEnabled = 0` (desactiva Inicio Rápido para garantizar ejecución en apagado).
   - `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\MaxGPOScriptWait = 180` (configurable en `config.json`).
   - `HKLM:\SYSTEM\CurrentControlSet\Control\WaitToKillServiceTimeout = "10000"`.

### Instalar `ShutdownCleanup` (v1.0 endurecida)

```powershell
# Auditoría previa recomendada (sin borrar ni desinstalar)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -BudgetSeconds 90 -AuditOnly

# Activar en el próximo apagado (sin -AuditOnly)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -BudgetSeconds 90
```

Acciones diferenciales de `Install.ps1`:
- Utiliza Win32 `kernel32.dll` (`GetPrivateProfileString` / `WritePrivateProfileString`) para **preservar entradas existentes** en `scripts.ini` y `gpt.ini`.
- Actualiza `gPCMachineExtensionNames` y la versión de `gpt.ini`.
- Respalda `scripts.ini.backup` y `gpt.ini.backup` dentro de `%ProgramData%\ShutdownCleanup`.
- Guarda los valores previos del Registro en `installation.json` y ejecuta `gpupdate.exe /target:computer /force /wait:15`.

## 3. Servidor Web y SSL/HTTPS

**No aplica.** El proyecto no expone servicios HTTP/HTTPS, APIs ni puertos TCP/UDP. No se requiere Nginx, Apache ni Certbot.

## 4. Variables de entorno y configuración

No se utilizan archivos `.env` en tiempo de ejecución; la solución lee variables nativas de Windows (`$env:SystemDrive`, `$env:SystemRoot`, `$env:ProgramData`, `$env:TEMP`, `$env:COMPUTERNAME`) y archivos JSON locales. Se incluye [`.env.example`](../.env.example) como referencia documental de los parámetros configurables.

| Parámetro (`config.json`) | Tipo | Descripción |
|---|---|---|
| `UninstallTimeoutSeconds` | `int` | Límite de espera (segundos) por cada desinstalador antes de ejecutar `taskkill /T /F`. |
| `MaxGPOScriptWaitSeconds` | `int` | Tiempo máximo global que Windows espera por los scripts de GPO en apagado. |
| `WaitToKillServiceTimeoutMs` | `int` | Milisegundos de espera para cierre de servicios del sistema. |
| `CleanPrefetch` | `bool` | Si es `true`, vacía `%SystemRoot%\Prefetch` (desactivado por defecto en v2.0). |
| `CleanAppxPackages` | `bool` | Habilita la eliminación de paquetes Appx nuevos removibles. |
| `LogRetentionCount` | `int` | Número de archivos `cleanup-*.log` conservados en `logs/`. |
| `WhitelistPublishers` | `string[]` | Editores excluidos de desinstalación automática. |
| `WhitelistNamePatterns` | `string[]` | Expresiones regulares de nombres de aplicación excluidos. |
| `ExcludedProfileFolders` | `string[]` | Carpetas en `$env:SystemDrive\Users` excluidas del escaneo. |

## 5. Permisos y seguridad

- Las carpetas de instalación (`%ProgramData%\ShutdownCleaner` y `%ProgramData%\ShutdownCleanup`) deshabilitan herencia NTFS y solo otorgan control total a `SYSTEM` y `Administrators`.
- Nunca almacenes credenciales, tokens ni copias de seguridad de datos de usuarios dentro de estas carpetas.
- En equipos multiusuario, prefiere la variante **v1.0 (`Shutdown.ps1`)** si no deseas ejecutar cadenas de desinstalación provenientes de hives de usuario (`HKCU`) bajo privilegios de `SYSTEM`.

## 6. Troubleshooting

| Síntoma | Dónde revisar / Resolución |
|---|---|
| El script no se ejecuta al apagar | Verificar que `HiberbootEnabled` sea `0`. Comprobar en `gpedit.msc` → *Configuración del equipo → Configuración de Windows → Scripts (Inicio/Apagado) → Apagado*. Ejecutar `gpupdate /target:computer /force`. |
| Registro de ejecución (v2.0) | Revisar `C:\ProgramData\ShutdownCleaner\logs\cleanup-YYYYMMDD-HHmmss.log`. |
| Registro de ejecución (v1.0) | Revisar `C:\ProgramData\ShutdownCleanup\cleanup.log`. |
| Desinstalador colgado | Verificar entradas `TIMEOUT` en el log. Ajustar `UninstallTimeoutSeconds` en `config.json` (o `ProcessTimeoutSeconds` en v1.0). |
| `baseline.json` no existe | Ejecutar `New-Baseline.ps1` (v2.0) o `Snapshot.ps1` (v1.0) como Administrador. |
| Error `NTUSER.DAT` en uso | Normal para perfiles con sesión abierta; ambos scripts detectan el SID cargado en `HKEY_USERS` antes de intentar `reg.exe load`. |
| Visor de eventos de Windows | *Registros de Windows → Sistema* (eventos de apagado `1074`, `GroupPolicy` `1130`/`4016`). |
