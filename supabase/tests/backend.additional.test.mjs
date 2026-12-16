// Pruebas adicionales de regresión y seguridad (H1-H8 y defectos secundarios).
// Requisitos: bootstrap.sql + migraciones 0001-0011 + seed/demo.sql aplicados.
// Cada prueba abre una transacción y hace rollback, igual que la suite oficial.

import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import { loadStagingEnv, strictTlsConfig } from '../staging/lib/staging-env.mjs';

try {
  loadStagingEnv();
} catch {
  // Sin archivo de staging: se usa el entorno normal de pruebas.
}

const { Client } = pg;
const databaseUrl =
  process.env.DATABASE_URL || 'postgres://postgres:postgres@127.0.0.1:5432/amalfi';
const isSupabase = /\.supabase\.(co|com)/.test(databaseUrl);

const ORG_A = '11111111-1111-4111-8111-111111111111';
const ORG_B = '22222222-2222-4222-8222-222222222222';
const BRANCH_A1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
const BRANCH_A2 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2';
const BRANCH_B1 = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1';
const WH_A1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01';
const REGISTER_A1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02';
const TABLE_1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11';
const ADMIN_A = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1';
const CASHIER_A = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2';
const KITCHEN_A = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc3';
const WAITER_A = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc4';
const ADMIN_B = 'dddddddd-dddd-4ddd-8ddd-ddddddddddd1';
const LATTE_V = '44444444-4444-4444-8444-444444444441';
const AGUA_V = '44444444-4444-4444-8444-444444444443';

const client = new Client({
  connectionString: databaseUrl,
  ...(isSupabase
    ? { ssl: { ...strictTlsConfig(), servername: new URL(databaseUrl).hostname } }
    : {}),
});

const key = (prefix) => `${prefix}-${randomUUID()}`;

async function withTx(fn) {
  await client.query('begin');
  try {
    await fn();
  } finally {
    await client.query('rollback');
  }
}

async function asUser(profileId) {
  await client.query('set local role authenticated');
  await client.query("select set_config('request.jwt.claim.sub', $1, true)", [profileId]);
}

async function asAnon() {
  await client.query('set local role anon');
  // Un cliente anónimo real no lleva claim de perfil; se limpia el claim que
  // pudo quedar de un asUser anterior en la misma transacción.
  await client.query("select set_config('request.jwt.claim.sub', '', true)");
}

async function asOwner() {
  await client.query('reset role');
}

async function rpc(fn, payload) {
  const res = await client.query(`select public.${fn}($1::jsonb) as result`, [
    JSON.stringify(payload),
  ]);
  return res.rows[0].result;
}

async function expectReject(sql, params, pattern) {
  try {
    await client.query(sql, params);
    assert.fail(`se esperaba rechazo: ${sql}`);
  } catch (error) {
    if (error.code === 'ERR_ASSERTION') throw error;
    assert.match(error.message, pattern);
    return error;
  }
}

let savepointSeq = 0;
async function expectRejectIsolated(sql, params, pattern) {
  const name = `extra_denial_${++savepointSeq}`;
  await client.query(`savepoint ${name}`);
  try {
    return await expectReject(sql, params, pattern);
  } finally {
    await client.query(`rollback to savepoint ${name}`);
  }
}

async function scalar(sql, params = []) {
  const res = await client.query(sql, params);
  const row = res.rows[0];
  return row ? row[Object.keys(row)[0]] : undefined;
}

async function registerTerminal(branchId = BRANCH_A1) {
  return rpc('rpc_register_terminal', {
    branch_id: branchId,
    name: `Terminal extra ${randomUUID().slice(0, 8)}`,
    platform: 'windows',
    app_version: '0.1.0-test',
    idempotency_key: key('term'),
  });
}

async function openCash(terminalId, registerId = REGISTER_A1) {
  return rpc('rpc_open_cash_session', {
    schema_version: 'cash.v1',
    cash_register_id: registerId,
    terminal_id: terminalId,
    idempotency_key: key('cash'),
    opening_minor: { usd_minor: '10000' },
  });
}

