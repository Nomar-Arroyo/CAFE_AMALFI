# Café Amalfi POS — cierre técnico y preparación del piloto

Fecha: 16 de diciembre de 2026. Veredicto vigente: **NO PREPARADO**.

> **Actualización 22 de diciembre de 2026:** esta auditoría base se conserva
> como evidencia histórica del 16 de diciembre. El cierre técnico posterior
> (migraciones 0013 y 0014 aplicadas en Staging, 30/30 oficiales + 8/8
> adicionales, auditoría Staging 10 PASS / 1 WARN / 0 FAIL, 8 operaciones
> Outbox correlacionadas y bloqueos B3/B5–B8) se detalla en
> [ESTADO_MAESTRO_PROYECTO.md](ESTADO_MAESTRO_PROYECTO.md) §1.1–1.2 y
> [SYNC_PROTOCOL.md](SYNC_PROTOCOL.md). El veredicto vigente sigue siendo
> **NO PREPARADO**.

Este informe distingue correcciones locales verificadas, evidencia histórica y pruebas reales pendientes. No habilita operación comercial ni declara preparación para Producción.

## A. Estado inicial

Checkout auditado: `main`, HEAD `18ca6ae`. Coincidía con la referencia local `origin/main`; no se consultó nuevamente el servidor Git. El árbol rastreado estaba limpio. Se conservó el directorio no rastreado preexistente `postgresql/`. El ZIP previo fuera del repositorio se conservó, no se abrió ni se redistribuyó: debe tratarse como sensible por el antecedente de credenciales expuestas.

### Diagnóstico diferencial previo a las correcciones

| Componente | Estado recibido | Evidencia o brecha inicial |
| --- | --- | --- |
| PostgreSQL, migraciones 0001–0011 y suites SQL | COMPLETADO Y VERIFICADO en el alcance SQL documentado | Evidencia local reciente de 29/29 oficiales y 8/8 adicionales; 40 tablas públicas con RLS. No equivalía a Auth/API ni seguridad exhaustiva. |
| Mobile configuración | PARCIALMENTE IMPLEMENTADO | HTTPS y restricciones de claves presentes; no había allowlist estricta por entorno. |
| Mobile gerencial | IMPLEMENTADO SIN VALIDACIÓN REAL | Auth SDK y perfil/permisos presentes; sin Android físico ni configuración Staging segura disponible. |
| Desktop Auth | PARCIALMENTE IMPLEMENTADO | Vault y migración legacy existentes; entrada principal por perfil/PIN local, sin flujo completo de login remoto y autorización verificable. |
| Catálogo SQLite | PARCIALMENTE IMPLEMENTADO | Transacción existente, pero omitía filas inválidas y referencias esenciales huérfanas; importes podían degradarse silenciosamente. |
| Descarga de catálogo | PARCIALMENTE IMPLEMENTADO | Sin exclusión de pulls concurrentes; cursor escrito fuera de la transacción del snapshot. |
| Outbox | PARCIALMENTE IMPLEMENTADO | Solo `confirm_sale` y `close_cash_session` correlacionables; las otras operaciones no se declaraban SYNCED. |
| CI/builds | IMPLEMENTADO SIN VALIDACIÓN REAL actual | Configuración y artefactos históricos; sin prueba de instalación ni ejecución Actions de estas correcciones. |
| Rotación de credenciales | PENDIENTE | Sin constancia de rotación de la credencial de Producción expuesta ni de la contraseña Staging compartida anteriormente. |
| Hardware | BLOQUEADO POR DEPENDENCIA EXTERNA | Sin impresora, lector, cajón ni Android físico probado. |

**Qué estaba terminado:** infraestructura SQL/RLS/RPC, persistencia local, motor de recibos/Outbox, vault Windows y catálogo inicial. **Qué faltaba:** integración remota completa de clientes y ciclo comercial, instalación limpia y evidencia operacional. **Qué podía corregirse localmente:** guardas de configuración, Auth Desktop, almacenamiento Mobile, aplicación de catálogo, filtros de dashboard y controles del arnés. **Qué requería dispositivos:** Windows limpio, Android y periféricos. **Qué requería al propietario:** mecanismos seguros de Staging, cuentas/IDs sintéticos, rotación y autorizaciones para escrituras o cambios remotos. **Qué impedía iniciar el piloto:** Auth real no demostrado, aprovisionamiento y apertura de caja no integrados, seguridad pendiente, builds actuales e instalación no demostrados.

## B. Problemas encontrados

