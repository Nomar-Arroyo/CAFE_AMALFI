# Paquete de pruebas — Café Amalfi POS

Fecha: 16 de diciembre de 2026
Alcance: validación local (PostgreSQL 16.16 portable + Flutter 3.47.7 / Dart 3.13.5).
Estado (histórico de preparación): paquete preparado y validado localmente; en
esa entrega inicial ninguna operación remota fue ejecutada. **Actualización 16
dic 2026:** con autorización expresa se aplicó el paquete en Staging
(0007–0011, suites 29/29 + 8/8, reset y recarga sintética, contrato dashboard
por SQL); ver [INFORME_EJECUCION_STAGING_20261216.md](INFORME_EJECUCION_STAGING_20261216.md)
y `docs/evidence/staging-20261216/`. Las validaciones que dependen de claves
de API (`verify-api.mjs`, `verify-dashboard.mjs`, 2 pruebas Mobile Staging)
siguen pendientes de un mecanismo seguro de configuración Staging. El cierre
vigente se documenta en [../PILOTO_CIERRE_TECNICO.md](../PILOTO_CIERRE_TECNICO.md):
los resultados siguientes son históricos, no habilitan el piloto. Los scripts
ya no cargan automáticamente `.env.supabase.test`; usar variables proporcionadas
por el propietario o `STAGING_ENV_FILE` explícito y autorizado. No recuperar el
archivo heredado ni distribuir el ZIP sensible.

Documentos relacionados:

- [PAQUETE_STAGING.md](PAQUETE_STAGING.md): migraciones, hashes, rollback, grants y casos remotos.
- [INFORME_FINAL_TRANSFERENCIA.md](INFORME_FINAL_TRANSFERENCIA.md): informe final 16.1–16.10.
- Evidencia cruda: `docs/evidence/transfer-20261216/`.

---

## 1. Inventario de pruebas

### 1.1 Backend — suite oficial (`supabase/tests/backend.test.mjs`, 29 pruebas)

Comando: `cd supabase/tests && npm test` (equivalente a `node --test backend.test.mjs`).
Requiere `DATABASE_URL` apuntando a una base con bootstrap + migraciones 0001–0011 + seed.

| # | Prueba | Área |
|---|---|---|
| 1 | esquema aplicado con RLS y privilegios mínimos | Esquema / RLS / grants |
| 2 | anon no lee tablas ni ejecuta RPC de personal | Seguridad / anon |
| 3 | helpers internos de app no son ejecutables por roles de cliente | Grants / H3 |
| 4 | aislamiento por organización y denegación de escritura directa | Aislamiento / H2 |
| 5 | cajero no administra configuración ni tablets | Permisos por rol |
| 6 | venta atómica, idempotente y con recibo verificable | Ventas / idempotencia |
| 7 | precio manipulado se rechaza, se audita y exige nueva clave | Integridad / conflictos |
| 8 | stock insuficiente revierte la venta completa | Atomicidad / inventario |
| 9 | venta de mesa cierra sesión y libera la mesa | Salón |
| 10 | terminal revocado no puede confirmar ventas | Terminales |
| 11 | perfil deshabilitado no opera | Autorización |
| 12 | pairing: código de un solo uso, hash persistido y vencimiento | Tablets / pairing |
| 13 | dispositivo revocado pierde acceso al menú | Tablets |
| 14 | menú de tablet sin productos sintéticos y con precios de servidor | Tablets / catálogo |
| 15 | pedido de cliente: totales de servidor, producción y sin venta/pagos | Pedidos de cliente |
| 16 | cocina/barra actualizan el estado visible del pedido | Producción |
| 17 | estación de producción limita lectura, envío y cambio de estado | Producción / permisos |
| 18 | venta de mesa consume las reservas del pedido sin liberarlas dos veces | Reservas |
| 19 | venta directa no consume ni libera reservas de una mesa | Reservas |
| 20 | venta de mesa libera las reservas de líneas no vendidas | Reservas |
| 21 | estación autorizada envía y avanza su comanda; el replay es idempotente | Producción / idempotencia |
| 22 | cancelación del cliente libera reservas y es idempotente | Pedidos de cliente |
| 23 | no se cancela un pedido que ya está en preparación | Pedidos de cliente |
| 24 | descarga incremental de catálogo con cursor y alcance de sucursal | Catálogo / cursor |
| 25 | auditoría y movimientos son append-only | Auditoría / integridad |
| 26 | lista blanca de ejecución y defaults estrictos | Grants / H3 |
| 27 | all_branches es explícito y deny-by-default | H1 / sucursales |
| 28 | sucursal ajena bloquea RPC, terminal y payload manipulados | H2 / H4 (SAVEPOINT) |
| 29 | tablet no resuelve mesas ni códigos de otra organización/sucursal | Tablets / aislamiento |