async function createProfile({
  orgId = ORG_A,
  roleCode = 'cashier',
  branches = [],
  allBranches = false,
  status = 'active',
} = {}) {
  const id = randomUUID();
  await asOwner();
  await client.query('insert into auth.users(id, email) values ($1, $2)', [
    id,
    `extra-${id.slice(0, 8)}@amalfi.demo`,
  ]);
  await client.query(
    `insert into public.profiles(id, organization_id, display_name, all_branches, status)
     values ($1, $2, $3, $4, $5)`,
    [id, orgId, `Extra ${id.slice(0, 4)}`, allBranches, status],
  );
  await client.query(
    `insert into public.profile_roles(profile_id, role_id, organization_id)
     select $1, r.id, $2
       from public.roles r
      where r.organization_id = $2 and r.code = $3`,
    [id, orgId, roleCode],
  );
  for (const branchId of branches) {
    await client.query(
      `insert into public.profile_branches(profile_id, branch_id, organization_id)
       values ($1, $2, $3)`,
      [id, branchId, orgId],
    );
  }
  return id;
}

async function newDevice(tableId = TABLE_1, label = 'Tablet extra') {
  await asUser(ADMIN_A);
  const created = await rpc('rpc_create_pairing_code', {
    branch_id: BRANCH_A1,
    dining_table_id: tableId,
    idempotency_key: key('pair'),
  });
  await asAnon();
  const claimed = await rpc('rpc_claim_pairing_code', {
    pairing_code: created.pairing_code,
    device_fingerprint: `fp-${randomUUID()}`,
    label,
  });
  return { created, claimed, token: claimed.session_token, deviceId: claimed.device_id };
}

test.before(async () => {
  await client.connect();
  assert.equal(
    await scalar('select count(*)::int from public.organizations'),
    2,
    'Ejecuta bootstrap.sql, migraciones y seed/demo.sql antes de probar',
  );
});

test.after(async () => {
  await client.end();
});

test('H1: all_branches explícito, asignaciones, perfil deshabilitado y organización suspendida', async () => {
  await withTx(async () => {
    await asOwner();
    const flags = await client.query(
      `select id, all_branches from public.profiles
        where id = any($1::uuid[]) order by id`,
      [[ADMIN_A, CASHIER_A, KITCHEN_A, WAITER_A, ADMIN_B]],
    );
    const byId = Object.fromEntries(flags.rows.map((r) => [r.id, r.all_branches]));
    assert.equal(byId[ADMIN_A], true);
    assert.equal(byId[ADMIN_B], true);
    assert.equal(byId[CASHIER_A], false);
    assert.equal(byId[KITCHEN_A], false);
    assert.equal(byId[WAITER_A], false);
  });

  await withTx(async () => {
    await asUser(ADMIN_A);
    assert.equal(await scalar('select count(*)::int from public.branches'), 2);
    assert.equal(
      await scalar('select count(*)::int from public.branches where id = $1', [BRANCH_B1]),
      0,
    );
    assert.equal(await scalar('select app.branch_allowed($1, $2)', [ORG_A, BRANCH_A2]), true);
    assert.equal(await scalar('select app.branch_allowed($1, $2)', [ORG_A, BRANCH_B1]), false);

    await asOwner();
    await asUser(ADMIN_B);
    assert.equal(await scalar('select count(*)::int from public.branches'), 1);
    assert.equal(await scalar('select count(*)::int from public.branches where id = $1', [BRANCH_B1]), 1);
  });

  // Cajero sin asignaciones: denegado por defecto.
  await withTx(async () => {
    const unassigned = await createProfile({ roleCode: 'cashier', branches: [] });
    await asUser(unassigned);
    assert.equal(await scalar('select count(*)::int from public.branches'), 0);
    const pull = await rpc('rpc_pull_catalog', {});
    assert.equal(pull.tables.length, 0);
    await expectRejectIsolated(
      'select public.rpc_register_terminal($1::jsonb)',
      [JSON.stringify({ branch_id: BRANCH_A1, name: 'X', idempotency_key: key('t') })],
      /FORBIDDEN/,
    );
  });

  // Cajero con asignación explícita solo a A1.
  await withTx(async () => {
    const assigned = await createProfile({ roleCode: 'cashier', branches: [BRANCH_A1] });
    await asUser(assigned);
    assert.equal(await scalar('select app.branch_allowed($1, $2)', [ORG_A, BRANCH_A1]), true);
    assert.equal(await scalar('select app.branch_allowed($1, $2)', [ORG_A, BRANCH_A2]), false);
    assert.equal(await scalar('select count(*)::int from public.branches'), 1);
    const pull = await rpc('rpc_pull_catalog', {});
    assert.equal(pull.tables.length, 2);
    assert.ok(pull.tables.every((t) => t.branch_id === BRANCH_A1));
  });

  // Perfil deshabilitado: no opera ni resuelve sucursal.
  await withTx(async () => {
    const disabled = await createProfile({
      roleCode: 'cashier',
      branches: [BRANCH_A1],
      status: 'disabled',
    });
    await asUser(disabled);
    assert.equal(await scalar('select count(*)::int from public.branches'), 0);
    await expectRejectIsolated(
      'select public.rpc_register_terminal($1::jsonb)',
      [JSON.stringify({ branch_id: BRANCH_A1, name: 'X', idempotency_key: key('t') })],
      /UNAUTHENTICATED/,
    );
  });

  // Perfil inexistente: falla cerrado.
  await withTx(async () => {
    await asUser(randomUUID());
    await expectRejectIsolated(
      'select public.rpc_register_terminal($1::jsonb)',
      [JSON.stringify({ branch_id: BRANCH_A1, name: 'X', idempotency_key: key('t') })],
      /UNAUTHENTICATED/,
    );
  });

  // Organización suspendida: ningún perfil resuelve contexto.
  await withTx(async () => {
    await asOwner();
    await client.query("update public.organizations set status = 'suspended' where id = $1", [ORG_A]);
    await asUser(ADMIN_A);
    assert.equal(await scalar('select count(*)::int from public.branches'), 0);
    await expectRejectIsolated(
      'select public.rpc_register_terminal($1::jsonb)',
      [JSON.stringify({ branch_id: BRANCH_A1, name: 'X', idempotency_key: key('t') })],
      /UNAUTHENTICATED/,
    );
  });
});

