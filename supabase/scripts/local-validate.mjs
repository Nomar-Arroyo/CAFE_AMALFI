#!/usr/bin/env node
// Procedimiento reproducible de PostgreSQL 16 portable para Café Amalfi POS.
// Uso:
//   node supabase/scripts/local-validate.mjs init
//   node supabase/scripts/local-validate.mjs start
//   node supabase/scripts/local-validate.mjs stop
//   node supabase/scripts/local-validate.mjs status
//   node supabase/scripts/local-validate.mjs validate
//
// Requisitos locales (H5): el clúster se inicializa con el rol `postgres`
// (superusuario local) y contraseña aleatoria guardada en credentials/pgpass.txt.
// El script nunca imprime la contraseña ni cadenas de conexión.

import { spawnSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import {
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  writeFileSync,
} from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..', '..');
const supabaseDir = path.join(repoRoot, 'supabase');
const testsDir = path.join(supabaseDir, 'tests');

const pgHome = path.resolve(
  process.env.AMALFI_PG_HOME ||
    'C:/Users/Acer/AppData/Local/Temp/amalfi-pg16-runtime',
);
const pgBin = path.join(pgHome, 'pgsql', 'bin');
const dataDir = path.join(pgHome, 'data');
const logsDir = path.join(pgHome, 'logs');
const credDir = path.join(pgHome, 'credentials');
const passFile = path.join(credDir, 'pgpass.txt');
const host = '127.0.0.1';
const port = process.env.AMALFI_PGPORT || '55432';
const expectedVersion = '16.16';

const exe = (name) => path.join(pgBin, process.platform === 'win32' ? `${name}.exe` : name);

function fail(message) {
  console.error(`ERROR: ${message}`);
  process.exit(1);
}

function run(bin, args, options = {}) {
  const res = spawnSync(bin, args, {
    encoding: 'utf8',
    stdio: options.capture ? ['ignore', 'pipe', 'pipe'] : 'inherit',
    env: options.env || process.env,
    cwd: options.cwd || repoRoot,
  });
  if (res.error) fail(`No se pudo ejecutar ${path.basename(bin)}: ${res.error.message}`);
  if (options.allowFailure) return res;
  if (res.status !== 0) {
    const detail = options.capture ? `\n${res.stderr || res.stdout}` : '';
    fail(`${path.basename(bin)} terminó con código ${res.status}${detail}`);
  }
  return res;
}

function pgEnv() {
  if (!existsSync(passFile)) fail(`Falta archivo de credenciales locales: ${passFile}`);
  return { ...process.env, PGPASSWORD: readFileSync(passFile, 'utf8').trim() };
}

function psql(db, args, options = {}) {
  return run(
    exe('psql'),
    ['-h', host, '-p', port, '-U', 'postgres', '-d', db, '-v', 'ON_ERROR_STOP=1', ...args],
    { ...options, env: pgEnv() },
  );
}

function scalar(db, sql) {
  let lastErr = '';
  for (let attempt = 1; attempt <= 5; attempt++) {
    const res = spawnSync(
      exe('psql'),
      ['-h', host, '-p', port, '-U', 'postgres', '-d', db, '-v', 'ON_ERROR_STOP=1', '-Atc', sql],
      { encoding: 'utf8', env: pgEnv(), cwd: repoRoot },
    );
    if (res.status === 0) return (res.stdout || '').trim();
    lastErr = (res.stderr || res.stdout || '').trim();
    // Arranque inestable del binario portable en Windows: reinicia y reintenta.
    if (!isRunning()) {
      mkdirSync(logsDir, { recursive: true });
      run(exe('pg_ctl'), ['-D', dataDir, '-l', path.join(logsDir, 'postgres.log'), '-w', 'start'], {
        allowFailure: true,
      });
    }
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1000);
  }
  fail(`No se pudo consultar ${db} tras varios intentos: ${lastErr}`);
}

function checkVersion() {
  if (!existsSync(exe('postgres'))) {
    fail(`No existe ${exe('postgres')}. Define AMALFI_PG_HOME con el runtime portable.`);
  }
  const res = run(exe('postgres'), ['--version'], { capture: true });
  const line = (res.stdout || '').trim();
  if (!line.includes(`(PostgreSQL) ${expectedVersion}`)) {
    fail(`Se esperaba PostgreSQL ${expectedVersion} y se encontró: ${line}`);
  }
  return line;
}

function isRunning() {
  const res = run(exe('pg_ctl'), ['-D', dataDir, 'status'], {
    capture: true,
    allowFailure: true,
  });
  return res.status === 0;
}