### 1.2 Backend — suite adicional (`supabase/tests/backend.additional.test.mjs`, 8 pruebas)

Comando: `cd supabase/tests && node --test backend.additional.test.mjs`.
Misma base que la suite oficial (sin datos transaccionales).

| # | Prueba | Qué verifica |
|---|---|---|
| 1 | H1: all_branches explícito, asignaciones, perfil deshabilitado y organización suspendida | Admin con `all_branches=true` ve todas las sucursales propias; perfil con asignaciones explícitas solo las listadas; perfil sin asignaciones queda denegado; perfil deshabilitado y organización `suspended` → `UNAUTHENTICATED`; `rpc_pull_catalog` acotado a sucursal |
| 2 | H2: contrato FORBIDDEN sin enumeración y casos positivos de sucursal | Error de sucursal ajena tiene `hint='FORBIDDEN'` y el mensaje no menciona `BRANCH_INVALID`; ADMIN_A sí puede registrar terminal en su sucursal A2 |
| 3 | H3: default privileges globales, whitelist y helpers internos | 5 funciones `app` ejecutables por `authenticated`; 13 RPC `public` para `authenticated`; 7 para `anon` (listas exactas); helpers internos no ejecutables; función y tabla sonda creadas por owner sin `EXECUTE` para PUBLIC (`aclexplode`, grantee 0 ausente) |
| 4 | H8: recibos sin terminal aislados por sucursal (staff, conflictos y sync RLS) | Cierres de caja y conflictos sin terminal en A1/A2; perfil restringido a A1 recibe `FORBIDDEN` al replicar/consultar clave de A2 sin fuga de `entity_id`; replay propio devuelve `duplicate`; `sync_receipts` solo muestra filas de A1; ADMIN_B recibe `CASH_SESSION_INVALID` sin `entity_id`/`operation_type` |
| 5 | H8: recibos de tablet sin terminal aislados por sucursal del dispositivo | Pedido de tablet A1; tablet A2 no puede reutilizar la clave (FORBIDDEN sin `order_id`); replay en el mismo dispositivo devuelve `duplicate` |
| 6 | H6/H7: matriz de service_role y supabase_admin según plataforma | En local: `service_role` con `rolbypassrls=true` y 0 grants de tabla, sin `supabase_admin`. En Supabase: `service_role` con grants de tabla, `supabase_admin` superusuario con `rolbypassrls`. En ambas: `anon` sin grants de tabla y `authenticated` sin escritura directa en `public` |
| 7 | autorización: rol no autorizado, terminal revocado, dispositivo revocado y ajuste de inventario | Cocina no confirma venta (`FORBIDDEN`); terminal revocado en salón y en `rpc_adjust_inventory` → `TERMINAL_INVALID` sin mover stock (10000 → 10000, 0 movimientos); terminal de otra organización → `TERMINAL_INVALID`; ajuste válido → aceptado, duplicado idempotente, stock 11000 y 1 movimiento; dispositivo revocado → `DEVICE_SESSION_INVALID` |
| 8 | integridad: unicidad de sale_number por organización y rollback de la venta duplicada | Dos ventas con mismo `sale_number` y distinta clave → rechazo de unicidad (`uq_sales_org_sale_number`); solo 1 venta, 1 pago, stock 4000 y 1 movimiento `SALE_CONSUMPTION` |

### 1.3 Frontend y paquetes (análisis estático + tests existentes)

| Componente | Comando | Resultado | Evidencia |
|---|---|---|---|
| `apps/desktop` | `flutter analyze --no-pub` | Sin issues (exit 0) | `07_desktop_analyze_after_pubget.log` |
| `apps/desktop` | `flutter test --no-pub` | 90/90 aprobadas (exit 0; 88 previas + 2 de adaptador `close_cash_session`) | `09_desktop_test_after_pubget.log`, `19_continuidad_20261216/19_desktop_test.log` |
| `apps/mobile` | `flutter pub get` (online) | Dependencias resueltas (`supabase_flutter 2.18.4`) | `08_mobile_pubget_online.log` |
| `apps/mobile` | `flutter analyze --no-pub` | Sin issues (exit 0) | `10_mobile_analyze_after_pubget.log` |
| `apps/mobile` | `flutter test --no-pub` | 7 aprobadas, 2 omitidas (integración Staging sin variables), exit 0 | `11_mobile_test_after_pubget.log` |
| `packages/core_money` | `dart test` / `dart analyze` | 12/12, sin issues | `12_packages_tests.log`, `17_packages_analyze.log` |
| `packages/core_sync` | `dart test` / `dart analyze` | 14/14, sin issues | idem |
| `packages/data_local` | `dart test` / `dart analyze` | 23/23, sin issues | idem |
| `packages/data_migration` | `dart test` / `dart analyze` | 6/6, sin issues | idem |
| `packages/amalfi_brand_assets` | `flutter test --no-pub` / `flutter analyze --no-pub` | 2/2, sin issues | `13_brand_assets_test.log`, `17_packages_analyze.log` |

