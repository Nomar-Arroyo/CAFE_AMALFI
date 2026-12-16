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
