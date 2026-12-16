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
