# Operación

## Sincronizar a mano

Con la app corriendo (local: `npm run dev`, puerto 3010; o la URL de Vercel) y el `CRON_SECRET`:

```powershell
$h = @{ Authorization = "Bearer $env:CRON_SECRET" }
# Conteos de una bodega (relee solo lo cambiado; ?forzar=1 relee todo; ?dry=1 no escribe)
Invoke-RestMethod -Headers $h "http://localhost:3010/api/cron/sync-conteos?bodega=MP-02"
# Movimientos de SAP de un rango (máximo 400 días)
Invoke-RestMethod -Headers $h "http://localhost:3010/api/cron/sync-movimientos?desde=2026-11-01&hasta=2026-11-30"
```

## Los movimientos de SAP no llegan

Cadena: SAP → SP `sp_Actualizar_Informe_movimientos_mercancia` (job "BI - Movimientos mercancía incremental",
cada hora de 5:30 a 20:30) → `Planos_Symphony.dbo.Informe_movimientos_mercancia` → Reporting API
(`/api/v1/movimientos-mercancia`) → cron `sync-movimientos` → Supabase.

1. La respuesta del cron trae `cargado_en_api`: hora de la última carga del job. Si es vieja, el problema
   está en SQL Server: revisar `SELECT TOP (5) * FROM dbo.Cargas_Log WHERE Proceso = N'Informe_movimientos_mercancia' ORDER BY Inicio DESC;`.
2. Si el cron responde 401/5xx de la Reporting API, revisar `REPORTING_API_URL` y `REPORTING_API_TOKEN` en
   Vercel (son las mismas de Estados Financieros).
3. Recuperar los días perdidos con `sync-movimientos?desde=…&hasta=…` (el cron normal solo trae 7 días).
## Agregar una carpeta o archivo nuevo de una bodega

1. Obtener el id de la carpeta en Graph (un enlace de SharePoint se resuelve con
   `/shares/u!<base64url del enlace>/driveItem`).
2. Agregarla en `carpetas` de la bodega en `src/lib/bodegas.ts` con la profundidad correcta.
3. Correr `sync-conteos?bodega=<código>&dry=1` para revisar qué archivos y meses lee, y luego sin `dry`.

## Diferencia de fechas entre el conteo y SAP

El comparativo filtra el Excel por fecha de conteo y SAP por fecha del documento, con el mismo rango.
Los ajustes suelen registrarse en SAP 1 día hábil después del conteo (3 días si hay fin de semana), así
que un rango que termina el día del conteo muestra el artículo como "Pendiente" hasta que el rango incluye
la fecha del documento. No es un problema de zona horaria (ver bitácora 2026-12-16).
