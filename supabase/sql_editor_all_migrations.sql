-- SQL para Supabase Dashboard > SQL Editor. Aplicar una sola vez en un proyecto NUEVO/vacío.
-- No incluye tests/bootstrap.sql ni seed/demo.sql. No ejecutar sobre un esquema ya migrado.


-- ============================================================================
-- MIGRACION: 20261126090000_0001_core_schema.sql
-- ============================================================================

-- 0001: esquema base de Café Amalfi POS.
-- Convenciones: UUID, timestamptz UTC, importes BIGINT en unidades menores,
-- cantidades NUMERIC(18,3), catálogos con deleted_at, operaciones append-only.

create extension if not exists pgcrypto with schema extensions;
create schema if not exists app;

create or replace function app.touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  if to_jsonb(new) ? 'version' then
    new.version := coalesce((to_jsonb(old)->>'version')::bigint, 0) + 1;
  end if;
  return new;
end;
$$;

-- Identidad organizacional -------------------------------------------------

create table public.organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  tax_id text,
  status text not null default 'active' check (status in ('active', 'suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version bigint not null default 1,
  deleted_at timestamptz
);

create table public.branches (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  name text not null,
  code text not null,
  timezone text not null default 'America/Caracas',
  default_currency text not null default 'USD' check (length(default_currency) = 3),
  status text not null default 'active' check (status in ('active', 'suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version bigint not null default 1,
  deleted_at timestamptz,
  unique (organization_id, code)
);

create table public.warehouses (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  name text not null,
  code text not null,
  status text not null default 'active' check (status in ('active', 'inactive')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version bigint not null default 1,
  deleted_at timestamptz,
  unique (organization_id, code)
);

create table public.terminals (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  name text not null,
  token_hash text,
  platform text,
  app_version text,
  status text not null default 'active' check (status in ('active', 'revoked')),
  registered_at timestamptz not null default now(),
  last_seen_at timestamptz,
  revoked_at timestamptz,
  beta_origin_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version bigint not null default 1,
  unique (organization_id, name)
);

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  organization_id uuid not null references public.organizations(id),
  display_name text not null,
  status text not null default 'active' check (status in ('active', 'disabled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create index idx_profiles_org on public.profiles(organization_id) where deleted_at is null;

-- Roles y permisos --------------------------------------------------------

create table public.roles (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  code text not null,
  name text not null,
  is_system boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (organization_id, code)
);

create table public.permissions (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  description text,
  created_at timestamptz not null default now()
);

create table public.profile_roles (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  role_id uuid not null references public.roles(id) on delete cascade,
  organization_id uuid not null references public.organizations(id),
  assigned_by uuid references public.profiles(id),
  assigned_at timestamptz not null default now(),
  primary key (profile_id, role_id)
);

create index idx_profile_roles_role on public.profile_roles(role_id);

create table public.role_permissions (
  role_id uuid not null references public.roles(id) on delete cascade,
  permission_id uuid not null references public.permissions(id) on delete cascade,
  scope text not null default 'branch' check (scope in ('organization', 'branch')),
  primary key (role_id, permission_id)
);

-- Caja y tasas -------------------------------------------------------------

create table public.cash_registers (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  name text not null,
  status text not null default 'active' check (status in ('active', 'inactive')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version bigint not null default 1,
  deleted_at timestamptz,
  unique (branch_id, name)
);

create table public.cash_sessions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  cash_register_id uuid not null references public.cash_registers(id),
  terminal_id uuid not null references public.terminals(id),
  profile_id uuid not null references public.profiles(id),
  opening_minor jsonb not null default '{}'::jsonb,
  closing_minor jsonb,
  status text not null default 'OPEN' check (status in ('OPEN', 'CLOSED')),
  opened_at timestamptz not null default now(),
  closed_at timestamptz,
  expected_usd_minor bigint,
  difference_usd_minor bigint,
  idempotency_key text not null,
  base_version bigint not null default 1,
  unique (organization_id, idempotency_key)
);

create unique index uq_cash_sessions_open_register
  on public.cash_sessions(cash_register_id) where status = 'OPEN';

create table public.cash_movements (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  cash_session_id uuid not null references public.cash_sessions(id),
  movement_type text not null check (movement_type in ('income', 'expense', 'adjustment')),
  category text not null default 'sale',
  amount_minor bigint not null,
  currency_code text not null check (length(currency_code) = 3),
  sale_id uuid,
  reason text,
  idempotency_key text not null,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  unique (organization_id, idempotency_key)
);

create index idx_cash_movements_session on public.cash_movements(cash_session_id, created_at);

create table public.exchange_rates (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  base_currency text not null check (length(base_currency) = 3),
  quote_currency text not null check (length(quote_currency) = 3),
  rate_numerator bigint not null check (rate_numerator > 0),
  rate_denominator bigint not null default 1 check (rate_denominator > 0),
  rate_minor_units bigint,
  effective_from timestamptz not null,
  effective_to timestamptz,
  source text not null,
  source_reference text,
  created_at timestamptz not null default now(),
  created_by uuid references public.profiles(id),
  unique (organization_id, base_currency, quote_currency, effective_from)
);

create index idx_rates_effective
  on public.exchange_rates(organization_id, base_currency, quote_currency, effective_from desc);

-- Catálogo ----------------------------------------------------------------

create table public.categories (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  parent_id uuid references public.categories(id),
  name text not null,
  sort_order integer not null default 0,
  active boolean not null default true,
  beta_origin_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version bigint not null default 1,
  deleted_at timestamptz,
  unique (organization_id, name)
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  category_id uuid references public.categories(id),
  sku text,
  name text not null,
  description text,
  base_currency text not null default 'USD' check (length(base_currency) = 3),
  price_minor bigint not null default 0 check (price_minor >= 0),
  cost_minor bigint not null default 0 check (cost_minor >= 0),
  offline_sellable boolean not null default true,
  fulfillment_station text not null default 'UNASSIGNED'
    check (fulfillment_station in ('KITCHEN', 'BAR', 'UNASSIGNED')),
  is_synthetic boolean not null default false,
  active boolean not null default true,
  beta_origin_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version bigint not null default 1,
  deleted_at timestamptz
);

create unique index uq_products_org_sku on public.products(organization_id, sku)
  where sku is not null;
create index idx_products_org_active on public.products(organization_id, active) where deleted_at is null;

create table public.product_variants (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  product_id uuid not null references public.products(id) on delete cascade,
  sku text,
  name text not null default 'Default',
  price_minor bigint not null default 0 check (price_minor >= 0),
  cost_minor bigint not null default 0 check (cost_minor >= 0),
  active boolean not null default true,
  beta_origin_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version bigint not null default 1,
  deleted_at timestamptz
);

create unique index uq_variants_org_sku on public.product_variants(organization_id, sku)
  where sku is not null;
create index idx_variants_product on public.product_variants(product_id) where deleted_at is null;

create table public.product_modifiers (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  product_id uuid not null references public.products(id) on delete cascade,
  group_name text not null default 'Opciones',
  name text not null,
  price_delta_minor bigint not null default 0,
  min_select integer not null default 0 check (min_select >= 0),
  max_select integer not null default 1 check (max_select >= min_select),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version bigint not null default 1,
  deleted_at timestamptz
);

create index idx_modifiers_product on public.product_modifiers(product_id) where deleted_at is null;

-- Inventario --------------------------------------------------------------

create table public.inventory_balances (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  warehouse_id uuid not null references public.warehouses(id),
  variant_id uuid not null references public.product_variants(id),
  quantity_minor bigint not null default 0 check (quantity_minor >= 0),
  reserved_minor bigint not null default 0 check (reserved_minor >= 0),
  version bigint not null default 1,
  updated_at timestamptz not null default now(),
  unique (warehouse_id, variant_id),
  check (reserved_minor <= quantity_minor)
);

create index idx_balances_variant on public.inventory_balances(variant_id);

create table public.inventory_movements (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  warehouse_id uuid not null references public.warehouses(id),
  variant_id uuid not null references public.product_variants(id),
  sale_id uuid,
  customer_order_id uuid,
  movement_type text not null check (movement_type in
    ('SALE_CONSUMPTION', 'ADJUSTMENT', 'RECEIPT', 'RESERVATION', 'RELEASE')),
  quantity_minor bigint not null,
  unit_cost_minor bigint,
  reason text,
  source_terminal_id uuid references public.terminals(id),
  source_beta_id text,
  idempotency_key text not null,
  before_version bigint,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  synced_at timestamptz,
  unique (organization_id, idempotency_key)
);

create index idx_movements_variant on public.inventory_movements(warehouse_id, variant_id, created_at);

create table public.inventory_reservations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  warehouse_id uuid not null references public.warehouses(id),
  variant_id uuid not null references public.product_variants(id),
  customer_order_id uuid,
  quantity_minor bigint not null check (quantity_minor > 0),
  status text not null default 'ACTIVE'
    check (status in ('ACTIVE', 'RELEASED', 'CONSUMED', 'EXPIRED')),
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  released_at timestamptz
);

create index idx_reservations_order on public.inventory_reservations(customer_order_id);
create index idx_reservations_active on public.inventory_reservations(expires_at)
  where status = 'ACTIVE';

-- Salón y producción ------------------------------------------------------

create table public.dining_tables (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  name text not null,
  capacity integer not null default 1 check (capacity > 0),
  status text not null default 'FREE' check (status in ('FREE', 'OCCUPIED', 'RESERVED')),
  active boolean not null default true,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  version bigint not null default 1,
  unique (branch_id, name)
);

create table public.dining_sessions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  dining_table_id uuid not null references public.dining_tables(id),
  terminal_id uuid references public.terminals(id),
  profile_id uuid references public.profiles(id),
  customer_device_id uuid,
  status text not null default 'OPEN' check (status in ('OPEN', 'CLOSED')),
  opened_at timestamptz not null default now(),
  closed_at timestamptz,
  sale_id uuid,
  idempotency_key text not null,
  base_version bigint not null default 1,
  unique (organization_id, idempotency_key)
);

create unique index uq_dining_sessions_open_table
  on public.dining_sessions(dining_table_id) where status = 'OPEN';

create table public.dining_session_items (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  dining_session_id uuid not null references public.dining_sessions(id) on delete cascade,
  variant_id uuid not null references public.product_variants(id),
  product_name text not null,
  quantity numeric(18,3) not null check (quantity > 0),
  unit_price_minor bigint not null check (unit_price_minor >= 0),
  currency_code text not null check (length(currency_code) = 3),
  fulfillment_station text not null default 'UNASSIGNED'
    check (fulfillment_station in ('KITCHEN', 'BAR', 'UNASSIGNED')),
  notes text,
  status text not null default 'PENDING'
    check (status in ('PENDING', 'SENT', 'PREPARING', 'READY', 'DELIVERED', 'CANCELLED')),
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index idx_session_items_session on public.dining_session_items(dining_session_id, created_at);

create table public.production_orders (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  dining_session_id uuid not null references public.dining_sessions(id),
  dining_table_id uuid not null references public.dining_tables(id),
  customer_order_id uuid,
  order_number text not null,
  station text not null check (station in ('KITCHEN', 'BAR')),
  status text not null default 'PENDING'
    check (status in ('PENDING', 'PREPARING', 'READY', 'DELIVERED', 'CANCELLED')),
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  ready_at timestamptz,
  delivered_at timestamptz,
  base_version bigint not null default 1
);

create index idx_production_open on public.production_orders(organization_id, station, status);

create table public.production_order_items (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  production_order_id uuid not null references public.production_orders(id) on delete cascade,
  dining_session_item_id uuid not null unique
    references public.dining_session_items(id) on delete cascade,
  created_at timestamptz not null default now()
);

-- Ventas, pagos y auditoría ----------------------------------------------

create table public.sales (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  terminal_id uuid not null references public.terminals(id),
  cash_session_id uuid references public.cash_sessions(id),
  dining_session_id uuid references public.dining_sessions(id),
  sale_number text not null,
  status text not null default 'paid'
    check (status in ('open', 'paid', 'void_pending', 'voided', 'sync_conflict', 'closed')),
  sale_kind text not null default 'direct' check (sale_kind in ('direct', 'dining')),
  total_currency text not null check (length(total_currency) = 3),
  total_minor bigint not null check (total_minor >= 0),
  exchange_rate_snapshot_id uuid,
  beta_origin_id text,
  idempotency_key text not null,
  base_version bigint not null default 1,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  closed_at timestamptz,
  unique (organization_id, idempotency_key)
);

create index idx_sales_org_created on public.sales(organization_id, created_at desc);
create index idx_sales_dining_session on public.sales(dining_session_id);

create table public.sale_items (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  sale_id uuid not null references public.sales(id) on delete cascade,
  variant_id uuid not null references public.product_variants(id),
  product_name text not null,
  quantity numeric(18,3) not null check (quantity > 0),
  unit_price_minor bigint not null check (unit_price_minor >= 0),
  subtotal_minor bigint not null check (subtotal_minor >= 0),
  tax_minor bigint not null default 0 check (tax_minor >= 0),
  line_currency text not null check (length(line_currency) = 3),
  created_at timestamptz not null default now()
);

create index idx_sale_items_sale on public.sale_items(sale_id);

create table public.payments (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  sale_id uuid not null references public.sales(id) on delete cascade,
  method text not null,
  amount_minor bigint not null check (amount_minor > 0),
  currency_code text not null check (length(currency_code) = 3),
  exchange_rate_snapshot_id uuid,
  original_amount_minor bigint not null check (original_amount_minor > 0),
  original_currency_code text not null check (length(original_currency_code) = 3),
  reference text,
  status text not null default 'confirmed'
    check (status in ('pending', 'confirmed', 'voided', 'failed')),
  idempotency_key text not null,
  created_at timestamptz not null default now(),
  unique (organization_id, idempotency_key)
);

create index idx_payments_sale on public.payments(sale_id);

create table public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid references public.branches(id),
  terminal_id uuid references public.terminals(id),
  profile_id uuid references public.profiles(id),
  customer_device_id uuid,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  reason text,
  before_json jsonb,
  after_json jsonb,
  occurred_at timestamptz not null default now()
);

create index idx_audit_entity on public.audit_logs(organization_id, entity_type, occurred_at desc);

create or replace function app.reject_mutation() returns trigger
language plpgsql as $$
begin
  raise exception 'APPEND_ONLY: % no admite %', tg_table_name, tg_op
    using errcode = 'P0001';
end;
$$;

create trigger audit_logs_append_only
  before update or delete on public.audit_logs
  for each row execute function app.reject_mutation();

create trigger inventory_movements_append_only
  before update or delete on public.inventory_movements
  for each row execute function app.reject_mutation();

-- Sincronización ----------------------------------------------------------

create table public.sync_operations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  terminal_id uuid references public.terminals(id),
  operation_type text not null,
  entity_type text not null,
  entity_id uuid not null,
  idempotency_key text not null,
  schema_version text not null,
  payload jsonb not null,
  status text not null default 'APPLIED' check (status in ('APPLIED', 'CONFLICT', 'REJECTED')),
  conflict_code text,
  applied_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (organization_id, idempotency_key)
);

create index idx_sync_operations_org on public.sync_operations(organization_id, created_at desc);

create table public.sync_receipts (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  terminal_id uuid references public.terminals(id),
  sync_operation_id uuid not null references public.sync_operations(id),
  idempotency_key text not null,
  operation_type text not null,
  entity_id uuid not null,
  result_status text not null default 'accepted' check (result_status in ('accepted', 'rejected')),
  remote_version bigint not null default 1,
  payload_hash text,
  accepted boolean not null default true,
  received_at timestamptz not null default now(),
  unique (organization_id, idempotency_key)
);

create table public.sync_events (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  terminal_id uuid references public.terminals(id),
  operation_type text not null,
  entity_type text not null,
  entity_id uuid not null,
  idempotency_key text,
  event_type text not null,
  event_cursor text,
  base_version bigint,
  payload jsonb,
  received_at timestamptz not null default now(),
  unique (idempotency_key, entity_id)
);

create trigger sync_events_append_only
  before update or delete on public.sync_events
  for each row execute function app.reject_mutation();

-- Tablets de cliente ------------------------------------------------------

create table public.customer_devices (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  label text not null,
  device_fingerprint_hash text not null,
  status text not null default 'ACTIVE' check (status in ('ACTIVE', 'REVOKED')),
  paired_at timestamptz not null default now(),
  revoked_at timestamptz,
  last_seen_at timestamptz,
  unique (organization_id, device_fingerprint_hash)
);

create table public.device_pairing_codes (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  dining_table_id uuid not null references public.dining_tables(id),
  code_hash text not null,
  status text not null default 'ACTIVE'
    check (status in ('ACTIVE', 'USED', 'EXPIRED', 'REVOKED')),
  expires_at timestamptz not null,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  used_at timestamptz,
  claimed_device_id uuid references public.customer_devices(id)
);

create unique index uq_pairing_active_code
  on public.device_pairing_codes(code_hash) where status = 'ACTIVE';
create index idx_pairing_expiry on public.device_pairing_codes(expires_at) where status = 'ACTIVE';

create table public.customer_device_sessions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  customer_device_id uuid not null references public.customer_devices(id) on delete cascade,
  token_hash text not null unique,
  status text not null default 'ACTIVE' check (status in ('ACTIVE', 'REVOKED', 'EXPIRED')),
  issued_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  last_seen_at timestamptz
);

create table public.customer_table_bindings (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  customer_device_id uuid not null references public.customer_devices(id) on delete cascade,
  dining_table_id uuid not null references public.dining_tables(id),
  status text not null default 'ACTIVE' check (status in ('ACTIVE', 'REVOKED')),
  bound_at timestamptz not null default now(),
  revoked_at timestamptz
);

create unique index uq_active_device_binding
  on public.customer_table_bindings(customer_device_id) where status = 'ACTIVE';

create table public.customer_orders (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  branch_id uuid not null references public.branches(id),
  customer_device_id uuid not null references public.customer_devices(id),
  dining_table_id uuid not null references public.dining_tables(id),
  dining_session_id uuid not null references public.dining_sessions(id),
  order_number text not null,
  status text not null default 'RECEIVED'
    check (status in ('RECEIVED', 'PREPARING', 'READY', 'DELIVERED', 'CANCELLED')),
  total_currency text not null check (length(total_currency) = 3),
  total_minor bigint not null check (total_minor >= 0),
  idempotency_key text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (organization_id, idempotency_key)
);

create index idx_customer_orders_session on public.customer_orders(dining_session_id, created_at);

create table public.customer_order_items (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  customer_order_id uuid not null references public.customer_orders(id) on delete cascade,
  variant_id uuid not null references public.product_variants(id),
  product_name text not null,
  quantity numeric(18,3) not null check (quantity > 0),
  unit_price_minor bigint not null check (unit_price_minor >= 0),
  subtotal_minor bigint not null check (subtotal_minor >= 0),
  line_currency text not null check (length(line_currency) = 3),
  notes text,
  created_at timestamptz not null default now()
);

create table public.customer_order_modifiers (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  customer_order_item_id uuid not null
    references public.customer_order_items(id) on delete cascade,
  modifier_id uuid not null references public.product_modifiers(id),
  modifier_name text not null,
  price_delta_minor bigint not null default 0,
  created_at timestamptz not null default now()
);

-- Triggers de versión en catálogos y configuración -----------------------

create trigger organizations_touch before update on public.organizations
  for each row execute function app.touch_updated_at();
create trigger branches_touch before update on public.branches
  for each row execute function app.touch_updated_at();
create trigger warehouses_touch before update on public.warehouses
  for each row execute function app.touch_updated_at();
create trigger terminals_touch before update on public.terminals
  for each row execute function app.touch_updated_at();
create trigger profiles_touch before update on public.profiles
  for each row execute function app.touch_updated_at();
create trigger categories_touch before update on public.categories
  for each row execute function app.touch_updated_at();
create trigger products_touch before update on public.products
  for each row execute function app.touch_updated_at();
create trigger variants_touch before update on public.product_variants
  for each row execute function app.touch_updated_at();
create trigger modifiers_touch before update on public.product_modifiers
  for each row execute function app.touch_updated_at();
create trigger cash_registers_touch before update on public.cash_registers
  for each row execute function app.touch_updated_at();
create trigger dining_tables_touch before update on public.dining_tables
  for each row execute function app.touch_updated_at();
create trigger customers_orders_touch before update on public.customer_orders
  for each row execute function app.touch_updated_at();


-- ============================================================================
-- MIGRACION: 20261126090100_0002_authz_rls.sql
-- ============================================================================

-- 0002: identidad, permisos, RLS y endurecimiento de privilegios.
-- Modelo: lecturas por RLS y permiso; escrituras solo por RPC SECURITY DEFINER.

create table public.profile_branches (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  branch_id uuid not null references public.branches(id) on delete cascade,
  organization_id uuid not null references public.organizations(id),
  primary key (profile_id, branch_id)
);

-- Helpers de identidad -----------------------------------------------------

create or replace function app.current_profile_id() returns uuid
language sql stable security definer
set search_path = public, pg_temp
as $$
  select p.id
  from public.profiles p
  where p.id = auth.uid()
    and p.status = 'active'
    and p.deleted_at is null
  limit 1;
$$;

create or replace function app.current_organization_id() returns uuid
language sql stable security definer
set search_path = public, pg_temp
as $$
  select p.organization_id
  from public.profiles p
  where p.id = app.current_profile_id()
  limit 1;
$$;

create or replace function app.has_permission_in(p_organization uuid, p_code text)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.profile_roles pr
    join public.role_permissions rp on rp.role_id = pr.role_id
    join public.permissions p on p.id = rp.permission_id
    where pr.profile_id = app.current_profile_id()
      and pr.organization_id = p_organization
      and p.code = p_code
  );
$$;

create or replace function app.has_permission(p_code text) returns boolean
language sql stable
set search_path = public, pg_temp
as $$
  select app.has_permission_in(app.current_organization_id(), p_code);
$$;

create or replace function app.branch_allowed(p_organization uuid, p_branch uuid)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
  select
    app.has_permission_in(p_organization, 'org.read')
    and (
      not exists (
        select 1 from public.profile_branches pb
        where pb.profile_id = app.current_profile_id()
          and pb.organization_id = p_organization
      )
      or exists (
        select 1 from public.profile_branches pb
        where pb.profile_id = app.current_profile_id()
          and pb.organization_id = p_organization
          and pb.branch_id = p_branch
      )
    );
$$;

create or replace function app.assert_permission(p_code text) returns void
language plpgsql stable
set search_path = public, pg_temp
as $$
begin
  if not app.has_permission(p_code) then
    raise exception 'FORBIDDEN: permiso % requerido', p_code
      using errcode = 'P0001', hint = 'FORBIDDEN';
  end if;
end;
$$;

create or replace function app.require_profile() returns uuid
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.current_profile_id();
begin
  if v_profile is null then
    raise exception 'UNAUTHENTICATED: perfil activo requerido'
      using errcode = 'P0001', hint = 'UNAUTHENTICATED';
  end if;
  return v_profile;
end;
$$;

create or replace function app.conflict(p_code text, p_message text) returns void
language plpgsql as $$
begin
  raise exception '%: %', p_code, p_message
    using errcode = 'P0001', hint = p_code;
end;
$$;

create or replace function app.assert_active_terminal(p_terminal uuid, p_branch uuid)
returns void
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
begin
  if not exists (
    select 1 from public.terminals t
    where t.id = p_terminal
      and t.organization_id = app.current_organization_id()
      and t.branch_id = p_branch
      and t.status = 'active'
  ) then
    perform app.conflict('TERMINAL_INVALID', 'Terminal inexistente, de otra sucursal o revocado');
  end if;
end;
$$;

create or replace function app.lookup_receipt(p_organization uuid, p_key text)
returns jsonb
language sql stable security definer
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'accepted', true,
    'duplicate', true,
    'operation_id', o.id,
    'operation_type', o.operation_type,
    'entity_id', o.entity_id,
    'idempotency_key', o.idempotency_key,
    'remote_version', r.remote_version,
    'applied_at', o.applied_at
  )
  from public.sync_receipts r
  join public.sync_operations o on o.id = r.sync_operation_id
  where r.organization_id = p_organization
    and r.idempotency_key = p_key
    and r.accepted
  limit 1;