Archivos de prueba Desktop (8): `desktop_sync_service_test.dart`,
`production_order_output_test.dart`, `secure_session_store_test.dart`,
`supabase_config_test.dart`, `supabase_connection_probe_test.dart`,
`sync_transport_test.dart`, `widget_test.dart`,
`windows_credential_vault_test.dart`.

Archivos de prueba Mobile (4): `mobile_config_test.dart`,
`staging_backend_integration_test.dart` (2 pruebas omitidas si faltan
`STAGING_SUPABASE_URL`, `STAGING_SUPABASE_PUBLISHABLE_KEY` y
`STAGING_USER_PASSWORD`), `supabase_initialization_test.dart`, `widget_test.dart`.

### 1.4 Verificaciones complementarias ejecutadas

| Verificación | Resultado | Evidencia |
|---|---|---|
| Validación scripted desde base nueva (`local-validate.mjs validate`) | bootstrap + 11 migraciones + seed OK; 40 tablas, 0 sin RLS; 29/29 + 8/8 | `14_local_validate_scripted.log`, `14_local_validate_scripted/` |
| `sql_editor_all_migrations.sql` regenerado desde base limpia | Aplicado sin errores; 29/29 + 8/8 | `15_sql_editor_combined_test.log` |
| Rollback 0011.down → 0011 up → 0010.down → 0010 up + suites | Sin errores; 29/29 + 8/8 tras reaplicar | `16_rollback_test.log` |
| Línea base antes de corregir (reproducción del informe) | 6/29 (23 fallos, coincide con el informe de transferencia) | `01_baseline_suite.log` |
| Ejecución en Staging (autorizada 16 dic 2026) | 0007–0011 aplicadas; 29/29 + 8/8; reset + recarga sintética; contrato dashboard por SQL | `docs/evidence/staging-20261216/` + `INFORME_EJECUCION_STAGING_20261216.md` |
| Revalidación local tras ajuste del test H6/H7 | 29/29 + 8/8 | `18_local_validate_after_staging_fix/` |
| Continuidad 16 dic 2026: validación local desde base limpia + Desktop/Mobile | 29/29 + 8/8; Desktop 90/90; Mobile 7 + 2 omitidas; analyze limpio | `19_continuidad_20261216/` |
| Auditoría preventiva de privilegios (`audit-privileges.mjs`) | 11/11 en Staging (TLS estricto) y 11/11 en local; advertencia informativa de default ACL de `supabase_admin` | `19_continuidad_20261216/19_audit_privileges_staging.log`, `19_audit_privileges_local.log` |

---

## 2. Matriz de roles y permisos

### 2.1 Roles de sistema (instalados por `app.install_default_roles`)

22 permisos: `org.read`, `settings.read`, `settings.manage`, `profiles.read`,
`profiles.manage`, `devices.manage`, `catalog.read`, `catalog.manage`,
`inventory.read`, `inventory.manage`, `cash.read`, `cash.manage`,
`tables.read`, `tables.manage`, `sales.read`, `sales.create`,
`production.read`, `production.send`, `production.update`, `audit.read`,
`reports.read`, `sync.read`.

| Rol | Permisos efectivos | Puede leer sync |
|---|---|---|
| `org_admin` | Los 22 | Sí |
| `manager` | Todos menos `profiles.manage` | Sí |
| `cashier` | `org.read`, `settings.read`, `profiles.read`, `catalog.read`, `inventory.read`, `cash.read`, `cash.manage`, `tables.read`, `sales.read`, `sales.create`, `production.read` | No |
| `waiter` | `org.read`, `settings.read`, `profiles.read`, `catalog.read`, `tables.read`, `tables.manage`, `sales.read`, `sales.create`, `production.read`, `production.send` | No |
| `kitchen` | `org.read`, `settings.read`, `profiles.read`, `catalog.read`, `tables.read`, `production.read`, `production.update` | No |
| `bar` | Igual que `kitchen` | No |

### 2.2 Perfiles sintéticos locales (`supabase/seed/demo.sql`)

| Perfil (UUID) | Organización | Rol | `all_branches` | `profile_branches` | Uso en pruebas |
|---|---|---|---|---|---|
| `cccccccc-…-ccc1` Admin Demo | Café Amalfi (demo) | `org_admin` | `true` | — | Acceso global dentro de su org; positivo en A1/A2 |
| `cccccccc-…-ccc2` Cajero Demo | Café Amalfi (demo) | `cashier` | `false` | A1 | Ventas, caja, permisos limitados |
| `cccccccc-…-ccc3` Cocina Demo | Café Amalfi (demo) | `kitchen` | `false` | A1 | Producción, negado en ventas/config |
| `cccccccc-…-ccc4` Mesonero Demo | Café Amalfi (demo) | `waiter` | `false` | A1 | Salón/pedidos |
| `dddddddd-…-ddd1` Admin Ajena | Organización Aislada (demo) | `org_admin` | `true` | — (solo B1 existe) | Aislamiento entre organizaciones |

