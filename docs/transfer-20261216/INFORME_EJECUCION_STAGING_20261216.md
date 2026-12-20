# Informe de ejecución en Staging — Café Amalfi POS

Evidencia histórica de una ejecución autorizada distinta del cierre de piloto.
No implica autorización nueva ni validación API/Auth o de dispositivos. El
estado vigente está en [../PILOTO_CIERRE_TECNICO.md](../PILOTO_CIERRE_TECNICO.md).

Fecha: 16 de diciembre de 2026
Autorización: expresa del propietario («ejecuta el plan de staging»).
Destino: `cafe-amalfi-staging` (`qkvwvaykkblpgzabvtkx`), vía pooler
`aws-2-us-east-1.pooler.supabase.com:5432`, usuario `postgres.<ref>`.
Producción (`sqgjtcfjkoolpcoyyqph`) y el tercer proyecto no fueron tocados.
Las credenciales usadas no se escribieron en el repositorio ni en las
evidencias.

Evidencia: `docs/evidence/staging-20261216/`.

---

## 1. Estado inicial encontrado

| Aspecto | Antes |
|---|---|
| Migraciones aplicadas | 0001–0006 (6/11); faltaban 0007–0011 |
| `profiles.all_branches` | No existía |
| `app.branch_allowed` | Semántica antigua fail-open (sin filas en `profile_branches` → todas las sucursales) |
| Recibos de sync | Sin `branch_id`; `lookup_receipt(uuid,text)` antiguo; RLS solo por organización |
| Unicidad `sale_number` | Sin índice `uq_sales_org_sale_number` |
| Whitelist de ejecución | `anon` ejecutaba las 20 funciones de `public`; `authenticated` ejecutaba 17 funciones de `app` |
| Default privileges `postgres` en `public` | Funciones: `anon=X, authenticated=X`; tablas: `anon=rxtm, authenticated=rxtm` |
| Datos | Fase dashboard cargada (5 ventas, 5 pagos, 1 caja, 2 movimientos, 2 comandas, 2 auditoría); 7 perfiles, 7 `auth.users` |

## 2. Respaldo

- `pg_dump` 16.16 no es compatible con el servidor PostgreSQL 17.12
  (`aborting because of server version mismatch`); no se forzó.
- Respaldo lógico de datos de las 40 tablas `public` exportado a JSON con
  `psql` en `C:/Users/Acer/AppData/Local/Temp/amalfi-staging-backup/public-data-before-0007/`
  (40/40 tablas, 149 KB, fuera del repositorio).
- El esquema previo es reconstruible con las migraciones 0001–0006 versionadas
  en el repositorio; se registró además el estado de migraciones y objetos.

## 3. Migraciones aplicadas

Se aplicaron con `psql --single-transaction -v ON_ERROR_STOP=1` en orden y se
registraron en `supabase_migrations.schema_migrations` (no había Supabase CLI
instalada):

| Orden | Migración | Resultado |
|---|---|---|
| 7 | `20261213090000_0007_branch_scope.sql` | OK |
| 8 | `20261213090100_0008_authz_helpers.sql` | OK |
| 9 | `20261213090200_0009_rpc_branch_checks.sql` | OK |
| 10 | `20261213090300_0010_internal_helpers.sql` | OK |
| 11 | `20261213090400_0011_privileges.sql` | OK |

Log: `01_apply_0007_0011.log`.

## 4. Verificación posterior a migraciones

Log: `02_post_migration_verify.log`.

- Historial: **11** migraciones (`20261126090000` … `20261213090400`).
- Objetos clave presentes: `profiles.all_branches`, `sync_operations.branch_id`,
  `sync_receipts.branch_id`, `app.operation_branch`,
  `app.receipt_branch_allowed`, `app.lookup_receipt(uuid,text,uuid)` (la de 2
  argumentos ya no existe), `uq_sales_org_sale_number`, wrappers
  `app.rpc_*_internal`, `resolve_device` fija `device_branch_id`,
  `rpc_adjust_inventory` valida terminal.
