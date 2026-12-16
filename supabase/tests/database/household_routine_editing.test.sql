begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select extensions.plan(20);

select extensions.is(
  (select relrowsecurity from pg_class where oid = 'public.household_routines'::regclass),
  true,
  'Routine editing keeps row-level security enabled'
);
select extensions.ok(
  has_column_privilege('authenticated', 'public.household_routines', 'title', 'UPDATE'),
  'Authenticated clients may update routine titles'
);
select extensions.ok(
  has_column_privilege('authenticated', 'public.household_routines', 'notes', 'UPDATE'),
  'Authenticated clients may update routine notes'
);
select extensions.ok(
  has_column_privilege('authenticated', 'public.household_routines', 'weekdays', 'UPDATE'),
  'Authenticated clients may update routine schedules'
);
select extensions.ok(
  has_column_privilege('authenticated', 'public.household_routines', 'assigned_to', 'UPDATE'),
  'Authenticated clients may update routine assignees'
);
select extensions.ok(
  not has_column_privilege('authenticated', 'public.household_routines', 'household_id', 'UPDATE'),
  'Clients cannot move a routine to another household'
);
select extensions.ok(
  not has_column_privilege('authenticated', 'public.household_routines', 'created_by', 'UPDATE'),
  'Clients cannot change the routine creator'
);
select extensions.ok(
  not has_column_privilege('authenticated', 'public.household_routines', 'updated_by', 'UPDATE'),
  'Clients cannot forge the routine updater'
);
select extensions.ok(
  not has_column_privilege('authenticated', 'public.household_routines', 'version', 'UPDATE'),
  'Clients cannot forge the routine version'
);

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('00000000-0000-0000-0000-000000000000', 'e1111111-1111-1111-1111-111111111111', 'authenticated', 'authenticated', 'routine-edit-owner@example.com', '', '{}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'e2222222-2222-2222-2222-222222222222', 'authenticated', 'authenticated', 'routine-edit-adult@example.com', '', '{}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'e3333333-3333-3333-3333-333333333333', 'authenticated', 'authenticated', 'routine-edit-outsider@example.com', '', '{}', '{}', now(), now());

select set_config('tenora_test.routine_edit_owner_id', user_id::text, true)
  from public.user_identities where auth_user_id = 'e1111111-1111-1111-1111-111111111111';
select set_config('tenora_test.routine_edit_adult_id', user_id::text, true)
  from public.user_identities where auth_user_id = 'e2222222-2222-2222-2222-222222222222';
select set_config('tenora_test.routine_edit_outsider_id', user_id::text, true)
  from public.user_identities where auth_user_id = 'e3333333-3333-3333-3333-333333333333';
insert into public.account_profiles (user_id, display_name)
values (current_setting('tenora_test.routine_edit_owner_id')::uuid, 'Routine Edit Owner')
on conflict (user_id) do update set display_name = excluded.display_name;

set local role authenticated;
set local request.jwt.claims = '{"sub":"e1111111-1111-1111-1111-111111111111","role":"authenticated","is_anonymous":false}';
insert into public.households (name, created_by)
values ('Routine Edit Household', current_setting('tenora_test.routine_edit_owner_id')::uuid);
select set_config('tenora_test.routine_edit_household_id', id::text, true)
  from public.households where name = 'Routine Edit Household';
insert into public.household_routines (
  household_id, title, notes, weekdays, assigned_to
) values (
  current_setting('tenora_test.routine_edit_household_id')::uuid,
  'Original routine',
  '',
  array[1, 2]::smallint[],
  current_setting('tenora_test.routine_edit_owner_id')::uuid
);
select set_config('tenora_test.routine_edit_id', id::text, true)
  from public.household_routines where title = 'Original routine';

reset role;
insert into public.household_memberships (
  household_id, user_id, role, status, invited_by
) values (
  current_setting('tenora_test.routine_edit_household_id')::uuid,
  current_setting('tenora_test.routine_edit_adult_id')::uuid,
  'adult',
  'active',
  current_setting('tenora_test.routine_edit_owner_id')::uuid
);
set local role authenticated;
set local request.jwt.claims = '{"sub":"e2222222-2222-2222-2222-222222222222","role":"authenticated","is_anonymous":false}';
update public.household_routines
   set title = '  Edited routine  ',
       notes = 'Shared details',
       weekdays = array[3, 5, 3]::smallint[],
       assigned_to = current_setting('tenora_test.routine_edit_adult_id')::uuid
 where id = current_setting('tenora_test.routine_edit_id')::uuid;

select extensions.is(
  (select title from public.household_routines limit 1),
  'Edited routine',
  'An active adult can edit and the database trims the title'
);
select extensions.is(
  (select notes from public.household_routines limit 1),
  'Shared details',
  'An active adult can edit routine notes'
);
select extensions.is(
  (select weekdays from public.household_routines limit 1),
  array[3, 5]::smallint[],
  'The database normalizes an edited weekday schedule'
);
select extensions.is(
  (select assigned_to from public.household_routines limit 1),
  current_setting('tenora_test.routine_edit_adult_id')::uuid,
  'An active adult can assign the routine to an active member'
);
select extensions.is(
  (select updated_by from public.household_routines limit 1),
  current_setting('tenora_test.routine_edit_adult_id')::uuid,
  'The database records the authenticated editor'
);
select extensions.is(
  (select version from public.household_routines limit 1),
  2::bigint,
  'Editing advances the server version'
);
select extensions.throws_ok(
  format(
    'update public.household_routines set assigned_to = %L::uuid where id = %L::uuid',
    current_setting('tenora_test.routine_edit_outsider_id'),
    current_setting('tenora_test.routine_edit_id')
  ),
  '23514',
  'assignee must be an active household member',
  'An outsider cannot be assigned to a routine'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"e3333333-3333-3333-3333-333333333333","role":"authenticated","is_anonymous":false}';
select extensions.is(
  (select count(*)::integer from public.household_routines),
  0,
  'An outsider cannot read routines before attempting an edit'
);
update public.household_routines set title = 'Outsider edit';

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"e1111111-1111-1111-1111-111111111111","role":"authenticated","is_anonymous":false}';
select extensions.is(
  (select title from public.household_routines limit 1),
  'Edited routine',
  'RLS prevents an outsider edit'
);

reset role;
update public.household_memberships
   set status = 'left', ended_at = now()
 where household_id = current_setting('tenora_test.routine_edit_household_id')::uuid
   and user_id = current_setting('tenora_test.routine_edit_adult_id')::uuid;
set local role authenticated;
set local request.jwt.claims = '{"sub":"e2222222-2222-2222-2222-222222222222","role":"authenticated","is_anonymous":false}';
update public.household_routines set title = 'Former member edit';
select extensions.is(
  (select count(*)::integer from public.household_routines),
  0,
  'A former member immediately loses routine read access'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"e1111111-1111-1111-1111-111111111111","role":"authenticated","is_anonymous":false}';
select extensions.is(
  (select version from public.household_routines limit 1),
  2::bigint,
  'A former member cannot update the routine'
);

select * from extensions.finish();
rollback;
