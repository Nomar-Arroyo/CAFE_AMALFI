# Staging de Café Amalfi (Supabase)

Entorno aislado para pruebas. **No es producción.**

- Organización: `CafeAmalfi's` (`bdotxnsbqtgxuvxihhns`)
- Proyecto: `cafe-amalfi-staging` (`qkvwvaykkblpgzabvtkx`, región `us-east-1`)
- Producción (`sqgjtcfjkoolpcoyyqph`) no se toca desde estos scripts.

## Credenciales y carga del entorno

Los scripts cargan automáticamente `CAFE_AMALFI_STAGING_PREP/.env.supabase.test`
(ignorado por git). No hace falta exportar variables a mano y nunca se imprimen
valores.

| Variable | Uso |
|---|---|
| `DATABASE_URL` | Conexión Postgres (pooler `:6543`, usuario `postgres.<ref>`). |
| `SUPABASE_URL` | `https://<ref>.supabase.co` |
| `SUPABASE_PROJECT_REF` | Ref declarado (se compara con URL y DB). |
| `SUPABASE_ANON_KEY` | Clave publishable (cliente). |
| `SUPABASE_SERVICE_ROLE_KEY` | Clave secreta (solo scripts locales/servidor). |
| `STAGING_USER_PASSWORD` | Contraseña común de los usuarios sintéticos. |
| `SUPABASE_DB_CA_PATH` | Opcional: CA oficial `prod-ca-2021.crt` del dashboard. |

> En la ejecución del 16 dic 2026 el pooler en `:5432` (modo sesión) respondió
> correctamente. Si no responde desde otra máquina, usar `:6543` (modo
> transacción), que es el que suele traer `DATABASE_URL`.

## Guardas de destino y TLS

Antes de conectar, `lib/staging-env.mjs` compara el ref de `SUPABASE_URL`, el
usuario de `DATABASE_URL` y `SUPABASE_PROJECT_REF`. Si alguno apunta a
producción o a otro proyecto, el script **aborta sin escribir**.

TLS usa verificación estricta contra `certs/supabase-pooler-ca.pem` (root
“Supabase Root 2021 CA” + intermedio, extraídos de la cadena del pooler) y
verifica el hostname. Si descargas el CA oficial desde el dashboard
(Database Settings → SSL Configuration), define `SUPABASE_DB_CA_PATH` para
usarlo. `STAGING_ALLOW_INSECURE_TLS=1` existe solo como último recurso y emite
una advertencia.

`00_reset_tx.sql` exige la bandera `--allow-reset`; sin ella el runner se niega
a ejecutarlo.

## Orden de despliegue

```powershell
# 1. Enlazar el proyecto
supabase link --project-ref qkvwvaykkblpgzabvtkx

# 2. Verificar y aplicar migraciones (desde la raíz del worktree)
supabase db push --db-url $env:DATABASE_URL --dry-run
supabase db push --db-url $env:DATABASE_URL

# 3. Seed base + usuarios Auth (Admin API) + roles, desde supabase/tests
node ..\staging\apply-staging.mjs ../seed/demo.sql 01_roles_readonly.sql

# 4. Pruebas de backend: requieren la base SIN datos transaccionales
npm test                               # 30 pruebas oficiales (backend.test.mjs)
node --test backend.additional.test.mjs # 8 pruebas adicionales H1-H8
node ..\staging\audit-privileges.mjs   # auditoría preventiva de privilegios (solo lectura)

# 5. Datos sintéticos del dashboard y verificaciones de API/dashboard
node ..\staging\apply-staging.mjs 02_synthetic_tx.sql
node ..\staging\verify-api.mjs         # Auth/API/RLS
node ..\staging\verify-dashboard.mjs   # contrato de dashboard
```

`apply-staging.mjs` es idempotente: se puede volver a ejecutar sin duplicar
datos ni usuarios.

### Aplicar una migración nueva sin CLI

Para una migración numerada pendiente (por ejemplo tras `0014`) que deba
registrarse en `supabase_migrations.schema_migrations` dentro de la misma
transacción, existe una alternativa solo-Staging:

```powershell
$env:STAGING_ENV_FILE = '<ruta al env de Staging>'
node supabase/staging/apply-migration.mjs supabase/migrations/<version>_<nombre>.sql
```

La herramienta exige un archivo dentro de `supabase/migrations/`, una versión
estrictamente posterior a la última registrada, rechaza reaplicar, valida el
destino con las mismas guardas de `lib/staging-env.mjs` y usa TLS estricto. No
modifica migraciones ya aplicadas ni imprime la cadena de conexión.

### Fases y reset

Las 30 pruebas oficiales (y las 8 adicionales) asumen una base **sin** ventas,
caja, comandas ni movimientos sembrados (esperan conteos en 0). Por eso hay dos
fases:

- **Fase backend**: migraciones + `seed/demo.sql` + `01_roles_readonly.sql`.
- **Fase dashboard**: lo anterior + `02_synthetic_tx.sql`.

Para volver de la fase dashboard a la fase backend sin recrear el proyecto:

