# Autorización y seguridad

Estado: **implementado en PostgreSQL** (`20261126090100_0002_authz_rls.sql`,
endurecido por 0006–0011 y RPC `SECURITY DEFINER`), verificado localmente en
PostgreSQL 16.16 el 16 de diciembre de 2026 por las 29 pruebas de
`supabase/tests/backend.test.mjs` y las 8 pruebas adicionales de
`supabase/tests/backend.additional.test.mjs`. No depende de la interfaz: una
tablet o un cliente no obtienen permisos por cambiar una opción en Flutter.

## 1. Modelo

| Contexto | Identidad | Alcance | Escritura |
| --- | --- | --- | --- |
| Personal POS/gerencia | `auth.uid()` → `profiles` activo | Organización y sucursales del perfil | Solo RPC autorizadas |
| Tablet de cliente | `customer_device_sessions.token_hash` | Organización, sucursal y mesa vinculadas | Solo RPC de tablet |
| Anónimo sin pairing | Ninguna | Ninguna tabla | Ninguna RPC de personal |
| `service_role` | Fuera de la app | Total | Uso administrativo, nunca en Flutter/repositorio |

No existe `isAdmin`, `userRole` ni `appMode` como fuente de autorización. El
servidor recalcula permisos en cada llamada.

## 2. Helpers `app.*`

| Función | Uso |
| --- | --- |
| `current_profile_id()` | `auth.uid()` con perfil activo y no borrado |
| `current_organization_id()` | Organización del perfil |
| `has_permission_in(org, code)` | Permiso efectivo vía `profile_roles` → `role_permissions` |
| `has_permission(code)` | Permiso en la organización actual |
| `branch_allowed(org, branch)` | `org.read`, organización activa y (`all_branches=true` o sucursal listada en `profile_branches`) |
| `assert_branch_allowed(org, branch)` | Eleva `FORBIDDEN` si la sucursal está fuera del alcance |
| `assert_permission(code)` | Eleva `FORBIDDEN` |
| `require_profile()` | Eleva `UNAUTHENTICATED` |
| `assert_active_terminal(id, branch)` | Terminal activo de la organización/sucursal |
| `conflict(code, msg)` | Eleva `P0001` con `hint = code` |
| `lookup_receipt` / `record_receipt` | Idempotencia y recibo verificable con sucursal efectiva |
| `operation_branch` | Deriva la sucursal del recibo (terminal, entidad o payload) |
| `receipt_branch_allowed` | Alcance de recibo para staff (`branch_allowed`) o tablet (sucursal del dispositivo) |
| `finish_conflict` | Guarda `sync_operations` CONFLICT + auditoría con sucursal |
| `issue_device_session` / `resolve_device` | Sesión y alcance de tablet (fija organización/sucursal en la transacción) |
| `write_audit` | Auditoría con actor, terminal y organización actuales |

Todos estos helpers son internos. La migración 0011 aplica una lista blanca
estricta: `anon` no tiene `USAGE` en `app` ni `EXECUTE` sobre helpers;
`authenticated` conserva `EXECUTE` solo sobre los 5 helpers que necesitan las
políticas RLS (`current_profile_id`, `current_organization_id`,
`has_permission_in`, `branch_allowed`, `production_station_allows`) y sobre las
13 RPC de personal de `public`; `anon` solo puede ejecutar las 7 RPC de tablet.
El resto de funciones de `public` y `app` queda sin `EXECUTE` para clientes.
Además se revocó el privilegio **global** por defecto de `EXECUTE` a `PUBLIC`
para funciones nuevas del rol `postgres` (ver `0011_privileges.sql`).
Pruebas: “helpers internos de app no son ejecutables por roles de cliente” y
“lista blanca de ejecución y defaults estrictos”, más las pruebas adicionales
de H3 (función nueva creada tras las migraciones).

## 3. Permisos

22 códigos: `org.read`, `settings.read`, `settings.manage`, `profiles.read`,
`profiles.manage`, `devices.manage`, `catalog.read`, `catalog.manage`,
`inventory.read`, `inventory.manage`, `cash.read`, `cash.manage`,
`tables.read`, `tables.manage`, `sales.read`, `sales.create`,
`production.read`, `production.send`, `production.update`, `audit.read`,
`reports.read`, `sync.read`.