test('H2: contrato FORBIDDEN sin enumeración y casos positivos de sucursal', async () => {
  await withTx(async () => {
    await asUser(ADMIN_B);
    const cross = await expectRejectIsolated(
      'select public.rpc_register_terminal($1::jsonb)',
      [
        JSON.stringify({
          branch_id: BRANCH_A1,
          name: 'Terminal cruzado H2',
          idempotency_key: key('term'),
        }),
      ],
      /FORBIDDEN/,
    );
    assert.equal(cross.hint, 'FORBIDDEN');
    assert.doesNotMatch(cross.message, /BRANCH_INVALID/);

    const missing = await expectRejectIsolated(
      'select public.rpc_register_terminal($1::jsonb)',
      [
        JSON.stringify({
          branch_id: randomUUID(),
          name: 'Terminal inexistente H2',
          idempotency_key: key('term'),
        }),
      ],
      /FORBIDDEN/,
    );
    assert.equal(missing.hint, 'FORBIDDEN');
    assert.doesNotMatch(missing.message, /BRANCH_INVALID/);
  });

  await withTx(async () => {
    await asUser(ADMIN_A);
    const ok = await registerTerminal(BRANCH_A2);
    assert.equal(ok.accepted, true);
    assert.ok(ok.entity_id);

    const badBranch = await expectRejectIsolated(
      'select public.rpc_register_terminal($1::jsonb)',
      [
        JSON.stringify({
          branch_id: randomUUID(),
          name: 'Terminal inexistente A',
          idempotency_key: key('term'),
        }),
      ],
      /FORBIDDEN/,
    );
    assert.equal(badBranch.hint, 'FORBIDDEN');
  });

  await withTx(async () => {
    await asUser(CASHIER_A);
    await expectRejectIsolated(
      'select public.rpc_register_terminal($1::jsonb)',
      [
        JSON.stringify({
          branch_id: BRANCH_A1,
          name: 'Cajero no autorizado H2',
          idempotency_key: key('term'),
        }),
      ],
      /FORBIDDEN/,
    );
  });
});

