-- Use a disposable Supabase database with both PMTI migrations installed.
begin;

insert into auth.users(id,email,created_at,raw_user_meta_data) values
  ('10100000-0000-4000-8000-000000000001','info.amriphone@gmail.com',now(),'{}'),
  ('10100000-0000-4000-8000-000000000002','student-test@example.com',now(),
    '{"full_name":"Test Student","role":"admin","status":"approved"}'),
  ('10100000-0000-4000-8000-000000000003','other-student@example.com',now(),'{}');
insert into auth.identities(provider_id,user_id,provider,identity_data) values
  ('approval-test-admin','10100000-0000-4000-8000-000000000001','google',
    '{"sub":"approval-test-admin","email":"info.amriphone@gmail.com","email_verified":true}');

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10100000-0000-4000-8000-000000000001","amr":[{"method":"oauth"}]}',true);
do $$
begin
  if not public.pmti_can_access_library() or not public.is_pmti_admin() then
    raise exception 'Verified Google administrator was denied';
  end if;
  if (select count(*) from public.user_profiles
      where id in ('10100000-0000-4000-8000-000000000002','10100000-0000-4000-8000-000000000003')
        and role = 'student' and status = 'pending') <> 2 then
    raise exception 'New student defaults or administrator list visibility failed';
  end if;
  insert into storage.objects(bucket_id,name,metadata) values (
    'repair-library','20100000-0000-4000-8000-000000000001/30100000-0000-4000-8000-000000000001/asset',
    '{"mimetype":"image/png"}'
  );
  perform public.save_pmti_version(
    '20100000-0000-4000-8000-000000000001','30100000-0000-4000-8000-000000000001',null,true,
    '{"title":"approval-only-board","body_en":"English","body_bn":"বাংলা","change_notes":"Initial",
      "device_model":"Fixture","category":"Fixture","kind":"boardview",
      "hotspots":[{"x":0.4,"y":0.4,"label":"Test"}]}'
  );
end
$$;

select set_config('request.jwt.claims','{"sub":"10100000-0000-4000-8000-000000000002","amr":[{"method":"password"}]}',true);
do $$
declare
  profile jsonb := public.pmti_my_profile();
begin
  if profile->>'status' <> 'pending' or profile->>'role' <> 'student'
    or profile->>'full_name' <> 'Test Student' or (profile->>'can_access')::boolean then
    raise exception 'Student metadata overrode approval or profile initialization failed';
  end if;
  if (select count(*) from public.user_profiles) <> 1 then
    raise exception 'Student can read another profile';
  end if;
  if exists (select 1 from public.documents where id = '20100000-0000-4000-8000-000000000001')
    or exists (select 1 from public.document_versions where id = '30100000-0000-4000-8000-000000000001')
    or exists (select 1 from public.boardview_hotspots where document_id = '20100000-0000-4000-8000-000000000001')
    or exists (select 1 from public.pmti_library('approval-only-board'))
    or exists (select 1 from storage.objects where bucket_id = 'repair-library') then
    raise exception 'Pending student can access protected content';
  end if;
  begin
    update public.user_profiles set status = 'approved' where id = auth.uid();
    raise exception 'Student can change approval directly';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.pmti_set_student_approval(auth.uid(), 'approved');
    raise exception 'Student can change approval through the admin RPC';
  exception when insufficient_privilege then null;
  end;
end
$$;

select set_config('request.jwt.claims','{"sub":"10100000-0000-4000-8000-000000000001","amr":[{"method":"password"}]}',true);
do $$
begin
  if public.pmti_my_profile()->>'role' <> 'admin'
    or public.pmti_my_profile()->>'status' <> 'approved'
    or public.pmti_can_access_library() then
    raise exception 'Reserved account must use a verified Google administrator session';
  end if;
end
$$;

select set_config('request.jwt.claims','{"sub":"10100000-0000-4000-8000-000000000001","amr":[{"method":"oauth"}]}',true);
select public.pmti_set_student_approval('10100000-0000-4000-8000-000000000002','approved');

select set_config('request.jwt.claims','{"sub":"10100000-0000-4000-8000-000000000002","amr":[{"method":"password"}]}',true);
do $$
begin
  if not public.pmti_can_access_library()
    or not exists (select 1 from public.pmti_library('approval-only-board'))
    or not exists (select 1 from public.boardview_hotspots where document_id = '20100000-0000-4000-8000-000000000001')
    or not exists (select 1 from storage.objects where bucket_id = 'repair-library') then
    raise exception 'Approval did not unlock library, hotspots and storage';
  end if;
  insert into public.bookmarks(document_id) values ('20100000-0000-4000-8000-000000000001');
  insert into public.lesson_progress(document_id,status)
    values ('20100000-0000-4000-8000-000000000001','completed');
end
$$;

select set_config('request.jwt.claims','{"sub":"10100000-0000-4000-8000-000000000001","amr":[{"method":"oauth"}]}',true);
select public.pmti_set_student_approval('10100000-0000-4000-8000-000000000002','rejected');

select set_config('request.jwt.claims','{"sub":"10100000-0000-4000-8000-000000000002","amr":[{"method":"password"}]}',true);
do $$
begin
  if public.pmti_my_profile()->>'status' <> 'rejected' or public.pmti_can_access_library()
    or exists (select 1 from public.pmti_library('approval-only-board'))
    or exists (select 1 from public.pmti_saved())
    or exists (select 1 from public.lesson_progress)
    or exists (select 1 from storage.objects where bucket_id = 'repair-library') then
    raise exception 'Revocation did not block existing sessions from protected content';
  end if;
end
$$;

rollback;
