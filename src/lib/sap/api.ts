// Cliente de la Reporting API de Firplak (repositorio firplak-reporting-api), igual que en Estados Financieros.
// La API lee Planos_Symphony; las tablas las llenan los jobs del SQL Server Agent desde SAP. Solo corre en el
// servidor: el token nunca llega al navegador.

export type MovimientoApi = {
  type: "E" | "S";
  docEntry: number;
  lineNum: number;
  docNum: number;
  date: string;
  warehouse: string;
  itemCode: string;
  itemDescription: string | null;
  quantity: number;
  unit: string | null;
  stockPrice: number | null;
  lineTotal: number | null;
  concept: string | null;
  consolidatedConcept: string | null;
  costCenter: string | null;
  priceList: string | null;
  user: string | null;
  reference: string | null;
  comments: string | null;
};

type PaginaApi<T> = {
  rows: T[];
  pagination: { page: number; pageSize: number; total: number; totalPages: number };
  loadedAt: string | null;
};

async function apiGet<T>(path: string, params: Record<string, string | number>, timeoutMs = 60000): Promise<T> {
  const base = process.env.REPORTING_API_URL?.trim().replace(/\/+$/, "");
  const token = process.env.REPORTING_API_TOKEN?.trim();
  if (!base || !token) throw new Error("Faltan REPORTING_API_URL o REPORTING_API_TOKEN en el entorno");

  const url = new URL(base + path);
  for (const [key, value] of Object.entries(params)) url.searchParams.set(key, String(value));

  const res = await fetch(url, {
    headers: { Authorization: `Bearer ${token}` },
    signal: AbortSignal.timeout(timeoutMs),
    cache: "no-store",
  });
  if (!res.ok) {
    // Sin el cuerpo completo: la API ya responde sin detalles internos.
    const body = await res.text().catch(() => "");
    throw new Error(`Reporting API ${res.status} en ${path}: ${body.slice(0, 200)}`);
  }
  return res.json() as Promise<T>;
}

const PAGE_SIZE = 1000;

// Entradas y salidas de mercancía entre dos fechas (AAAA-MM-DD, inclusivas), página por página.
// onPagina recibe cada página para guardarla sin juntar todo en memoria.
export async function recorrerMovimientos(
  desde: string,
  hasta: string,
  onPagina: (filas: MovimientoApi[]) => Promise<void>,
) {
  let page = 1;
  let total = 0;
  let loadedAt: string | null = null;
  for (;;) {
    let res: PaginaApi<MovimientoApi>;
    try {
      res = await apiGet<PaginaApi<MovimientoApi>>("/api/v1/movimientos-mercancia", {
        fechaDesde: desde,
        fechaHasta: hasta,
        page,
        pageSize: PAGE_SIZE,
      });
    } catch {
      // Un reintento: los fallos de la API suelen ser momentáneos.
      res = await apiGet<PaginaApi<MovimientoApi>>("/api/v1/movimientos-mercancia", {
        fechaDesde: desde,
        fechaHasta: hasta,
        page,
        pageSize: PAGE_SIZE,
      });
    }
    loadedAt = res.loadedAt;
    total = res.pagination.total;
    if (res.rows.length) await onPagina(res.rows);
    if (page >= res.pagination.totalPages || res.rows.length === 0) break;
    page++;
  }
  return { total, paginas: page, loadedAt };
}
