# Paquete de migración y pruebas para Staging — Café Amalfi POS

Fecha de preparación: 16 de diciembre de 2026
Estado: **APLICADO EN STAGING EL 16 DIC 2026 CON AUTORIZACIÓN EXPRESA.**
Resultado: 0007–0011 aplicadas (11 migraciones), suites 29/29 + 8/8, datos
sintéticos recargados y contrato de dashboard verificado por SQL. Quedan
pendientes `verify-api.mjs` / `verify-dashboard.mjs` y las 2 pruebas Mobile de
integración por falta de claves de API en el entorno. Detalle en
[INFORME_EJECUCION_STAGING_20261216.md](INFORME_EJECUCION_STAGING_20261216.md).
Producción no fue tocada.

> Nota histórica: este paquete se preparó inicialmente sin aplicar nada en
> Supabase; la aplicación remota se realizó después con autorización del
> propietario. Las secciones §1–§11 describen el paquete y su procedimiento; el
> estado real de ejecución y los pendientes están en el informe de ejecución.

## 0. Destino y guardas

| Proyecto | Ref | Uso en este paquete |
|---|---|---|
| `cafe-amalfi-staging` | `qkvwvaykkblpgzabvtkx` (us-east-1) | Único destino previsto, tras autorización |
| Producción | `sqgjtcfjkoolpcoyyqph` | **Prohibido tocar** |
| Tercer proyecto | `bnyaniyfbwiyyycxnhuj` | **Prohibido tocar** |

- **Estado histórico (preparación, 16 dic 2026, antes de la autorización):** no
  se modificó Staging ni Producción (no hubo conexiones remotas ni escrituras).
  La aplicación remota autorizada se ejecutó después y está detallada en
  [INFORME_EJECUCION_STAGING_20261216.md](INFORME_EJECUCION_STAGING_20261216.md)
  y en `docs/evidence/staging-20261216/`.
- `supabase/staging/lib/staging-env.mjs` compara el ref de `SUPABASE_URL`, el
  usuario de `DATABASE_URL` y `SUPABASE_PROJECT_REF`; si algo no coincide con
  Staging, aborta sin escribir.
- `supabase/staging/audit-privileges.mjs` (nuevo, solo lectura) audita
  privilegios efectivos y objetos propiedad de roles distintos de `postgres`
  (control preventivo de `supabase_admin`); rechaza Producción y cualquier
  proyecto distinto de Staging.
- `00_reset_tx.sql` exige `--allow-reset`.
- Configuración vigente: variables de proceso suministradas de forma segura,
  o `STAGING_ENV_FILE` explícito autorizado. No se carga automáticamente ningún
  `.env` heredado. `verify-api.mjs` y `verify-dashboard.mjs` no requieren la
  contraseña de BD; los scripts SQL sí. Variables según herramienta: `DATABASE_URL`
  (pooler `:6543`, usuario `postgres.<ref>`; el `:5432` también respondió el
  16 dic 2026), `SUPABASE_URL`, `SUPABASE_PROJECT_REF`, `SUPABASE_ANON_KEY`,
  `SUPABASE_SERVICE_ROLE_KEY` (solo scripts locales), `STAGING_USER_PASSWORD`,
  opcional `SUPABASE_DB_CA_PATH`.

---

## 1. Migraciones definitivas

Once migraciones en `supabase/migrations/` (fuente de verdad). Las versiones
0009, 0010 y 0011 fueron corregidas en la preparación inicial **antes** de su
aplicación autorizada posterior en Staging. Esta sección conserva los hashes
históricos; no autoriza reaplicar migraciones ni resetear datos.

