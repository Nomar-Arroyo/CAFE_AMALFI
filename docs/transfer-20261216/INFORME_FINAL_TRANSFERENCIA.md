# Informe final de transferencia — Café Amalfi POS

Este informe es histórico. Su dictamen «APTO PARA INICIAR PRUEBAS» no habilita
el piloto del local. El cierre vigente y los bloqueos críticos están en
[../PILOTO_CIERRE_TECNICO.md](../PILOTO_CIERRE_TECNICO.md).

Fecha: 16 de diciembre de 2026
Rama: `main` · HEAD: `1e06f3a` (sin commits ni push en esta misión)
Paquete de pruebas: [PAQUETE_PRUEBAS.md](PAQUETE_PRUEBAS.md)
Paquete de Staging: [PAQUETE_STAGING.md](PAQUETE_STAGING.md)
Evidencia: `docs/evidence/transfer-20261216/`

---

## 16.1 Resumen ejecutivo

- **Estado general:** bloqueos locales cerrados. El backend se validó desde una
  base PostgreSQL 16.16 vacía (bootstrap + migraciones 0001–0011 + seed): suite
  oficial **29/29** y suite adicional **8/8**, con 40 tablas y 0 sin RLS.
  Desktop (analyze limpio, **88/88** tests), Mobile (analyze limpio, **7/7**
  ejecutadas + 2 omitidas por requerir Staging) y los 5 paquetes (analyze limpio,
  **57/57** tests) están en verde.
- **Objetivo alcanzado:** sí en el alcance local. El proyecto queda con la
  validación local cerrada y el paquete de pruebas + paquete de migración a
  Staging preparados, sin tocar Supabase.
- **Bloqueos restantes:** ninguno local. Las validaciones que dependen de
  Supabase (H6/H7, paridad de default privileges bajo `supabase_admin`, Auth
  real, PostgREST, suites contra Staging, Mobile Staging, builds empaquetados)
  requieren autorización expresa y están listadas, no presentadas como hechas.
- **Dictamen:** **APTO PARA INICIAR PRUEBAS** (ver §16.10), con la precisión de
  que «preparado para Staging» no equivale a «validado en Staging».

---

## 16.2 Estado de implementación por módulo

| Módulo | Estado | Detalle |
|---|---|---|
| Esquema PostgreSQL (0001–0011) | Implementado y validado localmente | Aplicado desde cero; 40 tablas, RLS en todas |
| Autorización / RLS / grants | Implementado y validado localmente | Whitelist 13/7 + 5 helpers; FORBIDDEN no enumerante; H1–H4, H8 cerrados |
| RPC de negocio | Implementado y validado localmente | Ventas, inventario, caja, salón, producción, tablets, sync; `rpc_adjust_inventory` endurecido |
| Sincronización / idempotencia | Implementado y validado localmente | Recibos con `branch_id`; conflictos y replay acotados por sucursal |
| Seed de desarrollo | Implementado y validado | `all_branches` explícito; reproducible desde base vacía |
| Script de validación portable | Implementado y validado | `supabase/scripts/local-validate.mjs` (init/start/stop/status/validate) |
| Suite oficial de backend | Validada | 29/29 en base limpia |
| Suite adicional de backend | Validada | 8/8 (H1, H2, H3, H8×2, H6/H7, autorización, integridad) |
| `sql_editor_all_migrations.sql` | Regenerado y validado | 29/29 + 8/8 desde base limpia |
| Rollbacks 0007–0011 | Revisados y probados localmente (0010/0011) | Down/up sin errores; suites en verde tras reaplicar |
| Desktop | Implementado; analyze + tests en verde | 88/88; sin build de instalador en esta misión |
| Mobile | Parcial: analyze + tests unitarios/widget en verde | 7/7 + 2 omitidas (integración Staging); sin build APK ni dispositivo |
| Paquetes compartidos | Validados | core_money 12, core_sync 14, data_local 23, data_migration 6, brand_assets 2 |
| Staging / Producción | **No verificado** | Preparado, no aplicado; requiere autorización |
| Edge Functions / Realtime | Pendiente (fuera de alcance) | Sin cambios |

