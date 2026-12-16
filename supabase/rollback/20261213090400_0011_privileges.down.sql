-- Rollback 0011: restaura los grants previos a la lista blanca.
-- ADVERTENCIA: este estado reintroduce EXECUTE de authenticated sobre todos
-- los helpers de app y EXECUTE de anon/authenticated sobre RPC de personal.
-- Ejecutar al final (0009 -> 0008 -> 0010 -> 0007 -> 0011) y con autorización
-- expresa.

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

grant execute on function public.rpc_renew_device_session(jsonb) to anon, authenticated;
grant execute on function public.rpc_device_heartbeat(jsonb) to anon, authenticated;
grant execute on function public.rpc_claim_pairing_code(jsonb) to anon, authenticated;
grant execute on function public.rpc_device_menu(jsonb) to anon, authenticated;
grant execute on function public.rpc_submit_customer_order(jsonb) to anon, authenticated;
grant execute on function public.rpc_customer_order_status(jsonb) to anon, authenticated;
grant execute on function public.rpc_cancel_customer_order(jsonb) to anon, authenticated;

grant usage on schema app to authenticated;
revoke usage on schema app from anon;
grant execute on all functions in schema app to authenticated;
revoke execute on all functions in schema app from public;

revoke all on all tables in schema public from anon;
revoke all on all tables in schema public from authenticated;
grant select on all tables in schema public to authenticated;

alter default privileges for role postgres in schema public
  revoke insert, update, delete, truncate on tables from anon, authenticated;
alter default privileges for role postgres in schema public
  revoke execute on functions from public;
alter default privileges for role postgres in schema app
  revoke execute on functions from public;
-- Revierte la revocación GLOBAL de EXECUTE para funciones introducida en 0011
-- (sin IN SCHEMA). Debe ser el último paso para no reabrir funciones futuras.
alter default privileges for role postgres
  grant execute on functions to public;
