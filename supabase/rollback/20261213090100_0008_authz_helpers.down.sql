-- Rollback 0008: restaura los helpers de 0002 (sin validación de organización
-- activa ni all_branches) y elimina assert_branch_allowed.
-- Orden de reversión completo: 0009 -> 0008 -> 0010 -> 0007 -> 0011.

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

drop function if exists app.assert_branch_allowed(uuid, uuid);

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

comment on column public.role_permissions.scope is null;

alter function app.touch_updated_at() reset search_path;
alter function app.reject_mutation() reset search_path;
