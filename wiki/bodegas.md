# Bodegas y fuentes

La configuración vive en `src/lib/bodegas.ts`. Todas las carpetas están en la biblioteca
"Inventarios Cíclicos" del sitio InvCiclicos. Desde octubre de 2026 el equipo sube muchos conteos a
**"Inventario Cíclico - General 2026"**, en una subcarpeta por bodega.

| Tablero | Bodegas SAP | Dónde están los Excel | Formato |
| --- | --- | --- | --- |
| MP-01 Almacén | MP-01, MP-11 | `MP-01 MP-11 Almacen/Almacen 2026` (un archivo por mes) **y** `General 2026/MP-01,-CT-01,MP-11` (noviembre en adelante) | Plantilla A, hoja "Inventario BD" |
| MP-02 Importaciones | MP-02 | `MP-02 Importaciones o Mercancía en transito/MP-02 Importaciones.xlsx` (una hoja por conteo: "27 ENE", "26 FEB", …, "30 NOVI") **y** `General 2026/MP-02/INVENTARIO MP-02.xlsx` (octubre, hoja "Inventario con corte del 22-10") | Plantilla B, una hoja por fecha |
| MP-03, MP-04, MP-05, MP-10 Plantas | la misma | Carpeta de la planta (subcarpeta por mes) y `General 2026/<código>` | Plantilla A, "Datos Inventario" |
| MP-06 Moldes | MP-06 | `Moldes 2026` y `General 2026/MP-06` | Hoja "Inventario ciclico MP-06" (se excluye "INV FIN DE MES") |
| MP-07, MP-08, MP-09, CT-02, PT-03, PT-06, PT-09 | la misma | Carpeta propia y `General 2026/<código>` | Plantilla B |
| MP-12 Muebles CEFI | MP-12 | Carpeta propia y `General 2026/MP-12` | Plantilla A; conceptos también ECA, SCA |
| CEDI | PT-01, PT-02, PT-08 | `PT-01-02-08 Cedi/Cedi 2026`, un libro con una hoja por mes ("INVENTARIO JUL 2026") | Plantilla A |
| FHM, FHC, FHB (FPK Home) | PT-10/CN-01, PT-11/CN-03, PT-12/PT-13 | Carpeta propia y `General 2026/<código>`; se separa Disponible y Exhibición por la ruta | Plantilla A |
| PT-04, PT-07 | la misma | Bitácoras leídas en vivo (no se sincronizan) | — |

## MP-02: libro con una hoja por conteo

`MP-02 Importaciones.xlsx` acumula conteos desde julio de 2025 y las hojas no dicen el año. El lector:

1. Toma solo las hojas visibles con estructura de conteo y una fecha en el nombre ("27 ENE", "29 AGOST",
   "30 NOVI", "corte del 22-10").
2. Asigna el año recorriendo las hojas desde la última hacia atrás: la última es del año de la última
   modificación del archivo; cada vez que la fecha "sube" (p. ej. de "27 ENE" a "30 NOV") se pasa al año
   anterior.
3. Solo sincroniza las de 2026, con la fecha de la hoja como fecha de conteo.

Las hojas "Enero", "Febrero", "Abril", "Mayo", "MP-02 Junio 30" y "hoja 1" son cortes de stock sin
columna de conteo y no se leen. Por eso **abril de 2026 no aparece** en MP-02.

Si el equipo agrega una hoja nueva debe nombrarla con día y mes ("31 DIC") y ponerla al final del libro.

## Conceptos de ajuste de SAP

Por defecto EAI (entrada) y SAI (salida). Además: MP-12 ECA y SCA; CEDI SCA; PT-03 EOA y SOA. También
cuentan los conceptos que anote el Excel en la columna Concepto.