| # | Archivo | SHA-256 |
|---|---|---|
| 1 | `20261126090000_0001_core_schema.sql` | `9480ed0ae14974b3e84c4a9c69581f978baf43df6d2076c705d0f25b88719c37` |
| 2 | `20261126090100_0002_authz_rls.sql` | `e5387a420030e9226cd23f5029d51c0a6b0e2403a629b998217fbf8789984e4d` |
| 3 | `20261126090200_0003_commercial_rpc.sql` | `71cef4d57a8a9e4eb6a76433a72b51c3bc6a09854b2e3d243a17f26b9d96fd6e` |
| 4 | `20261126090300_0004_customer_sync.sql` | `8b32b8845fb4cd0f7488f916e57d7bc44cab9c5135865ef6c5fb6a732d24a079` |
| 5 | `20261126090500_0005_production_station_reservations.sql` | `e94d00584b8956fb30b835d9ccf92288f3f121e2c599da56f5a03bc0fcc9620e` |
| 6 | `20261126090600_0006_harden_app_grants.sql` | `3af29068763e0b0512472a04c3f50920d7e4589357001c8f0cf39ba378b12c55` |
| 7 | `20261213090000_0007_branch_scope.sql` | `f2637e53b7cdd71eb44c535a23eb3881497d0c6c2b2b366e8653b2472756de3d` |
| 8 | `20261213090100_0008_authz_helpers.sql` | `f8ae18e67b2252f0e1e94091c27789e9079a5e963a7498bd736d4604edf74861` |
| 9 | `20261213090200_0009_rpc_branch_checks.sql` | `1697c054828ce884f5e108bea5f346ec49c90759fd5a59db9b879f561d634773` |
| 10 | `20261213090300_0010_internal_helpers.sql` | `cab542f42e7eec9601155c9d7afb416eaf89c3ae049175d117ff4aeb4b1c09be` |
| 11 | `20261213090400_0011_privileges.sql` | `c2fcc0899d35a009505a2231f60b8fe5e6b3a25b40477faf0bf47d38614e14af` |

Artefactos de apoyo (no son migraciones; no aplican en Supabase salvo lo indicado):

| Archivo | SHA-256 | Nota |
|---|---|---|
| `supabase/seed/demo.sql` | `cc26d62bc05ece047d388ef7c8884c3579f808073d9b2c60a84599fb738d237f` | Se aplica en Staging vía `apply-staging.mjs` |
| `supabase/sql_editor_all_migrations.sql` | `a071ae46d50b4e76a259eeaeee4d858a1cd3118046a193dfec24ac48e959e129` | Alternativa a CLI en proyecto vacío; **no** usar si se usa `db push` |
| `supabase/tests/bootstrap.sql` | `95541098768bbbdbf40137dbf9a8c7077e314356f99fc88a6fe4e1029e2931ec` | **Solo local**; nunca en Supabase |
| `supabase/tests/backend.test.mjs` | `839fe1be5e68ee8827232783deae3f342d39c2be1a33125b68dfcfc951e48411` | Suite oficial (29) |
| `supabase/tests/backend.additional.test.mjs` | `c6668d51143982062d98305efe2b71ced40e8d8f671df1a0325da7511109b1af` | Suite adicional (8); test 6 consciente de plataforma desde la ejecución en Staging |
| `supabase/staging/01_roles_readonly.sql` | `567fd7bc53a417890ace4a4762a16115a190d18293f9516ba91e9a95a349c664` | Roles/perfiles solo lectura |
| `supabase/staging/02_synthetic_tx.sql` | (sin cambios en esta misión) | Fase dashboard |
| `supabase/staging/00_reset_tx.sql` | (sin cambios en esta misión) | Reset de datos sintéticos |

Hashes verificados contra `docs/evidence/transfer-20261216/14_local_validate_scripted/summary.json`
para las migraciones, el seed y el bootstrap.

---

## 2. Orden de aplicación y dependencias

Orden estricto (dependencias secuenciales):

