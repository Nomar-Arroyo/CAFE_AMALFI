// Auditoría preventiva de privilegios (solo lectura) — Café Amalfi POS.
//
// Uso:
//   node supabase/staging/audit-privileges.mjs
//
// Toma DATABASE_URL del entorno o de STAGING_ENV_FILE explícito. Nunca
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
import { fileURLToPath, pathToFileURL } from 'node:url';
import { resolve } from 'node:path';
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
  'app.current_profile_id()',
  'app.current_organization_id()',
  'app.has_permission_in(uuid, text)',
  'app.branch_allowed(uuid, uuid)',
  'app.production_station_allows(text)',
]);

const PUBLIC_AUTH = new Set([
  'public.rpc_register_terminal(jsonb)',
  'public.rpc_revoke_terminal(jsonb)',
  'public.rpc_confirm_sale(jsonb)',
  'public.rpc_adjust_inventory(jsonb)',
  'public.rpc_open_cash_session(jsonb)',
  'public.rpc_close_cash_session(jsonb)',
  'public.rpc_open_dining_session(jsonb)',
  'public.rpc_add_dining_item(jsonb)',
  'public.rpc_send_production(jsonb)',
  'public.rpc_update_production_status(jsonb)',
  'public.rpc_create_pairing_code(jsonb)',
  'public.rpc_revoke_customer_device(jsonb)',
  'public.rpc_pull_catalog(jsonb)',
]);

const PUBLIC_ANON = new Set([
  'public.rpc_renew_device_session(jsonb)',
  'public.rpc_device_heartbeat(jsonb)',
  'public.rpc_claim_pairing_code(jsonb)',
  'public.rpc_device_menu(jsonb)',
  'public.rpc_submit_customer_order(jsonb)',
  'public.rpc_customer_order_status(jsonb)',
  'public.rpc_cancel_customer_order(jsonb)',
]);

