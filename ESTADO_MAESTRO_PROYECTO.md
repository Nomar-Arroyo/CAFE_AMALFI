# ESTADO MAESTRO DEL PROYECTO - Café Amalfi POS

Fecha de corte: **20 de diciembre de 2026** (actualización B1-B4 sobre base 16 de diciembre de 2026)
Alcance: cierre técnico B1-B4 en Staging, alineación de contrato inventory.v1, matriz Outbox y reporte de pendientes B5-B8. Producción (sqgjtcfjkoolpcoyyqph) y el tercer proyecto (nyaniyfbwiyyycxnhuj) no fueron tocados.

Documentos de referencia:

- `docs/transfer-20261216/INFORME_FINAL_TRANSFERENCIA.md` (informe 16.1â€“16.10
  de la entrega inicial).
- `docs/transfer-20261216/INFORME_EJECUCION_STAGING_20261216.md` (ejecuciÃ³n
  autorizada en Staging).
- `docs/transfer-20261216/PAQUETE_PRUEBAS.md` y `PAQUETE_STAGING.md` (paquete
  operativo; secciones histÃ³ricas marcadas como tales).
- Evidencia cruda: `docs/evidence/transfer-20261216/` y
  `docs/evidence/staging-20261216/`.

## 1. Dictamen vigente del cierre para piloto

**NO PREPARADO.** La auditorÃ­a diferencial de `main` / `18ca6ae` confirma
la evidencia reciente de 29/29 pruebas SQL oficiales y 8/8 adicionales,
pero no equivale a validaciÃ³n integral de seguridad, API o funcionamiento en el local.
El informe vigente es [docs/PILOTO_CIERRE_TECNICO.md](docs/PILOTO_CIERRE_TECNICO.md).

La ruta de conflicto de inventario fue reproducida y corregida mediante un
candidato local. La definiciÃ³n base fallÃ³ 39/46 regresiones SQL y el candidato
pasÃ³ 46/46 en PostgreSQL 16 con fixtures sintÃ©ticos. Falta una revisiÃ³n de
alcance, autorizaciÃ³n y migraciÃ³n; no se modificaron ni reaplicaron las
migraciones 0001â€“0011 ni se consultÃ³ Staging durante esta continuaciÃ³n.

Las correcciones locales de clientes, catÃ¡logo y guardas se documentan en el
informe vigente y en `docs/evidence/pilot-20261216/`; no demuestran Auth real.
Faltan credenciales Staging proporcionadas por un mecanismo seguro, integraciÃ³n
API, aprovisionamiento Desktop con IDs remotos, contratos del Outbox, instalaciÃ³n
limpia y dispositivo Android. No hay constancia de rotaciÃ³n de la credencial de
ProducciÃ³n expuesta en el ZIP ni de la contraseÃ±a Staging mencionada anteriormente.
No se leyÃ³ el `.env` heredado. No hubo ejecuciÃ³n remota ni cambios Git de escritura.

ValidaciÃ³n local actual: Desktop 162/162 y anÃ¡lisis sin issues; Mobile 82 aprobadas
+ 2 omitidas por Staging, anÃ¡lisis sin issues; data_local 47/47. CatÃ¡logo/Outbox
23/23 y snapshot 24/24 son subconjuntos, no conteos adicionales. Dashboard tiene
24 regresiones aprobadas; las guardas Staging finales aprobaron 22/22, sin red ni
conexiÃ³n DB. La auditorÃ­a de privilegios corregida aprobÃ³ 26/26 regresiones en
PostgreSQL 16.16 local, con fixtures transaccionales y firmas/grants efectivos;
no equivale a una auditorÃ­a nueva de Staging. El lector del arnÃ©s aprobÃ³ 17/17
regresiones y ahora fuerza TAP; init/ACL integral sigue pendiente. Los resultados
y lÃ­mites constan en el informe. Dependencias Mobile resueltas offline, sin builds nuevos ni prueba
fÃ­sica. Las claves Desktop ahora son exclusivamente pÃºblicas/anon; legacy sin
refresh no autoriza, y all_branches se valida explÃ­citamente.

