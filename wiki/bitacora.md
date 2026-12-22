# Bitácora

Una entrada por cambio o hallazgo, la más reciente arriba.

---

## 2026-12-22 · Costo total del almacén en SAP: la Reporting API no lo trae

**Solicitud:** revisar con la Reporting API el costo total de MP-01 y MP-11 en SAP (informe de auditoría
de stocks al 30-nov-2026: $ 3.225.673.144,92).

- La app solo usa `GET /api/v1/movimientos-mercancia`: entradas (OIGN) y salidas (OIGE) de mercancía. No
  incluye compras, traslados, producción ni ventas, así que con eso no se puede reconstruir el stock.
- Rutas probadas (solo lectura): `stock`, `stocks`, `inventario(s)`, `inventario-valorizado`,
  `saldos-inventario`, `existencias`, `auditoria-stocks`, `kardex` → 404. La API no publica su lista de
  rutas (`openapi.json`, `docs` → 404) y el código del repo reporting-api no está en este equipo.
- `GET /api/v1/balance?anio=2026&mes=11` sí existe, pero es el balance **por cuenta contable**, no por
  bodega: cuenta 14 Inventarios $ 7.694.876.665,30; 1405 Materias primas $ 4.585.996.066,50. Ninguna
  cuenta es igual al valor de MP-01 + MP-11.
- Para la tarjeta "Costo total SAP" hace falta una tabla nueva en Planos_Symphony y su ruta en la Reporting
  API (mismo patrón que movimientos-mercancia): valor del stock por bodega a una fecha, como el informe de
  auditoría de stocks (suma de OINM por bodega hasta la fecha de corte, o OITW para el stock actual). La
  instala el desarrollador; la app no lee SAP directamente.

---

## 2026-12-22 · Tarjeta de costo total en MP-01

**Solicitud:** en el tablero de MP-01 (MP-01 y MP-11), la suma del costo total y la del costo total de
SAP, en tarjetas como las de los indicadores. Primero se hizo con conteo definitivo × costo; el usuario
pidió usar el **stock teórico**.

- **Costo total** = Σ stock teórico × costo unitario del Excel (= columna "Costo total", fórmula `AK*AJ`),
  sobre `conteos_vigentes` en el mes y rango de días del filtro. Se quitó la tarjeta del conteo.
- Solo en MP-01 (`tarjetasCostoTotal: true` en `src/lib/bodegas.ts`).
- Archivos: `src/lib/data/conteos.ts` (`getCostoTotal`), `src/components/bodega/indicadores.tsx`,
  `src/app/bodegas/[codigo]/page.tsx`, `src/lib/bodegas.ts`.
- Verificación: noviembre 2026 → **$ 3.835.408.086** (1.520 artículos). TypeScript y ESLint sin errores.

### Hallazgo: el total del Excel de noviembre de MP-01 está corto

- La celda AL1 de "Inventario BD" muestra $ 3.738.124.850,93 con `SUBTOTAL(9,AL4:AL1431)`, pero la hoja
  llega a la fila 1523: las filas 1432-1523 suman **$ 97.283.235** y quedan por fuera. La app suma todas
  ($ 3.835.408.086). Hay que extender la fórmula en el Excel.

### Pendiente: costo total SAP

- El usuario compara con el "Informe de auditoría de stocks" de SAP (MP-01, MP-11, 01/11 a 30/11/2026):
  valor acumulado **$ 3.225.673.144,92**. Es el stock de toda la bodega valorizado al costo de SAP al
  corte, no solo los artículos contados ni a la fecha de cada conteo; por eso no coincide con el Excel.
- Ese dato no está en la base ni en el Excel (la hoja "Hoja1" tiene fotos diarias del stock de MP-01, de
  $ 3.620 a $ 3.866 millones). Para la tarjeta "Costo total SAP" hace falta una consulta en SAP
  que devuelva el valor acumulado por bodega a una fecha (equivalente al informe de auditoría de stocks).
  Ahora SAP llega por la Reporting API (Planos_Symphony), así que sería una tabla o ruta nueva ahí.