test('H3: default privileges globales, whitelist y helpers internos', async () => {
  assert.equal(
    await scalar(`
      select count(*)::int from pg_proc p
        join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'app' and has_function_privilege('authenticated', p.oid, 'execute')
    `),
    5,
  );
  assert.equal(
    await scalar(`
      select count(*)::int from pg_proc p
        join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute')
    `),
    13,
  );
  assert.equal(
    await scalar(`
      select count(*)::int from pg_proc p
        join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
    `),
    7,
  );

  const authFns = await client.query(`
    select p.proname
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and has_function_privilege('authenticated', p.oid, 'execute')
     order by p.proname
  `);
  assert.deepEqual(
    authFns.rows.map((r) => r.proname),
    [
      'rpc_add_dining_item',
      'rpc_adjust_inventory',
      'rpc_close_cash_session',
      'rpc_confirm_sale',
      'rpc_create_pairing_code',
      'rpc_open_cash_session',
      'rpc_open_dining_session',
      'rpc_pull_catalog',
      'rpc_register_terminal',
      'rpc_revoke_customer_device',
      'rpc_revoke_terminal',
      'rpc_send_production',
      'rpc_update_production_status',
    ],
  );
  const anonFns = await client.query(`
    select p.proname
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and has_function_privilege('anon', p.oid, 'execute')
     order by p.proname
  `);
  assert.deepEqual(
    anonFns.rows.map((r) => r.proname),
    [
      'rpc_cancel_customer_order',
      'rpc_claim_pairing_code',
      'rpc_customer_order_status',
      'rpc_device_heartbeat',
      'rpc_device_menu',
      'rpc_renew_device_session',
      'rpc_submit_customer_order',
    ],
  );
  const appFns = await client.query(`
    select p.proname
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'app'
       and has_function_privilege('authenticated', p.oid, 'execute')
     order by p.proname
  `);
  assert.deepEqual(
    appFns.rows.map((r) => r.proname),
    [
      'branch_allowed',
      'current_organization_id',
      'current_profile_id',
      'has_permission_in',
      'production_station_allows',
    ],
  );

  // Funciones internas de recibos/auditoría nunca son ejecutables por clientes.
  assert.equal(
    await scalar(`
      select count(*)::int
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'app'
         and p.proname in ('record_receipt', 'lookup_receipt', 'write_audit',
                           'finish_conflict', 'operation_branch',
                           'receipt_branch_allowed', 'install_default_roles')
         and (has_function_privilege('authenticated', p.oid, 'execute')
              or has_function_privilege('anon', p.oid, 'execute'))
    `),
    0,
  );

  await withTx(async () => {
    await asOwner();
    await client.query(
      "create function public._acl_probe_fn2() returns int language sql as 'select 1'",
    );
    await client.query('create table public._acl_probe_table2(id integer)');
    assert.equal(
      await scalar(
        "select has_function_privilege('anon', 'public._acl_probe_fn2()', 'execute')",
      ),
      false,
    );
    assert.equal(
      await scalar(
        "select has_function_privilege('authenticated', 'public._acl_probe_fn2()', 'execute')",
      ),
      false,
    );
    // El grant global por defecto a PUBLIC (grantee oid 0) fue revocado.
    assert.equal(
      await scalar(`
        select count(*)::int
          from pg_proc p
          join pg_namespace n on n.oid = p.pronamespace,
               lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
         where n.nspname = 'public' and p.proname = '_acl_probe_fn2'
           and a.grantee = 0 and a.privilege_type = 'EXECUTE'
      `),
      0,
    );
    assert.equal(
      await scalar(
        "select has_table_privilege('anon', 'public._acl_probe_table2', 'select')",
      ),
      false,
    );
  });
});

