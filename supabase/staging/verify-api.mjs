// Pruebas de API/Auth/RLS contra Supabase staging (PostgREST + GoTrue).
// Uso (desde supabase/tests):
//   node ../staging/verify-api.mjs
//
// Usa entorno proporcionado o STAGING_ENV_FILE explícito y valida Staging.
// No imprime tokens ni claves.
import { assertStagingTarget, requireEnv } from './lib/staging-env.mjs';

const target = assertStagingTarget({ requireDatabase: false });
requireEnv('SUPABASE_ANON_KEY', 'SUPABASE_SERVICE_ROLE_KEY', 'STAGING_USER_PASSWORD');
const URL = target.apiUrl.replace(/\/$/, '');
const ANON = process.env.SUPABASE_ANON_KEY;
const SERVICE = process.env.SUPABASE_SERVICE_ROLE_KEY;
const PASSWORD = process.env.STAGING_USER_PASSWORD;

const results = [];
function check(name, ok, detail) {
  results.push({ name, ok, detail });
  console.log((ok ? 'PASS ' : 'FAIL ') + name + (detail ? ' -> ' + detail : ''));
}

async function login(email, password) {
  const res = await fetch(URL + '/auth/v1/token?grant_type=password', {
    method: 'POST',
    redirect: 'error',
    headers: { apikey: ANON, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password }),
  });
  const body = await res.json().catch(() => ({}));
  return {
    status: res.status,
    access: body.access_token,
    refresh: body.refresh_token,
    user: body.user,
    error: body.error_description || body.msg || body.error,
  };
}

async function authUser(access) {
  const res = await fetch(URL + '/auth/v1/user', {
    redirect: 'error',
    headers: { apikey: ANON, Authorization: 'Bearer ' + access },
  });
  return { status: res.status, body: await res.json().catch(() => ({})) };
}

async function refreshSession(refreshToken) {
  const res = await fetch(URL + '/auth/v1/token?grant_type=refresh_token', {
    method: 'POST',
    redirect: 'error',
    headers: { apikey: ANON, 'Content-Type': 'application/json' },
    body: JSON.stringify({ refresh_token: refreshToken }),
  });
  const body = await res.json().catch(() => ({}));
  return { status: res.status, access: body.access_token, error: body.error_description || body.msg };
}

async function logout(access) {
  const res = await fetch(URL + '/auth/v1/logout', {
    method: 'POST',
    redirect: 'error',
    headers: { apikey: ANON, Authorization: 'Bearer ' + access },
  });
  return res.status;
}