---

## 2026-12-16 · Recuperación de movimientos de SAP (octubre a hoy)

- El SQL quedó instalado en Planos_Symphony, la ruta en la Reporting API y las variables en Vercel; la rama
  Milton se unió a main.
- Comparación de octubre antes de recargar: Supabase tenía 81.982 líneas y la API 84.365. Faltaba todo el
  **20-oct** (203 entradas, 2.180 salidas: ese día el cron no cargó), y la API vieja redondeaba cantidad y
  total a 1 decimal (diferencias de hasta 0,05 por línea). Bodega y artículo coincidían en todas.
- Se corrió `sync-movimientos` (app local con el código de main, misma base de Supabase): 2026-10-01 a
  2026-10-31 → 84.365 líneas; 2026-11-01 a 2026-12-16 → 117.341 líneas; sin errores.
- Después de la carga, octubre cuadra línea por línea con SAP: mismas 84.365 líneas, cantidades y totales
  (−430.403.575).

---
## 2026-12-16 · SAP por la Reporting API (como Estados Financieros)

**Solicitud:** dejar de usar la API FastAPI del túnel de Cloudflare (caída desde el 9-nov) y traer los
movimientos de SAP como la app de Estados Financieros: tabla en Planos_Symphony + job + Reporting API.

### Cambios

| Tema | Qué se hizo | Archivos |
| --- | --- | --- |
| SQL (Planos_Symphony) | Tabla `Informe_movimientos_mercancia` (llave tipo + DocEntry + LineNum), SP `sp_Actualizar_Informe_movimientos_mercancia` con el mismo query de entradas/salidas de la API FastAPI (incremental 45 días, completa desde 2025-01-01), jobs (cada hora 5:30–20:30 y domingo 3:30) y `GRANT SELECT` para el usuario de la API. | `sql/movimientos-mercancia/01_informe_movimientos_mercancia.sql` |
| Reporting API | Ruta `GET /api/v1/movimientos-mercancia` (`fechaDesde`, `fechaHasta`, `tipo`, `bodega`, paginada). Rama `proyecto/movimientos-inventario` del repo reporting-api; paquete `reporting-api-movimientos-mercancia-20261216.zip`. | repo reporting-api |
| App | El cliente usa `REPORTING_API_URL`/`REPORTING_API_TOKEN` y pagina; `sync-movimientos` ya no parte en tramos de 31 días (límite de Cloudflare). Se quitan `API_SAP_URL`/`API_SAP_KEY`. | `src/lib/sap/api.ts`, `src/app/api/cron/sync-movimientos/route.ts`, `.env.example` |

Verificación: TypeScript y ESLint sin errores en la app; la API compila y la ruta responde 401 sin token y
400 con parámetros inválidos (prueba local sin SQL Server).

### Pendiente

Hecho el mismo día (ver la entrada de arriba).

---

## 2026-12-16 · MP-01 seguía sin noviembre

- Causa: el código nuevo ya estaba, pero el archivo de noviembre no se había sincronizado (en la base
  MP-01 tenía de enero a octubre y diciembre).
- Prueba `sync-conteos?bodega=MP-01&dry=1` contra la app local: lee
  `INVENTARIO NOVIEMBRE MP-01 ALMACEN 2026 -.xlsx` como Noviembre, 1.523 filas.
- Se corrió `sync-conteos?bodega=MP-01` y `?bodega=MP-02` (con autorización del usuario). En la base:
  MP-01 de enero a diciembre (noviembre 1.523 filas); MP-02 enero, febrero, marzo y mayo a noviembre;
  el mes de enero falso de MP-02 desapareció.
- Las demás bodegas se releen con el cron diario cuando el código esté desplegado en Vercel.

---

## 2026-12-16 · Totales sobrante/faltante, noviembre de MP-01, meses de MP-02 y fechas de SAP en MP-04

