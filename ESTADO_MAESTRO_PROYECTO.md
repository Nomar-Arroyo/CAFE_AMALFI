# ESTADO MAESTRO DEL PROYECTO — Café Amalfi POS

Fecha de corte: **16 de diciembre de 2026**
Alcance: continuidad y mejoras incrementales tras la transferencia y la
ejecución autorizada en Staging. Producción (`sqgjtcfjkoolpcoyyqph`) y el
tercer proyecto (`bnyaniyfbwiyyycxnhuj`) no fueron tocados.

Documentos de referencia:

- `docs/transfer-20261216/INFORME_FINAL_TRANSFERENCIA.md` (informe 16.1–16.10
  de la entrega inicial).
- `docs/transfer-20261216/INFORME_EJECUCION_STAGING_20261216.md` (ejecución
  autorizada en Staging).
- `docs/transfer-20261216/PAQUETE_PRUEBAS.md` y `PAQUETE_STAGING.md` (paquete
  operativo; secciones históricas marcadas como tales).
- Evidencia cruda: `docs/evidence/transfer-20261216/` y
  `docs/evidence/staging-20261216/`.

## 1. Dictamen general

El backend está **cerrado y verificado en local y en Staging por SQL/RLS**:
11 migraciones (0001–0011), 40 tablas con RLS, 29/29 pruebas oficiales y 8/8
adicionales, H1–H5 y H8 cerrados, H6/H7 verificados en Staging con riesgo
residual documentado y control preventivo automatizado.

Desktop y Mobile compilan análisis limpio y sus suites locales están en verde
(Desktop 90/90; Mobile 7 + 2 omitidas). Lo que resta **no es desarrollo
pendiente de código base**, sino validación que depende de credenciales de API
no disponibles en el entorno (`.env.supabase.test`), de la rotación de la
contraseña de Staging compartida en el chat, de ejecución remota de CI (no hay
push) y de builds nativos bloqueados por el entorno local (Visual Studio/
sandbox y Android SDK sin `cmdline-tools`/licencias).

## 2. Matriz de estado

Estados usados: **COMPLETADO Y VERIFICADO** / **IMPLEMENTADO SIN VALIDACIÓN
SUFICIENTE** / **PENDIENTE** / **BLOQUEADO POR DEPENDENCIA EXTERNA** /
**REQUIERE MEJORA**.

