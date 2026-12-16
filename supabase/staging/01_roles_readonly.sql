-- Roles y perfiles de SOLO LECTURA para staging.
-- Ejecutar como owner (postgres) sobre una base con 0001-0011 y seed/demo.sql.
-- No usar en producción: crea roles y perfiles de prueba.
-- Nota H1: los perfiles se crean con all_branches=false (default) y reciben
-- sus sucursales explícitas en profile_branches (paso 6).

-- 1) Roles personalizados por organización (Café Amalfi demo).
insert into public.roles(organization_id, code, name, is_system) values
  ('11111111-1111-4111-8111-111111111111', 'gerente_lectura', 'Gerente (solo lectura)', false),
  ('11111111-1111-4111-8111-111111111111', 'consulta_restringida', 'Consulta restringida', false)
on conflict (organization_id, code) do nothing;

-- 2) Gerente de solo lectura: únicamente permisos *.read aprobados.
insert into public.role_permissions(role_id, permission_id, scope)
select r.id, p.id, 'organization'
from (values
  ('gerente_lectura', 'org.read'),
  ('gerente_lectura', 'settings.read'),
  ('gerente_lectura', 'profiles.read'),
  ('gerente_lectura', 'catalog.read'),
  ('gerente_lectura', 'inventory.read'),
  ('gerente_lectura', 'cash.read'),
  ('gerente_lectura', 'tables.read'),
  ('gerente_lectura', 'sales.read'),
  ('gerente_lectura', 'production.read'),
  ('gerente_lectura', 'audit.read'),
  ('gerente_lectura', 'reports.read'),
  ('gerente_lectura', 'sync.read')
) as v(role_code, permission_code)
join public.roles r
  on r.organization_id = '11111111-1111-4111-8111-111111111111' and r.code = v.role_code
join public.permissions p on p.code = v.permission_code
on conflict do nothing;

-- 3) Usuario restringido: lectura mínima, sin caja ni inventario.
insert into public.role_permissions(role_id, permission_id, scope)
select r.id, p.id, 'organization'
from (values
  ('consulta_restringida', 'org.read'),
  ('consulta_restringida', 'catalog.read'),
  ('consulta_restringida', 'sales.read')
) as v(role_code, permission_code)
join public.roles r
  on r.organization_id = '11111111-1111-4111-8111-111111111111' and r.code = v.role_code
join public.permissions p on p.code = v.permission_code
on conflict do nothing;

-- 4) Perfiles ligados a usuarios Auth (UUID fijos de staging).
insert into public.profiles(id, organization_id, display_name) values
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc5', '11111111-1111-4111-8111-111111111111', 'Gerente Solo Lectura'),
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc6', '11111111-1111-4111-8111-111111111111', 'Usuario Restringido')
on conflict (id) do nothing;

-- 5) Asignación de roles.
insert into public.profile_roles(profile_id, role_id, organization_id)
select v.profile_id::uuid, r.id, '11111111-1111-4111-8111-111111111111'
from (values
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc5', 'gerente_lectura'),
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc6', 'consulta_restringida')
) as v(profile_id, role_code)
join public.roles r
  on r.organization_id = '11111111-1111-4111-8111-111111111111' and r.code = v.role_code
on conflict do nothing;

-- 6) Alcance de sucursales: gerente ve ambas; restringido solo Centro (A1).
insert into public.profile_branches(profile_id, branch_id, organization_id) values
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc5', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', '11111111-1111-4111-8111-111111111111'),
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc5', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2', '11111111-1111-4111-8111-111111111111'),
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc6', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', '11111111-1111-4111-8111-111111111111')
on conflict do nothing;