| Rol | Permisos |
| --- | --- |
| `org_admin` | Todos los 22 |
| `manager` | Todos excepto `profiles.manage` |
| `cashier` | `org.read`, `settings.read`, `profiles.read`, `catalog.read`, `inventory.read`, `cash.read`, `cash.manage`, `tables.read`, `sales.read`, `sales.create`, `production.read` |
| `waiter` | `org.read`, `settings.read`, `profiles.read`, `catalog.read`, `tables.read`, `tables.manage`, `sales.read`, `sales.create`, `production.read`, `production.send` |
| `kitchen` | `org.read`, `settings.read`, `profiles.read`, `catalog.read`, `tables.read`, `production.read`, `production.update` |
| `bar` | Igual que `kitchen` |

`cashier` y `waiter` no tienen `sync.read`; solo gerencia y administración
pueden leer operaciones de sincronización. Los roles se instalan por
organización con `app.install_default_roles(org)`; no se aceptan roles enviados
por el cliente.

## 4. RLS

- RLS habilitado en las 40 tablas de `public`.
- Políticas **solo de lectura** (`FOR SELECT TO authenticated`), una por área,
  con `organization_id = current_organization_id()` y el permiso de lectura
  correspondiente.
- Sucursales, almacenes, terminales, caja, movimientos de caja, ventas, salón y
  producción aplican además `branch_allowed`.
- `profiles` permite leer el propio perfil y, con `profiles.read`, los de la
  organización.
- `role_permissions` exige `settings.read` de la organización dueña del rol.
- `customer_device_sessions` no tiene política: ni siquiera un perfil
  autenticado puede leer tokens o sesiones de tablets.
- `sync_operations` y `sync_receipts` exigen además `branch_id is not null` y
  `branch_allowed(organization_id, branch_id)`; una fila sin sucursal resoluble
  no es visible para perfiles de staff.
- No hay políticas de INSERT/UPDATE/DELETE. Las escrituras directas están
  revocadas para `anon` y `authenticated`; cualquier mutación pasa por RPC
  `SECURITY DEFINER` con `search_path` fijo.

Pruebas que cubren esto: “esquema aplicado con RLS y privilegios mínimos”,
“anon no lee tablas ni ejecuta RPC de personal”, “aislamiento por organización y
denegación de escritura directa”, “cajero no administra configuración ni
tablets” y “perfil deshabilitado no opera”.

## 5. Alcance de sucursal

El alcance es **deny-by-default** desde la migración 0007:

- `profiles.all_branches = true` concede acceso explícito a todas las
  sucursales de la propia organización (nunca de otra).
- Con `all_branches = false`, el perfil solo alcanza las sucursales listadas en
  `profile_branches`. Si no tiene ninguna fila, no alcanza ninguna sucursal.
- `branch_allowed()` exige organización activa y `org.read`; no se infiere
  acceso global por el nombre del rol. El seed asigna `all_branches=true` solo
  a `ADMIN_A` y `ADMIN_B`; el resto de perfiles queda denegado hasta recibir
  asignaciones explícitas.
- Esto afecta lectura, RPC de caja/salón/terminales, recibos de sincronización
  y la descarga de mesas en `rpc_pull_catalog`.

### Contrato de errores

Una sucursal fuera del alcance del perfil responde `FORBIDDEN` (`P0001`,
`hint = 'FORBIDDEN'`), no `BRANCH_INVALID`, para no revelar la existencia de
recursos de otra organización o sucursal. `BRANCH_INVALID` queda reservado para
validaciones de payload dentro de la organización (por ejemplo, referencias
internas incoherentes). Las pruebas adicionales de H2 verifican que el mensaje
de `FORBIDDEN` no contiene `BRANCH_INVALID` ni identificadores ajenos.

### Recibos de sincronización (H8)

`sync_operations` y `sync_receipts` persisten `branch_id`, derivado por
`app.operation_branch()` desde el terminal, la entidad o el payload. Al
recuperar una clave (`lookup_receipt`):

