-- Datos sintéticos transaccionales para el dashboard de staging.
-- Requiere: 0001-0006 + seed/demo.sql + 01_roles_readonly.sql.
-- Todo es idempotente (on conflict do nothing) y usa UUID fijos de prueba.

-- Terminal de demostración -------------------------------------------------
insert into public.terminals(id, organization_id, branch_id, name, platform, app_version)
values (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1',
  'Terminal Staging 1', 'windows', '1.0.0-staging'
)
on conflict (id) do nothing;

-- Sesión de caja abierta --------------------------------------------------
insert into public.cash_sessions(
  id, organization_id, branch_id, cash_register_id, terminal_id, profile_id,
  opening_minor, status, opened_at, idempotency_key, base_version
) values (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04',
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
  'cccccccc-cccc-4ccc-8ccc-ccccccccccc2',
  '{"USD": 20000, "VES": 0}'::jsonb,
  'OPEN', now() - interval '3 hours', 'stg-cash-open-1', 1
)
on conflict (id) do nothing;

-- Ventas ------------------------------------------------------------------
insert into public.sales(
  id, organization_id, branch_id, terminal_id, cash_session_id, sale_number,
  status, sale_kind, total_currency, total_minor, idempotency_key,
  created_by, created_at, updated_at, closed_at
) values
  ('77777777-7777-4777-8777-777777777771', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04', 'STG-0001', 'paid', 'direct', 'USD', 850,
   'stg-sale-1', 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2',
   now() - interval '150 minutes', now() - interval '150 minutes', now() - interval '150 minutes'),
  ('77777777-7777-4777-8777-777777777772', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04', 'STG-0002', 'paid', 'direct', 'USD', 350,
   'stg-sale-2', 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2',
   now() - interval '95 minutes', now() - interval '95 minutes', now() - interval '95 minutes'),
  ('77777777-7777-4777-8777-777777777773', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04', 'STG-0003', 'paid', 'direct', 'USD', 500,
   'stg-sale-3', 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2',
   now() - interval '40 minutes', now() - interval '40 minutes', now() - interval '40 minutes'),
  ('77777777-7777-4777-8777-777777777774', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04', 'STG-0004', 'voided', 'direct', 'USD', 150,
   'stg-sale-4', 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2',
   now() - interval '20 minutes', now() - interval '20 minutes', now() - interval '20 minutes')
on conflict (id) do nothing;

insert into public.sale_items(
  id, organization_id, sale_id, variant_id, product_name, quantity,
  unit_price_minor, subtotal_minor, tax_minor, line_currency
) values
  ('88888888-8888-4888-8888-888888888881', '11111111-1111-4111-8111-111111111111',
   '77777777-7777-4777-8777-777777777771', '44444444-4444-4444-8444-444444444441',
   'Café Latte', 1, 350, 350, 0, 'USD'),
  ('88888888-8888-4888-8888-888888888882', '11111111-1111-4111-8111-111111111111',
   '77777777-7777-4777-8777-777777777771', '44444444-4444-4444-8444-444444444442',
   'Arepa de queso', 1, 500, 500, 0, 'USD'),
  ('88888888-8888-4888-8888-888888888883', '11111111-1111-4111-8111-111111111111',
   '77777777-7777-4777-8777-777777777772', '44444444-4444-4444-8444-444444444441',
   'Café Latte', 1, 350, 350, 0, 'USD'),
  ('88888888-8888-4888-8888-888888888884', '11111111-1111-4111-8111-111111111111',
   '77777777-7777-4777-8777-777777777773', '44444444-4444-4444-8444-444444444442',
   'Arepa de queso', 1, 500, 500, 0, 'USD'),
  ('88888888-8888-4888-8888-888888888885', '11111111-1111-4111-8111-111111111111',
   '77777777-7777-4777-8777-777777777774', '44444444-4444-4444-8444-444444444443',
   'Agua mineral', 1, 150, 150, 0, 'USD')
on conflict (id) do nothing;

insert into public.payments(
  id, organization_id, sale_id, method, amount_minor, currency_code,
  original_amount_minor, original_currency_code, status, idempotency_key
) values
  ('99999999-9999-4999-8999-999999999991', '11111111-1111-4111-8111-111111111111',
   '77777777-7777-4777-8777-777777777771', 'EFECTIVO USD', 850, 'USD', 850, 'USD',
   'confirmed', 'stg-pay-1'),
  ('99999999-9999-4999-8999-999999999992', '11111111-1111-4111-8111-111111111111',
   '77777777-7777-4777-8777-777777777772', 'TARJETA', 350, 'USD', 350, 'USD',
   'confirmed', 'stg-pay-2'),
  ('99999999-9999-4999-8999-999999999993', '11111111-1111-4111-8111-111111111111',
   '77777777-7777-4777-8777-777777777773', 'PAGO_MOVIL', 500, 'USD', 500, 'USD',
   'confirmed', 'stg-pay-3'),
  ('99999999-9999-4999-8999-999999999994', '11111111-1111-4111-8111-111111111111',
   '77777777-7777-4777-8777-777777777774', 'EFECTIVO USD', 150, 'USD', 150, 'USD',
   'voided', 'stg-pay-4')
on conflict (id) do nothing;

-- Movimientos de caja -----------------------------------------------------
insert into public.cash_movements(
  id, organization_id, cash_session_id, movement_type, category, amount_minor,
  currency_code, sale_id, reason, idempotency_key, created_by
) values
  ('aaaa0000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04', 'income', 'SALE', 850, 'USD',
   '77777777-7777-4777-8777-777777777771', 'Cobro venta STG-0001', 'stg-cm-1',
   'cccccccc-cccc-4ccc-8ccc-ccccccccccc2'),
  ('aaaa0000-0000-4000-8000-000000000002', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04', 'expense', 'SUMINS', 100, 'USD',
   null, 'Compra de insumos', 'stg-cm-2',
   'cccccccc-cccc-4ccc-8ccc-ccccccccccc2')
