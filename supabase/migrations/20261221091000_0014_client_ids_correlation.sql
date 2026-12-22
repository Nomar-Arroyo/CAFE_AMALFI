-- 0014: IDs de cliente retrocompatibles para correlacionar Outbox ↔ recibo.
--
-- Las RPC de apertura de caja/mesa, alta de línea y envío a producción
-- generaban el UUID en el servidor. La Outbox local usa su propio UUID como
-- entity_id, por lo que el recibo no podía correlacionarse sin asumir IDs
-- distintos. Esta migración acepta opcionalmente el UUID del cliente:
-- - cash_session_id         -> rpc_open_cash_session / cash_sessions.id
-- - dining_session_id       -> rpc_open_dining_session / dining_sessions.id
-- - dining_session_item_id  -> rpc_add_dining_item / dining_session_items.id
-- - production_order_id     -> rpc_send_production / production_orders.id
--
-- Sin el campo de cliente se conserva el comportamiento previo: el servidor
-- genera el UUID. Un UUID de cliente ya existente se rechaza como conflicto
-- controlado; la idempotencia sigue resolviéndose antes por idempotency_key.
-- Los cuerpos se reemplazan en app.rpc_*_internal (misma firma y ACL).

create or replace function app.rpc_open_cash_session_internal(p_payload jsonb)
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
  v_client_session uuid := nullif(p_payload->>'cash_session_id', '')::uuid;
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
    if v_client_session is not null
       and exists (select 1 from public.cash_sessions cs
                    where cs.id = v_client_session) then
      perform app.conflict(
        'CASH_SESSION_ID_CONFLICT',
        'cash_session_id ya está registrado'
      );
    end if;
    v_session := coalesce(v_client_session, gen_random_uuid());

    insert into public.cash_sessions(
      id, organization_id, branch_id, cash_register_id, terminal_id, profile_id,
      opening_minor, status, idempotency_key
    ) values (
      v_session, v_org, v_branch, v_register, v_terminal, v_profile,
      coalesce(p_payload->'opening_minor', '{}'::jsonb), 'OPEN', v_key
    );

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

create or replace function app.rpc_open_dining_session_internal(p_payload jsonb)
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
  v_client_session uuid := nullif(p_payload->>'dining_session_id', '')::uuid;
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
    if v_client_session is not null
       and exists (select 1 from public.dining_sessions ds
                    where ds.id = v_client_session) then
      perform app.conflict(
        'DINING_SESSION_ID_CONFLICT',
        'dining_session_id ya está registrado'
      );
    end if;
    v_session := coalesce(v_client_session, gen_random_uuid());

    insert into public.dining_sessions(
      id, organization_id, branch_id, dining_table_id, terminal_id, profile_id,
      status, idempotency_key
    ) values (
      v_session, v_org, v_branch, v_table, v_terminal, v_profile, 'OPEN', v_key
    );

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

create or replace function app.rpc_add_dining_item_internal(p_payload jsonb)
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
  v_client_item uuid := nullif(p_payload->>'dining_session_item_id', '')::uuid;
  v_item uuid;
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
    if v_client_item is not null
       and exists (select 1 from public.dining_session_items i
                    where i.id = v_client_item) then
      perform app.conflict(
        'DINING_ITEM_ID_CONFLICT',
        'dining_session_item_id ya está registrado'
      );
    end if;
    v_item := coalesce(v_client_item, gen_random_uuid());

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

create or replace function app.rpc_send_production_internal(p_payload jsonb)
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
  v_client_order uuid := nullif(p_payload->>'production_order_id', '')::uuid;
  v_table uuid;
  v_branch uuid;
  v_order uuid;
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
    if v_client_order is not null
       and exists (select 1 from public.production_orders o
                    where o.id = v_client_order) then
      perform app.conflict(
        'PRODUCTION_ORDER_ID_CONFLICT',
        'production_order_id ya está registrado'
      );
    end if;
    v_order := coalesce(v_client_order, gen_random_uuid());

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
