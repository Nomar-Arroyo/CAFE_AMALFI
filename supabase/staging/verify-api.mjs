// Pruebas de API/Auth/RLS contra Supabase staging (PostgREST + GoTrue).
// Uso (desde supabase/tests para heredar la config local):
//   node ../staging/verify-api.mjs
//
// Variables de entorno: SUPABASE_URL, SUPABASE_ANON_KEY,
// SUPABASE_SERVICE_ROLE_KEY, STAGING_USER_PASSWORD.
// No imprime tokens ni claves.
const URL = process.env.SUPABASE_URL;
const ANON = process.env.SUPABASE_ANON_KEY;
const SERVICE = process.env.SUPABASE_SERVICE_ROLE_KEY;
const PASSWORD = process.env.STAGING_USER_PASSWORD;

for (const [k, v] of Object.entries({ SUPABASE_URL: URL, SUPABASE_ANON_KEY: ANON, SUPABASE_SERVICE_ROLE_KEY: SERVICE, STAGING_USER_PASSWORD: PASSWORD })) {
  if (!v) throw new Error('Falta ' + k);
}

const results = [];
function check(name, ok, detail) {
  results.push({ name, ok, detail });
  console.log((ok ? 'PASS ' : 'FAIL ') + name + (detail ? ' -> ' + detail : ''));
}

async function login(email, password) {
  const res = await fetch(URL + '/auth/v1/token?grant_type=password', {
    method: 'POST',
    headers: { apikey: ANON, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password }),
  });
  const body = await res.json().catch(() => ({}));
  return { status: res.status, token: body.access_token, error: body.error_description || body.msg || body.error };
}

async function rest(path, token, init = {}) {
  // Con las claves nuevas de Supabase, la secret key debe ir también en apikey.
  const apikey = token === SERVICE ? SERVICE : ANON;
  const res = await fetch(URL + '/rest/v1/' + path, {
    ...init,
    headers: {
      apikey,
      Authorization: 'Bearer ' + token,
      'Content-Type': 'application/json',
      ...(init.headers || {}),
    },
  });
  const text = await res.text();
  let body;
  try { body = JSON.parse(text); } catch { body = text; }
  return { status: res.status, body };
}

async function rows(path, token) {
  const r = await rest(path, token);
  return { status: r.status, n: Array.isArray(r.body) ? r.body.length : -1, body: r.body };
}

const ORG_A = '11111111-1111-4111-8111-111111111111';
const BRANCH_A1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';

// 1) Login
const bad = await login('admin@amalfi.demo', 'contraseña-incorrecta');
check('Login con contraseña incorrecta se rechaza', bad.status >= 400, 'status=' + bad.status);

const emails = [
  ['admin@amalfi.demo', 'admin'],
  ['cajero@amalfi.demo', 'cajero'],
  ['cocina@amalfi.demo', 'cocina'],
  ['mesonero@amalfi.demo', 'mesonero'],
  ['admin@ajena.demo', 'admin ajeno'],
  ['gerente.lectura@amalfi.demo', 'gerente lectura'],
  ['restringido@amalfi.demo', 'restringido'],
];
const tokens = {};
for (const [email, label] of emails) {
  const r = await login(email, PASSWORD);
  check('Login ' + label, r.status === 200 && !!r.token, 'status=' + r.status + (r.error ? ' ' + r.error : ''));
  if (r.token) tokens[label] = r.token;
}

// 2) Lecturas autorizadas
const adminSales = await rows('sales?select=id,branch_id&order=sale_number', tokens['admin']);
check('Admin lee 5 ventas', adminSales.status === 200 && adminSales.n === 5, 'status=' + adminSales.status + ' n=' + adminSales.n);

const gerSales = await rows('sales?select=id,branch_id', tokens['gerente lectura']);
check('Gerente lectura ve ambas sucursales (5)', gerSales.status === 200 && gerSales.n === 5, 'status=' + gerSales.status + ' n=' + gerSales.n);

const resSales = await rows('sales?select=id,branch_id', tokens['restringido']);
const resOnlyA1 = Array.isArray(resSales.body) && resSales.body.every((r) => r.branch_id === BRANCH_A1);
check('Restringido solo ve sucursal A1 (4)', resSales.status === 200 && resSales.n === 4 && resOnlyA1, 'status=' + resSales.status + ' n=' + resSales.n);

const gerCash = await rows('cash_sessions?select=id,status', tokens['gerente lectura']);
check('Gerente lectura ve caja (cash.read)', gerCash.status === 200 && gerCash.n === 1, 'status=' + gerCash.status + ' n=' + gerCash.n);

const resCash = await rows('cash_sessions?select=id,status', tokens['restringido']);
check('Restringido NO ve caja (sin cash.read)', resCash.status === 200 && resCash.n === 0, 'status=' + resCash.status + ' n=' + resCash.n);

// 3) Aislamiento entre organizaciones
const otherOrg = await rows('sales?select=id&organization_id=eq.' + ORG_A, tokens['admin ajeno']);
check('Admin de otra org no ve ventas de Café Amalfi', otherOrg.status === 200 && otherOrg.n === 0, 'status=' + otherOrg.status + ' n=' + otherOrg.n);

// 4) Escrituras: solo por RPC (sin políticas de INSERT/UPDATE)
const write = await rest('products', tokens['gerente lectura'], {
  method: 'POST',
  body: JSON.stringify({
    organization_id: ORG_A, sku: 'HACK', name: 'Intento', base_currency: 'USD', price_minor: 1,
  }),
});
check('Gerente lectura NO puede insertar producto', [401, 403].includes(write.status), 'status=' + write.status);

const anonRead = await fetch(URL + '/rest/v1/sales?select=id', {
  headers: { apikey: ANON, Authorization: 'Bearer ' + ANON },
});
check('Anon NO lee ventas', [401, 403].includes(anonRead.status), 'status=' + anonRead.status);

// 5) service_role sí puede leer todo
const svcSales = await rows('sales?select=id', SERVICE);
check('service_role lee 5 ventas', svcSales.status === 200 && svcSales.n === 5, 'status=' + svcSales.status + ' n=' + svcSales.n);

const failed = results.filter((r) => !r.ok);
console.log('\nResumen: ' + (results.length - failed.length) + '/' + results.length + ' OK');
if (failed.length) {
  console.log('Fallidas: ' + failed.map((f) => f.name).join(' | '));
  process.exitCode = 1;
}