$$;

create or replace function app.record_receipt(
  p_organization uuid,
  p_terminal uuid,
  p_operation_type text,
  p_entity_type text,
  p_entity_id uuid,
  p_idempotency_key text,
  p_schema_version text,
  p_payload jsonb,
  p_remote_version bigint default 1
) returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_operation uuid;
begin
  insert into public.sync_operations(
    organization_id, terminal_id, operation_type, entity_type, entity_id,
    idempotency_key, schema_version, payload, status, applied_at
  ) values (
    p_organization, p_terminal, p_operation_type, p_entity_type, p_entity_id,
    p_idempotency_key, p_schema_version, coalesce(p_payload, '{}'::jsonb),
    'APPLIED', now()
  ) returning id into v_operation;

  insert into public.sync_receipts(
    organization_id, terminal_id, sync_operation_id, idempotency_key,
    operation_type, entity_id, result_status, remote_version, accepted
  ) values (
    p_organization, p_terminal, v_operation, p_idempotency_key,
    p_operation_type, p_entity_id, 'accepted', p_remote_version, true
  );

  return jsonb_build_object(
    'accepted', true,
    'duplicate', false,
    'operation_id', v_operation,
    'operation_type', p_operation_type,
    'entity_id', p_entity_id,
    'idempotency_key', p_idempotency_key,
    'remote_version', p_remote_version,
    'applied_at', now()
  );
end;
$$;

create or replace function app.write_audit(
  p_action text,
  p_entity_type text,
  p_entity_id uuid,
  p_branch uuid default null,
  p_terminal uuid default null,
  p_profile uuid default null,
  p_device uuid default null,
  p_reason text default null,
  p_before jsonb default null,
  p_after jsonb default null
) returns void
language plpgsql security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.audit_logs(
    organization_id, branch_id, terminal_id, profile_id, customer_device_id,
    action, entity_type, entity_id, reason, before_json, after_json, occurred_at
  ) values (
    app.current_organization_id(), p_branch, p_terminal, p_profile, p_device,
    p_action, p_entity_type, p_entity_id, p_reason, p_before, p_after, now()
  );
end;
$$;

-- Instalación de roles y permisos -----------------------------------------

create or replace function app.install_default_roles(p_organization uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.permissions(code, description) values
    ('org.read', 'Ver datos básicos de la organización'),
    ('settings.read', 'Ver configuración, terminales y perfiles'),
    ('settings.manage', 'Administrar configuración, terminales y sucursales'),
    ('profiles.read', 'Ver perfiles de la organización'),
    ('profiles.manage', 'Crear y administrar perfiles y roles'),
    ('devices.manage', 'Emparejar y revocar tablets de clientes'),
    ('catalog.read', 'Ver catálogo y precios'),
    ('catalog.manage', 'Administrar catálogo y modificadores'),
    ('inventory.read', 'Ver existencias y movimientos'),
    ('inventory.manage', 'Ajustar inventario'),
    ('cash.read', 'Ver caja y movimientos'),
    ('cash.manage', 'Abrir, cerrar y ajustar caja'),
    ('tables.read', 'Ver mesas y sesiones'),
    ('tables.manage', 'Abrir y cerrar mesas y comandas'),
    ('sales.read', 'Ver ventas y pagos'),
    ('sales.create', 'Confirmar ventas y pagos'),
    ('production.read', 'Ver comandas de cocina y barra'),
    ('production.send', 'Enviar comandas a producción'),
    ('production.update', 'Actualizar estados de producción'),
    ('audit.read', 'Ver auditoría'),
    ('reports.read', 'Ver reportes'),
    ('sync.read', 'Ver operaciones y recibos de sincronización')
  on conflict (code) do nothing;

  insert into public.roles(organization_id, code, name, is_system) values
    (p_organization, 'org_admin', 'Administrador', true),
    (p_organization, 'manager', 'Gerente', true),
    (p_organization, 'cashier', 'Cajero', true),
    (p_organization, 'waiter', 'Mesonero', true),
    (p_organization, 'kitchen', 'Cocina', true),
    (p_organization, 'bar', 'Barra', true)
  on conflict (organization_id, code) do nothing;

  insert into public.role_permissions(role_id, permission_id, scope)
  select r.id, p.id, 'organization'
  from (values
    ('org_admin', 'org.read'), ('org_admin', 'settings.read'),
    ('org_admin', 'settings.manage'), ('org_admin', 'profiles.read'),
    ('org_admin', 'profiles.manage'), ('org_admin', 'devices.manage'),
    ('org_admin', 'catalog.read'), ('org_admin', 'catalog.manage'),
    ('org_admin', 'inventory.read'), ('org_admin', 'inventory.manage'),
    ('org_admin', 'cash.read'), ('org_admin', 'cash.manage'),
    ('org_admin', 'tables.read'), ('org_admin', 'tables.manage'),
    ('org_admin', 'sales.read'), ('org_admin', 'sales.create'),
    ('org_admin', 'production.read'), ('org_admin', 'production.send'),
    ('org_admin', 'production.update'), ('org_admin', 'audit.read'),
    ('org_admin', 'reports.read'), ('org_admin', 'sync.read'),
    ('manager', 'org.read'), ('manager', 'settings.read'),
    ('manager', 'settings.manage'), ('manager', 'profiles.read'),
    ('manager', 'devices.manage'), ('manager', 'catalog.read'),
    ('manager', 'catalog.manage'), ('manager', 'inventory.read'),
    ('manager', 'inventory.manage'), ('manager', 'cash.read'),
    ('manager', 'cash.manage'), ('manager', 'tables.read'),
    ('manager', 'tables.manage'), ('manager', 'sales.read'),
    ('manager', 'sales.create'), ('manager', 'production.read'),
    ('manager', 'production.send'), ('manager', 'production.update'),
    ('manager', 'audit.read'), ('manager', 'reports.read'),
    ('manager', 'sync.read'),
    ('cashier', 'org.read'), ('cashier', 'settings.read'),
    ('cashier', 'profiles.read'), ('cashier', 'catalog.read'),
    ('cashier', 'inventory.read'), ('cashier', 'cash.read'),
    ('cashier', 'cash.manage'), ('cashier', 'tables.read'),
    ('cashier', 'sales.read'), ('cashier', 'sales.create'),
    ('cashier', 'production.read'),
    ('waiter', 'org.read'), ('waiter', 'settings.read'),
    ('waiter', 'profiles.read'), ('waiter', 'catalog.read'),
    ('waiter', 'tables.read'), ('waiter', 'tables.manage'),
    ('waiter', 'sales.read'), ('waiter', 'sales.create'),
    ('waiter', 'production.read'), ('waiter', 'production.send'),
    ('kitchen', 'org.read'), ('kitchen', 'settings.read'),
    ('kitchen', 'profiles.read'), ('kitchen', 'catalog.read'),
    ('kitchen', 'tables.read'), ('kitchen', 'production.read'),
    ('kitchen', 'production.update'),
    ('bar', 'org.read'), ('bar', 'settings.read'),
    ('bar', 'profiles.read'), ('bar', 'catalog.read'),
    ('bar', 'tables.read'), ('bar', 'production.read'),
    ('bar', 'production.update')
  ) as v(role_code, permission_code)
  join public.roles r
    on r.organization_id = p_organization and r.code = v.role_code
  join public.permissions p on p.code = v.permission_code
  on conflict do nothing;
end;
$$;

-- RLS ---------------------------------------------------------------------

alter table public.organizations enable row level security;
alter table public.branches enable row level security;
alter table public.warehouses enable row level security;
alter table public.terminals enable row level security;
alter table public.profiles enable row level security;
alter table public.profile_branches enable row level security;
alter table public.roles enable row level security;
alter table public.permissions enable row level security;
alter table public.profile_roles enable row level security;
alter table public.role_permissions enable row level security;
alter table public.cash_registers enable row level security;
alter table public.cash_sessions enable row level security;
alter table public.cash_movements enable row level security;
alter table public.exchange_rates enable row level security;
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.product_variants enable row level security;
alter table public.product_modifiers enable row level security;
alter table public.inventory_balances enable row level security;
alter table public.inventory_movements enable row level security;
alter table public.inventory_reservations enable row level security;
alter table public.dining_tables enable row level security;
alter table public.dining_sessions enable row level security;
alter table public.dining_session_items enable row level security;
alter table public.production_orders enable row level security;
alter table public.production_order_items enable row level security;
alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.payments enable row level security;
alter table public.audit_logs enable row level security;
alter table public.sync_operations enable row level security;
alter table public.sync_receipts enable row level security;
alter table public.sync_events enable row level security;
alter table public.customer_devices enable row level security;
alter table public.device_pairing_codes enable row level security;
alter table public.customer_device_sessions enable row level security;
alter table public.customer_table_bindings enable row level security;
alter table public.customer_orders enable row level security;
alter table public.customer_order_items enable row level security;
alter table public.customer_order_modifiers enable row level security;

create policy organizations_select on public.organizations
  for select to authenticated
  using (id = app.current_organization_id()
         and app.has_permission_in(id, 'org.read'));

create policy branches_select on public.branches
  for select to authenticated
  using (app.branch_allowed(organization_id, id)
         and app.has_permission_in(organization_id, 'settings.read'));

create policy warehouses_select on public.warehouses
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'settings.read'));

create policy terminals_select on public.terminals
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'settings.read'));

create policy profiles_self_select on public.profiles
  for select to authenticated
  using (id = app.current_profile_id());

create policy profiles_staff_select on public.profiles
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'profiles.read'));

create policy profile_branches_select on public.profile_branches
  for select to authenticated
  using ((profile_id = app.current_profile_id()
          or app.has_permission_in(organization_id, 'settings.read'))
         and organization_id = app.current_organization_id());

create policy roles_select on public.roles
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'settings.read'));

create policy permissions_select on public.permissions
  for select to authenticated
  using (app.current_profile_id() is not null);

create policy profile_roles_select on public.profile_roles
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and (profile_id = app.current_profile_id()
              or app.has_permission_in(organization_id, 'settings.read')));

create policy role_permissions_select on public.role_permissions
  for select to authenticated
  using (exists (
    select 1 from public.roles r
    where r.id = role_id
      and r.organization_id = app.current_organization_id()
      and app.has_permission_in(r.organization_id, 'settings.read')
  ));

create policy cash_registers_select on public.cash_registers
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'cash.read'));

create policy cash_sessions_select on public.cash_sessions
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'cash.read'));

create policy cash_movements_select on public.cash_movements
  for select to authenticated
  using (app.has_permission_in(organization_id, 'cash.read')
         and exists (
           select 1 from public.cash_sessions cs
           where cs.id = cash_session_id
             and app.branch_allowed(cs.organization_id, cs.branch_id)
         ));

create policy exchange_rates_select on public.exchange_rates
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'settings.read'));

create policy categories_select on public.categories
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'catalog.read'));

create policy products_select on public.products
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'catalog.read'));

create policy product_variants_select on public.product_variants
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'catalog.read'));

create policy product_modifiers_select on public.product_modifiers
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'catalog.read'));

create policy inventory_balances_select on public.inventory_balances
  for select to authenticated
  using (app.has_permission_in(organization_id, 'inventory.read')
         and exists (
           select 1 from public.warehouses w
           where w.id = warehouse_id
             and app.branch_allowed(w.organization_id, w.branch_id)
         ));

create policy inventory_movements_select on public.inventory_movements
  for select to authenticated
  using (app.has_permission_in(organization_id, 'inventory.read')
         and exists (
           select 1 from public.warehouses w
           where w.id = warehouse_id
             and app.branch_allowed(w.organization_id, w.branch_id)
         ));

create policy inventory_reservations_select on public.inventory_reservations
  for select to authenticated
  using (app.has_permission_in(organization_id, 'inventory.read')
         and exists (
           select 1 from public.warehouses w
           where w.id = warehouse_id
             and app.branch_allowed(w.organization_id, w.branch_id)
         ));

create policy dining_tables_select on public.dining_tables
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'tables.read'));

create policy dining_sessions_select on public.dining_sessions
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'tables.read'));

create policy dining_session_items_select on public.dining_session_items
  for select to authenticated
  using (app.has_permission_in(organization_id, 'tables.read')
         and exists (
           select 1 from public.dining_sessions ds
           where ds.id = dining_session_id
             and app.branch_allowed(ds.organization_id, ds.branch_id)
         ));

create policy production_orders_select on public.production_orders
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'production.read'));

create policy production_order_items_select on public.production_order_items
  for select to authenticated
  using (app.has_permission_in(organization_id, 'production.read')
         and exists (
           select 1 from public.production_orders po
           where po.id = production_order_id
             and app.branch_allowed(po.organization_id, po.branch_id)
         ));

create policy sales_select on public.sales
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'sales.read'));

create policy sale_items_select on public.sale_items
  for select to authenticated
  using (app.has_permission_in(organization_id, 'sales.read')
         and exists (
           select 1 from public.sales s
           where s.id = sale_id
             and app.branch_allowed(s.organization_id, s.branch_id)
         ));

create policy payments_select on public.payments
  for select to authenticated
  using (app.has_permission_in(organization_id, 'sales.read')
         and exists (
           select 1 from public.sales s
           where s.id = sale_id
             and app.branch_allowed(s.organization_id, s.branch_id)
         ));

create policy audit_logs_select on public.audit_logs
  for select to authenticated
  using (app.has_permission_in(organization_id, 'audit.read')
         and (branch_id is null
              or app.branch_allowed(organization_id, branch_id)));

create policy sync_operations_select on public.sync_operations
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'sync.read'));

create policy sync_receipts_select on public.sync_receipts
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'sync.read'));

create policy sync_events_select on public.sync_events
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'sync.read'));

create policy customer_devices_select on public.customer_devices
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'devices.manage'));

create policy pairing_codes_select on public.device_pairing_codes
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'devices.manage'));

create policy customer_bindings_select on public.customer_table_bindings
  for select to authenticated
  using (app.has_permission_in(organization_id, 'devices.manage')
         and exists (
           select 1 from public.dining_tables t
           where t.id = dining_table_id
             and app.branch_allowed(t.organization_id, t.branch_id)
         ));

create policy customer_orders_select on public.customer_orders
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'tables.read'));

create policy customer_order_items_select on public.customer_order_items
  for select to authenticated
  using (app.has_permission_in(organization_id, 'tables.read')
         and exists (
           select 1 from public.customer_orders o
           where o.id = customer_order_id
             and app.branch_allowed(o.organization_id, o.branch_id)
         ));

create policy customer_order_modifiers_select on public.customer_order_modifiers
  for select to authenticated
  using (app.has_permission_in(organization_id, 'tables.read')
         and exists (
           select 1
           from public.customer_order_items i
           join public.customer_orders o on o.id = i.customer_order_id
           where i.id = customer_order_item_id
             and app.branch_allowed(o.organization_id, o.branch_id)
         ));

-- customer_device_sessions no tiene política: acceso solo por RPC con token.

-- Privilegios -------------------------------------------------------------

revoke all on all tables in schema public from anon;
revoke all on all tables in schema public from authenticated;
grant select on all tables in schema public to authenticated;
grant usage on schema app to authenticated, anon;

alter default privileges for role postgres in schema public
  revoke insert, update, delete, truncate on tables from anon, authenticated;

grant execute on all functions in schema app to authenticated;


-- ============================================================================
-- MIGRACION: 20261126090200_0003_commercial_rpc.sql
-- ============================================================================

-- 0003: RPC comerciales atómicas.
-- Reglas comunes: perfil activo, permiso efectivo, terminal vigente, clave
-- idempotente y recibo correlacionado. Los conflictos comerciales se registran
-- y se devuelven como {accepted:false}; los fallos de autorización se elevan.

create or replace function app.new_token() returns text
language sql volatile
set search_path = public, extensions, pg_temp
as $$ select encode(extensions.gen_random_bytes(32), 'hex'); $$;

create or replace function app.hash_token(p_value text) returns text
language sql immutable
set search_path = public, extensions, pg_temp
as $$ select encode(extensions.digest(p_value, 'sha256'), 'hex'); $$;

create or replace function app.finish_conflict(
  p_organization uuid,
  p_terminal uuid,
  p_operation_type text,
  p_key text,
  p_schema_version text,
  p_payload jsonb,
  p_hint text,
  p_message text
) returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_operation uuid;
begin
  if p_key is null or p_key = '' then
    return jsonb_build_object('accepted', false, 'code', p_hint, 'message', p_message);
  end if;

  insert into public.sync_operations(
    organization_id, terminal_id, operation_type, entity_type, entity_id,
    idempotency_key, schema_version, payload, status, conflict_code
  ) values (
    p_organization, p_terminal, p_operation_type, 'operation', gen_random_uuid(),
    p_key, coalesce(p_schema_version, 'unknown'), coalesce(p_payload, '{}'::jsonb),
    'CONFLICT', p_hint
  )
  on conflict (organization_id, idempotency_key) do update
    set status = 'CONFLICT', conflict_code = excluded.conflict_code
  returning id into v_operation;

  insert into public.audit_logs(
    organization_id, terminal_id, profile_id, action, entity_type, entity_id,
    reason, after_json, occurred_at
  ) values (
    p_organization, p_terminal, app.current_profile_id(),
    'SYNC_OPERATION_CONFLICT', p_operation_type, v_operation, p_hint,
    jsonb_build_object('code', p_hint, 'message', p_message), now()
  );

  return jsonb_build_object(
    'accepted', false,
    'code', p_hint,
    'message', p_message,
    'operation_id', v_operation,
    'idempotency_key', p_key
  );
end;
$$;

-- Terminales --------------------------------------------------------------

