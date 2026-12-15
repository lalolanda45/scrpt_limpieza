# Limpieza al apagado — Windows PowerShell 5.1 x64

Paquete para Windows 10/11 Pro, Education y Enterprise. No instala servicios ni procesos residentes. La instalacion toma una base fija; la limpieza se invoca por directiva local al apagar **y tambien al reiniciar**. La directiva no distingue ambos eventos. No cubre cortes de energia, reinicios forzados o fallos del sistema. No se ha probado un apagado real en esta computadora: validar primero en una VM con los mismos programas.

## Instalacion exacta

Extraer todos los archivos juntos. Abrir **Windows PowerShell de 64 bits como Administrador**, situarse en esa carpeta:

```powershell
# Activar limpieza en el proximo apagado/reinicio:
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -BudgetSeconds 90
```

La instalacion NO borra archivos ni desinstala aplicaciones. El siguiente cierre si lo hace: las Descargas de todos los usuarios se eliminan definitivamente. Para un primer despliegue sin borrado, usar **en lugar del comando anterior**:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -BudgetSeconds 90 -AuditOnly
```

Para activar despues de auditar, abrir gpedit.msc > Configuracion del equipo > Configuracion de Windows > Scripts (Inicio/Apagado) > Apagado, editar la entrada y quitar `-AuditOnly` de sus parametros. No volver a ejecutar el instalador sobre una instalacion existente.

Los archivos operativos estan en `%ProgramData%\ShutdownCleanup`, con escritura limitada a SYSTEM y Administradores. Consultar `cleanup.log`. El instalador desactiva Inicio rapido; puede aumentar el tiempo de arranque. Conserva scripts locales anteriores y agrega una entrada a scripts.ini, actualiza gpt.ini y la cache HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\Scripts\Shutdown. Una GPO de dominio puede imponer otras condiciones: comprobar con gpresult y gpedit.

Registro manual alternativo (sin ejecutar Install.ps1): copiar archivos a una carpeta protegida, ejecutar Snapshot.ps1 elevado y agregar en gpedit la entrada:

```text
Script: C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe
Parametros: -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "C:\ProgramData\ShutdownCleanup\Shutdown.ps1" -BudgetSeconds 90
```

Usar la ruta real de Windows. No alcanza con modificar una clave cache: la directiva local debe incluir scripts.ini y su extension/version, como hace Install.ps1.

## Base y programas

Snapshot.ps1 lee las dos vistas de Uninstall de HKLM y de cada usuario (HKU; equivale a HKCU de cada perfil). Carga temporalmente NTUSER.DAT de perfiles descargados y luego lo descarga. Si no puede cargar un hive existente aborta el inventario, para no crear una base incompleta. No usa Win32_Product, ni WinGet, ni descargas de Internet.

```powershell
# Renovar expresamente la base al aceptar instalaciones permanentes:
& "$env:ProgramData\ShutdownCleanup\Snapshot.ps1" -Replace
```

No crear una base nueva automaticamente al arrancar: eso aceptaria como permanentes las aplicaciones que no se pudieron quitar en el cierre anterior. La identificacion usa propietario/vista/clave y conserva aplicaciones previas aunque cambien de version. No restaura versiones ni cambios de configuracion.

MSI nuevos de maquina: `msiexec /x {GUID} /qn /norestart`. Se excluyen componentes de sistema y entradas hijas. EXE: requiere regla explicita del administrador en rules.json. Se registra QuietUninstallString y UninstallString, pero no se ejecuta texto de registro arbitrario. Ejemplo de estructura (sustituir TODOS los valores, incluido hash real):

```json
[
  {
    "Id": "Machine|Registry64|ClaveRealUninstall",
    "Exe": "C:\\Program Files\\Aplicacion\\unins000.exe",
    "Arguments": "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART",
    "SHA256": "HASH_SHA256_REAL"
  }
]
```

Obtener hash con `Get-FileHash -Algorithm SHA256 -LiteralPath 'ruta'`. Usar `/S` solo si el fabricante confirma NSIS u otra compatibilidad; `/VERYSILENT` solo para instaladores compatibles como Inno Setup. No pasar parametros MSI a EXE desconocidos. El hash valida bytes, no la seguridad del ejecutable o de sus dependencias: revisar ubicacion/permisos antes de aprobar una regla. No agregar ejecutables en carpetas modificables por usuarios comunes.

**Instalaciones HKCU: se detectan y registran, pero no se ejecutan como SYSTEM.** Un desinstalador por usuario suele requerir su sesion y ademas su comando es modificable por ese usuario. Resolverlo exige un componente en contexto de usuario, generalmente cierre de sesion, y no puede garantizarse exclusivamente durante el apagado del sistema. Este paquete no pretende resolver esa incompatibilidad elevando comandos HKCU.

Appx: inventario integrado con Get-AppxPackage -AllUsers; elimina nuevas familias removibles con Remove-AppxPackage -AllUsers en proceso separado con timeout. Conserva actualizaciones de familias previas, frameworks, recursos y paquetes no removibles. No modifica provisionamiento DISM ni quita registros de una familia preexistente agregada a otro usuario.

WinGet es un gestor, no un formato de instalacion independiente: sus aplicaciones MSI/EXE/Appx quedan cubiertas segun su registro. No se usa winget en SYSTEM porque su disponibilidad y contexto no estan garantizados. No se detectan aplicaciones portables, instaladores sin registro ni instalaciones y desinstalaciones transitorias dentro de la sesion.

## Archivos y rendimiento

Vacía TEMP del contexto, Windows\Temp, Prefetch, Temp de perfiles registrados y carpetas fisicas en SystemDrive\Users; caches Chrome, Edge, Brave y Firefox (perfiles predeterminados). Conserva carpetas contenedoras, marcadores y contraseñas. No busca caches arbitrarias en todo el disco: no existe un catalogo universal de todas las aplicaciones. Firefox y navegadores con perfiles personalizados fuera de las rutas estandar requieren ampliar rutas.

Descargas: elimina Downloads de perfiles en la unidad de Windows y Public\Downloads; detecta Known Folder Downloads dentro del mismo perfil/unidad. Redirecciones a otras unidades o rutas arbitrarias externas al perfil se omiten deliberadamente. No sigue junctions/symlinks/reparse points y omite archivos bloqueados. Prefetch se limpia porque se solicito; hacerlo puede empeorar el arranque de aplicaciones.

Se usa .NET por archivo con validacion de antecesores, evitando rmdir recursivo sobre rutas de usuario. Existe una carrera residual si otro proceso privilegiado modifica rutas durante el borrado; no es una barrera frente a usuarios administradores maliciosos. El inventario y exploracion consumen recursos solo durante la ejecucion, no mientras se trabaja.

Presupuesto cooperativo: 90 s; por desinstalador: 15 s. Se intenta terminar su arbol al vencer. No se mata globalmente msiexec: una operacion delegada al servicio MSI/Appx puede seguir o dejar una desinstalacion incompleta. Los codigos quedan en el log (MSI 0 exito; 3010 requiere reinicio; 1618 operacion concurrente). No hay garantia de desinstalacion completa de software arbitrario en tiempo constante.

`MaxGPOScriptWait` se fija en presupuesto + 30 s y limita el conjunto de scripts de directiva, no solo este. El presupuesto interno no interrumpe cada llamada de E/S o inventario: la espera de directiva aporta el limite externo. Ni Windows ni un script pueden prometer simultaneamente limpieza completa y cero demora de cierre.

`WaitToKillServiceTimeout` regula servicios y NO protege scripts de directiva. No se cambia por defecto. Si se necesita el ajuste solicitado, el instalador acepta `-SetServiceTimeout` y fija REG_SZ 10000 milisegundos, guardando el valor anterior. Esto puede perjudicar servicios lentos; no extiende el tiempo del script. Comandos equivalentes elevados:

```powershell
New-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name MaxGPOScriptWait -PropertyType DWord -Value 120 -Force
New-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name WaitToKillServiceTimeout -PropertyType String -Value '10000' -Force
```

No se registra una tarea 1074: ese evento indica solicitud de apagado/reinicio y una tarea puede competir con el cierre o ejecutarse aunque se cancele. El mecanismo elegido es la directiva de apagado.

## Desactivar / recuperar

En gpedit eliminar SOLO la entrada de este paquete y ejecutar `gpupdate /target:computer /force`. No borrar otras directivas ni importar snapshots completos sobre cambios posteriores. installation.json guarda la ruta de la clave cache propia y los valores anteriores; scripts.ini.backup y gpt.ini.backup sirven de referencia, no deben restaurarse ciegamente si cambiaron otras directivas. Para restaurar los ajustes propios, ejecutar elevado:

```powershell
$root=Join-Path $env:ProgramData 'ShutdownCleanup'
$state=Get-Content "$root\installation.json" -Raw | ConvertFrom-Json
foreach($s in $state.Settings) {
    if($s.Existed) { New-ItemProperty -LiteralPath $s.Path -Name $s.Name -Value $s.Value -PropertyType $s.Type -Force | Out-Null }
    else { Remove-ItemProperty -LiteralPath $s.Path -Name $s.Name -ErrorAction SilentlyContinue }
}
```

Guardar log/base antes de retirar archivos. Si la instalacion falla, revisar gpedit y los backups antes de reiniciar; el instalador no implementa una transaccion de todas las modificaciones de directiva.

## Validacion sugerida

En VM: instalar un MSI de maquina y un Appx nuevo despues de la base, agregar archivos de prueba en Downloads/Temp de dos usuarios, probar perfil descargado, junction a carpeta testigo externa y archivo bloqueado. Apagar y encender; revisar log y supervivencia de aplicaciones base/testigo. Probar tambien timeout, ausencia/corrupcion de base, reinicio e Inicio rapido. El modo AuditOnly toma inventario y escribe log, sin borrar/desinstalar (puede montar hives temporalmente).

## Referencias oficiales

- https://learn.microsoft.com/en-us/windows/win32/msi/standard-installer-command-line-options
- https://learn.microsoft.com/en-us/powershell/module/appx/remove-appxpackage
- https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-admx-scripts
- https://learn.microsoft.com/en-us/windows/win32/services/service-control-handler-function
- https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-gpscr/ff1fd13e-1e18-4160-9b50-0263e108e5e1
- https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2012-r2-and-2012/dn789190(v=ws.11)
