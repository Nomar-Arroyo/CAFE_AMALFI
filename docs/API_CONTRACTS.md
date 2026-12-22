# Contratos RPC

Estado: **implementado** en `supabase/migrations/20261126090200_0003_commercial_rpc.sql`,
`20261126090300_0004_customer_sync.sql` y
`20261126090500_0005_production_station_reservations.sql`; la migración 0006
endurece privilegios sin cambiar contratos, 0009–0011 añaden alcance por
sucursal y helpers internos, y 0013–0014 endurecen default privileges y aceptan
IDs de cliente opcionales para correlación Outbox ↔ recibo. Los clientes llaman
`supabase.rpc(nombre, payload)`; no hay endpoints REST propios ni Edge Functions.

## 1. Reglas comunes

- La identidad del personal sale de `auth.uid()`; la organización, del perfil.
- El personal necesita una fila activa en `profiles` con el permiso indicado.
- Los terminales POS se validan contra `terminals` por ID, sucursal y estado.
- Las tablets se resuelven por `session_token`; su organización, sucursal y mesa
  nunca vienen del payload.
- Toda mutación del personal exige `idempotency_key`; el servidor devuelve el
  recibo previo si la clave ya fue aceptada y replica el conflicto previo si la
  clave quedó en `CONFLICT`.
- El servidor calcula precios y totales; los importes del cliente solo se
  comparan.
- Las respuestas aceptadas incluyen `accepted: true`, `operation_id`, `entity_id`
  y `idempotency_key`.
- Los conflictos controlados devuelven `accepted: false`, `code` y `message`
  (no lanzan error HTTP), salvo `rpc_register_terminal` y
  `rpc_revoke_terminal`, que no capturan conflictos y los elevan como excepción
  PostgreSQL con `hint` = código.
- Un error de autenticación o permiso (`UNAUTHENTICATED`, `FORBIDDEN`) siempre se
  eleva y nunca se convierte en recibo.

### Envoltura de recibo (aceptado)

```json
{
  "accepted": true,
  "duplicate": false,
  "operation_id": "uuid",
  "operation_type": "confirm_sale",
  "entity_id": "uuid",
  "idempotency_key": "sale-...",
  "remote_version": 1,
  "applied_at": "2026-11-26T20:00:00Z"
}
```

`duplicate` es `true` cuando la clave ya estaba aplicada; el resto de campos se
repite igual. El `operation_type` lo fija el servidor. Para las operaciones
adaptadas por IDs de cliente, el recibo remoto puede declarar el nombre de su
RPC y el transporte Desktop lo normaliza al tipo local: `add_dining_item` ->
`add_dining_session_item`, `send_production` -> `send_production_order` y
`update_production_status` -> `update_production_order`. Cualquier otro
`operation_type` en el recibo es `RECEIPT_INVALID`.

### Envoltura de conflicto (rechazado controlado)

```json
{
  "accepted": false,
  "code": "PRICE_CHANGED",
  "message": "Precio vigente 350 distinto al enviado 1",
  "operation_id": "uuid",
  "idempotency_key": "sale-..."
}
```

El conflicto queda en `sync_operations` con `status='CONFLICT'` y se audita como
`SYNC_OPERATION_CONFLICT`. Reintentar la misma clave devuelve exactamente el
mismo conflicto (`accepted:false`, mismo `code`), nunca un error de unicidad. La
operación local debe conservarse para reconciliación y reenviarse con una clave
nueva.

## 2. Personal autenticado

| RPC | Permiso | Payload mínimo | Efecto |
| --- | --- | --- | --- |
| `rpc_register_terminal` | `settings.manage` | `branch_id`, `name`, `platform?`, `app_version?`, `idempotency_key` | Crea terminal y devuelve `terminal_token` una sola vez |
| `rpc_revoke_terminal` | `settings.manage` | `terminal_id`, `reason?`, `idempotency_key` | Revoca terminal; sus RPC fallan |
| `rpc_confirm_sale` | `sales.create` | ver §3 | Venta atómica, pagos, inventario, caja y mesa |
| `rpc_adjust_inventory` | `inventory.manage` | `warehouse_id`, `variant_id`, `quantity_delta_minor`, `reason`, `terminal_id?`, `schema_version: inventory.v1`, `idempotency_key` | Movimiento de ajuste con bloqueo de saldo |
| `rpc_open_cash_session` | `cash.manage` | `cash_register_id`, `terminal_id`, `opening_minor`, `schema_version: cash.v1`, `idempotency_key`, `cash_session_id?` | Abre caja (una por registro); usa el UUID cliente si se envía o genera uno |
| `rpc_close_cash_session` | `cash.manage` | `cash_session_id`, `closing_minor: { usd_minor }`, `schema_version: cash.v1`, `idempotency_key` | Cierra caja y calcula diferencia |
| `rpc_open_dining_session` | `tables.manage` | `dining_table_id`, `terminal_id`, `schema_version: dining.v1`, `idempotency_key`, `dining_session_id?` | Abre sesión de mesa; usa el UUID cliente si se envía o genera uno |
| `rpc_add_dining_item` | `tables.manage` | `dining_session_id`, `variant_id`, `quantity`, `notes?`, `schema_version: dining.v1`, `idempotency_key`, `dining_session_item_id?` | Agrega línea con precio de servidor; recibo `operation_type = add_dining_item` |
| `rpc_send_production` | `production.send` + estación | `dining_session_id`, `station KITCHEN\|BAR`, `schema_version: production.v1`, `idempotency_key`, `production_order_id?` | Encomienda líneas y crea orden; entity_id y production_order_id coinciden con el UUID local |
| `rpc_update_production_status` | `production.update` + estación | `production_order_id`, `status`, `schema_version: production.v1`, `idempotency_key` | Transición validada de la orden; recibo `operation_type = update_production_status` |
| `rpc_create_pairing_code` | `devices.manage` | `branch_id`, `dining_table_id`, `ttl_minutes? 2-15`, `idempotency_key?` | Código de 8 dígitos, válido una vez |
| `rpc_revoke_customer_device` | `devices.manage` | `device_id`, `reason?`, `idempotency_key` | Revoca tablet, sesiones y vinculación |
| `rpc_pull_catalog` | `catalog.read` o `sync.read` | `since?` ISO 8601 | Cambios de catálogo, mesas y tasas con cursor |