function loadDatabaseUrl() {
  if (!process.env.DATABASE_URL) {
    try {
      loadStagingEnv();
    } catch {
      // Missing explicit configuration never falls back to a repository file.
    }
  }
  if (!process.env.DATABASE_URL) {
    throw new Error('Define DATABASE_URL de forma segura o STAGING_ENV_FILE autorizado.');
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
  if (url.search || url.hash || /\s/.test(databaseUrl)) {
    throw new Error('DATABASE_URL no debe incluir parámetros, fragmentos ni espacios.');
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
  if (!loopback && (url.hostname !== 'aws-2-us-east-1.pooler.supabase.com' ||
      userRef !== EXPECTED_REF || (url.port && !['5432', '6543'].includes(url.port)) ||
      url.pathname !== '/postgres' || url.hash)) {
    throw new Error('BLOQUEADO: DATABASE_URL no apunta al pooler autorizado de Staging.');
  }
  return { url, loopback, ref: ref || '(local)' };
}

export async function auditPrivileges(client, log = console.log) {
  const results = [];
  function record(level, name, detail) {
    results.push({ level, name });
    log(`${level} ${name}${detail ? ' -> ' + detail : ''}`);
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
    const actual = new Set(list);
    return [
      ...list.filter((name) => !allowed.has(name)).map((name) => 'extra: ' + name),
      ...[...allowed].filter((name) => !actual.has(name)).map((name) => 'ausente: ' + name),
    ];
  }

  // 1) Funciones ejecutables por roles de cliente (detección de objetos
  //    creados por supabase_admin u otra ruta con grants heredados).
  const anonApp = (
    await rows(`
      select n.nspname || '.' || p.proname || '(' || oidvectortypes(p.proargtypes) || ')' as fn
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'app' and p.prokind in ('f', 'p', 'w')
         and has_function_privilege('anon', p.oid, 'EXECUTE')
       order by 1
    `)
  ).map((r) => r.fn);
  const anonPublic = (
    await rows(`
      select n.nspname || '.' || p.proname || '(' || oidvectortypes(p.proargtypes) || ')' as fn
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.prokind in ('f', 'p', 'w')
         and has_function_privilege('anon', p.oid, 'EXECUTE')
       order by 1
    `)
  ).map((r) => r.fn);
  const authApp = (
    await rows(`
      select n.nspname || '.' || p.proname || '(' || oidvectortypes(p.proargtypes) || ')' as fn
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'app' and p.prokind in ('f', 'p', 'w')
         and has_function_privilege('authenticated', p.oid, 'EXECUTE')
       order by 1
    `)
  ).map((r) => r.fn);
  const authPublic = (
    await rows(`
      select n.nspname || '.' || p.proname || '(' || oidvectortypes(p.proargtypes) || ')' as fn
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.prokind in ('f', 'p', 'w')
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
      select n.nspname || '.' || p.proname || '(' || oidvectortypes(p.proargtypes) || ')' as fn
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname in ('app', 'public') and p.prokind in ('f', 'p', 'w')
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
      select count(*)::int
        from pg_class c join pg_namespace n on n.oid = c.relnamespace
       where n.nspname in ('public', 'app') and c.relkind in ('r', 'p', 'v', 'm', 'f')
         and case when c.relkind in ('r', 'p', 'v', 'm', 'f') then
           (has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')
           or has_any_column_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES')
           or exists (
             select 1 from aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
              where case when a.grantee = 0 then true
                         else pg_has_role('anon', a.grantee, 'USAGE') end))
           else false end
    `),
  );
  const authWriteGrants = Number(
    await scalar(`
      select count(*)::int
        from pg_class c join pg_namespace n on n.oid = c.relnamespace
       where n.nspname in ('public', 'app') and c.relkind in ('r', 'p', 'v', 'm', 'f')
         and case when c.relkind in ('r', 'p', 'v', 'm', 'f') then
           (has_table_privilege('authenticated', c.oid, 'INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')
           or has_any_column_privilege('authenticated', c.oid, 'INSERT, UPDATE, REFERENCES')
           or (n.nspname = 'app' and has_any_column_privilege('authenticated', c.oid, 'SELECT'))
           or exists (
             select 1 from aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
              where (case when a.grantee = 0 then true
                          else pg_has_role('authenticated', a.grantee, 'USAGE') end)
                and (n.nspname = 'app' or a.privilege_type <> 'SELECT')))
           else false end
    `),
  );
  const anonSeqGrants = Number(
    await scalar(`
      select count(*)::int
        from pg_class c join pg_namespace n on n.oid = c.relnamespace
       where n.nspname in ('public', 'app') and c.relkind = 'S'
         and case when c.relkind = 'S'
                  then has_sequence_privilege('anon', c.oid, 'USAGE, SELECT, UPDATE')
                  else false end
    `),
  );
  const authSeqGrants = Number(
    await scalar(`
      select count(*)::int
        from pg_class c join pg_namespace n on n.oid = c.relnamespace
       where n.nspname in ('public', 'app') and c.relkind = 'S'
         and case when c.relkind = 'S'
                  then has_sequence_privilege('authenticated', c.oid, 'USAGE, SELECT, UPDATE')
                  else false end
    `),
  );
  record(
    anonTableGrants === 0 && anonSeqGrants === 0 ? 'PASS' : 'FAIL',
    'anon sin privilegios efectivos de tabla/secuencia en public/app',
    `${anonTableGrants} grants de tabla, ${anonSeqGrants} de secuencia`,
  );
  record(
    authWriteGrants === 0 && authSeqGrants === 0 ? 'PASS' : 'FAIL',
    'authenticated solo SELECT público, sin privilegios de tabla app/secuencia',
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
       and p.prokind in ('f', 'p', 'w')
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
      with targets as (
        select n.oid as schema_oid, n.nspname, r.oid as owner_oid, t.kind
          from pg_namespace n cross join pg_roles r
          cross join unnest(array['f', 'r', 'S']) t(kind)
         where n.nspname in ('public', 'app') and r.rolname = 'postgres'
      ), effective as (
        select t.*, a.grantee, a.privilege_type
          from targets t
          cross join lateral (
            select * from aclexplode(coalesce(
              (select d.defaclacl from pg_default_acl d
                where d.defaclrole = t.owner_oid and d.defaclnamespace = 0
                  and d.defaclobjtype = t.kind::"char"),
              acldefault((case when t.kind = 'S' then 's' else t.kind end)::"char", t.owner_oid)
            ))
            union all
            select a.* from pg_default_acl d
              cross join lateral aclexplode(d.defaclacl) a
             where d.defaclrole = t.owner_oid and d.defaclnamespace = t.schema_oid
               and d.defaclobjtype = t.kind::"char"
          ) a
      )
      select count(*)::int from effective e
        cross join unnest(array['anon', 'authenticated']) client(rol)
       where (case when e.grantee = 0 then true
                   else pg_has_role(client.rol, e.grantee, 'USAGE') end)
         and ((e.kind = 'f' and e.privilege_type = 'EXECUTE')
           or e.kind = 'S'
           or (e.kind = 'r' and (client.rol = 'anon' or e.nspname = 'app'
                                or e.privilege_type <> 'SELECT')))
    `),
  );
  record(
    postgresPublicDefaults === 0 ? 'PASS' : 'FAIL',
    'default privileges efectivos de postgres sin concesiones fuera de whitelist',
    `${postgresPublicDefaults} concesiones efectivas prohibidas`,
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
  const adminExists = await scalar("select exists(select 1 from pg_roles where rolname = 'supabase_admin')");
  if (!adminExists) {
    record('PASS', 'default privileges de supabase_admin', 'rol ausente (PostgreSQL estándar)');
  } else {
    record(
      'WARN',
      'default privileges de supabase_admin no alterables por postgres',
      `${adminDefaults.length} entradas explícitas; sin entrada global se aplican defaults implícitos; vigilar objetos creados por esa ruta`,
    );
    for (const d of adminDefaults) {
      log(`  info supabase_admin ${d.esquema} ${d.tipo}: ${d.acl}`);
    }
  }

  const failed = results.filter((r) => r.level === 'FAIL');
  const passed = results.filter((r) => r.level === 'PASS');
  const warnings = results.filter((r) => r.level === 'WARN');
  log(
    `\nResumen auditoría: ${passed.length} PASS, ${warnings.length} WARN, ${failed.length} FAIL` +
      (failed.length ? ` — FALLAN: ${failed.map((f) => f.name).join(' | ')}` : ''),
  );
  return { passed: passed.length, warnings: warnings.length, failed: failed.length, results };
}

async function main() {
  let client;
  try {
    const databaseUrl = loadDatabaseUrl();
    const target = guardTarget(databaseUrl);
    client = new Client({
      connectionString: databaseUrl,
      ...(target.loopback ? {} : {
        ssl: { ...strictTlsConfig(), servername: target.url.hostname },
      }),
    });
    await client.connect();
    console.log(`Auditoría de privilegios — destino: ${target.ref}`);
    const result = await auditPrivileges(client);
    if (result.failed) process.exitCode = 1;
  } catch (error) {
    console.error('Auditoría fallida: ' + (error && error.message ? error.message : error));
    process.exitCode = 1;
  } finally {
    await client?.end().catch(() => {});
  }
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  await main();
}
