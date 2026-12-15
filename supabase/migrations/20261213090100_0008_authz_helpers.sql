-- 0008: helpers de autorización endurecidos.
-- Reglas: perfil activo, organización activa, rol y asignación dentro de la
-- misma organización, sucursal existente y asignación explícita. Ante cualquier
-- duda se devuelve false (deny-by-default).

create or replace function app.current_profile_id() returns uuid
language sql stable security definer
set search_path = public, pg_temp
as $$
  select p.id
  from public.profiles p
  join public.organizations o on o.id = p.organization_id
  where p.id = auth.uid()
    and p.status = 'active'
    and p.deleted_at is null
    and o.status = 'active'
    and o.deleted_at is null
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
    from public.profiles p
    join public.organizations o on o.id = p.organization_id
    join public.profile_roles pr on pr.profile_id = p.id
    join public.roles r on r.id = pr.role_id
    join public.role_permissions rp on rp.role_id = r.id
    join public.permissions perm on perm.id = rp.permission_id
    where p.id = app.current_profile_id()
      and p.organization_id = p_organization
      and p.status = 'active'
      and p.deleted_at is null
      and o.status = 'active'
      and o.deleted_at is null
      and pr.organization_id = p_organization
      and r.organization_id = p_organization
      and perm.code = p_code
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
  select exists (
    select 1
    from public.profiles p
    join public.organizations o on o.id = p.organization_id
    join public.branches b
      on b.id = p_branch
     and b.organization_id = p_organization
     and b.deleted_at is null
    where p.id = app.current_profile_id()
      and p.organization_id = p_organization
      and p.status = 'active'
      and p.deleted_at is null
      and o.status = 'active'
      and o.deleted_at is null
      and (
        p.all_branches
        or exists (
          select 1
          from public.profile_branches pb
          where pb.profile_id = p.id
            and pb.organization_id = p_organization
            and pb.branch_id = p_branch
        )
      )
  )
  and app.has_permission_in(p_organization, 'org.read');
$$;

create or replace function app.assert_branch_allowed(p_organization uuid, p_branch uuid)
returns void
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
begin
  if not app.branch_allowed(p_organization, p_branch) then
    raise exception 'FORBIDDEN: sucursal fuera del alcance del perfil'
      using errcode = 'P0001', hint = 'FORBIDDEN';
  end if;
end;
$$;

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
    raise exception 'UNAUTHENTICATED: perfil activo y organización activa requeridos'
      using errcode = 'P0001', hint = 'UNAUTHENTICATED';
  end if;
  return v_profile;
end;
$$;

create or replace function app.conflict(p_code text, p_message text) returns void
language plpgsql
set search_path = public, pg_temp
as $$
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
    select 1
    from public.terminals t
    where t.id = p_terminal
      and t.organization_id = app.current_organization_id()
      and t.branch_id = p_branch
      and t.status = 'active'
  ) then
    perform app.conflict('TERMINAL_INVALID', 'Terminal inexistente, de otra sucursal o revocado');
  end if;

  perform app.assert_branch_allowed(app.current_organization_id(), p_branch);
end;
$$;

-- El campo scope se conserva como metadato histórico. La autorización efectiva
-- por sucursal no se deriva de él.
comment on column public.role_permissions.scope is
  'Metadato de alcance; la autorización por sucursal usa profiles.all_branches y profile_branches.';

-- Los triggers no necesitan resolución de nombres fuera de public/pg_temp.
alter function app.touch_updated_at() set search_path = public, pg_temp;
alter function app.reject_mutation() set search_path = public, pg_temp;
alter function app.sync_customer_order_status() set search_path = public, pg_temp;