```
0001 core_schema
  └─ 0002 authz_rls (helpers app.*, RLS, roles por defecto)
       └─ 0003 commercial_rpc (RPC de terminales/venta/inventario/caja/salón/producción)
            └─ 0004 customer_sync (pairing, tablets, pedidos de cliente, cursor)
                 └─ 0005 production_station_reservations (estación, reservas, replay)
                      └─ 0006 harden_app_grants (revokes de app.* y anon)
                           └─ 0007 branch_scope (profiles.all_branches, deny-by-default)
                                └─ 0008 authz_helpers (validación de org activa y sucursal)
                                     └─ 0009 rpc_branch_checks (wrappers + contexto tablet)
                                          └─ 0010 internal_helpers (branch_id en sync, recibos H8, unicidad sale_number)
                                               └─ 0011 privileges (whitelist EXECUTE, default privileges globales)
```

Dependencias de datos/plataforma:

- `0001` requiere `pgcrypto` (esquema `extensions`) y `auth.users`/`auth.uid()`
  provistos por Supabase.
- `0002` crea `app.install_default_roles`; el seed lo invoca para cada
  organización.
- `0007` añade `profiles.all_branches` y hace backfill solo para `org_admin` de
  la propia organización.
- `0010` requiere `app.hash_token` (0004) y `app.current_profile_id` (0008);
  añade columnas e índices y reemplaza políticas `sync_*_select`.
- `0011` debe ejecutarse al final: fija la whitelist definitiva y los default
  privileges.

---

## 3. Backup requerido (antes de cualquier cambio)

1. Confirmar que el destino es Staging (`qkvwvaykkblpgzabvtkx`) y que el
   proyecto no contiene datos reales de producción.
2. Tomar snapshot/backup de la base Staging (Dashboard → Database → Backups, o
   `pg_dump` con `DATABASE_URL` del pooler en modo sesión/transacción según
   disponibilidad).
3. Registrar el estado inicial:
   ```sql
   select version, name from supabase_migrations.schema_migrations order by version;
   select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r';
   ```
4. Verificar que no haya objetos `public`/`app` previos que colisionen (el
   paquete está pensado para un proyecto nuevo/vacío o con 0001–0006 ya
   aplicadas de forma limpia; si hubiera migraciones aplicadas, revisar antes
   de continuar).
5. Guardar el backup fuera del repositorio y sin credenciales embebidas.

---

## 4. Verificaciones posteriores a la aplicación

Ejecutar como owner (`postgres`) salvo indicación:

| # | Verificación | Resultado esperado |
|---|---|---|
| 1 | `select count(*) from public.organizations;` | 2 (tras seed) |
| 2 | `select count(*) from public.profiles;` | 5 (tras seed) |
| 3 | Tablas `public` sin RLS | 0 (`40` tablas tras seed/migraciones) |
| 4 | `select count(*) from pg_roles where rolname = 'supabase_admin';` | 1 (Supabase) |
| 5 | `select rolname, rolbypassrls from pg_roles where rolname in ('service_role','anon','authenticated');` | `service_role` bypass true |
| 6 | Funciones `app` ejecutables por `authenticated` | exactamente 5: `current_profile_id`, `current_organization_id`, `has_permission_in`, `branch_allowed`, `production_station_allows` |
| 7 | RPC `public` ejecutables por `authenticated` | exactamente 13 de personal |
| 8 | RPC `public` ejecutables por `anon` | exactamente 7 de tablet |
| 9 | Helpers internos (`app.record_receipt`, `app.operation_branch`, `app.lookup_receipt`, etc.) | sin `EXECUTE` para `anon`/`authenticated`/`PUBLIC` |
| 10 | Default privileges globales (`pg_default_acl` sin `defaclnamespace` para rol `postgres`, funciones) | sin `EXECUTE` para `PUBLIC` |
| 11 | Función sonda creada por `postgres` tras migrar | `anon`/`authenticated` no pueden ejecutarla |
| 12 | `uq_sales_org_sale_number` existe en `pg_indexes` | 1 fila |
| 13 | Columnas `branch_id` en `sync_operations`/`sync_receipts` | existen; `NOT NULL` no exigido; índices `idx_sync_*_branch` presentes |
| 14 | `app.install_default_roles` | 22 permisos, 6 roles por organización |
| 15 | Seed | ADMIN_A y ADMIN_B con `all_branches=true`; cajero/cocina/mesonero `false` con A1 |
| 16 | `select app.branch_allowed('<orgA>', '<branchA2>')` con perfil restringido a A1 | `false`; con ADMIN_A `true`; ADMIN_B en A1 `false` |

