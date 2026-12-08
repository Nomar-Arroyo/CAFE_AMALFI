# Staging de Café Amalfi (Supabase)

Entorno aislado para pruebas. **No es producción.**

- Organización: `CafeAmalfi's` (`bdotxnsbqtgxuvxihhns`)
- Proyecto: `cafe-amalfi-staging` (`qkvwvaykkblpgzabvtkx`, región `us-east-1`)
- Producción (`sqgjtcfjkoolpcoyyqph`) no se toca desde estos scripts.

## Credenciales

Van en `CAFE_AMALFI_STAGING_PREP/.env.supabase.test`, que está **ignorado por
git**. Nunca se imprime ni se versiona.

| Variable | Uso |
|---|---|
| `DATABASE_URL` | Conexión directa (pooler `:6543`). |
| `SUPABASE_URL` | `https://<ref>.supabase.co` |
| `SUPABASE_ANON_KEY` | Clave publishable (cliente). |
| `SUPABASE_SERVICE_ROLE_KEY` | Clave secreta (solo servidor/pruebas). |
| `SUPABASE_SERVICE_ROLE_JWT` | JWT legacy `service_role` (compatibilidad). |
| `STAGING_USER_PASSWORD` | Contraseña común de los usuarios sintéticos. |

> El pooler en `:5432` (modo sesión) no responde desde esta máquina; usar
> `:6543` (modo transacción), que es el que trae `DATABASE_URL`.

## Orden de despliegue

```powershell
# 1. Enlazar el proyecto
supabase link --project-ref qkvwvaykkblpgzabvtkx

# 2. Verificar y aplicar migraciones (desde la raíz del worktree)
supabase db push --db-url $env:DATABASE_URL --dry-run
supabase db push --db-url $env:DATABASE_URL

# 3. Seed base + usuarios Auth + roles de solo lectura, desde supabase/tests
node ..\staging\apply-staging.mjs ../seed/demo.sql 01_roles_readonly.sql

# 4. Pruebas de backend: requieren la base SIN datos transaccionales
npm test                               # 25 pruebas de backend

# 5. Datos sintéticos del dashboard y verificaciones de API/dashboard
node ..\staging\apply-staging.mjs 02_synthetic_tx.sql
node ..\staging\verify-api.mjs         # 17 pruebas Auth/API/RLS
node ..\staging\verify-dashboard.mjs   # 5 comprobaciones del contrato de dashboard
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
node ..\staging\apply-staging.mjs 00_reset_tx.sql   # borra solo los datos sintéticos
npm test
```

`00_reset_tx.sql` elimina únicamente los UUID fijos de `02_synthetic_tx.sql`.
Desactiva los triggers append-only de `audit_logs` e `inventory_movements`
solo durante la transacción del reset y los reactiva al final.

## Usuarios sintéticos

Contraseña: `STAGING_USER_PASSWORD` (común a todos, solo staging).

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

5 ventas (una anulada), 5 pagos, 1 sesión de caja abierta, 2 movimientos de caja,
2 movimientos de inventario, 2 comandas de producción (BAR y KITCHEN) y 2
registros de auditoría.

## Notas

- `supabase/tests/backend.test.mjs` acepta `permission denied` o el error de
  aplicación (`UNAUTHENTICATED`/`FORBIDDEN`) en tres aserciones de `anon`,
  porque Supabase conserva `EXECUTE` por defecto sobre RPCs de `public` y la
  función falla cerrada. El rechazo se sigue verificando.
- Las escrituras de negocio van por RPC `SECURITY DEFINER`; las tablas solo
  tienen políticas de `SELECT`.