`rpc_register_terminal` devuelve el recibo con `entity_id` = terminal y agrega
`terminal_token`. El token no se puede recuperar después.

## 3. `rpc_confirm_sale` (sale.v1)

```json
{
  "schema_version": "sale.v1",
  "idempotency_key": "sale-<uuid>",
  "sale": {
    "id": "uuid",
    "branch_id": "uuid",
    "terminal_id": "uuid",
    "cash_session_id": "uuid|null",
    "dining_session_id": "uuid|null",
    "total_currency": "USD",
    "total_minor": 700
  },
  "items": [
    { "variant_id": "uuid", "quantity": 2, "unit_price_minor": 350 }
  ],
  "payments": [
    { "method": "cash", "amount_minor": 700, "currency_code": "USD" }
  ],
  "inventory_consumptions": [
    { "warehouse_id": "uuid", "variant_id": "uuid", "quantity": 2 }
  ]
}
```

Validaciones en orden: `schema_version`, terminal activo de la sucursal,
líneas no vacías, variante activa/no sintética, moneda, precio de catálogo,
total de líneas, pagos no vacíos, moneda y suma de pagos, caja abierta del
terminal, sesión de mesa abierta, stock disponible con `FOR UPDATE`
(`quantity_minor - reserved_minor + reservas_activas_de_la_sesión`). Códigos:
`SCHEMA_VERSION_UNSUPPORTED`, `TERMINAL_INVALID`, `ITEM_INVALID`,
`CURRENCY_MISMATCH`, `PRICE_CHANGED`, `TOTAL_MISMATCH`, `PAYMENT_INVALID`,
`PAYMENT_CURRENCY_MISMATCH`, `PAYMENT_MISMATCH`, `CASH_SESSION_INVALID`,
`DINING_SESSION_INVALID`, `INSUFFICIENT_STOCK`.

Efectos: crea `sales` (`paid`), `sale_items`, `payments`, movimientos de
inventario `SALE_CONSUMPTION`, movimiento de caja si hay pago en efectivo,
cierra la sesión de mesa y libera la mesa, audita `SALE_CONFIRMED_REMOTE` y
registra recibo.

Reservas de mesa: si la venta referencia una `dining_session_id`, cada reserva
`ACTIVE` de los pedidos de cliente de esa sesión pasa a `CONSUMED` para las
variantes consumidas y se descuenta de `reserved_minor`; las reservas activas
restantes de la sesión se liberan (`RELEASED`). Una venta directa no toca las
reservas de otras mesas. El número de reservas consumidas queda en la auditoría
(`reservations_consumed`).

## 4. Caja y producción

- `rpc_open_cash_session` guarda `opening_minor` como snapshot y falla con
  `CASH_SESSION_OPEN` si la caja ya tiene una sesión abierta. Si se envía
  `cash_session_id`, la sesión se inserta con ese UUID; si el UUID ya existe en
  `cash_sessions`, devuelve el conflicto controlado
  `CASH_SESSION_ID_CONFLICT`. Sin el campo, el servidor sigue generando el UUID.
- `rpc_close_cash_session` toma `closing_minor.usd_minor`, suma los movimientos
  en USD de la sesión, calcula `expected_usd_minor` y `difference_usd_minor`, y
  no permite cerrar dos veces.
- `rpc_open_dining_session` acepta `dining_session_id` opcional; un UUID ya
  registrado devuelve `DINING_SESSION_ID_CONFLICT`. Sin el campo, el servidor
  genera el UUID. `rpc_add_dining_item` acepta `dining_session_item_id`
  opcional y devuelve `DINING_ITEM_ID_CONFLICT` si el UUID ya existe.
