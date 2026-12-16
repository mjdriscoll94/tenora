begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select extensions.plan(18);

select extensions.has_table('public', 'household_task_comments', 'Household task comments exist');
select extensions.is(
  (select relrowsecurity from pg_class where oid = 'public.household_task_comments'::regclass),
  true,
  'Comments use row-level security'
);
select extensions.ok(
  not has_table_privilege('anon', 'public.household_task_comments', 'SELECT'),
  'Anonymous callers cannot read comments'
);
select extensions.ok(
  not has_table_privilege('authenticated', 'public.household_task_comments', 'UPDATE'),
  'Comments cannot be edited'
);
select extensions.ok(
  not has_table_privilege('authenticated', 'public.household_task_comments', 'DELETE'),
  'Comments cannot be deleted'
);
select extensions.ok(
  not has_column_privilege('authenticated', 'public.household_task_comments', 'author_user_id', 'INSERT'),
  'Clients cannot forge comment authors'
);

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('00000000-0000-0000-0000-000000000000', 'c1111111-1111-1111-1111-111111111111', 'authenticated', 'authenticated', 'comment-owner@example.com', '', '{}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c2222222-2222-2222-2222-222222222222', 'authenticated', 'authenticated', 'comment-adult@example.com', '', '{}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'c3333333-3333-3333-3333-333333333333', 'authenticated', 'authenticated', 'comment-outsider@example.com', '', '{}', '{}', now(), now());

select set_config('tenora_test.comment_owner_id', user_id::text, true)
  from public.user_identities where auth_user_id = 'c1111111-1111-1111-1111-111111111111';
select set_config('tenora_test.comment_adult_id', user_id::text, true)
  from public.user_identities where auth_user_id = 'c2222222-2222-2222-2222-222222222222';

set local role authenticated;
set local request.jwt.claims = '{"sub":"c1111111-1111-1111-1111-111111111111","role":"authenticated","is_anonymous":false}';
select public.set_household_member_name('Comment Owner');
insert into public.households (name, created_by)
values ('Comment Test Household', current_setting('tenora_test.comment_owner_id')::uuid);
select set_config('tenora_test.comment_household_id', id::text, true)
  from public.households where name = 'Comment Test Household';
select set_config('tenora_test.comment_invite', invitation_token, true)
  from public.create_household_invitation('comment-adult@example.com', 'adult', 24);
insert into public.household_tasks (household_id, title)
values (current_setting('tenora_test.comment_household_id')::uuid, 'Shared comment task');
select set_config('tenora_test.comment_task_id', id::text, true)
  from public.household_tasks where title = 'Shared comment task';

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"c2222222-2222-2222-2222-222222222222","role":"authenticated","is_anonymous":false}';
select * from public.accept_household_invitation(
  current_setting('tenora_test.comment_invite'), 'Comment Adult'
);
insert into public.household_task_comments (task_id, household_id, body)
values (
  current_setting('tenora_test.comment_task_id')::uuid,
  current_setting('tenora_test.comment_household_id')::uuid,
  '  I will handle this.  '
);

select extensions.is(
  (select body from public.household_task_comments limit 1),
  'I will handle this.',
  'The database trims comment text'
);
select extensions.is(
  (select author_user_id from public.household_task_comments limit 1),
  current_setting('tenora_test.comment_adult_id')::uuid,
  'The database records the authenticated author'
);
select extensions.is(
  (select count(*)::integer from public.household_task_comments),
  1,
  'An active adult can read the household discussion'
);
select extensions.throws_ok(
  format(
    'insert into public.household_task_comments (task_id, household_id, body) values (%L::uuid, %L::uuid, %L)',
    current_setting('tenora_test.comment_task_id'),
    current_setting('tenora_test.comment_household_id'),
    '   '
  ),
  '23514',
  null,
  'Blank comments are rejected'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"c1111111-1111-1111-1111-111111111111","role":"authenticated","is_anonymous":false}';
select extensions.is(
  (select count(*)::integer from public.household_task_comments),
  1,
  'Another active household adult can read comments'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"c3333333-3333-3333-3333-333333333333","role":"authenticated","is_anonymous":false}';
select extensions.is(
  (select count(*)::integer from public.household_task_comments),
  0,
  'An unrelated adult cannot read comments'
);
select extensions.throws_ok(
  format(
    'insert into public.household_task_comments (task_id, household_id, body) values (%L::uuid, %L::uuid, %L)',
    current_setting('tenora_test.comment_task_id'),
    current_setting('tenora_test.comment_household_id'),
    'Unauthorized comment'
  ),
  '42501',
  'active household membership required',
  'An unrelated adult cannot add a comment'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"c2222222-2222-2222-2222-222222222222","role":"authenticated","is_anonymous":false}';
select extensions.ok(public.leave_household(), 'The commenting adult can leave');
select extensions.is(
  (select count(*)::integer from public.household_task_comments),
  0,
  'A former member immediately loses comment access'
);
select extensions.throws_ok(
  format(
    'insert into public.household_task_comments (task_id, household_id, body) values (%L::uuid, %L::uuid, %L)',
    current_setting('tenora_test.comment_task_id'),
    current_setting('tenora_test.comment_household_id'),
    'Former member comment'
  ),
  '42501',
  'active household membership required',
  'A former member cannot add comments'
);

reset role;
select extensions.is(
  (select count(*)::integer from public.household_task_comments),
  1,
  'Comments remain for the household after an author leaves'
);
select extensions.is(
  (select body from public.household_task_comments limit 1),
  'I will handle this.',
  'Rejected writes do not alter retained discussion'
);

select * from extensions.finish();
rollback;