create or replace function public.rpc_register_terminal(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_branch uuid := (p_payload->>'branch_id')::uuid;
  v_terminal uuid;
  v_token text := app.new_token();
  v_key text := p_payload->>'idempotency_key';
begin
  perform app.assert_permission('settings.manage');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  if exists (select 1 from public.sync_receipts r
             where r.organization_id = v_org and r.idempotency_key = v_key) then
    return app.lookup_receipt(v_org, v_key);
  end if;
  if not exists (select 1 from public.branches b
                 where b.id = v_branch and b.organization_id = v_org) then
    perform app.conflict('BRANCH_INVALID', 'Sucursal inexistente');
  end if;

  insert into public.terminals(
    organization_id, branch_id, name, token_hash, platform, app_version, status
  ) values (
    v_org, v_branch, p_payload->>'name', app.hash_token(v_token),
    p_payload->>'platform', p_payload->>'app_version', 'active'
  ) returning id into v_terminal;

  perform app.write_audit(
    'TERMINAL_REGISTERED', 'terminal', v_terminal, v_branch, v_terminal, v_profile,
    null, null, null, jsonb_build_object('name', p_payload->>'name')
  );

  return app.record_receipt(
    v_org, v_terminal, 'register_terminal', 'terminal', v_terminal, v_key,
    'terminal.v1', p_payload, 1
  ) || jsonb_build_object('terminal_token', v_token);
end;
$$;

create or replace function public.rpc_revoke_terminal(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_terminal uuid := (p_payload->>'terminal_id')::uuid;
  v_key text := p_payload->>'idempotency_key';
  v_branch uuid;
begin
  perform app.assert_permission('settings.manage');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  if app.lookup_receipt(v_org, v_key) is not null then
    return app.lookup_receipt(v_org, v_key);
  end if;

  update public.terminals
     set status = 'revoked', revoked_at = now()
   where id = v_terminal and organization_id = v_org and status = 'active'
   returning branch_id into v_branch;
  if v_branch is null then
    perform app.conflict('TERMINAL_INVALID', 'Terminal inexistente o ya revocado');
  end if;

  perform app.write_audit(
    'TERMINAL_REVOKED', 'terminal', v_terminal, v_branch, v_terminal, v_profile
  );
  return app.record_receipt(
    v_org, v_terminal, 'revoke_terminal', 'terminal', v_terminal, v_key,
    'terminal.v1', p_payload, 1
  );
end;
$$;

-- Venta -------------------------------------------------------------------

create or replace function public.rpc_confirm_sale(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_sale_id uuid := (p_payload->'sale'->>'id')::uuid;
  v_branch uuid := (p_payload->'sale'->>'branch_id')::uuid;
  v_terminal uuid := (p_payload->'sale'->>'terminal_id')::uuid;
  v_cash uuid := nullif(p_payload->'sale'->>'cash_session_id', '')::uuid;
  v_dining uuid := nullif(p_payload->'sale'->>'dining_session_id', '')::uuid;
  v_currency text := p_payload->'sale'->>'total_currency';
  v_total bigint := (p_payload->'sale'->>'total_minor')::bigint;
  v_items jsonb := coalesce(p_payload->'items', '[]'::jsonb);
  v_payments jsonb := coalesce(p_payload->'payments', '[]'::jsonb);
  v_consumptions jsonb := coalesce(p_payload->'inventory_consumptions', '[]'::jsonb);
  v_receipt jsonb;
  v_item jsonb;
  v_payment jsonb;
  v_consumption jsonb;
  v_index integer := 0;
  v_qty numeric;
  v_price bigint;
  v_line bigint;
  v_sum bigint := 0;
  v_paid bigint := 0;
  v_variant record;
  v_balance record;
  v_hint text;
  v_message text;
  v_table uuid;
begin
  perform app.assert_permission('sales.create');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then
    return v_receipt;
  end if;

  begin
    if v_schema is distinct from 'sale.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba sale.v1');
    end if;
    perform app.assert_active_terminal(v_terminal, v_branch);

    if jsonb_array_length(v_items) = 0 then
      perform app.conflict('ITEM_INVALID', 'La venta requiere al menos una línea');
    end if;
    if jsonb_array_length(v_payments) = 0 then
      perform app.conflict('PAYMENT_INVALID', 'La venta requiere al menos un pago');
    end if;

    for v_item in select * from jsonb_array_elements(v_items) loop
      v_qty := (v_item->>'quantity')::numeric;
      if v_qty is null or v_qty <= 0 then
        perform app.conflict('ITEM_INVALID', 'Cantidad inválida');
      end if;

      select v.id, v.price_minor, v.active, v.deleted_at,
             p.name, p.base_currency, p.active as product_active,
             p.deleted_at as product_deleted, p.is_synthetic
        into v_variant
        from public.product_variants v
        join public.products p on p.id = v.product_id
       where v.id = (v_item->>'variant_id')::uuid
         and v.organization_id = v_org;

      if not found or not v_variant.active or v_variant.deleted_at is not null
         or not v_variant.product_active or v_variant.product_deleted is not null
         or v_variant.is_synthetic then
        perform app.conflict('ITEM_INVALID', 'Variante inexistente, inactiva o sintética');
      end if;
      if v_variant.base_currency <> v_currency then
        perform app.conflict('CURRENCY_MISMATCH', 'Moneda de línea distinta a la venta');
      end if;
      if (v_item->>'unit_price_minor')::bigint <> v_variant.price_minor then
        perform app.conflict(
          'PRICE_CHANGED',
          format('Precio vigente %s distinto al enviado %s',
                 v_variant.price_minor, v_item->>'unit_price_minor')
        );
      end if;

      v_price := v_variant.price_minor;
      v_line := round(v_price * v_qty)::bigint;
      v_sum := v_sum + v_line;
    end loop;

    if v_sum <> v_total then
      perform app.conflict('TOTAL_MISMATCH', 'El total no coincide con las líneas');
    end if;

    for v_payment in select * from jsonb_array_elements(v_payments) loop
      if (v_payment->>'amount_minor')::bigint <= 0 then
        perform app.conflict('PAYMENT_INVALID', 'Importe de pago inválido');
      end if;
      if (v_payment->>'currency_code') <> v_currency then
        perform app.conflict('PAYMENT_CURRENCY_MISMATCH', 'Moneda de pago distinta');
      end if;
      v_paid := v_paid + (v_payment->>'amount_minor')::bigint;
    end loop;
    if v_paid <> v_total then
      perform app.conflict('PAYMENT_MISMATCH', 'Los pagos no igualan el total');
    end if;

    if v_cash is not null and not exists (
      select 1 from public.cash_sessions cs
      where cs.id = v_cash and cs.organization_id = v_org
        and cs.terminal_id = v_terminal and cs.status = 'OPEN'
    ) then
      perform app.conflict('CASH_SESSION_INVALID', 'Sesión de caja cerrada o ajena');
    end if;
    if v_cash is null and exists (
      select 1 from jsonb_array_elements(v_payments) e
      where upper(e->>'method') like 'EFECTIVO%'
    ) then
      perform app.conflict('CASH_SESSION_REQUIRED', 'Pago en efectivo requiere caja abierta');
    end if;

    if v_dining is not null then
      select ds.dining_table_id into v_table
        from public.dining_sessions ds
        join public.dining_tables dt on dt.id = ds.dining_table_id
       where ds.id = v_dining
         and ds.organization_id = v_org
         and ds.branch_id = v_branch
         and ds.status = 'OPEN'
         and dt.branch_id = v_branch
       for update of ds;
      if v_table is null then
        perform app.conflict('DINING_SESSION_INVALID', 'Sesión de mesa cerrada o ajena');
      end if;
    end if;

    insert into public.sales(
      id, organization_id, branch_id, terminal_id, cash_session_id,
      dining_session_id, sale_number, status, sale_kind, total_currency,
      total_minor, exchange_rate_snapshot_id, beta_origin_id, idempotency_key,
      created_by, closed_at
    ) values (
      v_sale_id, v_org, v_branch, v_terminal, v_cash, v_dining,
      p_payload->'sale'->>'sale_number', 'paid',
      case when v_dining is null then 'direct' else 'dining' end,
      v_currency, v_total,
      nullif(p_payload->'sale'->>'exchange_rate_snapshot_id', '')::uuid,
      p_payload->'sale'->>'beta_origin_id', v_key, v_profile, now()
    );

    for v_item in select * from jsonb_array_elements(v_items) loop
      select p.name into v_variant
        from public.product_variants v
        join public.products p on p.id = v.product_id
       where v.id = (v_item->>'variant_id')::uuid;

      insert into public.sale_items(
        id, organization_id, sale_id, variant_id, product_name, quantity,
        unit_price_minor, subtotal_minor, tax_minor, line_currency
      ) values (
        coalesce(nullif(v_item->>'id', '')::uuid, gen_random_uuid()),
        v_org, v_sale_id, (v_item->>'variant_id')::uuid, v_variant.name,
        (v_item->>'quantity')::numeric,
        round((v_item->>'unit_price_minor')::bigint * (v_item->>'quantity')::numeric)::bigint,
        round((v_item->>'unit_price_minor')::bigint * (v_item->>'quantity')::numeric)::bigint,
        coalesce((v_item->>'tax_minor')::bigint, 0), v_currency
      );
    end loop;

    v_index := 0;
    for v_payment in select * from jsonb_array_elements(v_payments) loop
      v_index := v_index + 1;
      insert into public.payments(
        id, organization_id, sale_id, method, amount_minor, currency_code,
        exchange_rate_snapshot_id, original_amount_minor, original_currency_code,
        reference, status, idempotency_key
      ) values (
        coalesce(nullif(v_payment->>'id', '')::uuid, gen_random_uuid()),
        v_org, v_sale_id, v_payment->>'method',
        (v_payment->>'amount_minor')::bigint, v_payment->>'currency_code',
        nullif(v_payment->>'exchange_rate_snapshot_id', '')::uuid,
        coalesce((v_payment->>'original_amount_minor')::bigint,
                 (v_payment->>'amount_minor')::bigint),
        coalesce(v_payment->>'original_currency_code', v_payment->>'currency_code'),
        v_payment->>'reference', 'confirmed',
        v_key || ':pay:' || v_index
      );

      if v_cash is not null and upper(v_payment->>'method') like 'EFECTIVO%' then
        insert into public.cash_movements(
          id, organization_id, cash_session_id, movement_type, category,
          amount_minor, currency_code, sale_id, reason, idempotency_key, created_by
        ) values (
          gen_random_uuid(), v_org, v_cash, 'income', 'sale',
          (v_payment->>'amount_minor')::bigint, v_payment->>'currency_code',
          v_sale_id, 'Cobro de venta', v_key || ':cash:' || v_index, v_profile
        );
      end if;
    end loop;

    for v_consumption in select * from jsonb_array_elements(v_consumptions) loop
      v_qty := (v_consumption->>'quantity')::numeric;
      select b.id, b.quantity_minor, b.reserved_minor, b.version
        into v_balance
        from public.inventory_balances b
       where b.organization_id = v_org
         and b.warehouse_id = (v_consumption->>'warehouse_id')::uuid
         and b.variant_id = (v_consumption->>'variant_id')::uuid
       for update;

      if not found or v_balance.quantity_minor - v_balance.reserved_minor < v_qty then
        perform app.conflict('INSUFFICIENT_STOCK', 'Existencias insuficientes para consumir');
      end if;

      update public.inventory_balances
         set quantity_minor = quantity_minor - v_qty,
             reserved_minor = greatest(0, reserved_minor - v_qty),
             version = version + 1,
             updated_at = now()
       where id = v_balance.id;

      insert into public.inventory_movements(
        id, organization_id, warehouse_id, variant_id, sale_id, movement_type,
        quantity_minor, reason, source_terminal_id, idempotency_key,
        before_version, created_by
      ) values (
        gen_random_uuid(), v_org, (v_consumption->>'warehouse_id')::uuid,
        (v_consumption->>'variant_id')::uuid, v_sale_id, 'SALE_CONSUMPTION',
        -v_qty, 'Consumo por venta', v_terminal,
        v_key || ':inv:' || (v_consumption->>'variant_id') || ':' ||
        (v_consumption->>'warehouse_id'),
        v_balance.version, v_profile
      );
    end loop;

    if v_dining is not null then
      update public.dining_sessions
         set status = 'CLOSED', closed_at = now(), sale_id = v_sale_id,
             base_version = base_version + 1
       where id = v_dining
      ;
      update public.dining_tables
         set status = 'FREE', updated_at = now(), version = version + 1
       where id = v_table;
    end if;

    perform app.write_audit(
      'SALE_CONFIRMED_REMOTE', 'sale', v_sale_id, v_branch, v_terminal, v_profile,
      null, null, null,
      jsonb_build_object('total_minor', v_total, 'currency', v_currency,
                         'dining_session_id', v_dining)
    );

    return app.record_receipt(
      v_org, v_terminal, 'confirm_sale', 'sale', v_sale_id, v_key,
      'sale.v1', p_payload, 1
    );
  exception
    when unique_violation then
      v_receipt := app.lookup_receipt(v_org, v_key);
      if v_receipt is not null then
        return v_receipt;
      end if;
      raise;
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, v_terminal, 'confirm_sale', v_key, v_schema, p_payload,
          v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;

-- Inventario --------------------------------------------------------------

create or replace function public.rpc_adjust_inventory(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_warehouse uuid := (p_payload->>'warehouse_id')::uuid;
  v_variant uuid := (p_payload->>'variant_id')::uuid;
  v_delta bigint := (p_payload->>'quantity_delta_minor')::bigint;
  v_balance uuid;
  v_quantity bigint;
  v_reserved bigint;
  v_version bigint;
  v_receipt jsonb;
  v_hint text;
  v_message text;
begin
  perform app.assert_permission('inventory.manage');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  begin
    if v_schema is distinct from 'inventory.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba inventory.v1');
    end if;
    if v_delta = 0 then
      perform app.conflict('VALIDATION', 'El ajuste no puede ser cero');
    end if;
    if not exists (select 1 from public.warehouses w
                   where w.id = v_warehouse and w.organization_id = v_org) then
      perform app.conflict('WAREHOUSE_INVALID', 'Almacén inexistente');
    end if;
    if not exists (select 1 from public.product_variants v
                   where v.id = v_variant and v.organization_id = v_org) then
      perform app.conflict('VARIANT_INVALID', 'Variante inexistente');
    end if;

    insert into public.inventory_balances(
      organization_id, warehouse_id, variant_id, quantity_minor
    ) values (v_org, v_warehouse, v_variant, 0)
    on conflict (warehouse_id, variant_id) do nothing;

    select id, quantity_minor, reserved_minor, version
      into v_balance, v_quantity, v_reserved, v_version
      from public.inventory_balances
     where warehouse_id = v_warehouse and variant_id = v_variant
     for update;

    if v_quantity + v_delta < v_reserved then
      perform app.conflict('INSUFFICIENT_STOCK',
        'El ajuste dejaría menos existencias que reservas activas');
    end if;

    update public.inventory_balances
       set quantity_minor = quantity_minor + v_delta,
           version = version + 1, updated_at = now()
     where id = v_balance;

    insert into public.inventory_movements(
      organization_id, warehouse_id, variant_id, movement_type, quantity_minor,
      reason, source_terminal_id, idempotency_key, before_version, created_by
    ) values (
      v_org, v_warehouse, v_variant, 'ADJUSTMENT', v_delta,
      p_payload->>'reason',
      nullif(p_payload->>'terminal_id', '')::uuid,
      v_key, v_version, v_profile
    );

    perform app.write_audit(
      'INVENTORY_ADJUSTED', 'inventory_balance', v_balance,
      null, null, v_profile, null, p_payload->>'reason', null,
      jsonb_build_object('quantity_delta_minor', v_delta)
    );

    return app.record_receipt(
      v_org, nullif(p_payload->>'terminal_id', '')::uuid, 'adjust_inventory',
      'inventory_balance', v_balance, v_key, 'inventory.v1', p_payload, 1
    );
  exception
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, nullif(p_payload->>'terminal_id', '')::uuid, 'adjust_inventory',
          v_key, v_schema, p_payload, v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;

-- Caja --------------------------------------------------------------------

create or replace function public.rpc_open_cash_session(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_register uuid := (p_payload->>'cash_register_id')::uuid;
  v_terminal uuid := (p_payload->>'terminal_id')::uuid;
  v_branch uuid;
  v_session uuid;
  v_receipt jsonb;
  v_hint text;
  v_message text;
begin
  perform app.assert_permission('cash.manage');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  begin
    if v_schema is distinct from 'cash.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba cash.v1');
    end if;
    select branch_id into v_branch from public.cash_registers
     where id = v_register and organization_id = v_org and status = 'active';
    if v_branch is null then
      perform app.conflict('REGISTER_INVALID', 'Caja inexistente o inactiva');
    end if;
    perform app.assert_active_terminal(v_terminal, v_branch);
    if exists (select 1 from public.cash_sessions cs
               where cs.cash_register_id = v_register and cs.status = 'OPEN') then
      perform app.conflict('CASH_SESSION_OPEN', 'La caja ya tiene una sesión abierta');
    end if;

    insert into public.cash_sessions(
      organization_id, branch_id, cash_register_id, terminal_id, profile_id,
      opening_minor, status, idempotency_key
    ) values (
      v_org, v_branch, v_register, v_terminal, v_profile,
      coalesce(p_payload->'opening_minor', '{}'::jsonb), 'OPEN', v_key
    ) returning id into v_session;

    perform app.write_audit(
      'CASH_SESSION_OPENED', 'cash_session', v_session, v_branch, v_terminal,
      v_profile, null, null, null, p_payload->'opening_minor'
    );
    return app.record_receipt(
      v_org, v_terminal, 'open_cash_session', 'cash_session', v_session,
      v_key, 'cash.v1', p_payload, 1
    );
  exception
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, v_terminal, 'open_cash_session', v_key, v_schema, p_payload,
          v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;

create or replace function public.rpc_close_cash_session(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_session uuid := (p_payload->>'cash_session_id')::uuid;
  v_register uuid;
  v_branch uuid;
  v_expected bigint := 0;
  v_closing bigint;
  v_receipt jsonb;
  v_hint text;
  v_message text;
begin
  perform app.assert_permission('cash.manage');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  begin
    if v_schema is distinct from 'cash.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba cash.v1');
    end if;

    select cash_register_id, branch_id into v_register, v_branch
      from public.cash_sessions
     where id = v_session and organization_id = v_org and status = 'OPEN'
     for update;
    if v_register is null then
      perform app.conflict('CASH_SESSION_INVALID', 'Sesión de caja cerrada o ajena');
    end if;

    select coalesce(sum(amount_minor), 0) into v_expected
      from public.cash_movements
     where cash_session_id = v_session and currency_code = 'USD';

    v_closing := coalesce((p_payload->'closing_minor'->>'usd_minor')::bigint, v_expected);

    update public.cash_sessions
       set status = 'CLOSED', closed_at = now(),
           closing_minor = coalesce(p_payload->'closing_minor', '{}'::jsonb),
           expected_usd_minor = v_expected,
           difference_usd_minor = v_closing - v_expected,
           base_version = base_version + 1
     where id = v_session;

    perform app.write_audit(
      'CASH_SESSION_CLOSED', 'cash_session', v_session, v_branch, null,
      v_profile, null, null, null,
      jsonb_build_object('expected_usd_minor', v_expected,
                         'difference_usd_minor', v_closing - v_expected)
    );
    return app.record_receipt(
      v_org, null, 'close_cash_session', 'cash_session', v_session,
      v_key, 'cash.v1', p_payload, 1
    );
  exception
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, null, 'close_cash_session', v_key, v_schema, p_payload,
          v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;

-- Salón y producción ------------------------------------------------------

create or replace function public.rpc_open_dining_session(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_table uuid := (p_payload->>'dining_table_id')::uuid;
  v_terminal uuid := (p_payload->>'terminal_id')::uuid;
  v_branch uuid;
  v_session uuid;
  v_receipt jsonb;
  v_hint text;
  v_message text;
begin
  perform app.assert_permission('tables.manage');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  begin
    if v_schema is distinct from 'dining.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba dining.v1');
    end if;
    select branch_id into v_branch from public.dining_tables
     where id = v_table and organization_id = v_org and active;
    if v_branch is null then
      perform app.conflict('TABLE_INVALID', 'Mesa inexistente o inactiva');
    end if;
    perform app.assert_active_terminal(v_terminal, v_branch);
    if exists (select 1 from public.dining_sessions ds
               where ds.dining_table_id = v_table and ds.status = 'OPEN') then
      perform app.conflict('DINING_SESSION_OPEN', 'La mesa ya tiene una sesión abierta');
    end if;

    insert into public.dining_sessions(
      organization_id, branch_id, dining_table_id, terminal_id, profile_id,
      status, idempotency_key
    ) values (
      v_org, v_branch, v_table, v_terminal, v_profile, 'OPEN', v_key
    ) returning id into v_session;

    update public.dining_tables
       set status = 'OCCUPIED', updated_at = now(), version = version + 1
     where id = v_table;

    perform app.write_audit(
      'DINING_SESSION_OPENED', 'dining_session', v_session, v_branch, v_terminal,
      v_profile
    );
    return app.record_receipt(
      v_org, v_terminal, 'open_dining_session', 'dining_session', v_session,
      v_key, 'dining.v1', p_payload, 1
    );
  exception
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, v_terminal, 'open_dining_session', v_key, v_schema, p_payload,
          v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;

create or replace function public.rpc_add_dining_item(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_session uuid := (p_payload->>'dining_session_id')::uuid;
  v_variant uuid := (p_payload->>'variant_id')::uuid;
  v_qty numeric := (p_payload->>'quantity')::numeric;
  v_item uuid := gen_random_uuid();
  v_branch uuid;
  v_record record;
  v_receipt jsonb;
  v_hint text;
  v_message text;
begin
  perform app.assert_permission('tables.manage');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  begin
    if v_schema is distinct from 'dining.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba dining.v1');
    end if;
    if v_qty is null or v_qty <= 0 then
      perform app.conflict('ITEM_INVALID', 'Cantidad inválida');
    end if;
    select branch_id into v_branch from public.dining_sessions
     where id = v_session and organization_id = v_org and status = 'OPEN';
    if v_branch is null then
      perform app.conflict('DINING_SESSION_INVALID', 'Sesión cerrada o ajena');
    end if;

    select v.price_minor, p.name, p.base_currency, p.fulfillment_station
      into v_record
      from public.product_variants v
      join public.products p on p.id = v.product_id
     where v.id = v_variant and v.organization_id = v_org
       and v.active and v.deleted_at is null
       and p.active and p.deleted_at is null;
    if v_record.price_minor is null then
      perform app.conflict('ITEM_INVALID', 'Variante inexistente o inactiva');
    end if;

    insert into public.dining_session_items(
      id, organization_id, dining_session_id, variant_id, product_name,
      quantity, unit_price_minor, currency_code, fulfillment_station, notes
    ) values (
      v_item, v_org, v_session, v_variant, v_record.name, v_qty,
      v_record.price_minor, v_record.base_currency, v_record.fulfillment_station,
      p_payload->>'notes'
    );

    perform app.write_audit(
      'DINING_ITEM_ADDED', 'dining_session_item', v_item, v_branch, null,
      v_profile, null, null, null,
      jsonb_build_object('quantity', v_qty, 'variant_id', v_variant)
    );
    return app.record_receipt(
      v_org, null, 'add_dining_item', 'dining_session_item', v_item,
      v_key, 'dining.v1', p_payload, 1
    );
  exception
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, null, 'add_dining_item', v_key, v_schema, p_payload,
          v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;

create or replace function public.rpc_send_production(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_session uuid := (p_payload->>'dining_session_id')::uuid;
  v_station text := p_payload->>'station';
  v_table uuid;
  v_branch uuid;
  v_order uuid := gen_random_uuid();
  v_number text;
  v_count integer;
  v_receipt jsonb;
  v_hint text;
  v_message text;
begin
  perform app.assert_permission('production.send');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  begin
    if v_schema is distinct from 'production.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba production.v1');
    end if;
    if v_station not in ('KITCHEN', 'BAR') then
      perform app.conflict('STATION_INVALID', 'Estación inválida');
    end if;

    select dining_table_id, branch_id into v_table, v_branch
      from public.dining_sessions
     where id = v_session and organization_id = v_org and status = 'OPEN'
     for update;
    if v_table is null then
      perform app.conflict('DINING_SESSION_INVALID', 'Sesión cerrada o ajena');
    end if;

    select count(*) into v_count
      from public.dining_session_items
     where dining_session_id = v_session and fulfillment_station = v_station
       and status = 'PENDING';
    if v_count = 0 then
      perform app.conflict('NOTHING_TO_SEND', 'No hay líneas pendientes en la estación');
    end if;

    v_number := 'P-' || to_char(now(), 'YYMMDDHH24MISS')
                || '-' || left(v_station, 1) || '-' || floor(random() * 900 + 100);

    insert into public.production_orders(
      id, organization_id, branch_id, dining_session_id, dining_table_id,
      order_number, station, status, created_by
    ) values (
      v_order, v_org, v_branch, v_session, v_table, v_number, v_station,
      'PENDING', v_profile
    );

    insert into public.production_order_items(
      organization_id, production_order_id, dining_session_item_id
    )
    select v_org, v_order, i.id
      from public.dining_session_items i
     where i.dining_session_id = v_session
       and i.fulfillment_station = v_station
       and i.status = 'PENDING';

    update public.dining_session_items
       set status = 'SENT', sent_at = now()
     where dining_session_id = v_session
       and fulfillment_station = v_station
       and status = 'PENDING';

    perform app.write_audit(
      'PRODUCTION_ORDER_SENT', 'production_order', v_order, v_branch, null,
      v_profile, null, null, null,
      jsonb_build_object('station', v_station, 'lines', v_count)
    );
    return app.record_receipt(
      v_org, null, 'send_production', 'production_order', v_order,
      v_key, 'production.v1', p_payload, 1
    );
  exception
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, null, 'send_production', v_key, v_schema, p_payload,
          v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;

create or replace function public.rpc_update_production_status(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_order uuid := (p_payload->>'production_order_id')::uuid;
  v_status text := upper(p_payload->>'status');
  v_current text;
  v_branch uuid;
  v_receipt jsonb;
  v_hint text;
  v_message text;
begin
  perform app.assert_permission('production.update');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  begin
    if v_schema is distinct from 'production.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba production.v1');
    end if;

    select status, branch_id into v_current, v_branch
      from public.production_orders
     where id = v_order and organization_id = v_org
     for update;
    if v_current is null then
      perform app.conflict('PRODUCTION_INVALID', 'Comanda inexistente');
    end if;

    if not (
      (v_current = 'PENDING' and v_status in ('PREPARING', 'CANCELLED'))
      or (v_current = 'PREPARING' and v_status in ('READY', 'CANCELLED'))
      or (v_current = 'READY' and v_status = 'DELIVERED')
    ) then
      perform app.conflict(
        'TRANSITION_INVALID',
        format('Transición %s -> %s no permitida', v_current, v_status)
      );
    end if;

    update public.production_orders
       set status = v_status,
           ready_at = case when v_status = 'READY' then now() else ready_at end,
           delivered_at = case when v_status = 'DELIVERED' then now() else delivered_at end,
           updated_at = now(),
           base_version = base_version + 1
     where id = v_order;

    update public.dining_session_items i
       set status = v_status,
           updated_at = now()
      from public.production_order_items poi
     where poi.production_order_id = v_order
       and poi.dining_session_item_id = i.id;

    perform app.write_audit(
      'PRODUCTION_STATUS_CHANGED', 'production_order', v_order, v_branch, null,
      v_profile, null, null,
      jsonb_build_object('from', v_current), jsonb_build_object('to', v_status)
    );
    return app.record_receipt(
      v_org, null, 'update_production_status', 'production_order', v_order,
      v_key, 'production.v1', p_payload, 1
    );
  exception
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, null, 'update_production_status', v_key, v_schema, p_payload,
          v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;

grant execute on function public.rpc_register_terminal(jsonb) to authenticated;
grant execute on function public.rpc_revoke_terminal(jsonb) to authenticated;
grant execute on function public.rpc_confirm_sale(jsonb) to authenticated;
grant execute on function public.rpc_adjust_inventory(jsonb) to authenticated;
grant execute on function public.rpc_open_cash_session(jsonb) to authenticated;
grant execute on function public.rpc_close_cash_session(jsonb) to authenticated;
grant execute on function public.rpc_open_dining_session(jsonb) to authenticated;
grant execute on function public.rpc_add_dining_item(jsonb) to authenticated;
grant execute on function public.rpc_send_production(jsonb) to authenticated;
grant execute on function public.rpc_update_production_status(jsonb) to authenticated;


-- ============================================================================
-- MIGRACION: 20261126090300_0004_customer_sync.sql
-- ============================================================================

-- 0004: tablets de cliente, menú, pedidos de mesa y descarga incremental.
-- Las tablets no usan Supabase Auth: se identifican con un token opaco emitido
-- al canjear un código temporal de un solo uso. No reciben permisos de staff,
-- no acceden a tablas directas y solo operan sobre la mesa vinculada.
-- Los RPC de staff de 0003 ya están concedidos a authenticated; aquí se retira
-- el EXECUTE implícito de PUBLIC y se concede solo lo necesario a anon.

revoke execute on all functions in schema public from public;
alter default privileges for role postgres in schema public
  revoke execute on functions from public;

-- Contexto de dispositivo -------------------------------------------------

create or replace function app.issue_device_session(p_device uuid)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid;
  v_token text := app.new_token();
  v_session uuid;
  v_expires timestamptz := now() + interval '8 hours';
begin
  select d.organization_id into v_org
    from public.customer_devices d
   where d.id = p_device and d.status = 'ACTIVE';
  if v_org is null then
    perform app.conflict('DEVICE_INVALID', 'Dispositivo revocado o inexistente');
  end if;

  insert into public.customer_device_sessions(
    organization_id, customer_device_id, token_hash, expires_at
  ) values (
    v_org, p_device, app.hash_token(v_token), v_expires
  ) returning id into v_session;

  return jsonb_build_object(
    'session_id', v_session,
    'session_token', v_token,
    'session_expires_at', v_expires
  );
end;
$$;

create or replace function app.resolve_device(p_token text)
returns table (
  organization_id uuid,
  branch_id uuid,
  device_id uuid,
  table_id uuid,
  table_name text,
  session_id uuid
)
language plpgsql volatile security definer
set search_path = public, pg_temp
as $$
begin
  if p_token is null or length(p_token) < 16 then
    perform app.conflict('DEVICE_SESSION_INVALID', 'Token de dispositivo requerido');
  end if;

  return query
  select s.organization_id, d.branch_id, d.id, b.dining_table_id, t.name, s.id
    from public.customer_device_sessions s
    join public.customer_devices d on d.id = s.customer_device_id
    join public.customer_table_bindings b
      on b.customer_device_id = d.id and b.status = 'ACTIVE'
    join public.dining_tables t on t.id = b.dining_table_id
   where s.token_hash = app.hash_token(p_token)
     and s.status = 'ACTIVE'
     and s.expires_at > now()
     and d.status = 'ACTIVE';

  if not found then
    perform app.conflict(
      'DEVICE_SESSION_INVALID',
      'Sesión de dispositivo inválida, vencida o revocada'
    );
  end if;
end;
$$;

create or replace function public.rpc_renew_device_session(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_session uuid;
  v_expires timestamptz := now() + interval '8 hours';
begin
  select c.session_id into v_session
    from app.resolve_device(p_payload->>'session_token') c;

  update public.customer_device_sessions s
     set expires_at = v_expires,
         last_seen_at = now()
   where s.id = v_session;

  return jsonb_build_object(
    'accepted', true,
    'session_id', v_session,
    'session_expires_at', v_expires
  );
end;
$$;

create or replace function public.rpc_device_heartbeat(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_device uuid;
  v_session uuid;
begin
  select c.device_id, c.session_id into v_device, v_session
    from app.resolve_device(p_payload->>'session_token') c;

  update public.customer_device_sessions
     set last_seen_at = now()
   where id = v_session;
  update public.customer_devices
     set last_seen_at = now()
   where id = v_device;

  return jsonb_build_object('accepted', true, 'server_time', now());
end;
$$;

-- Pairing -----------------------------------------------------------------

create or replace function public.rpc_create_pairing_code(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_branch uuid := (p_payload->>'branch_id')::uuid;
  v_table uuid := (p_payload->>'dining_table_id')::uuid;
  v_table_name text;
  v_key text := p_payload->>'idempotency_key';
  v_receipt jsonb;
  v_ttl integer := coalesce((p_payload->>'ttl_minutes')::integer, 10);
  v_code text;
  v_pairing uuid;
  v_expires timestamptz;
  v_attempt integer;
begin
  perform app.assert_permission('devices.manage');
  if v_key is not null and v_key <> '' then
    v_receipt := app.lookup_receipt(v_org, v_key);
    if v_receipt is not null then
      return v_receipt || jsonb_build_object(
        'duplicate', true,
        'pairing_code_id', v_receipt->>'entity_id',
        'pairing_code', null
      );
    end if;
  end if;

  if v_ttl < 2 or v_ttl > 15 then
    perform app.conflict('VALIDATION', 'ttl_minutes debe estar entre 2 y 15');
  end if;

  select t.name into v_table_name
    from public.dining_tables t
   where t.id = v_table
     and t.branch_id = v_branch
     and t.organization_id = v_org
     and t.active;
  if v_table_name is null then
    perform app.conflict('TABLE_INVALID', 'Mesa inexistente o de otra sucursal');
  end if;
  if not app.branch_allowed(v_org, v_branch) then
    perform app.conflict('BRANCH_FORBIDDEN', 'Sucursal fuera del alcance del perfil');
  end if;

  update public.device_pairing_codes
     set status = 'REVOKED'
   where dining_table_id = v_table
     and status = 'ACTIVE';

  v_expires := now() + make_interval(mins => v_ttl);
  for v_attempt in 1..5 loop
    v_code := lpad(
      (((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint)
        % 90000000) + 10000000)::text,
      8, '0'
    );
    begin
      insert into public.device_pairing_codes(
        organization_id, branch_id, dining_table_id, code_hash,
        expires_at, created_by
      ) values (
        v_org, v_branch, v_table, app.hash_token(v_code),
        v_expires, v_profile
      ) returning id into v_pairing;
      exit;
    exception when unique_violation then
      if v_attempt = 5 then
        perform app.conflict('PAIRING_CODE_COLLISION', 'No se pudo generar un código único');
      end if;
    end;
  end loop;

  perform app.write_audit(
    'PAIRING_CODE_CREATED', 'device_pairing_code', v_pairing, v_branch, null,
    v_profile, null, null, null,
    jsonb_build_object('table_id', v_table, 'expires_at', v_expires)
  );

  v_receipt := jsonb_build_object(
    'accepted', true,
    'duplicate', false,
    'pairing_code_id', v_pairing,
    'pairing_code', v_code,
    'expires_at', v_expires,
    'branch_id', v_branch,
    'table', jsonb_build_object('id', v_table, 'name', v_table_name)
  );
  if v_key is not null and v_key <> '' then
    v_receipt := app.record_receipt(
      v_org, null, 'create_pairing_code', 'device_pairing_code', v_pairing,
      v_key, 'pairing.v1', jsonb_build_object('table_id', v_table), 1
    ) || v_receipt;
  end if;
  return v_receipt;
end;
$$;

create or replace function public.rpc_claim_pairing_code(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_code text := trim(coalesce(p_payload->>'pairing_code', ''));
  v_fingerprint text := p_payload->>'device_fingerprint';
  v_label text := nullif(trim(p_payload->>'label'), '');
  v_pairing uuid;
  v_org uuid;
  v_branch uuid;
  v_table uuid;
  v_table_name text;
  v_expires timestamptz;
  v_status text;
  v_device uuid;
  v_device_status text;
  v_fingerprint_hash text;
  v_session jsonb;
begin
  if v_code !~ '^[0-9]{8}$' then
    perform app.conflict('PAIRING_CODE_INVALID', 'Código de vinculación inválido');
  end if;
  if v_fingerprint is null or length(v_fingerprint) < 8 or length(v_fingerprint) > 200 then
    perform app.conflict('DEVICE_FINGERPRINT_INVALID', 'Huella de dispositivo inválida');
  end if;
  if v_label is not null and length(v_label) > 60 then
    perform app.conflict('VALIDATION', 'label excede 60 caracteres');
  end if;

  select c.id, c.organization_id, c.branch_id, c.dining_table_id,
         c.expires_at, c.status, t.name
    into v_pairing, v_org, v_branch, v_table, v_expires, v_status, v_table_name
    from public.device_pairing_codes c
    join public.dining_tables t on t.id = c.dining_table_id
   where c.code_hash = app.hash_token(v_code)
   for update of c;

  if v_pairing is null or v_status <> 'ACTIVE' then
    perform app.conflict('PAIRING_CODE_INVALID', 'Código inexistente o ya utilizado');
  end if;
  if v_expires <= now() then
    update public.device_pairing_codes set status = 'EXPIRED' where id = v_pairing;
    perform app.conflict('PAIRING_CODE_EXPIRED', 'Código de vinculación vencido');
  end if;

  v_fingerprint_hash := app.hash_token(v_fingerprint);

  select d.id, d.status into v_device, v_device_status
    from public.customer_devices d
   where d.organization_id = v_org
     and d.device_fingerprint_hash = v_fingerprint_hash
   for update;

  if v_device is null then
    insert into public.customer_devices(
      organization_id, branch_id, label, device_fingerprint_hash, last_seen_at
    ) values (
      v_org, v_branch, coalesce(v_label, 'Tablet ' || v_table_name),
      v_fingerprint_hash, now()
    ) returning id into v_device;
  elsif v_device_status = 'REVOKED' then
    perform app.conflict('DEVICE_REVOKED', 'Dispositivo revocado; requiere alta administrativa');
  else
    update public.customer_devices
       set label = coalesce(v_label, label),
           branch_id = v_branch,
           last_seen_at = now()
     where id = v_device;
    update public.customer_device_sessions
       set status = 'REVOKED', revoked_at = now()
     where customer_device_id = v_device and status = 'ACTIVE';
    update public.customer_table_bindings
       set status = 'REVOKED', revoked_at = now()
     where customer_device_id = v_device and status = 'ACTIVE';
  end if;

  insert into public.customer_table_bindings(
    organization_id, customer_device_id, dining_table_id
  ) values (
    v_org, v_device, v_table
  );

  update public.device_pairing_codes
     set status = 'USED', used_at = now(), claimed_device_id = v_device
   where id = v_pairing;

  insert into public.audit_logs(
    organization_id, branch_id, customer_device_id, action, entity_type,
    entity_id, after_json, occurred_at
  ) values (
    v_org, v_branch, v_device, 'DEVICE_PAIRED', 'customer_device',
    v_device,
    jsonb_build_object('pairing_code_id', v_pairing, 'table_id', v_table),
    now()
  );

  v_session := app.issue_device_session(v_device);
  return jsonb_build_object(
    'accepted', true,
    'duplicate', false,
    'device_id', v_device,
    'organization_id', v_org,
    'branch_id', v_branch,
    'table', jsonb_build_object('id', v_table, 'name', v_table_name)
  ) || v_session;
end;
$$;

create or replace function public.rpc_revoke_customer_device(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_device uuid := (p_payload->>'device_id')::uuid;
  v_key text := p_payload->>'idempotency_key';
  v_receipt jsonb;
  v_branch uuid;
begin
  perform app.assert_permission('devices.manage');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  update public.customer_devices d
     set status = 'REVOKED', revoked_at = now()
   where d.id = v_device and d.organization_id = v_org and d.status = 'ACTIVE'
   returning branch_id into v_branch;
  if v_branch is null then
    perform app.conflict('DEVICE_INVALID', 'Dispositivo inexistente o ya revocado');
  end if;

  update public.customer_device_sessions
     set status = 'REVOKED', revoked_at = now()
   where customer_device_id = v_device and status = 'ACTIVE';
  update public.customer_table_bindings
     set status = 'REVOKED', revoked_at = now()
   where customer_device_id = v_device and status = 'ACTIVE';

  perform app.write_audit(
    'DEVICE_REVOKED', 'customer_device', v_device, v_branch, null,
    v_profile, v_device, p_payload->>'reason', null,
    jsonb_build_object('status', 'REVOKED')
  );

  return app.record_receipt(
    v_org, null, 'revoke_customer_device', 'customer_device', v_device,
    v_key, 'device.v1', p_payload, 1
  ) || jsonb_build_object('device_id', v_device, 'status', 'REVOKED');
end;
$$;

-- Menú --------------------------------------------------------------------

create or replace function public.rpc_device_menu(p_payload jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid;
  v_branch uuid;
  v_device uuid;
  v_table uuid;
  v_table_name text;
  v_session uuid;
begin
  select c.organization_id, c.branch_id, c.device_id, c.table_id, c.table_name,
         c.session_id
    into v_org, v_branch, v_device, v_table, v_table_name, v_session
    from app.resolve_device(p_payload->>'session_token') c;

  return jsonb_build_object(
    'organization_id', v_org,
    'branch_id', v_branch,
    'table', jsonb_build_object('id', v_table, 'name', v_table_name),
    'server_time', now(),
    'categories', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', c.name, 'parent_id', c.parent_id,
        'sort_order', c.sort_order
      ) order by c.sort_order, c.name)
      from public.categories c
      where c.organization_id = v_org and c.active and c.deleted_at is null
    ), '[]'::jsonb),
    'products', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id,
        'category_id', p.category_id,
        'name', p.name,
        'description', p.description,
        'currency', p.base_currency,
        'station', p.fulfillment_station,
        'variants', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'id', v.id, 'name', v.name, 'sku', v.sku,
            'price_minor', v.price_minor
          ) order by v.name), '[]'::jsonb)
          from public.product_variants v
          where v.product_id = p.id and v.active and v.deleted_at is null
        ),
        'modifiers', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'id', m.id, 'group', m.group_name, 'name', m.name,
            'price_delta_minor', m.price_delta_minor,
            'min_select', m.min_select, 'max_select', m.max_select
          ) order by m.group_name, m.name), '[]'::jsonb)
          from public.product_modifiers m
          where m.product_id = p.id and m.active and m.deleted_at is null
        )
      ) order by p.name)
      from public.products p
      where p.organization_id = v_org
        and p.active
        and p.deleted_at is null
        and not p.is_synthetic
        and exists (
          select 1 from public.product_variants v
          where v.product_id = p.id and v.active and v.deleted_at is null
        )
    ), '[]'::jsonb)
  );
