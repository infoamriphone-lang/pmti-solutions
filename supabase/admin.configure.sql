-- Run this on an existing PMTI deployment to set its administrator.
insert into pmti_private.admin_account(email)
values ('info.amriphone@gmail.com')
on conflict (singleton) do update set email = excluded.email;
