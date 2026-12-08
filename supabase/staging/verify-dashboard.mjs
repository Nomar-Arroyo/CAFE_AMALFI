// Contrato de datos del dashboard móvil (solo lectura) contra staging.
// Uso: node ../staging/verify-dashboard.mjs
//
// Contrato explícito:
// - Periodo: día calendario UTC [inicio, fin) — DASHBOARD_TZ no se usa aún.
// - Ventas: solo status='paid'; totales agrupados por total_currency.
// - Sucursal: filtro opcional por branch_id.
// - Paginación: limit/offset con orden estable.
import { assertStagingTarget, requireEnv } from './lib/staging-env.mjs';

const target = assertStagingTarget();
requireEnv('SUPABASE_ANON_KEY', 'STAGING_USER_PASSWORD');
const URL = target.apiUrl.replace(/\/$/, '');
const ANON = process.env.SUPABASE_ANON_KEY;
const PASSWORD = process.env.STAGING_USER_PASSWORD;
const BRANCH_A1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';

const results = [];
function check(name, ok, detail) {
  results.push({ name, ok });
  console.log((ok ? 'PASS ' : 'FAIL ') + name + (detail ? ' -> ' + detail : ''));
}

const auth = await fetch(URL + '/auth/v1/token?grant_type=password', {
  method: 'POST',
  headers: { apikey: ANON, 'Content-Type': 'application/json' },
  body: JSON.stringify({ email: 'gerente.lectura@amalfi.demo', password: PASSWORD }),
});
const session = await auth.json();
if (!session.access_token) throw new Error('No se pudo iniciar sesión: ' + (session.msg || session.error));
const token = session.access_token;

async function get(path, params = {}) {
  const qs = new URLSearchParams(params).toString();
  const res = await fetch(URL + '/rest/v1/' + path + (qs ? '?' + qs : ''), {
    headers: { apikey: ANON, Authorization: 'Bearer ' + token },
  });
  const body = await res.text();
  let rows = [];
  try { rows = JSON.parse(body); } catch {}
  return { status: res.status, rows };
}

// Periodo del día en UTC: [00:00, 24:00)
const now = new Date();
const start = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
const end = new Date(start.getTime() + 24 * 60 * 60 * 1000);
const period = { created_at: 'gte.' + start.toISOString() };
const periodEnd = { created_at: 'lt.' + end.toISOString() };

// 1) Ventas del día agrupadas por moneda
const sales = await get('sales', {
  select: 'id,total_minor,total_currency,status,created_at,branch_id',
  ...period,
  ...periodEnd,
  order: 'created_at.asc',
  limit: '100',
});
const paid = sales.rows.filter((s) => s.status === 'paid');
const byCurrency = {};
for (const sale of paid) {
  const cur = sale.total_currency;
  byCurrency[cur] ??= { count: 0, total: 0 };
  byCurrency[cur].count += 1;
  byCurrency[cur].total += Number(sale.total_minor);
}
const onlyUsd = Object.keys(byCurrency).sort().join(',') === 'USD';
const usdOk = byCurrency.USD?.count === 4 && byCurrency.USD?.total === 2050;
check('Dashboard: ventas del día por moneda', sales.status === 200 && onlyUsd && usdOk, 'paid=' + paid.length + ' ' + JSON.stringify(byCurrency));
check('Dashboard: venta anulada excluida del total', sales.rows.some((s) => s.status === 'voided') && !paid.some((s) => s.status === 'voided'), 'filas=' + sales.rows.length);

// 2) Filtro por sucursal (A1: 3 pagadas, 1700 USD)
const branchSales = await get('sales', {
  select: 'id,total_minor,total_currency,status',
  branch_id: 'eq.' + BRANCH_A1,
  ...period,
  ...periodEnd,
});
const branchPaid = branchSales.rows.filter((s) => s.status === 'paid');
const branchTotal = branchPaid.reduce((a, s) => a + Number(s.total_minor), 0);
check('Dashboard: filtro por sucursal A1', branchSales.status === 200 && branchPaid.length === 3 && branchTotal === 1700, 'paid=' + branchPaid.length + ' total=' + branchTotal);

// 3) Paginación estable (2 + 2)
const page1 = await get('sales', { select: 'id', ...period, ...periodEnd, order: 'id.asc', limit: '2', offset: '0' });
const page2 = await get('sales', { select: 'id', ...period, ...periodEnd, order: 'id.asc', limit: '2', offset: '2' });
const pageIds = new Set([...(page1.rows || []), ...(page2.rows || [])].map((r) => r.id));
const pagesOk = page1.status === 200 && page2.status === 200 && page1.rows.length === 2 && page2.rows.length === 2 && pageIds.size === 4;
check('Dashboard: paginación limit/offset', pagesOk, 'ids=' + pageIds.size);

// 4) Caja abierta
const cash = await get('cash_sessions', { select: 'id,status,opened_at', status: 'eq.OPEN' });
check('Dashboard: caja abierta', cash.status === 200 && cash.rows.length === 1, 'n=' + cash.rows.length);

// 5) Producción pendiente con sus líneas
const prod = await get('production_orders', {
  select: 'id,station,status,production_order_items(id)',
  status: 'in.(PENDING,PREPARING)',
});
const stations = [...new Set(prod.rows.map((p) => p.station))].sort().join(',');
const lineCount = prod.rows.reduce((a, p) => a + (p.production_order_items?.length || 0), 0);
check('Dashboard: producción pendiente con líneas', prod.status === 200 && prod.rows.length === 2 && stations === 'BAR,KITCHEN' && lineCount === 2, 'n=' + prod.rows.length + ' stations=' + stations + ' lineas=' + lineCount);

// 6) Inventario (existencias)
const inv = await get('inventory_balances', { select: 'variant_id,quantity_minor,reserved_minor' });
check('Dashboard: inventario', inv.status === 200 && inv.rows.length >= 3, 'n=' + inv.rows.length);

// 7) Auditoría reciente
const audit = await get('audit_logs', {
  select: 'id,action,occurred_at',
  order: 'occurred_at.desc',
  limit: '5',
});
check('Dashboard: auditoría reciente', audit.status === 200 && audit.rows.length >= 2, 'n=' + audit.rows.length);

const failed = results.filter((r) => !r.ok);
console.log('\nResumen dashboard: ' + (results.length - failed.length) + '/' + results.length + ' OK');
if (failed.length) process.exitCode = 1;
