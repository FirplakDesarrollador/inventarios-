# Wiki · Tablero de Inventarios Cíclicos (Firplak)

Memoria del proyecto: cómo funciona la app, de dónde salen los datos de cada bodega, cómo se opera y la
bitácora de todo lo que se ha cambiado. Se actualiza en cada cambio.

| Página | Qué tiene |
| --- | --- |
| [Arquitectura](arquitectura.md) | Fuentes (SharePoint, SAP), sincronizaciones, base de datos y pantallas |
| [Bodegas y fuentes](bodegas.md) | Carpeta y formato del Excel de cada bodega, conceptos de ajuste de SAP |
| [Operación](operacion.md) | Sincronizar a mano, cambiar la URL del túnel de SAP, agregar una carpeta, problemas conocidos |
| [Bitácora](bitacora.md) | Registro por fecha de cada cambio, solicitud y hallazgo |

## Cómo mantenerla

- Cada cambio en la app agrega una entrada en [bitacora.md](bitacora.md): fecha, quién lo pidió, qué se
  cambió, archivos tocados, cómo se verificó y qué queda pendiente.
- Si el cambio altera cómo funciona algo (una carpeta nueva, una columna nueva del Excel, un concepto de
  SAP), también se actualiza la página correspondiente.
- La app solo **lee** SAP (a través de la API interna). Nada en esta wiki autoriza escribir en SAP: los
  ajustes los registra Contabilidad.
