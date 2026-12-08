// Prepara los usuarios de Auth (Admin API) y aplica los SQL de staging.
//
// Uso, desde supabase/tests:
//   node ../staging/apply-staging.mjs ../seed/demo.sql 01_roles_readonly.sql
//   node ../staging/apply-staging.mjs 02_synthetic_tx.sql
//   node ../staging/apply-staging.mjs 00_reset_tx.sql --allow-reset
//
// Carga automáticamente ../../../.env.supabase.test (raíz del worktree) y
// aborta si el destino no es el staging canónico. No imprime contraseñas,
// tokens ni la cadena de conexión.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import {
  assertStagingTarget,
  loadStagingEnv,
  pgConfig,
  requireEnv,
} from './lib/staging-env.mjs';

const require = createRequire(fileURLToPath(new URL('../tests/package.json', import.meta.url)));
const pg = require('pg');

const USERS = [
  ['cccccccc-cccc-4ccc-8ccc-ccccccccccc1', 'admin@amalfi.demo', 'Admin Demo'],
  ['cccccccc-cccc-4ccc-8ccc-ccccccccccc2', 'cajero@amalfi.demo', 'Cajero Demo'],
  ['cccccccc-cccc-4ccc-8ccc-ccccccccccc3', 'cocina@amalfi.demo', 'Cocina Demo'],
  ['cccccccc-cccc-4ccc-8ccc-ccccccccccc4', 'mesonero@amalfi.demo', 'Mesonero Demo'],
  ['dddddddd-dddd-4ddd-8ddd-ddddddddddd1', 'admin@ajena.demo', 'Admin Ajena'],
  ['cccccccc-cccc-4ccc-8ccc-ccccccccccc5', 'gerente.lectura@amalfi.demo', 'Gerente Solo Lectura'],
  ['cccccccc-cccc-4ccc-8ccc-ccccccccccc6', 'restringido@amalfi.demo', 'Usuario Restringido'],
];

const args = process.argv.slice(2);
const allowReset = args.includes('--allow-reset');
const files = args.filter((a) => !a.startsWith('--'));

if (files.some((f) => f.includes('00_reset_tx.sql')) && !allowReset) {
  console.error('BLOQUEADO: 00_reset_tx.sql requiere la bandera --allow-reset.');
  process.exit(1);
}

const target = assertStagingTarget();
loadStagingEnv();
requireEnv('SUPABASE_SERVICE_ROLE_KEY', 'STAGING_USER_PASSWORD');
const password = process.env.STAGING_USER_PASSWORD;
const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
const apiBase = target.apiUrl.replace(/\/$/, '');

const client = new pg.Client(pgConfig(target.databaseUrl));

async function authApi(path, init = {}) {
  const res = await fetch(apiBase + '/auth/v1' + path, {
    ...init,
    headers: {
      apikey: serviceKey,
      Authorization: 'Bearer ' + serviceKey,
      'Content-Type': 'application/json',
      ...(init.headers || {}),
    },
  });
  const text = await res.text();
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    body = text;
  }
  return { status: res.status, body };
}

function apiError(result) {
  const b = result.body;
  return result.status + ' ' + (b?.msg || b?.error_description || b?.message || JSON.stringify(b));
}

/** Crea o actualiza los usuarios con la Admin API de GoTrue (sin tocar auth.* por SQL). */
async function ensureAuthUsers() {
  for (const [id, email, displayName] of USERS) {
    const existing = await authApi('/admin/users/' + id);
    if (existing.status === 200) {
      const updated = await authApi('/admin/users/' + id, {
        method: 'PUT',
        body: JSON.stringify({
          email,
          password,
          email_confirm: true,
          user_metadata: { display_name: displayName },
        }),
      });
      if (updated.status !== 200) {
        throw new Error(`No se pudo actualizar ${email}: ${apiError(updated)}`);
      }
    } else if (existing.status === 404) {
      const created = await authApi('/admin/users', {
        method: 'POST',
        body: JSON.stringify({
          id,
          email,
          password,
          email_confirm: true,
          user_metadata: { display_name: displayName },
        }),
      });
      if (created.status !== 200 || created.body?.id !== id) {
        throw new Error(`No se pudo crear ${email}: ${apiError(created)}`);
      }
    } else {
      throw new Error(`No se pudo consultar ${email}: ${apiError(existing)}`);
    }

    const check = await authApi('/admin/users/' + id);
    if (check.status !== 200 || check.body?.email !== email || !check.body?.email_confirmed_at) {
      throw new Error(`Verificación Auth falló para ${email}: ${apiError(check)}`);
    }
  }
}

async function runFile(file) {
  const sql = readFileSync(fileURLToPath(new URL(file, import.meta.url)), 'utf8');
  await client.query('begin');
  try {
    await client.query(sql);
    await client.query('commit');
  } catch (e) {
    await client.query('rollback');
    throw e;
  }
}

try {
  await client.connect();
  const who = await client.query('select current_database() as db, current_user as "user"');
  if (who.rows[0].db !== 'postgres') {
    throw new Error('Base inesperada: ' + who.rows[0].db);
  }
  console.log(`Destino verificado: ${target.ref} (db=postgres, TLS estricto).`);

  await ensureAuthUsers();
  console.log(`Auth: ${USERS.length} usuarios listos vía Admin API.`);

  for (const file of files) {
    await runFile(file);
    console.log('Aplicado: ' + file);
  }

  const c = await client.query(
    `select json_build_object(
       'auth_users', (select count(*) from auth.users),
       'identities', (select count(*) from auth.identities),
       'profiles', (select count(*) from public.profiles),
       'sales', (select count(*) from public.sales),
       'payments', (select count(*) from public.payments),
       'cash_sessions', (select count(*) from public.cash_sessions),
       'inventory_movements', (select count(*) from public.inventory_movements),
       'production_orders', (select count(*) from public.production_orders),
       'production_order_items', (select count(*) from public.production_order_items),
       'audit_logs', (select count(*) from public.audit_logs)
     ) as r`,
  );
  console.log(JSON.stringify(c.rows[0].r));
} catch (e) {
  console.error('ERROR: ' + e.message);
  process.exitCode = 1;
} finally {
  await client.end().catch(() => {});
}
