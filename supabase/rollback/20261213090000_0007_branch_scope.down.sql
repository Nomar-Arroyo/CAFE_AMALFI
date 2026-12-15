-- Rollback 0007: elimina la columna profiles.all_branches.
-- ADVERTENCIA: pérdida de datos. El backfill de org_admin y cualquier ajuste
-- manual de acceso global se pierden; al reaplicar 0007 el backfill vuelve a
-- ejecutarse solo para org_admin.
-- Orden de reversión completo: 0009 -> 0008 -> 0010 -> 0007 -> 0011.

alter table public.profiles drop column if exists all_branches;