Consultas de privilegios de referencia:

```sql
-- Funciones ejecutables por un rol
select n.nspname, p.proname, p.oid::regprocedure
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('app','public')
  and has_function_privilege('authenticated', p.oid, 'EXECUTE')
order by 1,2;

-- Default privileges
select pg_get_userbyid(defaclrole) as rol, defaclnamespace,
       defaclobjtype, defaclacl
from pg_default_acl order by 1,2,3;
```

---

## 5. Procedimiento de aplicación (histórico: ejecutado en Staging el 16 dic 2026)

> Estado: **ejecutado con autorización expresa el 16 dic 2026.** En la
> ejecución real no había `supabase` CLI instalado, por lo que las migraciones
> 0007–0011 se aplicaron con `psql --single-transaction` y se registraron en
> `supabase_migrations.schema_migrations`; el backup previo se hizo como
> exportación lógica JSON de las 40 tablas de `public` (fuera del repositorio).
> El procedimiento siguiente se conserva como referencia reproducible para un
> proyecto vacío o para futuras ventanas autorizadas.

Requisitos: autorización expresa del propietario, backup confirmado, `supabase`
CLI y Node 20+, archivo `.env.supabase.test` completo en
`CAFE_AMALFI_STAGING_PREP/`.

```powershell
# 1. Enlazar Staging (verificar ref dos veces)
supabase link --project-ref qkvwvaykkblpgzabvtkx

# 2. Simular y aplicar migraciones
supabase db push --db-url $env:DATABASE_URL --dry-run
supabase db push --db-url $env:DATABASE_URL

# 3. Seed + usuarios Auth (Admin API) + roles de solo lectura
cd supabase/tests
node ..\staging\apply-staging.mjs ..\seed\demo.sql 01_roles_readonly.sql

# 4. Suites de backend (fase backend: sin datos transaccionales)
npm test
node --test backend.additional.test.mjs

# 5. Fase dashboard: datos sintéticos + verificaciones API/dashboard
node ..\staging\apply-staging.mjs 02_synthetic_tx.sql
node ..\staging\verify-api.mjs
node ..\staging\verify-dashboard.mjs
```

Notas:

- El pooler en `:5432` (modo sesión) no respondió históricamente desde esta
  máquina, pero **sí respondió el 16 dic 2026** y se usó para aplicar las
  migraciones y ejecutar las suites; `:6543` (modo transacción) es el de
  `DATABASE_URL` en el paquete original.
- TLS estricto contra `supabase/staging/certs/supabase-pooler-ca.pem` o el CA
  oficial vía `SUPABASE_DB_CA_PATH` (validado el 16 dic 2026 con
  `audit-privileges.mjs` contra Staging).
- No usar `sql_editor_all_migrations.sql` si se aplica con `db push`: es una
  alternativa para proyecto vacío desde el Dashboard y no registra versiones en
  `supabase_migrations.schema_migrations`.
- Para volver a fase backend: `node ..\staging\apply-staging.mjs 00_reset_tx.sql --allow-reset`.

---

## 6. Rollback revisado

Scripts en `supabase/rollback/`. Son de último recurso; la restauración del
backup es la vía principal.