---

## 16.3 H1–H8

| ID | Causa raíz | Archivos afectados | Solución | Pruebas | Evidencia | Riesgo residual |
|---|---|---|---|---|---|---|
| **H1** | El seed insertaba perfiles sin `all_branches`; con el default `false` de 0007 y `branch_allowed` deny-by-default, ADMIN_A/ADMIN_B no tenían alcance global | `supabase/seed/demo.sql` | `all_branches=true` explícito solo para ADMIN_A y ADMIN_B; `DEFAULT false` intacto; cajero/cocina/mesonero conservan `false` + A1 | Test 27; adicional 1 (asignaciones, perfil deshabilitado, org suspendida) | `14_local_validate_scripted/` | Ninguno; `branch_allowed()` no se debilitó |
| **H2** | El wrapper devolvía `FORBIDDEN` y el test 4 esperaba `BRANCH_INVALID`; `FORBIDDEN` es el contrato correcto para no enumerar recursos ajenos | `supabase/tests/backend.test.mjs` (test 4) | Expectativa corregida a `FORBIDDEN`; implementación mantenida; pruebas positivas/negativas añadidas | Test 4; adicional 2 (hint `FORBIDDEN`, sin `BRANCH_INVALID`, positivo en A2) | idem | Ninguno |
| **H3** | En PG 16 el `EXECUTE` por defecto de `PUBLIC` sobre funciones es global (`pg_default_acl` sin esquema); revocar solo `IN SCHEMA` no lo eliminaba | `supabase/migrations/20261213090400_0011_privileges.sql` | `alter default privileges for role postgres revoke execute on functions from public` (global) + whitelist explícita | Tests 3, 26; adicional 3 (función sonda + `aclexplode`) | idem | Paridad exacta con `supabase_admin` en Supabase pendiente (remoto) |
| **H4** | Dos denegaciones en una transacción abortada; la segunda daba `25P02` en vez de la denegación real | `supabase/tests/backend.test.mjs` (test 28) | Helper `expectRejectIsolated` con `SAVEPOINT`/`ROLLBACK TO SAVEPOINT` por denegación | Test 28 | idem | Ninguno |
| **H5** | El clúster portable requiere el rol local `postgres` | `supabase/scripts/local-validate.mjs` | Script exige PG 16.16 y rol `postgres`, contraseña aleatoria en `credentials/pgpass.txt` con ACL restringida, nunca impresa; verifica el rol antes de operar | `validate` end-to-end | `14_local_validate_scripted.log` | Entorno local; no afecta Staging |
| **H6** | El bootstrap local no daba grants de tabla a `service_role` (diferencia de entorno, no defecto de diseño) | Sin cambios de privilegios | Investigado: `service_role` existe con `rolbypassrls=true` y 0 grants de tabla locales; no se concedieron privilegios innecesarios; matriz local y pendiente remoto documentados | Adicional 6 | `additional-suite.log` | Validación de grants reales de `service_role` en Supabase pendiente (R14) |
| **H7** | `supabase_admin` no existe en PostgreSQL estándar | Sin cambios | No se simuló; se documentan privilegios no reproducibles y pruebas remotas (función creada por `supabase_admin`, `pg_default_acl`) | Adicional 6 | idem | Default privileges de `supabase_admin` en Supabase pendientes (R13) |
| **H8** | `lookup_receipt` confiaba en `terminal_id` y no acotaba por sucursal; un recibo sin terminal era recuperable por otra sucursal de la misma org | `0010_internal_helpers.sql`, `0009_rpc_branch_checks.sql` | `branch_id` en `sync_operations`/`sync_receipts`; `app.operation_branch`; `app.receipt_branch_allowed`; RLS de sync con `branch_allowed`; `resolve_device` fija sucursal del dispositivo; `FORBIDDEN` sin metadatos | Adicionales 4 (staff/conflictos/RLS) y 5 (tablet) | idem | Ninguno local; validación con JWT real en Staging (R10/R11) |

