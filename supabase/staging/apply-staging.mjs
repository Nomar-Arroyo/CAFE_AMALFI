// Prepara usuarios de Auth reales y aplica los SQL de staging (idempotente).
// Uso, desde supabase/tests (donde está instalado pg):
//
//   node ../staging/apply-staging.mjs ../staging/01_roles_readonly.sql ../staging/02_synthetic_tx.sql
//
// Variables de entorno (desde .env.supabase.test):
//   DATABASE_URL, STAGING_USER_PASSWORD
//
// No imprime contraseñas ni la cadena de conexión.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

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

const password = process.env.STAGING_USER_PASSWORD;
const connectionString = process.env.DATABASE_URL;
if (!password) throw new Error('Falta STAGING_USER_PASSWORD');
if (!connectionString) throw new Error('Falta DATABASE_URL');

const client = new pg.Client({
  connectionString,
  ssl: { rejectUnauthorized: false },
  connectionTimeoutMillis: 15000,
});

async function upsertUsers() {
  await client.query('begin');
  try {
    for (const [id, email] of USERS) {
      await client.query(
        `insert into auth.users (
           id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
           raw_app_meta_data, raw_user_meta_data, created_at, updated_at
         ) values (
           $1, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
           $2, extensions.crypt($3, extensions.gen_salt('bf')), now(),
           '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now()
         )
         on conflict (id) do update set
           email = excluded.email,
           encrypted_password = excluded.encrypted_password,
           email_confirmed_at = coalesce(auth.users.email_confirmed_at, excluded.email_confirmed_at),
           aud = excluded.aud,
           role = excluded.role,
           raw_app_meta_data = excluded.raw_app_meta_data,
           updated_at = now()`,
        [id, email, password],
      );
      await client.query(
        `insert into auth.identities (
           provider_id, user_id, identity_data, provider, last_sign_in_at,
           created_at, updated_at, id
         )
         select $1::text, $2::uuid,
                jsonb_build_object('sub', $1::text, 'email', $3::text,
                                   'email_verified', true, 'phone_verified', false),
                'email', now(), now(), now(), gen_random_uuid()
         where not exists (
           select 1 from auth.identities where provider = 'email' and provider_id = $1::text
         )`,
        [id, id, email],
      );
    }
    await client.query(
      `update auth.users set
         instance_id = '00000000-0000-0000-0000-000000000000',
         aud = 'authenticated',
         role = 'authenticated',
         created_at = coalesce(created_at, now()),
         updated_at = now(),
         confirmation_token = coalesce(confirmation_token, ''),
         recovery_token = coalesce(recovery_token, ''),
         email_change_token_new = coalesce(email_change_token_new, ''),
         email_change = coalesce(email_change, ''),
         raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb),
         raw_app_meta_data = coalesce(raw_app_meta_data,
           '{"provider":"email","providers":["email"]}'::jsonb),
         is_super_admin = coalesce(is_super_admin, false)
       where email = any($1::text[])`,
      [USERS.map((u) => u[1])],
    );
    await client.query('commit');
  } catch (e) {
    await client.query('rollback');
    throw e;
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
  await upsertUsers();
  console.log(`Auth: ${USERS.length} usuarios listos (contraseña común de staging).`);
  for (const file of process.argv.slice(2)) {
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