test('H8: recibos sin terminal aislados por sucursal (staff, conflictos y sync RLS)', async () => {
  const tableA2 = randomUUID();
  const registerA2 = randomUUID();
  const warehouseA2 = randomUUID();
  const closeKeyA2 = key('close-a2');
  const conflictKeyA2 = key('conf-a2');
  const closeKeyA1 = key('close-a1');

  await withTx(async () => {
    await asOwner();
    await client.query(
      `insert into public.dining_tables(id, organization_id, branch_id, name, capacity)
       values ($1, $2, $3, 'Mesa A2 H8', 4)`,
      [tableA2, ORG_A, BRANCH_A2],
    );
    await client.query(
      `insert into public.warehouses(id, organization_id, branch_id, name, code)
       values ($1, $2, $3, 'Almacén A2 H8', 'WH-A2-H8')`,
      [warehouseA2, ORG_A, BRANCH_A2],
    );
    await client.query(
      `insert into public.cash_registers(id, organization_id, branch_id, name)
       values ($1, $2, $3, 'Caja A2 H8')`,
      [registerA2, ORG_A, BRANCH_A2],
    );

    await asUser(ADMIN_A);
    const terminalA2 = await registerTerminal(BRANCH_A2);
    const cashA2 = await openCash(terminalA2.entity_id, registerA2);
    const closedA2 = await rpc('rpc_close_cash_session', {
      schema_version: 'cash.v1',
      cash_session_id: cashA2.entity_id,
      idempotency_key: closeKeyA2,
      closing_minor: { usd_minor: '10000' },
    });
    assert.equal(closedA2.accepted, true);

    const conflictedA2 = await rpc('rpc_close_cash_session', {
      schema_version: 'cash.v0',
      cash_session_id: cashA2.entity_id,
      idempotency_key: conflictKeyA2,
    });
    assert.equal(conflictedA2.accepted, false);
    assert.equal(conflictedA2.code, 'SCHEMA_VERSION_UNSUPPORTED');

    // Sesión de caja de la sucursal A1 para poder pasar la validación del wrapper.
    const terminalA1 = await registerTerminal(BRANCH_A1);
    const cashA1 = await openCash(terminalA1.entity_id, REGISTER_A1);
    const closedA1 = await rpc('rpc_close_cash_session', {
      schema_version: 'cash.v1',
      cash_session_id: cashA1.entity_id,
      idempotency_key: closeKeyA1,
      closing_minor: { usd_minor: '10000' },
    });
    assert.equal(closedA1.accepted, true);

    // Restringir ADMIN_A a la sucursal A1 (el cambio se revierte con la tx).
    await asOwner();
    await client.query('update public.profiles set all_branches = false where id = $1', [ADMIN_A]);
    await client.query(
      `insert into public.profile_branches(profile_id, branch_id, organization_id)
       values ($1, $2, $3)`,
      [ADMIN_A, BRANCH_A1, ORG_A],
    );

    await asUser(ADMIN_A);
    const crossApplied = await expectRejectIsolated(
      'select public.rpc_close_cash_session($1::jsonb)',
      [
        JSON.stringify({
          schema_version: 'cash.v1',
          cash_session_id: cashA1.entity_id,
          idempotency_key: closeKeyA2,
          closing_minor: { usd_minor: '10000' },
        }),
      ],
      /FORBIDDEN/,
    );
    assert.ok(!crossApplied.message.includes(cashA2.entity_id));

    const crossConflict = await expectRejectIsolated(
      'select public.rpc_close_cash_session($1::jsonb)',
      [
        JSON.stringify({
          schema_version: 'cash.v1',
          cash_session_id: cashA1.entity_id,
          idempotency_key: conflictKeyA2,
        }),
      ],
      /FORBIDDEN/,
    );
    assert.ok(!crossConflict.message.includes(cashA2.entity_id));

    const replayOwn = await rpc('rpc_close_cash_session', {
      schema_version: 'cash.v1',
      cash_session_id: cashA1.entity_id,
      idempotency_key: closeKeyA1,
      closing_minor: { usd_minor: '10000' },
    });
    assert.equal(replayOwn.accepted, true);
    assert.equal(replayOwn.duplicate, true);
    assert.equal(replayOwn.entity_id, cashA1.entity_id);

    // RLS de sincronización: solo la sucursal asignada (A1).
    assert.equal(
      await scalar('select count(*)::int from public.sync_receipts where branch_id = $1', [BRANCH_A2]),
      0,
    );
    assert.equal(
      await scalar('select count(*)::int from public.sync_operations where branch_id = $1', [BRANCH_A2]),
      0,
    );
    // Visibles solo los 3 recibos de A1 (registro terminal, apertura y cierre).
    assert.equal(await scalar('select count(*)::int from public.sync_receipts'), 3);
    assert.equal(
      await scalar('select count(*)::int from public.sync_receipts where branch_id is distinct from $1', [BRANCH_A1]),
      0,
    );

    // Otra organización no recibe metadatos ni replay del recibo ajeno.
    await asUser(ADMIN_B);
    const fromOtherOrg = await rpc('rpc_close_cash_session', {
      schema_version: 'cash.v1',
      cash_session_id: randomUUID(),
      idempotency_key: closeKeyA2,
    });
    assert.equal(fromOtherOrg.accepted, false);
    assert.equal(fromOtherOrg.code, 'CASH_SESSION_INVALID');
    assert.equal(fromOtherOrg.entity_id, undefined);
    assert.equal(fromOtherOrg.operation_type, undefined);
  });
});