on conflict (id) do nothing;

-- Movimientos de inventario ----------------------------------------------
insert into public.inventory_movements(
  id, organization_id, warehouse_id, variant_id, sale_id, movement_type,
  quantity_minor, unit_cost_minor, reason, source_terminal_id,
  idempotency_key, created_by
) values
  ('bbbb0000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01', '44444444-4444-4444-8444-444444444441',
   null, 'RECEIPT', 100, 120, 'Reposición de leche', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
   'stg-im-1', 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1'),
  ('bbbb0000-0000-4000-8000-000000000002', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01', '44444444-4444-4444-8444-444444444441',
   '77777777-7777-4777-8777-777777777771', 'SALE_CONSUMPTION', -1, 120,
   'Consumo venta STG-0001', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
   'stg-im-2', 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2')
on conflict (id) do nothing;

-- Mesa abierta, comanda y producción --------------------------------------
insert into public.dining_sessions(
  id, organization_id, branch_id, dining_table_id, terminal_id, profile_id,
  status, opened_at, idempotency_key, base_version
) values (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa21',
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
  'cccccccc-cccc-4ccc-8ccc-ccccccccccc4',
  'OPEN', now() - interval '25 minutes', 'stg-dining-1', 1
)
on conflict (id) do nothing;

insert into public.dining_session_items(
  id, organization_id, dining_session_id, variant_id, product_name, quantity,
  unit_price_minor, currency_code, fulfillment_station, status, sent_at
) values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa22', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa21', '44444444-4444-4444-8444-444444444441',
   'Café Latte', 2, 350, 'USD', 'BAR', 'PENDING', now() - interval '20 minutes'),
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa24', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa21', '44444444-4444-4444-8444-444444444442',
   'Arepa de queso', 1, 500, 'USD', 'KITCHEN', 'PENDING', now() - interval '20 minutes')
on conflict (id) do nothing;

insert into public.production_orders(
  id, organization_id, branch_id, dining_session_id, dining_table_id,
  order_number, station, status, created_by, created_at, updated_at
) values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa23', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa21',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11', 'STG-BAR-0001', 'BAR', 'PENDING',
   'cccccccc-cccc-4ccc-8ccc-ccccccccccc4', now() - interval '20 minutes', now() - interval '20 minutes'),
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa25', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa21',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11', 'STG-KIT-0001', 'KITCHEN', 'PREPARING',
   'cccccccc-cccc-4ccc-8ccc-ccccccccccc4', now() - interval '18 minutes', now() - interval '5 minutes')
on conflict (id) do nothing;

-- Líneas de las comandas (una por comanda) --------------------------------
insert into public.production_order_items(
  id, organization_id, production_order_id, dining_session_item_id
) values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa31', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa23', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa22'),
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa32', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa25', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa24')
on conflict (id) do nothing;

-- Venta en la sucursal Playa (A2) para validar el alcance por sucursal ----
insert into public.terminals(id, organization_id, branch_id, name, platform, app_version)
values (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa05',
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2',
  'Terminal Staging Playa', 'windows', '1.0.0-staging'
)
on conflict (id) do nothing;

insert into public.sales(
  id, organization_id, branch_id, terminal_id, cash_session_id, sale_number,
  status, sale_kind, total_currency, total_minor, idempotency_key,
  created_by, created_at, updated_at, closed_at
) values (
  '77777777-7777-4777-8777-777777777775',
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa05',
  null, 'STG-0005', 'paid', 'direct', 'USD', 350,
  'stg-sale-5', 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2',
  now() - interval '10 minutes', now() - interval '10 minutes', now() - interval '10 minutes'
)
on conflict (id) do nothing;

insert into public.sale_items(
  id, organization_id, sale_id, variant_id, product_name, quantity,
  unit_price_minor, subtotal_minor, tax_minor, line_currency
) values (
  '88888888-8888-4888-8888-888888888886',
  '11111111-1111-4111-8111-111111111111',
  '77777777-7777-4777-8777-777777777775',
  '44444444-4444-4444-8444-444444444441',
  'Café Latte', 1, 350, 350, 0, 'USD'
)
on conflict (id) do nothing;

insert into public.payments(
  id, organization_id, sale_id, method, amount_minor, currency_code,
  original_amount_minor, original_currency_code, status, idempotency_key
) values (
  '99999999-9999-4999-8999-999999999995',
  '11111111-1111-4111-8111-111111111111',
  '77777777-7777-4777-8777-777777777775', 'EFECTIVO USD', 350, 'USD', 350, 'USD',
  'confirmed', 'stg-pay-5'
)
on conflict (id) do nothing;

-- Auditoría ---------------------------------------------------------------
insert into public.audit_logs(
  id, organization_id, branch_id, terminal_id, profile_id, action, entity_type,
  entity_id, reason, after_json, occurred_at
) values
  ('cccc0000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
   'cccccccc-cccc-4ccc-8ccc-ccccccccccc2', 'sale.confirm', 'sale',
   '77777777-7777-4777-8777-777777777771', 'Venta de staging',
   '{"total_minor": 850, "currency": "USD"}'::jsonb, now() - interval '150 minutes'),
  ('cccc0000-0000-4000-8000-000000000002', '11111111-1111-4111-8111-111111111111',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
   'cccccccc-cccc-4ccc-8ccc-ccccccccccc2', 'cash.open', 'cash_session',
   'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04', 'Apertura de caja de staging',
   '{"opening_usd_minor": 20000}'::jsonb, now() - interval '3 hours')
on conflict (id) do nothing;