| Área | Estado | Evidencia / detalle |
|---|---|---|
| Migraciones 0001–0011 desde base limpia | COMPLETADO Y VERIFICADO | `19_continuidad_20261216/19_local_validate.log`; 40 tablas, 0 sin RLS |
| Suite oficial backend (29) | COMPLETADO Y VERIFICADO | Local 29/29 (`19_local_validate.log`); Staging 29/29 (`staging-20261216/05_*`) |
| Suite adicional backend (8) | COMPLETADO Y VERIFICADO | Local 8/8; Staging 8/8 (`07_additional_suite_staging_v2.log`) |
| H1–H5, H8 | COMPLETADO Y VERIFICADO | Ver §3 |
| H6/H7 (`service_role`, `supabase_admin`) | COMPLETADO Y VERIFICADO con riesgo residual | Staging: `service_role` 280 grants + `rolbypassrls`; `supabase_admin` superusuario; default ACL no alterable por `postgres` |
| Control preventivo `supabase_admin` | COMPLETADO Y VERIFICADO | `supabase/staging/audit-privileges.mjs`: 11/11 en Staging (TLS estricto) y 11/11 en local; paso añadido a CI |
| TLS estricto del pooler | COMPLETADO Y VERIFICADO | Auditoría contra Staging con CA `certs/supabase-pooler-ca.pem` y verificación de hostname |
| Staging: migraciones aplicadas y datos sintéticos | COMPLETADO Y VERIFICADO | 11 migraciones, 40 tablas RLS, reset + recarga (`staging-20261216/01,02,04,08,10`) |
| Contrato de dashboard por SQL | COMPLETADO Y VERIFICADO | `staging-20261216/09_dashboard_contract_sql.log` |
| `verify-api.mjs` (Auth/GoTrue/PostgREST) | BLOQUEADO POR DEPENDENCIA EXTERNA | Faltan `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `STAGING_USER_PASSWORD` |
| `verify-dashboard.mjs` (API) | BLOQUEADO POR DEPENDENCIA EXTERNA | Mismas claves; contrato SQL ya verificado |
| Mobile Staging (2 pruebas) | BLOQUEADO POR DEPENDENCIA EXTERNA | Faltan `STAGING_SUPABASE_URL`, `STAGING_SUPABASE_PUBLISHABLE_KEY`, `STAGING_USER_PASSWORD` |
| Desktop sync (`confirm_sale`, `close_cash_session`) | COMPLETADO Y VERIFICADO (unitario) | `supabase_sync_transport.dart` + 2 pruebas; falta prueba contra API real |
| Desktop sync resto de operaciones | PENDIENTE / REQUIERE MEJORA | `open_cash_session`, `adjust_inventory`, salón y producción devuelven `OPERATION_UNSUPPORTED` porque el RPC genera `entity_id` en servidor o espera otro payload |
| Descarga de catálogo en Desktop (`rpc_pull_catalog`) | COMPLETADO Y VERIFICADO (unitario) | `CatalogSyncService` + `LocalDatabase.applyCatalogSnapshot` + migración local 7 (`product_modifiers`, `rate_minor_units`) + cursor por terminal; 4 pruebas `data_local` + 4 Desktop; falta prueba contra API real |
| CI/CD | IMPLEMENTADO SIN VALIDACIÓN REMOTA | `.github/workflows/ci.yml` añade suite adicional y auditoría; no ejecutado en GitHub (sin push) |
| Builds (Windows / APK) | COMPLETADO Y VERIFICADO (artefactos locales) | Windows release OK (`20_build_windows.log`, carpeta `Release/` 40 MB, sin config de instalador MSIX/Inno en `pubspec.yaml`); APK debug OK (`21_build_apk_retry.log`, `app-debug.apk` 155 MB). Primer intento APK falló por corte de red al instalar `platforms;android-35`; el reintento instaló SDK 35 + CMake 3.22.1 y compiló |
| Rotación de contraseña de Staging | PENDIENTE (acción del propietario) | La contraseña de BD fue compartida en el chat; rotar en Dashboard y actualizar `.env.supabase.test` |

## 3. Hallazgos H1–H8

| ID | Estado | Resumen verificado |
|---|---|---|
| H1 | Cerrado y verificado | Seed con `all_branches` explícito (`true` ADMIN_A/ADMIN_B; `false` cajero/cocina/mesonero); deny-by-default real. Tests 27 + adicional 1 (local y Staging) |
| H2 | Cerrado y verificado | Contrato `FORBIDDEN` sin enumeración (`hint=FORBIDDEN`); wrapper de sucursal antes de idempotencia. Test 4 + adicional 2 |
| H3 | Cerrado y verificado | Default privileges globales de `postgres` sin `EXECUTE` para `PUBLIC`; whitelist exacta 5 `app` / 13 `public` authenticated / 7 `public` anon. Tests 3, 26 + adicional 3 + auditoría 11/11 |
| H4 | Cerrado y verificado | Denegaciones aisladas con SAVEPOINT; test 28 comprueba código real |
| H5 | Documentado y automatizado | `local-validate.mjs`: PG 16.16, rol `postgres`, contraseña aleatoria en archivo con ACL restringida, nunca impresa |
| H6 | Verificado en Staging | `service_role`: `rolbypassrls=true`, 280 grants de tabla en Supabase (0 en local); `anon` 0 grants; `authenticated` sin escritura directa; la app no usa claves secretas |
| H7 | Verificado en Staging; riesgo residual | `supabase_admin`: superusuario, `rolbypassrls=true`, `set role` denegado a `postgres`; default ACL en `public` concede `anon=X, authenticated=X` en funciones y `arwdDxtm` en tablas/secuencias a objetos creados por esa ruta. Todos los objetos actuales son de `postgres`; `audit-privileges.mjs` detecta cualquier objeto nuevo con grants fuera de la whitelist (CI) |
| H8 | Cerrado y verificado | `branch_id` efectivo en `sync_operations`/`sync_receipts`, `operation_branch`, `receipt_branch_allowed`, RLS y `FORBIDDEN` sin metadatos. Adicionales 4 y 5 (local y Staging) |

## 4. Backlog de mejoras (estado real)

| # | Mejora | Estado | Nota |
|---|---|---|---|
| 1 | Validación Auth/GoTrue/PostgREST real (`verify-api.mjs`) | BLOQUEADO | Script listo; requiere `.env.supabase.test` completo |
| 2 | Dashboard vía API (`verify-dashboard.mjs`) | BLOQUEADO | Contrato de datos verificado por SQL; falta ejecución API |
| 3 | Pruebas Mobile Staging (2 omitidas) | BLOQUEADO | Mensaje de omisión actualizado con las 3 variables exactas |
| 4 | Control preventivo `supabase_admin` | COMPLETADO Y VERIFICADO | `audit-privileges.mjs` (solo lectura, TLS estricto, guarda anti-Producción) + CI; sin migración 0012 porque `postgres` no puede alterar los defaults de `supabase_admin` |
| 5 | TLS estricto del pooler | COMPLETADO Y VERIFICADO | Auditoría Staging 11/11 con CA fijada y `servername` |
| 6 | Integración Desktop (sync pendientes, catálogo) | PARCIAL (catálogo completado) | `close_cash_session` con adaptador `cash.v1` y descarga de catálogo (`rpc_pull_catalog`) con cursor y migración local 7; 94/94 pruebas Desktop y 27/27 `data_local`. Resto de operaciones de outbox siguen pendientes y documentados |
| 7 | Integración Mobile | BLOQUEADO | Mismo bloqueo que #3 |
| 8 | CI/CD (backend 0001–0011 + suite adicional + auditoría) | IMPLEMENTADO SIN VALIDACIÓN REMOTA | Workflow actualizado; validado localmente por ejecución equivalente; sin push |
| 9 | Builds (Windows, APK) | COMPLETADO Y VERIFICADO | `flutter build windows --release` y `flutter build apk --debug` OK con Visual Studio 18, JDK de Android Studio y Android SDK locales; sin instalador MSIX configurado |
| 10 | Validación operativa de flujos de negocio | PARCIAL | Flujos cubiertos por suites SQL (ventas, caja, inventario, salón, producción, tablets) y pruebas locales Desktop; falta extremo a extremo con API/dispositivo |

## 5. Pruebas ejecutadas en esta continuidad (16 dic 2026)

| Comando | Resultado | Evidencia |
|---|---|---|
| `node supabase/scripts/local-validate.mjs validate` | Base nueva `amalfi_val_20261216125700`: bootstrap + 11 migraciones + seed OK; 40 tablas, 0 sin RLS; 29/29 + 8/8; `VALIDACIÓN LOCAL APROBADA` | `docs/evidence/transfer-20261216/19_continuidad_20261216/19_local_validate.log` y `docs/evidence/local-validation-20261216125700/` |
| `node supabase/staging/audit-privileges.mjs` (Staging, TLS estricto) | 11/11 OK; WARN informativo default ACL `supabase_admin` (15 entradas); todos los objetos de `public`/`app` propiedad de `postgres` | `19_continuidad_20261216/19_audit_privileges_staging.log` |
| `node supabase/staging/audit-privileges.mjs` (local) | 11/11 OK; `supabase_admin` ausente | `19_continuidad_20261216/19_audit_privileges_local.log` |
| `flutter analyze --no-pub` Desktop | Sin issues | `19_continuidad_20261216/19_desktop_analyze.log` |
| `flutter test --no-pub` Desktop | 94/94 (88 previas + 2 de `close_cash_session` + 4 de catálogo) | `19_continuidad_20261216/19_desktop_test.log` (90/90) y ejecución posterior 94/94 |
| `flutter test --no-pub` `packages/data_local` | 27/27 (23 previas + 4 de snapshot de catálogo) | `21_catalogo_20261216/01_data_local_test.log` |
| `flutter build windows --release` (Desktop) | OK; `amalfi_pos_desktop.exe` + `data/` + DLLs (40 MB) | `19_continuidad_20261216/20_build_windows.log` |
| `flutter build apk --debug` (Mobile) | OK; `app-debug.apk` (155 MB); primer intento falló por red al instalar `platforms;android-35`, reintento OK | `19_continuidad_20261216/20_build_apk.log` y `21_build_apk_retry.log` |
| `flutter analyze --no-pub` Mobile | Sin issues | `19_continuidad_20261216/19_mobile_analyze.log` |
| `flutter test --no-pub` Mobile | 7 aprobadas, 2 omitidas (variables Staging) | `19_continuidad_20261216/19_mobile_test.log` |
| Staging (histórico 16 dic 2026) | 0007–0011 aplicadas; 29/29 + 8/8; reset + recarga sintética; contrato dashboard SQL | `docs/evidence/staging-20261216/` |

Pendientes de ejecutar (bloqueadas): `verify-api.mjs`, `verify-dashboard.mjs`,
`flutter test` Mobile con variables Staging y CI remoto.

## 6. Riesgos residuales

1. **`supabase_admin` y default privileges (H7):** si una ruta administrativa
   crea funciones o tablas en `public`/`app`, `anon`/`authenticated` podrían
   heredar `EXECUTE` o privilegios de tabla. Mitigación: `audit-privileges.mjs`
   en CI y ejecutable a demanda; si aparece un objeto así, el remedio es
   `REVOKE` explícito en una migración nueva autorizada.
2. **Contraseña de la base Staging compartida en el chat:** debe rotarse en el
   Dashboard de Supabase; actualizar `DATABASE_URL` en `.env.supabase.test`
   (fuera del repositorio).
3. **Sin validación por API real todavía:** Auth/GoTrue/PostgREST, RLS con JWT
   real, `verify-dashboard.mjs` y Mobile Staging no se han ejecutado por falta
   de claves. No debe afirmarse que la capa API esté validada.
4. **Sincronización Desktop incompleta:** solo `confirm_sale` y
   `close_cash_session` tienen contrato remoto correlacionable; el resto queda
   en `OPERATION_UNSUPPORTED` (no se marca como `SYNCED`). La descarga de
   catálogo está implementada y probada unitariamente (cursor + aplicación
   transaccional), pero falta validarla contra la API real de Staging.
5. **Builds nativos:** Windows release y APK debug generados localmente y
   verificados como artefactos; el instalador MSIX/Inno no está configurado en
   el proyecto y CI tampoco se ha ejecutado en remoto.
6. **Evidencia histórica:** los logs de la entrega inicial conservan sus
   conteos de esa fecha (p. ej. Desktop 88/88, suite adicional 8/8); los
   documentos ahora distinguen explícitamente lo histórico de lo vigente.

## 7. Decisiones tomadas

- No crear migración 0012: `postgres` no puede alterar los default privileges
  de `supabase_admin`; el control preventivo se implementó como auditoría
  automatizada y paso de CI, sin tocar Staging ni Producción.
- Mapear en Desktop solo operaciones cuyo recibo remoto devuelve el mismo
  `entity_id` del outbox: `confirm_sale` y `close_cash_session` (con adaptador
  de payload a `cash.v1`). No inventar contratos para el resto.
- Descarga de catálogo en Desktop: `CatalogSyncService` invoca
  `rpc_pull_catalog` con el cursor por terminal (`sync_cursors`, stream
  `catalog`) y aplica el snapshot en una transacción; el cursor solo avanza si
  la aplicación fue exitosa. Se añadió migración SQLite 7 para almacenar
  `product_modifiers` y `exchange_rates.rate_minor_units`; el estado operativo
  de las mesas (`status`) no se sobrescribe al sincronizar definiciones.
- Corregir contradicciones documentales marcando lo histórico sin borrar ni
  alterar evidencia.
- Mantener Producción y el tercer proyecto sin tocar; no hubo commits, push ni
  cambios de rama.

## 8. Archivos modificados/creados en esta continuidad

- `ESTADO_MAESTRO_PROYECTO.md` (nuevo).
- `supabase/staging/audit-privileges.mjs` (nuevo).
- `.github/workflows/ci.yml` (suite adicional + auditoría en job backend).
- `apps/desktop/lib/services/supabase_sync_transport.dart` (mapeo
  `close_cash_session` + adaptador).
- `apps/desktop/test/sync_transport_test.dart` (2 pruebas nuevas).
- `apps/desktop/lib/services/catalog_sync_service.dart` (nuevo).
- `apps/desktop/lib/main.dart` (integración de la descarga de catálogo al ciclo
  de sincronización).
- `apps/desktop/test/catalog_sync_service_test.dart` (nuevo, 4 pruebas).
- `packages/data_local/lib/src/migrations.dart` (migración 7:
  `product_modifiers`, `exchange_rates.rate_minor_units`).
- `packages/data_local/lib/src/local_database.dart` (`applyCatalogSnapshot`).
- `packages/data_local/test/local_database_test.dart` (versión 7).
- `packages/data_local/test/catalog_snapshot_test.dart` (nuevo, 4 pruebas).
- `.env.supabase.test.example` (plantilla completa de variables).
- `apps/mobile/test/staging_backend_integration_test.dart` (mensaje de omisión
  con variables exactas).
- `docs/transfer-20261216/PAQUETE_STAGING.md` (§0, §5, §7, §9, §10, hash suite
  adicional, variables Mobile).
- `docs/transfer-20261216/PAQUETE_PRUEBAS.md` (estado, §1.3, §1.4, §5.3, §7,
  §8, §9, §11, §12).
- Evidencia nueva: `docs/evidence/transfer-20261216/19_continuidad_20261216/`
  y `docs/evidence/local-validation-20261216125700/`.

Migraciones backend: **sin cambios** (0001–0011, hashes de
`PAQUETE_STAGING.md` §1 vigentes; `backend.additional.test.mjs` actualizado a
`c6668d51143982062d98305efe2b71ced40e8d8f671df1a0325da7511109b1af`).
Migración local SQLite: nueva versión 7
(`0007_local_catalog_modifiers_and_rate_units`).

## 9. Estado de Staging (verificado por última vez el 16 dic 2026)

- Proyecto `qkvwvaykkblpgzabvtkx` (PostgreSQL 17.12 vía pooler
  `aws-2-us-east-1.pooler.supabase.com:5432`).
- 11 migraciones registradas; 40 tablas en `public`, 0 sin RLS.
- Datos sintéticos: 7 perfiles/usuarios Auth, 5 ventas, 5 pagos, 1 sesión de
  caja, 2 movimientos de inventario, 2 comandas, 2 auditorías, 0 restos de
  sondas.
- Backups lógicos previos fuera del repositorio en
  `C:/Users/Acer/AppData/Local/Temp/amalfi-staging-backup/`.

## 10. Dependencias externas y próximas acciones

Para desbloquear lo pendiente se necesita:

1. Crear `.env.supabase.test` (ignorado por git, nunca versionar) en la raíz
   del worktree con: `SUPABASE_URL`, `SUPABASE_PROJECT_REF`, `DATABASE_URL`
   (pooler, usuario `postgres.qkvwvaykkblpgzabvtkx`), `SUPABASE_ANON_KEY`,
   `SUPABASE_SERVICE_ROLE_KEY`, `STAGING_USER_PASSWORD`; opcional
   `SUPABASE_DB_CA_PATH`.
2. Rotar la contraseña de base de Staging en el Dashboard y actualizar
   `DATABASE_URL`.
3. Ejecutar, en este orden:
   - `cd supabase/tests && node ../staging/verify-api.mjs`
   - `cd supabase/tests && node ../staging/verify-dashboard.mjs`
   - `cd apps/mobile && STAGING_SUPABASE_URL=... STAGING_SUPABASE_PUBLISHABLE_KEY=... STAGING_USER_PASSWORD=... flutter test test/staging_backend_integration_test.dart`
   - `node supabase/staging/audit-privileges.mjs`
4. Subir la rama en un entorno autorizado para ejecutar CI remoto (job backend
   con 29 + 8 + auditoría, Desktop, Mobile Android/iOS).
5. Builds: Windows release y APK debug generados localmente
   (`docs/evidence/transfer-20261216/19_continuidad_20261216/20_build_windows.log`,
   `21_build_apk_retry.log`; artefactos en
   `apps/desktop/build/windows/x64/runner/Release/` y
   `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk`). Si se requiere
   instalador Windows, añadir configuración MSIX/Inno (no existe hoy en
   `pubspec.yaml`) y compilar en máquina con Visual Studio.
6. Siguientes incrementos funcionales Desktop: adaptadores para operaciones
   cuyo RPC devuelve `entity_id` propio (requiere decisión de contrato: aceptar
   id de cliente o reconciliación por recibo) y prueba de integración real de
   `rpc_pull_catalog` contra Staging cuando exista `.env.supabase.test`.