- Whitelist: `app` → 5 funciones para `authenticated`, 0 para `anon`;
  `public` → 13 RPC para `authenticated`, 7 para `anon`.
- Default privileges de `postgres`: global de funciones sin `PUBLIC`; en
  `public` funciones solo `postgres` y `service_role`; tablas `anon` sin
  privilegios, `authenticated` solo `rxtm` (SELECT/REFERENCES/TRIGGER/MAINTAIN),
  sin escritura.
- Perfiles: `Admin Demo` y `Admin Ajena` con `all_branches=true`; cajero,
  cocina, mesonero, gerente lectura y restringido con `false` y sus filas en
  `profile_branches`.
- RLS: 40 tablas, 0 sin RLS; políticas `sync_*_select` con `branch_id is not
  null` y `app.branch_allowed`.

### Sondas de privilegios y `supabase_admin`

Log: `03_grants_probe.log`.

- Función y tabla sonda creadas por `postgres` dentro de una transacción con
  rollback: `PUBLIC`, `anon` y `authenticated` **no** pueden ejecutar la
  función; `anon` **no** puede leer la tabla; `authenticated` sí puede leer
  (RLS) pero no insertar. Correcto.
- `set role supabase_admin` → `permission denied` (`postgres` no es miembro).
- Default privileges de `supabase_admin` en `public`: funciones
  `postgres=X, anon=X, authenticated=X, service_role=X`; tablas
  `postgres=arwdDxtm, anon=arwdDxtm, authenticated=arwdDxtm, service_role=arwdDxtm`;
  secuencias `anon=rwU`. No son alterables por `postgres`.
  **Riesgo residual confirmado:** cualquier objeto nuevo creado por
  `supabase_admin` en `public` nace con privilegios amplios para `anon` y
  `authenticated`; requiere revokes explícitos en migración nueva o control
  operativo. Los objetos creados por `postgres` (ruta normal de migraciones y
  SQL Editor) quedan correctos.

## 5. Reset a fase backend

- Ejecutado `supabase/staging/00_reset_tx.sql` en transacción
  (`RESET_OK`).
- Conteos tras reset: ventas 0, pagos 0, caja 0, movimientos de caja 0,
  movimientos de inventario 0, comandas 0, ítems de comanda 0, auditoría 0,
  sesiones de salón 0, terminales 0; perfiles 7, `auth.users` 7, roles 14,
  productos 5.

Log: `04_reset_synthetic.log`.

## 6. Suites de backend contra Staging

| Suite | Comando | Resultado | Exit | Log |
|---|---|---|---|---|
| Oficial | `node --test backend.test.mjs` con `DATABASE_URL` de Staging | **29/29**, 0 fallos, 0 omitidas | 0 | `05_official_suite_staging.log` |
| Adicional (1.ª corrida) | `node --test backend.additional.test.mjs` | 7/8; falla test 6 (matriz local) | 1 | `06_additional_suite_staging.log` |
| Adicional (2.ª corrida) | idem tras ajustar test 6 | **8/8**, 0 fallos | 0 | `07_additional_suite_staging_v2.log` |

### Ajuste del test 6 (H6/H7)

El test 6 estaba escrito para la matriz local: esperaba `service_role` con 0
grants de tabla y ausencia de `supabase_admin`. En Supabase ambos son ciertos
por diseño (280 grants de tabla = 40 tablas × 7 privilegios; `supabase_admin`
existe como superusuario). Se hizo consciente de plataforma:

- Si existe `supabase_admin` (Supabase): exige `service_role` con grants de
  tabla, y `supabase_admin` con `rolsuper` y `rolbypassrls`.
- Si no existe (PostgreSQL local): mantiene `service_role` con 0 grants de
  tabla.
- En ambas plataformas exige `anon` sin grants de tabla y `authenticated` sin
  privilegios de escritura directa (`INSERT/UPDATE/DELETE/TRUNCATE`) en
  `public`.

