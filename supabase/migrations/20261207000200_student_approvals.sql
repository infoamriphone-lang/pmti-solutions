-- Apply after 20261207000100_pmti.sql. Existing students begin pending.
begin;

create table if not exists public.user_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text,
  role text generated always as (
    case when lower(email) = 'info.amriphone@gmail.com' then 'admin' else 'student' end
  ) stored,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_at timestamptz not null default now(),
  check (role <> 'admin' or status = 'approved')
);

create index if not exists pmti_student_profiles_created_idx
  on public.user_profiles(created_at desc, id) where role = 'student';

-- A profile identifies the reserved account. Only its verified Google session is privileged.
insert into pmti_private.admin_account(email)
values ('info.amriphone@gmail.com')
on conflict (singleton) do update set email = excluded.email;

create or replace function public.is_pmti_admin()
returns boolean language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null
    and auth.jwt()->>'client_id' is null
    and coalesce(auth.jwt()->'amr', '[]'::jsonb) @> '[{"method":"oauth"}]'::jsonb
    and not exists (
      select 1 from auth.identities i
      where i.user_id = auth.uid() and i.provider not in ('email', 'google')
    )
    and exists (
      select 1 from auth.identities i
      join auth.users u on u.id = i.user_id
      where i.user_id = auth.uid()
        and i.provider = 'google'
        and lower(u.email) = 'info.amriphone@gmail.com'
        and lower(i.identity_data->>'email') = 'info.amriphone@gmail.com'
        and i.identity_data->>'email_verified' = 'true'
    )
$$;

create or replace function pmti_private.sync_user_profile(
  p_id uuid, p_email text, p_name text, p_created_at timestamptz
) returns void language sql set search_path = ''
as $$
  insert into public.user_profiles as profile (id, email, full_name, status, created_at)
  values (
    p_id, coalesce(p_email, ''), nullif(btrim(left(p_name, 200)), ''),
    case when lower(p_email) = 'info.amriphone@gmail.com' then 'approved' else 'pending' end,
    coalesce(p_created_at, now())
  )
  on conflict (id) do update set
    email = excluded.email,
    full_name = excluded.full_name,
    status = case
      when excluded.role = 'admin' then 'approved'
      when lower(profile.email) is distinct from lower(excluded.email) then 'pending'
      else profile.status
    end
  where profile.email is distinct from excluded.email
     or profile.full_name is distinct from excluded.full_name
$$;

revoke all on function pmti_private.sync_user_profile(uuid,text,text,timestamptz)
  from public, anon, authenticated;

create or replace function pmti_private.on_auth_user_profile()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  perform pmti_private.sync_user_profile(
    new.id, new.email,
    coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name'),
    new.created_at
  );
  return new;
end
$$;

revoke all on function pmti_private.on_auth_user_profile() from public, anon, authenticated;
drop trigger if exists pmti_sync_user_profile on auth.users;
create trigger pmti_sync_user_profile after insert or update of email, raw_user_meta_data
  on auth.users for each row execute function pmti_private.on_auth_user_profile();

do $$
begin
  perform pmti_private.sync_user_profile(
    u.id, u.email, coalesce(u.raw_user_meta_data->>'full_name', u.raw_user_meta_data->>'name'),
    u.created_at
  )
  from auth.users u;
end
$$;

alter table public.user_profiles enable row level security;
revoke all on public.user_profiles from public, anon, authenticated;
grant select on public.user_profiles to authenticated;

drop policy if exists pmti_read_own_or_manage_profiles on public.user_profiles;
create policy pmti_read_own_or_manage_profiles on public.user_profiles for select to authenticated
using (id = (select auth.uid()) or (role = 'student' and (select public.is_pmti_admin())));

create or replace function public.pmti_can_access_library()
returns boolean language sql stable security definer set search_path = ''
as $$
  select (select public.is_pmti_admin()) or exists (
    select 1 from public.user_profiles p
    where p.id = (select auth.uid()) and p.role = 'student' and p.status = 'approved'
  )
$$;

revoke all on function public.pmti_can_access_library() from public, anon, authenticated;
grant execute on function public.pmti_can_access_library() to anon, authenticated;

create or replace function public.pmti_my_profile()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  person auth.users%rowtype;
  profile public.user_profiles%rowtype;
begin
  select * into person from auth.users where id = auth.uid();
  if not found then
    raise exception 'Sign-in required' using errcode = '42501';
  end if;

  select * into profile from public.user_profiles where id = person.id;
  if not found then
    perform pmti_private.sync_user_profile(
      person.id, person.email,
      coalesce(person.raw_user_meta_data->>'full_name', person.raw_user_meta_data->>'name'),
      person.created_at
    );
    select * into strict profile from public.user_profiles where id = person.id;
  end if;

  return to_jsonb(profile) || jsonb_build_object('can_access', public.pmti_can_access_library());
end
$$;

create or replace function public.pmti_set_student_approval(p_id uuid, p_status text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  profile public.user_profiles%rowtype;
begin
  if not public.is_pmti_admin() then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  if p_status is null or p_status not in ('approved', 'rejected') then
    raise exception 'Choose approved or rejected' using errcode = '22023';
  end if;

  update public.user_profiles set status = p_status
    where id = p_id and role = 'student'
    returning * into profile;
  if not found then
    raise exception 'Student profile not found' using errcode = 'P0002';
  end if;

  return to_jsonb(profile);
end
$$;

revoke all on function public.pmti_my_profile(), public.pmti_set_student_approval(uuid,text)
  from public, anon, authenticated;
grant execute on function public.pmti_my_profile(), public.pmti_set_student_approval(uuid,text)
  to authenticated;

-- Require approval in addition to the existing publication, ownership and admin policies.
do $$
declare
  relation text;
begin
  foreach relation in array array[
    'documents', 'document_versions', 'boardview_hotspots',
    'bookmarks', 'lesson_progress', 'analytics_logs'
  ] loop
    execute format(
      'drop policy if exists pmti_require_approval on public.%I', relation
    );
    execute format(
      'create policy pmti_require_approval on public.%I as restrictive for all to public
       using ((select public.pmti_can_access_library()))
       with check ((select public.pmti_can_access_library()))', relation
    );
  end loop;
end
$$;

update storage.buckets set public = false where id = 'repair-library';

drop policy if exists pmti_require_approval_for_storage on storage.objects;
create policy pmti_require_approval_for_storage on storage.objects
as restrictive for all to public
using (bucket_id <> 'repair-library' or (select public.pmti_can_access_library()))
with check (bucket_id <> 'repair-library' or (select public.pmti_can_access_library()));

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime' and not puballtables)
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'user_profiles'
     ) then
    alter publication supabase_realtime add table public.user_profiles;
  end if;
end
$$;

notify pgrst, 'reload schema';
commit;