### 2.3 Perfiles de solo lectura para Staging (`01_roles_readonly.sql`)

| Perfil (UUID) | Email | Rol | `all_branches` | `profile_branches` |
|---|---|---|---|---|
| `cccccccc-…-ccc5` | `gerente.lectura@amalfi.demo` | `gerente_lectura` (12 permisos `*.read`) | `false` | A1 y A2 |
| `cccccccc-…-ccc6` | `restringido@amalfi.demo` | `consulta_restringida` (`org.read`, `catalog.read`, `sales.read`) | `false` | A1 |

### 2.4 Matriz de ejecución de funciones (post-0011, verificada localmente)

| Objeto | `PUBLIC` | `anon` | `authenticated` |
|---|---|---|---|
| Esquema `app` (USAGE) | — | No | Sí |
| Helpers RLS de `app` (5) | No | No | Sí |
| Resto de helpers/funciones de `app` | No | No | No |
| RPC de personal en `public` (13) | No | No | Sí |
| RPC de tablet en `public` (7) | No | Sí | No |
| Tablas de `public` | No | No | Solo `SELECT` (RLS) |
| Secuencias de `public` | No | No | No |

Listado exacto de funciones y privilegios por defecto: ver
[PAQUETE_STAGING.md](PAQUETE_STAGING.md) §8.

---

## 3. Matriz de organización y sucursales

| Organización | Sucursal | Almacén | Caja | Mesas |
|---|---|---|---|---|
| `11111111-…-1111` Café Amalfi (demo), `active` | `aaaaaaaa-…-aaa1` Sede Centro (A1) | `aaaaaaaa-…-aa01` Almacén Centro | `aaaaaaaa-…-aa02` Caja Centro 1 | `aaaaaaaa-…-aa11` Mesa 1; `aaaaaaaa-…-aa12` Mesa 2 |
| `11111111-…-1111` Café Amalfi (demo) | `aaaaaaaa-…-aaa2` Sede Playa (A2) | — (las pruebas crean el suyo en A2) | — (se crea en pruebas) | — |
| `22222222-…-2222` Organización Aislada (demo), `active` | `bbbbbbbb-…-bbb1` Sede Ajena (B1) | `bbbbbbbb-…-bb01` Almacén Ajeno | — | `bbbbbbbb-…-bb11` Mesa Ajena 1 |

Reglas verificadas:

- Un perfil con `all_branches=true` alcanza todas las sucursales **de su
  organización** y ninguna de otra.
- Un perfil con `all_branches=false` solo alcanza las filas de
  `profile_branches`; sin filas, no alcanza ninguna sucursal (deny-by-default).
- Sucursal ajena o inexistente en RPC de personal → `FORBIDDEN` (`hint='FORBIDDEN'`),
  sin revelar si el recurso existe en otra organización.
- Recibos de sincronización (`sync_operations`/`sync_receipts`): staff solo ve
  los de sucursales permitidas; tablet solo los de la sucursal de su
  dispositivo; fila sin `branch_id` resoluble no es visible.
- `rpc_adjust_inventory`: terminal inexistente, de otra organización o revocado
  → `TERMINAL_INVALID` (sin movimiento de stock); terminal y almacén de
  sucursales distintas → `FORBIDDEN`.

---

## 4. Datos sintéticos de prueba

### 4.1 Seed local (`supabase/seed/demo.sql`)

- 2 organizaciones, 3 sucursales, 2 almacenes, 1 caja, 3 mesas, 1 tipo de cambio
  USD→VES (365000/10000).
- 5 usuarios Auth simulados + 5 perfiles (`all_branches` explícito: `true` para
  ADMIN_A y ADMIN_B; `false` para cajero, cocina y mesonero).
- Roles de sistema instalados en ambas organizaciones.
- Catálogo: 4 productos propios (LATTE 350 BAR, AREPA 500 KITCHEN, AGUA 150
  UNASSIGNED, SYNTH 0 sintético) + 1 producto de la org ajena; 5 variantes; 2
  modificadores.
- Inventario inicial (milésimas): LATTE-REG 5000, AREPA-Q 3000, AGUA-500 10000.

### 4.2 Datos transaccionales de Staging (`supabase/staging/02_synthetic_tx.sql`)

