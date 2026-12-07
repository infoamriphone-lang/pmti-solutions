-- Run in a disposable Supabase SQL environment after applying the migration.
-- The fixture can run under the SQL editor owner. Nothing is committed.
begin;

insert into pmti_private.admin_account(email) values ('info.amriphone@gmail.com')
on conflict (singleton) do update set email = excluded.email;
insert into auth.users (id,email,created_at) values
 ('10000000-0000-4000-8000-000000000001','info.amriphone@gmail.com',now()),
 ('10000000-0000-4000-8000-000000000002','pmti-test-student@example.com',now()),
 ('10000000-0000-4000-8000-000000000003','pmti-test-other@example.com',now());
insert into auth.identities (provider_id,user_id,provider,identity_data) values
 ('fixture-admin','10000000-0000-4000-8000-000000000001','google',
 '{"sub":"fixture-admin","email":"info.amriphone@gmail.com","email_verified":true}');

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","amr":[{"method":"password"}]}',true);
do $$ begin
  if public.is_pmti_admin() then raise exception 'Password session escalated'; end if;
end $$;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","amr":[{"method":"oauth"}]}',true);
do $$
declare
  d uuid := '20000000-0000-4000-8000-000000000001';
  first_version uuid := '30000000-0000-4000-8000-000000000001';
  draft_version uuid := '30000000-0000-4000-8000-000000000002';
  payload jsonb := '{"title":"Charging test","kind":"guide","device_model":"iPhone 11",
    "category":"Charging","body_en":"Check the cable.","body_bn":"কেবল পরীক্ষা করুন।","change_notes":"Initial",
    "content":{"steps":[{"symptom_en":"No charge","symptom_bn":"চার্জ হয় না","cause_en":"Cable","cause_bn":"কেবল",
      "testing_en":"Inspect","testing_bn":"পরীক্ষা","solution_en":"Replace","solution_bn":"বদলান"}]}}';
begin
  if not public.is_pmti_admin() then raise exception 'Verified Google admin was denied'; end if;
  if to_regprocedure('public.pmti_set_student_approval(uuid,text)') is not null then
    perform public.pmti_set_student_approval('10000000-0000-4000-8000-000000000002','approved');
    perform public.pmti_set_student_approval('10000000-0000-4000-8000-000000000003','approved');
  end if;
  insert into storage.objects(bucket_id, name, metadata) values (
    'repair-library','20000000-0000-4000-8000-000000000002/30000000-0000-4000-8000-000000000003/asset',
    '{"mimetype":"application/pdf"}');
  perform public.save_pmti_version('20000000-0000-4000-8000-000000000002',
    '30000000-0000-4000-8000-000000000003', null, true,
    payload || '{"kind":"pdf","category":"Reference","body_bn":"পরীক্ষা","content":{}}');
  delete from storage.objects where name =
    '20000000-0000-4000-8000-000000000002/30000000-0000-4000-8000-000000000003/asset';
  if found then raise exception 'Can delete an asset used by a revision'; end if;
  perform public.save_pmti_version(d, first_version, null, true, payload);
  perform public.save_pmti_version(d, draft_version, first_version, false,
    payload || '{"title":"Unpublished edit"}');
  if (select doc->>'title' from public.pmti_library(p_document => d) doc) <> 'Unpublished edit'
    then raise exception 'Admin cannot see latest draft'; end if;
  begin
    perform public.save_pmti_version(d, gen_random_uuid(), first_version, false, payload);
    raise exception 'Stale revision accepted';
  exception when serialization_failure then null;
  end;
end $$;

select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","amr":[{"method":"oauth"}]}',true);
do $$
declare d uuid := '20000000-0000-4000-8000-000000000001';
begin
  if public.is_pmti_admin() then raise exception 'Student escalated'; end if;
  if not exists (select 1 from storage.objects where bucket_id = 'repair-library' and name =
    '20000000-0000-4000-8000-000000000002/30000000-0000-4000-8000-000000000003/asset') then
    raise exception 'Student cannot read an authorized attachment';
  end if;
  if (select doc->>'title' from public.pmti_library(p_query => 'কেবল', p_document => d) doc)
    is distinct from 'Charging test' then raise exception 'Published Bangla search failed'; end if;
  if exists (select 1 from public.document_versions where document_id = d and published_at is null)
    then raise exception 'Student can see a draft version'; end if;
  begin
    perform public.pmti_analytics();
    raise exception 'Student can read analytics';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into storage.objects(bucket_id,name) values ('repair-library',
      '20000000-0000-4000-8000-000000000001/30000000-0000-4000-8000-000000000002/asset');
    raise exception 'Student can upload';
  exception when insufficient_privilege then null;
  end;
  insert into public.bookmarks(document_id, page) values (d,0);
  insert into public.lesson_progress(document_id,status) values (d,'completed');
  insert into public.lesson_progress(user_id,document_id,status) values (auth.uid(),d,'opened')
    on conflict(user_id,document_id) do update set status = excluded.status;
  if (select status from public.lesson_progress where document_id = d) <> 'completed'
    then raise exception 'Progress went backwards'; end if;
  if (public.pmti_progress_summary()->'Charging'->>1)::int < 1
    then raise exception 'Category completion failed'; end if;
end $$;

select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000003","amr":[{"method":"password"}]}',true);
do $$ begin
  if exists (select 1 from public.bookmarks) or exists (select 1 from public.lesson_progress)
    then raise exception 'Cross-student data leak'; end if;
end $$;

select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","amr":[{"method":"oauth"}]}',true);
select public.set_pmti_published('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","amr":[{"method":"password"}]}',true);
do $$ begin
  if (select count(*) from public.document_versions where document_id = '20000000-0000-4000-8000-000000000001') <> 2
    then raise exception 'Published history failed'; end if;
end $$;

select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","amr":[{"method":"oauth"}]}',true);
select public.set_pmti_published('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000002',false);
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","amr":[{"method":"password"}]}',true);
do $$ begin
  if exists (select 1 from public.document_versions where document_id = '20000000-0000-4000-8000-000000000001')
    then raise exception 'Unpublished history is still visible'; end if;
end $$;
reset role;
insert into auth.identities (provider_id,user_id,provider,identity_data) values
 ('fixture-alternative','10000000-0000-4000-8000-000000000001','github',
 '{"sub":"fixture-alternative","email":"info.amriphone@gmail.com","email_verified":true}');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000001","amr":[{"method":"oauth"}]}',true);
do $$ begin
  if public.is_pmti_admin() then raise exception 'Secondary OAuth identity was granted admin access'; end if;
end $$;
rollback;