function init() {
  const version = checkVersion();
  mkdirSync(logsDir, { recursive: true });
  mkdirSync(credDir, { recursive: true });

  if (existsSync(path.join(dataDir, 'PG_VERSION'))) {
    console.log(`Clúster ya inicializado en ${dataDir}`);
    return;
  }

  if (!existsSync(passFile)) {
    writeFileSync(passFile, randomBytes(24).toString('base64url'), { encoding: 'utf8', mode: 0o600 });
  }
  if (process.platform === 'win32') {
    // Restringe la ACL al usuario actual (equivale a 0600).
    const acl = spawnSync('icacls', [passFile, '/inheritance:r', '/grant:r', `${process.env.USERNAME}:R`], {
      stdio: 'ignore',
    });
    if (acl.error || acl.status !== 0) fail('No se pudo restringir la ACL de credenciales locales.');
  }

  console.log(`Inicializando clúster PostgreSQL 16.16 con rol local postgres...`);
  run(exe('initdb'), [
    '-D', dataDir,
    '-U', 'postgres',
    `--pwfile=${passFile}`,
    '-E', 'UTF8',
    '--locale=C',
    '--auth-host=scram-sha-256',
    '--auth-local=scram-sha-256',
  ]);

  const conf = [
    '',
    '# Café Amalfi: runtime local de validación (solo loopback).',
    "listen_addresses = '127.0.0.1'",
    `port = ${port}`,
    "password_encryption = 'scram-sha-256'",
    '',
  ].join('\n');
  writeFileSync(path.join(dataDir, 'postgresql.conf'), conf, { flag: 'a' });
  console.log(`Clúster listo (${version}) en ${dataDir}`);
}

function requirePostgresRole() {
  const hasRole = scalar(
    'postgres',
    "select count(*)::int from pg_roles where rolname = 'postgres'",
  );
  if (hasRole !== '1') {
    fail(
      'El clúster no tiene el rol local postgres requerido por el procedimiento portable (H5).',
    );
  }
}

function start() {
  checkVersion();
  if (!existsSync(path.join(dataDir, 'PG_VERSION'))) {
    fail(`Clúster no inicializado en ${dataDir}. Ejecuta primero: init`);
  }
  if (!isRunning()) {
    mkdirSync(logsDir, { recursive: true });
    run(exe('pg_ctl'), [
      '-D', dataDir,
      '-l', path.join(logsDir, 'postgres.log'),
      '-w',
      'start',
    ]);
  }
  requirePostgresRole();
  // Calentamiento: absorbe el arranque inestable del binario portable en Windows.
  for (let i = 0; i < 3; i++) scalar('postgres', 'select 1');
  console.log(`PostgreSQL activo en ${host}:${port} (rol local postgres verificado).`);
}

function stop() {
  if (!existsSync(path.join(dataDir, 'postmaster.pid')) && !isRunning()) {
    console.log('PostgreSQL ya está detenido.');
    return;
  }
  run(exe('pg_ctl'), ['-D', dataDir, '-w', 'stop'], { allowFailure: true });
  console.log('PostgreSQL detenido.');
}

function status() {
  const version = checkVersion();
  const running = isRunning();
  console.log(`${version} | ${running ? 'activo' : 'detenido'} | ${host}:${port} | ${dataDir}`);
  if (running) requirePostgresRole();
}

function sha256(file) {
  return createHash('sha256').update(readFileSync(file)).digest('hex');
}

function listMigrations() {
  const dir = path.join(supabaseDir, 'migrations');
  return readdirSync(dir)
    .filter((name) => name.endsWith('.sql'))
    .sort();
}

export function summarizeTestRun(result) {
  const text = `${result.stdout || ''}\n${result.stderr || ''}`;
  const count = (label) => {
    const matches = [...text.matchAll(new RegExp(`^# ${label} (\\d+)\\r?$`, 'gm'))];
    return matches.length === 1 ? Number(matches[0][1]) : null;
  };
  return {
    exitCode: result.status,
    tests: count('tests'),
    pass: count('pass'),
    fail: count('fail'),
    skipped: count('skipped'),
    cancelled: count('cancelled'),
    todo: count('todo'),
  };
}

function runNodeTests(env, file) {
  return run(process.execPath, ['--test', '--test-reporter=tap', file], {
    env,
    cwd: testsDir,
    allowFailure: true,
    capture: true,
  });
}