```powershell
node ..\staging\apply-staging.mjs 00_reset_tx.sql --allow-reset
npm test
```

`00_reset_tx.sql` elimina únicamente los UUID fijos de `02_synthetic_tx.sql`.
Desactiva los triggers append-only de `audit_logs` e `inventory_movements`
solo durante la transacción del reset y los reactiva al final.

## Usuarios sintéticos

Los usuarios se crean/actualizan con la **Admin API de GoTrue** (nunca por SQL
directo en `auth.*`), con UUID fijos para que coincidan con los perfiles del
seed. Contraseña: `STAGING_USER_PASSWORD` (común a todos, solo staging).

| Email | Rol |
|---|---|
| `admin@amalfi.demo` | `org_admin` (Café Amalfi) |
| `cajero@amalfi.demo` | `cashier` |
| `cocina@amalfi.demo` | `kitchen` |
| `mesonero@amalfi.demo` | `waiter` |
| `gerente.lectura@amalfi.demo` | `gerente_lectura` (solo `*.read`, ambas sucursales) |
| `restringido@amalfi.demo` | `consulta_restringida` (solo sucursal Centro) |
| `admin@ajena.demo` | `org_admin` de otra organización (aislamiento RLS) |

## Datos sintéticos

5 ventas (una anulada, una en Playa), 5 pagos, 1 sesión de caja abierta, 2
movimientos de caja, 2 movimientos de inventario, 2 comandas de producción
(BAR y KITCHEN) con sus 2 líneas en `production_order_items` y 2 registros de
auditoría.

## Contrato del dashboard

`verify-dashboard.mjs` fija el contrato mínimo antes de construir la app móvil:

- **Periodo**: día calendario UTC `[00:00, 24:00)` con `created_at` `gte`/`lt`.
- **Ventas**: solo `status = 'paid'`; totales agrupados por `total_currency`
  (no se suman monedas distintas).
- **Sucursal**: filtro opcional por `branch_id`.
- **Paginación**: `limit`/`offset` con orden estable (`id.asc`).
- **Producción**: comandas pendientes con sus líneas.
- **Caja / inventario / auditoría**: lecturas autorizadas por RLS.

La zona horaria configurable y el cierre de caja quedan pendientes de acuerdo
funcional; hoy el contrato es explícitamente UTC.

## Pruebas cubiertas

- `supabase/tests/backend.test.mjs`: **30** pruebas SQL/RLS/RPC (suite oficial).
- `supabase/tests/backend.additional.test.mjs`: **8** pruebas adicionales de
  autorización, RPC, seguridad, integridad y cierre de H1–H8.
- `verify-api.mjs`: login, perfil, roles/permisos, lecturas RLS, aislamiento,
  rechazo de escrituras y RPC, refresh, logout y token inválido.
- `verify-dashboard.mjs`: ventas por moneda, anuladas, sucursal, paginación,
  caja, producción con líneas, inventario y auditoría.

## Notas

- Tras la migración 0011 la lista blanca es estricta: `anon` solo puede ejecutar
  las 7 RPC de tablet; `authenticated` las 13 RPC de personal más 5 helpers de
  `app` usados por RLS; el resto de helpers internos no es ejecutable por
  clientes. Las pruebas de `anon` en `backend.test.mjs` verifican el rechazo por
  `permission denied` o por error de aplicación (`UNAUTHENTICATED`/`FORBIDDEN`).
- El seed asigna `all_branches=true` explícitamente solo a los administradores
  sintéticos (ADMIN_A y ADMIN_B); cajero, cocina y mesonero quedan con
  `all_branches=false` y sin sucursales asignadas (denegados hasta asignarles
  `profile_branches`). `01_roles_readonly.sql` crea los perfiles de solo lectura
  con `all_branches=false` y sucursales explícitas.
- Los recibos de sincronización guardan la sucursal efectiva (`branch_id`) en
  `sync_operations` y `sync_receipts`; una clave de otra sucursal responde
  `FORBIDDEN` sin revelar metadatos, incluso cuando `terminal_id` es `NULL`.
- Un error de sucursal fuera de alcance responde `FORBIDDEN` (no
  `BRANCH_INVALID`) para no enumerar recursos de otras organizaciones.
- Las escrituras de negocio van por RPC `SECURITY DEFINER`; las tablas solo
  tienen políticas de `SELECT`.
- Las claves privadas nunca deben incluirse en la app Flutter: el cliente móvil
  usa solo la clave publishable y la sesión del usuario.

## Validación local previa (PostgreSQL 16 portable)

Antes de autorizar cualquier operación remota, el backend se valida localmente
desde una base vacía con:

```powershell
node supabase/scripts/local-validate.mjs validate
```

El script exige PostgreSQL 16.16, el rol local `postgres` (H5), crea una base
nueva, aplica `bootstrap.sql` + migraciones 0001–0014 + `seed/demo.sql`, ejecuta
ambas suites y guarda hashes SHA-256, inspección de esquema y logs en
`docs/evidence/local-validation-<timestamp>/`. No imprime contraseñas ni toca
Supabase.
