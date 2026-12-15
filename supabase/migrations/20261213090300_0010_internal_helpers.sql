-- 0010: helpers internos endurecidos.
-- Solo se ejecutan desde RPC SECURITY DEFINER; 0011 retira EXECUTE a clientes.
-- Objetivo: que un payload no pueda inyectar organización, sucursal, terminal,
-- dispositivo ni perfil ajenos en recibos, auditoría o roles.

create or replace function app.lookup_receipt(p_organization uuid, p_key text)
returns jsonb
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
declare
  v_profile uuid := app.current_profile_id();
  v_result jsonb;
begin
  if p_key is null or p_key = '' then
    return null;
  end if;

  -- Un perfil staff solo puede consultar claves de su propia organización.
  -- El contexto de tablet (sin perfil) queda acotado por la organización que
  -- resolvió el token en el RPC llamador.
  if v_profile is not null
     and p_organization is distinct from app.current_organization_id() then
    return null;
  end if;

  with applied as (
    select o.id, o.operation_type, o.entity_id, o.idempotency_key,
           o.applied_at, r.remote_version
    from public.sync_receipts r
    join public.sync_operations o on o.id = r.sync_operation_id
    where r.organization_id = p_organization
      and r.idempotency_key = p_key
      and r.accepted
      and (
        r.terminal_id is null
        or exists (
          select 1 from public.terminals t
          where t.id = r.terminal_id
            and t.organization_id = p_organization
            and (v_profile is null or app.branch_allowed(p_organization, t.branch_id))
        )
      )
    limit 1
  ),
  conflicted as (
    select o.id, o.idempotency_key, o.conflict_code
    from public.sync_operations o
    where o.organization_id = p_organization
      and o.idempotency_key = p_key
      and o.status = 'CONFLICT'
      and (
        o.terminal_id is null
        or exists (
          select 1 from public.terminals t
          where t.id = o.terminal_id
            and t.organization_id = p_organization
            and (v_profile is null or app.branch_allowed(p_organization, t.branch_id))
        )
      )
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
  end
  into v_result;

  return v_result;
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
