-- Run in the SQL editor after the migration. Replace the address with yours.
insert into pmti_private.admin_account(email)
values (lower('replace-this@gmail.com'))
on conflict (singleton) do update set email = excluded.email;
