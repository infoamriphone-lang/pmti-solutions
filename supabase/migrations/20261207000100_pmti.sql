begin;

create schema if not exists extensions;
create extension if not exists pg_trgm with schema extensions;
set local search_path = public, extensions;

create schema if not exists pmti_private;
revoke all on schema pmti_private from public, anon, authenticated;
create table pmti_private.admin_account (
  singleton boolean primary key default true check (singleton),
  email text not null check (email = lower(email) and email ~ '^[^ @]+@gmail[.]com$')
);

create or replace function public.is_pmti_admin()
returns boolean language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null
    and auth.jwt()->>'client_id' is null
    and coalesce(auth.jwt()->'amr', '[]'::jsonb) @> '[{"method":"oauth"}]'::jsonb
    and not exists (
      select 1 from auth.identities identity where identity.user_id = auth.uid()
        and identity.provider not in ('email', 'google')
    )
    and exists (
      select 1
      from auth.identities i
      join auth.users u on u.id = i.user_id
      join pmti_private.admin_account a on a.email = lower(u.email)
      where i.user_id = auth.uid() and i.provider = 'google'
        and lower(i.identity_data->>'email') = a.email
        and i.identity_data->>'email_verified' = 'true'
    )
$$;

create table public.users (
  id uuid primary key references auth.users(id) on delete cascade,
  joined_at timestamptz not null default now()
);
create function pmti_private.create_profile() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.users(id) values (new.id) on conflict do nothing;
  return new;
end
$$;
create trigger pmti_create_profile after insert on auth.users
for each row execute function pmti_private.create_profile();
insert into public.users(id, joined_at) select id, coalesce(created_at, now()) from auth.users
on conflict do nothing;

create table public.documents (
  id uuid primary key,
  current_version_id uuid,
  status text not null default 'draft' check (status in ('draft', 'published')),
  updated_at timestamptz not null default now()
);