| Script | SHA-256 | Qué revierte |
|---|---|---|
| `20261213090400_0011_privileges.down.sql` | `957f3b4ee7d3bcad718e739ded502d89c45b032d434138c0a379318aa2bcb314` | Restaura grants previos a la whitelist y **devuelve** el `EXECUTE` global por defecto a `PUBLIC` (último paso) |
| `20261213090300_0010_internal_helpers.down.sql` | `f89e43258fd5a23d37e8a2fcc5e55748e2fe1b666f9a398c4401073b721becdd` | Elimina `branch_id`/índices/`uq_sales_org_sale_number`, borra `operation_branch`, `receipt_branch_allowed` y `lookup_receipt(uuid,text,uuid)`, restaura `lookup_receipt(uuid,text)`, `record_receipt`, `finish_conflict`, `write_audit`, `install_default_roles` y políticas `sync_*_select` de 0002 |
| `20261213090200_0009_rpc_branch_checks.down.sql` | `91115bc94f1a773b1fd1480e37a39ac7c27ca2ba5e313710b1b9454b86e1967d` | Elimina gateways de sucursal y devuelve cuerpos a `public`; restaura `resolve_device` y `rpc_claim_pairing_code` de 0004 |
| `20261213090100_0008_authz_helpers.down.sql` | `2cc21cae17fe3d58cb8c00a7c33c291b282284c5815135769deb97db56b26926` | Restaura helpers de autorización previos |
| `20261213090000_0007_branch_scope.down.sql` | `cce1713e5df6338737a73b7f6f8374a53c2f6ef0f0120f70865c45b12d3dfb3f` | Revierte `all_branches` y backfill |

Orden de reversión indicado por los scripts:
`0009 → 0008 → 0010 → 0007 → 0011`.

Verificación local realizada (16 dic 2026, `16_rollback_test.log`):

- Sobre base limpia con 0001–0011 + seed: `0011.down` → `0011` up →
  `0010.down` → `0010` up, sin errores.
- Tras el ciclo, suites oficial (29/29) y adicional (8/8) en verde.

No verificado en Supabase: la ejecución remota de los rollbacks requiere
autorización y backup previo. Advertencia: ejecutar `0011.down` reabre
`EXECUTE` de `authenticated` sobre helpers de `app` y de `anon` sobre RPC de
personal; usar solo en una ventana de mantenimiento controlada.

---

## 7. Matriz de grants (esperada localmente tras 0011)

### 7.1 Funciones de `app` con `EXECUTE` para `authenticated` (5)

`app.current_profile_id()`, `app.current_organization_id()`,
`app.has_permission_in(uuid, text)`, `app.branch_allowed(uuid, uuid)`,
`app.production_station_allows(text)`.

Resto de funciones de `app` (`record_receipt`, `lookup_receipt`,
`operation_branch`, `receipt_branch_allowed`, `finish_conflict`, `write_audit`,
`install_default_roles`, `resolve_device`, `assert_branch_allowed`,
`assert_permission`, `require_profile`, `conflict`, `assert_active_terminal`,
`rpc_*_internal`, etc.): **sin** `EXECUTE` para `PUBLIC`, `anon` ni
`authenticated`.

### 7.2 RPC de `public` con `EXECUTE` para `authenticated` (13)

`rpc_register_terminal`, `rpc_revoke_terminal`, `rpc_confirm_sale`,
`rpc_adjust_inventory`, `rpc_open_cash_session`, `rpc_close_cash_session`,
`rpc_open_dining_session`, `rpc_add_dining_item`, `rpc_send_production`,
`rpc_update_production_status`, `rpc_create_pairing_code`,
`rpc_revoke_customer_device`, `rpc_pull_catalog` (todas `(jsonb)`).

### 7.3 RPC de `public` con `EXECUTE` para `anon` (7)

`rpc_renew_device_session`, `rpc_device_heartbeat`, `rpc_claim_pairing_code`,
`rpc_device_menu`, `rpc_submit_customer_order`, `rpc_customer_order_status`,
`rpc_cancel_customer_order` (todas `(jsonb)`).

`PUBLIC` no tiene `EXECUTE` sobre ninguna función de `public` ni `app`.

### 7.4 Tablas, secuencias y esquemas