1. **Autenticación y autorización:** el PIN local no acreditaba identidad Supabase. Las sesiones legacy de solo access token no proporcionaban renovación. Desktop admitía claves arbitrarias pese a documentar uso exclusivo de claves públicas. Una instalación local genera UUIDs y permisos propios, incompatibles con el workspace remoto.
2. **Mobile:** la configuración podía alcanzar proyectos desconocidos; la persistencia predeterminada del SDK no garantizaba almacenamiento nativo seguro. La interfaz gerencial implementada muestra perfil, organización, roles, sucursales y permisos; no hay consultas comerciales gerenciales completas que puedan declararse terminadas por existir carpetas de módulos.
3. **Catálogo:** filas omitidas o importes inválidos podían producir un catálogo parcial con cursor avanzado. La escritura separada del cursor y pulls simultáneos dificultaban recuperación coherente.
4. **Dashboard:** dos spreads `created_at` sobrescribían el límite inferior. La consulta podía incluir ventas anteriores al día. Se reprodujo localmente el defecto: 24 regresiones fallidas antes de corregirlo.
5. **Controles operativos:** los verificadores leían un archivo de entorno implícito; existía una vía TLS insegura. El arnés local no exigía los conteos exactos ni ausencia de omisiones y no verificaba adecuadamente el resultado de `icacls`.
6. **Inventario, defecto reproducido y parche candidato validado localmente:** [0009:186–244](../supabase/migrations/20261213090200_0009_rpc_branch_checks.sql#L186) llega a `finish_conflict` para terminal inválido antes de `inventory.manage` y de comprobar el alcance del recibo existente. [0010:465–497](../supabase/migrations/20261213090300_0010_internal_helpers.sql#L465) actualiza una operación por `(organization_id,idempotency_key)` y devuelve su ID. Se reprodució el riesgo en PostgreSQL 16 local con fixtures sintéticos: la definición base falló 39/46 controles y el [candidato local](../supabase/staging/inventory-conflict-guard.sql) pasó 46/46. El candidato exige permiso antes del manejo de terminales, conserva recibos operativos y rechaza operaciones ajenas. El parche sigue sin migración ni aplicación a Staging.
7. **Evidencia:** el antiguo resumen de auditoría Staging imprimía 11/11 OK, pero contenía 10 PASS y 1 WARN, con 15 entradas de default ACL de `supabase_admin`. Los logs Staging no incluyen por sí solos toda la procedencia de fecha/revisión/destino; se interpretan con su informe histórico. Los artefactos conservados no prueban pertenencia a este checkout.

## C. Mejoras implementadas

- **Desktop:** login Auth REST, comprobación `/auth/v1/user`, restore, refresh serializado, rotación de credenciales en vault y logout que bloquea inmediatamente acceso/sync. Sesiones aisladas por entorno/host; redirects deshabilitados y errores saneados. Perfil, empresa, roles, permisos, sucursales y terminal/almacén/caja se consultan mediante RLS. `all_branches` debe ser explícito; ausencia de asignaciones no significa acceso global. Solo se acepta clave `sb_publishable_...` o JWT anon estructuralmente válido. Un legacy no renovable se conserva en vault, no se adopta ni se reenvía; la migración segura existente no se eliminó.
- **Acceso Desktop:** modo remoto no cae silenciosamente a PIN/demo. Requiere workspace, perfil/PIN y recursos existentes con los mismos IDs remotos, además de permisos locales que no excedan los remotos. Se incorporó runner cancelable. Instalación limpia muestra un bloqueo honesto; **no se implementó provisión automática ni se inventaron contratos**.
- **Mobile:** selección de entorno obligatoria, allowlist staging/production, development deshabilitado sin endpoint autorizado, claves públicas validadas. Storage personalizado para sesión/refresh/PKCE mediante `flutter_secure_storage`; sin fallback plaintext. Se eliminan claves antiguas de preferencias sin leer o migrar sus JWT. Fallo de almacenamiento bloquea acceso. La dependencia y lockfile se resolvieron con `flutter pub get --offline`, desde caché, sin instalar herramientas ni descargar dependencias de red.
- **Catálogo:** filas, organización, IDs, nombres, importes, monedas, fechas, tasas y referencias esenciales validados; errores revierten el snapshot entero. Datos y cursor se confirman en la misma transacción. Se conserva estado operativo de mesas y categoría opcional ausente puede ser NULL. El RPC devuelve varias sucursales autorizadas; el terminal aplica solo sus mesas. Pulls simultáneos comparten una única ejecución y pueden reintentarse después de fallo.
- **Outbox:** matriz de 13 tipos no soportados, con pruebas de rechazo antes de invocar RPC, sin recibos ficticios ni SYNCED. Se conservaron los dos contratos existentes.
- **Dashboard:** constructor común con `and=(created_at.gte.<inicioUTC>,created_at.lt.<finUTC>)` para las cuatro consultas; mantiene sucursal, orden y paginación. Regresiones prueban serialización y límites inclusivo/exclusivo, no sustituyen PostgREST real.
- **Herramientas:** carga de entorno solo explícita, pooler Staging estricto, rechazo de parámetros URL que podrían reemplazar host/TLS en pg, API sin exigir contraseña DB, redirects rechazados y sin downgrade TLS. Conteos SQL exactos/exit/omisiones y resultado de ACL Windows exigidos. Auditoría por firma exacta, incluyendo ausencias/sobrecargas/procedimientos, grants efectivos heredados/PUBLIC/columna y ACL global implícita más adiciones por esquema. Las llamadas de privilegios de relaciones se protegen con CASE frente al orden de evaluación SQL. `supabase_admin` existente sin ACL explícita genera WARN, no falso rol ausente. Se distinguen PASS/WARN/FAIL.
- **Documentación:** estado maestro y transferencia distinguen historia del cierre vigente. Se conservaron errores, logs, respaldos y builds anteriores.

## D. Archivos modificados o creados

Rutas relativas al repositorio; los archivos de evidencia se describen en E/G.

| Rutas | Justificación |
| --- | --- |
| `apps/desktop/lib/services/desktop_auth_service.dart`, `desktop_remote_access.dart`, `desktop_sync_runner.dart` (nuevos) | Auth/vault, autorización de workspace y runner. |
| `apps/desktop/lib/widgets/remote_login_screen.dart` (nuevo), `profile_login_screen.dart`, `apps/desktop/lib/app.dart`, `main.dart` | Entrada remota verificable y bloqueo de fallback/provisión insegura. |
| `apps/desktop/lib/services/supabase_config.dart`, `rpc_invoker.dart` | Claves públicas, configuración y transporte validado. |
| `apps/desktop/lib/services/catalog_sync_service.dart` | Pull único y cursor atómico con snapshot. |
| `apps/desktop/test/desktop_auth_service_test.dart`, `desktop_sync_runner_test.dart`, `outbox_contract_matrix_test.dart` (nuevos) | HTTP/vault simulados, cancelación y 13 tipos no soportados. |
| `apps/desktop/test/supabase_config_test.dart`, `sync_transport_test.dart`, `catalog_sync_service_test.dart` | Regresiones de configuración, transporte y catálogo. |
| `apps/desktop/README.md` | Límites reales de Auth, permisos, provisión y pruebas. |
| `apps/mobile/lib/core/config/mobile_config.dart`, `apps/mobile/lib/main.dart` | Allowlist y SDK con almacenamiento seguro. |
| `apps/mobile/lib/core/session/secure_session_storage.dart`, `flutter_secure_store.dart` (nuevos) | Sesión/refresh/PKCE nativos y eliminación de preferencias legacy. |
| `apps/mobile/pubspec.yaml`, `pubspec.lock`, `config/staging.example.json`, `README.md` | Dependencia segura, entorno explícito y limitaciones. |
| `apps/mobile/test/mobile_config_test.dart`, `supabase_initialization_test.dart`, `staging_backend_integration_test.dart`, `secure_session_storage_test.dart` (nuevo) | Configuración/storage, SDK y omisiones reales documentadas. |
| `packages/data_local/lib/src/local_database.dart`, `test/catalog_snapshot_test.dart` | Snapshot fail-closed, atomicidad, mesas por sucursal y rollback. |
| `supabase/staging/lib/staging-env.mjs`, `audit-privileges.mjs`, `verify-api.mjs`, `verify-dashboard.mjs` | Destino explícito, TLS/redirects, resúmenes y filtros correctos. |
| `supabase/staging/lib/dashboard-period.mjs`, `supabase/tests/dashboard_period.test.mjs`, `staging_env.test.mjs` (nuevos) | Constructor comprobable y regresiones herméticas. |
| `supabase/tests/privilege_audit.test.mjs` (nuevo) | Regresiones SQL transaccionales en base local aislada; sin Staging. |
| `supabase/scripts/local-validate.mjs`, `supabase/tests/local_validate.test.mjs` (nuevo) | Reporter TAP explícito, lector estricto de conteos/omisiones/exit y check de resultado ACL. |
| `ESTADO_MAESTRO_PROYECTO.md`, este informe | Dictamen vigente, matriz, evidencias y procedimientos. |
| `docs/transfer-20261216/PAQUETE_PRUEBAS.md`, `PAQUETE_STAGING.md`, `INFORME_FINAL_TRANSFERENCIA.md`, `INFORME_EJECUCION_STAGING_20261216.md` | Correcciones mínimas a autorización, configuración y afirmaciones históricas. |

No se modificaron migraciones 0001–0011, workflows ni código Beta React/Tauri. No hubo commits, merges, pushes, rebase, cambios de rama, reset ni limpieza destructiva.

## E. Pruebas y evidencias

Resumen reproducible de resultados, alcance y dependencias: [execution-summary.json](evidence/pilot-20261216/execution-summary.json). Los subconjuntos no se suman a los totales.

Herramientas locales: Flutter 3.47.7, Dart 3.13.5, Windows. Bash resolvía `node` a v26.4.0; la validación final Node utilizó v24.22.1 ya instalado dentro de Qoder, sin cambiar PATH global ni instalar Node.

| Ejecución | Resultado real | Evidencia |
| --- | --- | --- |
| Desktop: `flutter analyze --no-pub` + `flutter test --no-pub --reporter expanded` | **162/162 aprobadas**, 0 fallos/omisiones, exit 0; análisis sin issues. Ejecución previa: 155 aprobadas; se añadieron 7 regresiones de claves/sesión/sucursales. | `evidence/pilot-20261216/desktop-auth/verified-after-review.log`; anterior `analyze-final.log`, `tests-final.log` |
| Mobile: `flutter pub get --offline`; `flutter analyze --no-pub`; `flutter test --no-pub --reporter expanded` | Resolución offline exit 0; análisis sin issues; **82 aprobadas, 2 omitidas**, exit 0. Las dos requieren Staging real. | `evidence/pilot-20261216/mobile/pub_get_offline.log`, `full_resolved.log` |
| `packages/data_local`: `dart test --reporter expanded` | **47/47 aprobadas**, exit 0. Análisis final previo sin issues. | `evidence/pilot-20261216/catalog/data_local_verified.log`, `data_local_final.log` |
| Desktop focalizado: `flutter test --no-pub --reporter expanded test/catalog_sync_service_test.dart test/outbox_contract_matrix_test.dart` | **23/23 aprobadas**, exit 0; 10 catálogo y 13 no soportadas. Subconjunto, no sumar al total Desktop. | `evidence/pilot-20261216/catalog/desktop_catalog_outbox_final.log` |
| Snapshot focalizado: `dart test --reporter expanded test/catalog_snapshot_test.dart` | **24/24 aprobadas**, exit 0; subconjunto de data_local. | `evidence/pilot-20261216/catalog/catalog_snapshot_final.log` |
| Node 24: `--test --test-reporter=tap supabase/tests/staging_env.test.mjs` | **22/22 aprobadas**, 0 fail/skip, exit 0; incluye rechazo de parámetros host/TLS. | `evidence/pilot-20261216/staging_guard_verified.log` |
| Node 24: `--test --test-reporter=tap supabase/tests/dashboard_period.test.mjs` | **24/24 aprobadas**, 0 fail/skip, exit 0. La ejecución combinada intermedia 44/44 también se conserva; no sumar resultados repetidos. | `evidence/pilot-20261216/dashboard/02-regression-after-fix.log`, `execution.json`; intermedia `node24_final.log` |
| Node 24: `--test --test-reporter=tap supabase/tests/local_validate.test.mjs` | **17/17 aprobadas**, 0 fail/skip, exit 0. TAP LF/CRLF, conteos ausentes/duplicados/malformados y exit retenido. Importar el lector no inicia PostgreSQL. No valida init/ACL ni reaplica migraciones. | `evidence/pilot-20261216/local-validate-parser.log` |
| Node 24: `--test supabase/tests/privilege_audit.test.mjs`, PG 16.16 loopback | **26/26 aprobadas**, 0 fail/skip, exit 0. Base propia `amalfi_priv_audit_1797465795401`; fixtures y roles con rollback. No se reaplicaron 0001–0011. La ejecución intermedia 21/21 no se suma. | `evidence/pilot-20261216/privilege-audit-local-final.log`; intermedia `privilege-audit-local-v2.log` |
| Node 24 `--check` en herramientas JS modificadas; `git diff --check` | Sintaxis y espacios verificados, exit 0; sin diff en migraciones/workflows/Beta. No constituyen ejecución contra BD. | `evidence/pilot-20261216/final-static-check.log`; previo `dashboard/03-syntax-and-diff-check.log` |
| SQL local reciente: `node supabase/scripts/local-validate.mjs validate` | **29/29 oficiales + 8/8 adicionales**, 0 fail/skip, exit 0; PG 16.16, 40 tablas, 0 sin RLS. **Conservado, no repetido.** | `evidence/local-validation-20261216125700/summary.json`; `evidence/transfer-20261216/19_continuidad_20261216/19_local_validate.log` |
| SQL Staging histórico autorizado | 29/29 oficiales y 8/8 adicionales tras corregir comprobación específica de plataforma; no ejecutado en este cierre. | `evidence/staging-20261216/`, informe histórico de transferencia |
| Preview Mobile sin credenciales: `flutter run -d web-server --no-pub --web-hostname 127.0.0.1 --web-port 5178` con defines vacíos | No disponible: primer intento falló por dependencia no resuelta; tras resolver offline no alcanzó readiness en 300 s. Se detuvo únicamente el proceso propio. **Sin prueba en navegador ni dispositivo.** | `evidence/pilot-20261216/ui/mobile_web_server.log`, `mobile_web_server_v2.log` |

Comando Node 24 utilizado desde Git Bash:

```sh
ELECTRON_RUN_AS_NODE=1 "C:/Users/USUARIO/AppData/Local/Programs/Qoder/Qoder.exe" \
  --test --test-reporter=tap \
  "supabase/tests/staging_env.test.mjs"
```

Ejecutar desde la raíz del repositorio. El arnés `local-validate.mjs` fuerza TAP y tiene 17 regresiones aprobadas del lector de resultados; su init/ACL y ejecución integral conservan validación pendiente. La auditoría sí se ejecutó en PostgreSQL local con fixtures sintéticos; **no se volvió a ejecutar contra Staging**. Sus pruebas requieren `AMALFI_AUDIT_TEST_DATABASE` con prefijo aislado, puerto loopback y `PGPASSWORD` inyectado desde la credencial local generada previamente, sin imprimirla ni leer `.env` heredado.

### Fallos y omisiones conservados

- Auditoría local inicial: error SQL 42809 por evaluar `has_sequence_privilege` sobre una tabla antes del filtro. Se preserva `privilege-audit-local.log`; CASE corrigió el orden efectivo y las regresiones finales pasan 26/26.
- Dashboard antes del arreglo: 24/24 fallidas; después 24/24 aprobadas. `dashboard/execution.json` registra comandos, runtime y alcance.
- Dos ejecuciones data_local fallaron por tipos inferidos en fixtures de regresión (String en lista de mapas y mapa de distinto tipo genérico). Se corrigieron fixtures, no se eliminaron pruebas: la suite final pasa 47/47. Logs `data_local_test.log` y `data_local_final.log` se conservan.
- Mobile inicialmente tuvo errores por dependencia no resuelta, incluida compilación de widget. `analyze.log`, `test.log` y logs intermedios permanecen; la resolución offline y ejecución final los superan, no los ocultan.
- Las dos pruebas Mobile Staging siguen omitidas. MockClient, vault falso, HTTP loopback y SDK con transporte simulado no son integración real.
- La suite histórica 6/29 y diagnóstico 26/29 no son el resultado del checkout actual; tampoco una suite SQL verde implica ausencia de otros defectos.
- No se repitieron paquetes sin cambios ni suites SQL recientes válidas. No existe comprobación física del vault Windows, Keystore/Keychain, impresora o instalación.

## F. Integraciones y contratos

**Servicios reales comprobados en esta ejecución:** ninguno remoto. Se verificaron código, pruebas herméticas, HTTP loopback y evidencia SQL reciente existente. No había variables seguras de Staging suministradas al proceso; solo se comprobaron booleanos de presencia, sin leer archivos heredados ni secretos. Producción no fue usada.

Pendientes: login/refresh/logout real Desktop y Mobile, JWT/RLS/PostgREST real, `verify-api.mjs`, `verify-dashboard.mjs`, snapshot con API real, reenvíos/recuperación Outbox y validación de roles/sucursales con cuentas sintéticas. Las RLS vigentes exigen `settings.read` para ciertas lecturas de roles/permisos/sucursales; una cuenta que no pueda leerlas queda bloqueada, no recibe privilegios locales compensatorios.

### Inventario completo de Outbox: 15 tipos reales

Origen: siete tipos en `packages/data_local/lib/src/local_database.dart` y ocho en `packages/data_local/lib/src/venue_operations.dart`. Estado transportado: 2 contratos implementados unitariamente, 13 rechazados antes de red. La clave local de idempotencia no resuelve por sí sola IDs/payloads incompatibles.

| Tipo local / importancia | RPC y permiso remoto existente | Estado / siguiente acción |
| --- | --- | --- |
| `configure_local_workspace` / configuración crítica | Sin contrato publicado correspondiente | PENDIENTE; decidir provisión con IDs canónicos, nunca enviar bootstrap local como alta remota. |
| `create_local_product` / catálogo | Sin contrato publicado correspondiente | PENDIENTE; decidir autoridad del catálogo y flujo autorizado de administración. |
| `record_cash_movement` / caja crítica | Sin contrato publicado correspondiente | PENDIENTE; definir contrato y conciliación, sin éxito ficticio. |
| `open_cash_session` / caja crítica | `rpc_open_cash_session`, `cash.manage` | PENDIENTE; RPC genera session ID distinto del local. Reconciliar antes de ventas/cierre. |
| `close_cash_session` / caja crítica | `rpc_close_cash_session`, `cash.v1`, `cash.manage` | IMPLEMENTADO SIN VALIDACIÓN REAL; adapta counted_usd_minor a closing_minor.usd_minor, recibo exige mismo session ID. Depende de apertura canónica. |
| `confirm_sale` / venta crítica | `rpc_confirm_sale`, `sale.v1`, `sales.create` | IMPLEMENTADO SIN VALIDACIÓN REAL; mismo sale ID y recibo correlacionado. Depende de catálogo/terminal/caja válidos. |
| `adjust_inventory` / stock crítico | `rpc_adjust_inventory`, `inventory.manage` | PARCIAL; cantidad/entidad requieren reconciliar. El defecto B6 fue reproducido localmente y el candidato pasó 46/46 pruebas; falta migración autorizada y validación Staging. |
| `upsert_dining_table` / configuración salón | Sin contrato publicado correspondiente | PENDIENTE; decidir autoridad local/remota de definición de mesas. |
| `open_dining_session` / salón crítico | `rpc_open_dining_session`, `tables.manage` | PENDIENTE; reconciliar session ID generado por servidor. |
| `add_dining_session_item` / salón crítico | `rpc_add_dining_item`, `tables.manage` | PENDIENTE; nombres/payload y item ID difieren. |
| `remove_dining_session_item` / salón crítico | Sin contrato publicado correspondiente | PENDIENTE; definir eliminación autorizada/stock y reintentos. |
| `generate_local_precuenta` / documento local | Sin contrato publicado correspondiente | PENDIENTE de decisión: puede ser artefacto local, no un recibo comercial remoto ficticio. |
| `close_empty_dining_session` / liberación mesa | Sin contrato publicado correspondiente | PENDIENTE; decidir estado local/remoto y conciliación. |
| `send_production_order` / producción crítica | `rpc_send_production`, `production.send` | PENDIENTE; nombre/payload y order ID generado por servidor difieren. |
| `update_production_order` / producción crítica | `rpc_update_production_status`, `production.update` | PENDIENTE; solo correlacionable tras mapear la orden previa y adaptar contrato. |

No se añadieron RPC ni cambios comerciales. `OPERATION_UNSUPPORTED` es terminal/permanente y conserva el fallo; no fabricar recibos ni marcar SYNCED. Para cada contrato pendiente se necesitan decisión del propietario, pruebas de permiso y sucursal, duplicado idéntico, reenvío tras timeout, reinicio, recibo incorrecto y conflicto retenido. El runner remoto exige actualmente `sales.create` para ejecutar el envío global; no se ha validado su adecuación a roles de caja sin ventas.

La evidencia local cubre transacciones de ventas/stock/caja/salón/producción y recibos estrictos. No acredita todavía conciliación comercial integral, montos/tasas exactos en el local ni operación multi-terminal real.

## G. Builds y artefactos

No se generaron builds nuevos ni se sobrescribió ningún artefacto. Faltan clave pública Staging segura, provisión real, instalación limpia y autorización para reemplazar paquetes existentes. Un APK sin esos defines no demuestra configuración correcta del piloto.

Versiones declaradas actuales: Desktop `1.0.0+1`, Mobile `1.0.0+1`. No se atribuyen automáticamente a los binarios históricos. Inventario con tamaño, fecha y hash: [artifacts.json](evidence/pilot-20261216/artifacts.json).

| Artefacto conservado | Bytes / modificación UTC | SHA-256 |
| --- | --- | --- |
| `apps/desktop/build/windows/x64/runner/Release/amalfi_pos_desktop.exe` | 61 952 / 2026-12-08T22:58:42.849Z | `b75bfe6016f57c3d2a308157d2766b87b1c1e05883e739cc457069df71c68fef` |
| `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk` | 195 406 772 / 2026-12-08T23:02:03.257Z | `f4977b4a7a0dd70bf9012a92c594eb83807a5a5b1b69767bdc75fc0793634b6e` |
| `apps/beta/src-tauri/target/release/bundle/msi/POS Nativo Beta_1.0.0_x64_en-US.msi` | 2 461 696 / 2026-11-20T22:40:43.796Z | `1e4dc4b31d0e5851e9563bb8008f48f50ef46b19b7919dbad87dc0b1e10766a8` |

El EXE necesita `data/` y DLLs de su release; no es instalador completo. El APK es debug histórico, sin instalación física acreditada. El MSI corresponde a Beta React/Tauri, no a Flutter Desktop. Hay contradicción entre fechas/tamaños actuales y afirmaciones históricas de compilación del 16-dic; no se resuelve inventando procedencia.

**CI:** `ci.yml` define paquetes, Desktop Windows, Mobile y backend. `build-windows.yml` empaqueta Beta. No se modificaron workflows ni se consultaron/ejecutaron Actions: sin run ID, log o evidencia remota. Los builds CI actuales sin defines Staging tampoco demostrarían integración configurada.

## H. Seguridad

- **Producción:** fuera de alcance completo; sin conexiones, consultas, uso de credenciales, migraciones, cambios o despliegues. Su host en allowlists sirve solo como validación estática.
- **Staging:** único destino remoto admisible, ref `qkvwvaykkblpgzabvtkx`; SQL restringido al pooler documentado `aws-2-us-east-1.pooler.supabase.com`, puertos 5432/6543, base postgres y usuario del ref. TLS estricto con CA; sin fallback inseguro. No hubo ejecución remota en este cierre.
- **Credenciales:** no se leyó `.env` heredado ni ZIP; no se imprimieron secretos, se copiaron a informes ni se introdujeron en código. Solo fixtures sintéticos en pruebas. La rotación requiere evidencia del propietario.
- **Auth:** claves secretas/service_role no admitidas por clientes. La inspección de estructura de JWT anon no verifica criptográficamente su firma; la autenticidad/pertenencia de claves y tokens corresponde al servidor. PIN/demo se mantienen explícitamente locales, no equivalentes a Supabase.
- **Persistencia:** sesión y refresh en vault/secure storage, no nuevos JWT en SQLite/SharedPreferences/logs. Migración legacy Windows preservada; solo se borra la copia antigua después de verificar almacenamiento seguro. Disponibilidad física y comportamiento tras reinstalación siguen pendientes.
- **RLS/RBAC:** las 40 tablas RLS y suites SQL son evidencia de controles existentes, no de cobertura universal. Hallazgo de conflicto de inventario pendiente. La auditoría corregida verifica firmas y permisos efectivos/defaults implícitos con 26 regresiones SQL locales. Esto no acredita nuevamente el estado de Staging PostgreSQL 17 ni elimina el riesgo administrativo de `supabase_admin`; requiere ejecución remota autorizada y vigilancia continua.

### Procedimiento de rotación pendiente — propietario

1. Identificar en su consola segura la credencial DB de Producción expuesta y la de Staging previamente compartida, sin recuperar valores del ZIP ni enviarlos al chat.
2. Inventariar consumidores autorizados y ventana de cambio; rotar desde el mecanismo oficial bajo control del propietario. Este informe no ejecuta esa acción.
3. Actualizar cada consumidor por gestor de secretos/entorno local protegido; no archivos versionados. Invalidar copias compartidas por procedimientos autorizados, conservando la evidencia necesaria sin redistribuir secretos.
4. Verificar acceso de consumidores y rechazo de credencial antigua desde el entorno autorizado del propietario, no mediante pruebas de Producción del asistente.
5. Registrar fecha, proyecto, tipo de credencial, responsable, consumidores actualizados y resultado; **sin valores ni cadenas de conexión**. Revisar actividad sospechosa según procedimiento de seguridad.

### Cambio backend eventualmente imprescindible — propuesta, no aplicado

Justificación: B6 reside en funciones SQL ya aplicadas; un guard del cliente no protege a otros clientes. Si la revisión/reproducción autorizada confirma el defecto, una migración nueva debe exigir permiso y alcance de clave/operación existente **antes de cualquier escritura de conflicto**, manteniendo contratos y denegaciones sin metadatos.

Impacto: sustitución puntual de funciones afectadas y regresiones para perfil sin permiso, terminal inexistente/revocado, replay entre sucursales y recibo existente inmutable. No reconstruir 0001–0011 ni borrar datos. Primero validar en base local desechable y Staging autorizado. Reversión: conservar definiciones anteriores y backup verificado; revertir funciones bajo aprobación, entendiendo que reinstala el riesgo y obliga a suspender la función. Propietario y responsable backend deben aprobar alcance, pruebas y ventana; **no se creó ni aplicó esta migración**.

## I. Preparación para el local

Por ahora solo son admisibles ensayos técnicos locales aislados con datos sintéticos; no iniciar un piloto comercial, cobros reales ni operaciones remotas de escritura sin aprobación específica.

### Instalación y validación, cuando se desbloquee

1. Seleccionar Windows limpio y Android físico; registrar SO, arquitectura, modelo, red, fecha y responsable. Usar usuario de prueba y workspace/base aislados; no abrir SQLite ni ventas históricas del local.
2. Obtener configuración pública Staging y cuentas sintéticas por mecanismo seguro. Confirmar ref/host y bloqueo de config ausente, parcial o desconocida. Nunca reutilizar la contraseña de Producción.
3. Preparar build nuevo con defines explícitos Staging; preservar original y registrar revisión más diff, comando, herramientas, hash, tamaño y configuración no secreta. No empaquetar vault, SQLite, `.env` ni logs sensibles.
4. Windows: distribuir release completo/instalador Flutter validado, no MSI Beta ni EXE suelto. Android: registrar firma/build y permisos, instalar paquete Staging correspondiente. No sobrescribir paquetes existentes sin autorización.
5. Comprobar login incorrecto/correcto, empresa/perfil inactivos, roles limitados, sucursales permitidas/denegadas, restore, refresh, logout y pérdida de red. Inspeccionar storage/logs sin extraer JWT. Confirmar que sesión no renovable y vault fallido bloquean acceso.
6. Provisionar IDs canónicos de organización/sucursal/perfil/terminal/almacén/caja por flujo aprobado. No usar el asistente local para inventar una vinculación remota. Verificar recursos y permisos RLS sin ampliar grants.
7. Catálogo: pull válido, pull simultáneo, snapshot inválido y fallo de cursor; catálogo/cursor anterior deben preservarse. Cambiar precios/tasas sintéticos solo con autorización y comprobar exactitud de importes.
8. Una vez definidos contratos: apertura de caja, venta, reintento, cierre y conciliación; luego salón/stock/producción según alcance autorizado. Comprobar IDs, una aplicación por clave, conflictos retenidos, reinicio y recibos inválidos. Capturar evidencia sin datos reales.
9. Mobile: limitar a perfil/roles/sucursales y módulos gerenciales realmente disponibles. No ofrecer menú cliente, tablets, pedidos ni emparejamiento.
10. Aceptación firmada por propietario y QA, con cero bloqueos críticos, restricciones documentadas y plan de soporte. Un build o test verde no reemplaza esta aceptación.

### Hardware y operación

- Impresora: modelo/driver/interfaz, ticket legible, moneda/importes, acentos, ancho, corte, papel agotado y desconexión; reimpresión no debe duplicar venta.
- Lector: modelo, modo HID/puerto, foco, códigos válidos/unknown, repetición y desconexión; no aceptar productos inexistentes.
- Cajón: interfaz/apertura manual aprobada, relación con impresora, permisos y registro; no prometer apertura automática no implementada.
- Red/energía: caída y recuperación controladas en equipo de prueba, reinicio con Outbox retenida, doble terminal y reloj. No desconectar infraestructura del local ni experimentar con operaciones reales.
- Formación: distinguir local/demo/remoto, errores permanentes/reintentables, conflicto y SYNCED; no cambiar precios o permisos para hacer pasar una prueba.

### Contingencia y recuperación

Ante pérdida de autorización, datos inconsistentes, seguridad o recibos incorrectos: suspender ensayos/ventas, preservar Outbox y evidencia, no forzar SYNCED ni borrar la base. Escalar a responsable técnico/propietario; usar solo el procedimiento manual de negocio ya aprobado, sin inventar un modo comercial offline.

Antes de una actualización, obtener backup consistente de SQLite con la app cerrada o mecanismo SQLite validado, protegerlo y conservar el original. Probar restauración en directorio/base desechable; no reemplazar producción/local histórico. Los exports públicos históricos no demuestran backup integral ni restauración de Auth/Storage/configuración. Rollback de app/base o cambios remotos exige aprobación, compatibilidad de esquema y procedimiento probado. Recuperar conexión con autorización vigente, verificar cada recibo y conciliar totales; no reinsertar operaciones a mano.

## J. Riesgos residuales

| Criticidad | Riesgo | Consecuencia / mitigación pendiente |
| --- | --- | --- |
| P0 crítico | Credencial de Producción expuesta sin evidencia de rotación | Riesgo externo aunque no se use; rotación/evidencia por propietario. |
| P0 crítico | Posible ruta de conflicto SQL antes de permiso/alcance | Integridad y metadatos; revisión y regresión backend, cambio autorizado si procede. |
| P0 crítico | Auth/RLS real y storage nativo no probados | No acreditar identidad/permisos en operación; integración con cuentas sintéticas y dispositivos. |
| P0 crítico | Instalación limpia sin provisión canónica | No puede operar remotamente de forma segura; implementar/validar flujo aprobado. |
| P0 crítico | Apertura y ciclo caja/venta no integrados | Cierre/ventas con IDs incompatibles y falta de conciliación; contratos y pruebas extremo a extremo. |
| P1 alto | 13 tipos Outbox sin contrato | Salón, stock y producción remotos no habilitados; conservar errores y definir alcance. |
| P1 alto | Defaults de supabase_admin y auditoría corregida sin ejecución Staging | Regresiones locales 26/26 verificadas; falta comprobar el estado real PostgreSQL 17 y mantener control preventivo. |
| P1 alto | Sin build actual/instalación/hardware/backup restaurado | No asegurar entrega operativa ni recuperación; aceptación física y restauración aislada. |
| P1 alto | Auth revalida por RPC, gate/runner y roles limitados sin ensayo nativo | Puede interrumpir UI o bloquear roles legítimos; validar UX y matriz real antes de habilitar. |
| P2 medio | CI sin run actual y procedencia parcial de logs/builds históricos | Evidencia no transferible automáticamente; ejecución autorizada y manifiesto reproducible. |
| P2 medio | Dashboard usa día UTC | Confirmar zona comercial del local con propietario; no cambiar contrato temporal sin decisión. |

No se aceptó tácitamente ningún riesgo crítico ni se rebajó su clasificación para declarar el piloto preparado.

## K. Pendientes y dependencias

| Acción concreta | Responsable / dependencia | Estado |
| --- | --- | --- |
| Rotar credenciales expuestas y documentar sin valores | Propietario / seguridad | REQUIERE AUTORIZACIÓN Y EVIDENCIA |
| Facilitar claves públicas/cuentas/IDs sintéticos por canal seguro | Propietario Staging | BLOQUEADO POR DEPENDENCIA EXTERNA |
| Resolver ruta de conflicto de inventario | Backend + autorización SQL/migración si procede | REPRODUCCIÓN LOCAL COMPLETADA 46/46; candidato sin aplicar; pendiente revisión/aprobación y migración |
| Verificar grants efectivos por firma y defaults implícitos | Backend/QA | COMPLETADO LOCALMENTE: 26/26; Staging pendiente de autorización/configuración |
| Aprovisionamiento Desktop con IDs/permisos canónicos | Propietario + backend/Desktop | REQUIERE DECISIÓN DE CONTRATO |
| Reconciliar las 13 operaciones y priorizar ciclo caja/venta | Propietario comercial + backend/Desktop | REQUIERE DECISIÓN DE CONTRATO |
| Auth/API/dashboard/sync reales, incluida matriz sucursal/roles | QA + configuración segura; aprobar escrituras sintéticas | BLOQUEADO POR DEPENDENCIA EXTERNA |
| Confirmar zona horaria comercial y módulos gerenciales disponibles | Propietario | PENDIENTE; no ampliar Mobile a clientes |
| Build nuevo Staging, firma/instalador Flutter, Windows/Android limpio | Release/QA + configuración/dispositivos; preservar artefactos | BLOQUEADO POR DEPENDENCIA EXTERNA |
| Periféricos, recuperación y formación | Responsable del local + QA | BLOQUEADO POR DEPENDENCIA EXTERNA |
| Ejecutar CI y registrar run/log/revisión | Propietario repo; no push sin autorización | REQUIERE AUTORIZACIÓN |
| Validar init/ACL y ejecución integral del arnés | QA/backend en entorno autorizado | PENDIENTE; lector TAP 17/17 y auditoría SQL 26/26 ya verificados por separado |

Las correcciones locales independientes descritas están implementadas; los pendientes restantes requieren configuración/evidencia externa, dispositivos o decisiones/autorizaciones de backend y operación. No se dejan implementaciones remotas a medias ni se eluden esas dependencias con mocks.

## L. Veredicto final

**NO PREPARADO.** Existen bloqueos críticos de seguridad, identidad real, aprovisionamiento, ciclo comercial e instalación que impiden iniciar el piloto. Se entregan correcciones locales, regresiones y procedimientos verificables; no una autorización de operación en el establecimiento.

Para cambiar el veredicto se requiere evidencia de rotación, cierre del hallazgo SQL, Auth/RLS/storage real, provisión canónica, ciclo caja/venta con recibos/idempotencia/conciliación, build Staging instalado y aceptación Windows/Android/hardware/recuperación según el alcance aprobado. Producción permanece fuera de este proceso.