UUID fijos e idempotentes (`on conflict do nothing`): terminal de staging,
1 sesión de caja abierta, 5 ventas (una anulada, una en Playa), 5 pagos,
2 movimientos de caja, 2 movimientos de inventario, 2 comandas de producción
(BAR y KITCHEN) con 2 líneas y 2 registros de auditoría. Solo deben cargarse en
la fase dashboard; las suites de backend asumen conteos en 0.

---

## 5. Procedimiento de inicialización

### 5.1 Local (recomendado, reproducible)

Requisitos: Windows con PostgreSQL 16.16 portable en
`C:/Users/Acer/AppData/Local/Temp/amalfi-pg16-runtime` (o `AMALFI_PG_HOME`),
Node 20+, Flutter 3.47.7 / Dart 3.13.5.

```bash
# 1. Inicializar clúster (si no existe). Crea rol local postgres con contraseña
#    aleatoria en credentials/pgpass.txt (ACL restringida, nunca se imprime).
node supabase/scripts/local-validate.mjs init

# 2. Validación completa desde base nueva (arranca, crea base, aplica
#    bootstrap + 0001–0011 + seed, ejecuta ambas suites y detiene el servidor).
node supabase/scripts/local-validate.mjs validate
```

Salida esperada: `VALIDACIÓN LOCAL APROBADA`, evidencias en
`docs/evidence/local-validation-<timestamp>/` (o `AMALFI_EVIDENCE_DIR`).
Variables opcionales: `AMALFI_PG_HOME`, `AMALFI_PGPORT`, `AMALFI_DB_NAME`,
`AMALFI_EVIDENCE_DIR`.

> Nota operativa: en este entorno el servidor portable debe arrancarse y usarse
> dentro de la misma sesión de shell; el script `validate` lo hace de forma
> autocontenida y se auto-recupera si el arranque falla.

### 5.2 Local manual (equivalente)

```bash
psql "$DATABASE_URL" -f supabase/tests/bootstrap.sql
for f in supabase/migrations/*.sql; do psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f "$f"; done
psql "$DATABASE_URL" -f supabase/seed/demo.sql
cd supabase/tests && npm ci && DATABASE_URL="$DATABASE_URL" npm test
DATABASE_URL="$DATABASE_URL" node --test backend.additional.test.mjs
```

### 5.3 Staging (ejecutado con autorización el 16 dic 2026)

Ejecutado: 0007–0011 aplicadas con `psql --single-transaction` y registradas en
`schema_migrations`; suites 29/29 + 8/8; reset y recarga sintética; contrato de
dashboard por SQL. Quedan pendientes `verify-api.mjs`, `verify-dashboard.mjs` y
las 2 pruebas Mobile de integración por falta de claves de API en el entorno.
Detalle en [INFORME_EJECUCION_STAGING_20261216.md](INFORME_EJECUCION_STAGING_20261216.md)
y [PAQUETE_STAGING.md](PAQUETE_STAGING.md) §5 y §9.

---

## 6. Procedimiento de limpieza de datos desechables

| Entorno | Acción | Notas |
|---|---|---|
| Local | `drop database <db>;` o crear una base nueva con `AMALFI_DB_NAME=...` | El script `validate` nunca sobrescribe una base existente |
| Staging (fase dashboard → fase backend) | `cd supabase/tests && node ../staging/apply-staging.mjs 00_reset_tx.sql --allow-reset` | Borra solo UUID fijos de `02_synthetic_tx.sql`; desactiva triggers append-only solo dentro de la transacción y los reactiva; exige `--allow-reset` |
| Staging (reinicio total) | Recrear proyecto/base desde backup + reaplicar paquete | Solo con autorización; nunca en Producción |
| Producción | **No ejecutar limpieza ni reset** | Fuera de alcance |

---

## 7. Procedimiento de ejecución

| Paso | Comando | Resultado esperado |
|---|---|---|
| 1 | `node supabase/scripts/local-validate.mjs validate` | 29/29 + 8/8, `summary.json` con `"ok": true` |
| 2 | `cd apps/desktop && flutter analyze --no-pub && flutter test --no-pub` | Sin issues; 90/90 |
| 3 | `cd apps/mobile && flutter pub get && flutter analyze --no-pub && flutter test --no-pub` | Sin issues; 7 aprobadas + 2 omitidas (sin env Staging) |
| 4 | `cd packages/core_money && dart test` (ídem `core_sync`, `data_local`, `data_migration`) | 12, 14, 23, 6 aprobadas |
| 5 | `cd packages/amalfi_brand_assets && flutter test --no-pub` | 2/2 |
| 6 | (Opcional) `node --test` contra base con `sql_editor_all_migrations.sql` | 29/29 + 8/8 (verificado en `15_*`) |

---

## 8. Criterios de aceptación