end;
$$;

-- Pedidos de cliente ------------------------------------------------------

create or replace function public.rpc_submit_customer_order(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid;
  v_branch uuid;
  v_device uuid;
  v_table uuid;
  v_table_name text;
  v_session uuid;

  v_key text := p_payload->>'idempotency_key';
  v_items jsonb := p_payload->'items';
  v_order uuid := gen_random_uuid();
  v_number text;
  v_receipt jsonb;
  v_dining uuid;

  v_line jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_variant uuid;
  v_product uuid;
  v_name text;
  v_quantity numeric(18,3);
  v_unit bigint;
  v_delta bigint;
  v_subtotal bigint;
  v_total bigint := 0;
  v_currency text;
  v_line_currency text;
  v_station text;
  v_notes text;
  v_mods jsonb;
  v_mod_count integer;
  v_dining_item uuid;
  v_dining_items uuid[] := '{}';
  v_warehouse uuid;
  v_balance record;
  v_need bigint;
  v_station_loop text;
  v_production uuid;

  v_item jsonb;
  v_customer_item uuid;
  v_item_index integer := 0;
  v_reserve_index integer := 0;
begin
  select c.organization_id, c.branch_id, c.device_id, c.table_id, c.table_name,
         c.session_id
    into v_org, v_branch, v_device, v_table, v_table_name, v_session
    from app.resolve_device(p_payload->>'session_token') c;

  if v_key is null or length(v_key) < 8 or length(v_key) > 120 then
    perform app.conflict('VALIDATION', 'idempotency_key requerida (8-120 caracteres)');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then
    return v_receipt || coalesce((
      select jsonb_build_object(
        'order_id', o.id, 'order_number', o.order_number, 'status', o.status,
        'total_minor', o.total_minor, 'total_currency', o.total_currency
      )
      from public.customer_orders o
      where o.id = (v_receipt->>'entity_id')::uuid
    ), '{}'::jsonb);
  end if;

  if v_items is null or jsonb_typeof(v_items) <> 'array'
     or jsonb_array_length(v_items) = 0 then
    perform app.conflict('VALIDATION', 'items debe ser un arreglo no vacío');
  end if;
  if jsonb_array_length(v_items) > 50 then
    perform app.conflict('VALIDATION', 'Máximo 50 líneas por pedido');
  end if;

  -- 1) Validar líneas y calcular importes con precios de servidor.
  for v_line in select e.value from jsonb_array_elements(v_items) e loop
    v_item_index := v_item_index + 1;
    if jsonb_typeof(v_line) <> 'object' then
      perform app.conflict('VALIDATION', format('Línea %s inválida', v_item_index));
    end if;
    if coalesce(v_line->>'variant_id', '') !~ '^[0-9a-fA-F-]{36}$' then
      perform app.conflict('VALIDATION', format('Línea %s: variant_id inválido', v_item_index));
    end if;
    if coalesce(v_line->>'quantity', '') !~ '^\d{1,2}(\.\d{1,3})?$' then
      perform app.conflict('VALIDATION', format('Línea %s: cantidad inválida', v_item_index));
    end if;

    v_variant := (v_line->>'variant_id')::uuid;
    v_quantity := (v_line->>'quantity')::numeric(18,3);
    if v_quantity <= 0 then
      perform app.conflict('VALIDATION', format('Línea %s: cantidad debe ser positiva', v_item_index));
    end if;
    v_notes := nullif(left(trim(coalesce(v_line->>'notes', '')), 280), '');

    select v.price_minor, p.id, p.name, p.base_currency, p.fulfillment_station
      into v_unit, v_product, v_name, v_line_currency, v_station
      from public.product_variants v
      join public.products p on p.id = v.product_id
     where v.id = v_variant
       and v.organization_id = v_org
       and v.active
       and v.deleted_at is null
       and p.active
       and p.deleted_at is null
       and not p.is_synthetic;
    if v_product is null then
      perform app.conflict(
        'VARIANT_INVALID',
        format('Línea %s: variante inexistente o no vendible', v_item_index)
      );
    end if;
    if v_currency is null then
      v_currency := v_line_currency;
    elsif v_currency <> v_line_currency then
      perform app.conflict('CURRENCY_MISMATCH', 'Monedas distintas en el pedido');
    end if;

    v_delta := 0;
    v_mods := '[]'::jsonb;
    if v_line ? 'modifier_ids' then
      if jsonb_typeof(v_line->'modifier_ids') <> 'array' then
        perform app.conflict(
          'MODIFIER_INVALID',
          format('Línea %s: modifier_ids debe ser un arreglo', v_item_index)
        );
      end if;
      if exists (
        select 1 from jsonb_array_elements(v_line->'modifier_ids') e
        where (e.value #>> '{}') !~ '^[0-9a-fA-F-]{36}$'
      ) then
        perform app.conflict(
          'MODIFIER_INVALID',
          format('Línea %s: modifier_ids contiene un identificador inválido', v_item_index)
        );
      end if;
    end if;
    if v_line ? 'modifier_ids'
       and jsonb_typeof(v_line->'modifier_ids') = 'array'
       and jsonb_array_length(v_line->'modifier_ids') > 0 then
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', m.id, 'name', m.name, 'delta', m.price_delta_minor
             )), '[]'::jsonb),
             count(*),
             coalesce(sum(m.price_delta_minor), 0)
        into v_mods, v_mod_count, v_delta
        from public.product_modifiers m
       where m.id in (
               select (e.value #>> '{}')::uuid
               from jsonb_array_elements(v_line->'modifier_ids') e
             )
         and m.product_id = v_product
         and m.organization_id = v_org
         and m.active
         and m.deleted_at is null;
      if v_mod_count <> jsonb_array_length(v_line->'modifier_ids') then
        perform app.conflict(
          'MODIFIER_INVALID',
          format('Línea %s: modificador inexistente o ajeno al producto', v_item_index)
        );
      end if;
      if exists (
        select 1 from (
          select m.group_name,
                 count(*) as selected,
                 min(m.min_select) as min_sel,
                 max(m.max_select) as max_sel
            from public.product_modifiers m
           where m.id in (
                   select (e.value #>> '{}')::uuid
                   from jsonb_array_elements(v_line->'modifier_ids') e
                 )
           group by m.group_name
        ) g
        where g.selected < g.min_sel or g.selected > g.max_sel
      ) then
        perform app.conflict(
          'MODIFIER_SELECTION_INVALID',
          format('Línea %s: cantidad de opciones fuera del mínimo/máximo', v_item_index)
        );
      end if;
    end if;

    v_subtotal := round(v_quantity * (v_unit + v_delta))::bigint;
    v_total := v_total + v_subtotal;
    v_lines := v_lines || jsonb_build_object(
      'variant_id', v_variant,
      'product_id', v_product,
      'name', v_name,
      'quantity', v_quantity::text,
      'unit_minor', v_unit + v_delta,
      'subtotal_minor', v_subtotal,
      'currency', v_currency,
      'station', v_station,
      'notes', v_notes,
      'modifiers', v_mods
    );
  end loop;

  v_number := 'C' || to_char(now(), 'YYMMDDHH24MISS') || '-'
              || lpad((floor(random() * 900) + 100)::text, 3, '0');

  -- 2) Sesión de mesa: reutiliza la abierta o crea una nueva.
  select s.id into v_dining
    from public.dining_sessions s
   where s.dining_table_id = v_table and s.status = 'OPEN'
   for update;
  if v_dining is null then
    insert into public.dining_sessions(
      organization_id, branch_id, dining_table_id, customer_device_id,
      status, idempotency_key
    ) values (
      v_org, v_branch, v_table, v_device, 'OPEN', 'DEVOPEN:' || v_key
    ) on conflict do nothing
    returning id into v_dining;
    if v_dining is null then
      select s.id into v_dining
        from public.dining_sessions s
       where s.dining_table_id = v_table and s.status = 'OPEN';
    end if;
    if v_dining is null then
      perform app.conflict('DINING_SESSION_INVALID', 'No se pudo abrir la mesa');
    end if;
  end if;

  insert into public.customer_orders(
    id, organization_id, branch_id, customer_device_id, dining_table_id,
    dining_session_id, order_number, status, total_currency, total_minor,
    idempotency_key
  ) values (
    v_order, v_org, v_branch, v_device, v_table,
    v_dining, v_number, 'RECEIVED', v_currency, v_total, v_key
  );

  -- 3) Persistir líneas y enrutar a cocina/barra.
  for v_item in select e.value from jsonb_array_elements(v_lines) e loop
    v_subtotal := (v_item->>'subtotal_minor')::bigint;
    v_station := v_item->>'station';

    insert into public.dining_session_items(
      organization_id, dining_session_id, variant_id, product_name, quantity,
      unit_price_minor, currency_code, fulfillment_station, notes, status,
      sent_at
    ) values (
      v_org, v_dining, (v_item->>'variant_id')::uuid, v_item->>'name',
      (v_item->>'quantity')::numeric(18,3),
      (v_item->>'unit_minor')::bigint,
      v_item->>'currency',
      v_station,
      nullif(v_item->>'notes', ''),
      case when v_station in ('KITCHEN', 'BAR') then 'SENT' else 'PENDING' end,
      case when v_station in ('KITCHEN', 'BAR') then now() else null end
    ) returning id into v_dining_item;
    v_dining_items := v_dining_items || v_dining_item;

    insert into public.customer_order_items(
      organization_id, customer_order_id, variant_id, product_name, quantity,
      unit_price_minor, subtotal_minor, line_currency, notes
    ) values (
      v_org, v_order, (v_item->>'variant_id')::uuid, v_item->>'name',
      (v_item->>'quantity')::numeric(18,3),
      (v_item->>'unit_minor')::bigint, v_subtotal,
      v_item->>'currency', nullif(v_item->>'notes', '')
    ) returning id into v_customer_item;

    insert into public.customer_order_modifiers(
      organization_id, customer_order_item_id, modifier_id, modifier_name,
      price_delta_minor
    )
    select v_org, v_customer_item, (m.value->>'id')::uuid, m.value->>'name',
           (m.value->>'delta')::bigint
      from jsonb_array_elements(v_item->'modifiers') m;
  end loop;

  update public.dining_tables
     set status = 'OCCUPIED', updated_at = now()
   where id = v_table and status = 'FREE';

  -- 4) Reservas de inventario sobre el almacén principal de la sucursal.
  select w.id into v_warehouse
    from public.warehouses w
   where w.organization_id = v_org and w.branch_id = v_branch
   order by w.created_at
   limit 1;

  if v_warehouse is not null then
    for v_item in select e.value from jsonb_array_elements(v_lines) e loop
      v_reserve_index := v_reserve_index + 1;
      v_variant := (v_item->>'variant_id')::uuid;
      v_need := round((v_item->>'quantity')::numeric * 1000)::bigint;

      select b.quantity_minor, b.reserved_minor
        into v_balance
        from public.inventory_balances b
       where b.warehouse_id = v_warehouse and b.variant_id = v_variant
       for update;
      if found then
        if v_balance.quantity_minor - v_balance.reserved_minor < v_need then
          perform app.conflict(
            'INSUFFICIENT_STOCK',
            format('Sin existencias suficientes para %s', v_item->>'name')
          );
        end if;
        update public.inventory_balances
           set reserved_minor = reserved_minor + v_need,
               version = version + 1,
               updated_at = now()
         where warehouse_id = v_warehouse and variant_id = v_variant;

        insert into public.inventory_reservations(
          organization_id, warehouse_id, variant_id, customer_order_id,
          quantity_minor, status, expires_at
        ) values (
          v_org, v_warehouse, v_variant, v_order, v_need, 'ACTIVE',
          now() + interval '30 minutes'
        );

        insert into public.inventory_movements(
          organization_id, warehouse_id, variant_id, customer_order_id,
          movement_type, quantity_minor, reason, idempotency_key
        ) values (
          v_org, v_warehouse, v_variant, v_order, 'RESERVATION', v_need,
          'PEDIDO_CLIENTE',
          'RES:' || v_key || ':' || v_reserve_index::text
        );
      end if;
    end loop;
  end if;

  -- 5) Comandas de producción por estación (sin venta ni pagos).
  for v_station_loop in
    select distinct i.fulfillment_station
      from public.dining_session_items i
     where i.id = any(v_dining_items)
       and i.status = 'SENT'
       and i.fulfillment_station in ('KITCHEN', 'BAR')
  loop
    v_production := gen_random_uuid();
    insert into public.production_orders(
      id, organization_id, branch_id, dining_session_id, dining_table_id,
      customer_order_id, order_number, station, status
    ) values (
      v_production, v_org, v_branch, v_dining, v_table, v_order,
      'P' || to_char(now(), 'YYMMDDHH24MISS') || '-'
        || left(v_station_loop, 1) || '-'
        || lpad((floor(random() * 900) + 100)::text, 3, '0'),
      v_station_loop, 'PENDING'
    );

    insert into public.production_order_items(
      organization_id, production_order_id, dining_session_item_id
    )
    select v_org, v_production, i.id
      from public.dining_session_items i
     where i.id = any(v_dining_items)
       and i.status = 'SENT'
       and i.fulfillment_station = v_station_loop;
  end loop;

  insert into public.audit_logs(
    organization_id, branch_id, customer_device_id, action, entity_type,
    entity_id, after_json, occurred_at
  ) values (
    v_org, v_branch, v_device, 'CUSTOMER_ORDER_SUBMITTED', 'customer_order',
    v_order,
    jsonb_build_object(
      'order_number', v_number, 'total_minor', v_total,
      'total_currency', v_currency, 'dining_session_id', v_dining,
      'lines', jsonb_array_length(v_lines)
    ),
    now()
  );

  return app.record_receipt(
    v_org, null, 'submit_customer_order', 'customer_order', v_order,
    v_key, 'customer_order.v1', p_payload, 1
  ) || jsonb_build_object(
    'order_id', v_order,
    'order_number', v_number,
    'status', 'RECEIVED',
    'total_minor', v_total,
    'total_currency', v_currency,
    'dining_session_id', v_dining
  );
