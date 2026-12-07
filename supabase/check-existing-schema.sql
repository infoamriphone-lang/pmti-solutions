-- Run in the Supabase SQL Editor. Reads schema metadata only.
with app_tables as (
  select unnest(array[
    'users', 'documents', 'document_versions', 'bookmarks',
    'lesson_progress', 'analytics_logs', 'boardview_hotspots'
  ]) as name
)
select jsonb_pretty(jsonb_build_object(
  'tables', coalesce((
    select jsonb_object_agg(t.name, jsonb_build_object(
      'exists', to_regclass(format('public.%I', t.name)) is not null,
      'columns', coalesce((
        select jsonb_agg(jsonb_build_object(
          'name', c.column_name, 'type', c.udt_name, 'nullable', c.is_nullable,
          'default', c.column_default
        ) order by c.ordinal_position)
        from information_schema.columns c
        where c.table_schema = 'public' and c.table_name = t.name
      ), '[]'::jsonb)
    ))
    from app_tables t
  ), '{}'::jsonb),
  'admin_allowlist_exists', to_regclass('pmti_private.admin_account') is not null,
  'repair_library_bucket_exists', exists (
    select 1 from storage.buckets where id = 'repair-library'
  ),
  'pmti_functions', coalesce((
    select jsonb_agg(p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' order by p.proname)
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and (
      p.proname like 'pmti%' or p.proname in ('is_pmti_admin', 'save_pmti_version', 'set_pmti_published')
    )
  ), '[]'::jsonb)
)) as pmti_schema_report;
