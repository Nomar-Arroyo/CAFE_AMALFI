-- Rollback 0009: elimina los gateways de sucursal y devuelve los cuerpos
-- internos a public. También restaura resolve_device y rpc_claim_pairing_code
-- al comportamiento de 0004 (sin validación cruzada organización/sucursal).
-- Orden de reversión completo: 0009 -> 0008 -> 0010 -> 0007 -> 0011.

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

drop function if exists public.rpc_register_terminal(jsonb);
drop function if exists public.rpc_revoke_terminal(jsonb);
drop function if exists public.rpc_confirm_sale(jsonb);
drop function if exists public.rpc_adjust_inventory(jsonb);
drop function if exists public.rpc_open_cash_session(jsonb);
drop function if exists public.rpc_close_cash_session(jsonb);
drop function if exists public.rpc_open_dining_session(jsonb);
drop function if exists public.rpc_add_dining_item(jsonb);
drop function if exists public.rpc_send_production(jsonb);
drop function if exists public.rpc_update_production_status(jsonb);
drop function if exists public.rpc_create_pairing_code(jsonb);
drop function if exists public.rpc_revoke_customer_device(jsonb);

alter function app.rpc_register_terminal_internal(jsonb) rename to rpc_register_terminal;
alter function app.rpc_register_terminal(jsonb) set schema public;
alter function app.rpc_revoke_terminal_internal(jsonb) rename to rpc_revoke_terminal;
alter function app.rpc_revoke_terminal(jsonb) set schema public;
alter function app.rpc_confirm_sale_internal(jsonb) rename to rpc_confirm_sale;
alter function app.rpc_confirm_sale(jsonb) set schema public;
alter function app.rpc_adjust_inventory_internal(jsonb) rename to rpc_adjust_inventory;
alter function app.rpc_adjust_inventory(jsonb) set schema public;
alter function app.rpc_open_cash_session_internal(jsonb) rename to rpc_open_cash_session;
alter function app.rpc_open_cash_session(jsonb) set schema public;
alter function app.rpc_close_cash_session_internal(jsonb) rename to rpc_close_cash_session;
alter function app.rpc_close_cash_session(jsonb) set schema public;
alter function app.rpc_open_dining_session_internal(jsonb) rename to rpc_open_dining_session;
alter function app.rpc_open_dining_session(jsonb) set schema public;
alter function app.rpc_add_dining_item_internal(jsonb) rename to rpc_add_dining_item;
alter function app.rpc_add_dining_item(jsonb) set schema public;
alter function app.rpc_send_production_internal(jsonb) rename to rpc_send_production;
alter function app.rpc_send_production(jsonb) set schema public;
alter function app.rpc_update_production_status_internal(jsonb) rename to rpc_update_production_status;
alter function app.rpc_update_production_status(jsonb) set schema public;
alter function app.rpc_create_pairing_code_internal(jsonb) rename to rpc_create_pairing_code;
alter function app.rpc_create_pairing_code(jsonb) set schema public;
alter function app.rpc_revoke_customer_device_internal(jsonb) rename to rpc_revoke_customer_device;
alter function app.rpc_revoke_customer_device(jsonb) set schema public;
