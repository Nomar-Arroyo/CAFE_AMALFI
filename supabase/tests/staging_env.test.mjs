import test, { afterEach, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { assertStagingTarget, loadStagingEnv, strictTlsConfig, EXPECTED_REF, PRODUCTION_REF } from '../staging/lib/staging-env.mjs';

const keys = ['SUPABASE_URL', 'DATABASE_URL', 'SUPABASE_PROJECT_REF', 'STAGING_ENV_FILE', 'SUPABASE_DB_CA_PATH', 'STAGING_ALLOW_INSECURE_TLS'];
let previous;
beforeEach(() => {
  previous = Object.fromEntries(keys.map((key) => [key, process.env[key]]));
  for (const key of keys) delete process.env[key];
  process.env.SUPABASE_URL = `https://${EXPECTED_REF}.supabase.co`;
  process.env.SUPABASE_PROJECT_REF = EXPECTED_REF;
  process.env.DATABASE_URL = `postgres://postgres.${EXPECTED_REF}:synthetic@aws-2-us-east-1.pooler.supabase.com:5432/postgres`;
});
afterEach(() => {
  for (const key of keys) {
    if (previous[key] === undefined) delete process.env[key];
    else process.env[key] = previous[key];
  }
});

test('accepts only the authorized API and pooler using supplied environment', () => {
  assert.equal(assertStagingTarget().ref, EXPECTED_REF);
});
test('does not implicitly load a repository environment file', () => {
  delete process.env.SUPABASE_URL;
  loadStagingEnv();
  assert.equal(process.env.SUPABASE_URL, undefined);
  assert.throws(() => assertStagingTarget(), /Faltan variables: SUPABASE_URL/);
});
test('fails when an explicitly authorized file is unavailable', () => {
  process.env.STAGING_ENV_FILE = 'missing-synthetic-staging-env-file';
  assert.throws(loadStagingEnv, /archivo de Staging autorizado/);
});
test('API-only verification does not require database credentials', () => {
  delete process.env.DATABASE_URL;
  assert.equal(assertStagingTarget({ requireDatabase: false }).ref, EXPECTED_REF);
});
for (const [name, url] of [
  ['production API', `https://${PRODUCTION_REF}.supabase.co`],
  ['unknown API', 'https://unknown-project.supabase.co'],
  ['HTTP API', `http://${EXPECTED_REF}.supabase.co`],
  ['API credentials', `https://synthetic@${EXPECTED_REF}.supabase.co`],
  ['API path', `https://${EXPECTED_REF}.supabase.co/rest/v1`],
  ['API query', `https://${EXPECTED_REF}.supabase.co?test=1`],
  ['API fragment', `https://${EXPECTED_REF}.supabase.co#test`],
  ['API port', `https://${EXPECTED_REF}.supabase.co:8443`],
  ['API whitespace', ` https://${EXPECTED_REF}.supabase.co`],
]) {
  test(`rejects ${name} before any connection`, () => {
    process.env.SUPABASE_URL = url;
    assert.throws(assertStagingTarget);
  });
}
for (const [name, url] of [
  ['production pooler user', `postgres://postgres.${PRODUCTION_REF}:synthetic@aws-2-us-east-1.pooler.supabase.com:5432/postgres`],
  ['foreign pooler host', `postgres://postgres.${EXPECTED_REF}:synthetic@untrusted.invalid:5432/postgres`],
  ['pooler host suffix', `postgres://postgres.${EXPECTED_REF}:synthetic@aws-2-us-east-1.pooler.supabase.com.untrusted.invalid:5432/postgres`],
  ['pooler port', `postgres://postgres.${EXPECTED_REF}:synthetic@aws-2-us-east-1.pooler.supabase.com:1234/postgres`],
  ['database name', `postgres://postgres.${EXPECTED_REF}:synthetic@aws-2-us-east-1.pooler.supabase.com:5432/other`],
  ['TLS query override', `postgres://postgres.${EXPECTED_REF}:synthetic@aws-2-us-east-1.pooler.supabase.com:5432/postgres?sslmode=no-verify`],
  ['host query override', `postgres://postgres.${EXPECTED_REF}:synthetic@aws-2-us-east-1.pooler.supabase.com:5432/postgres?host=untrusted.invalid`],
]) {
  test(`rejects ${name} before any connection`, () => {
    process.env.DATABASE_URL = url;
    assert.throws(assertStagingTarget);
  });
}
test('rejects a mismatching declared project', () => {
  process.env.SUPABASE_PROJECT_REF = PRODUCTION_REF;
  assert.throws(assertStagingTarget, /BLOQUEADO/);
});
test('TLS cannot be downgraded when the CA is missing', () => {
  process.env.SUPABASE_DB_CA_PATH = 'missing-synthetic-ca.pem';
  process.env.STAGING_ALLOW_INSECURE_TLS = '1';
  assert.throws(strictTlsConfig, /CA TLS/);
});
