# Operación

## Sincronizar a mano

Con la app corriendo (local: `npm run dev`, puerto 3010; o la URL de Vercel) y el `CRON_SECRET`:

```powershell
$h = @{ Authorization = "Bearer $env:CRON_SECRET" }
# Conteos de una bodega (relee solo lo cambiado; ?forzar=1 relee todo; ?dry=1 no escribe)
Invoke-RestMethod -Headers $h "http://localhost:3010/api/cron/sync-conteos?bodega=MP-02"
# Movimientos de SAP de un rango (máximo un mes por tramo; la ruta parte el rango sola)
Invoke-RestMethod -Headers $h "http://localhost:3010/api/cron/sync-movimientos?desde=2026-11-01&hasta=2026-11-30"
```

## La URL del túnel de SAP cambió

La API de SAP se publica con un túnel "quick" de Cloudflare (`*.trycloudflare.com`). Cada vez que se
reinicia `cloudflared` la URL cambia y la sincronización de movimientos falla en silencio (el cron
devuelve error y no se cargan movimientos).

1. Pedir la URL nueva a quien administra el servidor de la API.
2. Actualizar `API_SAP_URL` en Vercel (Settings › Environment Variables) y en `.env.local`; volver a
   desplegar.
3. Recuperar los días perdidos con `sync-movimientos?desde=…&hasta=…` (el cron normal solo trae 7 días).

Recomendación pendiente: un túnel con nombre fijo (named tunnel) evita que la URL cambie.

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