- `rpc_send_production` acepta `production_order_id` opcional y devuelve
  `PRODUCTION_ORDER_ID_CONFLICT` si el UUID ya existe. Sin el campo, el servidor
  genera el UUID de la orden. Los clientes pueden correlacionar el recibo con
  su entidad local por `entity_id` en las cuatro RPC anteriores.
- `rpc_update_production_status` solo acepta `PENDING → PREPARING → READY →
  DELIVERED` y `CANCELLED` desde estados no entregados. La tabla
  `production_orders` dispara la sincronización del estado agregado del pedido
  de cliente.
- `profiles.production_station` (`KITCHEN`, `BAR`, `BOTH`) acota el envío y la
  actualización de comandas: un perfil `KITCHEN` no puede enviar ni cambiar una
  comanda `BAR`. La violación eleva `FORBIDDEN` (no es un conflicto comercial).
  Los perfiles `BOTH` mantienen acceso completo.

## 5. Tablets de cliente (rol `anon`)

| RPC | Payload | Resultado |
| --- | --- | --- |
| `rpc_claim_pairing_code` | `pairing_code` (8 dígitos), `device_fingerprint` (8-200), `label?` | `device_id`, `table`, `session_token`, `session_expires_at` |
| `rpc_renew_device_session` | `session_token` | Nueva expiración (+8 h) |
| `rpc_device_heartbeat` | `session_token` | `server_time` |
| `rpc_device_menu` | `session_token` | Organización, sucursal, mesa, categorías, productos, variantes y modificadores activos |
| `rpc_submit_customer_order` | ver §6 | Pedido creado con totales de servidor |
| `rpc_customer_order_status` | `session_token`, `order_id?` | Últimos 20 pedidos del dispositivo/mesa con estado y producción |
| `rpc_cancel_customer_order` | `session_token`, `order_id`, `reason?`, `idempotency_key` | Pedido cancelado y reservas liberadas |

Ninguna de estas RPC acepta `organization_id`, `branch_id`, `dining_table_id`
ni un rol desde el payload. El alcance sale del token.

Códigos: `PAIRING_CODE_INVALID`, `PAIRING_CODE_EXPIRED`, `DEVICE_REVOKED`,
`DEVICE_FINGERPRINT_INVALID`, `DEVICE_SESSION_INVALID`, `TABLE_INVALID`,
`VARIANT_INVALID`, `MODIFIER_INVALID`, `MODIFIER_SELECTION_INVALID`,
`CURRENCY_MISMATCH`, `INSUFFICIENT_STOCK`, `ORDER_INVALID`,
`ORDER_ALREADY_CANCELLED`, `ORDER_NOT_CANCELLABLE`.

## 6. `rpc_submit_customer_order` (customer_order.v1)

```json
{
  "session_token": "<64 hex>",
  "idempotency_key": "order-<uuid>",
  "items": [
    {
      "variant_id": "uuid",
      "quantity": "1.500",
      "notes": "sin hielo",
      "modifier_ids": ["uuid"]
    }
  ]
}
```

- `items` es un arreglo de 1 a 50 líneas; `quantity` acepta hasta 2 enteros y 3
  decimales.
- El servidor ignora cualquier precio enviado y calcula
  `round(quantity * (variant.price_minor + sum(modifier.price_delta_minor)))`.
- Los modificadores deben pertenecer al producto y respetar
  `min_select`/`max_select` por grupo.
- Reutiliza una sesión de mesa abierta o crea una; no crea venta ni pago.
- Inserta líneas en `dining_session_items` y reserva inventario en el primer
  almacén de la sucursal.
- Crea una `production_orders` por estación `KITCHEN`/`BAR` con sus líneas.
- Devuelve `order_id`, `order_number`, `status='RECEIVED'`, `total_minor`,
  `total_currency`, `dining_session_id`.
- Repetir la clave devuelve el mismo pedido con sus datos actuales
  (`duplicate` implícito en el recibo).

## 7. Descarga incremental

`rpc_pull_catalog({ "since": "2026-11-26T00:00:00Z" })` devuelve:

```json
{
  "organization_id": "uuid",
  "cursor": "2026-11-26T20:01:02.123456Z",
  "server_time": "...",
  "categories": [], "products": [], "variants": [], "modifiers": [],
  "tables": [], "exchange_rates": []
}
```

El cliente guarda `cursor` solo después de persistir la página. Las mesas se
filtran por `app.branch_allowed`; el catálogo y las tasas requieren `catalog.read`
o `sync.read`. No se usa Realtime como mecanismo de recuperación.

## 8. Versionado

Cada RPC valida `schema_version` cuando aplica (`sale.v1`, `inventory.v1`,
`cash.v1`, `dining.v1`, `production.v1`, `pairing.v1`, `device.v1`,
`customer_order.v1`). Un cambio incompatible requiere versión nueva y pruebas de
integración en `supabase/tests/backend.test.mjs`.