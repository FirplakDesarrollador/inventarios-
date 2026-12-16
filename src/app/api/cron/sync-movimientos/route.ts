import { NextResponse } from "next/server";
import { createAdminClient } from "@/lib/supabase/server";
import { recorrerMovimientos, type MovimientoApi } from "@/lib/sap/api";

// Por defecto se re-sincronizan los últimos días para recoger documentos contabilizados con fecha atrasada.
const DIAS_POR_DEFECTO = 7;
// Límite de la Reporting API por consulta.
const MAX_DIAS = 400;

export const maxDuration = 300;

function toIsoDate(d: Date) {
  return d.toISOString().slice(0, 10);
}

function addDays(isoDate: string, days: number) {
  const d = new Date(`${isoDate}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return toIsoDate(d);
}

function diasEntre(desde: string, hasta: string) {
  return (Date.parse(`${hasta}T00:00:00Z`) - Date.parse(`${desde}T00:00:00Z`)) / 86_400_000 + 1;
}

function mapRow(r: MovimientoApi, sincronizadoEn: string) {
  return {
    tipo: r.type,
    doc_entry: r.docEntry,
    line_num: r.lineNum,
    doc_num: r.docNum,
    fecha: r.date.slice(0, 10),
    bodega: r.warehouse.trim(),
    item_code: r.itemCode.trim(),
    descripcion: r.itemDescription,
    cantidad: r.quantity,
    unidad: r.unit,
    precio_inventario: r.stockPrice,
    total_linea: r.lineTotal,
    concepto: r.concept,
    concepto_consolidado: r.consolidatedConcept,
    centro_costos: r.costCenter,
    lista_precios: r.priceList,
    usuario: r.user,
    referencia: r.reference,
    comentarios: r.comments,
    sincronizado_en: sincronizadoEn,
  };
}

// Sincroniza entradas/salidas de mercancía de SAP (vía Reporting API, tabla Informe_movimientos_mercancia de
// Planos_Symphony) a "Inventarios".movimientos_mercancia.
// Parámetros opcionales: ?desde=AAAA-MM-DD&hasta=AAAA-MM-DD (por defecto, los últimos 7 días) y ?dry=1.
export async function GET(request: Request) {
  const authHeader = request.headers.get("authorization");
  const secret = process.env.CRON_SECRET;
  if (!secret || authHeader !== `Bearer ${secret}`) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const startTime = Date.now();
  const { searchParams } = new URL(request.url);
  const hoy = toIsoDate(new Date());
  const hasta = searchParams.get("hasta") ?? hoy;
  const desde = searchParams.get("desde") ?? addDays(hasta, -(DIAS_POR_DEFECTO - 1));
  const dry = searchParams.get("dry") === "1";

  if (!/^\d{4}-\d{2}-\d{2}$/.test(desde) || !/^\d{4}-\d{2}-\d{2}$/.test(hasta) || desde > hasta) {
    return NextResponse.json({ error: "Rango de fechas inválido (AAAA-MM-DD, desde <= hasta)" }, { status: 400 });
  }
  if (diasEntre(desde, hasta) > MAX_DIAS) {
    return NextResponse.json({ error: `El rango no puede superar ${MAX_DIAS} días` }, { status: 400 });
  }

  const supabase = createAdminClient();
  const sincronizadoEn = new Date().toISOString();
  const errores: string[] = [];
  let recibidas = 0;
  let upserted = 0;

  try {
    const { total, paginas, loadedAt } = await recorrerMovimientos(desde, hasta, async (filas) => {
      recibidas += filas.length;
      if (dry) return;
      const { error } = await supabase
        .schema("Inventarios")
        .from("movimientos_mercancia")
        .upsert(filas.map((f) => mapRow(f, sincronizadoEn)), { onConflict: "tipo,doc_entry,line_num" });
      if (error) {
        console.error(`[sync-movimientos] Error en upsert (${recibidas} filas leídas):`, error.message);
        errores.push(error.message);
      } else {
        upserted += filas.length;
      }
    });

    const result = {
      success: errores.length === 0,
      desde,
      hasta,
      dry,
      total_api: total,
      recibidas,
      upserted,
      paginas,
      // Hora de la última carga de SAP a Planos_Symphony (job del SQL Server Agent).
      cargado_en_api: loadedAt,
      errores: errores.slice(0, 5),
      elapsed_seconds: ((Date.now() - startTime) / 1000).toFixed(1),
    };
    console.log("[sync-movimientos] Completado:", JSON.stringify(result));

    return NextResponse.json(result, { status: errores.length ? 500 : 200 });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    console.error("[sync-movimientos] Error:", message);
    return NextResponse.json({ success: false, error: message, recibidas, upserted }, { status: 500 });
  }
}