---

## 16.4 Pruebas

| Suite | Comando | Base | Pruebas | Aprobadas | Fallidas | Omitidas | Exit | Log |
|---|---|---|---|---|---|---|---|---|
| Línea base (antes de corregir) | `node --test backend.test.mjs` | `amalfi_baseline_20261216` | 29 | 6 | 23 | 0 | ≠0 | `01_baseline_suite.log` |
| Oficial final (scripted) | `node supabase/scripts/local-validate.mjs validate` | `amalfi_val_final_20261216` (nueva) | 29 | 29 | 0 | 0 | 0 | `14_local_validate_scripted/official-suite.log` |
| Adicional final (scripted) | idem | idem | 8 | 8 | 0 | 0 | 0 | `14_local_validate_scripted/additional-suite.log` |
| SQL Editor combinado | `node --test` ×2 | `amalfi_sql_editor_test` | 29 + 8 | 29 + 8 | 0 | 0 | 0 | `15_sql_editor_combined_test.log` |
| Rollback + reaplicación | `node --test` ×2 | `amalfi_rollback_test` | 29 + 8 | 29 + 8 | 0 | 0 | 0 | `16_rollback_test.log` |
| Desktop | `flutter analyze --no-pub` / `flutter test --no-pub` | Windows host | 88 | 88 | 0 | 0 | 0 | `07_*`, `09_*` |
| Mobile | `flutter analyze --no-pub` / `flutter test --no-pub` | Windows host | 9 | 7 | 0 | 2 | 0 | `10_*`, `11_*` |
| Paquetes | `dart test` / `flutter test` | Windows host | 57 | 57 | 0 | 0 | 0 | `12_*`, `13_*` |

Base final: PostgreSQL 16.16, `127.0.0.1:55432`, base nueva
`amalfi_val_final_20261216`, 40 tablas `public`, 0 sin RLS, 2 organizaciones,
5 perfiles, hashes SHA-256 en `14_local_validate_scripted/summary.json`
(`"ok": true`). Intentos intermedios conservados: `02_*` (oficial 29/29),
`03_additional_attempt1.log` (5/8), `04_additional_attempt2.log` (8/8).

---

## 16.5 Integridad y seguridad

- **RLS:** 40 tablas con RLS; políticas solo `SELECT` para `authenticated`;
  `sync_operations`/`sync_receipts` añaden `branch_id is not null` y
  `branch_allowed`; `customer_device_sessions` sin política (denegación total).
- **Roles:** 6 roles de sistema + 2 personalizados de Staging; sin roles
  ficticios; `supabase_admin` no se simula.
- **Grants:** whitelist estricta post-0011 — `authenticated`: 13 RPC de personal
  + 5 helpers de RLS; `anon`: 7 RPC de tablet; `PUBLIC`: ninguna función;
  tablas solo `SELECT` para `authenticated`; secuencias sin privilegios.
- **Default privileges:** revocación global de `EXECUTE` a `PUBLIC` para
  funciones nuevas de `postgres` + revokes por esquema; verificado con función
  sonda y `aclexplode` (grantee 0 ausente).
- **Funciones / RPC:** `SECURITY DEFINER` con `search_path` fijo; wrappers 0009
  validan sucursal/terminal; `rpc_adjust_inventory` rechaza terminal
  inexistente/ajeno/revocado y desajuste terminal-almacén.
- **Organizaciones:** aislamiento verificado en ambos sentidos; org `suspended`
  → `UNAUTHENTICATED`.
- **Sucursales:** deny-by-default; `FORBIDDEN` sin enumeración; recibos y
  conflictos acotados por sucursal (staff y tablet).
