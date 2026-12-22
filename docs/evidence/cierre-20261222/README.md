# Cierre técnico B1–B4 — evidencia 2026-12-22

Destino remoto autorizado: Staging `qkvwvaykkblpgzabvtkx` (TLS estricto, pooler
`aws-2-us-east-1.pooler.supabase.com`). Producción
`sqgjtcfjkoolpcoyyqph` y el tercer proyecto no fueron contactados. No se
imprimieron ni versionaron secretos.

## Migraciones aplicadas en Staging

- `20261221090000 / 0013_privilege_defaults`: revoca privilegios por defecto de
  `authenticated` y deja solo `SELECT` por defecto para `postgres` en `public`.
- `20261221091000 / 0014_client_ids_correlation`: acepta IDs de cliente
  opcionales en apertura de caja/mesa, alta de línea y envío a producción, con
  conflictos controlados y comportamiento previo cuando se omiten.

## Resultados

| Archivo | Comando / alcance | Resultado |
|---|---|---|
| `staging-official.log` | `node --test backend.test.mjs` contra Staging tras reset a fase backend | 30/30, 0 fail/skip |
| `staging-additional.log` | `node --test backend.additional.test.mjs` contra Staging | 8/8, 0 fail/skip |
| `staging-audit.log` | `node supabase/staging/audit-privileges.mjs` contra Staging | 10 PASS, 1 WARN (`supabase_admin`), 0 FAIL |
| `desktop-test.log` | `flutter test --no-pub --reporter expanded` en `apps/desktop` | 163/163 aprobadas |
| `desktop-analyze.log` | `flutter analyze --no-pub` en `apps/desktop` | Sin issues |
| `mobile-analyze.log` | `flutter analyze --no-pub` en `apps/mobile` | Sin issues |
| `data-local-test.log` | `dart test --reporter expanded` en `packages/data_local` | 47/47 aprobadas |
| `core-sync-test.log` | `dart test --reporter expanded` en `packages/core_sync` | 14/14 aprobadas |
| `node-hermetic-tests.log` | `node --test dashboard_period.test.mjs local_validate.test.mjs staging_env.test.mjs` | 63/63 aprobadas |

Validación local integral (PostgreSQL 16.16, base nueva con bootstrap +
migraciones 0001–0014 + seed): `docs/evidence/local-validation-20261222021150/`
con `"ok": true`, 40 tablas y 0 sin RLS, 30/30 oficiales y 8/8 adicionales.

## Límites vigentes

- B3: falta smoke RPC autenticado real de `inventory.v1` en Staging.
- B5: faltan IDs canónicos autorizados y vinculación de terminal.
- B6: rotación formal de credenciales es acción del propietario.
- B7: faltan pruebas físicas Windows/Android e impresora.
- B8: faltan CI remoto, builds nuevos, manifiesto y aceptación final.
- `STAGING_USER_PASSWORD` sigue siendo placeholder; no se ejecutaron los smokes
  Auth/API reales. El veredicto permanece **NO PREPARADO**.
