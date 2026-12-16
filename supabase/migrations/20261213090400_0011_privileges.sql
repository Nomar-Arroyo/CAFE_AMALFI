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