| Objeto | `PUBLIC` | `anon` | `authenticated` | `service_role` |
|---|---|---|---|---|
| Esquema `app` | — | sin `USAGE` | `USAGE` | verificado en Staging: sin grants de tabla; `rolbypassrls=true` |
| Tablas `public` | — | sin privilegios | solo `SELECT` (sujeto a RLS) | verificado en Staging: `arwdDxtm` en 40 tablas (280 grants); `rolbypassrls=true` |
| Secuencias `public` | — | sin privilegios | sin privilegios | verificado en Staging: `arwdDxtm`/`rwU` por `supabase_admin` (default ACL); `postgres` sin concesiones a clientes |
| Esquema `public` (funciones) | sin `EXECUTE` | solo 7 RPC | solo 13 RPC | verificado en Staging: 5 helpers `app` + 13 RPC `authenticated` + 7 RPC `anon` (whitelist exacta) |

### 7.5 Default privileges (rol `postgres`)

- Global (sin `IN SCHEMA`): `revoke execute on functions from public`.
- `IN SCHEMA public`: `revoke execute on functions from anon, authenticated, public`;
  `revoke all on tables from anon`; `revoke insert, update, delete, truncate on
  tables from authenticated`; `revoke all on sequences from anon, authenticated`.
- `IN SCHEMA app`: `revoke execute on functions from anon, authenticated, public`.
- Los default privileges de `supabase_admin` no son alterables por `postgres`;
  **verificado en Staging (16 dic 2026):** `supabase_admin` es superusuario con
  `rolbypassrls=true`, `set role supabase_admin` está denegado para `postgres`,
  y sus default ACL en `public` conceden `anon=X, authenticated=X` en funciones
  y `arwdDxtm` en tablas/secuencias a objetos creados por esa ruta. Todos los
  objetos actuales de `public`/`app` son propiedad de `postgres`; el control
  preventivo es `supabase/staging/audit-privileges.mjs` (falla si aparece
  cualquier objeto con grants fuera de la whitelist).

---

## 8. Usuarios sintéticos necesarios

Creados/actualizados por `apply-staging.mjs` vía Admin API de GoTrue con UUID
fijos y contraseña común `STAGING_USER_PASSWORD` (nunca versionada).

| UUID | Email | Perfil | Rol | Sucursales |
|---|---|---|---|---|
| `cccccccc-cccc-4ccc-8ccc-ccccccccccc1` | `admin@amalfi.demo` | Admin Demo | `org_admin` | Todas (A1, A2) por `all_branches=true` |
| `cccccccc-cccc-4ccc-8ccc-ccccccccccc2` | `cajero@amalfi.demo` | Cajero Demo | `cashier` | A1 |
| `cccccccc-cccc-4ccc-8ccc-ccccccccccc3` | `cocina@amalfi.demo` | Cocina Demo | `kitchen` | A1 |
| `cccccccc-cccc-4ccc-8ccc-ccccccccccc4` | `mesonero@amalfi.demo` | Mesonero Demo | `waiter` | A1 |
| `dddddddd-dddd-4ddd-8ddd-ddddddddddd1` | `admin@ajena.demo` | Admin Ajena | `org_admin` | B1 (otra organización) |
| `cccccccc-cccc-4ccc-8ccc-ccccccccccc5` | `gerente.lectura@amalfi.demo` | Gerente Solo Lectura | `gerente_lectura` (12 `*.read`) | A1 y A2 (`all_branches=false`) |
| `cccccccc-cccc-4ccc-8ccc-ccccccccccc6` | `restringido@amalfi.demo` | Usuario Restringido | `consulta_restringida` (`org.read`, `catalog.read`, `sales.read`) | A1 (`all_branches=false`) |

---

## 9. Casos de prueba remotos y resultados esperados

