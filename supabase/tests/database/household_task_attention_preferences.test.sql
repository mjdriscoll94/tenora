begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select extensions.plan(29);

select extensions.has_table(
  'public',
  'household_task_preferences',
  'Private household task preferences exist'
);
select extensions.is(
  (select relrowsecurity from pg_class where oid = 'public.household_task_preferences'::regclass),
  true,
  'Household task preferences use row-level security'
);
select extensions.ok(
  not has_table_privilege('anon', 'public.household_task_preferences', 'SELECT'),
  'Anonymous callers cannot read attention preferences'
);
select extensions.ok(
  has_table_privilege('authenticated', 'public.household_task_preferences', 'SELECT'),
  'Authenticated clients can request their RLS-scoped preferences'
);
select extensions.ok(
  has_column_privilege('authenticated', 'public.household_task_preferences', 'task_id', 'INSERT'),
  'Clients can identify the task when creating a preference'
);
select extensions.ok(
  not has_column_privilege('authenticated', 'public.household_task_preferences', 'user_id', 'INSERT'),
  'Clients cannot choose the preference owner'
);
select extensions.ok(
  has_column_privilege('authenticated', 'public.household_task_preferences', 'keep_in_front_until', 'UPDATE'),
  'Clients can update their attention expiry'
);
select extensions.ok(
  not has_column_privilege('authenticated', 'public.household_task_preferences', 'task_id', 'UPDATE'),
  'Clients cannot move a preference to another task'
);
select extensions.ok(
  has_table_privilege('authenticated', 'public.household_task_preferences', 'DELETE'),
  'Clients can clear their own preference'
);
select extensions.ok(
  has_function_privilege(
    'authenticated',
    'public.set_household_task_attention(uuid,uuid,timestamptz)',
    'EXECUTE'
  ),
  'Authenticated clients can call the private attention command'
);
select extensions.ok(
  not has_function_privilege(
    'anon',
    'public.set_household_task_attention(uuid,uuid,timestamptz)',
    'EXECUTE'
  ),
  'Anonymous callers cannot call the private attention command'
);

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('00000000-0000-0000-0000-000000000000', 'c1111111-1111-1111-1111-111111111111', 'authenticated', 'authenticated', 'preference-owner@example.com', '', '{}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2222222-2222-2222-2222-222222222222', 'authenticated', 'authenticated', 'preference-adult@example.com', '', '{}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c3333333-3333-3333-3333-333333333333', 'authenticated', 'authenticated', 'preference-outsider@example.com', '', '{}', '{}', now(), now());

select set_config('tenora_test.preference_owner_id', identity.user_id::text, true)
  from public.user_identities identity
 where identity.auth_user_id = 'c1111111-1111-1111-1111-111111111111';
select set_config('tenora_test.preference_adult_id', identity.user_id::text, true)
  from public.user_identities identity
 where identity.auth_user_id = 'c2222222-2222-2222-2222-222222222222';
select set_config('tenora_test.preference_outsider_id', identity.user_id::text, true)
  from public.user_identities identity
 where identity.auth_user_id = 'c3333333-3333-3333-3333-333333333333';

set local role authenticated;
set local request.jwt.claims = '{"sub":"c1111111-1111-1111-1111-111111111111","role":"authenticated","is_anonymous":false}';
select public.set_household_member_name('Preference Owner');
insert into public.households (name, created_by)
values ('Private Attention Household', current_setting('tenora_test.preference_owner_id')::uuid);
select set_config('tenora_test.preference_household_id', household.id::text, true)
  from public.households household where household.name = 'Private Attention Household';

reset role;
update public.account_profiles
   set display_name = 'Preference Adult'
 where user_id = current_setting('tenora_test.preference_adult_id')::uuid;
insert into public.household_memberships (
  household_id,
  user_id,
  role,
  status,
  invited_by
) values (
  current_setting('tenora_test.preference_household_id')::uuid,
  current_setting('tenora_test.preference_adult_id')::uuid,
  'adult',
  'active',
  current_setting('tenora_test.preference_owner_id')::uuid
);

set local role authenticated;
set local request.jwt.claims = '{"sub":"c2222222-2222-2222-2222-222222222222","role":"authenticated","is_anonymous":false}';
insert into public.household_tasks (household_id, title)
values (
  current_setting('tenora_test.preference_household_id')::uuid,
  'Private attention task'
);
select set_config('tenora_test.preference_task_id', task.id::text, true)
  from public.household_tasks task where task.title = 'Private attention task';

insert into public.household_task_preferences (
  task_id,
  household_id,
  keep_in_front_until
) values (
  current_setting('tenora_test.preference_task_id')::uuid,
  current_setting('tenora_test.preference_household_id')::uuid,
  '2026-10-31 05:00:00+00'
);

