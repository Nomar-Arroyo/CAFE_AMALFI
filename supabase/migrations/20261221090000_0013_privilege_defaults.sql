-- 0013: endurece los privilegios por defecto de tablas en public.
-- 0011 revocó INSERT/UPDATE/DELETE/TRUNCATE de authenticated, pero en
-- PostgreSQL 17 el ACL por defecto aún conservaba REFERENCES, TRIGGER y
-- MAINTAIN (rxtm). Esta migración reemplaza el ACL por defecto por solo SELECT
-- para authenticated; los objetos existentes no cambian y siguen cubiertos por
-- los REVOKE/GRANT explícitos de 0011.
alter default privileges for role postgres in schema public
  revoke all on tables from authenticated;
alter default privileges for role postgres in schema public
  grant select on tables to authenticated;