- **Idempotencia:** recibos reutilizables; replay devuelve `duplicate`; clave en
  `CONFLICT` se replica sin reaplicar; clave de otra sucursal no se reutiliza.
- **Transacciones / atomicidad:** venta + pagos + inventario + recibo en una
  transacción; stock insuficiente revierte todo; venta duplicada no deja venta,
  pago ni movimiento extra.
- **Auditoría:** append-only (trigger); `write_audit` exige perfil activo y
  valida sucursal/terminal/dispositivo; conflictos registrados con sucursal.
- **Unicidad:** `uq_sales_org_sale_number(organization_id, sale_number)`.

---

## 16.6 Desktop y Mobile

**Desktop**

- `flutter analyze --no-pub`: sin issues (exit 0).
- `flutter test --no-pub`: **88/88** (exit 0), incluidos
  `secure_session_store_test.dart` (31), `windows_credential_vault_test.dart`,
  `desktop_sync_service_test.dart`, `sync_transport_test.dart` y
  `supabase_config_test.dart`.
- Dependencias: `flutter pub get --offline` resolvió `win32 6.4.0` y `ffi 2.1.4`
  desde caché local.
- Sesión, permisos locales, dinero exacto, persistencia, outbox, reintentos y
  no duplicación: cubiertos por los tests existentes.
- Limitaciones: no se ejecutó build de instalador Windows ni conexión a
  Supabase real en esta misión.

**Mobile**

- `flutter pub get` (online) resolvió `supabase_flutter 2.18.4` (la caché local
  solo tenía 2.18.3; la restricción `^2.18.4` del `pubspec.yaml` se mantuvo).
- `flutter analyze --no-pub`: sin issues (exit 0).
- `flutter test --no-pub`: **7 aprobadas**, **2 omitidas** (exit 0). Las
  omitidas son `staging_backend_integration_test.dart` (login/perfil/permisos y
  usuario restringido), que se activan con variables de Staging.
- Auth, perfil, sesión, permisos y restricción gerencial: cubiertos por
  `mobile_config_test.dart`, `supabase_initialization_test.dart` y
  `widget_test.dart`.
- Limitaciones: no se ejecutó build APK/iOS ni emulador/dispositivo; integración
  Staging pendiente de entorno autorizado.

---

## 16.7 Git

- Rama: `main`; HEAD: `1e06f3a`.
- **No se hizo commit, push, cambio de rama ni operación remota.**
- `git diff --check`: sin errores.
- Archivos modificados (17): `docs/AUTHORIZATION.md`, `docs/BACKEND_ARCHITECTURE.md`,
  `docs/BACKEND_DEPLOYMENT.md`, `docs/DATABASE_SCHEMA.md`, `docs/PLAN_TRABAJO.md`,
  `docs/SYNC_PROTOCOL.md`, `supabase/README.md`,
  `supabase/migrations/20261213090200_0009_rpc_branch_checks.sql`,
  `supabase/migrations/20261213090300_0010_internal_helpers.sql`,
  `supabase/migrations/20261213090400_0011_privileges.sql`,
  `supabase/rollback/20261213090300_0010_internal_helpers.down.sql`,
  `supabase/rollback/20261213090400_0011_privileges.down.sql`,
  `supabase/seed/demo.sql`, `supabase/sql_editor_all_migrations.sql`,
  `supabase/staging/01_roles_readonly.sql`, `supabase/staging/README.md`,
  `supabase/tests/backend.test.mjs`.
- Archivos nuevos (sin seguimiento): `supabase/scripts/local-validate.mjs`,
  `supabase/tests/backend.additional.test.mjs`,
  `docs/evidence/transfer-20261216/` (23 archivos + 3 en
  `14_local_validate_scripted/`), `docs/transfer-20261216/` (3 documentos).
