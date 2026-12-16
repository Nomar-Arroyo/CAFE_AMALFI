-- Rollback 0010: revierte el endurecimiento de recibos, la sucursal efectiva en
-- sync_operations/sync_receipts y la unicidad de sale_number.
-- Restaura lookup_receipt (0005), record_receipt, finish_conflict (0003),
-- write_audit e install_default_roles (0002) y las políticas de lectura de
-- sincronización (0002).
-- Orden de reversión completo: 0009 -> 0008 -> 0010 -> 0007 -> 0011.

drop policy if exists sync_operations_select on public.sync_operations;
create policy sync_operations_select on public.sync_operations
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'sync.read'));

drop policy if exists sync_receipts_select on public.sync_receipts;
create policy sync_receipts_select on public.sync_receipts
  for select to authenticated
  using (organization_id = app.current_organization_id()
         and app.has_permission_in(organization_id, 'sync.read'));

drop index if exists public.uq_sales_org_sale_number;
drop index if exists public.idx_sync_operations_branch;
drop index if exists public.idx_sync_receipts_branch;
alter table public.sync_operations drop column if exists branch_id;
alter table public.sync_receipts drop column if exists branch_id;

drop function if exists app.receipt_branch_allowed(uuid, uuid, uuid);
drop function if exists app.operation_branch(uuid, uuid, text, text, uuid, jsonb);
drop function if exists app.lookup_receipt(uuid, text, uuid);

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
