// Auditoría preventiva de privilegios (solo lectura) — Café Amalfi POS.
//
// Uso:
//   node supabase/staging/audit-privileges.mjs
//
// Toma DATABASE_URL del entorno o de .env.supabase.test (si existe). Nunca
// imprime la cadena de conexión ni secretos. Rechaza Producción y cualquier
// proyecto Supabase distinto del staging canónico.
//
// Objetivo (H7 / control preventivo de supabase_admin):
// - `postgres` no puede alterar los default privileges de `supabase_admin`.
//   Si una ruta administrativa crea funciones o tablas en `public`/`app`,
//   `anon` o `authenticated` podrían heredar EXECUTE o privilegios de tabla.
// - Esta auditoría falla (exit 1) si aparece cualquier objeto con grants
//   efectivos fuera de la lista blanca aprobada, o si `postgres` deja de
//   tener sus default privileges estrictos.
// - Los objetos propiedad de otro rol (p. ej. `supabase_admin`) sin grants
//   efectivos se reportan como advertencia, no como fallo.
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import {
  EXPECTED_REF,
  PRODUCTION_REF,
  loadStagingEnv,
  strictTlsConfig,
} from './lib/staging-env.mjs';

const require = createRequire(
  fileURLToPath(new URL('../tests/package.json', import.meta.url)),
);
const { Client } = require('pg');

const APP_AUTH = new Set([
  'app.current_profile_id',
  'app.current_organization_id',
  'app.has_permission_in',
  'app.branch_allowed',
  'app.production_station_allows',
]);

const PUBLIC_AUTH = new Set([
  'public.rpc_register_terminal',
  'public.rpc_revoke_terminal',
  'public.rpc_confirm_sale',
  'public.rpc_adjust_inventory',
  'public.rpc_open_cash_session',
  'public.rpc_close_cash_session',
  'public.rpc_open_dining_session',
  'public.rpc_add_dining_item',
  'public.rpc_send_production',
  'public.rpc_update_production_status',
  'public.rpc_create_pairing_code',
  'public.rpc_revoke_customer_device',
  'public.rpc_pull_catalog',
]);

const PUBLIC_ANON = new Set([
  'public.rpc_renew_device_session',
  'public.rpc_device_heartbeat',
  'public.rpc_claim_pairing_code',
  'public.rpc_device_menu',
  'public.rpc_submit_customer_order',
  'public.rpc_customer_order_status',
  'public.rpc_cancel_customer_order',
]);

function loadDatabaseUrl() {
  if (!process.env.DATABASE_URL) {
    try {
      loadStagingEnv();
    } catch {
      // Sin .env.supabase.test: se usa el entorno tal cual.
    }
  }
  if (!process.env.DATABASE_URL) {
    throw new Error('Define DATABASE_URL (o crea .env.supabase.test).');
  }
  return process.env.DATABASE_URL;
}

function guardTarget(databaseUrl) {
  let url;
  try {
    url = new URL(databaseUrl);
  } catch {
    throw new Error('DATABASE_URL no es una URL válida.');
  }
  if (!/^postgres(ql)?:$/.test(url.protocol)) {
    throw new Error('DATABASE_URL debe usar postgres:// o postgresql://');
  }
  const user = decodeURIComponent(url.username);
  const userRef = user.match(/^postgres\.([a-z0-9]+)$/)?.[1];
  const hostRef = url.hostname.match(/^db\.([a-z0-9]+)\.supabase\.co$/)?.[1];
  const ref = userRef || hostRef || '';
  const loopback = ['127.0.0.1', 'localhost', '::1'].includes(url.hostname);

  if (ref === PRODUCTION_REF || databaseUrl.includes(PRODUCTION_REF)) {
    throw new Error(`BLOQUEADO: DATABASE_URL apunta a PRODUCCIÓN (${PRODUCTION_REF}).`);
  }
  if (!loopback && ref && ref !== EXPECTED_REF) {
    throw new Error(`BLOQUEADO: DATABASE_URL apunta a ${ref}; se esperaba ${EXPECTED_REF}.`);
  }
  if (!loopback && !ref && /supabase\.(co|com)$/.test(url.hostname)) {
    throw new Error('BLOQUEADO: no se pudo verificar el proyecto Supabase de DATABASE_URL.');
  }
  return { url, loopback, ref: ref || '(local)' };
}

const databaseUrl = loadDatabaseUrl();
const target = guardTarget(databaseUrl);
const client = new Client({
  connectionString: databaseUrl,
  ...(target.loopback
    ? {}
    : {
        ssl: {
          ...strictTlsConfig(),
          servername: target.url.hostname,
        },
      }),
});

const results = [];
function record(level, name, detail) {
  results.push({ level, name });
  console.log(`${level} ${name}${detail ? ' -> ' + detail : ''}`);
}

