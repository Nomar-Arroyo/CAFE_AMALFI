// Contrato de datos del dashboard móvil (solo lectura) contra staging.
// Uso: node ../staging/verify-dashboard.mjs
// Requiere: SUPABASE_URL, SUPABASE_ANON_KEY, STAGING_USER_PASSWORD.
const URL = process.env.SUPABASE_URL;
const ANON = process.env.SUPABASE_ANON_KEY;
const PASSWORD = process.env.STAGING_USER_PASSWORD;
for (const [k, v] of Object.entries({ SUPABASE_URL: URL, SUPABASE_ANON_KEY: ANON, STAGING_USER_PASSWORD: PASSWORD })) {
  if (!v) throw new Error('Falta ' + k);
}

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

// 1) Ventas del día
const today = new Date().toISOString().slice(0, 10) + 'T00:00:00';
const sales = await get('sales', {
  select: 'id,total_minor,status,created_at',
  created_at: 'gte.' + today,
});
const paid = sales.rows.filter((s) => s.status === 'paid');
const total = paid.reduce((a, s) => a + Number(s.total_minor), 0);
check('Dashboard: ventas del día', sales.status === 200 && paid.length === 4 && total === 2050, 'paid=' + paid.length + ' total=' + total);

// 2) Caja abierta
const cash = await get('cash_sessions', { select: 'id,status,opened_at', status: 'eq.OPEN' });
check('Dashboard: caja abierta', cash.status === 200 && cash.rows.length === 1, 'n=' + cash.rows.length);

// 3) Producción pendiente
const prod = await get('production_orders', {
  select: 'id,station,status',
  status: 'in.(PENDING,PREPARING)',
});
const stations = [...new Set(prod.rows.map((p) => p.station))].sort().join(',');
check('Dashboard: producción pendiente', prod.status === 200 && prod.rows.length === 2 && stations === 'BAR,KITCHEN', 'n=' + prod.rows.length + ' stations=' + stations);

// 4) Inventario (existencias)
const inv = await get('inventory_balances', { select: 'variant_id,quantity_minor,reserved_minor' });
check('Dashboard: inventario', inv.status === 200 && inv.rows.length >= 3, 'n=' + inv.rows.length);

// 5) Auditoría reciente
const audit = await get('audit_logs', {
  select: 'id,action,occurred_at',
  order: 'occurred_at.desc',
  limit: '5',
});
check('Dashboard: auditoría reciente', audit.status === 200 && audit.rows.length >= 2, 'n=' + audit.rows.length);

const failed = results.filter((r) => !r.ok);
console.log('\nResumen dashboard: ' + (results.length - failed.length) + '/' + results.length + ' OK');
if (failed.length) process.exitCode = 1;