create table public.document_versions (
  id uuid primary key,
  document_id uuid not null references public.documents(id) on delete cascade,
  revision integer not null check (revision >= 0),
  title text not null check (char_length(btrim(title)) between 1 and 200),
  kind text not null check (kind in ('pdf','jumper','boardview','guide')),
  device_model text not null check (char_length(device_model) between 1 and 120),
  category text not null check (char_length(category) between 1 and 120),
  ic_name text not null default '' check (char_length(ic_name) <= 120),
  keywords text not null default '' check (char_length(keywords) <= 2000),
  body_en text not null check (btrim(body_en) <> ''),
  body_bn text not null check (btrim(body_bn) <> ''),
  change_notes text not null check (btrim(change_notes) <> ''),
  file_path text,
  mime_type text,
  content jsonb not null default '{}' check (jsonb_typeof(content) = 'object'),
  created_at timestamptz not null default now(),
  published_at timestamptz,
  search_content text generated always as (lower(title || ' ' || body_en || ' ' || body_bn || ' ' ||
    keywords || ' ' || ic_name || ' ' || device_model || ' ' || category || ' ' || content::text)) stored,
  unique (document_id, revision),
  unique (document_id, id),
  unique (document_id, id, kind),
  check (file_path is null or file_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/asset$'),
  check ((
    (kind = 'guide' and file_path is null and mime_type is null
      and jsonb_typeof(content->'steps') = 'array' and jsonb_array_length(content->'steps') > 0)
    or (kind = 'pdf' and file_path is not null and mime_type = 'application/pdf')
    or (kind in ('jumper','boardview') and file_path is not null
      and mime_type in ('image/png','image/jpeg','image/svg+xml'))
  ) is true)
);
alter table public.documents add constraint documents_current_version_fk
foreign key (id, current_version_id) references public.document_versions(document_id, id);

create table public.boardview_hotspots (
  version_id uuid not null,
  document_id uuid not null,
  kind text not null default 'boardview' check (kind = 'boardview'),
  ordinal integer not null check (ordinal >= 0),
  x double precision not null check (x between 0 and 1),
  y double precision not null check (y between 0 and 1),
  label text not null check (btrim(label) <> ''),
  details text not null default '',
  diode text not null default '',
  net text not null default '',
  primary key (version_id, ordinal),
  foreign key (document_id, version_id, kind)
    references public.document_versions(document_id, id, kind) on delete cascade
);

create table public.bookmarks (
  user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
  document_id uuid not null references public.documents(id) on delete cascade,
  page integer not null default 0 check (page >= 0),
  removed boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key(user_id, document_id, page)
);
create table public.lesson_progress (
  user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
  document_id uuid not null references public.documents(id) on delete cascade,
  status text not null check (status in ('opened','read','completed')),
  updated_at timestamptz not null default now(),
  primary key(user_id, document_id)
);
create table public.analytics_logs (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
  event_type text not null check (event_type in ('view','search')),
  document_id uuid references public.documents(id) on delete cascade,
  search_term text check (char_length(search_term) between 2 and 120),
  created_at timestamptz not null default now(),
  check ((event_type = 'view' and document_id is not null and search_term is null)
      or (event_type = 'search' and document_id is null and search_term is not null))
);
create index analytics_logs_created on public.analytics_logs(created_at desc);
create index analytics_logs_doc on public.analytics_logs(document_id);
create index bookmarks_document on public.bookmarks(document_id);
create index progress_document on public.lesson_progress(document_id);
create index hotspots_document on public.boardview_hotspots(document_id, version_id);
create index document_versions_search on public.document_versions using gin(search_content gin_trgm_ops);
create index documents_status_updated on public.documents(status, updated_at desc);

create function pmti_private.progress_rank(value text) returns integer
language sql immutable set search_path = '' as $$
  select case value when 'opened' then 1 when 'read' then 2 when 'completed' then 3 else 0 end
$$;

create function pmti_private.touch_student_record() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.updated_at := clock_timestamp();
  if tg_op = 'UPDATE' and tg_table_name = 'lesson_progress' then
    if pmti_private.progress_rank(new.status) < pmti_private.progress_rank(old.status) then
      new.status := old.status;
    end if;
  end if;
  return new;
end
$$;
create trigger pmti_bookmark_touch before insert or update on public.bookmarks
  for each row execute function pmti_private.touch_student_record();
create trigger pmti_progress_touch before insert or update on public.lesson_progress
  for each row execute function pmti_private.touch_student_record();

alter table public.users enable row level security;
alter table public.documents enable row level security;
alter table public.document_versions enable row level security;
alter table public.boardview_hotspots enable row level security;
alter table public.bookmarks enable row level security;
alter table public.lesson_progress enable row level security;
alter table public.analytics_logs enable row level security;
revoke all on public.users, public.documents, public.document_versions, public.boardview_hotspots,
  public.bookmarks, public.lesson_progress, public.analytics_logs from public, anon, authenticated;
grant select on public.users, public.documents, public.document_versions,
  public.boardview_hotspots, public.bookmarks, public.lesson_progress to authenticated;
grant insert (user_id, document_id, page, removed), update (user_id, document_id, page, removed)
  on public.bookmarks to authenticated;
grant insert (user_id, document_id, status), update (user_id, document_id, status)
  on public.lesson_progress to authenticated;
grant insert (event_type, document_id, search_term) on public.analytics_logs to authenticated;

create policy profile_read on public.users for select to authenticated
using (id = (select auth.uid()) or (select public.is_pmti_admin()));
create policy document_read on public.documents for select to authenticated
using (status = 'published' or (select public.is_pmti_admin()));
create policy version_read on public.document_versions for select to authenticated
using ((select public.is_pmti_admin()) or (published_at is not null and exists (
  select 1 from public.documents d where d.id = document_id and d.status = 'published'
)));
create policy hotspot_read on public.boardview_hotspots for select to authenticated
using (exists (select 1 from public.document_versions v where v.id = version_id));
create policy bookmark_read on public.bookmarks for select to authenticated
using (user_id = (select auth.uid()));
create policy bookmark_write on public.bookmarks for insert to authenticated
with check (user_id = (select auth.uid()) and exists (
  select 1 from public.documents d where d.id = document_id and d.status = 'published'
));
create policy bookmark_update on public.bookmarks for update to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()) and (removed or exists (
  select 1 from public.documents d where d.id = document_id and d.status = 'published'
)));
create policy progress_read on public.lesson_progress for select to authenticated
using (user_id = (select auth.uid()));
create policy progress_write on public.lesson_progress for insert to authenticated
with check (user_id = (select auth.uid()) and exists (
  select 1 from public.documents d where d.id = document_id and d.status = 'published'
));
create policy progress_update on public.lesson_progress for update to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()) and exists (
  select 1 from public.documents d where d.id = document_id and d.status = 'published'
));
create policy analytics_write on public.analytics_logs for insert to authenticated
with check (user_id = (select auth.uid()) and not (select public.is_pmti_admin()) and
  (event_type = 'search' or exists (
    select 1 from public.documents d where d.id = document_id and d.status = 'published'
  )));

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('repair-library','repair-library',false,26214400,
        array['application/pdf','image/png','image/jpeg','image/svg+xml']);