function validate() {
  checkVersion();
  start();

  const stamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14);
  const dbName = process.env.AMALFI_DB_NAME || `amalfi_val_${stamp}`;
  if (!/^[a-z0-9_]+$/.test(dbName)) fail('AMALFI_DB_NAME solo admite [a-z0-9_].');

  const existing = scalar('postgres', `select count(*)::int from pg_database where datname = '${dbName}'`);
  if (existing !== '0') {
    fail(`La base ${dbName} ya existe; no se sobrescribe. Usa otro AMALFI_DB_NAME.`);
  }

  const evidenceDir = path.resolve(
    process.env.AMALFI_EVIDENCE_DIR ||
      path.join(repoRoot, 'docs', 'evidence', `local-validation-${stamp}`),
  );
  mkdirSync(evidenceDir, { recursive: true });

  const summary = {
    startedAt: new Date().toISOString(),
    postgresVersion: checkVersion(),
    host,
    port: Number(port),
    database: dbName,
    postgresRolePresent: true,
    steps: [],
    hashes: {},
  };

  const record = (name, ok, detail = '') => {
    summary.steps.push({ name, ok, detail });
    console.log(`${ok ? 'OK' : 'FALLO'}  ${name}${detail ? ` — ${detail}` : ''}`);
  };

  try {
    psql('postgres', ['-q', '-c', `create database ${dbName} encoding 'UTF8' template template0;`]);
    record('crear base nueva', true, dbName);

    const bootstrap = path.join(testsDir, 'bootstrap.sql');
    const seed = path.join(supabaseDir, 'seed', 'demo.sql');
    const migrations = listMigrations();
    summary.hashes[path.basename(bootstrap)] = sha256(bootstrap);
    for (const m of migrations) {
      summary.hashes[m] = sha256(path.join(supabaseDir, 'migrations', m));
    }
    summary.hashes['seed/demo.sql'] = sha256(seed);

    psql(dbName, ['-q', '-f', bootstrap]);
    record('bootstrap.sql', true);
    for (const m of migrations) {
      psql(dbName, ['-q', '-f', path.join(supabaseDir, 'migrations', m)]);
      record(`migración ${m}`, true);
    }
    psql(dbName, ['-q', '-f', seed]);
    record('seed/demo.sql', true);

    summary.objects = {
      organizations: scalar(dbName, 'select count(*)::int from public.organizations'),
      profiles: scalar(dbName, 'select count(*)::int from public.profiles'),
      publicTables: scalar(
        dbName,
        "select count(*)::int from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r'",
      ),
      tablesWithoutRls: scalar(
        dbName,
        "select count(*)::int from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and not c.relrowsecurity",
      ),
    };
    record(
      'inspección de esquema',
      summary.objects.tablesWithoutRls === '0',
      `tablas=${summary.objects.publicTables}, sin_rls=${summary.objects.tablesWithoutRls}`,
    );

    const env = {
      ...process.env,
      DATABASE_URL: `postgres://postgres:${encodeURIComponent(
        readFileSync(passFile, 'utf8').trim(),
      )}@${host}:${port}/${dbName}`,
    };

    const official = runNodeTests(env, 'backend.test.mjs');
    writeFileSync(path.join(evidenceDir, 'official-suite.log'), official.stdout + official.stderr);
    summary.official = summarizeTestRun(official);
    record(
      'suite oficial backend.test.mjs',
      official.status === 0 && summary.official.tests === 29 &&
        summary.official.pass === 29 && summary.official.fail === 0 && summary.official.skipped === 0 &&
        summary.official.cancelled === 0 && summary.official.todo === 0,
      `${summary.official.pass}/${summary.official.tests} aprobadas`,
    );

    const additional = runNodeTests(env, 'backend.additional.test.mjs');
    writeFileSync(
      path.join(evidenceDir, 'additional-suite.log'),
      additional.stdout + additional.stderr,
    );
    summary.additional = summarizeTestRun(additional);
    record(
      'suite adicional backend.additional.test.mjs',
      additional.status === 0 && summary.additional.tests === 8 &&
        summary.additional.pass === 8 && summary.additional.fail === 0 && summary.additional.skipped === 0 &&
        summary.additional.cancelled === 0 && summary.additional.todo === 0,
      `${summary.additional.pass}/${summary.additional.tests} aprobadas`,
    );

    summary.ok =
      summary.steps.every((s) => s.ok) &&
      summary.official.fail === 0 &&
      summary.additional.fail === 0;
  } finally {
    summary.finishedAt = new Date().toISOString();
    writeFileSync(path.join(evidenceDir, 'summary.json'), JSON.stringify(summary, null, 2));
    stop();
  }

  console.log(`Evidencias: ${evidenceDir}`);
  if (!summary.ok) fail('La validación local no quedó en verde.');
  console.log('VALIDACIÓN LOCAL APROBADA');
}

if (process.argv[1] && pathToFileURL(path.resolve(process.argv[1])).href === import.meta.url) {
  const command = process.argv[2] || 'status';
  const commands = { init, start, stop, status, validate };
  if (!commands[command]) {
    fail(`Comando desconocido: ${command}. Usa: init | start | stop | status | validate`);
  }
  // Un fallo de validate no debe dejar su servidor local en ejecución.
  process.on('exit', () => {
    try {
      if (command === 'validate' && existsSync(path.join(dataDir, 'postmaster.pid'))) {
        run(exe('pg_ctl'), ['-D', dataDir, '-m', 'fast', '-w', 'stop'], {
          allowFailure: true,
          capture: true,
        });
      }
    } catch {
      /* limpieza best-effort */
    }
  });
  commands[command]();
}