- Un perfil de staff solo accede a recibos/conflictos de una sucursal permitida;
  si no, `FORBIDDEN` sin metadatos.
- Una tablet solo accede a recibos de la sucursal de su dispositivo
  (`app.device_branch_id`, fijada por `app.resolve_device` en la transacción).
- Una clave de otra sucursal no se reutiliza ni sobrescribe la operación
  existente, aunque `terminal_id` sea `NULL`.
- Las lecturas directas de `sync_operations`/`sync_receipts` también filtran
  por `branch_allowed`.

### Estación de producción

`profiles.production_station` vale `KITCHEN`, `BAR` o `BOTH` (por defecto). El
backend lo aplica en dos capas:

- RLS: `production_orders_select` y `production_order_items_select` exigen
  `app.production_station_allows(station)`, así que cocina no ve comandas de
  barra ni al revés.
- RPC: `rpc_send_production` y `rpc_update_production_status` llaman a
  `app.assert_production_station`; una estación no autorizada eleva `FORBIDDEN`
  (error duro, no conflicto). El permiso `production.*` sigue siendo necesario.

Cambiar la estación en la app o en un archivo local no altera este alcance: solo
un `UPDATE` administrativo sobre `profiles` lo hace. `BOTH` mantiene la vista y
operación completas para administración, caja y mesoneros.

## 6. Terminales

- `rpc_register_terminal` emite un token aleatorio y guarda solo su SHA-256.
- El token se devuelve una vez; no es recuperable.
- Cada RPC de personal que recibe `terminal_id` valida que el terminal exista,
  pertenezca a la organización/sucursal y esté `active`.
- `rpc_revoke_terminal` marca `revoked_at`; las ventas posteriores fallan con
  `TERMINAL_INVALID`.
- `rpc_adjust_inventory` valida que el `terminal_id` (si se envía) exista,
  pertenezca a la organización y esté `active`; si no, registra conflicto
  `TERMINAL_INVALID` (o eleva el conflicto si no hay clave de idempotencia) sin
  mover inventario. También rechaza que el almacén y el terminal sean de
  sucursales distintas (`FORBIDDEN`).

## 7. Tablets de cliente

- El pairing lo crea un perfil con `devices.manage` para una mesa y sucursal
  concretas.
- El código de 8 dígitos es temporal (2–15 min), de un solo uso y se guarda
  hasheado; crear uno nuevo revoca los activos de la mesa.
- La tablet se identifica por huella de dispositivo hasheada; un dispositivo
  revocado no puede re-vincularse sin alta administrativa.
- La sesión es un token opaco de 32 bytes con hash persistido y vigencia
  deslizante de 8 horas, renovable con `rpc_renew_device_session`.
- La vinculación activa a mesa es única por dispositivo. Repetir el pairing
  revoca sesiones y vinculaciones previas.
- Las RPC de tablet resuelven organización, sucursal y mesa desde el token; el
  payload no puede cambiarlas.
- Una tablet nunca recibe permisos de personal ni acceso a ventas, perfiles,
  auditoría u otras mesas.

## 8. Sesiones locales del Desktop

El POS de escritorio mantiene su propia sesión de perfil sobre SQLite:

- El PIN se verifica con PBKDF2; nunca se guarda en claro.
- `local_profile_sessions` registra inicio, expiración, fin y revocación. La
  sesión dura 8 horas y una fila expirada, terminada o revocada deja de ser
  válida de inmediato.
- `requireCurrentPermission` falla por defecto: sin sesión activa, con perfil
  distinto al del terminal o sin el permiso local, lanza excepción en lugar de
  asumir acceso.
- Los permisos locales solo condicionan la UI/operaciones del terminal; el
  backend vuelve a autorizar cada RPC y RLS cada lectura.
- La sincronización se detiene si no hay `supabase.access_token`; sin token no
  hay llamadas anónimas al backend.

## 9. Secretos

No se almacenan ni distribuyen `service_role` keys, JWT secret ni contraseñas de
base en Flutter, APK, repositorio o documentación pública. El cliente usa
únicamente la URL pública y la clave `anon`, que no autoriza escrituras directas.
La `service_role` se reserva para tareas administrativas fuera de la app.