import test, { before, after, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import pg from 'pg';
import { auditPrivileges } from '../staging/audit-privileges.mjs';

const database = process.env.AMALFI_AUDIT_TEST_DATABASE;
assert.match(database || '', /^amalfi_priv_audit_\d+$/);
assert.ok(process.env.PGPASSWORD, 'Local credentials must be supplied securely');
const client = new pg.Client({
  host: '127.0.0.1',
  port: Number(process.env.AMALFI_AUDIT_TEST_PORT || 55432),
  user: 'postgres',
  password: process.env.PGPASSWORD,
  database,
  connectionTimeoutMillis: 15000,
});

const authFunctions = [
  'rpc_register_terminal', 'rpc_revoke_terminal', 'rpc_confirm_sale',
  'rpc_adjust_inventory', 'rpc_open_cash_session', 'rpc_close_cash_session',
  'rpc_open_dining_session', 'rpc_add_dining_item', 'rpc_send_production',
  'rpc_update_production_status', 'rpc_create_pairing_code',
  'rpc_revoke_customer_device', 'rpc_pull_catalog',
];
const anonFunctions = [
  'rpc_renew_device_session', 'rpc_device_heartbeat', 'rpc_claim_pairing_code',
  'rpc_device_menu', 'rpc_submit_customer_order', 'rpc_customer_order_status',
  'rpc_cancel_customer_order',
];
const appFunctions = [
  'current_profile_id()', 'current_organization_id()',
  'has_permission_in(uuid, text)', 'branch_allowed(uuid, uuid)',
  'production_station_allows(text)',
];

before(async () => { await client.connect(); });
after(async () => { await client.end(); });
beforeEach(async () => {
  await client.query('begin');
  await client.query(`
    create schema app;
    grant usage on schema app to authenticated;
    alter default privileges for role postgres revoke execute on functions from public;
  `);
  for (const [schema, role, signatures] of [
    ['app', 'authenticated', appFunctions],
    ['public', 'authenticated', authFunctions.map((name) => `${name}(jsonb)`)],
    ['public', 'anon', anonFunctions.map((name) => `${name}(jsonb)`)],
  ]) {
    for (const signature of signatures) {
      await client.query(`create function ${schema}.${signature} returns integer language sql as 'select 1';
        grant execute on function ${schema}.${signature} to ${role}`);
    }
  }
});
afterEach(async () => { await client.query('rollback'); });

async function audit() {
  const lines = [];
  const result = await auditPrivileges(client, (line) => lines.push(line));
  return { ...result, lines };
}
function failure(result, fragment) {
  assert.ok(result.results.some((r) => r.level === 'FAIL' && r.name.includes(fragment)),
    result.lines.join('\n'));
}

test('strict signature whitelist passes with no warnings', async () => {
  const result = await audit();
  assert.equal(result.failed, 0, result.lines.join('\n'));
  assert.equal(result.warnings, 0, result.lines.join('\n'));
});
test('allowed authenticated SELECT on public tables is preserved', async () => {
  await client.query('create table public.audit_fixture (id integer); grant select on public.audit_fixture to authenticated');
  const result = await audit();
  assert.equal(result.failed, 0, result.lines.join('\n'));
});
test('same-name overload is not allowed', async () => {
  await client.query("create function public.rpc_confirm_sale(text) returns integer language sql as 'select 1'; grant execute on function public.rpc_confirm_sale(text) to authenticated");
  const result = await audit();
  failure(result, '13 RPC');
  assert.ok(result.lines.some((line) => line.includes('rpc_confirm_sale(text)')));
});
test('missing expected signature fails instead of approving an empty whitelist', async () => {
  await client.query('revoke execute on function public.rpc_confirm_sale(jsonb) from authenticated');
  const result = await audit();
  failure(result, '13 RPC');
  assert.ok(result.lines.some((line) => line.includes('ausente: public.rpc_confirm_sale(jsonb)')));
});
test('unexpected executable procedure is rejected', async () => {
  await client.query("create procedure public.audit_fixture() language sql as 'select 1'; grant execute on procedure public.audit_fixture() to anon");
  failure(await audit(), '7 RPC');
});
test('implicit PUBLIC EXECUTE on a newly created function is rejected', async () => {
  await client.query("alter default privileges for role postgres grant execute on functions to public; create function public.audit_fixture() returns integer language sql as 'select 1'");
  failure(await audit(), 'PUBLIC sin EXECUTE');
});

for (const [name, sql, fragment] of [
  ['PUBLIC table grant', 'create table public.audit_fixture(id integer); grant select on public.audit_fixture to public', 'anon sin privilegios'],
  ['column-only write', 'create table public.audit_fixture(id integer); grant update(id) on public.audit_fixture to authenticated', 'authenticated solo SELECT'],
  ['REFERENCES privilege', 'create table public.audit_fixture(id integer); grant references on public.audit_fixture to authenticated', 'authenticated solo SELECT'],
  ['TRIGGER privilege', 'create table public.audit_fixture(id integer); grant trigger on public.audit_fixture to authenticated', 'authenticated solo SELECT'],
  ['PUBLIC sequence grant', 'create sequence public.audit_fixture; grant usage on sequence public.audit_fixture to public', 'anon sin privilegios'],
  ['app table SELECT', 'create table app.audit_fixture(id integer); grant select on app.audit_fixture to authenticated', 'authenticated solo SELECT'],
]) {
  test(`rejects effective ${name}`, async () => {
    await client.query(sql);
    failure(await audit(), fragment);
  });
}

for (const [kind, statement, fragment] of [
  ['table', 'create table public.audit_fixture(id integer); grant update on public.audit_fixture to amalfi_priv_inherited', 'authenticated solo SELECT'],
  ['sequence', 'create sequence public.audit_fixture; grant usage on sequence public.audit_fixture to amalfi_priv_inherited', 'authenticated solo SELECT'],
]) {
  test(`rejects inherited ${kind} privilege`, async () => {
    await client.query(`create role amalfi_priv_inherited nologin; grant amalfi_priv_inherited to authenticated; ${statement}`);
    failure(await audit(), fragment);
  });
}

test('absent global default ACL uses PostgreSQL implicit PUBLIC EXECUTE', async () => {
  await client.query('alter default privileges for role postgres grant execute on functions to public');
  const { rows } = await client.query("select count(*)::int as count from pg_default_acl where defaclrole = 'postgres'::regrole and defaclnamespace = 0 and defaclobjtype = 'f'");
  assert.equal(rows[0].count, 0);
  failure(await audit(), 'default privileges efectivos');
});
for (const [name, sql] of [
  ['schema additive EXECUTE', 'alter default privileges for role postgres in schema app grant execute on functions to public'],
  ['authenticated table REFERENCES', 'alter default privileges for role postgres in schema public grant references on tables to authenticated'],
  ['anon sequence USAGE', 'alter default privileges for role postgres in schema public grant usage on sequences to anon'],
  ['app table SELECT', 'alter default privileges for role postgres in schema app grant select on tables to authenticated'],
  ['inherited future EXECUTE', 'create role amalfi_priv_inherited nologin; grant amalfi_priv_inherited to authenticated; alter default privileges for role postgres in schema app grant execute on functions to amalfi_priv_inherited'],
]) {
  test(`rejects forbidden default ${name}`, async () => {
    await client.query(sql);
    failure(await audit(), 'default privileges efectivos');
  });
}
for (const [name, sql, fragment] of [
  ['inherited function EXECUTE', "create role amalfi_priv_inherited nologin; grant amalfi_priv_inherited to authenticated; create function public.audit_fixture() returns integer language sql as 'select 1'; grant execute on function public.audit_fixture() to amalfi_priv_inherited", '13 RPC'],
  ['anon column-only SELECT', 'create table public.audit_fixture(id integer); grant select(id) on public.audit_fixture to anon', 'anon sin privilegios'],
  ['authenticated sequence UPDATE', 'create sequence public.audit_fixture; grant update on sequence public.audit_fixture to authenticated', 'authenticated solo SELECT'],
  ['inherited schema CREATE', 'create role amalfi_priv_inherited nologin; grant amalfi_priv_inherited to authenticated; grant create on schema app to amalfi_priv_inherited', 'sin CREATE'],
  ['PUBLIC view SELECT', 'create view public.audit_fixture as select 1 as id; grant select on public.audit_fixture to public', 'anon sin privilegios'],
]) {
  test(`rejects effective ${name}`, async () => {
    await client.query(sql);
    failure(await audit(), fragment);
  });
}

test('supabase_admin with only implicit defaults is a warning, not absent', async () => {
  await client.query('create role supabase_admin nologin');
  const result = await audit();
  assert.equal(result.failed, 0, result.lines.join('\n'));
  assert.equal(result.warnings, 1, result.lines.join('\n'));
  assert.ok(result.lines.some((line) => line.includes('defaults implícitos')));
});