- Actualización posterior (16 dic 2026, ejecución autorizada en Staging):
  `supabase/tests/backend.additional.test.mjs` (test H6/H7 consciente de
  plataforma), `supabase/staging/00_reset_tx.sql` y `supabase/staging/README.md`
  (comentarios), nuevo `docs/transfer-20261216/INFORME_EJECUCION_STAGING_20261216.md`
  y `docs/evidence/staging-20261216/` (10 archivos). Sigue sin haber commits ni
  push.
- Estado previo: árbol limpio en `1e06f3a`; no había cambios pendientes ajenos.
- Secretos: revisión sin hallazgos de contraseñas, JWT, `service_role` ni
  cadenas de conexión en documentos, scripts o evidencias nuevas.

### Trazabilidad de cambios (SHA-256 original → actual)

| Archivo | Original (HEAD) | Actual |
|---|---|---|
| `supabase/seed/demo.sql` | `b807297b…` | `cc26d62b…` |
| `supabase/migrations/…0009_rpc_branch_checks.sql` | `6c3a51ce…` | `1697c054…` |
| `supabase/migrations/…0010_internal_helpers.sql` | `eb1c1d2b…` | `cab542f4…` |
| `supabase/migrations/…0011_privileges.sql` | `dd6b0190…` | `c2fcc089…` |
| `supabase/tests/backend.test.mjs` | `afecf24c…` | `839fe1be…` |
| `supabase/sql_editor_all_migrations.sql` | `8afd4916…` | `a071ae46…` |
| `supabase/rollback/…0010_internal_helpers.down.sql` | `31d951d0…` | `f89e4325…` |
| `supabase/rollback/…0011_privileges.down.sql` | `6a4622f2…` | `957f3b4e…` |
| `supabase/staging/01_roles_readonly.sql` | `547ba611…` | `567fd7bc…` |
| `supabase/staging/README.md` | `ee03c8e7…` | `f6b93a7b…` |
| `supabase/README.md` | `1fe8555d…` | `ea834ba7…` |
| `docs/AUTHORIZATION.md` | `887c002f…` | `9efd73e4…` |
| `docs/BACKEND_ARCHITECTURE.md` | `65b9f581…` | `b2e5cbf5…` |
| `docs/BACKEND_DEPLOYMENT.md` | `c2b788f9…` | `31c39f67…` |
| `docs/DATABASE_SCHEMA.md` | `719b8d24…` | `519c66a6…` |
| `docs/PLAN_TRABAJO.md` | `b808303f…` | `7c504056…` |
| `docs/SYNC_PROTOCOL.md` | `88286b7d…` | `17792d2b…` |

Nuevos (hash actual): `supabase/scripts/local-validate.mjs`
`b4299072d334193068ff747ffe2c8ceafdad85929f265395f16c5f2f0f257451`;
`supabase/tests/backend.additional.test.mjs`
`7ba522e2fe5f69c7102d09467a2c6aef0036a4e3e8330b05870db645821e0128`.
Hashes completos de migraciones y rollbacks en
[PAQUETE_STAGING.md](PAQUETE_STAGING.md) §1 y §6.

---

## 16.8 Supabase

> **Actualización 16 dic 2026 (autorización expresa del propietario):** tras la
> entrega inicial se autorizó ejecutar el plan en Staging. Se aplicaron
> 0007–0011 (11 migraciones registradas), se ejecutaron las suites contra
> Staging (**29/29 oficiales + 8/8 adicionales** tras hacer consciente de
> plataforma el test H6/H7), se recargaron los datos sintéticos y se verificó el
> contrato del dashboard por SQL. Detalle completo en
> [INFORME_EJECUCION_STAGING_20261216.md](INFORME_EJECUCION_STAGING_20261216.md)
> y evidencias en `docs/evidence/staging-20261216/`. Queda pendiente
> `verify-api.mjs` / `verify-dashboard.mjs` y las 2 pruebas Mobile de
> integración porque requieren `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`
> y `STAGING_USER_PASSWORD` (no disponibles en esta máquina). Producción sigue
> sin tocarse.