| Criterio | Estado | Evidencia |
|---|---|---|
| Bootstrap reproducible | Cumplido | `14_local_validate_scripted/summary.json` |
| Migraciones 0001–0011 desde cero | Cumplido | `14_local_validate_scripted.log` |
| Seed reproducible | Cumplido | idem |
| H1 resuelto | Cumplido | seed + pruebas 27, adicional 1 |
| H2 resuelto | Cumplido | test 4 + adicional 2 |
| H3 resuelto | Cumplido localmente y verificado en Staging (`postgres`); default ACL de `supabase_admin` no alterable, control preventivo `audit-privileges.mjs` | tests 3, 26 + adicional 3 + auditoría 11/11 |
| H4 resuelto | Cumplido | test 28 con SAVEPOINT |
| H5 documentado | Cumplido | `local-validate.mjs` + este documento |
| H6 investigado y documentado | Verificado en Staging (16 dic 2026): `service_role` con 280 grants de tabla y `rolbypassrls=true`; `anon` 0 grants; `authenticated` sin escritura directa | adicional 6 + `19_audit_privileges_staging.log` |
| H7 investigado y documentado | Verificado en Staging (16 dic 2026): `supabase_admin` superusuario con `rolbypassrls=true`; default ACL no alterable por `postgres`; riesgo residual documentado y auditado | adicional 6 + PAQUETE_STAGING §9 + `audit-privileges.mjs` |
| H8 corregido y probado | Cumplido | 0010 + adicionales 4 y 5 |
| Suite original 29/29 | Cumplido | `14_local_validate_scripted/official-suite.log` |
| Pruebas adicionales aprobadas | Cumplido (8/8) | `14_local_validate_scripted/additional-suite.log` |
| Aislamiento organizaciones/sucursales | Cumplido | tests 4, 27–29 + adicionales 1, 2, 4, 5 |
| Grants / RLS / idempotencia / atomicidad | Cumplido | tests 1–3, 6–8, 25–26 + adicionales 3, 7, 8 |
| Rollback revisado y probado (0010/0011) | Cumplido | `16_rollback_test.log` |
| Sin defectos críticos/altos abiertos | Cumplido | Registro §9 |
| Desktop analyze + tests | Cumplido | 90/90 |
| Mobile analyze + tests | Cumplido (2 omitidas por entorno) | 7 + 2 skip |
| Procedimiento y casos documentados | Cumplido | este documento + PAQUETE_STAGING |
| Paquete Staging aplicado en Staging (autorizado 16 dic 2026) | Cumplido | `INFORME_EJECUCION_STAGING_20261216.md` + `docs/evidence/staging-20261216/` |
| Auditoría preventiva de privilegios (`supabase_admin`) | Cumplido (11/11 Staging y local) | `audit-privileges.mjs` + `19_audit_privileges_*.log` |
| Validaciones por API/Auth/PostgREST | Pendiente de claves de API | `verify-api.mjs`, `verify-dashboard.mjs`, Mobile Staging |

---

## 9. Registro de errores y defectos

### 9.1 Hallazgos H1–H8

| ID | Estado | Resumen | Evidencia |
|---|---|---|---|
| H1 | Cerrado | Seed no asignaba `all_branches=true` a ADMIN_A/ADMIN_B; `branch_allowed` deny-by-default dejaba a los admin sin acceso | `supabase/seed/demo.sql`; tests 27, adicional 1 |
| H2 | Cerrado (expectativa corregida) | Wrapper devuelve `FORBIDDEN` (no `BRANCH_INVALID`) para no enumerar recursos ajenos; el test 4 esperaba `BRANCH_INVALID` | `backend.test.mjs` test 4; adicional 2 |
| H3 | Cerrado localmente | Default privileges por esquema no revocaban el `EXECUTE` global de PUBLIC en PG 16; se añadió `alter default privileges for role postgres revoke execute on functions from public` | 0011; tests 3, 26; adicional 3 |
| H4 | Cerrado | Test 28 probaba dos denegaciones en una transacción abortada; ahora cada denegación usa SAVEPOINT y se comprueba el código real (no `25P02`) | `backend.test.mjs` test 28 |
| H5 | Documentado | Clúster portable requiere rol local `postgres`; contraseña aleatoria en archivo con ACL restringida, nunca impresa; el script verifica el rol antes de operar | `supabase/scripts/local-validate.mjs` |
| H6 | Verificado en Staging (16 dic 2026) | `service_role` existe con `rolbypassrls=true` y 280 grants de tabla en Supabase (diferencia de bootstrap vs Supabase); `anon` sin grants; `authenticated` sin escritura directa | adicional 6; `07_additional_suite_staging_v2.log`; `19_audit_privileges_staging.log` |
| H7 | Verificado en Staging; riesgo residual documentado | `supabase_admin` es superusuario con `rolbypassrls=true`; su default ACL en `public` concede `anon=X, authenticated=X` en funciones y `arwdDxtm` en tablas/secuencias a objetos creados por esa ruta; `postgres` no puede alterarlo. Todos los objetos actuales son de `postgres`; control preventivo `supabase/staging/audit-privileges.mjs` (falla si aparece cualquier objeto con grants fuera de la whitelist) | adicional 6; `19_audit_privileges_staging.log`; `PAQUETE_STAGING.md` §9 |
| H8 | Cerrado | Recibos sin terminal eran recuperables por perfiles de otra sucursal; ahora `branch_id` efectivo en sync, `operation_branch`, `receipt_branch_allowed`, RLS y FORBIDDEN sin metadatos | 0010; adicionales 4 y 5 |

