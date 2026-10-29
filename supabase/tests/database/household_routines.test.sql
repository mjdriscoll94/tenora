begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select extensions.plan(26);

select extensions.has_table('public', 'household_routines', 'Household routines exist');
select extensions.has_table('public', 'household_routine_completions', 'Household routine completions exist');
select extensions.is(
  (select relrowsecurity from pg_class where oid = 'public.household_routines'::regclass),
  true,
  'Routines use row-level security'
);
select extensions.is(
  (select relrowsecurity from pg_class where oid = 'public.household_routine_completions'::regclass),
  true,
  'Routine completions use row-level security'
);
select extensions.ok(
  not has_table_privilege('anon', 'public.household_routines', 'SELECT'),
  'Anonymous callers cannot read routines'
);
select extensions.ok(
  not has_table_privilege('anon', 'public.household_routine_completions', 'SELECT'),
  'Anonymous callers cannot read completions'
);
select extensions.ok(
  not has_table_privilege('authenticated', 'public.household_routine_completions', 'UPDATE'),
  'Completions cannot be edited'
);
select extensions.ok(
  not has_column_privilege('authenticated', 'public.household_routine_completions', 'completed_by', 'INSERT'),
  'Clients cannot forge completion actors'
);
select extensions.ok(
  not has_column_privilege('authenticated', 'public.household_routines', 'created_by', 'INSERT'),
  'Clients cannot forge routine creators'
);

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('00000000-0000-0000-0000-000000000000', 'd1111111-1111-1111-1111-111111111111', 'authenticated', 'authenticated', 'routine-owner@example.com', '', '{}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'd2222222-2222-2222-2222-222222222222', 'authenticated', 'authenticated', 'routine-adult@example.com', '', '{}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'd3333333-3333-3333-3333-333333333333', 'authenticated', 'authenticated', 'routine-outsider@example.com', '', '{}', '{}', now(), now());

select set_config('tenora_test.routine_owner_id', user_id::text, true)
  from public.user_identities where auth_user_id = 'd1111111-1111-1111-1111-111111111111';
select set_config('tenora_test.routine_adult_id', user_id::text, true)
  from public.user_identities where auth_user_id = 'd2222222-2222-2222-2222-222222222222';

set local role authenticated;
set local request.jwt.claims = '{"sub":"d1111111-1111-1111-1111-111111111111","role":"authenticated","is_anonymous":false}';
select public.set_household_member_name('Routine Owner');
insert into public.households (name, created_by)
values ('Routine Test Household', current_setting('tenora_test.routine_owner_id')::uuid);
select set_config('tenora_test.routine_household_id', id::text, true)
  from public.households where name = 'Routine Test Household';
select set_config('tenora_test.routine_invite', invitation_token, true)
  from public.create_household_invitation('routine-adult@example.com', 'adult', 24);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"d2222222-2222-2222-2222-222222222222","role":"authenticated","is_anonymous":false}';
select * from public.accept_household_invitation(
  current_setting('tenora_test.routine_invite'), 'Routine Adult'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"d1111111-1111-1111-1111-111111111111","role":"authenticated","is_anonymous":false}';
insert into public.household_routines (
  household_id, title, notes, weekdays, assigned_to
) values (
  current_setting('tenora_test.routine_household_id')::uuid,
  '  Empty dishwasher  ',
  'After dinner',
  array[
    extract(dow from current_date)::integer + 1,
    extract(dow from current_date)::integer + 1
  ]::smallint[],
  current_setting('tenora_test.routine_owner_id')::uuid
);
select set_config('tenora_test.routine_id', id::text, true)
  from public.household_routines where title = 'Empty dishwasher';

select extensions.is(
  (select title from public.household_routines limit 1),
  'Empty dishwasher',
  'The database trims routine titles'
);
select extensions.is(
  (select cardinality(weekdays) from public.household_routines limit 1),
  1,
  'The database normalizes duplicate weekdays'
);
select extensions.is(
  (select created_by from public.household_routines limit 1),
  current_setting('tenora_test.routine_owner_id')::uuid,
  'The database records the authenticated creator'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"d2222222-2222-2222-2222-222222222222","role":"authenticated","is_anonymous":false}';
select extensions.is(
  (select count(*)::integer from public.household_routines),
  1,
  'Another active adult can read household routines'
);
insert into public.household_routine_completions (
  routine_id, household_id, occurrence_date
) values (
  current_setting('tenora_test.routine_id')::uuid,
  current_setting('tenora_test.routine_household_id')::uuid,
  current_date
);
select extensions.is(
  (select completed_by from public.household_routine_completions limit 1),
  current_setting('tenora_test.routine_adult_id')::uuid,
  'The database records the authenticated completer'
);
select extensions.is(
  (select count(*)::integer from public.household_routine_completions),
  1,
  'The completion is visible to an active member'
);
select extensions.throws_ok(
  format(
    'insert into public.household_routine_completions (routine_id, household_id, occurrence_date) values (%L::uuid, %L::uuid, current_date)',
    current_setting('tenora_test.routine_id'),
    current_setting('tenora_test.routine_household_id')
  ),
  '23505',
  null,
  'A routine can be completed only once per day'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"d3333333-3333-3333-3333-333333333333","role":"authenticated","is_anonymous":false}';
select extensions.is(
  (select count(*)::integer from public.household_routines),
  0,
  'An unrelated adult cannot read routines'
);
select extensions.is(
  (select count(*)::integer from public.household_routine_completions),
  0,
  'An unrelated adult cannot read completions'
);
select extensions.throws_ok(
  format(
    'insert into public.household_routine_completions (routine_id, household_id, occurrence_date) values (%L::uuid, %L::uuid, current_date + 7)',
    current_setting('tenora_test.routine_id'),
    current_setting('tenora_test.routine_household_id')
  ),
  '42501',
  'active household membership required',
  'An unrelated adult cannot complete a routine'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"d2222222-2222-2222-2222-222222222222","role":"authenticated","is_anonymous":false}';
select extensions.ok(public.leave_household(), 'The completing adult can leave');
select extensions.is(
  (select count(*)::integer from public.household_routines),
  0,
  'A former member immediately loses routine access'
);
select extensions.is(
  (select count(*)::integer from public.household_routine_completions),
  0,
  'A former member immediately loses completion access'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"d1111111-1111-1111-1111-111111111111","role":"authenticated","is_anonymous":false}';
update public.household_routines
   set status = 'paused'
 where id = current_setting('tenora_test.routine_id')::uuid;
select extensions.is(
  (select version from public.household_routines limit 1),
  2::bigint,
  'Pausing a routine advances its server version'
);
select extensions.is(
  (select count(*)::integer from public.household_routine_completions),
  1,
  'Completion history remains after its author leaves'
);
select extensions.throws_ok(
  format(
    'insert into public.household_routine_completions (routine_id, household_id, occurrence_date) values (%L::uuid, %L::uuid, current_date + 7)',
    current_setting('tenora_test.routine_id'),
    current_setting('tenora_test.routine_household_id')
  ),
  '23514',
  'active routine is not scheduled for that day',
  'Paused routines cannot be completed'
);
delete from public.household_routine_completions
 where routine_id = current_setting('tenora_test.routine_id')::uuid
   and occurrence_date = current_date;
select extensions.is(
  (select count(*)::integer from public.household_routine_completions),
  0,
  'An active member can reopen a dated completion'
);

select * from extensions.finish();
rollback;
