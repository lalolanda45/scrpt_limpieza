# Flujo de Trabajo y Contribución

## 1. Convenciones de código y nombrado

- **Compatibilidad:** Todo script debe ser válido en **Windows PowerShell 5.1 (x64)** sin requerir módulos externos ni PowerShell 7+.
- **Nombrado:** Utilizar verbos aprobados de PowerShell (`New-`, `Invoke-`, `Install-`, `Uninstall-`, `Get-`, `Test-`, `Clear-`) en `PascalCase`.
- **Seguridad:**
  - Evitar `Win32_Product` (dispara reparaciones MSI).
  - Usar `-LiteralPath` cuando las rutas puedan contener corchetes o caracteres especiales.
  - Declarar `#Requires -RunAsAdministrator` en scripts que modifiquen GPO, Registro o `HKLM`.
  - Mantener `Set-StrictMode -Version Latest` en los scripts v2.0.
- **Validación obligatoria antes de commit:**

```powershell
Get-ChildItem -Filter '*.ps1' | ForEach-Object {
    $tok = $null; $err = $null
    [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tok, [ref]$err) | Out-Null
    if ($err.Count -gt 0) { throw "Error en $($_.Name): $($err -join '; ')" }
}
```

## 2. Estrategia de ramas y despliegue

- `main`: versión estable lista para desplegar en estaciones de trabajo.
- `develop`: integración previa a pruebas en VM.
- `feature/<descripcion>` o `fix/<descripcion>`: ramas de trabajo por cambio.

### Flujo de despliegue tras cambios
1. Probar siempre en una máquina virtual (VM) usando `-DryRun` (v2.0) o `-AuditOnly` (v1.0).
2. Validar un ciclo completo de apagado y encendido revisando `logs\cleanup-*.log` o `cleanup.log`.
3. Actualizar [`CHANGELOG.md`](../CHANGELOG.md) bajo formato *Keep a Changelog*.
4. En las estaciones destino, actualizar los archivos en `%ProgramData%\ShutdownCleaner\` o `%ProgramData%\ShutdownCleanup\` manteniendo la ACL NTFS.

## 3. Cambios en el esquema de estado (`baseline.json` / `config.json`)

No existen migraciones SQL. Antes de modificar la estructura de `baseline.json` o `config.json`:
1. Respaldar el archivo actual (`baseline.json.bak`).
2. Incrementar el campo `Schema` si se altera la estructura de v1.0.
3. Regenerar la línea base con `New-Baseline.ps1` o `Snapshot.ps1 -Replace` solo después de verificar que la estación se encuentra en estado limpio.