- **Staging (`qkvwvaykkblpgzabvtkx`):** no modificado en la entrega inicial; sí
  actualizado después con autorización expresa (ver actualización arriba).
- **Producción (`sqgjtcfjkoolpcoyyqph`): NO modificado.** Tampoco se tocó el
  tercer proyecto (`bnyaniyfbwiyyycxnhuj`).
- **Diferencias locales que requieren validación remota:** roles y grants de
  `service_role` (verificado en Staging: 40 tablas con privilegios completos,
  `rolbypassrls=true`); existencia y default privileges de `supabase_admin`
  (confirmado en Staging: existe, superusuario, y sus default privileges en
  `public` conceden `anon`/`authenticated` privilegios amplios no alterables por
  `postgres`); `pgcrypto`/esquema `extensions` (verificado en Staging);
  `auth.uid()` con JWT real y exposición PostgREST (pendientes de claves de
  API); TLS/hostname del pooler (verificado con TLS estricto en las suites);
  default privileges de `postgres` al crear funciones desde SQL Editor
  (verificado con función sonda en Staging).
- **Paquete preparado:** [PAQUETE_STAGING.md](PAQUETE_STAGING.md) con
  migraciones definitivas y hashes SHA-256, orden y dependencias, backup
  requerido, verificaciones posteriores, rollback revisado y probado localmente,
  matriz de grants, casos remotos R1–R18, usuarios sintéticos y resultados
  esperados. Estado de aplicación y pendientes en el informe de ejecución.

---

## 16.9 Pendientes reales

**Bloqueantes para iniciar pruebas locales:** ninguno.

**Necesarios durante las pruebas (remotos, requieren autorización):**

- Aplicar 0001–0011 en Staging con backup y ejecutar R1–R18
  ([PAQUETE_STAGING.md](PAQUETE_STAGING.md) §9).
- Confirmar H6 (`service_role`) y H7 (`supabase_admin`) en Supabase; si
  `supabase_admin` deja `EXECUTE` a `PUBLIC` en funciones nuevas, crear
  migración correctiva nueva.
- Ejecutar `verify-api.mjs` y `verify-dashboard.mjs` con datos sintéticos.
- Activar y ejecutar las 2 pruebas Mobile de integración Staging.
- Validar TLS del pooler con CA oficial.

**Necesarios para operación comercial:**

- Builds empaquetados (instalador Windows / APK o iOS) y prueba en dispositivo
  real.
- Revisar/actualizar el job de CI de backend tras 0007–0011 (no re-ejecutado en
  GitHub Actions en esta misión).
- Publicar RPC para el resto de operaciones de la outbox del Desktop y aplicar
  descarga de catálogo en Desktop (pendientes funcionales ya documentados).

**Pendientes específicos de Supabase:** paridad de default privileges con
`supabase_admin`; grants de `service_role`; exposición PostgREST; Auth/GoTrue
real; Realtime/Edge Functions (fuera de alcance).

**Mejoras futuras fuera de alcance:** zona horaria configurable y cierre de caja
en el dashboard; Realtime/notificaciones; ampliación de cobertura E2E.

---

## 16.10 Dictamen

**APTO PARA INICIAR PRUEBAS.**

Se cumplen todos los criterios locales: bootstrap y seed reproducibles,
migraciones 0001–0011 desde cero, H1–H5 y H8 cerrados, H6/H7 investigados y
documentados, suite oficial 29/29, suite adicional 8/8, aislamiento entre
organizaciones y sucursales, grants/RLS/idempotencia/atomicidad verificados,
rollback 0010/0011 probado, Desktop 88/88 y Mobile 7/7 (+2 omitidas por
entorno), sin defectos críticos o altos abiertos. El paquete de pruebas y el
paquete de migración a Staging están completos.

