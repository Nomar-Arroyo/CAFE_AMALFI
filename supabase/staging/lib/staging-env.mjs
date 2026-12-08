// Utilidades compartidas por los scripts de staging.
// Carga .env.supabase.test, valida que el destino sea EXCLUSIVAMENTE el
// proyecto de staging y expone una configuración TLS estricta.
import { existsSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

export const EXPECTED_REF = 'qkvwvaykkblpgzabvtkx';
export const PRODUCTION_REF = 'sqgjtcfjkoolpcoyyqph';

const ENV_FILE = fileURLToPath(new URL('../../../.env.supabase.test', import.meta.url));
const CA_FILE = fileURLToPath(new URL('../certs/supabase-pooler-ca.pem', import.meta.url));

/** Carga el archivo local de staging sin sobrescribir variables ya definidas. */
export function loadStagingEnv() {
  if (!existsSync(ENV_FILE)) {
    throw new Error('No existe .env.supabase.test en la raíz del worktree de staging.');
  }
  for (const raw of readFileSync(ENV_FILE, 'utf8').split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith('#')) continue;
    const eq = line.indexOf('=');
    if (eq < 1) continue;
    const key = line.slice(0, eq).trim();
    const value = line.slice(eq + 1).trim();
    if (!(key in process.env)) process.env[key] = value;
  }
}

export function requireEnv(...keys) {
  const missing = keys.filter((k) => !process.env[k]);
  if (missing.length) throw new Error('Faltan variables: ' + missing.join(', '));
}

function refFromApiUrl(apiUrl) {
  let url;
  try {
    url = new URL(apiUrl);
  } catch {
    throw new Error('SUPABASE_URL no es una URL válida.');
  }
  if (url.protocol !== 'https:') throw new Error('SUPABASE_URL debe usar https.');
  const match = url.hostname.match(/^([a-z0-9]+)\.supabase\.co$/);
  if (!match) throw new Error('SUPABASE_URL no parece un proyecto Supabase: ' + url.hostname);
  return match[1];
}

function refFromDatabaseUrl(databaseUrl) {
  let url;
  try {
    url = new URL(databaseUrl);
  } catch {
    throw new Error('DATABASE_URL no es una URL válida.');
  }
  if (!/^postgres(ql)?:$/.test(url.protocol)) {
    throw new Error('DATABASE_URL debe ser postgres:// o postgresql://');
  }
  const user = decodeURIComponent(url.username);
  const match = user.match(/^postgres\.([a-z0-9]+)$/);
  if (!match) {
    throw new Error('DATABASE_URL debe usar el usuario postgres.<ref> del pooler de Supabase.');
  }
  return match[1];
}

/**
 * Verifica que TODAS las vías de conexión apunten al staging canónico.
 * Se ejecuta antes de abrir cualquier conexión o escribir datos.
 */
export function assertStagingTarget({ requireDatabase = true } = {}) {
  loadStagingEnv();
  requireEnv('SUPABASE_URL');
  if (requireDatabase) requireEnv('DATABASE_URL');

  const apiRef = refFromApiUrl(process.env.SUPABASE_URL);
  const dbRef = requireDatabase ? refFromDatabaseUrl(process.env.DATABASE_URL) : apiRef;
  const declared = process.env.SUPABASE_PROJECT_REF || '';

  const refs = { apiRef, dbRef, declared };
  for (const [source, ref] of Object.entries(refs)) {
    if (ref === PRODUCTION_REF) {
      throw new Error(`BLOQUEADO: ${source} apunta a PRODUCCIÓN (${PRODUCTION_REF}).`);
    }
  }
  for (const [source, ref] of Object.entries(refs)) {
    if (ref && ref !== EXPECTED_REF) {
      throw new Error(`BLOQUEADO: ${source} apunta a ${ref}; se esperaba ${EXPECTED_REF}.`);
    }
  }
  return { ref: EXPECTED_REF, apiUrl: process.env.SUPABASE_URL, databaseUrl: process.env.DATABASE_URL };
}

/** TLS estricto: CA fijada del pooler + verificación de hostname. */
export function strictTlsConfig() {
  const caPath = process.env.SUPABASE_DB_CA_PATH || CA_FILE;
  if (existsSync(caPath)) {
    return { ca: readFileSync(caPath, 'utf8'), rejectUnauthorized: true };
  }
  if (process.env.STAGING_ALLOW_INSECURE_TLS === '1') {
    console.warn('ADVERTENCIA: TLS sin verificación (STAGING_ALLOW_INSECURE_TLS=1).');
    return { rejectUnauthorized: false };
  }
  throw new Error(
    'No se encontró el CA TLS. Descarga prod-ca-2021.crt desde el dashboard ' +
      '(Database Settings > SSL Configuration), guárdalo y define SUPABASE_DB_CA_PATH.',
  );
}

/** Cliente pg con TLS estricto a partir de DATABASE_URL. */
export function pgConfig(databaseUrl = process.env.DATABASE_URL) {
  const u = new URL(databaseUrl);
  return {
    host: u.hostname,
    port: Number(u.port || 5432),
    user: decodeURIComponent(u.username),
    password: decodeURIComponent(u.password),
    database: u.pathname.replace(/^\//, '') || 'postgres',
    ssl: { ...strictTlsConfig(), servername: u.hostname },
    connectionTimeoutMillis: 15000,
  };
}
