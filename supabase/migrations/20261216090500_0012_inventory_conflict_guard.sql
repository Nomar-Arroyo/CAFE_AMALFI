-- 0012: guarda anti-TOCTOU para rpc_adjust_inventory.
-- Reemplaza la puerta pública de adjust_inventory para serializar por
-- (organization_id, idempotency_key), revalidar recibo/operación existente
-- bajo lock, y registrar conflicto TERMINAL_INVALID sin sobrescribir una
-- operación creada concurrentemente. La lógica de negocio permanece en
-- app.rpc_adjust_inventory_internal (definida por 0003/0009).
create or replace function public.rpc_adjust_inventory(p_payload jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := app.current_organization_id();
  v_warehouse uuid := (p_payload->>'warehouse_id')::uuid;
  v_terminal uuid := nullif(p_payload->>'terminal_id', '')::uuid;
  v_key text := p_payload->>'idempotency_key';
  v_warehouse_branch uuid;
  v_terminal_branch uuid;
  v_terminal_status text;
  v_existing public.sync_operations%rowtype;
  v_existing_found boolean;
  v_branch uuid;
  v_receipt jsonb;
  v_operation uuid;
  v_message text := 'Terminal inexistente, de otra organización o revocado';
begin
  perform app.require_profile();
  perform app.assert_permission('inventory.manage');

  if v_warehouse is not null then
    select w.branch_id into v_warehouse_branch
      from public.warehouses w
     where w.id = v_warehouse and w.organization_id = v_org;
    if v_warehouse_branch is not null then
      perform app.assert_branch_allowed(v_org, v_warehouse_branch);
    end if;
  end if;

  if v_terminal is not null then
    select t.branch_id, t.status into v_terminal_branch, v_terminal_status
      from public.terminals t
     where t.id = v_terminal and t.organization_id = v_org;
    if v_terminal_branch is not null then
      perform app.assert_branch_allowed(v_org, v_terminal_branch);
      if v_warehouse_branch is not null
         and v_terminal_branch <> v_warehouse_branch then
        raise exception 'FORBIDDEN: terminal y almacén de sucursales distintas'
          using errcode = 'P0001', hint = 'FORBIDDEN';
      end if;
    end if;
  end if;

  loop
    select o.* into v_existing
      from public.sync_operations o
     where o.organization_id = v_org and o.idempotency_key = v_key
     for update;
    v_existing_found := found;
    if v_existing_found then
      v_branch := coalesce(v_existing.branch_id, app.operation_branch(
        v_org, v_existing.terminal_id, v_existing.operation_type,
        v_existing.entity_type, v_existing.entity_id, v_existing.payload
      ));
      if not app.receipt_branch_allowed(v_org, v_branch, app.current_profile_id()) then
        raise exception 'FORBIDDEN: operación fuera del alcance del perfil'
          using errcode = 'P0001', hint = 'FORBIDDEN';
      end if;
    end if;

    v_receipt := app.lookup_receipt(v_org, v_key);
    if v_receipt is not null then
      return v_receipt;
    end if;
    if v_existing_found then
      raise exception 'FORBIDDEN: operación sin recibo reutilizable'
        using errcode = 'P0001', hint = 'FORBIDDEN';
    end if;

    if v_terminal is null or
       (v_terminal_branch is not null and v_terminal_status = 'active') then
      return app.rpc_adjust_inventory_internal(p_payload);
    end if;
    if coalesce(v_key, '') = '' then
      perform app.conflict('TERMINAL_INVALID', v_message);
    end if;

    v_branch := app.operation_branch(v_org, null, 'adjust_inventory', null, null, p_payload);
    if v_branch is not null then
      perform app.assert_branch_allowed(v_org, v_branch);
    end if;
    -- DO NOTHING evita sobrescribir una clave creada entre la lectura y el INSERT.
    insert into public.sync_operations(
      organization_id, branch_id, terminal_id, operation_type, entity_type,
      entity_id, idempotency_key, schema_version, payload, status, conflict_code
    ) values (
      v_org, v_branch, null, 'adjust_inventory', 'operation', gen_random_uuid(),
      v_key, coalesce(p_payload->>'schema_version', 'unknown'),
      coalesce(p_payload, '{}'::jsonb), 'CONFLICT', 'TERMINAL_INVALID'
    ) on conflict (organization_id, idempotency_key) do nothing
    returning id into v_operation;
    if not found then
      continue;
    end if;

    insert into public.audit_logs(
      organization_id, branch_id, terminal_id, profile_id, action, entity_type,
      entity_id, reason, after_json, occurred_at
    ) values (
      v_org, v_branch, null, app.current_profile_id(), 'SYNC_OPERATION_CONFLICT',
      'adjust_inventory', v_operation, 'TERMINAL_INVALID',
      jsonb_build_object('code', 'TERMINAL_INVALID', 'message', v_message), now()
    );
    return jsonb_build_object(
      'accepted', false, 'code', 'TERMINAL_INVALID', 'message', v_message,
      'operation_id', v_operation, 'idempotency_key', v_key
    );
  end loop;
end;
$$;

revoke all on function public.rpc_adjust_inventory(jsonb) from public, anon;
grant execute on function public.rpc_adjust_inventory(jsonb) to authenticated;