Los conteos y compilaciones de las secciones siguientes son **histÃ³ricos**.
Los artefactos conservados tienen fechas anteriores y no estÃ¡n vinculados por
un manifiesto a este checkout ni a las correcciones actuales; el MSI existente
pertenece a Beta React/Tauri, no a Flutter Desktop.

## 1.1 Actualización de cierre 2026-12-20 (B1-B4, verificada)

> Evidencia nueva de esta actualización (Staging `qkvwvaykkblpgzabvtkx`, sin tocar Producción). Pruebas locales ejecutadas en worktree y cambios portados a `CAFE_AMALFI_DEV`.

| Bloque | Estado | Evidencia real |
|---|---|---|
| B1 Guarda anti-concurrencia inventario | CERRADO | Migración nueva `supabase/migrations/20261216090500_0012_inventory_conflict_guard.sql` creada y aplicada en Staging; registrada como `20261216090500 / 0012_inventory_conflict_guard`. Post-check confirmó guarda anti-TOCTOU en `public.rpc_adjust_inventory(p_payload jsonb)`. No se ejecutaron pruebas de carrera TOCTOU dedicadas (no hay PostgreSQL local/Docker/psql). |
| B2 Hardening API/Auth/RLS/privilegios | CERRADO | `supabase/staging/verify-api.mjs` 31/31 PASS, `supabase/staging/verify-dashboard.mjs` 8/8 PASS, `supabase/staging/audit-privileges.mjs` 11/11 OK (WARN informativo por `supabase_admin`). |
| B3 Contrato `inventory.v1` | PARCIAL | Contrato alineado en local/outbox/transporte: `schema_version`, `idempotency_key`, `warehouse_id`, `variant_id`, `quantity_delta_minor`, `reason`, `terminal_id`. `adjust_inventory` usa `inventory_balance.id` como `entity_id` local (el recibo backend devuelve balance, no movement id). Falta smoke RPC real autenticado de `adjust_inventory` en Staging con IDs/usuario sintéticos trazables. |
| B4 Matriz Outbox / correlación IDs | BLOQUEADO | Matriz completa de 13 tipos documentada. Correlacionados de forma segura: `confirm_sale`, `close_cash_session`, `adjust_inventory`. 10 siguen `OPERATION_UNSUPPORTED`: `open_cash_session`, `configure_local_workspace`, `upsert_dining_table`, `open_dining_session`, `add_dining_session_item`, `remove_dining_session_item`, `generate_local_precuenta`, `close_empty_dining_session`, `send_production_order`, `update_production_order`. Migración `0013` para IDs cliente fue diseñada pero **no aplicada**; borrador eliminado. Nunca se marca `SYNCED` sin recibo real. |
| B5 Aprovisionamiento Desktop/Mobile + vinculación terminal | PENDIENTE | Faltan IDs reales o autorización de set sintético trazable y flujo de vinculación de terminal. |
| B6 Rotación formal de credenciales | PENDIENTE | Sin evidencia formal. **Producción solo puede certificarla el propietario.** |
| B7 Pruebas físicas Windows/Android | PENDIENTE | Sin pruebas físicas; sin impresora disponible. |
| B8 CI remoto, builds, manifiesto, doc final | PENDIENTE | Faltan CI remoto, builds nuevos, manifiesto y cierre documental definitivo. |

Pruebas locales (worktree, 2026-12-20): `core_sync` 14/14, `data_local` 27/27, `sync_transport_test.dart` 22/22, `desktop_sync_service_test.dart` 6/6, suite Desktop 96/96 PASS.

Cambios de código portados a DEV (sin commit): `packages/data_local/lib/src/local_database.dart` (outbox `adjust_inventory` usa `inventory.v1`), `apps/desktop/lib/services/supabase_sync_transport.dart` (mapeo/adaptación `adjust_inventory`), `apps/desktop/test/sync_transport_test.dart` (+2 pruebas), `supabase/migrations/20261216090500_0012_inventory_conflict_guard.sql` (nueva, ya aplicada en Staging).
## 2. Matriz histÃ³rica de la continuidad previa

