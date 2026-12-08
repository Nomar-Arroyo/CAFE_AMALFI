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

> El pooler en `:5432` (modo sesión) no responde desde esta máquina; usar
> `:6543` (modo transacción), que es el que trae `DATABASE_URL`.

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
npm test                               # 25 pruebas de backend

# 5. Datos sintéticos del dashboard y verificaciones de API/dashboard
node ..\staging\apply-staging.mjs 02_synthetic_tx.sql
node ..\staging\verify-api.mjs         # Auth/API/RLS
node ..\staging\verify-dashboard.mjs   # contrato de dashboard
```

`apply-staging.mjs` es idempotente: se puede volver a ejecutar sin duplicar
datos ni usuarios.

### Fases y reset

Las 25 pruebas de backend asumen una base **sin** ventas, caja, comandas ni
movimientos sembrados (esperan conteos en 0). Por eso hay dos fases:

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

- `supabase/tests/backend.test.mjs`: **25** pruebas SQL/RLS/RPC.
- `verify-api.mjs`: login, perfil, roles/permisos, lecturas RLS, aislamiento,
  rechazo de escrituras y RPC, refresh, logout y token inválido.
- `verify-dashboard.mjs`: ventas por moneda, anuladas, sucursal, paginación,
  caja, producción con líneas, inventario y auditoría.

## Notas

- `supabase/tests/backend.test.mjs` acepta `permission denied` o el error de
  aplicación (`UNAUTHENTICATED`/`FORBIDDEN`) en tres aserciones de `anon`,
  porque Supabase conserva `EXECUTE` por defecto sobre RPCs de `public` y la
  función falla cerrada. El rechazo se sigue verificando.
- Las escrituras de negocio van por RPC `SECURITY DEFINER`; las tablas solo
  tienen políticas de `SELECT`.
- Las claves privadas nunca deben incluirse en la app Flutter: el cliente móvil
  usa solo la clave publishable y la sesión del usuario.
