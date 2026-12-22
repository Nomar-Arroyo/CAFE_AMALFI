// Aplica una migración SQL numerada al Staging canónico y la registra en
// supabase_migrations.schema_migrations dentro de la misma transacción.
//
// Uso (desde la raíz del repositorio):
//   STAGING_ENV_FILE=... node supabase/staging/apply-migration.mjs supabase/migrations/20261221090000_0013_privilege_defaults.sql
//
// Guardas: solo acepta archivos de supabase/migrations con nombre
// <version>_<name>.sql, exige que la versión sea posterior a la última
// registrada, rechaza reaplicar (inmutabilidad) y usa TLS estricto contra el
// pooler de Staging. Nunca imprime la cadena de conexión ni secretos.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { assertStagingTarget, pgConfig } from './lib/staging-env.mjs';

const require = createRequire(fileURLToPath(new URL('../tests/package.json', import.meta.url)));
const pg = require('pg');

const migrationsDir = fileURLToPath(new URL('../migrations', import.meta.url));
const args = process.argv.slice(2);
if (args.length !== 1) {
  console.error('Uso: node supabase/staging/apply-migration.mjs <supabase/migrations/archivo.sql>');
  process.exit(1);
}

const file = path.resolve(args[0]);
const relative = path.relative(migrationsDir, file);
if (relative.startsWith('..') || path.isAbsolute(relative)) {
  console.error('BLOQUEADO: la migración debe estar dentro de supabase/migrations.');
  process.exit(1);
}
const match = path.basename(file).match(/^(\d{14})_([a-z0-9_]+)\.sql$/);
if (!match) {
  console.error('BLOQUEADO: nombre de migración inválido; se esperaba <14 dígitos>_<nombre>.sql.');
  process.exit(1);
}
const [, version, name] = match;
const sql = readFileSync(file, 'utf8');

const target = assertStagingTarget();
const client = new pg.Client(pgConfig(target.databaseUrl));
try {
  await client.connect();
  await client.query('begin');
  try {
    const existing = await client.query(
      'select version, name from supabase_migrations.schema_migrations where version = $1',
      [version],
    );
    if (existing.rows.length > 0) {
      throw new Error(`Ya aplicada: ${version} (${existing.rows[0].name ?? 'sin nombre'}).`);
    }
    const latest = await client.query(
      'select version from supabase_migrations.schema_migrations order by version desc limit 1',
    );
    if (latest.rows.length > 0 && version <= latest.rows[0].version) {
      throw new Error(
        `Versión no secuencial: ${version} debe ser posterior a ${latest.rows[0].version}.`,
      );
    }
    await client.query(sql);
    await client.query(
      'insert into supabase_migrations.schema_migrations(version, statements, name) values ($1, array[$2], $3)',
      [version, sql, name],
    );
    await client.query('commit');
    console.log(`Migración aplicada en Staging (${target.ref}): ${version} / ${name}`);
  } catch (error) {
    await client.query('rollback').catch(() => {});
    throw error;
  }
} catch (error) {
  console.error('Migración fallida: ' + (error && error.message ? error.message : error));
  process.exitCode = 1;
} finally {
  await client.end().catch(() => {});
}