end;
$$;

create or replace function public.rpc_customer_order_status(p_payload jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid;
  v_branch uuid;
  v_device uuid;
  v_table uuid;
  v_table_name text;
  v_session uuid;
  v_order uuid;
begin
  select c.organization_id, c.branch_id, c.device_id, c.table_id, c.table_name,
         c.session_id
    into v_org, v_branch, v_device, v_table, v_table_name, v_session
    from app.resolve_device(p_payload->>'session_token') c;

  if p_payload ? 'order_id' and coalesce(p_payload->>'order_id', '') <> '' then
    v_order := (p_payload->>'order_id')::uuid;
  end if;

  return jsonb_build_object(
    'table', jsonb_build_object('id', v_table, 'name', v_table_name),
    'server_time', now(),
    'orders', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', o.id,
        'order_number', o.order_number,
        'status', o.status,
        'total_minor', o.total_minor,
        'total_currency', o.total_currency,
        'created_at', o.created_at,
        'updated_at', o.updated_at,
        'items', coalesce((
          select jsonb_agg(jsonb_build_object(
            'name', i.product_name,
            'quantity', i.quantity,
            'unit_price_minor', i.unit_price_minor,
            'subtotal_minor', i.subtotal_minor,
            'notes', i.notes,
            'station', (
              select p.fulfillment_station
                from public.product_variants v
                join public.products p on p.id = v.product_id
               where v.id = i.variant_id
            )
          ) order by i.created_at)
          from public.customer_order_items i
          where i.customer_order_id = o.id
        ), '[]'::jsonb),
        'production', coalesce((
          select jsonb_agg(jsonb_build_object(
            'station', po.station,
            'status', po.status,
            'order_number', po.order_number
          ) order by po.station)
          from public.production_orders po
          where po.customer_order_id = o.id
        ), '[]'::jsonb)
      ) order by o.created_at desc)
      from (
        select *
          from public.customer_orders o
         where o.organization_id = v_org
           and o.customer_device_id = v_device
           and o.dining_table_id = v_table
           and (v_order is null or o.id = v_order)
         order by o.created_at desc
         limit 20
      ) o
    ), '[]'::jsonb)
  );
end;
$$;

create or replace function public.rpc_cancel_customer_order(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid;
  v_branch uuid;
  v_device uuid;
  v_table uuid;
  v_table_name text;
  v_session uuid;

  v_key text := p_payload->>'idempotency_key';
  v_order uuid := (p_payload->>'order_id')::uuid;
  v_status text;
  v_receipt jsonb;
  v_reason text := nullif(left(trim(coalesce(p_payload->>'reason', '')), 280), '');
  v_res public.inventory_reservations;
begin
  select c.organization_id, c.branch_id, c.device_id, c.table_id, c.table_name,
         c.session_id
    into v_org, v_branch, v_device, v_table, v_table_name, v_session
    from app.resolve_device(p_payload->>'session_token') c;

  if v_key is null or length(v_key) < 8 then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  if v_order is null then
    perform app.conflict('VALIDATION', 'order_id requerido');
  end if;

  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  select o.status into v_status
    from public.customer_orders o
   where o.id = v_order
     and o.organization_id = v_org
     and o.customer_device_id = v_device
     and o.dining_table_id = v_table
   for update;
  if v_status is null then
    perform app.conflict('ORDER_INVALID', 'Pedido inexistente o de otro dispositivo');
  end if;
  if v_status = 'CANCELLED' then
    perform app.conflict('ORDER_ALREADY_CANCELLED', 'El pedido ya fue cancelado');
  end if;
  if v_status <> 'RECEIVED' then
    perform app.conflict(
      'ORDER_NOT_CANCELLABLE',
      'El pedido ya está en preparación; solicita cancelación al personal'
    );
  end if;

  for v_res in
    select r.* from public.inventory_reservations r
     where r.customer_order_id = v_order and r.status = 'ACTIVE'
     for update
  loop
    update public.inventory_reservations
       set status = 'RELEASED', released_at = now()
     where id = v_res.id;
    update public.inventory_balances
       set reserved_minor = greatest(0, reserved_minor - v_res.quantity_minor),
           version = version + 1,
           updated_at = now()
     where warehouse_id = v_res.warehouse_id and variant_id = v_res.variant_id;
    insert into public.inventory_movements(
      organization_id, warehouse_id, variant_id, customer_order_id,
      movement_type, quantity_minor, reason, idempotency_key
    ) values (
      v_org, v_res.warehouse_id, v_res.variant_id, v_order, 'RELEASE',
      -v_res.quantity_minor, 'CANCELACION_CLIENTE',
      'RELEASE:' || v_key || ':' || v_res.id::text
    ) on conflict (organization_id, idempotency_key) do nothing;
  end loop;

  update public.production_orders
     set status = 'CANCELLED',
         updated_at = now(),
         base_version = base_version + 1
   where customer_order_id = v_order and status <> 'CANCELLED';

  update public.dining_session_items i
     set status = 'CANCELLED', updated_at = now()
    from public.production_order_items poi
    join public.production_orders po on po.id = poi.production_order_id
   where po.customer_order_id = v_order
     and poi.dining_session_item_id = i.id
     and i.status <> 'CANCELLED';

  update public.customer_orders
     set status = 'CANCELLED', updated_at = now()
   where id = v_order;

  insert into public.audit_logs(
    organization_id, branch_id, customer_device_id, action, entity_type,
    entity_id, reason, before_json, after_json, occurred_at
  ) values (
    v_org, v_branch, v_device, 'CUSTOMER_ORDER_CANCELLED', 'customer_order',
    v_order, v_reason,
    jsonb_build_object('status', v_status),
    jsonb_build_object('status', 'CANCELLED'), now()
  );

  return app.record_receipt(
    v_org, null, 'cancel_customer_order', 'customer_order', v_order,
    v_key, 'customer_order.v1', p_payload, 1
  ) || jsonb_build_object(
    'order_id', v_order,
    'status', 'CANCELLED'
  );
end;
$$;

-- Estado de pedido de cliente según producción --------------------------

create or replace function app.sync_customer_order_status() returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
begin
  if new.customer_order_id is null then
    return new;
  end if;
  update public.customer_orders o
     set status = (
           select case
             when count(*) filter (where po.status <> 'CANCELLED') = 0
               then 'CANCELLED'
             when count(*) filter (
                    where po.status not in ('CANCELLED', 'DELIVERED')) = 0
               then 'DELIVERED'
             when count(*) filter (
                    where po.status not in ('CANCELLED', 'READY', 'DELIVERED')) = 0
               then 'READY'
             when count(*) filter (
                    where po.status in ('PREPARING', 'READY', 'DELIVERED')) > 0
               then 'PREPARING'
             else 'RECEIVED'
           end
           from public.production_orders po
          where po.customer_order_id = o.id
         ),
         updated_at = now()
   where o.id = new.customer_order_id
     and o.status <> 'CANCELLED';
  return new;
end;
$$;

create trigger production_orders_sync_customer
  after update of status on public.production_orders
  for each row execute function app.sync_customer_order_status();

-- Descarga incremental ----------------------------------------------------

create or replace function public.rpc_pull_catalog(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_since timestamptz;
  v_cursor timestamptz := clock_timestamp();
begin
  if not (app.has_permission('sync.read') or app.has_permission('catalog.read')) then
    perform app.conflict('FORBIDDEN', 'catalog.read requerido para descargar catálogo');
  end if;

  if p_payload ? 'since' and coalesce(p_payload->>'since', '') <> '' then
    v_since := (p_payload->>'since')::timestamptz;
  else
    v_since := 'epoch'::timestamptz;
  end if;

  return jsonb_build_object(
    'organization_id', v_org,
    'cursor', v_cursor,
    'server_time', now(),
    'categories', coalesce((
      select jsonb_agg(to_jsonb(c) order by c.updated_at)
        from public.categories c
       where c.organization_id = v_org
         and c.updated_at > v_since and c.updated_at <= v_cursor
    ), '[]'::jsonb),
    'products', coalesce((
      select jsonb_agg(to_jsonb(p) order by p.updated_at)
        from public.products p
       where p.organization_id = v_org
         and p.updated_at > v_since and p.updated_at <= v_cursor
    ), '[]'::jsonb),
    'variants', coalesce((
      select jsonb_agg(to_jsonb(v) order by v.updated_at)
        from public.product_variants v
       where v.organization_id = v_org
         and v.updated_at > v_since and v.updated_at <= v_cursor
    ), '[]'::jsonb),
    'modifiers', coalesce((
      select jsonb_agg(to_jsonb(m) order by m.updated_at)
        from public.product_modifiers m
       where m.organization_id = v_org
         and m.updated_at > v_since and m.updated_at <= v_cursor
    ), '[]'::jsonb),
    'tables', coalesce((
      select jsonb_agg(to_jsonb(t) order by t.updated_at)
        from public.dining_tables t
       where t.organization_id = v_org
         and app.branch_allowed(v_org, t.branch_id)
         and t.updated_at > v_since and t.updated_at <= v_cursor
    ), '[]'::jsonb),
    'exchange_rates', coalesce((
      select jsonb_agg(to_jsonb(r) order by r.effective_from)
        from public.exchange_rates r
       where r.organization_id = v_org
    ), '[]'::jsonb)
  );
end;
$$;

-- Permisos de ejecución ---------------------------------------------------

grant execute on function public.rpc_renew_device_session(jsonb) to anon, authenticated;
grant execute on function public.rpc_device_heartbeat(jsonb) to anon, authenticated;
grant execute on function public.rpc_claim_pairing_code(jsonb) to anon, authenticated;
grant execute on function public.rpc_device_menu(jsonb) to anon, authenticated;
grant execute on function public.rpc_submit_customer_order(jsonb) to anon, authenticated;
grant execute on function public.rpc_customer_order_status(jsonb) to anon, authenticated;
grant execute on function public.rpc_cancel_customer_order(jsonb) to anon, authenticated;

grant execute on function public.rpc_create_pairing_code(jsonb) to authenticated;
grant execute on function public.rpc_revoke_customer_device(jsonb) to authenticated;
grant execute on function public.rpc_pull_catalog(jsonb) to authenticated;

-- Las funciones creadas después del revoke inicial vuelven a heredar EXECUTE
-- de PUBLIC; se retira al final sin afectar las concesiones explícitas.
revoke execute on all functions in schema public from public;


-- ============================================================================
-- MIGRACION: 20261126090500_0005_production_station_reservations.sql
-- ============================================================================

-- 0005: alcance por estación de producción y consumo de reservas al vender.
-- 1) profiles.production_station limita qué estación puede operar y leer cada
--    perfil (KITCHEN, BAR o BOTH). La autorización vive en el backend: cambiar
--    una preferencia en Flutter no otorga alcance.
-- 2) rpc_confirm_sale resuelve las reservas activas de la sesión de mesa:
--    las consume en lugar de descontarlas a ciegas y libera las restantes.
-- 3) app.lookup_receipt replica también los conflictos registrados, de modo
--    que reintentar la misma clave nunca produce un error de clave duplicada.

alter table public.profiles
  add column production_station text not null default 'BOTH'
  check (production_station in ('KITCHEN', 'BAR', 'BOTH'));

create or replace function app.current_production_station() returns text
language sql stable security definer
set search_path = public, pg_temp
as $$
  select p.production_station
  from public.profiles p
  where p.id = app.current_profile_id()
  limit 1;
$$;

create or replace function app.production_station_allows(p_station text)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
  select coalesce(app.current_production_station() in ('BOTH', p_station), false);
$$;

create or replace function app.assert_production_station(p_station text)
returns void
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
begin
  if not app.production_station_allows(p_station) then
    raise exception 'FORBIDDEN: estación % no autorizada para el perfil', p_station
      using errcode = 'P0001', hint = 'FORBIDDEN';
  end if;
end;
$$;

revoke execute on function app.current_production_station() from public;
revoke execute on function app.production_station_allows(text) from public;
revoke execute on function app.assert_production_station(text) from public;
grant execute on function app.current_production_station() to authenticated;
grant execute on function app.production_station_allows(text) to authenticated;

-- RLS: cocina solo ve comandas de cocina y barra solo las suyas. Los perfiles
-- con 'BOTH' (administración, caja, mesoneros) conservan la vista completa.
drop policy if exists production_orders_select on public.production_orders;
create policy production_orders_select on public.production_orders
  for select to authenticated
  using (app.branch_allowed(organization_id, branch_id)
         and app.has_permission_in(organization_id, 'production.read')
         and app.production_station_allows(station));

drop policy if exists production_order_items_select on public.production_order_items;
create policy production_order_items_select on public.production_order_items
  for select to authenticated
  using (app.has_permission_in(organization_id, 'production.read')
         and exists (
           select 1 from public.production_orders po
           where po.id = production_order_id
             and app.branch_allowed(po.organization_id, po.branch_id)
             and app.production_station_allows(po.station)
         ));

-- Replay de conflictos: una clave en conflicto devuelve el mismo resultado en
-- lugar de intentar aplicar de nuevo. La operación local debe reconciliarse y
-- reenviarse con una clave nueva.
create or replace function app.lookup_receipt(p_organization uuid, p_key text)
returns jsonb
language sql stable security definer
set search_path = public, pg_temp
as $$
  with applied as (
    select o.id, o.operation_type, o.entity_id, o.idempotency_key,
           o.applied_at, r.remote_version
    from public.sync_receipts r
    join public.sync_operations o on o.id = r.sync_operation_id
    where r.organization_id = p_organization
      and r.idempotency_key = p_key
      and r.accepted
    limit 1
  ),
  conflicted as (
    select o.id, o.idempotency_key, o.conflict_code
    from public.sync_operations o
    where o.organization_id = p_organization
      and o.idempotency_key = p_key
      and o.status = 'CONFLICT'
    limit 1
  )
  select case
    when exists (select 1 from applied) then (
      select jsonb_build_object(
        'accepted', true,
        'duplicate', true,
        'operation_id', a.id,
        'operation_type', a.operation_type,
        'entity_id', a.entity_id,
        'idempotency_key', a.idempotency_key,
        'remote_version', a.remote_version,
        'applied_at', a.applied_at
      )
      from applied a
    )
    when exists (select 1 from conflicted) then (
      select jsonb_build_object(
        'accepted', false,
        'code', c.conflict_code,
        'message', coalesce(
          (
            select al.after_json->>'message'
            from public.audit_logs al
            where al.action = 'SYNC_OPERATION_CONFLICT'
              and al.entity_id = c.id
            order by al.occurred_at desc
            limit 1
          ),
          'Conflicto registrado: ' || c.conflict_code
        ),
        'operation_id', c.id,
        'idempotency_key', c.idempotency_key
      )
      from conflicted c
    )
  end;
$$;

-- Envío a producción: el permiso se evalúa junto con la estación del perfil.
create or replace function public.rpc_send_production(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_session uuid := (p_payload->>'dining_session_id')::uuid;
  v_station text := p_payload->>'station';
  v_table uuid;
  v_branch uuid;
  v_order uuid := gen_random_uuid();
  v_number text;
  v_count integer;
  v_receipt jsonb;
  v_hint text;
  v_message text;
begin
  perform app.assert_permission('production.send');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  begin
    if v_schema is distinct from 'production.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba production.v1');
    end if;
    if v_station not in ('KITCHEN', 'BAR') then
      perform app.conflict('STATION_INVALID', 'Estación inválida');
    end if;
    perform app.assert_production_station(v_station);

    select dining_table_id, branch_id into v_table, v_branch
      from public.dining_sessions
     where id = v_session and organization_id = v_org and status = 'OPEN'
     for update;
    if v_table is null then
      perform app.conflict('DINING_SESSION_INVALID', 'Sesión cerrada o ajena');
    end if;

    select count(*) into v_count
      from public.dining_session_items
     where dining_session_id = v_session and fulfillment_station = v_station
       and status = 'PENDING';
    if v_count = 0 then
      perform app.conflict('NOTHING_TO_SEND', 'No hay líneas pendientes en la estación');
    end if;

    v_number := 'P-' || to_char(now(), 'YYMMDDHH24MISS')
                || '-' || left(v_station, 1) || '-' || floor(random() * 900 + 100);

    insert into public.production_orders(
      id, organization_id, branch_id, dining_session_id, dining_table_id,
      order_number, station, status, created_by
    ) values (
      v_order, v_org, v_branch, v_session, v_table, v_number, v_station,
      'PENDING', v_profile
    );

    insert into public.production_order_items(
      organization_id, production_order_id, dining_session_item_id
    )
    select v_org, v_order, i.id
      from public.dining_session_items i
     where i.dining_session_id = v_session
       and i.fulfillment_station = v_station
       and i.status = 'PENDING';

    update public.dining_session_items
       set status = 'SENT', sent_at = now()
     where dining_session_id = v_session
       and fulfillment_station = v_station
       and status = 'PENDING';

    perform app.write_audit(
      'PRODUCTION_ORDER_SENT', 'production_order', v_order, v_branch, null,
      v_profile, null, null, null,
      jsonb_build_object('station', v_station, 'lines', v_count)
    );
    return app.record_receipt(
      v_org, null, 'send_production', 'production_order', v_order,
      v_key, 'production.v1', p_payload, 1
    );
  exception
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, null, 'send_production', v_key, v_schema, p_payload,
          v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;

-- Actualización de comandas: nadie opera una comanda de otra estación.
create or replace function public.rpc_update_production_status(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_order uuid := (p_payload->>'production_order_id')::uuid;
  v_status text := upper(p_payload->>'status');
  v_current text;
  v_station text;
  v_branch uuid;
  v_receipt jsonb;
  v_hint text;
  v_message text;
begin
  perform app.assert_permission('production.update');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then return v_receipt; end if;

  begin
    if v_schema is distinct from 'production.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba production.v1');
    end if;

    select status, station, branch_id into v_current, v_station, v_branch
      from public.production_orders
     where id = v_order and organization_id = v_org
     for update;
    if v_current is null then
      perform app.conflict('PRODUCTION_INVALID', 'Comanda inexistente');
    end if;
    perform app.assert_production_station(v_station);

    if not (
      (v_current = 'PENDING' and v_status in ('PREPARING', 'CANCELLED'))
      or (v_current = 'PREPARING' and v_status in ('READY', 'CANCELLED'))
      or (v_current = 'READY' and v_status = 'DELIVERED')
    ) then
      perform app.conflict(
        'TRANSITION_INVALID',
        format('Transición %s -> %s no permitida', v_current, v_status)
      );
    end if;

    update public.production_orders
       set status = v_status,
           ready_at = case when v_status = 'READY' then now() else ready_at end,
           delivered_at = case when v_status = 'DELIVERED' then now() else delivered_at end,
           updated_at = now(),
           base_version = base_version + 1
     where id = v_order;

    update public.dining_session_items i
       set status = v_status,
           updated_at = now()
      from public.production_order_items poi
     where poi.production_order_id = v_order
       and poi.dining_session_item_id = i.id;

    perform app.write_audit(
      'PRODUCTION_STATUS_CHANGED', 'production_order', v_order, v_branch, null,
      v_profile, null, null,
      jsonb_build_object('from', v_current), jsonb_build_object('to', v_status)
    );
    return app.record_receipt(
      v_org, null, 'update_production_status', 'production_order', v_order,
      v_key, 'production.v1', p_payload, 1
    );
  exception
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, null, 'update_production_status', v_key, v_schema, p_payload,
          v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;