test('H8: recibos de tablet sin terminal aislados por sucursal del dispositivo', async () => {
  const tableA2 = randomUUID();
  await withTx(async () => {
    await asOwner();
    await client.query(
      `insert into public.dining_tables(id, organization_id, branch_id, name, capacity)
       values ($1, $2, $3, 'Mesa A2 tablet H8', 4)`,
      [tableA2, ORG_A, BRANCH_A2],
    );

    const deviceA1 = await newDevice(TABLE_1);
    const orderKey = key('order-h8');
    const orderA1 = await rpc('rpc_submit_customer_order', {
      session_token: deviceA1.token,
      idempotency_key: orderKey,
      items: [{ variant_id: LATTE_V, quantity: '1' }],
    });
    assert.equal(orderA1.accepted, true);

    await asUser(ADMIN_A);
    const createdA2 = await rpc('rpc_create_pairing_code', {
      branch_id: BRANCH_A2,
      dining_table_id: tableA2,
      idempotency_key: key('pair-a2'),
    });
    await asAnon();
    const claimedA2 = await rpc('rpc_claim_pairing_code', {
      pairing_code: createdA2.pairing_code,
      device_fingerprint: `fp-${randomUUID()}`,
      label: 'Tablet A2 H8',
    });
    const tokenA2 = claimedA2.session_token;

    const crossDevice = await expectRejectIsolated(
      'select public.rpc_submit_customer_order($1::jsonb)',
      [
        JSON.stringify({
          session_token: tokenA2,
          idempotency_key: orderKey,
          items: [{ variant_id: LATTE_V, quantity: '1' }],
        }),
      ],
      /FORBIDDEN/,
    );
    assert.ok(!crossDevice.message.includes(orderA1.order_id));

    const replayOwn = await rpc('rpc_submit_customer_order', {
      session_token: deviceA1.token,
      idempotency_key: orderKey,
      items: [],
    });
    assert.equal(replayOwn.duplicate, true);
    assert.equal(replayOwn.order_id, orderA1.order_id);
  });
});

test('H6/H7: matriz de service_role y supabase_admin según plataforma', async () => {
  assert.equal(
    await scalar("select count(*)::int from pg_roles where rolname = 'service_role'"),
    1,
  );
  assert.equal(
    await scalar("select rolbypassrls from pg_roles where rolname = 'service_role'"),
    true,
  );
  const hasSupabaseAdmin =
    Number(await scalar("select count(*)::int from pg_roles where rolname = 'supabase_admin'")) > 0;
  const serviceGrants = Number(
    await scalar(`
      select count(*)::int
        from information_schema.role_table_grants
       where grantee = 'service_role' and table_schema = 'public'
    `),
  );

  if (hasSupabaseAdmin) {
    // Supabase aprovisiona service_role con privilegios administrativos y
    // supabase_admin como rol superusuario; no es un defecto del proyecto.
    assert.ok(serviceGrants > 0);
    assert.equal(
      await scalar("select rolbypassrls from pg_roles where rolname = 'supabase_admin'"),
      true,
    );
    assert.equal(
      await scalar("select rolsuper from pg_roles where rolname = 'supabase_admin'"),
      true,
    );
  } else {
    // PostgreSQL estándar local: el bootstrap no concede tablas a service_role.
    assert.equal(serviceGrants, 0);
  }

  // Común a ambas plataformas: anon sin grants de tabla y authenticated sin
  // privilegios de escritura directa en public.
  assert.equal(
    await scalar(`
      select count(*)::int
        from information_schema.role_table_grants
       where grantee = 'anon' and table_schema = 'public'
    `),
    0,
  );
  assert.equal(
    await scalar(`
      select count(*)::int
        from information_schema.role_table_grants
       where grantee = 'authenticated' and table_schema = 'public'
         and privilege_type in ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE')
    `),
    0,
  );
});