### 9.2 Defectos secundarios y verificaciones adicionales

| Tema | Resultado | Prueba / acción |
|---|---|---|
| Unidades/milésimas de inventario | Verificado; sin defecto | Seed en milésimas (5000/3000/10000); test 8, adicional 7 (10000→11000) |
| Terminales revocados | Defecto en `rpc_adjust_inventory` corregido | 0009 valida terminal activo de la org; adicional 7 |
| Organización suspendida | Verificado | Adicional 1 (`UNAUTHENTICATED`) |
| Asignaciones de sucursal | Verificado | Adicionales 1, 2, 4, 5; test 27 |
| Permisos por alcance | Verificado | Tests 5, 17; adicional 7 (cocina no vende) |
| Conflictos de sincronización | Verificado | Tests 7, 21; adicional 4 |
| Cursor de sincronización | Verificado (servidor acota por org/sucursal; cliente solo lo reenvía) | Test 24 |
| Unicidad `sale_number` | Defecto corregido | Índice `uq_sales_org_sale_number` en 0010; adicional 8 |
| Reservas de inventario | Verificado | Tests 18, 19, 20, 22, 23 |
| Terminales y credenciales | Verificado (token hash, revocación) | Tests 10, 12, 13; adicional 7 |
| Auditoría y actor | Endurecido en 0010 (`write_audit` exige perfil activo y valida sucursal/terminal/dispositivo) | Test 25; adicional 7 |
| Atomicidad venta/inventario | Verificado | Tests 6, 8; adicional 8 |
| Consistencia de recibos | Verificado | Tests 6, 7, 21; adicionales 4, 5 |
| Seguridad de pairing | Verificado | Tests 12, 13, 29 |
| Privilegios RPC públicas | Verificado | Tests 2, 3, 26; adicional 3 |
| RLS sin políticas | Verificado: 40 tablas, 0 sin RLS; `customer_device_sessions` sin política por diseño (denegación total) | `summary.json` + test 1 |
| Contexto de sucursal en tablets | Defecto corregido | `resolve_device` fija `app.device_branch_id`/`app.device_organization_id`; adicional 5 |
| `sql_editor_all_migrations.sql` desactualizado | Corregido y verificado | Regenerado; `15_sql_editor_combined_test.log` |
| Rollbacks 0010/0011 incompletos | Corregidos y verificados | `16_rollback_test.log` |
| Docs con conteos/reglas obsoletas | Actualizados | `AUTHORIZATION.md`, `DATABASE_SCHEMA.md`, `BACKEND_DEPLOYMENT.md`, `staging/README.md`, etc. |
| `package_config` de Flutter desactualizado | Resuelto con `flutter pub get` | Desktop offline; Mobile online (`08_mobile_pubget_online.log`) |

---

## 10. Evidencia de ejecución

Carpeta: `docs/evidence/transfer-20261216/`.

| Archivo | Contenido |
|---|---|
| `01_baseline_pipeline.log`, `01_baseline_suite.log` | Reproducción de la línea base: 6/29, 23 fallos (coincide con el informe) |
| `02_*`, `03_*`, `04_*` | Intentos sucesivos de pipeline limpio y suites hasta 29/29 + 8/8 |
| `05_desktop_flutter.log`, `06_mobile_flutter.log` | Primeros intentos Flutter (antes de resolver dependencias) |
| `07_desktop_analyze_after_pubget.log` | Desktop analyze limpio |
| `08_mobile_pubget_online.log` | Resolución online de Mobile |
| `09_desktop_test_after_pubget.log` | Desktop 88/88 |
| `10_mobile_analyze_after_pubget.log` | Mobile analyze limpio |
| `11_mobile_test_after_pubget.log` | Mobile 7 aprobadas + 2 omitidas |
| `12_packages_tests.log` | Paquetes Dart: 12 + 14 + 23 + 6 |
| `13_brand_assets_test.log` | Brand assets 2/2 |
| `14_local_validate_scripted.log` + carpeta `14_local_validate_scripted/` | Validación scripted final: `summary.json`, `official-suite.log`, `additional-suite.log` con hashes SHA-256 |
| `15_sql_editor_combined_test.log` | `sql_editor_all_migrations.sql` desde base limpia: 29/29 + 8/8 |
| `16_rollback_test.log` | Rollback 0011/0010 down + up y suites: 29/29 + 8/8 |
| `17_packages_analyze.log` | Analyze limpio de los 5 paquetes |