-- Venta: consume las reservas activas de la sesión de mesa antes de descontar
-- existencias. Una venta directa ya no reduce reserved_minor de otras mesas.
create or replace function public.rpc_confirm_sale(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.require_profile();
  v_org uuid := app.current_organization_id();
  v_key text := p_payload->>'idempotency_key';
  v_schema text := p_payload->>'schema_version';
  v_sale_id uuid := (p_payload->'sale'->>'id')::uuid;
  v_branch uuid := (p_payload->'sale'->>'branch_id')::uuid;
  v_terminal uuid := (p_payload->'sale'->>'terminal_id')::uuid;
  v_cash uuid := nullif(p_payload->'sale'->>'cash_session_id', '')::uuid;
  v_dining uuid := nullif(p_payload->'sale'->>'dining_session_id', '')::uuid;
  v_currency text := p_payload->'sale'->>'total_currency';
  v_total bigint := (p_payload->'sale'->>'total_minor')::bigint;
  v_items jsonb := coalesce(p_payload->'items', '[]'::jsonb);
  v_payments jsonb := coalesce(p_payload->'payments', '[]'::jsonb);
  v_consumptions jsonb := coalesce(p_payload->'inventory_consumptions', '[]'::jsonb);
  v_receipt jsonb;
  v_item jsonb;
  v_payment jsonb;
  v_consumption jsonb;
  v_index integer := 0;
  v_qty numeric;
  v_price bigint;
  v_line bigint;
  v_sum bigint := 0;
  v_paid bigint := 0;
  v_variant record;
  v_balance record;
  v_hint text;
  v_message text;
  v_table uuid;
  v_warehouse uuid;
  v_reserved_for_sale bigint;
  v_reservations_consumed integer := 0;
  v_rows integer;
  v_leftover record;
begin
  perform app.assert_permission('sales.create');
  if v_key is null or v_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;
  v_receipt := app.lookup_receipt(v_org, v_key);
  if v_receipt is not null then
    return v_receipt;
  end if;

  begin
    if v_schema is distinct from 'sale.v1' then
      perform app.conflict('SCHEMA_VERSION_UNSUPPORTED', 'Se esperaba sale.v1');
    end if;
    perform app.assert_active_terminal(v_terminal, v_branch);

    if jsonb_array_length(v_items) = 0 then
      perform app.conflict('ITEM_INVALID', 'La venta requiere al menos una línea');
    end if;
    if jsonb_array_length(v_payments) = 0 then
      perform app.conflict('PAYMENT_INVALID', 'La venta requiere al menos un pago');
    end if;

    for v_item in select * from jsonb_array_elements(v_items) loop
      v_qty := (v_item->>'quantity')::numeric;
      if v_qty is null or v_qty <= 0 then
        perform app.conflict('ITEM_INVALID', 'Cantidad inválida');
      end if;

      select v.id, v.price_minor, v.active, v.deleted_at,
             p.name, p.base_currency, p.active as product_active,
             p.deleted_at as product_deleted, p.is_synthetic
        into v_variant
        from public.product_variants v
        join public.products p on p.id = v.product_id
       where v.id = (v_item->>'variant_id')::uuid
         and v.organization_id = v_org;

      if not found or not v_variant.active or v_variant.deleted_at is not null
         or not v_variant.product_active or v_variant.product_deleted is not null
         or v_variant.is_synthetic then
        perform app.conflict('ITEM_INVALID', 'Variante inexistente, inactiva o sintética');
      end if;
      if v_variant.base_currency <> v_currency then
        perform app.conflict('CURRENCY_MISMATCH', 'Moneda de línea distinta a la venta');
      end if;
      if (v_item->>'unit_price_minor')::bigint <> v_variant.price_minor then
        perform app.conflict(
          'PRICE_CHANGED',
          format('Precio vigente %s distinto al enviado %s',
                 v_variant.price_minor, v_item->>'unit_price_minor')
        );
      end if;

      v_price := v_variant.price_minor;
      v_line := round(v_price * v_qty)::bigint;
      v_sum := v_sum + v_line;
    end loop;

    if v_sum <> v_total then
      perform app.conflict('TOTAL_MISMATCH', 'El total no coincide con las líneas');
    end if;

    for v_payment in select * from jsonb_array_elements(v_payments) loop
      if (v_payment->>'amount_minor')::bigint <= 0 then
        perform app.conflict('PAYMENT_INVALID', 'Importe de pago inválido');
      end if;
      if (v_payment->>'currency_code') <> v_currency then
        perform app.conflict('PAYMENT_CURRENCY_MISMATCH', 'Moneda de pago distinta');
      end if;
      v_paid := v_paid + (v_payment->>'amount_minor')::bigint;
    end loop;
    if v_paid <> v_total then
      perform app.conflict('PAYMENT_MISMATCH', 'Los pagos no igualan el total');
    end if;

    if v_cash is not null and not exists (
      select 1 from public.cash_sessions cs
      where cs.id = v_cash and cs.organization_id = v_org
        and cs.terminal_id = v_terminal and cs.status = 'OPEN'
    ) then
      perform app.conflict('CASH_SESSION_INVALID', 'Sesión de caja cerrada o ajena');
    end if;
    if v_cash is null and exists (
      select 1 from jsonb_array_elements(v_payments) e
      where upper(e->>'method') like 'EFECTIVO%'
    ) then
      perform app.conflict('CASH_SESSION_REQUIRED', 'Pago en efectivo requiere caja abierta');
    end if;

    if v_dining is not null then
      select ds.dining_table_id into v_table
        from public.dining_sessions ds
        join public.dining_tables dt on dt.id = ds.dining_table_id
       where ds.id = v_dining
         and ds.organization_id = v_org
         and ds.branch_id = v_branch
         and ds.status = 'OPEN'
         and dt.branch_id = v_branch
       for update of ds;
      if v_table is null then
        perform app.conflict('DINING_SESSION_INVALID', 'Sesión de mesa cerrada o ajena');
      end if;
    end if;

    insert into public.sales(
      id, organization_id, branch_id, terminal_id, cash_session_id,
      dining_session_id, sale_number, status, sale_kind, total_currency,
      total_minor, exchange_rate_snapshot_id, beta_origin_id, idempotency_key,
      created_by, closed_at
    ) values (
      v_sale_id, v_org, v_branch, v_terminal, v_cash, v_dining,
      p_payload->'sale'->>'sale_number', 'paid',
      case when v_dining is null then 'direct' else 'dining' end,
      v_currency, v_total,
      nullif(p_payload->'sale'->>'exchange_rate_snapshot_id', '')::uuid,
      p_payload->'sale'->>'beta_origin_id', v_key, v_profile, now()
    );

    for v_item in select * from jsonb_array_elements(v_items) loop
      select p.name into v_variant
        from public.product_variants v
        join public.products p on p.id = v.product_id
       where v.id = (v_item->>'variant_id')::uuid;

      insert into public.sale_items(
        id, organization_id, sale_id, variant_id, product_name, quantity,
        unit_price_minor, subtotal_minor, tax_minor, line_currency
      ) values (
        coalesce(nullif(v_item->>'id', '')::uuid, gen_random_uuid()),
        v_org, v_sale_id, (v_item->>'variant_id')::uuid, v_variant.name,
        (v_item->>'quantity')::numeric,
        round((v_item->>'unit_price_minor')::bigint * (v_item->>'quantity')::numeric)::bigint,
        round((v_item->>'unit_price_minor')::bigint * (v_item->>'quantity')::numeric)::bigint,
        coalesce((v_item->>'tax_minor')::bigint, 0), v_currency
      );
    end loop;

    v_index := 0;
    for v_payment in select * from jsonb_array_elements(v_payments) loop
      v_index := v_index + 1;
      insert into public.payments(
        id, organization_id, sale_id, method, amount_minor, currency_code,
        exchange_rate_snapshot_id, original_amount_minor, original_currency_code,
        reference, status, idempotency_key
      ) values (
        coalesce(nullif(v_payment->>'id', '')::uuid, gen_random_uuid()),
        v_org, v_sale_id, v_payment->>'method',
        (v_payment->>'amount_minor')::bigint, v_payment->>'currency_code',
        nullif(v_payment->>'exchange_rate_snapshot_id', '')::uuid,
        coalesce((v_payment->>'original_amount_minor')::bigint,
                 (v_payment->>'amount_minor')::bigint),
        coalesce(v_payment->>'original_currency_code', v_payment->>'currency_code'),
        v_payment->>'reference', 'confirmed',
        v_key || ':pay:' || v_index
      );

      if v_cash is not null and upper(v_payment->>'method') like 'EFECTIVO%' then
        insert into public.cash_movements(
          id, organization_id, cash_session_id, movement_type, category,
          amount_minor, currency_code, sale_id, reason, idempotency_key, created_by
        ) values (
          gen_random_uuid(), v_org, v_cash, 'income', 'sale',
          (v_payment->>'amount_minor')::bigint, v_payment->>'currency_code',
          v_sale_id, 'Cobro de venta', v_key || ':cash:' || v_index, v_profile
        );
      end if;
    end loop;

    for v_consumption in select * from jsonb_array_elements(v_consumptions) loop
      v_qty := (v_consumption->>'quantity')::numeric;
      v_warehouse := (v_consumption->>'warehouse_id')::uuid;

      select b.id, b.quantity_minor, b.reserved_minor, b.version
        into v_balance
        from public.inventory_balances b
       where b.organization_id = v_org
         and b.warehouse_id = v_warehouse
         and b.variant_id = (v_consumption->>'variant_id')::uuid
       for update;

      if not found then
        perform app.conflict('INSUFFICIENT_STOCK', 'Existencias insuficientes para consumir');
      end if;

      v_reserved_for_sale := 0;
      v_rows := 0;
      if v_dining is not null then
        perform 1
          from public.inventory_reservations r
          join public.customer_orders o on o.id = r.customer_order_id
         where r.organization_id = v_org
           and r.warehouse_id = v_warehouse
           and r.variant_id = (v_consumption->>'variant_id')::uuid
           and r.status = 'ACTIVE'
           and o.dining_session_id = v_dining
         for update of r;

        select coalesce(sum(r.quantity_minor), 0)
          into v_reserved_for_sale
          from public.inventory_reservations r
          join public.customer_orders o on o.id = r.customer_order_id
         where r.organization_id = v_org
           and r.warehouse_id = v_warehouse
           and r.variant_id = (v_consumption->>'variant_id')::uuid
           and r.status = 'ACTIVE'
           and o.dining_session_id = v_dining;
      end if;

      if v_balance.quantity_minor - v_balance.reserved_minor
         + v_reserved_for_sale < v_qty then
        perform app.conflict('INSUFFICIENT_STOCK', 'Existencias insuficientes para consumir');
      end if;

      if v_dining is not null and v_reserved_for_sale > 0 then
        update public.inventory_reservations r
           set status = 'CONSUMED'
          from public.customer_orders o
         where o.id = r.customer_order_id
           and r.organization_id = v_org
           and r.warehouse_id = v_warehouse
           and r.variant_id = (v_consumption->>'variant_id')::uuid
           and r.status = 'ACTIVE'
           and o.dining_session_id = v_dining;
        get diagnostics v_rows = row_count;
        v_reservations_consumed := v_reservations_consumed + v_rows;
      end if;

      update public.inventory_balances
         set quantity_minor = quantity_minor - v_qty,
             reserved_minor = greatest(0, reserved_minor - v_reserved_for_sale),
             version = version + 1,
             updated_at = now()
       where id = v_balance.id;

      insert into public.inventory_movements(
        id, organization_id, warehouse_id, variant_id, sale_id, movement_type,
        quantity_minor, reason, source_terminal_id, idempotency_key,
        before_version, created_by
      ) values (
        gen_random_uuid(), v_org, v_warehouse,
        (v_consumption->>'variant_id')::uuid, v_sale_id, 'SALE_CONSUMPTION',
        -v_qty, 'Consumo por venta', v_terminal,
        v_key || ':inv:' || (v_consumption->>'variant_id') || ':' ||
        (v_consumption->>'warehouse_id'),
        v_balance.version, v_profile
      );
    end loop;

    -- La sesión se cierra: toda reserva activa que no se consumió se libera
    -- para que no quede stock retenido por una mesa ya cobrada.
    if v_dining is not null then
      for v_leftover in
        select r.warehouse_id, r.variant_id,
               sum(r.quantity_minor)::bigint as quantity_minor
          from public.inventory_reservations r
          join public.customer_orders o on o.id = r.customer_order_id
         where r.organization_id = v_org
           and r.status = 'ACTIVE'
           and o.dining_session_id = v_dining
         group by r.warehouse_id, r.variant_id
      loop
        update public.inventory_reservations r
           set status = 'RELEASED', released_at = now()
          from public.customer_orders o
         where o.id = r.customer_order_id
           and r.organization_id = v_org
           and r.status = 'ACTIVE'
           and r.warehouse_id = v_leftover.warehouse_id
           and r.variant_id = v_leftover.variant_id
           and o.dining_session_id = v_dining;

        update public.inventory_balances
           set reserved_minor = greatest(0, reserved_minor - v_leftover.quantity_minor),
               version = version + 1,
               updated_at = now()
         where organization_id = v_org
           and warehouse_id = v_leftover.warehouse_id
           and variant_id = v_leftover.variant_id;
      end loop;

      update public.dining_sessions
         set status = 'CLOSED', closed_at = now(), sale_id = v_sale_id,
             base_version = base_version + 1
       where id = v_dining
      ;
      update public.dining_tables
         set status = 'FREE', updated_at = now(), version = version + 1
       where id = v_table;
    end if;

    perform app.write_audit(
      'SALE_CONFIRMED_REMOTE', 'sale', v_sale_id, v_branch, v_terminal, v_profile,
      null, null, null,
      jsonb_build_object('total_minor', v_total, 'currency', v_currency,
                         'dining_session_id', v_dining,
                         'reservations_consumed', v_reservations_consumed)
    );

    return app.record_receipt(
      v_org, v_terminal, 'confirm_sale', 'sale', v_sale_id, v_key,
      'sale.v1', p_payload, 1
    );
  exception
    when unique_violation then
      v_receipt := app.lookup_receipt(v_org, v_key);
      if v_receipt is not null then
        return v_receipt;
      end if;
      raise;
    when others then
      get stacked diagnostics v_hint = pg_exception_hint,
                                v_message = message_text;
      if v_hint is not null
         and v_hint not in ('FORBIDDEN', 'UNAUTHENTICATED') then
        return app.finish_conflict(
          v_org, v_terminal, 'confirm_sale', v_key, v_schema, p_payload,
          v_hint, v_message
        );
      end if;
      raise;
  end;
end;
$$;


-- ============================================================================
-- MIGRACION: 20261126090600_0006_harden_app_grants.sql
-- ============================================================================

-- 0006: los helpers de app.* son internos.
-- Los usan las RPC SECURITY DEFINER y las políticas RLS, nunca un cliente.
-- Con EXECUTE por defecto a PUBLIC y USAGE de anon, un cliente anónimo podía
-- invocar app.record_receipt/app.write_audit y forjar sync_operations y
-- auditoría saltándose RLS.

revoke all on all functions in schema app from public;
revoke usage on schema app from anon;

-- Las políticas RLS se evalúan con el rol consultante y necesitan estos
-- helpers; sus grants explícitos de 0002/0005 se conservan.
grant usage on schema app to authenticated;

-- Aplica a funciones futuras creadas por el rol que ejecuta las migraciones.
alter default privileges in schema app revoke execute on functions from public;


-- ============================================================================
-- MIGRACION: 20261213090000_0007_branch_scope.sql
-- ============================================================================

-- 0007: alcance global explícito por perfil (deny-by-default).
-- Un perfil solo alcanza las sucursales registradas en profile_branches.
-- all_branches=true es una excepción explícita y auditable; nunca se infiere
-- del nombre del rol ni de la ausencia de filas en profile_branches.

alter table public.profiles
  add column if not exists all_branches boolean not null default false;

comment on column public.profiles.all_branches is
  'Acceso explícito a todas las sucursales de la propia organización. No se deriva de roles en tiempo de ejecución.';

-- Backfill único para administradores de organización ya existentes.
-- Solo considera filas de profile_roles y roles de la misma organización que
-- el perfil; no toca perfiles con roles de otra organización.
update public.profiles p
   set all_branches = true
 where p.all_branches = false
   and exists (
     select 1
       from public.profile_roles pr
       join public.roles r on r.id = pr.role_id
      where pr.profile_id = p.id
        and pr.organization_id = p.organization_id
        and r.organization_id = p.organization_id
        and r.code = 'org_admin'
   );


-- ============================================================================
-- MIGRACION: 20261213090100_0008_authz_helpers.sql
-- ============================================================================

-- 0008: helpers de autorización endurecidos.
-- Reglas: perfil activo, organización activa, rol y asignación dentro de la
-- misma organización, sucursal existente y asignación explícita. Ante cualquier
-- duda se devuelve false (deny-by-default).

create or replace function app.current_profile_id() returns uuid
language sql stable security definer
set search_path = public, pg_temp
as $$
  select p.id
  from public.profiles p
  join public.organizations o on o.id = p.organization_id
  where p.id = auth.uid()
    and p.status = 'active'
    and p.deleted_at is null
    and o.status = 'active'
    and o.deleted_at is null
  limit 1;
$$;

create or replace function app.current_organization_id() returns uuid
language sql stable security definer
set search_path = public, pg_temp
as $$
  select p.organization_id
  from public.profiles p
  where p.id = app.current_profile_id()
  limit 1;
$$;

create or replace function app.has_permission_in(p_organization uuid, p_code text)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.profiles p
    join public.organizations o on o.id = p.organization_id
    join public.profile_roles pr on pr.profile_id = p.id
    join public.roles r on r.id = pr.role_id
    join public.role_permissions rp on rp.role_id = r.id
    join public.permissions perm on perm.id = rp.permission_id
    where p.id = app.current_profile_id()
      and p.organization_id = p_organization
      and p.status = 'active'
      and p.deleted_at is null
      and o.status = 'active'
      and o.deleted_at is null
      and pr.organization_id = p_organization
      and r.organization_id = p_organization
      and perm.code = p_code
  );
$$;

create or replace function app.has_permission(p_code text) returns boolean
language sql stable
set search_path = public, pg_temp
as $$
  select app.has_permission_in(app.current_organization_id(), p_code);
$$;

create or replace function app.branch_allowed(p_organization uuid, p_branch uuid)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.profiles p
    join public.organizations o on o.id = p.organization_id
    join public.branches b
      on b.id = p_branch
     and b.organization_id = p_organization
     and b.deleted_at is null
    where p.id = app.current_profile_id()
      and p.organization_id = p_organization
      and p.status = 'active'
      and p.deleted_at is null
      and o.status = 'active'
      and o.deleted_at is null
      and (
        p.all_branches
        or exists (
          select 1
          from public.profile_branches pb
          where pb.profile_id = p.id
            and pb.organization_id = p_organization
            and pb.branch_id = p_branch
        )
      )
  )
  and app.has_permission_in(p_organization, 'org.read');
$$;

create or replace function app.assert_branch_allowed(p_organization uuid, p_branch uuid)
returns void
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
begin
  if not app.branch_allowed(p_organization, p_branch) then
    raise exception 'FORBIDDEN: sucursal fuera del alcance del perfil'
      using errcode = 'P0001', hint = 'FORBIDDEN';
  end if;
end;
$$;

create or replace function app.assert_permission(p_code text) returns void
language plpgsql stable
set search_path = public, pg_temp
as $$
begin
  if not app.has_permission(p_code) then
    raise exception 'FORBIDDEN: permiso % requerido', p_code
      using errcode = 'P0001', hint = 'FORBIDDEN';
  end if;
end;
$$;

create or replace function app.require_profile() returns uuid
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.current_profile_id();
begin
  if v_profile is null then
    raise exception 'UNAUTHENTICATED: perfil activo y organización activa requeridos'
      using errcode = 'P0001', hint = 'UNAUTHENTICATED';
  end if;
  return v_profile;
end;
$$;

create or replace function app.conflict(p_code text, p_message text) returns void
language plpgsql
set search_path = public, pg_temp
as $$
begin
  raise exception '%: %', p_code, p_message
    using errcode = 'P0001', hint = p_code;
end;
$$;

create or replace function app.assert_active_terminal(p_terminal uuid, p_branch uuid)
returns void
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
begin
  if not exists (
    select 1
    from public.terminals t
    where t.id = p_terminal
      and t.organization_id = app.current_organization_id()
      and t.branch_id = p_branch
      and t.status = 'active'
  ) then
    perform app.conflict('TERMINAL_INVALID', 'Terminal inexistente, de otra sucursal o revocado');
  end if;

  perform app.assert_branch_allowed(app.current_organization_id(), p_branch);
end;
$$;

-- El campo scope se conserva como metadato histórico. La autorización efectiva
-- por sucursal no se deriva de él.
comment on column public.role_permissions.scope is
  'Metadato de alcance; la autorización por sucursal usa profiles.all_branches y profile_branches.';

-- Los triggers no necesitan resolución de nombres fuera de public/pg_temp.
alter function app.touch_updated_at() set search_path = public, pg_temp;
alter function app.reject_mutation() set search_path = public, pg_temp;
alter function app.sync_customer_order_status() set search_path = public, pg_temp;


-- ============================================================================
-- MIGRACION: 20261213090200_0009_rpc_branch_checks.sql
-- ============================================================================

-- 0009: autorización de sucursal antes de idempotencia y escrituras.
-- Estrategia: los cuerpos RPC existentes se mueven al esquema interno como
-- app.rpc_*_internal (sin EXECUTE para clientes). En public queda una puerta
-- SECURITY DEFINER que resuelve la sucursal desde servidor, exige
-- branch_allowed y solo entonces delega en el cuerpo interno. Así un replay de
-- idempotencia nunca revela ni aplica operaciones de una sucursal no asignada.
-- rpc_pull_catalog no recibe sucursal: ya filtra por branch_allowed.

alter function public.rpc_register_terminal(jsonb) set schema app;
alter function app.rpc_register_terminal(jsonb) rename to rpc_register_terminal_internal;

alter function public.rpc_revoke_terminal(jsonb) set schema app;
alter function app.rpc_revoke_terminal(jsonb) rename to rpc_revoke_terminal_internal;

alter function public.rpc_confirm_sale(jsonb) set schema app;
alter function app.rpc_confirm_sale(jsonb) rename to rpc_confirm_sale_internal;

alter function public.rpc_adjust_inventory(jsonb) set schema app;
alter function app.rpc_adjust_inventory(jsonb) rename to rpc_adjust_inventory_internal;

alter function public.rpc_open_cash_session(jsonb) set schema app;
alter function app.rpc_open_cash_session(jsonb) rename to rpc_open_cash_session_internal;

alter function public.rpc_close_cash_session(jsonb) set schema app;
alter function app.rpc_close_cash_session(jsonb) rename to rpc_close_cash_session_internal;

alter function public.rpc_open_dining_session(jsonb) set schema app;
alter function app.rpc_open_dining_session(jsonb) rename to rpc_open_dining_session_internal;

alter function public.rpc_add_dining_item(jsonb) set schema app;
alter function app.rpc_add_dining_item(jsonb) rename to rpc_add_dining_item_internal;

alter function public.rpc_send_production(jsonb) set schema app;
alter function app.rpc_send_production(jsonb) rename to rpc_send_production_internal;

alter function public.rpc_update_production_status(jsonb) set schema app;
alter function app.rpc_update_production_status(jsonb) rename to rpc_update_production_status_internal;

alter function public.rpc_create_pairing_code(jsonb) set schema app;
alter function app.rpc_create_pairing_code(jsonb) rename to rpc_create_pairing_code_internal;

alter function public.rpc_revoke_customer_device(jsonb) set schema app;
alter function app.rpc_revoke_customer_device(jsonb) rename to rpc_revoke_customer_device_internal;

-- Terminales --------------------------------------------------------------