test('autorización: rol no autorizado, terminal revocado, dispositivo revocado y ajuste de inventario', async () => {
  await withTx(async () => {
    await asUser(ADMIN_A);
    const terminal = await registerTerminal();
    const revoked = await rpc('rpc_revoke_terminal', {
      terminal_id: terminal.entity_id,
      idempotency_key: key('revoke'),
    });
    assert.equal(revoked.accepted, true);

    const dining = await rpc('rpc_open_dining_session', {
      schema_version: 'dining.v1',
      dining_table_id: TABLE_1,
      terminal_id: terminal.entity_id,
      idempotency_key: key('dining'),
    });
    assert.equal(dining.accepted, false);
    assert.equal(dining.code, 'TERMINAL_INVALID');

    // Ajuste de inventario con terminal revocado: rechazo sin movimientos.
    const adjustKey = key('adj');
    const adjRevoked = await rpc('rpc_adjust_inventory', {
      schema_version: 'inventory.v1',
      warehouse_id: WH_A1,
      variant_id: AGUA_V,
      quantity_delta_minor: 1000,
      terminal_id: terminal.entity_id,
      idempotency_key: adjustKey,
    });
    assert.equal(adjRevoked.accepted, false);
    assert.equal(adjRevoked.code, 'TERMINAL_INVALID');

    await asOwner();
    assert.equal(
      await scalar('select quantity_minor from public.inventory_balances where warehouse_id = $1 and variant_id = $2', [WH_A1, AGUA_V]),
      '10000',
    );
    assert.equal(
      await scalar('select count(*)::int from public.inventory_movements where idempotency_key = $1', [adjustKey]),
      0,
    );
  });

  await withTx(async () => {
    // Terminal activo de otra organización: rechazo sin referencia cruzada.
    await asUser(ADMIN_B);
    const foreignTerminal = await registerTerminal(BRANCH_B1);
    assert.equal(foreignTerminal.accepted, true);

    await asUser(ADMIN_A);
    const foreignKey = key('adj-foreign');
    const adjForeign = await rpc('rpc_adjust_inventory', {
      schema_version: 'inventory.v1',
      warehouse_id: WH_A1,
      variant_id: AGUA_V,
      quantity_delta_minor: 1000,
      terminal_id: foreignTerminal.entity_id,
      idempotency_key: foreignKey,
    });
    assert.equal(adjForeign.accepted, false);
    assert.equal(adjForeign.code, 'TERMINAL_INVALID');

    await asOwner();
    assert.equal(
      await scalar('select quantity_minor from public.inventory_balances where warehouse_id = $1 and variant_id = $2', [WH_A1, AGUA_V]),
      '10000',
    );
    assert.equal(
      await scalar('select count(*)::int from public.inventory_movements where idempotency_key = $1', [foreignKey]),
      0,
    );
  });

  await withTx(async () => {
    await asUser(ADMIN_A);
    const terminal = await registerTerminal();
    const adjustKey = key('adj-ok');
    const payload = {
      schema_version: 'inventory.v1',
      warehouse_id: WH_A1,
      variant_id: AGUA_V,
      quantity_delta_minor: 1000,
      terminal_id: terminal.entity_id,
      reason: 'prueba extra',
      idempotency_key: adjustKey,
    };
    const ok = await rpc('rpc_adjust_inventory', payload);
    assert.equal(ok.accepted, true);
    const dup = await rpc('rpc_adjust_inventory', payload);
    assert.equal(dup.duplicate, true);
    assert.equal(dup.entity_id, ok.entity_id);

    await asOwner();
    assert.equal(
      await scalar('select quantity_minor from public.inventory_balances where warehouse_id = $1 and variant_id = $2', [WH_A1, AGUA_V]),
      '11000',
    );
    assert.equal(
      await scalar('select count(*)::int from public.inventory_movements where idempotency_key = $1', [adjustKey]),
      1,
    );
  });

  await withTx(async () => {
    await asUser(KITCHEN_A);
    await expectRejectIsolated(
      'select public.rpc_confirm_sale($1::jsonb)',
      [
        JSON.stringify({
          idempotency_key: key('sale-kitchen'),
          schema_version: 'sale.v1',
          sale: {
            id: randomUUID(),
            branch_id: BRANCH_A1,
            terminal_id: randomUUID(),
            sale_number: `K-${randomUUID().slice(0, 8)}`,
            total_currency: 'USD',
            total_minor: '350',
          },
          items: [],
          payments: [],
          inventory_consumptions: [],
        }),
      ],
      /FORBIDDEN/,
    );
  });

  await withTx(async () => {
    const device = await newDevice(TABLE_1);
    await asUser(ADMIN_A);
    const revoked = await rpc('rpc_revoke_customer_device', {
      device_id: device.deviceId,
      idempotency_key: key('revoke-dev'),
      reason: 'prueba extra',
    });
    assert.equal(revoked.accepted, true);
    await asAnon();
    await expectRejectIsolated(
      'select public.rpc_device_heartbeat($1::jsonb)',
      [JSON.stringify({ session_token: device.token })],
      /DEVICE_SESSION_INVALID/,
    );
  });
});