---

## 11. Matriz de compatibilidad Desktop / Mobile

| Aspecto | Desktop | Mobile |
|---|---|---|
| Framework | Flutter 3.47.7 / Dart 3.13.5 | Flutter 3.47.7 / Dart 3.13.5 |
| SO validado en esta misión | Windows (host de desarrollo) | Windows (host; tests unitarios/widget) |
| Analyze | Limpio | Limpio |
| Tests | 90/90 | 7/7 ejecutadas; 2 omitidas por falta de variables Staging |
| Dependencias | `win32 6.4.0`, `ffi 2.1.4`, resueltas offline | `supabase_flutter 2.18.4`, `shared_preferences 2.5.6`, resueltas online |
| Bóveda de credenciales Windows | `windows_credential_vault_test.dart` aprobada | N/A |
| Sesión segura / permisos | `secure_session_store_test.dart` (31 casos), `requireCurrentPermission` | Auth, perfil y permisos cubiertos por widget tests y `supabase_initialization_test` |
| Supabase real | No conectado por API en esta misión; capa SQL/RLS validada en Staging | Integración Staging omitida (requiere `STAGING_SUPABASE_URL`, `STAGING_SUPABASE_PUBLISHABLE_KEY` y `STAGING_USER_PASSWORD`) |
| Build de instalador / APK | No ejecutado en esta misión | No ejecutado en esta misión |
| Emulador / dispositivo físico | N/A | No ejecutado en esta misión |

Limitaciones: las pruebas de integración contra Supabase (Mobile) y cualquier
build empaquetado (MSIX/EXE/APK) quedan para la fase de pruebas autorizada.

---

## 12. Validaciones que requieren Supabase (estado 16 dic 2026)

1. **Roles reales**: `postgres`, `supabase_admin`, `service_role`,
   `authenticator`, `anon`, `authenticated`; comportamiento de
   `service_role` (BYPASSRLS y grants) y de `supabase_admin` sobre objetos
   nuevos (H6/H7). **Verificado por SQL en Staging** (H6/H7; `audit-privileges.mjs` 11/11).
2. **Default privileges bajo Supabase**: crear una función como `postgres` y
   como `supabase_admin` desde el SQL Editor y comprobar `pg_default_acl` y que
   `anon`/`authenticated` no tienen `EXECUTE` (H3). **Verificado en Staging:**
   función sonda de `postgres` sin `EXECUTE` para clientes; default ACL de
   `supabase_admin` inspeccionado (no alterable por `postgres`), control
   preventivo en `audit-privileges.mjs`.
3. **Auth real**: `auth.uid()` con JWT de GoTrue, usuarios creados por Admin
   API, refresh/logout, token inválido (`verify-api.mjs`). **Pendiente** de
   claves de API.
4. **PostgREST**: exposición de RPC y tablas con clave publishable (`anon`) y
   sesión (`authenticated`), códigos de error y permisos efectivos.
   **Pendiente** de claves de API.
5. **Suites contra Staging**: `backend.test.mjs` (29) y
   `backend.additional.test.mjs` (8) con `DATABASE_URL` del pooler `:6543` tras
   seed + `01_roles_readonly.sql`. **Ejecutado 16 dic 2026:** 29/29 + 8/8.
6. **TLS/hostname del pooler** y CA oficial (`SUPABASE_DB_CA_PATH`).
   **Verificado 16 dic 2026** con `audit-privileges.mjs` (TLS estricto contra
   `certs/supabase-pooler-ca.pem`).
7. **Aislamiento con JWT reales** entre organizaciones/sucursales y recibos H8
   (staff y tablet). **Parcial:** cubierto por SQL/RLS en suites contra
   Staging; falta por JWT/PostgREST.
8. **Dashboard**: `verify-dashboard.mjs` sobre `02_synthetic_tx.sql`.
   **Parcial:** contrato de datos verificado por SQL; script pendiente de
   claves de API.
9. **Mobile Staging**: las 2 pruebas de `staging_backend_integration_test.dart`
   con variables `STAGING_SUPABASE_URL`, `STAGING_SUPABASE_PUBLISHABLE_KEY` y
   `STAGING_USER_PASSWORD`. **Pendiente** de esas variables.
10. **Regresión de extensiones/esquemas**: `pgcrypto` en `extensions`,
    `auth.*`, triggers append-only y RLS con roles de Supabase. **Verificado
    por SQL en Staging** (40 tablas, 0 sin RLS; suites 29/29 + 8/8).