| # | Caso remoto | Cómo | Resultado esperado |
|---|---|---|---|
| R1 | Migraciones desde proyecto vacío | `supabase db push` (0001–0011) | 11 migraciones aplicadas, sin errores; 40 tablas `public`, 0 sin RLS |
| R2 | Seed + roles | `apply-staging.mjs ../seed/demo.sql 01_roles_readonly.sql` | 7 usuarios Auth confirmados, 7 perfiles, 2 roles personalizados |
| R3 | Suite oficial en Staging | `cd supabase/tests && npm test` con `DATABASE_URL` | 29/29 |
| R4 | Suite adicional en Staging | `node --test backend.additional.test.mjs` | 8/8 (o diferencias documentadas por `supabase_admin`/`service_role`) |
| R5 | Whitelist con JWT real | PostgREST con clave `anon`: `rpc_pull_catalog`, `rpc_confirm_sale` | Denegado (`permission denied` / `FORBIDDEN`); `rpc_device_menu` con token inválido responde error de aplicación |
| R6 | Whitelist como `authenticated` | JWT de `cajero@amalfi.demo`: `rpc_confirm_sale` sin permiso de sucursal/ajena | `FORBIDDEN` con `hint=FORBIDDEN`, sin `BRANCH_INVALID` |
| R7 | Aislamiento entre organizaciones | `admin@ajena.demo` intenta leer/registrar en org Café Amalfi | `FORBIDDEN` / 0 filas |
| R8 | Restricción de sucursal | `restringido@amalfi.demo` (A1) intenta operar en A2 | `FORBIDDEN`; `rpc_pull_catalog` solo mesas de A1 |
| R9 | Gerente solo lectura | `gerente.lectura@amalfi.demo` intenta `rpc_register_terminal` | `FORBIDDEN` (solo `*.read`) |
| R10 | Recibos H8 staff | Cierre de caja/conflicto sin terminal en A2 con clave; `admin` restringido a A1 reintenta | `FORBIDDEN` sin `entity_id`; no sobrescribe la operación |
| R11 | Recibos H8 tablet | Tablet de A1 crea pedido; tablet de A2 reutiliza la clave | `FORBIDDEN` sin `order_id` |
| R12 | Default privileges | Crear función sonda como `postgres` en SQL Editor; `select has_function_privilege('anon', ..., 'EXECUTE')` | `false`; `pg_default_acl` global sin `PUBLIC` |
| R13 | `supabase_admin` | Crear función como `supabase_admin` (o inspeccionar `pg_default_acl` de ese rol) | Documentar si `anon`/`authenticated` heredan `EXECUTE`; si sí, añadir revoke explícito en migración nueva |
| R14 | `service_role` | Verificar `rolbypassrls` y acceso administrativo; confirmar que la app nunca lo usa | Bypass RLS esperado en Supabase; ninguna clave secreta en cliente/repo |
| R15 | Auth/API | `verify-api.mjs` (login, perfil, permisos, refresh, logout, token inválido) | Todos los checks en verde |
| R16 | Dashboard | `02_synthetic_tx.sql` + `verify-dashboard.mjs` | Ventas por moneda, anulada, sucursal, paginación, caja, producción con líneas, inventario y auditoría correctos |
| R17 | Mobile Staging | `flutter test` con `STAGING_SUPABASE_URL`, `STAGING_SUPABASE_PUBLISHABLE_KEY` y `STAGING_USER_PASSWORD` | Las 2 pruebas de `staging_backend_integration_test.dart` se ejecutan y aprueban |
| R18 | Rollback (ventana autorizada) | `0011.down` + `0010.down` + reaplicar | Sin errores; suites 29/29 + 8/8 |

### Estado real de R1–R18 (ejecución autorizada del 16 dic 2026)