test('integridad: unicidad de sale_number por organización y rollback de la venta duplicada', async () => {
  await withTx(async () => {
    await asUser(ADMIN_A);
    const terminal = await registerTerminal();
    await asUser(CASHIER_A);
    const cash = await openCash(terminal.entity_id);
    const saleNumber = `DUP-${randomUUID().slice(0, 8)}`;

    const base = {
      schema_version: 'sale.v1',
      sale: {
        id: randomUUID(),
        branch_id: BRANCH_A1,
        terminal_id: terminal.entity_id,
        cash_session_id: cash.entity_id,
        dining_session_id: null,
        sale_number: saleNumber,
        total_currency: 'USD',
        total_minor: '350',
      },
      items: [
        {
          variant_id: LATTE_V,
          quantity: '1',
          unit_price_minor: '350',
          tax_minor: '0',
        },
      ],
      payments: [
        {
          method: 'EFECTIVO_USD',
          amount_minor: '350',
          currency_code: 'USD',
          original_amount_minor: '350',
          original_currency_code: 'USD',
        },
      ],
      inventory_consumptions: [
        { warehouse_id: WH_A1, variant_id: LATTE_V, quantity: '1000' },
      ],
    };

    const first = await rpc('rpc_confirm_sale', {
      ...base,
      idempotency_key: key('sale-dup-1'),
    });
    assert.equal(first.accepted, true);

    const duplicateNumber = await expectRejectIsolated(
      'select public.rpc_confirm_sale($1::jsonb)',
      [
        JSON.stringify({
          ...base,
          idempotency_key: key('sale-dup-2'),
          sale: { ...base.sale, id: randomUUID() },
        }),
      ],
      /duplicate key|unique/i,
    );
    assert.match(duplicateNumber.message, /sale_number|uq_sales_org_sale_number/i);

    await asOwner();
    assert.equal(
      await scalar('select count(*)::int from public.sales where sale_number = $1', [saleNumber]),
      1,
    );
    assert.equal(await scalar('select count(*)::int from public.payments'), 1);
    assert.equal(
      await scalar('select quantity_minor from public.inventory_balances where warehouse_id = $1 and variant_id = $2', [WH_A1, LATTE_V]),
      '4000',
    );
    assert.equal(
      await scalar(
        "select count(*)::int from public.inventory_movements where movement_type = 'SALE_CONSUMPTION' and sale_id = $1",
        [first.entity_id],
      ),
      1,
    );
  });
});