No se debilitó ninguna comprobación de seguridad; se distinguió la diferencia
de plataforma. Revalidación local tras el cambio: 29/29 + 8/8
(`docs/evidence/transfer-20261216/18_local_validate_after_staging_fix/`).

## 7. Recarga de datos sintéticos y contrato del dashboard

- `02_synthetic_tx.sql` aplicado en transacción: `SYNTHETIC_OK`.
- Conteos: 5 ventas, 6 `sale_items`, 5 pagos, 1 sesión de caja, 2 movimientos
  de caja, 2 movimientos de inventario, 2 comandas, 2 ítems de comanda,
  2 auditoría, 1 sesión de salón, 2 terminales.

Log: `08_reload_synthetic.log`.

Verificación SQL equivalente al contrato del dashboard (log
`09_dashboard_contract_sql.log`):

- Ventas `paid` del día UTC agrupadas por moneda: USD, 4 ventas, 2050 menor.
- Ventas anuladas: 1.
- Por sucursal: A1 3 pagadas + 1 anulada; A2 1 pagada.
- Comandas con líneas: 2 (BAR PENDING 1 línea; KITCHEN PREPARING 1 línea).
- Caja 1 sesión / 2 movimientos; inventario 2 movimientos; auditoría 2.
- Paginación estable `order by id asc` con `limit/offset` verificada.

**Pendiente de credenciales de API:** `verify-api.mjs` y `verify-dashboard.mjs`
requieren `.env.supabase.test` en la raíz del worktree con `SUPABASE_URL`,
`SUPABASE_PROJECT_REF`, `DATABASE_URL`, `SUPABASE_ANON_KEY`,
`SUPABASE_SERVICE_ROLE_KEY` y `STAGING_USER_PASSWORD`; no estaban disponibles
en esta máquina (solo se proporcionó la cadena de base de datos). Las 2 pruebas
Mobile de integración Staging requieren el mismo entorno. La verificación
HTTP/GoTrue/PostgREST queda pendiente de esas claves; la capa RLS/RPC ya quedó
cubierta por las suites 29/29 + 8/8.

## 8. Estado final de Staging

Log: `10_final_state.log`.

| Métrica | Valor |
|---|---|
| Migraciones | 11 |
| Tablas `public` / sin RLS | 40 / 0 |
| Perfiles / `auth.users` | 7 / 7 |
| Ventas / pagos | 5 / 5 |
| Caja / movimientos inventario / comandas / auditoría | 1 / 2 / 2 / 2 |
| Funciones `public` ejecutables por `anon` / `authenticated` | 7 / 13 |
| Funciones `app` ejecutables por `authenticated` | 5 |
| Residuos de sondas (`amalfi_probe%`) | 0 |

## 9. Archivos modificados en esta ejecución

- `supabase/tests/backend.additional.test.mjs` (test 6 consciente de plataforma).
- `supabase/staging/00_reset_tx.sql` (comentario de cabecera: 29+8 pruebas).
- `supabase/staging/README.md` (nota del pooler `:5432` verificada).
- `docs/transfer-20261216/INFORME_FINAL_TRANSFERENCIA.md`,
  `PAQUETE_STAGING.md`, `PAQUETE_PRUEBAS.md` (actualización de estado).
- Nuevo: `docs/evidence/staging-20261216/` (01–10) y este informe.

Sin commits ni push. No se tocó Producción.

## 10. Recomendaciones

1. Rotar la contraseña de base de datos de Staging (fue compartida en el chat)
   y actualizar `.env.supabase.test`.
2. Completar `verify-api.mjs`, `verify-dashboard.mjs` y las pruebas Mobile de
   integración cuando estén las claves de API.
3. Definir control para objetos creados por `supabase_admin` en `public`
   (revokes explícitos o revisión periódica de `pg_default_acl`/grants).
4. Si se usa `supabase db push` en el futuro, las versiones 0007–0011 ya están
   registradas en `supabase_migrations.schema_migrations`; no se reaplicarán.
