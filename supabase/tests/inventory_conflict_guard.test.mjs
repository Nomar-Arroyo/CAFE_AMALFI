import { describe, test, before, after, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import pg from 'pg';

// SQL unit fixtures only: authorization helpers and inventory delegation are synthetic, not full RLS/backend or commercial inventory integration.
const database = process.env.AMALFI_INVENTORY_TEST_DATABASE;
assert.match(database || '', /^amalfi_priv_audit_\d+$/, 'An explicitly named disposable local audit database is required');
assert.ok(process.env.PGPASSWORD, 'Supply the local PostgreSQL password through PGPASSWORD');
const patched = process.env.AMALFI_INVENTORY_PATCH === '1';
const migration9 = await readFile(new URL('../migrations/20261213090200_0009_rpc_branch_checks.sql', import.meta.url), 'utf8');
const migration10 = await readFile(new URL('../migrations/20261213090300_0010_internal_helpers.sql', import.meta.url), 'utf8');

function definition(source, qualifiedName) {
  const marker = `create or replace function ${qualifiedName}(`;
  const start = source.indexOf(marker);
  assert.notEqual(start, -1, `Missing actual SQL definition: ${qualifiedName}`);
  assert.equal(source.indexOf(marker, start + marker.length), -1, `Ambiguous SQL definition: ${qualifiedName}`);
  const rest = source.slice(start);
  const opening = /\bas\s+(\$[A-Za-z_0-9]*\$)/i.exec(rest);
  assert.ok(opening, `Missing SQL function body: ${qualifiedName}`);
  const bodyStart = opening.index + opening[0].length;
  const end = rest.indexOf(opening[1], bodyStart);
  assert.notEqual(end, -1, `Unterminated SQL function: ${qualifiedName}`);
  const terminator = /^\s*;/.exec(rest.slice(end + opening[1].length));
  assert.ok(terminator, `Missing SQL function terminator: ${qualifiedName}`);
  return rest.slice(0, end + opening[1].length + terminator[0].length);
}

const unsafeWrapper = migration9.split(/\r?\n/).slice(185, 245).join('\n');
assert.equal(unsafeWrapper, definition(migration9.replaceAll('\r\n', '\n'), 'public.rpc_adjust_inventory'));
const wrapper = patched
  ? await readFile(new URL('../staging/inventory-conflict-guard.sql', import.meta.url), 'utf8')
  : unsafeWrapper;
const actualHelpers = ['operation_branch', 'receipt_branch_allowed', 'lookup_receipt', 'finish_conflict']
  .map((name) => definition(migration10, `app.${name}`)).join('\n');
const client = new pg.Client({
  host: '127.0.0.1', port: 55432, user: 'postgres', database,
  password: process.env.PGPASSWORD, ssl: false, connectionTimeoutMillis: 15000,
  options: '-c statement_timeout=10000 -c lock_timeout=2000',
});

const ids = {
  org: '10000000-0000-4000-8000-000000000001',
  foreignOrg: '10000000-0000-4000-8000-000000000002',
  a1: '20000000-0000-4000-8000-000000000001',
  a2: '20000000-0000-4000-8000-000000000002',
  foreignBranch: '20000000-0000-4000-8000-000000000003',
  manager: '30000000-0000-4000-8000-000000000001',
  low: '30000000-0000-4000-8000-000000000002',
  w1: '40000000-0000-4000-8000-000000000001',
  w2: '40000000-0000-4000-8000-000000000002',
  active: '50000000-0000-4000-8000-000000000001',
  revoked: '50000000-0000-4000-8000-000000000002',
  revokedA2: '50000000-0000-4000-8000-000000000003',
  foreign: '50000000-0000-4000-8000-000000000004',
  missing: '50000000-0000-4000-8000-000000000099',
  balance: '60000000-0000-4000-8000-000000000001',
  balanceA2: '60000000-0000-4000-8000-000000000002',
  operation: '70000000-0000-4000-8000-000000000001',
  entity: '70000000-0000-4000-8000-000000000002',
  variant: '80000000-0000-4000-8000-000000000001',
};
const key = 'inventory-guard-fixture-key';
const conflictMessage = 'Original stock conflict must not be overwritten';

const fixtureSQL = `
  do $$ begin
    if not exists (select 1 from pg_roles where rolname = 'authenticated') then
      create role authenticated nologin nosuperuser nobypassrls;
    end if;
    if not exists (select 1 from pg_roles where rolname = 'anon') then
      create role anon nologin nosuperuser nobypassrls;
    end if;
  end $$;
  create schema app authorization postgres;
  revoke all on schema app from public, anon, authenticated;
  revoke all on schema public from public, anon, authenticated;
  grant usage on schema app, public to authenticated;
  alter default privileges for role postgres revoke execute on functions from public;
  create table app.fixture_profiles (id uuid primary key, organization_id uuid not null);
  create table app.fixture_permissions (profile_id uuid, permission text);
  create table app.fixture_branches (profile_id uuid, organization_id uuid, branch_id uuid);
  create table app.fixture_delegations (id uuid primary key default gen_random_uuid(), payload jsonb);
  create table public.branches (id uuid primary key, organization_id uuid not null);
  create table public.warehouses (id uuid primary key, organization_id uuid not null, branch_id uuid);
  create table public.terminals (id uuid primary key, organization_id uuid not null, branch_id uuid, status text);
  create table public.inventory_balances (
    id uuid primary key, organization_id uuid, warehouse_id uuid,
    variant_id uuid, quantity_minor bigint, reserved_minor bigint, version bigint
  );
  create table public.inventory_movements (
    id uuid primary key default gen_random_uuid(), organization_id uuid,
    warehouse_id uuid, variant_id uuid, quantity_minor bigint, idempotency_key text
  );
  create table public.sync_operations (
    id uuid primary key default gen_random_uuid(), organization_id uuid not null,
    branch_id uuid, terminal_id uuid, operation_type text not null,
    entity_type text not null, entity_id uuid not null, idempotency_key text not null,
    schema_version text not null, payload jsonb not null,
    status text not null default 'APPLIED' check (status in ('APPLIED', 'CONFLICT', 'REJECTED')),
    conflict_code text, applied_at timestamptz not null default now(),
    created_at timestamptz not null default now(), unique (organization_id, idempotency_key)
  );
  create table public.sync_receipts (
    id uuid primary key default gen_random_uuid(), organization_id uuid not null,
    branch_id uuid, terminal_id uuid, sync_operation_id uuid references public.sync_operations(id),
    idempotency_key text not null, operation_type text not null, entity_id uuid not null,
    result_status text not null default 'accepted', remote_version bigint not null default 1,
    payload_hash text, accepted boolean not null default true,
    received_at timestamptz not null default now(), unique (organization_id, idempotency_key)
  );
  create table public.audit_logs (
    id uuid primary key default gen_random_uuid(), organization_id uuid, branch_id uuid,
    terminal_id uuid, profile_id uuid, action text, entity_type text, entity_id uuid,
    reason text, before_json jsonb, after_json jsonb, occurred_at timestamptz not null default now()
  );
  create function app.current_profile_id() returns uuid
    language sql stable security definer set search_path = pg_catalog
    as $$ select nullif(current_setting('amalfi.fixture_profile', true), '')::uuid $$;
  create function app.current_organization_id() returns uuid
    language sql stable security definer set search_path = pg_catalog
    as $$ select organization_id from app.fixture_profiles where id = app.current_profile_id() $$;
  create function app.require_profile() returns uuid
    language plpgsql stable security definer set search_path = pg_catalog as $$
    begin
      if app.current_profile_id() is null or app.current_organization_id() is null then
        raise exception 'UNAUTHENTICATED: fixture profile required'
          using errcode = 'P0001', hint = 'UNAUTHENTICATED';
      end if;
      return app.current_profile_id();
    end $$;
  create function app.assert_permission(p_permission text) returns void
    language plpgsql stable security definer set search_path = pg_catalog as $$
    begin
      if not exists (select 1 from app.fixture_permissions
                     where profile_id = app.current_profile_id() and permission = p_permission) then
        raise exception 'FORBIDDEN: missing fixture permission %', p_permission
          using errcode = 'P0001', hint = 'FORBIDDEN';
      end if;
    end $$;
  create function app.branch_allowed(p_org uuid, p_branch uuid) returns boolean
    language sql stable security definer set search_path = pg_catalog as $$
    select p_org is not distinct from app.current_organization_id()
       and exists (select 1 from app.fixture_branches
                    where profile_id = app.current_profile_id()
                      and organization_id = p_org and branch_id = p_branch)
    $$;
  create function app.assert_branch_allowed(p_org uuid, p_branch uuid) returns void
    language plpgsql stable security definer set search_path = pg_catalog as $$
    begin
      if not app.branch_allowed(p_org, p_branch) then
        raise exception 'FORBIDDEN: branch outside fixture scope'
          using errcode = 'P0001', hint = 'FORBIDDEN';
      end if;
    end $$;
  create function app.conflict(p_code text, p_message text) returns void
    language plpgsql security definer set search_path = pg_catalog as $$
    begin
      raise exception '%: %', p_code, p_message using errcode = 'P0001', hint = p_code;
    end $$;
`;
const internalSQL = `
  create function app.rpc_adjust_inventory_internal(p_payload jsonb) returns jsonb
    language plpgsql security definer set search_path = public, pg_temp as $$
    declare v_receipt jsonb;
    begin
      perform app.require_profile();
      perform app.assert_permission('inventory.manage');
      v_receipt := app.lookup_receipt(app.current_organization_id(), p_payload->>'idempotency_key');
      if v_receipt is not null then return v_receipt; end if;
      insert into app.fixture_delegations(payload) values (p_payload);
      return jsonb_build_object('accepted', true, 'duplicate', false,
                               'delegated', true, 'idempotency_key', p_payload->>'idempotency_key');
    end $$;
`;

async function requireEmptyDatabase() {
  const { rows: [row] } = await client.query(`
    select current_database() as database, current_user as owner,
           host(inet_server_addr()) as host, inet_server_port() as port,
           (select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
             where n.nspname = 'public') as relations,
           (select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public') as functions,
           exists(select 1 from pg_namespace where nspname = 'app') as app_exists
  `);
  assert.deepEqual(row, {
    database, owner: 'postgres', host: '127.0.0.1', port: 55432,
    relations: 0, functions: 0, app_exists: false,
  }, 'Refuse to run against anything except an empty disposable local audit database');
}

async function setup() {
  await client.query(fixtureSQL);
  await client.query(actualHelpers);
  await client.query(internalSQL);
  await client.query(wrapper);
  if (!patched) {
    await client.query(`revoke all on function public.rpc_adjust_inventory(jsonb) from public, anon, authenticated;
      grant execute on function public.rpc_adjust_inventory(jsonb) to authenticated`);
  }
  await client.query(`
    revoke all on all functions in schema app from public, anon, authenticated;
    revoke all on all tables in schema app, public from public, anon, authenticated;
    insert into app.fixture_profiles values ('${ids.manager}', '${ids.org}'), ('${ids.low}', '${ids.org}');
    insert into app.fixture_permissions values ('${ids.manager}', 'inventory.manage'), ('${ids.low}', 'inventory.read');
    insert into app.fixture_branches values ('${ids.manager}', '${ids.org}', '${ids.a1}'), ('${ids.low}', '${ids.org}', '${ids.a1}');
    insert into public.branches values ('${ids.a1}', '${ids.org}'), ('${ids.a2}', '${ids.org}'), ('${ids.foreignBranch}', '${ids.foreignOrg}');
    insert into public.warehouses values ('${ids.w1}', '${ids.org}', '${ids.a1}'), ('${ids.w2}', '${ids.org}', '${ids.a2}');
    insert into public.terminals values
      ('${ids.active}', '${ids.org}', '${ids.a1}', 'active'),
      ('${ids.revoked}', '${ids.org}', '${ids.a1}', 'revoked'),
      ('${ids.revokedA2}', '${ids.org}', '${ids.a2}', 'revoked'),
      ('${ids.foreign}', '${ids.foreignOrg}', '${ids.foreignBranch}', 'active');
    insert into public.inventory_balances values
      ('${ids.balance}', '${ids.org}', '${ids.w1}', '${ids.variant}', 100, 5, 7),
      ('${ids.balanceA2}', '${ids.org}', '${ids.w2}', '${ids.variant}', 200, 0, 5);
  `);
  await profile(ids.manager);
}

async function profile(id) {
  await client.query("select set_config('amalfi.fixture_profile', $1, true)", [id]);
}
function payload(terminal = ids.active, overrides = {}) {
  return {
    warehouse_id: ids.w1, branch_id: ids.a1, variant_id: ids.variant,
    terminal_id: terminal, idempotency_key: key, schema_version: 'inventory.v1',
    quantity_delta_minor: 4, reason: 'SQL guard regression fixture', ...overrides,
  };
}
async function seedOperation({
  status = 'APPLIED', branch = ids.a1, terminal = ids.revoked,
  original = payload(terminal), operationType = 'adjust_inventory', receiptBranch = branch,
  organization = ids.org, entityType = 'operation', entityId = ids.entity,
} = {}) {
  await client.query(`
    insert into public.sync_operations(
      id, organization_id, branch_id, terminal_id, operation_type, entity_type, entity_id,
      idempotency_key, schema_version, payload, status, conflict_code, applied_at, created_at
    ) values ($1, $2, $3, $4, $5, $11, $6, $7, 'inventory.v1', $8, $9, $10,
              '2026-12-13T09:00:00Z', '2026-12-13T08:59:00Z')
  `, [ids.operation, organization, branch, terminal, operationType, entityId, key, original,
    status, status === 'CONFLICT' ? 'INSUFFICIENT_STOCK' : null, entityType]);
  if (status === 'APPLIED') {
    await client.query(`
      insert into public.sync_receipts(
        organization_id, branch_id, terminal_id, sync_operation_id, idempotency_key,
        operation_type, entity_id, remote_version, accepted
      ) values ($1, $2, $3, $4, $5, $6, $7, 17, true)
    `, [organization, receiptBranch, terminal, ids.operation, key, operationType, entityId]);
  } else if (status === 'CONFLICT') {
    await client.query(`
      insert into public.audit_logs(organization_id, branch_id, terminal_id, profile_id,
        action, entity_type, entity_id, reason, after_json, occurred_at)
      values ($1, $2, $3, $4, 'SYNC_OPERATION_CONFLICT', $5, $6, 'INSUFFICIENT_STOCK', $7,
              '2026-12-13T09:00:00Z')
    `, [organization, branch, terminal, ids.manager, operationType, ids.operation,
      { code: 'INSUFFICIENT_STOCK', message: conflictMessage }]);
  }
}

async function state() {
  const result = {};
  for (const table of ['sync_operations', 'sync_receipts', 'audit_logs', 'inventory_movements', 'inventory_balances']) {
    const { rows } = await client.query(`select to_jsonb(t) as row from public.${table} t order by id`);
    result[table] = rows.map(({ row }) => row);
  }
  const { rows } = await client.query('select to_jsonb(t) as row from app.fixture_delegations t order by id');
  result.delegations = rows.map(({ row }) => row);
  return result;
}
async function invoke(input) {
  await client.query('savepoint inventory_fixture_call');
  try {
    await client.query('set local role authenticated');
    const { rows: [row] } = await client.query('select public.rpc_adjust_inventory($1::jsonb) as receipt', [input]);
    await client.query('reset role');
    await client.query('release savepoint inventory_fixture_call');
    return { receipt: row.receipt, error: null };
  } catch (error) {
    await client.query('rollback to savepoint inventory_fixture_call');
    await client.query('release savepoint inventory_fixture_call');
    return { receipt: undefined, error };
  }
}
async function forbiddenUnchanged(input) {
  const beforeState = await state();
  const outcome = await invoke(input);
  assert.deepEqual(await state(), beforeState, 'Denied calls must leave full operation/receipt/audit/stock/delegation rows unchanged');
  assert.equal(outcome.receipt, undefined, 'No receipt or operation metadata may be returned');
  assert.equal(outcome.error?.code, 'P0001', outcome.error?.message);
  assert.equal(outcome.error?.hint, 'FORBIDDEN', outcome.error?.message);
  return outcome.error;
}
async function receiptUnchanged(input, expected) {
  const beforeState = await state();
  const outcome = await invoke(input);
  assert.deepEqual(await state(), beforeState, 'Replay must not alter full rows, add audit, or delegate');
  assert.equal(outcome.error, null, outcome.error?.message);
  assert.deepEqual(outcome.receipt, expected);
}

function acceptedReceipt(operationType = 'adjust_inventory') {
  return {
    accepted: true, duplicate: true, operation_id: ids.operation, operation_type: operationType,
    entity_id: ids.entity, idempotency_key: key, remote_version: 17, applied_at: '2026-12-13T09:00:00+00:00',
  };
}
function conflictReceipt() {
  return { accepted: false, code: 'INSUFFICIENT_STOCK', message: conflictMessage,
    operation_id: ids.operation, idempotency_key: key };
}

describe(`inventory conflict guard SQL unit fixtures (${patched ? 'candidate patch' : 'unsafe 0009 baseline'})`, { concurrency: false }, () => {
  let connected = false;
  before(async () => {
    await client.connect();
    connected = true;
    await requireEmptyDatabase();
  });
  after(async () => { if (connected) await client.end(); });
  beforeEach(async () => {
    await requireEmptyDatabase();
    await client.query('begin');
    await client.query("set local timezone = 'UTC'");
    await setup();
  });
  afterEach(async () => { if (connected) await client.query('rollback'); });

  test('authenticated has only the public jsonb RPC entry point, owned SECURITY DEFINER by postgres', async () => {
    const { rows } = await client.query(`
      select n.nspname as schema, p.proname as name, p.prosecdef as definer,
             pg_get_userbyid(p.proowner) as owner, pg_get_function_identity_arguments(p.oid) as arguments,
             has_function_privilege('authenticated', p.oid, 'execute') as auth_execute,
             has_function_privilege('anon', p.oid, 'execute') as anon_execute,
             exists(select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                     where a.grantee = 0 and a.privilege_type = 'EXECUTE') as public_execute
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname in ('app', 'public') order by n.nspname, p.proname
    `);
    const rpc = rows.filter((row) => row.schema === 'public');
    assert.equal(rpc.length, 1);
    assert.deepEqual(rpc[0], { schema: 'public', name: 'rpc_adjust_inventory', definer: true,
      owner: 'postgres', arguments: 'p_payload jsonb', auth_execute: true, anon_execute: false, public_execute: false });
    assert.ok(rows.every((row) => row.definer && row.owner === 'postgres' && !row.anon_execute && !row.public_execute));
    assert.ok(rows.filter((row) => row.schema === 'app').every((row) => !row.auth_execute));
    const { rows: [privileges] } = await client.query(`
      select has_schema_privilege('authenticated', 'app', 'usage') as app_usage,
             has_schema_privilege('authenticated', 'app', 'create') as app_create,
             has_schema_privilege('authenticated', 'public', 'create') as public_create,
             (select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
               where n.nspname in ('app', 'public')
                 and has_table_privilege('authenticated', c.oid, 'select,insert,update,delete,truncate,references,trigger')) as accessible_tables,
             (select rolsuper or rolbypassrls from pg_roles where rolname = 'authenticated') as privileged_role
    `);
    assert.deepEqual(privileges, { app_usage: true, app_create: false, public_create: false,
      accessible_tables: 0, privileged_role: false });
  });

  for (const terminal of ['missing', 'revoked', 'foreign']) {
    for (const status of [null, 'APPLIED', 'CONFLICT', 'REJECTED']) {
      test(`low permission, ${terminal} terminal, ${status || 'new'} key: FORBIDDEN with no writes or metadata`, async () => {
        if (status) await seedOperation({ status });
        await profile(ids.low);
        const error = await forbiddenUnchanged(payload(ids[terminal]));
        assert.match(error.message, /inventory\.manage/, 'Permission must be checked before terminal conflict handling');
      });
    }
  }

  for (const status of ['APPLIED', 'CONFLICT', 'REJECTED']) {
    for (const operationType of ['adjust_inventory', 'confirm_sale']) {
      for (const terminal of ['active', 'missing']) {
        test(`A1 cannot replay A2 ${status}/${operationType} using an A1 payload and ${terminal} terminal`, async () => {
          await seedOperation({ status, operationType, branch: ids.a2, terminal: ids.revokedA2,
            original: payload(ids.revokedA2, { warehouse_id: ids.w2, branch_id: ids.a2 }) });
          await forbiddenUnchanged(payload(ids[terminal]));
        });
      }
    }
  }

  for (const status of ['APPLIED', 'CONFLICT', 'REJECTED']) {
    test(`null stored branch derives original A2 warehouse for ${status}, never incoming A1 payload`, async () => {
      await seedOperation({ status, branch: null, terminal: null, receiptBranch: null,
        original: { warehouse_id: ids.w2 } });
      await forbiddenUnchanged(payload(ids.missing));
    });
    test(`unresolvable existing ${status} operation branch fails closed, without adopting incoming A1`, async () => {
      await seedOperation({ status, branch: null, terminal: null, receiptBranch: null, original: {} });
      await forbiddenUnchanged(payload(ids.missing));
    });
  }

  test('null stored branch resolves stored A2 terminal before an original or incoming A1 payload', async () => {
    await seedOperation({ status: 'REJECTED', branch: null, terminal: ids.revokedA2, original: payload(ids.active) });
    await forbiddenUnchanged(payload(ids.missing));
  });

  test('null stored branch resolves the stored A2 inventory entity when terminal and original payload cannot resolve it', async () => {
    await seedOperation({ status: 'REJECTED', branch: null, terminal: null, original: {},
      entityType: 'inventory_balance', entityId: ids.balanceA2 });
    await forbiddenUnchanged(payload(ids.missing));
  });

  test('own accepted receipt remains accepted when its terminal is revoked, with actual lookup_receipt shape', async () => {
    await seedOperation({ terminal: ids.revoked, receiptBranch: null });
    await receiptUnchanged(payload(ids.revoked), acceptedReceipt());
  });

  for (const terminal of ['revoked', 'missing']) {
    test(`own original conflict is unchanged on ${terminal} terminal replay, with no extra audit`, async () => {
      await seedOperation({ status: 'CONFLICT' });
      await receiptUnchanged(payload(ids[terminal]), conflictReceipt());
    });
  }

  for (const terminal of ['missing', 'revoked', 'foreign']) {
    test(`authorized new ${terminal} terminal creates exactly one conflict, no stock; replay is read-only`, async () => {
      const beforeState = await state();
      const input = payload(ids[terminal]);
      const outcome = await invoke(input);
      assert.equal(outcome.error, null, outcome.error?.message);
      const afterState = await state();
      assert.equal(afterState.sync_operations.length, 1);
      assert.equal(afterState.audit_logs.length, 1);
      assert.deepEqual(afterState.sync_receipts, beforeState.sync_receipts);
      assert.deepEqual(afterState.inventory_movements, beforeState.inventory_movements);
      assert.deepEqual(afterState.inventory_balances, beforeState.inventory_balances);
      assert.deepEqual(afterState.delegations, beforeState.delegations);
      const op = afterState.sync_operations[0];
      const audit = afterState.audit_logs[0];
      assert.match(op.id, /^[0-9a-f-]{36}$/);
      assert.equal(op.organization_id, ids.org);
      assert.equal(op.branch_id, ids.a1);
      assert.equal(op.terminal_id, null);
      assert.equal(op.operation_type, 'adjust_inventory');
      assert.equal(op.entity_type, 'operation');
      assert.equal(op.idempotency_key, key);
      assert.equal(op.schema_version, 'inventory.v1');
      assert.equal(op.status, 'CONFLICT');
      assert.equal(op.conflict_code, 'TERMINAL_INVALID');
      assert.deepEqual(op.payload, input);
      assert.equal(audit.organization_id, ids.org);
      assert.equal(audit.branch_id, ids.a1);
      assert.equal(audit.terminal_id, null);
      assert.equal(audit.profile_id, ids.manager);
      assert.equal(audit.entity_id, op.id);
      assert.equal(audit.action, 'SYNC_OPERATION_CONFLICT');
      assert.equal(audit.entity_type, 'adjust_inventory');
      assert.equal(audit.reason, 'TERMINAL_INVALID');
      assert.deepEqual(outcome.receipt, { accepted: false, code: 'TERMINAL_INVALID',
        message: audit.after_json.message, operation_id: op.id, idempotency_key: key });
      assert.equal(audit.after_json.code, 'TERMINAL_INVALID');
      assert.equal(typeof audit.after_json.message, 'string');
      assert.ok(audit.after_json.message.length > 0);
      await receiptUnchanged(input, outcome.receipt);
    });
  }

  test('normal active authorized request delegates once to the synthetic internal adjustment, not commercial stock logic', async () => {
    const beforeState = await state();
    const input = payload();
    const outcome = await invoke(input);
    assert.equal(outcome.error, null, outcome.error?.message);
    assert.deepEqual(outcome.receipt, { accepted: true, duplicate: false, delegated: true, idempotency_key: key });
    const afterState = await state();
    assert.equal(afterState.delegations.length, 1);
    assert.deepEqual(afterState.delegations[0].payload, input);
    assert.deepEqual({ ...afterState, delegations: [] }, beforeState);
  });

  test('known revoked A2 terminal is forbidden to A1 before terminal status can create a conflict', async () => {
    await forbiddenUnchanged(payload(ids.revokedA2));
  });

  test('new invalid terminal cannot derive an unauthorized branch from the incoming payload', async () => {
    await forbiddenUnchanged(payload(ids.missing, { warehouse_id: null, branch_id: ids.a2 }));
  });

  test('own REJECTED operation without a reusable receipt is preserved and denied', async () => {
    await seedOperation({ status: 'REJECTED' });
    await forbiddenUnchanged(payload(ids.missing));
  });

  for (const accepted of [false, true]) {
    test(`insert-time key collision ${accepted ? 'returns an authorized accepted receipt' : 'denies an unauthorized operation'}, without overwrite`, async () => {
      const branch = accepted ? ids.a1 : ids.a2;
      await client.query(`
        create function app.fixture_insert_collision() returns trigger
          language plpgsql as $$
        begin
          if new.status = 'CONFLICT' and current_setting('amalfi.fixture_collision', true) = '1' then
            perform set_config('amalfi.fixture_collision', '0', true);
            insert into public.sync_operations(
              id, organization_id, branch_id, terminal_id, operation_type, entity_type, entity_id,
              idempotency_key, schema_version, payload, status, applied_at
            ) values (
              '${ids.operation}', new.organization_id, '${branch}', null, 'adjust_inventory',
              'operation', '${ids.entity}', new.idempotency_key, 'inventory.v1',
              jsonb_build_object('branch_id', '${branch}'), '${accepted ? 'APPLIED' : 'REJECTED'}',
              '2026-12-13T09:00:00Z'
            );
            if ${accepted} then
              insert into public.sync_receipts(
                organization_id, branch_id, sync_operation_id, idempotency_key,
                operation_type, entity_id, remote_version, accepted
              ) values (
                new.organization_id, '${branch}', '${ids.operation}', new.idempotency_key,
                'adjust_inventory', '${ids.entity}', 17, true
              );
            end if;
          end if;
          return new;
        end $$;
        create trigger fixture_insert_collision before insert on public.sync_operations
          for each row execute function app.fixture_insert_collision();
        select set_config('amalfi.fixture_collision', '1', true);
      `);
      if (!accepted) {
        await forbiddenUnchanged(payload(ids.missing));
        return;
      }
      const beforeState = await state();
      const outcome = await invoke(payload(ids.missing));
      assert.equal(outcome.error, null, outcome.error?.message);
      assert.deepEqual(outcome.receipt, acceptedReceipt());
      const afterState = await state();
      assert.equal(afterState.sync_operations.length, 1);
      assert.equal(afterState.sync_operations[0].status, 'APPLIED');
      assert.equal(afterState.sync_receipts.length, 1);
      for (const table of ['audit_logs', 'inventory_movements', 'inventory_balances', 'delegations']) {
        assert.deepEqual(afterState[table], beforeState[table]);
      }
    });
  }

  test('same key in another organization does not authorize replay or block a new own-organization conflict', async () => {
    await seedOperation({ organization: ids.foreignOrg, branch: ids.foreignBranch, terminal: ids.foreign,
      original: { branch_id: ids.foreignBranch }, receiptBranch: ids.foreignBranch });
    const beforeState = await state();
    const outcome = await invoke(payload(ids.missing));
    assert.equal(outcome.error, null, outcome.error?.message);
    assert.equal(outcome.receipt.accepted, false);
    assert.equal(outcome.receipt.code, 'TERMINAL_INVALID');
    assert.notEqual(outcome.receipt.operation_id, ids.operation);
    const afterState = await state();
    assert.equal(afterState.sync_operations.length, 2);
    assert.deepEqual(afterState.sync_operations.find((row) => row.id === ids.operation), beforeState.sync_operations[0]);
    assert.equal(afterState.sync_operations.find((row) => row.id === outcome.receipt.operation_id).organization_id, ids.org);
    assert.equal(afterState.audit_logs.length, 1);
    for (const table of ['sync_receipts', 'inventory_movements', 'inventory_balances', 'delegations']) {
      assert.deepEqual(afterState[table], beforeState[table]);
    }
  });
});