async function rest(path, token, init = {}) {
  // Con las claves nuevas, la secret key debe ir también en apikey.
  const apikey = token === SERVICE ? SERVICE : ANON;
  const res = await fetch(URL + '/rest/v1/' + path, {
    ...init,
    redirect: 'error',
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

// La asignación se lee con el propio usuario (la política permite su fila),
// pero el catálogo de roles exige settings.read. Para el usuario restringido
// (sin settings.read) se resuelve el catálogo con service_role: sus permisos
// reales se comprueban por comportamiento RLS más abajo.
async function rolesFor(profileId, token, catalogToken = token) {
  const pr = await rows('profile_roles?select=role_id&profile_id=eq.' + profileId, token);
  if (pr.status !== 200 || !Array.isArray(pr.body) || pr.body.length === 0) {
    return { codes: [], codesFromPermissions: [] };
  }
  const ids = pr.body.map((r) => r.role_id);
  const roles = await rows('roles?select=code&id=in.(' + ids.join(',') + ')', catalogToken);
  const codes = Array.isArray(roles.body) ? roles.body.map((r) => r.code) : [];
  const rp = await rows('role_permissions?select=permission_id&role_id=in.(' + ids.join(',') + ')', catalogToken);
  const permissionIds = Array.isArray(rp.body) ? rp.body.map((r) => r.permission_id) : [];
  const perms = permissionIds.length
    ? await rows('permissions?select=code&id=in.(' + permissionIds.join(',') + ')', catalogToken)
    : { body: [] };
  const codesFromPermissions = Array.isArray(perms.body) ? perms.body.map((p) => p.code) : [];
  return { codes, codesFromPermissions };
}

const ORG_A = '11111111-1111-4111-8111-111111111111';
const BRANCH_A1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
const GERENTE_ID = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc5';
const RESTRINGIDO_ID = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc6';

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
const sessions = {};
for (const [email, label] of emails) {
  const r = await login(email, PASSWORD);
  check('Login ' + label, r.status === 200 && !!r.access, 'status=' + r.status + (r.error ? ' ' + r.error : ''));
  if (r.access) sessions[label] = r;
}

// 2) Perfil, roles y permisos reales
const me = await authUser(sessions['gerente lectura'].access);
check('Gerente: /auth/v1/user devuelve su email', me.status === 200 && me.body.email === 'gerente.lectura@amalfi.demo', 'status=' + me.status);

const gerProfile = await rows('profiles?select=id,display_name&id=eq.' + GERENTE_ID, sessions['gerente lectura'].access);
check('Gerente: perfil ligado al usuario', gerProfile.status === 200 && gerProfile.n === 1, 'status=' + gerProfile.status + ' n=' + gerProfile.n);

const gerRoles = await rolesFor(GERENTE_ID, sessions['gerente lectura'].access);
check('Gerente: rol gerente_lectura', gerRoles.codes.includes('gerente_lectura'), 'roles=' + gerRoles.codes.join(','));
const gerAllRead = gerRoles.codesFromPermissions.length === 12 && gerRoles.codesFromPermissions.every((c) => c.endsWith('.read'));
check('Gerente: 12 permisos, todos *.read', gerAllRead, 'n=' + gerRoles.codesFromPermissions.length + ' perms=' + gerRoles.codesFromPermissions.join(','));

const resProfile = await rows('profiles?select=id&id=eq.' + RESTRINGIDO_ID, sessions['restringido'].access);
check('Restringido: perfil ligado al usuario', resProfile.status === 200 && resProfile.n === 1, 'status=' + resProfile.status + ' n=' + resProfile.n);
const resRoles = await rolesFor(RESTRINGIDO_ID, sessions['restringido'].access, SERVICE);
const resExpected = ['catalog.read', 'org.read', 'sales.read'];
const resPermissions = [...resRoles.codesFromPermissions].sort().join(',');
check('Restringido: rol consulta_restringida', resRoles.codes.includes('consulta_restringida'), 'roles=' + resRoles.codes.join(','));
check('Restringido: permisos mínimos esperados', resPermissions === resExpected.join(','), 'perms=' + resPermissions);

// 3) Lecturas autorizadas
const adminSales = await rows('sales?select=id,branch_id&order=sale_number', sessions['admin'].access);
check('Admin lee 5 ventas', adminSales.status === 200 && adminSales.n === 5, 'status=' + adminSales.status + ' n=' + adminSales.n);

const gerSales = await rows('sales?select=id,branch_id', sessions['gerente lectura'].access);
check('Gerente lectura ve ambas sucursales (5)', gerSales.status === 200 && gerSales.n === 5, 'status=' + gerSales.status + ' n=' + gerSales.n);

const resSales = await rows('sales?select=id,branch_id', sessions['restringido'].access);
const resOnlyA1 = Array.isArray(resSales.body) && resSales.body.every((r) => r.branch_id === BRANCH_A1);
check('Restringido solo ve sucursal A1 (4)', resSales.status === 200 && resSales.n === 4 && resOnlyA1, 'status=' + resSales.status + ' n=' + resSales.n);

const gerCash = await rows('cash_sessions?select=id,status', sessions['gerente lectura'].access);
check('Gerente lectura ve caja (cash.read)', gerCash.status === 200 && gerCash.n === 1, 'status=' + gerCash.status + ' n=' + gerCash.n);

const gerAudit = await rows('audit_logs?select=id,action&limit=5', sessions['gerente lectura'].access);
check('Gerente lectura ve auditoría (audit.read)', gerAudit.status === 200 && gerAudit.n >= 2, 'status=' + gerAudit.status + ' n=' + gerAudit.n);

const resCash = await rows('cash_sessions?select=id,status', sessions['restringido'].access);
check('Restringido NO ve caja (sin cash.read)', resCash.status === 200 && resCash.n === 0, 'status=' + resCash.status + ' n=' + resCash.n);

// 4) Aislamiento entre organizaciones
const otherOrg = await rows('sales?select=id&organization_id=eq.' + ORG_A, sessions['admin ajeno'].access);
check('Admin de otra org no ve ventas de Café Amalfi', otherOrg.status === 200 && otherOrg.n === 0, 'status=' + otherOrg.status + ' n=' + otherOrg.n);

// 5) Escrituras: solo por RPC autorizado (sin políticas de INSERT/UPDATE)
const write = await rest('products', sessions['gerente lectura'].access, {
  method: 'POST',
  body: JSON.stringify({
    organization_id: ORG_A, sku: 'HACK', name: 'Intento', base_currency: 'USD', price_minor: 1,
  }),
});
check('Gerente lectura NO puede insertar producto', [401, 403].includes(write.status), 'status=' + write.status);

// El RPC existe y está expuesto: se invoca con su firma real (p_payload jsonb).
// La denegación debe ser de permiso (403/FORBIDDEN), no un 404 de "no encontrado".
const rpcWrite = await rest('rpc/rpc_adjust_inventory', sessions['gerente lectura'].access, {
  method: 'POST',
  body: JSON.stringify({ p_payload: {} }),
});
const rpcDenied =
  rpcWrite.status === 403 ||
  rpcWrite.body?.hint === 'FORBIDDEN' ||
  /FORBIDDEN/i.test(String(rpcWrite.body?.message || ''));
check(
  'Gerente lectura NO puede ejecutar RPC de inventario (permiso)',
  rpcDenied,
  'status=' + rpcWrite.status + ' hint=' + (rpcWrite.body?.hint || ''),
);

const anonRead = await fetch(URL + '/rest/v1/sales?select=id', {
  redirect: 'error',
  headers: { apikey: ANON, Authorization: 'Bearer ' + ANON },
});
check('Anon NO lee ventas', [401, 403].includes(anonRead.status), 'status=' + anonRead.status);

const svcSales = await rows('sales?select=id', SERVICE);
check('service_role lee 5 ventas', svcSales.status === 200 && svcSales.n === 5, 'status=' + svcSales.status + ' n=' + svcSales.n);

// 6) Renovación y cierre de sesión
const refreshed = await refreshSession(sessions['gerente lectura'].refresh);
check('Refresh token renueva la sesión', refreshed.status === 200 && !!refreshed.access, 'status=' + refreshed.status);

if (refreshed.access) {
  const afterRefresh = await rows('sales?select=id', refreshed.access);
  check('Token renovado sigue leyendo ventas', afterRefresh.status === 200 && afterRefresh.n === 5, 'status=' + afterRefresh.status + ' n=' + afterRefresh.n);
}

const logoutStatus = await logout(sessions['restringido'].access);
check('Logout cierra la sesión', logoutStatus === 204, 'status=' + logoutStatus);

const afterLogout = await refreshSession(sessions['restringido'].refresh);
check('Refresh tras logout se rechaza', afterLogout.status === 400 || afterLogout.status === 401, 'status=' + afterLogout.status);

const invalid = await authUser('token-invalido');
// GoTrue devuelve 403 para tokens no válidos; se acepta 401 por compatibilidad.
check('Token inválido se rechaza', [401, 403].includes(invalid.status), 'status=' + invalid.status);

const failed = results.filter((r) => !r.ok);
console.log('\nResumen: ' + (results.length - failed.length) + '/' + results.length + ' OK');
if (failed.length) {
  console.log('Fallidas: ' + failed.map((f) => f.name).join(' | '));
  process.exitCode = 1;
}
