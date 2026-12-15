-- 0007: alcance global explícito por perfil (deny-by-default).
-- Un perfil solo alcanza las sucursales registradas en profile_branches.
-- all_branches=true es una excepción explícita y auditable; nunca se infiere
-- del nombre del rol ni de la ausencia de filas en profile_branches.

alter table public.profiles
  add column if not exists all_branches boolean not null default false;

comment on column public.profiles.all_branches is
  'Acceso explícito a todas las sucursales de la propia organización. No se deriva de roles en tiempo de ejecución.';

-- Backfill único para administradores de organización ya existentes.
-- Solo considera filas de profile_roles y roles de la misma organización que
-- el perfil; no toca perfiles con roles de otra organización.
update public.profiles p
   set all_branches = true
 where p.all_branches = false
   and exists (
     select 1
       from public.profile_roles pr
       join public.roles r on r.id = pr.role_id
      where pr.profile_id = p.id
        and pr.organization_id = p.organization_id
        and r.organization_id = p.organization_id
        and r.code = 'org_admin'
   );