select extensions.is(
  (select count(*)::integer from public.household_task_preferences),
  1,
  'An active adult can create a private task preference'
);
select extensions.is(
  (select user_id from public.household_task_preferences limit 1),
  current_setting('tenora_test.preference_adult_id')::uuid,
  'The database derives the preference owner from authentication'
);
select extensions.ok(
  (select created_at = updated_at from public.household_task_preferences limit 1),
  'The database assigns initial preference timestamps'
);

select * from public.set_household_task_attention(
  current_setting('tenora_test.preference_task_id')::uuid,
  current_setting('tenora_test.preference_household_id')::uuid,
  '2026-11-01 05:00:00+00'
);

select extensions.is(
  (select count(*)::integer from public.household_task_preferences),
  1,
  'Upsert keeps one preference per adult and task'
);
select extensions.is(
  (select keep_in_front_until from public.household_task_preferences limit 1),
  '2026-11-01 05:00:00+00'::timestamptz,
  'Upsert advances the current adult preference'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"c1111111-1111-1111-1111-111111111111","role":"authenticated","is_anonymous":false}';
select extensions.is(
  (select count(*)::integer from public.household_task_preferences),
  0,
  'Another household adult cannot read the preference'
);
select extensions.is(
  (with changed as (
     update public.household_task_preferences
        set keep_in_front_until = '2027-01-01 00:00:00+00'
      where task_id = current_setting('tenora_test.preference_task_id')::uuid
      returning 1
   ) select count(*)::integer from changed),
  0,
  'Another household adult cannot update the preference'
);

insert into public.household_task_preferences (
  task_id,
  household_id,
  keep_in_front_until
) values (
  current_setting('tenora_test.preference_task_id')::uuid,
  current_setting('tenora_test.preference_household_id')::uuid,
  '2026-10-31 06:00:00+00'
);
select extensions.is(
  (select count(*)::integer from public.household_task_preferences),
  1,
  'Each adult can create an independent preference for the same task'
);
select extensions.is(
  (select user_id from public.household_task_preferences limit 1),
  current_setting('tenora_test.preference_owner_id')::uuid,
  'The owner sees only the owner preference'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"c3333333-3333-3333-3333-333333333333","role":"authenticated","is_anonymous":false}';
select extensions.is(
  (select count(*)::integer from public.household_task_preferences),
  0,
  'An unrelated adult cannot read task preferences'
);
select extensions.throws_ok(
  format(
    'insert into public.household_task_preferences (task_id, household_id, keep_in_front_until) values (%L::uuid, %L::uuid, now() + interval ''1 day'')',
    current_setting('tenora_test.preference_task_id'),
    current_setting('tenora_test.preference_household_id')
  ),
  '42501',
  'active household membership required',
  'An unrelated adult cannot create a preference in the household'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"c2222222-2222-2222-2222-222222222222","role":"authenticated","is_anonymous":false}';
select extensions.is(
  (select count(*)::integer from public.household_task_preferences),
  1,
  'The adult sees only the adult preference'
);
delete from public.household_task_preferences
 where task_id = current_setting('tenora_test.preference_task_id')::uuid;
select extensions.is(
  (select count(*)::integer from public.household_task_preferences),
  0,
  'An adult can clear only their own preference'
);

insert into public.household_task_preferences (
  task_id,
  household_id,
  keep_in_front_until
) values (
  current_setting('tenora_test.preference_task_id')::uuid,
  current_setting('tenora_test.preference_household_id')::uuid,
  '2026-11-01 05:00:00+00'
);
select extensions.ok(public.leave_household(), 'The adult can leave the household');
select extensions.is(
  (select count(*)::integer from public.household_task_preferences),
  0,
  'A former member immediately loses preference access'
);
select extensions.throws_ok(
  format(
    'insert into public.household_task_preferences (task_id, household_id, keep_in_front_until) values (%L::uuid, %L::uuid, now() + interval ''1 day'')',
    current_setting('tenora_test.preference_task_id'),
    current_setting('tenora_test.preference_household_id')
  ),
  '42501',
  'active household membership required',
  'A former member cannot create a new preference'
);

reset role;
select extensions.is(
  (select count(*)::integer from public.household_task_preferences),
  2,
  'Leaving retains both private rows for account recovery without exposing them'
);
select extensions.is(
  (select keep_in_front_until
     from public.household_task_preferences
    where user_id = current_setting('tenora_test.preference_adult_id')::uuid),
  '2026-11-01 05:00:00+00'::timestamptz,
  'Another adult could not overwrite the retained private preference'
);

select * from extensions.finish();
rollback;