async function rows(sql, params = []) {
  const res = await client.query(sql, params);
  return res.rows;
}

async function scalar(sql, params = []) {
  const res = await client.query(sql, params);
  const row = res.rows[0];
  return row ? row[Object.keys(row)[0]] : undefined;
}

function extra(list, allowed) {
  return list.filter((name) => !allowed.has(name));
}

try {
  await client.connect();
  console.log(`Auditoría de privilegios — destino: ${target.ref}`);

  // 1) Funciones ejecutables por roles de cliente (detección de objetos
  //    creados por supabase_admin u otra ruta con grants heredados).
  const anonApp = (
    await rows(`
      select n.nspname || '.' || p.proname as fn
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'app' and p.prokind = 'f'
         and has_function_privilege('anon', p.oid, 'EXECUTE')
       order by 1
    `)
  ).map((r) => r.fn);
  const anonPublic = (
    await rows(`
      select n.nspname || '.' || p.proname as fn
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.prokind = 'f'
         and has_function_privilege('anon', p.oid, 'EXECUTE')
       order by 1
    `)
  ).map((r) => r.fn);
  const authApp = (
    await rows(`
      select n.nspname || '.' || p.proname as fn
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'app' and p.prokind = 'f'
         and has_function_privilege('authenticated', p.oid, 'EXECUTE')
       order by 1
    `)
  ).map((r) => r.fn);
  const authPublic = (
    await rows(`
      select n.nspname || '.' || p.proname as fn
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.prokind = 'f'
         and has_function_privilege('authenticated', p.oid, 'EXECUTE')
       order by 1
    `)
  ).map((r) => r.fn);

  const badAnonApp = extra(anonApp, new Set());
  const badAnonPublic = extra(anonPublic, PUBLIC_ANON);
  const badAuthApp = extra(authApp, APP_AUTH);
  const badAuthPublic = extra(authPublic, PUBLIC_AUTH);
  record(
    badAnonApp.length ? 'FAIL' : 'PASS',
    'anon sin EXECUTE en funciones de app',
    badAnonApp.length ? badAnonApp.join(', ') : `0 de ${anonApp.length}`,
  );
  record(
    badAnonPublic.length ? 'FAIL' : 'PASS',
    'anon solo ejecuta las 7 RPC de tablet',
    badAnonPublic.length
      ? 'extras: ' + badAnonPublic.join(', ')
      : `${anonPublic.length} permitidas`,
  );
  record(
    badAuthApp.length ? 'FAIL' : 'PASS',
    'authenticated solo ejecuta los 5 helpers RLS de app',
    badAuthApp.length ? 'extras: ' + badAuthApp.join(', ') : `${authApp.length} permitidas`,
  );
  record(
    badAuthPublic.length ? 'FAIL' : 'PASS',
    'authenticated solo ejecuta las 13 RPC de personal',
    badAuthPublic.length
      ? 'extras: ' + badAuthPublic.join(', ')
      : `${authPublic.length} permitidas`,
  );

  // 2) Funciones con EXECUTE otorgado a PUBLIC (grantee 0) o ACL por defecto.
  const publicExecute = (
    await rows(`
      select n.nspname || '.' || p.proname as fn
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname in ('app', 'public') and p.prokind = 'f'
         and (p.proacl is null or exists (
               select 1 from aclexplode(p.proacl) a
                where a.grantee = 0 and a.privilege_type = 'EXECUTE'))
       order by 1
    `)
  ).map((r) => r.fn);
  record(
    publicExecute.length ? 'FAIL' : 'PASS',
    'PUBLIC sin EXECUTE en funciones de app/public',
    publicExecute.length ? publicExecute.join(', ') : '0 funciones',
  );

  // 3) Tablas y secuencias de public.
  const anonTableGrants = Number(
    await scalar(`
      select count(*)::int from information_schema.role_table_grants
       where grantee = 'anon' and table_schema = 'public'
    `),
  );
  const authWriteGrants = Number(
    await scalar(`
      select count(*)::int from information_schema.role_table_grants
       where grantee = 'authenticated' and table_schema = 'public'
         and privilege_type in ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE')
    `),
  );
  const anonSeqGrants = Number(
    await scalar(`
      select count(*)::int
        from pg_class c
        join pg_namespace n on n.oid = c.relnamespace
        cross join lateral aclexplode(
          coalesce(c.relacl, acldefault('s', c.relowner))
        ) a
        join pg_roles r on r.oid = a.grantee
       where n.nspname = 'public' and c.relkind = 'S'
         and r.rolname = 'anon'
    `),
  );
  const authSeqGrants = Number(
    await scalar(`
      select count(*)::int
        from pg_class c
        join pg_namespace n on n.oid = c.relnamespace
        cross join lateral aclexplode(
          coalesce(c.relacl, acldefault('s', c.relowner))
        ) a
        join pg_roles r on r.oid = a.grantee
       where n.nspname = 'public' and c.relkind = 'S'
         and r.rolname = 'authenticated'
    `),
  );
  record(
    anonTableGrants === 0 && anonSeqGrants === 0 ? 'PASS' : 'FAIL',
    'anon sin privilegios de tabla/secuencia en public',
    `${anonTableGrants} grants de tabla, ${anonSeqGrants} de secuencia`,
  );
  record(
    authWriteGrants === 0 && authSeqGrants === 0 ? 'PASS' : 'FAIL',
    'authenticated sin escritura directa en tablas ni privilegios de secuencia',
    `${authWriteGrants} grants de escritura, ${authSeqGrants} de secuencia`,
  );

  // 4) Permisos de creación de esquema para roles de cliente.
  const schemaCreate = await rows(`
    select r as rol,
           has_schema_privilege(r, 'public', 'CREATE') as public_create,
           has_schema_privilege(r, 'app', 'CREATE') as app_create
      from unnest(array['anon', 'authenticated']) r
  `);
  const schemaProblems = schemaCreate
    .filter((r) => r.public_create || r.app_create)
    .map((r) => `${r.rol}(${r.public_create ? 'public' : ''}${r.app_create ? ' app' : ''})`);
  record(
    schemaProblems.length ? 'FAIL' : 'PASS',
    'anon/authenticated sin CREATE en esquemas public/app',
    schemaProblems.length ? schemaProblems.join(', ') : 'sin CREATE',
  );

  // 5) Objetos propiedad de roles distintos de postgres (p. ej. supabase_admin).
  const foreignRelations = await rows(`
    select n.nspname || '.' || c.relname as objeto,
           pg_get_userbyid(c.relowner) as propietario
      from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname in ('public', 'app')
       and c.relkind in ('r', 'p', 'v', 'm', 'S', 'f')
       and pg_get_userbyid(c.relowner) <> 'postgres'
     order by 1
  `);
  const foreignFunctions = await rows(`
    select n.nspname || '.' || p.proname as objeto,
           pg_get_userbyid(p.proowner) as propietario
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'app')
       and p.prokind = 'f'
       and pg_get_userbyid(p.proowner) <> 'postgres'
     order by 1
  `);
  const foreign = [...foreignRelations, ...foreignFunctions];
  record(
    foreign.length ? 'WARN' : 'PASS',
    'objetos de public/app propiedad de postgres',
    foreign.length
      ? foreign.map((o) => `${o.objeto} (${o.propietario})`).join(', ')
      : 'todos propiedad de postgres',
  );

  // 6) Default privileges de postgres (deben seguir siendo estrictos) y
  //    resumen informativo de los de supabase_admin (no alterables por postgres).
  const postgresPublicDefaults = Number(
    await scalar(`
      select count(*)::int
        from pg_default_acl d
        join pg_roles r on r.oid = d.defaclrole
        cross join lateral aclexplode(d.defaclacl) a
       where r.rolname = 'postgres'
         and d.defaclobjtype = 'f'
         and a.grantee = 0
         and a.privilege_type = 'EXECUTE'
    `),
  );
  record(
    postgresPublicDefaults === 0 ? 'PASS' : 'FAIL',
    'default privileges de postgres sin EXECUTE para PUBLIC en funciones',
    `${postgresPublicDefaults} concesiones a PUBLIC`,
  );

  const adminDefaults = await rows(`
    select coalesce(n.nspname, '(global)') as esquema,
           d.defaclobjtype::text as tipo,
           d.defaclacl::text as acl
      from pg_default_acl d
      join pg_roles r on r.oid = d.defaclrole
      left join pg_namespace n on n.oid = d.defaclnamespace
     where r.rolname = 'supabase_admin'
     order by 1, 2
  `);
  if (adminDefaults.length === 0) {
    record('PASS', 'default privileges de supabase_admin', 'rol ausente (PostgreSQL estándar)');
  } else {
    record(
      'WARN',
      'default privileges de supabase_admin no alterables por postgres',
      `${adminDefaults.length} entradas; los objetos creados por esa ruta se detectan en los checks 1–3`,
    );
    for (const d of adminDefaults) {
      console.log(`  info supabase_admin ${d.esquema} ${d.tipo}: ${d.acl}`);
    }
  }

  const failed = results.filter((r) => r.level === 'FAIL');
  console.log(
    `\nResumen auditoría: ${results.length - failed.length}/${results.length} OK` +
      (failed.length ? ` — FALLAN: ${failed.map((f) => f.name).join(' | ')}` : ''),
  );
  if (failed.length) process.exitCode = 1;
} catch (error) {
  console.error('Auditoría fallida: ' + (error && error.message ? error.message : error));
  process.exitCode = 1;
} finally {
  await client.end().catch(() => {});
}