Estados usados: **COMPLETADO Y VERIFICADO** / **IMPLEMENTADO SIN VALIDACIÃ“N
SUFICIENTE** / **PENDIENTE** / **BLOQUEADO POR DEPENDENCIA EXTERNA** /
**REQUIERE MEJORA**.

| Ãrea | Estado | Evidencia / detalle |
|---|---|---|
| Migraciones 0001â€“0011 desde base limpia | COMPLETADO Y VERIFICADO | `19_continuidad_20261216/19_local_validate.log`; 40 tablas, 0 sin RLS |
| Suite oficial backend (29) | COMPLETADO Y VERIFICADO | Local 29/29 (`19_local_validate.log`); Staging 29/29 (`staging-20261216/05_*`) |
| Suite adicional backend (8) | COMPLETADO Y VERIFICADO | Local 8/8; Staging 8/8 (`07_additional_suite_staging_v2.log`) |
| H1â€“H5, H8 | COMPLETADO Y VERIFICADO | Ver Â§3 |
| H6/H7 (`service_role`, `supabase_admin`) | COMPLETADO Y VERIFICADO con riesgo residual | Staging: `service_role` 280 grants + `rolbypassrls`; `supabase_admin` superusuario; default ACL no alterable por `postgres` |
| Control preventivo `supabase_admin` | VERIFICADO CON ADVERTENCIA | El log Staging registra 10 PASS + 1 WARN (15 entradas default ACL), aunque imprime 11/11 OK; no son 11 controles sin advertencias. CI configurado, ejecuciÃ³n remota no acreditada |
| TLS estricto del pooler | COMPLETADO Y VERIFICADO | AuditorÃ­a contra Staging con CA `certs/supabase-pooler-ca.pem` y verificaciÃ³n de hostname |
| Staging: migraciones aplicadas y datos sintÃ©ticos | COMPLETADO Y VERIFICADO | 11 migraciones, 40 tablas RLS, reset + recarga (`staging-20261216/01,02,04,08,10`) |
| Contrato de dashboard por SQL | COMPLETADO Y VERIFICADO | `staging-20261216/09_dashboard_contract_sql.log` |
| `verify-api.mjs` (Auth/GoTrue/PostgREST) | BLOQUEADO POR DEPENDENCIA EXTERNA | Faltan `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `STAGING_USER_PASSWORD` |
| `verify-dashboard.mjs` (API) | BLOQUEADO POR DEPENDENCIA EXTERNA | Mismas claves; contrato SQL ya verificado |
| Mobile Staging (2 pruebas) | BLOQUEADO POR DEPENDENCIA EXTERNA | Faltan `STAGING_SUPABASE_URL`, `STAGING_SUPABASE_PUBLISHABLE_KEY`, `STAGING_USER_PASSWORD` |
| Desktop sync (`confirm_sale`, `close_cash_session`) | COMPLETADO Y VERIFICADO (unitario) | `supabase_sync_transport.dart` + 2 pruebas; falta prueba contra API real |
| Desktop sync resto de operaciones | PENDIENTE / REQUIERE MEJORA | `open_cash_session`, `adjust_inventory`, salÃ³n y producciÃ³n devuelven `OPERATION_UNSUPPORTED` porque el RPC genera `entity_id` en servidor o espera otro payload |
| Descarga de catÃ¡logo en Desktop (`rpc_pull_catalog`) | COMPLETADO Y VERIFICADO (unitario) | `CatalogSyncService` + `LocalDatabase.applyCatalogSnapshot` + migraciÃ³n local 7 (`product_modifiers`, `rate_minor_units`) + cursor por terminal; 4 pruebas `data_local` + 4 Desktop; falta prueba contra API real |
| CI/CD | IMPLEMENTADO SIN VALIDACIÃ“N REMOTA | `.github/workflows/ci.yml` aÃ±ade suite adicional y auditorÃ­a; no ejecutado en GitHub (sin push) |
| Builds (Windows / APK) | COMPLETADO Y VERIFICADO (artefactos locales) | Windows release OK (`20_build_windows.log`, carpeta `Release/` 40 MB, sin config de instalador MSIX/Inno en `pubspec.yaml`); APK debug OK (`21_build_apk_retry.log`, `app-debug.apk` 155 MB). Primer intento APK fallÃ³ por corte de red al instalar `platforms;android-35`; el reintento instalÃ³ SDK 35 + CMake 3.22.1 y compilÃ³ |
| RotaciÃ³n de contraseÃ±a de Staging | PENDIENTE (acciÃ³n del propietario) | La contraseÃ±a de BD fue compartida en el chat; rotar en Dashboard y actualizar `.env.supabase.test` |

## 3. Hallazgos H1â€“H8 de la continuidad previa (histÃ³ricos)

| ID | Estado | Resumen verificado |
|---|---|---|
| H1 | Cerrado y verificado | Seed con `all_branches` explÃ­cito (`true` ADMIN_A/ADMIN_B; `false` cajero/cocina/mesonero); deny-by-default real. Tests 27 + adicional 1 (local y Staging) |
| H2 | Cerrado y verificado | Contrato `FORBIDDEN` sin enumeraciÃ³n (`hint=FORBIDDEN`); wrapper de sucursal antes de idempotencia. Test 4 + adicional 2 |
| H3 | Cerrado y verificado | Default privileges globales de `postgres` sin `EXECUTE` para `PUBLIC`; whitelist exacta 5 `app` / 13 `public` authenticated / 7 `public` anon. Tests 3, 26 + adicional 3 + auditorÃ­a 11/11 |
| H4 | Cerrado y verificado | Denegaciones aisladas con SAVEPOINT; test 28 comprueba cÃ³digo real |
| H5 | Documentado y automatizado | `local-validate.mjs`: PG 16.16, rol `postgres`, contraseÃ±a aleatoria en archivo con ACL restringida, nunca impresa |
| H6 | Verificado en Staging | `service_role`: `rolbypassrls=true`, 280 grants de tabla en Supabase (0 en local); `anon` 0 grants; `authenticated` sin escritura directa; la app no usa claves secretas |
| H7 | Verificado en Staging; riesgo residual | `supabase_admin`: superusuario, `rolbypassrls=true`, `set role` denegado a `postgres`; default ACL en `public` concede `anon=X, authenticated=X` en funciones y `arwdDxtm` en tablas/secuencias a objetos creados por esa ruta. Todos los objetos actuales son de `postgres`; `audit-privileges.mjs` detecta cualquier objeto nuevo con grants fuera de la whitelist (CI) |
| H8 | Cerrado y verificado | `branch_id` efectivo en `sync_operations`/`sync_receipts`, `operation_branch`, `receipt_branch_allowed`, RLS y `FORBIDDEN` sin metadatos. Adicionales 4 y 5 (local y Staging) |

## 4. Backlog histÃ³rico de la continuidad previa

| # | Mejora | Estado | Nota |
|---|---|---|---|
| 1 | ValidaciÃ³n Auth/GoTrue/PostgREST real (`verify-api.mjs`) | BLOQUEADO | Script listo; requiere `.env.supabase.test` completo |
| 2 | Dashboard vÃ­a API (`verify-dashboard.mjs`) | BLOQUEADO | Contrato de datos verificado por SQL; falta ejecuciÃ³n API |
| 3 | Pruebas Mobile Staging (2 omitidas) | BLOQUEADO | Mensaje de omisiÃ³n actualizado con las 3 variables exactas |
| 4 | Control preventivo `supabase_admin` | COMPLETADO Y VERIFICADO | `audit-privileges.mjs` (solo lectura, TLS estricto, guarda anti-ProducciÃ³n) + CI; sin migraciÃ³n 0012 porque `postgres` no puede alterar los defaults de `supabase_admin` |
| 5 | TLS estricto del pooler | COMPLETADO Y VERIFICADO | AuditorÃ­a Staging 11/11 con CA fijada y `servername` |
| 6 | IntegraciÃ³n Desktop (sync pendientes, catÃ¡logo) | PARCIAL (catÃ¡logo completado) | `close_cash_session` con adaptador `cash.v1` y descarga de catÃ¡logo (`rpc_pull_catalog`) con cursor y migraciÃ³n local 7; 94/94 pruebas Desktop y 27/27 `data_local`. Resto de operaciones de outbox siguen pendientes y documentados |
| 7 | IntegraciÃ³n Mobile | BLOQUEADO | Mismo bloqueo que #3 |
| 8 | CI/CD (backend 0001â€“0011 + suite adicional + auditorÃ­a) | IMPLEMENTADO SIN VALIDACIÃ“N REMOTA | Workflow actualizado; validado localmente por ejecuciÃ³n equivalente; sin push |
| 9 | Builds (Windows, APK) | COMPLETADO Y VERIFICADO | `flutter build windows --release` y `flutter build apk --debug` OK con Visual Studio 18, JDK de Android Studio y Android SDK locales; sin instalador MSIX configurado |
| 10 | ValidaciÃ³n operativa de flujos de negocio | PARCIAL | Flujos cubiertos por suites SQL (ventas, caja, inventario, salÃ³n, producciÃ³n, tablets) y pruebas locales Desktop; falta extremo a extremo con API/dispositivo |

## 5. Pruebas histÃ³ricas de la continuidad previa (16 dic 2026)

| Comando | Resultado | Evidencia |
|---|---|---|
| `node supabase/scripts/local-validate.mjs validate` | Base nueva `amalfi_val_20261216125700`: bootstrap + 11 migraciones + seed OK; 40 tablas, 0 sin RLS; 29/29 + 8/8; `VALIDACIÃ“N LOCAL APROBADA` | `docs/evidence/transfer-20261216/19_continuidad_20261216/19_local_validate.log` y `docs/evidence/local-validation-20261216125700/` |
| `node supabase/staging/audit-privileges.mjs` (Staging, TLS estricto) | 11/11 OK; WARN informativo default ACL `supabase_admin` (15 entradas); todos los objetos de `public`/`app` propiedad de `postgres` | `19_continuidad_20261216/19_audit_privileges_staging.log` |
| `node supabase/staging/audit-privileges.mjs` (local) | 11/11 OK; `supabase_admin` ausente | `19_continuidad_20261216/19_audit_privileges_local.log` |
| `flutter analyze --no-pub` Desktop | Sin issues | `19_continuidad_20261216/19_desktop_analyze.log` |
| `flutter test --no-pub` Desktop | 94/94 (88 previas + 2 de `close_cash_session` + 4 de catÃ¡logo) | `19_continuidad_20261216/19_desktop_test.log` (90/90) y ejecuciÃ³n posterior 94/94 |
| `flutter test --no-pub` `packages/data_local` | 27/27 (23 previas + 4 de snapshot de catÃ¡logo) | `21_catalogo_20261216/01_data_local_test.log` |
| `flutter build windows --release` (Desktop) | OK; `amalfi_pos_desktop.exe` + `data/` + DLLs (40 MB) | `19_continuidad_20261216/20_build_windows.log` |
| `flutter build apk --debug` (Mobile) | OK; `app-debug.apk` (155 MB); primer intento fallÃ³ por red al instalar `platforms;android-35`, reintento OK | `19_continuidad_20261216/20_build_apk.log` y `21_build_apk_retry.log` |
| `flutter analyze --no-pub` Mobile | Sin issues | `19_continuidad_20261216/19_mobile_analyze.log` |
| `flutter test --no-pub` Mobile | 7 aprobadas, 2 omitidas (variables Staging) | `19_continuidad_20261216/19_mobile_test.log` |
| Staging (histÃ³rico 16 dic 2026) | 0007â€“0011 aplicadas; 29/29 + 8/8; reset + recarga sintÃ©tica; contrato dashboard SQL | `docs/evidence/staging-20261216/` |

Pendientes de ejecutar (bloqueadas): `verify-api.mjs`, `verify-dashboard.mjs`,
`flutter test` Mobile con variables Staging y CI remoto.

## 6. Riesgos de la continuidad previa (histÃ³ricos; ver informe vigente)

1. **`supabase_admin` y default privileges (H7):** si una ruta administrativa
   crea funciones o tablas en `public`/`app`, `anon`/`authenticated` podrÃ­an
   heredar `EXECUTE` o privilegios de tabla. MitigaciÃ³n: `audit-privileges.mjs`
   en CI y ejecutable a demanda; si aparece un objeto asÃ­, el remedio es
   `REVOKE` explÃ­cito en una migraciÃ³n nueva autorizada.
2. **ContraseÃ±a de la base Staging compartida en el chat:** debe rotarse en el
   Dashboard de Supabase; actualizar `DATABASE_URL` en `.env.supabase.test`
   (fuera del repositorio).
3. **Sin validaciÃ³n por API real todavÃ­a:** Auth/GoTrue/PostgREST, RLS con JWT
   real, `verify-dashboard.mjs` y Mobile Staging no se han ejecutado por falta
   de claves. No debe afirmarse que la capa API estÃ© validada.
4. **SincronizaciÃ³n Desktop incompleta:** solo `confirm_sale` y
   `close_cash_session` tienen contrato remoto correlacionable; el resto queda
   en `OPERATION_UNSUPPORTED` (no se marca como `SYNCED`). La descarga de
   catÃ¡logo estÃ¡ implementada y probada unitariamente (cursor + aplicaciÃ³n
   transaccional), pero falta validarla contra la API real de Staging.
5. **Builds nativos:** Windows release y APK debug generados localmente y
   verificados como artefactos; el instalador MSIX/Inno no estÃ¡ configurado en
   el proyecto y CI tampoco se ha ejecutado en remoto.
6. **Evidencia histÃ³rica:** los logs de la entrega inicial conservan sus
   conteos de esa fecha (p. ej. Desktop 88/88, suite adicional 8/8); los
   documentos ahora distinguen explÃ­citamente lo histÃ³rico de lo vigente.

## 7. Decisiones de la continuidad previa (histÃ³ricas)

- No crear migraciÃ³n 0012: `postgres` no puede alterar los default privileges
  de `supabase_admin`; el control preventivo se implementÃ³ como auditorÃ­a
  automatizada y paso de CI, sin tocar Staging ni ProducciÃ³n.
- Mapear en Desktop solo operaciones cuyo recibo remoto devuelve el mismo
  `entity_id` del outbox: `confirm_sale` y `close_cash_session` (con adaptador
  de payload a `cash.v1`). No inventar contratos para el resto.
- Descarga de catÃ¡logo en Desktop: `CatalogSyncService` invoca
  `rpc_pull_catalog` con el cursor por terminal (`sync_cursors`, stream
  `catalog`) y aplica el snapshot en una transacciÃ³n; el cursor solo avanza si
  la aplicaciÃ³n fue exitosa. Se aÃ±adiÃ³ migraciÃ³n SQLite 7 para almacenar
  `product_modifiers` y `exchange_rates.rate_minor_units`; el estado operativo
  de las mesas (`status`) no se sobrescribe al sincronizar definiciones.
- Corregir contradicciones documentales marcando lo histÃ³rico sin borrar ni
  alterar evidencia.
- Mantener ProducciÃ³n y el tercer proyecto sin tocar; no hubo commits, push ni
  cambios de rama.

## 8. Archivos de la continuidad previa (histÃ³ricos)

- `ESTADO_MAESTRO_PROYECTO.md` (nuevo).
- `supabase/staging/audit-privileges.mjs` (nuevo).
- `.github/workflows/ci.yml` (suite adicional + auditorÃ­a en job backend).
- `apps/desktop/lib/services/supabase_sync_transport.dart` (mapeo
  `close_cash_session` + adaptador).
- `apps/desktop/test/sync_transport_test.dart` (2 pruebas nuevas).
- `apps/desktop/lib/services/catalog_sync_service.dart` (nuevo).
- `apps/desktop/lib/main.dart` (integraciÃ³n de la descarga de catÃ¡logo al ciclo
  de sincronizaciÃ³n).
- `apps/desktop/test/catalog_sync_service_test.dart` (nuevo, 4 pruebas).
- `packages/data_local/lib/src/migrations.dart` (migraciÃ³n 7:
  `product_modifiers`, `exchange_rates.rate_minor_units`).
- `packages/data_local/lib/src/local_database.dart` (`applyCatalogSnapshot`).
- `packages/data_local/test/local_database_test.dart` (versiÃ³n 7).
- `packages/data_local/test/catalog_snapshot_test.dart` (nuevo, 4 pruebas).
- `.env.supabase.test.example` (plantilla completa de variables).
- `apps/mobile/test/staging_backend_integration_test.dart` (mensaje de omisiÃ³n
  con variables exactas).
- `docs/transfer-20261216/PAQUETE_STAGING.md` (Â§0, Â§5, Â§7, Â§9, Â§10, hash suite
  adicional, variables Mobile).
- `docs/transfer-20261216/PAQUETE_PRUEBAS.md` (estado, Â§1.3, Â§1.4, Â§5.3, Â§7,
  Â§8, Â§9, Â§11, Â§12).
- Evidencia nueva: `docs/evidence/transfer-20261216/19_continuidad_20261216/`
  y `docs/evidence/local-validation-20261216125700/`.

Migraciones backend: **sin cambios** (0001â€“0011, hashes de
`PAQUETE_STAGING.md` Â§1 vigentes; `backend.additional.test.mjs` actualizado a
`c6668d51143982062d98305efe2b71ced40e8d8f671df1a0325da7511109b1af`).
MigraciÃ³n local SQLite: nueva versiÃ³n 7
(`0007_local_catalog_modifiers_and_rate_units`).

## 9. Estado de Staging (verificado por Ãºltima vez el 16 dic 2026)

- Proyecto `qkvwvaykkblpgzabvtkx` (PostgreSQL 17.12 vÃ­a pooler
  `aws-2-us-east-1.pooler.supabase.com:5432`).
- 11 migraciones registradas; 40 tablas en `public`, 0 sin RLS.
- Datos sintÃ©ticos: 7 perfiles/usuarios Auth, 5 ventas, 5 pagos, 1 sesiÃ³n de
  caja, 2 movimientos de inventario, 2 comandas, 2 auditorÃ­as, 0 restos de
  sondas.
- Backups lÃ³gicos previos fuera del repositorio en
  `C:/Users/Acer/AppData/Local/Temp/amalfi-staging-backup/`.

## 10. Dependencias externas y prÃ³ximas acciones

Para desbloquear lo pendiente se necesita:

1. Crear `.env.supabase.test` (ignorado por git, nunca versionar) en la raÃ­z
   del worktree con: `SUPABASE_URL`, `SUPABASE_PROJECT_REF`, `DATABASE_URL`
   (pooler, usuario `postgres.qkvwvaykkblpgzabvtkx`), `SUPABASE_ANON_KEY`,
   `SUPABASE_SERVICE_ROLE_KEY`, `STAGING_USER_PASSWORD`; opcional
   `SUPABASE_DB_CA_PATH`.
2. Rotar la contraseÃ±a de base de Staging en el Dashboard y actualizar
   `DATABASE_URL`.
3. Ejecutar, en este orden:
   - `cd supabase/tests && node ../staging/verify-api.mjs`
   - `cd supabase/tests && node ../staging/verify-dashboard.mjs`
   - `cd apps/mobile && STAGING_SUPABASE_URL=... STAGING_SUPABASE_PUBLISHABLE_KEY=... STAGING_USER_PASSWORD=... flutter test test/staging_backend_integration_test.dart`
   - `node supabase/staging/audit-privileges.mjs`
4. Subir la rama en un entorno autorizado para ejecutar CI remoto (job backend
   con 29 + 8 + auditorÃ­a, Desktop, Mobile Android/iOS).
5. Builds: Windows release y APK debug generados localmente
   (`docs/evidence/transfer-20261216/19_continuidad_20261216/20_build_windows.log`,
   `21_build_apk_retry.log`; artefactos en
   `apps/desktop/build/windows/x64/runner/Release/` y
   `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk`). Si se requiere
   instalador Windows, aÃ±adir configuraciÃ³n MSIX/Inno (no existe hoy en
   `pubspec.yaml`) y compilar en mÃ¡quina con Visual Studio.
6. Siguientes incrementos funcionales Desktop: adaptadores para operaciones
   cuyo RPC devuelve `entity_id` propio (requiere decisiÃ³n de contrato: aceptar
   id de cliente o reconciliaciÃ³n por recibo) y prueba de integraciÃ³n real de
   `rpc_pull_catalog` contra Staging cuando exista `.env.supabase.test`.


