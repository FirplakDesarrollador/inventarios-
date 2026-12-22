# Arquitectura

Aplicación Next.js (carpeta `src/`) desplegada en Vercel, con datos en Supabase (esquema `Inventarios`).

## Fuentes de datos

| Fuente | Qué trae | Cómo se lee |
| --- | --- | --- |
| SharePoint, sitio InvCiclicos ("FPK Costos e Inventarios") | Excel de conteo cíclico de cada bodega | Microsoft Graph, app "Inventarios" en Entra ID (solo lectura) — `src/lib/graph/` |
| SAP Business One | Entradas y salidas de mercancía (conceptos EAI, SAI, SCA, …) | Reporting API de Firplak (`REPORTING_API_URL`, Bearer `REPORTING_API_TOKEN`, la misma de Estados Financieros), ruta `GET /api/v1/movimientos-mercancia` — `src/lib/sap/api.ts`. La API lee `Planos_Symphony.dbo.Informe_movimientos_mercancia`, que llena desde SAP el SP `sp_Actualizar_Informe_movimientos_mercancia` (cada hora de 5:30 a 20:30, últimos 45 días; completa el domingo 3:30, desde 2025-01-01). Script: `sql/movimientos-mercancia/`. |

## Sincronizaciones (crons de Vercel, `vercel.json`)

| Ruta | Hora (UTC) | Qué hace |
| --- | --- | --- |
| `/api/cron/sync-movimientos` | 11:00 (6:00 a. m. Colombia) | Trae de la Reporting API los movimientos de los **últimos 7 días** (páginas de 1.000) y los guarda en `movimientos_mercancia` (upsert por tipo + DocEntry + línea). Acepta `?desde=AAAA-MM-DD&hasta=AAAA-MM-DD` (máximo 400 días) para recuperar rangos y `?dry=1`. |
| `/api/cron/sync-conteos` | 11:30 | Lista los Excel de cada bodega, relee solo los que cambiaron (o los leídos con una versión anterior del lector) y reemplaza sus filas en `conteos_ciclicos`. Acepta `?bodega=MP-02`, `?forzar=1` y `?dry=1`. Tiene un presupuesto de 240 s: lo que no alcanza queda para la siguiente ejecución. |

Ambas piden el encabezado `Authorization: Bearer <CRON_SECRET>`.

## Lectura de los Excel (`src/lib/conteos/parse.ts`)

- **Plantilla A** (MP-01, CEDI, plantas): columnas FECHA (X), Stock Teórico, Sobrante/Faltante
  (valorizados), AJUSTE SI / AJUSTE NO, Concepto, #DOC.
- **Plantilla B** (bodegas pequeñas): Cantidad acumulada (stock SAP), Conteo, Diferencia, Ajustar,
  sin columna de fecha. La diferencia se calcula como conteo − stock SAP.
- El **mes** sale del nombre del archivo o de la carpeta; si no lo trae, del mes con más fechas de conteo.
- La **fecha de conteo** sale de FECHA (X), de las marcas por día, de la columna "Dia", del nombre de la
  hoja (libros con una hoja por conteo, ver MP-02) o, en último caso, el fin de mes.
- `VERSION_LECTOR` (en `sync-conteos/route.ts`) se sube cada vez que cambia la forma de leer: obliga a
  releer todos los archivos.

## Base de datos (Supabase, esquema `Inventarios`)

- `archivos_conteo`: un registro por archivo u hoja sincronizada (mes, fecha de modificación, versión).
- `conteos_ciclicos`: filas del conteo. La vista `conteos_vigentes` deja una fila por bodega + artículo +
  fecha.
- `movimientos_mercancia`: líneas de entradas/salidas de SAP; `fecha` es la fecha del documento (tipo
  `date`, sin hora).
- Funciones: `resumen_mensual`, `resumen_bodegas`, `comparativo_ajustes` (Excel con AJUSTE SI vs ajustes
  de SAP en el mismo rango de fechas), `resumen_conceptos`, `salidas_por_devolucion`.
- Migraciones en `supabase/migrations/`.

## Pantallas

- `/` — resumen de todas las bodegas.
- `/bodegas/[codigo]` — tablero de una bodega: filtros (mes y rango de días), indicadores, **Ajustes del
  conteo vs ajustes en SAP**, sobrantes y faltantes sin ajustar, artículos con comentarios y tendencia del
  año. PT-04 y PT-07 muestran su bitácora (no tienen conteo).
  - MP-01 muestra además la tarjeta **Costo total** (stock teórico × costo unitario), activada con
    `tarjetasCostoTotal` en `src/lib/bodegas.ts`.
