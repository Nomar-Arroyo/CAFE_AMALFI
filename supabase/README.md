# Supabase / Backend

El backend está implementado como migraciones PostgreSQL y RPC `SECURITY
DEFINER`; no hay funciones Edge desplegadas ni secretos en este directorio.

```
migrations/
  20261126090000_0001_core_schema.sql
  20261126090100_0002_authz_rls.sql
  20261126090200_0003_commercial_rpc.sql
  20261126090300_0004_customer_sync.sql
  20261126090500_0005_production_station_reservations.sql
  20261126090600_0006_harden_app_grants.sql
  20261213090000_0007_branch_scope.sql
  20261213090100_0008_authz_helpers.sql
  20261213090200_0009_rpc_branch_checks.sql
  20261213090300_0010_internal_helpers.sql
  20261213090400_0011_privileges.sql
  20261216090500_0012_inventory_conflict_guard.sql
  20261221090000_0013_privilege_defaults.sql
  20261221091000_0014_client_ids_correlation.sql
sql_editor_all_migrations.sql  # script unificado para Supabase Dashboard
rollback/                     # scripts .down.sql de 0007–0011 (último recurso)
seed/demo.sql                 # datos sintéticos idempotentes para desarrollo
tests/bootstrap.sql           # simula auth/esquemas para PostgreSQL local
tests/backend.test.mjs        # 30 pruebas de integración y seguridad (oficial)
tests/backend.additional.test.mjs # 8 pruebas adicionales H1-H8 / autorización / integridad
tests/package.json
scripts/local-validate.mjs    # PostgreSQL 16 portable: init/start/stop/status/validate
staging/                      # herramientas de Staging (no ejecutadas en esta entrega)
functions/                    # reservado; el transporte usa RPC, no Edge Functions
```

El archivo histórico [`sql_editor_all_migrations.sql`](sql_editor_all_migrations.sql)
reúne solo las migraciones 0001–0011. Para un proyecto nuevo con el esquema
actual (0001–0014), aplica en orden los archivos de `migrations/` o usa
`supabase/staging/apply-migration.mjs` en Staging autorizado. Para una base ya
migrada, aplica únicamente las versiones pendientes con Supabase CLI; el SQL
Editor no registra versiones en el historial de migraciones de la CLI.

## Verificación local

Requiere PostgreSQL 14+ y Node 20+.

```bash
psql "$DATABASE_URL" -f tests/bootstrap.sql
psql "$DATABASE_URL" -f migrations/20261126090000_0001_core_schema.sql
psql "$DATABASE_URL" -f migrations/20261126090100_0002_authz_rls.sql
psql "$DATABASE_URL" -f migrations/20261126090200_0003_commercial_rpc.sql
psql "$DATABASE_URL" -f migrations/20261126090300_0004_customer_sync.sql
psql "$DATABASE_URL" -f migrations/20261126090500_0005_production_station_reservations.sql
psql "$DATABASE_URL" -f migrations/20261126090600_0006_harden_app_grants.sql
psql "$DATABASE_URL" -f migrations/20261213090000_0007_branch_scope.sql
psql "$DATABASE_URL" -f migrations/20261213090100_0008_authz_helpers.sql
psql "$DATABASE_URL" -f migrations/20261213090200_0009_rpc_branch_checks.sql
psql "$DATABASE_URL" -f migrations/20261213090300_0010_internal_helpers.sql
psql "$DATABASE_URL" -f migrations/20261213090400_0011_privileges.sql
psql "$DATABASE_URL" -f migrations/20261216090500_0012_inventory_conflict_guard.sql
psql "$DATABASE_URL" -f migrations/20261221090000_0013_privilege_defaults.sql
psql "$DATABASE_URL" -f migrations/20261221091000_0014_client_ids_correlation.sql
psql "$DATABASE_URL" -f seed/demo.sql

cd tests && npm ci && DATABASE_URL="$DATABASE_URL" npm test
DATABASE_URL="$DATABASE_URL" node --test backend.additional.test.mjs
```

## Validación reproducible en PostgreSQL 16

Con el runtime portable de PostgreSQL 16.16 (ver `docs/transfer-20261216/`
para el procedimiento completo):

```bash
node supabase/scripts/local-validate.mjs validate
```

Crea una base nueva, aplica `bootstrap.sql` + las 11 migraciones + `seed/demo.sql`,
ejecuta la suite oficial (29) y la adicional (8), y guarda hashes SHA-256,
inspección de esquema y logs en `docs/evidence/local-validation-<timestamp>/`.
El script exige el rol local `postgres` con contraseña aleatoria protegida y
nunca imprime credenciales ni toca Supabase.

`bootstrap.sql` crea `auth.users` y `auth.uid()`; en Supabase ya existen y **no**
debe aplicarse allí. `seed/demo.sql` inserta usuarios de Auth directos y solo es
para desarrollo.

## Contratos

- [API_CONTRACTS.md](../docs/API_CONTRACTS.md)
- [AUTHORIZATION.md](../docs/AUTHORIZATION.md)
- [DATABASE_SCHEMA.md](../docs/DATABASE_SCHEMA.md)
- [CUSTOMER_TABLETS.md](../docs/CUSTOMER_TABLETS.md)
- [SYNC_PROTOCOL.md](../docs/SYNC_PROTOCOL.md)
- [BACKEND_DEPLOYMENT.md](../docs/BACKEND_DEPLOYMENT.md)

No agregar `service_role` keys, JWT secrets ni contraseñas a este repositorio.