create or replace function public.rpc_register_terminal(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_branch uuid := (p_payload->>'branch_id')::uuid;
begin
  perform app.require_profile();
  if v_branch is not null then
    perform app.assert_branch_allowed(v_org, v_branch);
  end if;
  return app.rpc_register_terminal_internal(p_payload);
end;
$$;

create or replace function public.rpc_revoke_terminal(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_terminal uuid := (p_payload->>'terminal_id')::uuid;
  v_branch uuid;
begin
  perform app.require_profile();
  if v_terminal is not null then
    select t.branch_id into v_branch
      from public.terminals t
     where t.id = v_terminal
       and t.organization_id = v_org;
    if v_branch is not null then
      perform app.assert_branch_allowed(v_org, v_branch);
    end if;
  end if;
  return app.rpc_revoke_terminal_internal(p_payload);
end;
$$;

-- Venta -------------------------------------------------------------------

create or replace function public.rpc_confirm_sale(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_branch uuid := (p_payload->'sale'->>'branch_id')::uuid;
  v_terminal uuid := (p_payload->'sale'->>'terminal_id')::uuid;
  v_terminal_branch uuid;
  v_consumption jsonb;
  v_payment jsonb;
  v_warehouse uuid;
  v_warehouse_branch uuid;
  v_rate uuid;
begin
  perform app.require_profile();

  if v_terminal is not null then
    select t.branch_id into v_terminal_branch
      from public.terminals t
     where t.id = v_terminal
       and t.organization_id = v_org;
    if v_terminal_branch is not null then
      perform app.assert_branch_allowed(v_org, v_terminal_branch);
      if v_branch is not null and v_branch <> v_terminal_branch then
        raise exception 'FORBIDDEN: terminal de sucursal distinta a la venta'
          using errcode = 'P0001', hint = 'FORBIDDEN';
      end if;
    end if;
  end if;

  if v_branch is not null then
    perform app.assert_branch_allowed(v_org, v_branch);
  end if;

  -- El consumo de inventario solo puede tocar almacenes de la sucursal vendida.
  for v_consumption in
    select e.value
      from jsonb_array_elements(
             coalesce(p_payload->'inventory_consumptions', '[]'::jsonb)
           ) e
  loop
    if coalesce(v_consumption->>'warehouse_id', '') ~ '^[0-9a-fA-F-]{36}$' then
      v_warehouse := (v_consumption->>'warehouse_id')::uuid;
      select w.branch_id into v_warehouse_branch
        from public.warehouses w
       where w.id = v_warehouse
         and w.organization_id = v_org;
      if v_warehouse_branch is not null then
        perform app.assert_branch_allowed(v_org, v_warehouse_branch);
        if v_branch is not null and v_warehouse_branch <> v_branch then
          raise exception 'FORBIDDEN: almacén de sucursal distinta a la venta'
            using errcode = 'P0001', hint = 'FORBIDDEN';
        end if;
      end if;
    end if;
  end loop;

  -- Las tasas de cambio referenciadas deben pertenecer a la organización.
  if coalesce(p_payload->'sale'->>'exchange_rate_snapshot_id', '')
       ~ '^[0-9a-fA-F-]{36}$' then
    v_rate := (p_payload->'sale'->>'exchange_rate_snapshot_id')::uuid;
    if not exists (
      select 1 from public.exchange_rates r
       where r.id = v_rate and r.organization_id = v_org
    ) then
      raise exception 'FORBIDDEN: tasa de cambio ajena a la organización'
        using errcode = 'P0001', hint = 'FORBIDDEN';
    end if;
  end if;

  for v_payment in
    select e.value from jsonb_array_elements(
           coalesce(p_payload->'payments', '[]'::jsonb)
         ) e
  loop
    if coalesce(v_payment->>'exchange_rate_snapshot_id', '')
         ~ '^[0-9a-fA-F-]{36}$' then
      v_rate := (v_payment->>'exchange_rate_snapshot_id')::uuid;
      if not exists (
        select 1 from public.exchange_rates r
         where r.id = v_rate and r.organization_id = v_org
      ) then
        raise exception 'FORBIDDEN: tasa de cambio ajena a la organización'
          using errcode = 'P0001', hint = 'FORBIDDEN';
      end if;
    end if;
  end loop;

  return app.rpc_confirm_sale_internal(p_payload);
end;
$$;

-- Inventario --------------------------------------------------------------

create or replace function public.rpc_adjust_inventory(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_warehouse uuid := (p_payload->>'warehouse_id')::uuid;
  v_terminal uuid := nullif(p_payload->>'terminal_id', '')::uuid;
  v_warehouse_branch uuid;
  v_terminal_branch uuid;
  v_terminal_status text;
begin
  perform app.require_profile();

  if v_warehouse is not null then
    select w.branch_id into v_warehouse_branch
      from public.warehouses w
     where w.id = v_warehouse
       and w.organization_id = v_org;
    if v_warehouse_branch is not null then
      perform app.assert_branch_allowed(v_org, v_warehouse_branch);
    end if;
  end if;

  if v_terminal is not null then
    select t.branch_id, t.status
      into v_terminal_branch, v_terminal_status
      from public.terminals t
     where t.id = v_terminal
       and t.organization_id = v_org;

    -- Un terminal de otra organización, inexistente o revocado no puede
    -- quedar como origen de un ajuste de inventario.
    if v_terminal_branch is null or v_terminal_status <> 'active' then
      if coalesce(p_payload->>'idempotency_key', '') <> '' then
        return app.finish_conflict(
          v_org, null, 'adjust_inventory',
          p_payload->>'idempotency_key', p_payload->>'schema_version',
          p_payload, 'TERMINAL_INVALID',
          'Terminal inexistente, de otra organización o revocado'
        );
      end if;
      perform app.conflict(
        'TERMINAL_INVALID',
        'Terminal inexistente, de otra organización o revocado'
      );
    end if;

    perform app.assert_branch_allowed(v_org, v_terminal_branch);
    if v_warehouse_branch is not null
       and v_terminal_branch <> v_warehouse_branch then
      raise exception 'FORBIDDEN: terminal y almacén de sucursales distintas'
        using errcode = 'P0001', hint = 'FORBIDDEN';
    end if;
  end if;

  return app.rpc_adjust_inventory_internal(p_payload);
end;
$$;

-- Caja --------------------------------------------------------------------

create or replace function public.rpc_open_cash_session(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_register uuid := (p_payload->>'cash_register_id')::uuid;
  v_terminal uuid := (p_payload->>'terminal_id')::uuid;
  v_branch uuid;
  v_terminal_branch uuid;
begin
  perform app.require_profile();

  if v_register is not null then
    select c.branch_id into v_branch
      from public.cash_registers c
     where c.id = v_register
       and c.organization_id = v_org;
    if v_branch is not null then
      perform app.assert_branch_allowed(v_org, v_branch);
    end if;
  end if;

  if v_terminal is not null then
    select t.branch_id into v_terminal_branch
      from public.terminals t
     where t.id = v_terminal
       and t.organization_id = v_org;
    if v_terminal_branch is not null then
      perform app.assert_branch_allowed(v_org, v_terminal_branch);
      if v_branch is not null and v_branch <> v_terminal_branch then
        raise exception 'FORBIDDEN: caja y terminal de sucursales distintas'
          using errcode = 'P0001', hint = 'FORBIDDEN';
      end if;
    end if;
  end if;

  return app.rpc_open_cash_session_internal(p_payload);
end;
$$;

create or replace function public.rpc_close_cash_session(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_session uuid := (p_payload->>'cash_session_id')::uuid;
  v_branch uuid;
begin
  perform app.require_profile();
  if v_session is not null then
    select s.branch_id into v_branch
      from public.cash_sessions s
     where s.id = v_session
       and s.organization_id = v_org;
    if v_branch is not null then
      perform app.assert_branch_allowed(v_org, v_branch);
    end if;
  end if;
  return app.rpc_close_cash_session_internal(p_payload);
end;
$$;

-- Salón y producción ------------------------------------------------------

create or replace function public.rpc_open_dining_session(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_table uuid := (p_payload->>'dining_table_id')::uuid;
  v_terminal uuid := (p_payload->>'terminal_id')::uuid;
  v_branch uuid;
  v_terminal_branch uuid;
begin
  perform app.require_profile();

  if v_table is not null then
    select t.branch_id into v_branch
      from public.dining_tables t
     where t.id = v_table
       and t.organization_id = v_org;
    if v_branch is not null then
      perform app.assert_branch_allowed(v_org, v_branch);
    end if;
  end if;

  if v_terminal is not null then
    select t.branch_id into v_terminal_branch
      from public.terminals t
     where t.id = v_terminal
       and t.organization_id = v_org;
    if v_terminal_branch is not null then
      perform app.assert_branch_allowed(v_org, v_terminal_branch);
      if v_branch is not null and v_branch <> v_terminal_branch then
        raise exception 'FORBIDDEN: mesa y terminal de sucursales distintas'
          using errcode = 'P0001', hint = 'FORBIDDEN';
      end if;
    end if;
  end if;

  return app.rpc_open_dining_session_internal(p_payload);
end;
$$;

create or replace function public.rpc_add_dining_item(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_session uuid := (p_payload->>'dining_session_id')::uuid;
  v_branch uuid;
begin
  perform app.require_profile();
  if v_session is not null then
    select s.branch_id into v_branch
      from public.dining_sessions s
     where s.id = v_session
       and s.organization_id = v_org;
    if v_branch is not null then
      perform app.assert_branch_allowed(v_org, v_branch);
    end if;
  end if;
  return app.rpc_add_dining_item_internal(p_payload);
end;
$$;

create or replace function public.rpc_send_production(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_session uuid := (p_payload->>'dining_session_id')::uuid;
  v_branch uuid;
begin
  perform app.require_profile();
  if v_session is not null then
    select s.branch_id into v_branch
      from public.dining_sessions s
     where s.id = v_session
       and s.organization_id = v_org;
    if v_branch is not null then
      perform app.assert_branch_allowed(v_org, v_branch);
    end if;
  end if;
  return app.rpc_send_production_internal(p_payload);
end;
$$;

create or replace function public.rpc_update_production_status(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_order uuid := (p_payload->>'production_order_id')::uuid;
  v_branch uuid;
begin
  perform app.require_profile();
  if v_order is not null then
    select o.branch_id into v_branch
      from public.production_orders o
     where o.id = v_order
       and o.organization_id = v_org;
    if v_branch is not null then
      perform app.assert_branch_allowed(v_org, v_branch);
    end if;
  end if;
  return app.rpc_update_production_status_internal(p_payload);
end;
$$;

-- Dispositivos ------------------------------------------------------------

create or replace function public.rpc_create_pairing_code(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_branch uuid := (p_payload->>'branch_id')::uuid;
begin
  perform app.require_profile();
  if v_branch is not null then
    perform app.assert_branch_allowed(v_org, v_branch);
  end if;
  return app.rpc_create_pairing_code_internal(p_payload);
end;
$$;

create or replace function public.rpc_revoke_customer_device(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_device uuid := (p_payload->>'device_id')::uuid;
  v_branch uuid;
begin
  perform app.require_profile();
  if v_device is not null then
    select d.branch_id into v_branch
      from public.customer_devices d
     where d.id = v_device
       and d.organization_id = v_org;
    if v_branch is not null then
      perform app.assert_branch_allowed(v_org, v_branch);
    end if;
  end if;
  return app.rpc_revoke_customer_device_internal(p_payload);
end;
$$;

-- Contexto de tablet: la mesa vinculada debe pertenecer a la organización y
-- sucursal del dispositivo, y estar activa. Un binding manipulado no resuelve.
create or replace function app.resolve_device(p_token text)
returns table (
  organization_id uuid,
  branch_id uuid,
  device_id uuid,
  table_id uuid,
  table_name text,
  session_id uuid
)
language plpgsql volatile security definer
set search_path = public, pg_temp
as $$
declare
  v_organization_id uuid;
  v_branch_id uuid;
begin
  if p_token is null or length(p_token) < 16 then
    perform app.conflict('DEVICE_SESSION_INVALID', 'Token de dispositivo requerido');
  end if;

  select s.organization_id, d.branch_id
    into v_organization_id, v_branch_id
    from public.customer_device_sessions s
    join public.customer_devices d on d.id = s.customer_device_id
    join public.customer_table_bindings b
      on b.customer_device_id = d.id and b.status = 'ACTIVE'
    join public.dining_tables t on t.id = b.dining_table_id
   where s.token_hash = app.hash_token(p_token)
     and s.status = 'ACTIVE'
     and s.expires_at > now()
     and d.status = 'ACTIVE'
     and s.organization_id = d.organization_id
     and b.organization_id = d.organization_id
     and t.organization_id = d.organization_id
     and t.branch_id = d.branch_id
     and t.active
   limit 1;

  if not found then
    perform app.conflict(
      'DEVICE_SESSION_INVALID',
      'Sesión de dispositivo inválida, vencida o revocada'
    );
  end if;

  -- Contexto de sucursal del dispositivo para acotar la idempotencia (0010).
  perform set_config('app.device_organization_id', v_organization_id::text, true);
  perform set_config('app.device_branch_id', v_branch_id::text, true);

  return query
  select s.organization_id, d.branch_id, d.id, b.dining_table_id, t.name, s.id
    from public.customer_device_sessions s
    join public.customer_devices d on d.id = s.customer_device_id
    join public.customer_table_bindings b
      on b.customer_device_id = d.id and b.status = 'ACTIVE'
    join public.dining_tables t on t.id = b.dining_table_id
   where s.token_hash = app.hash_token(p_token)
     and s.status = 'ACTIVE'
     and s.expires_at > now()
     and d.status = 'ACTIVE'
     and s.organization_id = d.organization_id
     and b.organization_id = d.organization_id
     and t.organization_id = d.organization_id
     and t.branch_id = d.branch_id
     and t.active;
end;
$$;

-- El código de vinculación solo es válido si su mesa pertenece a la misma
-- organización y sucursal declaradas por el código.
create or replace function public.rpc_claim_pairing_code(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_code text := trim(coalesce(p_payload->>'pairing_code', ''));
  v_fingerprint text := p_payload->>'device_fingerprint';
  v_label text := nullif(trim(p_payload->>'label'), '');
  v_pairing uuid;
  v_org uuid;
  v_branch uuid;
  v_table uuid;
  v_table_name text;
  v_expires timestamptz;
  v_status text;
  v_device uuid;
  v_device_status text;
  v_fingerprint_hash text;
  v_session jsonb;
begin
  if v_code !~ '^[0-9]{8}$' then
    perform app.conflict('PAIRING_CODE_INVALID', 'Código de vinculación inválido');
  end if;
  if v_fingerprint is null or length(v_fingerprint) < 8 or length(v_fingerprint) > 200 then
    perform app.conflict('DEVICE_FINGERPRINT_INVALID', 'Huella de dispositivo inválida');
  end if;
  if v_label is not null and length(v_label) > 60 then
    perform app.conflict('VALIDATION', 'label excede 60 caracteres');
  end if;

  select c.id, c.organization_id, c.branch_id, c.dining_table_id,
         c.expires_at, c.status, t.name
    into v_pairing, v_org, v_branch, v_table, v_expires, v_status, v_table_name
    from public.device_pairing_codes c
    join public.dining_tables t
      on t.id = c.dining_table_id
     and t.organization_id = c.organization_id
     and t.branch_id = c.branch_id
     and t.active
   where c.code_hash = app.hash_token(v_code)
   for update of c;

  if v_pairing is null or v_status <> 'ACTIVE' then
    perform app.conflict('PAIRING_CODE_INVALID', 'Código inexistente o ya utilizado');
  end if;
  if v_expires <= now() then
    update public.device_pairing_codes set status = 'EXPIRED' where id = v_pairing;
    perform app.conflict('PAIRING_CODE_EXPIRED', 'Código de vinculación vencido');
  end if;

  v_fingerprint_hash := app.hash_token(v_fingerprint);

  select d.id, d.status into v_device, v_device_status
    from public.customer_devices d
   where d.organization_id = v_org
     and d.device_fingerprint_hash = v_fingerprint_hash
   for update;

  if v_device is null then
    insert into public.customer_devices(
      organization_id, branch_id, label, device_fingerprint_hash, last_seen_at
    ) values (
      v_org, v_branch, coalesce(v_label, 'Tablet ' || v_table_name),
      v_fingerprint_hash, now()
    ) returning id into v_device;
  elsif v_device_status = 'REVOKED' then
    perform app.conflict('DEVICE_REVOKED', 'Dispositivo revocado; requiere alta administrativa');
  else
    update public.customer_devices
       set label = coalesce(v_label, label),
           branch_id = v_branch,
           last_seen_at = now()
     where id = v_device;
    update public.customer_device_sessions
       set status = 'REVOKED', revoked_at = now()
     where customer_device_id = v_device and status = 'ACTIVE';
    update public.customer_table_bindings
       set status = 'REVOKED', revoked_at = now()
     where customer_device_id = v_device and status = 'ACTIVE';
  end if;

  insert into public.customer_table_bindings(
    organization_id, customer_device_id, dining_table_id
  ) values (
    v_org, v_device, v_table
  );

  update public.device_pairing_codes
     set status = 'USED', used_at = now(), claimed_device_id = v_device
   where id = v_pairing;

  insert into public.audit_logs(
    organization_id, branch_id, customer_device_id, action, entity_type,
    entity_id, after_json, occurred_at
  ) values (
    v_org, v_branch, v_device, 'DEVICE_PAIRED', 'customer_device',
    v_device,
    jsonb_build_object('pairing_code_id', v_pairing, 'table_id', v_table),
    now()
  );

  v_session := app.issue_device_session(v_device);
  return jsonb_build_object(
    'accepted', true,
    'duplicate', false,
    'device_id', v_device,
    'organization_id', v_org,
    'branch_id', v_branch,
    'table', jsonb_build_object('id', v_table, 'name', v_table_name)
  ) || v_session;
end;
$$;

-- Los cuerpos internos y las funciones auxiliares no son invocables por
-- clientes. 0011 consolida la lista blanca; aquí se cierra la ventana de 0009.
revoke all on function app.rpc_register_terminal_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_revoke_terminal_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_confirm_sale_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_adjust_inventory_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_open_cash_session_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_close_cash_session_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_open_dining_session_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_add_dining_item_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_send_production_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_update_production_status_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_create_pairing_code_internal(jsonb) from public, anon, authenticated;
revoke all on function app.rpc_revoke_customer_device_internal(jsonb) from public, anon, authenticated;

revoke all on function public.rpc_register_terminal(jsonb) from public, anon;
revoke all on function public.rpc_revoke_terminal(jsonb) from public, anon;
revoke all on function public.rpc_confirm_sale(jsonb) from public, anon;
revoke all on function public.rpc_adjust_inventory(jsonb) from public, anon;
revoke all on function public.rpc_open_cash_session(jsonb) from public, anon;
revoke all on function public.rpc_close_cash_session(jsonb) from public, anon;
revoke all on function public.rpc_open_dining_session(jsonb) from public, anon;
revoke all on function public.rpc_add_dining_item(jsonb) from public, anon;
revoke all on function public.rpc_send_production(jsonb) from public, anon;
revoke all on function public.rpc_update_production_status(jsonb) from public, anon;
revoke all on function public.rpc_create_pairing_code(jsonb) from public, anon;
revoke all on function public.rpc_revoke_customer_device(jsonb) from public, anon;

grant execute on function public.rpc_register_terminal(jsonb) to authenticated;
grant execute on function public.rpc_revoke_terminal(jsonb) to authenticated;
grant execute on function public.rpc_confirm_sale(jsonb) to authenticated;
grant execute on function public.rpc_adjust_inventory(jsonb) to authenticated;
grant execute on function public.rpc_open_cash_session(jsonb) to authenticated;
grant execute on function public.rpc_close_cash_session(jsonb) to authenticated;
grant execute on function public.rpc_open_dining_session(jsonb) to authenticated;
grant execute on function public.rpc_add_dining_item(jsonb) to authenticated;
grant execute on function public.rpc_send_production(jsonb) to authenticated;
grant execute on function public.rpc_update_production_status(jsonb) to authenticated;
grant execute on function public.rpc_create_pairing_code(jsonb) to authenticated;
grant execute on function public.rpc_revoke_customer_device(jsonb) to authenticated;


-- ============================================================================
-- MIGRACION: 20261213090300_0010_internal_helpers.sql
-- ============================================================================

-- 0010: helpers internos endurecidos.
-- Solo se ejecutan desde RPC SECURITY DEFINER; 0011 retira EXECUTE a clientes.
-- Objetivo: que un payload no pueda inyectar organización, sucursal, terminal,
-- dispositivo ni perfil ajenos en recibos, auditoría o roles.
--
-- Endurecimiento de recibos (H8):
-- - sync_operations y sync_receipts registran la sucursal efectiva.
-- - lookup_receipt ya no confía en terminal_id IS NULL: deriva/usa la sucursal
--   y exige branch_allowed() para perfiles de personal o la sucursal de la
--   sesión de dispositivo para tablets.
-- - Una clave de idempotencia de otra sucursal no devuelve metadatos ni puede
--   reutilizarse para sobrescribir la operación existente.

alter table public.sync_operations
  add column if not exists branch_id uuid references public.branches(id);
alter table public.sync_receipts
  add column if not exists branch_id uuid references public.branches(id);

create index if not exists idx_sync_operations_branch
  on public.sync_operations(organization_id, branch_id);
create index if not exists idx_sync_receipts_branch
  on public.sync_receipts(organization_id, branch_id);

-- Unicidad de número de venta por organización (defecto secundario revisado).
create unique index if not exists uq_sales_org_sale_number
  on public.sales(organization_id, sale_number);

create or replace function app.operation_branch(
  p_organization uuid,
  p_terminal uuid,
  p_operation_type text,
  p_entity_type text,
  p_entity_id uuid,
  p_payload jsonb
) returns uuid
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
declare
  v_branch uuid;
  v_text text;
begin
  -- 1) Terminal explícito (fuente más directa cuando existe).
  if p_terminal is not null then
    select t.branch_id into v_branch
      from public.terminals t
     where t.id = p_terminal
       and t.organization_id = p_organization;
    if v_branch is not null then
      return v_branch;
    end if;
  end if;

  -- 2) Entidad persistida del recibo.
  if p_entity_type = 'terminal' then
    select t.branch_id into v_branch
      from public.terminals t
     where t.id = p_entity_id and t.organization_id = p_organization;
  elsif p_entity_type = 'sale' then
    select s.branch_id into v_branch
      from public.sales s
     where s.id = p_entity_id and s.organization_id = p_organization;
  elsif p_entity_type = 'cash_session' then
    select s.branch_id into v_branch
      from public.cash_sessions s
     where s.id = p_entity_id and s.organization_id = p_organization;
  elsif p_entity_type = 'dining_session' then
    select s.branch_id into v_branch
      from public.dining_sessions s
     where s.id = p_entity_id and s.organization_id = p_organization;
  elsif p_entity_type = 'dining_session_item' then
    select ds.branch_id into v_branch
      from public.dining_session_items i
      join public.dining_sessions ds on ds.id = i.dining_session_id
     where i.id = p_entity_id
       and i.organization_id = p_organization
       and ds.organization_id = p_organization;
  elsif p_entity_type = 'production_order' then
    select po.branch_id into v_branch
      from public.production_orders po
     where po.id = p_entity_id and po.organization_id = p_organization;
  elsif p_entity_type = 'inventory_balance' then
    select w.branch_id into v_branch
      from public.inventory_balances b
      join public.warehouses w on w.id = b.warehouse_id
     where b.id = p_entity_id
       and b.organization_id = p_organization
       and w.organization_id = p_organization;
  elsif p_entity_type = 'device_pairing_code' then
    select c.branch_id into v_branch
      from public.device_pairing_codes c
     where c.id = p_entity_id and c.organization_id = p_organization;
  elsif p_entity_type = 'customer_device' then
    select d.branch_id into v_branch
      from public.customer_devices d
     where d.id = p_entity_id and d.organization_id = p_organization;
  elsif p_entity_type = 'customer_order' then
    select o.branch_id into v_branch
      from public.customer_orders o
     where o.id = p_entity_id and o.organization_id = p_organization;
  end if;
  if v_branch is not null then
    return v_branch;
  end if;

  -- 3) Payload original (necesario para conflictos, donde entity_id es sintético).
  if p_payload is null then
    return null;
  end if;

  v_text := nullif(p_payload->'sale'->>'branch_id', '');
  if v_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select b.id into v_branch from public.branches b
     where b.id = v_text::uuid and b.organization_id = p_organization;
    if v_branch is not null then return v_branch; end if;
  end if;

  v_text := nullif(p_payload->>'branch_id', '');
  if v_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select b.id into v_branch from public.branches b
     where b.id = v_text::uuid and b.organization_id = p_organization;
    if v_branch is not null then return v_branch; end if;
  end if;

  v_text := nullif(p_payload->>'cash_session_id', '');
  if v_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select s.branch_id into v_branch from public.cash_sessions s
     where s.id = v_text::uuid and s.organization_id = p_organization;
    if v_branch is not null then return v_branch; end if;
  end if;

  v_text := nullif(p_payload->>'cash_register_id', '');
  if v_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select c.branch_id into v_branch from public.cash_registers c
     where c.id = v_text::uuid and c.organization_id = p_organization;
    if v_branch is not null then return v_branch; end if;
  end if;

  v_text := nullif(p_payload->>'dining_session_id', '');
  if v_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select s.branch_id into v_branch from public.dining_sessions s
     where s.id = v_text::uuid and s.organization_id = p_organization;
    if v_branch is not null then return v_branch; end if;
  end if;

  v_text := nullif(p_payload->>'dining_table_id', '');
  if v_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select t.branch_id into v_branch from public.dining_tables t
     where t.id = v_text::uuid and t.organization_id = p_organization;
    if v_branch is not null then return v_branch; end if;
  end if;

  v_text := nullif(p_payload->>'production_order_id', '');
  if v_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select po.branch_id into v_branch from public.production_orders po
     where po.id = v_text::uuid and po.organization_id = p_organization;
    if v_branch is not null then return v_branch; end if;
  end if;

  v_text := nullif(p_payload->>'warehouse_id', '');
  if v_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select w.branch_id into v_branch from public.warehouses w
     where w.id = v_text::uuid and w.organization_id = p_organization;
    if v_branch is not null then return v_branch; end if;
  end if;

  v_text := nullif(p_payload->>'device_id', '');
  if v_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select d.branch_id into v_branch from public.customer_devices d
     where d.id = v_text::uuid and d.organization_id = p_organization;
    if v_branch is not null then return v_branch; end if;
  end if;

  v_text := nullif(p_payload->>'terminal_id', '');
  if v_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select t.branch_id into v_branch from public.terminals t
     where t.id = v_text::uuid and t.organization_id = p_organization;
    if v_branch is not null then return v_branch; end if;
  end if;

  v_text := nullif(p_payload->>'session_token', '');
  if v_text is not null then
    select d.branch_id into v_branch
      from public.customer_device_sessions s
      join public.customer_devices d on d.id = s.customer_device_id
     where s.token_hash = app.hash_token(v_text)
       and s.organization_id = p_organization
       and d.organization_id = p_organization
     limit 1;
    if v_branch is not null then return v_branch; end if;
  end if;

  return null;
end;
$$;

create or replace function app.receipt_branch_allowed(
  p_organization uuid,
  p_branch uuid,
  p_profile uuid
) returns boolean
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
declare
  v_device_branch uuid;
  v_device_org uuid;
begin
  if p_branch is null then
    return false;
  end if;

  if p_profile is not null then
    return app.branch_allowed(p_organization, p_branch);
  end if;

  -- Contexto de tablet: app.resolve_device fija estos valores en la transacción.
  v_device_branch := nullif(current_setting('app.device_branch_id', true), '')::uuid;
  v_device_org := nullif(current_setting('app.device_organization_id', true), '')::uuid;
  if v_device_branch is null or v_device_org is distinct from p_organization then
    return false;
  end if;
  return p_branch = v_device_branch;
end;
$$;

-- Backfill de filas existentes (bases locales creadas antes de 0010).
update public.sync_operations o
   set branch_id = app.operation_branch(
         o.organization_id, o.terminal_id, o.operation_type,
         o.entity_type, o.entity_id, o.payload
       )
 where o.branch_id is null;

update public.sync_receipts r
   set branch_id = (
         select app.operation_branch(
                  o.organization_id, o.terminal_id, o.operation_type,
                  o.entity_type, o.entity_id, o.payload
                )
           from public.sync_operations o
          where o.id = r.sync_operation_id
       )
 where r.branch_id is null;

drop function if exists app.lookup_receipt(uuid, text);

create or replace function app.lookup_receipt(
  p_organization uuid,
  p_key text,
  p_branch uuid default null
)
returns jsonb
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.current_profile_id();
  v_result jsonb;
  v_branch uuid;
begin
  if p_key is null or p_key = '' then
    return null;
  end if;

  -- Un perfil staff solo puede consultar claves de su propia organización.
  if v_profile is not null
     and p_organization is distinct from app.current_organization_id() then
    return null;
  end if;

  select jsonb_build_object(
           'accepted', true,
           'duplicate', true,
           'operation_id', o.id,
           'operation_type', o.operation_type,
           'entity_id', o.entity_id,
           'idempotency_key', o.idempotency_key,
           'remote_version', r.remote_version,
           'applied_at', o.applied_at
         ),
         coalesce(
           r.branch_id,
           t.branch_id,
           app.operation_branch(
             p_organization, r.terminal_id, o.operation_type,
             o.entity_type, o.entity_id, o.payload
           )
         )
    into v_result, v_branch
    from public.sync_receipts r
    join public.sync_operations o on o.id = r.sync_operation_id
    left join public.terminals t
      on t.id = r.terminal_id and t.organization_id = p_organization
   where r.organization_id = p_organization
     and r.idempotency_key = p_key
     and r.accepted
   limit 1;

  if v_result is not null then
    if not app.receipt_branch_allowed(p_organization, v_branch, v_profile) then
      raise exception 'FORBIDDEN: recibo fuera del alcance del perfil'
        using errcode = 'P0001', hint = 'FORBIDDEN';
    end if;
    return v_result;
  end if;

  select jsonb_build_object(
           'accepted', false,
           'code', o.conflict_code,
           'message', coalesce(
             (
               select al.after_json->>'message'
               from public.audit_logs al
               where al.action = 'SYNC_OPERATION_CONFLICT'
                 and al.entity_id = o.id
               order by al.occurred_at desc
               limit 1
             ),
             'Conflicto registrado: ' || o.conflict_code
           ),
           'operation_id', o.id,
           'idempotency_key', o.idempotency_key
         ),
         coalesce(
           o.branch_id,
           t.branch_id,
           app.operation_branch(
             p_organization, o.terminal_id, o.operation_type,
             o.entity_type, o.entity_id, o.payload
           )
         )
    into v_result, v_branch
    from public.sync_operations o
    left join public.terminals t
      on t.id = o.terminal_id and t.organization_id = p_organization
   where o.organization_id = p_organization
     and o.idempotency_key = p_key
     and o.status = 'CONFLICT'
   limit 1;

  if v_result is not null then
    if not app.receipt_branch_allowed(p_organization, v_branch, v_profile) then
      raise exception 'FORBIDDEN: recibo fuera del alcance del perfil'
        using errcode = 'P0001', hint = 'FORBIDDEN';
    end if;
    return v_result;
  end if;

  return null;
end;
$$;

create or replace function app.record_receipt(
  p_organization uuid,
  p_terminal uuid,
  p_operation_type text,
  p_entity_type text,
  p_entity_id uuid,
  p_idempotency_key text,
  p_schema_version text,
  p_payload jsonb,
  p_remote_version bigint default 1
) returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.current_profile_id();
  v_operation uuid;
  v_terminal record;
  v_branch uuid;
begin
  if p_organization is null then
    perform app.conflict('VALIDATION', 'organization_id requerida');
  end if;
  if p_idempotency_key is null or p_idempotency_key = '' then
    perform app.conflict('VALIDATION', 'idempotency_key requerida');
  end if;

  if v_profile is not null
     and p_organization is distinct from app.current_organization_id() then
    raise exception 'FORBIDDEN: recibo de otra organización'
      using errcode = 'P0001', hint = 'FORBIDDEN';
  end if;

  if p_terminal is not null then
    select t.organization_id, t.branch_id, t.status
      into v_terminal
      from public.terminals t
     where t.id = p_terminal;

    if not found or v_terminal.organization_id <> p_organization then
      perform app.conflict('TERMINAL_INVALID', 'Terminal inexistente o de otra organización');
    end if;

    if v_profile is not null then
      perform app.assert_branch_allowed(p_organization, v_terminal.branch_id);
    end if;

    if v_terminal.status <> 'active'
       and p_operation_type is distinct from 'revoke_terminal' then
      perform app.conflict('TERMINAL_INVALID', 'Terminal revocado');
    end if;
  end if;

  v_branch := app.operation_branch(
    p_organization, p_terminal, p_operation_type,
    p_entity_type, p_entity_id, p_payload
  );

  insert into public.sync_operations(
    organization_id, branch_id, terminal_id, operation_type, entity_type,
    entity_id, idempotency_key, schema_version, payload, status, applied_at
  ) values (
    p_organization, v_branch, p_terminal, p_operation_type, p_entity_type,
    p_entity_id, p_idempotency_key, p_schema_version,
    coalesce(p_payload, '{}'::jsonb), 'APPLIED', now()
  ) returning id into v_operation;

  insert into public.sync_receipts(
    organization_id, branch_id, terminal_id, sync_operation_id,
    idempotency_key, operation_type, entity_id, result_status,
    remote_version, accepted
  ) values (
    p_organization, v_branch, p_terminal, v_operation,
    p_idempotency_key, p_operation_type, p_entity_id, 'accepted',
    p_remote_version, true
  );

  return jsonb_build_object(
    'accepted', true,
    'duplicate', false,
    'operation_id', v_operation,
    'operation_type', p_operation_type,
    'entity_id', p_entity_id,
    'idempotency_key', p_idempotency_key,
    'remote_version', p_remote_version,
    'applied_at', now()
  );
end;
$$;

create or replace function app.finish_conflict(
  p_organization uuid,
  p_terminal uuid,
  p_operation_type text,
  p_key text,
  p_schema_version text,
  p_payload jsonb,
  p_hint text,
  p_message text
) returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_operation uuid;
  v_branch uuid;
begin
  if p_key is null or p_key = '' then
    return jsonb_build_object('accepted', false, 'code', p_hint, 'message', p_message);
  end if;

  v_branch := app.operation_branch(
    p_organization, p_terminal, p_operation_type, null, null, p_payload
  );

  insert into public.sync_operations(
    organization_id, branch_id, terminal_id, operation_type, entity_type,
    entity_id, idempotency_key, schema_version, payload, status, conflict_code
  ) values (
    p_organization, v_branch, p_terminal, p_operation_type, 'operation',
    gen_random_uuid(), p_key, coalesce(p_schema_version, 'unknown'),
    coalesce(p_payload, '{}'::jsonb), 'CONFLICT', p_hint
  )
  on conflict (organization_id, idempotency_key) do update
    set status = 'CONFLICT',
        conflict_code = excluded.conflict_code,
        branch_id = coalesce(public.sync_operations.branch_id, excluded.branch_id)
  returning id into v_operation;

  insert into public.audit_logs(
    organization_id, branch_id, terminal_id, profile_id, action, entity_type,
    entity_id, reason, after_json, occurred_at
  ) values (
    p_organization, v_branch, p_terminal, app.current_profile_id(),
    'SYNC_OPERATION_CONFLICT', p_operation_type, v_operation, p_hint,
    jsonb_build_object('code', p_hint, 'message', p_message), now()
  );

  return jsonb_build_object(
    'accepted', false,
    'code', p_hint,
    'message', p_message,
    'operation_id', v_operation,
    'idempotency_key', p_key
  );
end;
$$;

-- Las lecturas directas de sincronización también respetan el alcance de
-- sucursal del perfil (antes solo filtraban por organización).
drop policy if exists sync_operations_select on public.sync_operations;
create policy sync_operations_select on public.sync_operations
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'sync.read')
         and branch_id is not null
         and app.branch_allowed(organization_id, branch_id));

drop policy if exists sync_receipts_select on public.sync_receipts;
create policy sync_receipts_select on public.sync_receipts
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'sync.read')
         and branch_id is not null
         and app.branch_allowed(organization_id, branch_id));

create or replace function app.write_audit(
  p_action text,
  p_entity_type text,
  p_entity_id uuid,
  p_branch uuid default null,
  p_terminal uuid default null,
  p_profile uuid default null,
  p_device uuid default null,
  p_reason text default null,
  p_before jsonb default null,
  p_after jsonb default null
) returns void
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.current_profile_id();
  v_org uuid := app.current_organization_id();
begin
  if v_profile is null then
    raise exception 'UNAUTHENTICATED: auditoría staff requiere perfil activo'
      using errcode = 'P0001', hint = 'UNAUTHENTICATED';
  end if;

  if p_profile is not null and p_profile <> v_profile then
    raise exception 'FORBIDDEN: no se puede auditar como otro perfil'
      using errcode = 'P0001', hint = 'FORBIDDEN';
  end if;

  if p_branch is not null then
    perform app.assert_branch_allowed(v_org, p_branch);
  end if;

  if p_terminal is not null and not exists (
    select 1 from public.terminals t
    where t.id = p_terminal
      and t.organization_id = v_org
      and (p_branch is null or t.branch_id = p_branch)
  ) then
    perform app.conflict('TERMINAL_INVALID', 'Terminal de otra organización o sucursal');
  end if;

  if p_device is not null and not exists (
    select 1 from public.customer_devices d
    where d.id = p_device
      and d.organization_id = v_org
      and (p_branch is null or d.branch_id = p_branch)
  ) then
    perform app.conflict('DEVICE_INVALID', 'Dispositivo de otra organización o sucursal');
  end if;

  insert into public.audit_logs(
    organization_id, branch_id, terminal_id, profile_id, customer_device_id,
    action, entity_type, entity_id, reason, before_json, after_json, occurred_at
  ) values (
    v_org, p_branch, p_terminal, v_profile, p_device,
    p_action, p_entity_type, p_entity_id, p_reason, p_before, p_after, now()
  );
end;
$$;

create or replace function app.install_default_roles(p_organization uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $$
begin
  if not exists (
    select 1 from public.organizations o
    where o.id = p_organization
      and o.status = 'active'
      and o.deleted_at is null
  ) then
    perform app.conflict('ORG_INVALID', 'Organización inexistente o inactiva');
  end if;

  insert into public.permissions(code, description) values
    ('org.read', 'Ver datos básicos de la organización'),
    ('settings.read', 'Ver configuración, terminales y perfiles'),
    ('settings.manage', 'Administrar configuración, terminales y sucursales'),
    ('profiles.read', 'Ver perfiles de la organización'),
    ('profiles.manage', 'Crear y administrar perfiles y roles'),
    ('devices.manage', 'Emparejar y revocar tablets de clientes'),
    ('catalog.read', 'Ver catálogo y precios'),
    ('catalog.manage', 'Administrar catálogo y modificadores'),
    ('inventory.read', 'Ver existencias y movimientos'),
    ('inventory.manage', 'Ajustar inventario'),
    ('cash.read', 'Ver caja y movimientos'),
    ('cash.manage', 'Abrir, cerrar y ajustar caja'),
    ('tables.read', 'Ver mesas y sesiones'),
    ('tables.manage', 'Abrir y cerrar mesas y comandas'),
    ('sales.read', 'Ver ventas y pagos'),
    ('sales.create', 'Confirmar ventas y pagos'),
    ('production.read', 'Ver comandas de cocina y barra'),
    ('production.send', 'Enviar comandas a producción'),
    ('production.update', 'Actualizar estados de producción'),
    ('audit.read', 'Ver auditoría'),
    ('reports.read', 'Ver reportes'),
    ('sync.read', 'Ver operaciones y recibos de sincronización')
  on conflict (code) do nothing;

  insert into public.roles(organization_id, code, name, is_system) values
    (p_organization, 'org_admin', 'Administrador', true),
    (p_organization, 'manager', 'Gerente', true),
    (p_organization, 'cashier', 'Cajero', true),
    (p_organization, 'waiter', 'Mesonero', true),
    (p_organization, 'kitchen', 'Cocina', true),
    (p_organization, 'bar', 'Barra', true)
  on conflict (organization_id, code) do nothing;

  insert into public.role_permissions(role_id, permission_id, scope)
  select r.id, p.id, 'organization'
  from (values
    ('org_admin', 'org.read'), ('org_admin', 'settings.read'),
    ('org_admin', 'settings.manage'), ('org_admin', 'profiles.read'),
    ('org_admin', 'profiles.manage'), ('org_admin', 'devices.manage'),
    ('org_admin', 'catalog.read'), ('org_admin', 'catalog.manage'),
    ('org_admin', 'inventory.read'), ('org_admin', 'inventory.manage'),
    ('org_admin', 'cash.read'), ('org_admin', 'cash.manage'),
    ('org_admin', 'tables.read'), ('org_admin', 'tables.manage'),
    ('org_admin', 'sales.read'), ('org_admin', 'sales.create'),
    ('org_admin', 'production.read'), ('org_admin', 'production.send'),
    ('org_admin', 'production.update'), ('org_admin', 'audit.read'),
    ('org_admin', 'reports.read'), ('org_admin', 'sync.read'),
    ('manager', 'org.read'), ('manager', 'settings.read'),
    ('manager', 'settings.manage'), ('manager', 'profiles.read'),
    ('manager', 'devices.manage'), ('manager', 'catalog.read'),
    ('manager', 'catalog.manage'), ('manager', 'inventory.read'),
    ('manager', 'inventory.manage'), ('manager', 'cash.read'),
    ('manager', 'cash.manage'), ('manager', 'tables.read'),
    ('manager', 'tables.manage'), ('manager', 'sales.read'),
    ('manager', 'sales.create'), ('manager', 'production.read'),
    ('manager', 'production.send'), ('manager', 'production.update'),
    ('manager', 'audit.read'), ('manager', 'reports.read'),
    ('manager', 'sync.read'),
    ('cashier', 'org.read'), ('cashier', 'settings.read'),
    ('cashier', 'profiles.read'), ('cashier', 'catalog.read'),
    ('cashier', 'inventory.read'), ('cashier', 'cash.read'),
    ('cashier', 'cash.manage'), ('cashier', 'tables.read'),
    ('cashier', 'sales.read'), ('cashier', 'sales.create'),
    ('cashier', 'production.read'),
    ('waiter', 'org.read'), ('waiter', 'settings.read'),
    ('waiter', 'profiles.read'), ('waiter', 'catalog.read'),
    ('waiter', 'tables.read'), ('waiter', 'tables.manage'),
    ('waiter', 'sales.read'), ('waiter', 'sales.create'),
    ('waiter', 'production.read'), ('waiter', 'production.send'),
    ('kitchen', 'org.read'), ('kitchen', 'settings.read'),
    ('kitchen', 'profiles.read'), ('kitchen', 'catalog.read'),
    ('kitchen', 'tables.read'), ('kitchen', 'production.read'),
    ('kitchen', 'production.update'),
    ('bar', 'org.read'), ('bar', 'settings.read'),
    ('bar', 'profiles.read'), ('bar', 'catalog.read'),
    ('bar', 'tables.read'), ('bar', 'production.read'),
    ('bar', 'production.update')
  ) as v(role_code, permission_code)
  join public.roles r
    on r.organization_id = p_organization and r.code = v.role_code
  join public.permissions p on p.code = v.permission_code
  on conflict (role_id, permission_id) do nothing;
end;
$$;


-- ============================================================================
-- MIGRACION: 20261213090400_0011_privileges.sql
-- ============================================================================

-- 0011: lista blanca estricta de privilegios.
-- - 13 RPC de personal: solo authenticated.
-- - 7 RPC de tablet: solo anon.
-- - Helpers de app: ningún cliente, salvo los 5 que evalúan las políticas RLS.
-- - Tablas: authenticated solo SELECT; anon nada.
-- - Default privileges: nada nuevo para anon/authenticated salvo SELECT de
--   tablas para authenticated, que sigue sujeto a RLS.

revoke usage on schema app from anon;
grant usage on schema app to authenticated;

revoke all on all functions in schema app from anon;
revoke all on all functions in schema app from authenticated;
revoke all on all functions in schema app from public;

grant execute on function app.current_profile_id() to authenticated;
grant execute on function app.current_organization_id() to authenticated;
grant execute on function app.has_permission_in(uuid, text) to authenticated;
grant execute on function app.branch_allowed(uuid, uuid) to authenticated;
grant execute on function app.production_station_allows(text) to authenticated;

revoke all on all functions in schema public from anon;
revoke all on all functions in schema public from authenticated;
revoke all on all functions in schema public from public;

grant execute on function public.rpc_register_terminal(jsonb) to authenticated;
grant execute on function public.rpc_revoke_terminal(jsonb) to authenticated;
grant execute on function public.rpc_confirm_sale(jsonb) to authenticated;
grant execute on function public.rpc_adjust_inventory(jsonb) to authenticated;
grant execute on function public.rpc_open_cash_session(jsonb) to authenticated;
grant execute on function public.rpc_close_cash_session(jsonb) to authenticated;
grant execute on function public.rpc_open_dining_session(jsonb) to authenticated;
grant execute on function public.rpc_add_dining_item(jsonb) to authenticated;
grant execute on function public.rpc_send_production(jsonb) to authenticated;
grant execute on function public.rpc_update_production_status(jsonb) to authenticated;
grant execute on function public.rpc_create_pairing_code(jsonb) to authenticated;
grant execute on function public.rpc_revoke_customer_device(jsonb) to authenticated;
grant execute on function public.rpc_pull_catalog(jsonb) to authenticated;

grant execute on function public.rpc_renew_device_session(jsonb) to anon;
grant execute on function public.rpc_device_heartbeat(jsonb) to anon;
grant execute on function public.rpc_claim_pairing_code(jsonb) to anon;
grant execute on function public.rpc_device_menu(jsonb) to anon;
grant execute on function public.rpc_submit_customer_order(jsonb) to anon;
grant execute on function public.rpc_customer_order_status(jsonb) to anon;
grant execute on function public.rpc_cancel_customer_order(jsonb) to anon;

revoke all on all tables in schema public from anon;
revoke all on all tables in schema public from authenticated;
grant select on all tables in schema public to authenticated;

revoke all on all sequences in schema public from anon, authenticated;

-- En PostgreSQL 16, EXECUTE por defecto para PUBLIC en funciones es un
-- privilegio GLOBAL (pg_default_acl sin esquema). Revocar solo "in schema"
-- crea una entrada por esquema que no elimina el grant global; hay que revocar
-- también sin IN SCHEMA para que las funciones nuevas no nazcan ejecutables
-- por PUBLIC (y por tanto por anon/authenticated).
alter default privileges for role postgres
  revoke execute on functions from public;

alter default privileges for role postgres in schema public
  revoke execute on functions from anon, authenticated, public;
alter default privileges for role postgres in schema app
  revoke execute on functions from anon, authenticated, public;

alter default privileges for role postgres in schema public
  revoke all on tables from anon;
alter default privileges for role postgres in schema public
  revoke insert, update, delete, truncate on tables from authenticated;
alter default privileges for role postgres in schema public
  revoke all on sequences from anon, authenticated;

-- Nota operativa: los default privileges de supabase_admin no son alterables
-- por postgres. Todo objeto nuevo creado por esa ruta debe recibir revokes
-- explícitos; los que crea esta migración ya los reciben arriba.