create policy pmti_storage_read on storage.objects for select to authenticated
using (bucket_id = 'repair-library' and ((select public.is_pmti_admin()) or exists (
  select 1 from public.document_versions v where v.file_path = name and v.published_at is not null
)));
create policy pmti_storage_insert on storage.objects for insert to authenticated
with check (bucket_id = 'repair-library' and (select public.is_pmti_admin()) and
  name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/asset$');
create policy pmti_storage_remove_orphan on storage.objects for delete to authenticated
using (bucket_id = 'repair-library' and (select public.is_pmti_admin()) and not exists (
  select 1 from public.document_versions v where v.file_path = name
));
create index document_versions_asset on public.document_versions(file_path) where file_path is not null;

-- Saving and publishing use the same transaction. An edit must name the version
-- it was based on, so another admin session's save cannot silently be overwritten.
create function public.save_pmti_version(
  p_document uuid, p_version uuid, p_expected uuid, p_publish boolean, p_data jsonb
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  d public.documents%rowtype;
  prior public.document_versions%rowtype;
  v_reuse uuid := nullif(p_data->>'reuse_version','')::uuid;
  v_path text;
  v_mime text;
  v_revision integer;
  v_head uuid;
begin
  if not public.is_pmti_admin() then raise exception 'Administrator required' using errcode = '42501'; end if;
  if p_expected is null then
    insert into public.documents(id) values (p_document) on conflict do nothing;
  end if;
  select * into strict d from public.documents where id = p_document for update;
  if exists (select 1 from public.document_versions where id = p_version and document_id = p_document) then
    return p_version;
  end if;
  select id into v_head from public.document_versions where document_id = p_document
    order by revision desc limit 1;
  if v_head is distinct from p_expected then
    raise exception 'This lesson changed in another session. Reload before saving.' using errcode = '40001';
  end if;
  if v_reuse is not null then
    select * into strict prior from public.document_versions where id = v_reuse and document_id = p_document;
    if prior.kind <> p_data->>'kind' then raise exception 'Attachment type changed'; end if;
    v_path := prior.file_path;
    v_mime := prior.mime_type;
  elsif p_data->>'kind' <> 'guide' then
    v_path := p_document::text || '/' || p_version::text || '/asset';
    select metadata->>'mimetype' into v_mime from storage.objects
      where bucket_id = 'repair-library' and name = v_path for share;
    if not found then raise exception 'Upload the attachment before saving'; end if;
  end if;

  if p_data->>'kind' = 'guide' and exists (
    select 1 from jsonb_array_elements(p_data->'content'->'steps') as step
    cross join unnest(array['symptom','cause','testing','solution']) as field
    where nullif(btrim(step->>(field || '_en')),'') is null
       or nullif(btrim(step->>(field || '_bn')),'') is null
  ) then raise exception 'Every diagnosis step requires both languages'; end if;

  select coalesce(max(revision) + 1, 0) into v_revision
    from public.document_versions where document_id = p_document;
  insert into public.document_versions(id, document_id, revision, title, kind, device_model,
    category, ic_name, keywords, body_en, body_bn, change_notes, file_path, mime_type, content, published_at)
  values (p_version, p_document, v_revision, p_data->>'title', p_data->>'kind', p_data->>'device_model',
    p_data->>'category', coalesce(p_data->>'ic_name',''), coalesce(p_data->>'keywords',''),
    p_data->>'body_en', p_data->>'body_bn', p_data->>'change_notes', v_path, v_mime,
    coalesce(p_data->'content','{}'::jsonb), case when p_publish then now() end);

  if p_data->>'kind' = 'boardview' then
    insert into public.boardview_hotspots(version_id, document_id, ordinal, x, y, label, details, diode, net)
    select p_version, p_document, (n-1)::integer, (h->>'x')::double precision, (h->>'y')::double precision,
      h->>'label', coalesce(h->>'details',''), coalesce(h->>'diode',''), coalesce(h->>'net','')
    from jsonb_array_elements(coalesce(p_data->'hotspots','[]'::jsonb)) with ordinality as points(h,n);
  end if;
  if p_publish then
    update public.documents set current_version_id = p_version, status = 'published', updated_at = now()
      where id = p_document;
  end if;
  return p_version;
end
$$;

create function public.set_pmti_published(p_document uuid, p_expected uuid, p_publish boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare v_head uuid;
begin
  if not public.is_pmti_admin() then raise exception 'Administrator required' using errcode = '42501'; end if;
  perform 1 from public.documents where id = p_document for update;
  select id into v_head from public.document_versions where document_id = p_document order by revision desc limit 1;
  if v_head is distinct from p_expected or v_head is null then
    raise exception 'This lesson changed. Reload before publishing.' using errcode = '40001';
  end if;
  update public.documents set status = case when p_publish then 'published' else 'draft' end,
    current_version_id = case when p_publish then p_expected else null end, updated_at = now()
  where id = p_document;
  if p_publish then
    update public.document_versions set published_at = coalesce(published_at,now()) where id = p_expected;
  end if;
end
$$;

create function public.pmti_library(p_query text default '', p_device text default '',
  p_category text default '', p_ic text default '', p_offset integer default 0, p_limit integer default 60,
  p_document uuid default null)
returns setof jsonb language sql stable security invoker set search_path = '' as $$
  select (to_jsonb(v) - 'search_content') || jsonb_build_object('status',
    case when d.current_version_id = v.id then 'published' else 'draft' end,
    'has_live_version', d.status = 'published')
  from public.documents d
  join public.document_versions v on v.id =
    case when (select public.is_pmti_admin()) then (
      select version.id from public.document_versions version where version.document_id = d.id
      order by version.revision desc limit 1
    ) else d.current_version_id end
  where (p_document is null or d.id = p_document)
    and (p_device = '' or strpos(lower(v.device_model), lower(p_device)) > 0)
    and (p_category = '' or strpos(lower(v.category), lower(p_category)) > 0)
    and (p_ic = '' or strpos(lower(v.ic_name), lower(p_ic)) > 0)
    and v.search_content like '%' || replace(replace(replace(
      (regexp_split_to_array(lower(btrim(left(p_query,120))), '[[:space:]]+'))[1],
      chr(92), chr(92) || chr(92)), '%', chr(92) || '%'), '_', chr(92) || '_') || '%'
    and not exists (
      select 1 from regexp_split_to_table(lower(btrim(left(p_query,120))), '[[:space:]]+') as term
      where strpos(v.search_content,term) = 0
    )
  order by greatest(d.updated_at, v.created_at) desc, d.id
  offset greatest(p_offset,0) limit least(greatest(p_limit,1),200)
$$;

create function public.pmti_saved() returns setof jsonb
language sql stable security invoker set search_path = '' as $$
  select to_jsonb(b) || jsonb_build_object('title', v.title)
  from public.bookmarks b
  left join public.documents d on d.id = b.document_id
  left join public.document_versions v on v.id = d.current_version_id
  where b.user_id = (select auth.uid())
  order by b.document_id, b.page
$$;

create function public.pmti_progress_summary() returns jsonb
language sql stable security invoker set search_path = '' as $$
  select coalesce(jsonb_object_agg(category, jsonb_build_array(total, completed)), '{}'::jsonb)
  from (
    select v.category, count(*) as total,
      count(*) filter (where p.status = 'completed') as completed
    from public.documents d join public.document_versions v on v.id = d.current_version_id
    left join public.lesson_progress p on p.document_id = d.id and p.user_id = (select auth.uid())
    where d.status = 'published' group by v.category
  ) stats
$$;

create function public.pmti_analytics() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if not public.is_pmti_admin() then raise exception 'Administrator required' using errcode = '42501'; end if;
  select jsonb_build_object(
    'students',(select count(*) from public.users u where not exists (
      select 1 from auth.identities i join pmti_private.admin_account a
        on lower(i.identity_data->>'email') = a.email where i.user_id = u.id and i.provider = 'google'
    )),
    'active',(select count(distinct user_id) from public.analytics_logs where created_at >= now() - interval '30 days'),
    'views',(select coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) from (
      select v.title as label, count(*) as total from public.analytics_logs l
      join public.documents d on d.id = l.document_id
      join public.document_versions v on v.id = d.current_version_id
      where l.event_type = 'view' and l.created_at >= now() - interval '30 days'
      group by d.id, v.title order by total desc, label limit 10
    ) r),
    'searches',(select coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) from (
      select lower(search_term) as label, count(*) as total from public.analytics_logs
      where event_type = 'search' and created_at >= now() - interval '30 days'
      group by lower(search_term) order by total desc, label limit 10
    ) r),
    'completion',(select case when count(*) = 0 then 0
      else round(100.0 * count(*) filter (where p.status = 'completed') / count(*), 1) end
      from public.lesson_progress p join public.documents d on d.id = p.document_id where d.status = 'published')
  ) into result;
  return result;
end
$$;

revoke execute on function public.is_pmti_admin(), public.save_pmti_version(uuid,uuid,uuid,boolean,jsonb),
  public.set_pmti_published(uuid,uuid,boolean), public.pmti_library(text,text,text,text,integer,integer,uuid),
  public.pmti_analytics(), public.pmti_progress_summary(), public.pmti_saved() from public, anon;
grant execute on function public.is_pmti_admin(), public.save_pmti_version(uuid,uuid,uuid,boolean,jsonb),
  public.set_pmti_published(uuid,uuid,boolean), public.pmti_library(text,text,text,text,integer,integer,uuid),
  public.pmti_analytics(), public.pmti_progress_summary(), public.pmti_saved() to authenticated;

-- Configure the Google administrator for this deployment.
insert into pmti_private.admin_account(email)
values ('info.amriphone@gmail.com')
on conflict (singleton) do update set email = excluded.email;
commit;