**Solicitud:** totales de sobrante y faltante (positivos y negativos) en "Ajustes del conteo vs ajustes en
SAP" para todas las bodegas; noviembre faltante en MP-01; MP-02 solo mostraba enero; revisar si los
ajustes de SAP de MP-04 quedan con la fecha correcta.

### Cambios

| Tema | Qué se hizo | Archivos |
| --- | --- | --- |
| Totales (todas las bodegas) | El pie de la tabla de ajustes ahora tiene tres filas: **Total sobrante (+)**, **Total faltante (−)** y **Total neto**, para Diferencia, Diferencia valorizada, Cantidad ajustada SAP y Valor ajustado SAP. | `src/components/bodega/tablas.tsx` |
| MP-01 noviembre | El Excel de noviembre está en `General 2026/MP-01,-CT-01,MP-11` (carpeta del enlace compartido). Se agregó esa carpeta a MP-01. | `src/lib/bodegas.ts` |
| MP-02 meses | Causa: MP-02 solo leía `General 2026/MP-02/INVENTARIO MP-02.xlsx` (octubre); como ni el archivo ni la hoja dicen el mes en palabras y la plantilla B no trae fechas, se guardaba como **enero**. Ahora se lee también `MP-02 Importaciones.xlsx` con una hoja por conteo, y la fecha se toma del nombre de la hoja (año deducido del orden de las hojas). | `src/lib/bodegas.ts`, `src/lib/conteos/parse.ts`, `src/app/api/cron/sync-conteos/route.ts` |
| Columnas del Excel | El lector reconoce además "Comentario" (singular), "DOC" y "Valor unidad". Se subió `VERSION_LECTOR` a 3, así que la siguiente sincronización relee todos los archivos (puede tomar más de una ejecución del cron). | `src/lib/conteos/parse.ts`, `sync-conteos/route.ts` |

Verificación: prueba del lector contra los Excel descargados de SharePoint. MP-02 queda con conteos del
27-ene, 26-feb, 27-mar, 28-may, 24-jun, 30-jul, 31-ago, 30-sep, 22-oct y 30-nov de 2026; las hojas de
2025 se descartan. TypeScript y ESLint sin errores.

### Hallazgo: fechas de SAP en MP-04 (no es zona horaria)

- La fecha de los movimientos se guarda tal cual la entrega SAP (fecha del documento, tipo `date`, sin
  conversión de zona horaria). Un desfase horario de Colombia (UTC−5) no puede mover una fecha de
  medianoche al día siguiente.
- En MP-04 (agosto a noviembre), de los artículos marcados AJUSTE SI: 129 se ajustaron en SAP el mismo día
  del conteo, **248 al día siguiente**, 36 tres días después (fin de semana) y 95 no tienen ajuste en SAP
  a ±10 días. Ejemplo: conteo del 22-oct, SAI 101475 del 23-oct.
- Como el comparativo usa el mismo rango para el Excel y para SAP, un artículo contado el 21 que se
  ajustó en SAP el 22 aparece como "Pendiente" hasta que el rango incluye el 22.

### Hallazgo: SAP no se sincroniza desde el 9 de noviembre

- El último movimiento cargado es del **7-nov-2026** (sincronizado el 9-nov). La URL configurada en
  `API_SAP_URL` (túnel `trycloudflare.com`) ya no existe (error ENOTFOUND).
- Mientras no se actualice, ningún tablero muestra ajustes de SAP posteriores al 7-nov.
- Pendiente: URL nueva del túnel → actualizar en Vercel → recuperar del 2026-11-08 a hoy con
  `sync-movimientos?desde=2026-11-08&hasta=<hoy>`. Ver [operación](operacion.md).

### Pendiente

- Desplegar los cambios y correr `sync-conteos` (MP-01 y MP-02 primero).
- Decidir si el comparativo debe buscar el ajuste de SAP unos días después del rango (tolerancia) para
  no marcar "Pendiente" lo que se ajustó al día siguiente.