Las validaciones que dependen de Supabase quedan identificadas y **no se
presentan como realizadas**; requieren autorización expresa del propietario. No
se confunde «preparado para Staging» con «validado en Staging», ni «compila»
con «funciona», ni «verde en PostgreSQL local» con «validado en Supabase».

---

## Respuestas directas a las 10 preguntas de la entrega

1. **¿Se corrigieron todos los bloqueos locales?** Sí. H1, H2, H3, H4 y H8
   cerrados; H5 documentado y automatizado en `local-validate.mjs`; H6 y H7
   investigados y documentados con matriz local y pruebas remotas definidas.
2. **¿Se ejecutaron las once migraciones desde una base limpia?** Sí:
   `bootstrap.sql` + 0001–0011 + `seed/demo.sql` sobre
   `amalfi_val_final_20261216` (PostgreSQL 16.16), con hashes y evidencia en
   `docs/evidence/transfer-20261216/14_local_validate_scripted/`.
3. **¿La suite original pasó 29/29?** Sí (exit 0, 0 fallos, 0 omitidas). La
   línea base reproducía 6/29; la evolución está en `01_*` a `04_*`.
4. **¿Se verificó que los permisos no permiten cruzar organizaciones o
   sucursales?** Sí: tests 4, 27–29 y adicionales 1, 2, 4, 5, 7; aislamiento
   entre org A/B, sucursales A1/A2/B1, recibos staff y tablet, y `FORBIDDEN` sin
   enumeración.
5. **¿Se verificaron RPC y privilegios?** Sí: whitelist 13 RPC de personal +
   7 de tablet + 5 helpers de RLS; `PUBLIC` sin `EXECUTE`; default privileges
   globales y por esquema; función sonda; helpers internos inaccesibles;
   `rpc_adjust_inventory` valida terminal/almacén.
6. **¿Se preservó la integridad de ventas, inventario y recibos?** Sí: venta
   atómica e idempotente, rollback por stock insuficiente, precio manipulado
   auditado, reservas, unicidad de `sale_number`, recibos y conflictos acotados
   por sucursal, auditoría append-only.
7. **¿Desktop y Mobile conservan sus validaciones?** Sí: Desktop analyze limpio
   y 88/88 tests; Mobile analyze limpio y 7/7 ejecutadas (+2 omitidas que
   requieren Staging); paquetes 57/57.
8. **¿Qué está realmente listo para probar?** Todo el backend en PostgreSQL
   local reproducible, Desktop y Mobile a nivel de analyze/tests unitarios y
   widget, el paquete de pruebas (12 entregables) y el paquete de migración a
   Staging (11 entregables), más el `sql_editor_all_migrations.sql` y los
   rollbacks revisados.
9. **¿Qué depende exclusivamente de autorización para trabajar en Supabase
   Staging?** Aplicar las migraciones y el seed, ejecutar R1–R18 (H6/H7,
   `service_role`, `supabase_admin`, Auth/PostgREST, suites remotas,
   `verify-api`/`verify-dashboard`), las 2 pruebas Mobile de integración, TLS
   del pooler y cualquier rollback remoto.
10. **¿Queda algún defecto crítico o alto que bloquee el avance?** No. No hay
    defectos críticos ni altos abiertos. Las limitaciones restantes son
    validaciones remotas pendientes de autorización y build/dispositivo, ya
    identificadas y no bloqueantes para iniciar las pruebas autorizadas.

---

## Reproducción rápida

```bash
# Backend local desde base nueva (PostgreSQL 16.16 portable)
node supabase/scripts/local-validate.mjs validate

# Desktop
cd apps/desktop && flutter analyze --no-pub && flutter test --no-pub

# Mobile
cd apps/mobile && flutter pub get && flutter analyze --no-pub && flutter test --no-pub

# Paquetes
cd packages/core_money && dart test   # idem core_sync, data_local, data_migration
cd packages/amalfi_brand_assets && flutter test --no-pub
```