| # | Estado | Evidencia / nota |
|---|---|---|
| R1 | Ejecutado (parcial: 0007–0011 sobre 0001–0006 ya aplicadas) | 11 migraciones en `schema_migrations`, 40 tablas, 0 sin RLS (`02_post_migration_verify.log`, `10_final_state.log`) |
| R2 | Ejecutado | 7 usuarios Auth, 7 perfiles, 2 roles personalizados (`01_apply_0007_0011.log`, `10_final_state.log`) |
| R3 | Ejecutado | 29/29 (`05_official_suite_staging.log`) |
| R4 | Ejecutado | 8/8 tras hacer el test 6 consciente de plataforma (`07_additional_suite_staging_v2.log`) |
| R5–R9 | Pendiente (requiere claves API) | No había `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` ni `STAGING_USER_PASSWORD`; cubierto parcialmente por SQL/RLS en suites R3/R4 |
| R10–R11 | Cubierto por SQL; pendiente por API/JWT | Tests adicionales 4 y 5 en Staging (recibos H8 staff y tablet) |
| R12 | Ejecutado | Función y tabla sonda creadas por `postgres`: `PUBLIC`/`anon`/`authenticated` sin `EXECUTE`; `authenticated` solo `SELECT` (`03_grants_probe.log`) |
| R13 | Ejecutado (riesgo residual documentado) | Default ACL de `supabase_admin` inspeccionado; no alterable por `postgres`; control preventivo `audit-privileges.mjs` (11/11 OK en Staging) |
| R14 | Ejecutado | `service_role` con `rolbypassrls=true` y 280 grants de tabla; la app no usa claves secretas |
| R15 | Pendiente (requiere claves API) | `verify-api.mjs` no ejecutado |
| R16 | Parcial | Contrato de datos verificado por SQL (`09_dashboard_contract_sql.log`); `verify-dashboard.mjs` pendiente de claves API |
| R17 | Pendiente (requiere variables de entorno) | `STAGING_SUPABASE_URL`, `STAGING_SUPABASE_PUBLISHABLE_KEY`, `STAGING_USER_PASSWORD` |
| R18 | No ejecutado en Staging | Verificado localmente (`16_rollback_test.log`) |

---

## 10. Resultados esperados del paquete

- Migraciones aplicadas en orden sin errores; esquema de 40 tablas con RLS en
  todas.
- Suite oficial 29/29 y adicional 8/8 en la fase backend (sin datos
  transaccionales).
- Whitelist de funciones idéntica a la matriz §7 (salvo diferencias de
  plataforma que se documentarán, no se ocultarán).
- H6/H7 con resultado explícito tras R13/R14; cualquier diferencia de
  `supabase_admin` se convierte en migración correctiva nueva, no en un parche
  silencioso.
- `verify-api.mjs` y `verify-dashboard.mjs` en verde tras `02_synthetic_tx.sql`.
- Cualquier fallo remoto se registra con consulta, salida y decisión antes de
  continuar; no se aplica ninguna migración correctiva sin autorización.

**Resultado obtenido el 16 dic 2026:** 0007–0011 aplicadas sin errores;
40 tablas con RLS; suites 29/29 + 8/8; reset y recarga sintética correctos;
contrato de dashboard por SQL verificado; `audit-privileges.mjs` 11/11 en
Staging. Pendientes únicamente los casos que dependen de claves de API
(R5–R9, R15, R16 vía API, R17) y el rollback remoto (R18).

---

## 11. Estado de intervención remota

- **Entrega inicial (sin autorización):** no se ejecutó `supabase link`,
  `supabase db push`, `apply-staging.mjs`, `verify-api.mjs` ni
  `verify-dashboard.mjs`; no se conectó a ningún proyecto Supabase.
- **Ejecución autorizada (16 dic 2026):** se aplicaron 0007–0011 en Staging
  (`qkvwvaykkblpgzabvtkx`), se ejecutó el reset y las suites 29/29 + 8/8, y se
  recargaron los datos sintéticos. No se tocó Producción
  (`sqgjtcfjkoolpcoyyqph`) ni el tercer proyecto.
- **Pendiente:** `verify-api.mjs`, `verify-dashboard.mjs` y las 2 pruebas
  Mobile de integración requieren `SUPABASE_ANON_KEY`,
  `SUPABASE_SERVICE_ROLE_KEY` y `STAGING_USER_PASSWORD` en
  `.env.supabase.test`; no estaban disponibles.
- No hay credenciales en este documento ni en la evidencia. El rollback remoto
  no se ejecutó; el respaldo lógico previo de datos está en
  `C:/Users/Acer/AppData/Local/Temp/amalfi-staging-backup/public-data-before-0007/`
  (fuera del repositorio).
