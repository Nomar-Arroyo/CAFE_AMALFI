-- Elimina SOLO los datos sintéticos transaccionales de 02_synthetic_tx.sql.
-- Sirve para dejar la base en el estado que esperan las suites de backend
-- (29 pruebas oficiales + 8 adicionales: migraciones + seed/demo.sql + roles),
-- antes de volver a sembrar el dashboard.
-- Solo staging. No toca producción ni datos reales.
--
-- audit_logs e inventory_movements son append-only por trigger. Los triggers se
-- desactivan únicamente dentro de esta transacción de reset y se reactivan al
-- final; si algo falla, el rollback también revierte la desactivación.

alter table public.audit_logs disable trigger audit_logs_append_only;
alter table public.inventory_movements disable trigger inventory_movements_append_only;

delete from public.audit_logs where id in (
  'cccc0000-0000-4000-8000-000000000001',
  'cccc0000-0000-4000-8000-000000000002'
);

delete from public.production_order_items where id in (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa31',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa32'
);

delete from public.production_orders where id in (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa23',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa25'
);

delete from public.dining_session_items where id in (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa22',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa24'
);

delete from public.dining_sessions where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa21';

delete from public.cash_movements where id in (
  'aaaa0000-0000-4000-8000-000000000001',
  'aaaa0000-0000-4000-8000-000000000002'
);

delete from public.inventory_movements where id in (
  'bbbb0000-0000-4000-8000-000000000001',
  'bbbb0000-0000-4000-8000-000000000002'
);

delete from public.payments where id in (
  '99999999-9999-4999-8999-999999999991',
  '99999999-9999-4999-8999-999999999992',
  '99999999-9999-4999-8999-999999999993',
  '99999999-9999-4999-8999-999999999994',
  '99999999-9999-4999-8999-999999999995'
);

delete from public.sale_items where id in (
  '88888888-8888-4888-8888-888888888881',
  '88888888-8888-4888-8888-888888888882',
  '88888888-8888-4888-8888-888888888883',
  '88888888-8888-4888-8888-888888888884',
  '88888888-8888-4888-8888-888888888885',
  '88888888-8888-4888-8888-888888888886'
);

delete from public.sales where id in (
  '77777777-7777-4777-8777-777777777771',
  '77777777-7777-4777-8777-777777777772',
  '77777777-7777-4777-8777-777777777773',
  '77777777-7777-4777-8777-777777777774',
  '77777777-7777-4777-8777-777777777775'
);

delete from public.cash_sessions where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04';

delete from public.terminals where id in (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa05'
);

alter table public.audit_logs enable trigger audit_logs_append_only;
alter table public.inventory_movements enable trigger inventory_movements_append_only;
