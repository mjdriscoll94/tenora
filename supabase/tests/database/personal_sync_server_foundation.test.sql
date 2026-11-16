begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select extensions.plan(45);

select extensions.has_table(
  'public',
  'personal_sync_records',
  'Private personal sync records exist'
);
select extensions.has_table(
  'public',
  'personal_sync_changes',
  'The personal sync cursor log exists'
);
select extensions.has_table(
  'public',
  'personal_sync_mutation_receipts',
  'Durable personal mutation receipts exist'
);

select extensions.is(
  (select relrowsecurity from pg_class where oid = 'public.personal_sync_records'::regclass),
  true,
  'Personal records use row-level security'
);
select extensions.is(
  (select relrowsecurity from pg_class where oid = 'public.personal_sync_changes'::regclass),
  true,
  'Personal changes use row-level security'
);
select extensions.is(
  (select relrowsecurity from pg_class where oid = 'public.personal_sync_mutation_receipts'::regclass),
  true,
  'Mutation receipts use row-level security'
);

select extensions.ok(
  not has_table_privilege('authenticated', 'public.personal_sync_records', 'SELECT'),
  'Authenticated clients cannot read the raw personal records table'
);
select extensions.ok(
  not has_table_privilege('authenticated', 'public.personal_sync_changes', 'SELECT'),
  'Authenticated clients cannot read the raw change table'
);
select extensions.ok(
  not has_table_privilege('authenticated', 'public.personal_sync_mutation_receipts', 'SELECT'),
  'Authenticated clients cannot read raw idempotency receipts'
);
select extensions.ok(
  not has_table_privilege('authenticated', 'public.personal_sync_records', 'INSERT'),
  'Authenticated clients cannot choose a personal record owner directly'
);

select extensions.ok(
  has_function_privilege(
    'authenticated',
    'public.apply_personal_sync_batch(uuid,uuid,integer,jsonb)',
    'EXECUTE'
  ),
  'Authenticated clients can apply a bounded personal sync batch'
);
select extensions.ok(
  has_function_privilege(
    'authenticated',
    'public.personal_sync_inventory()',
    'EXECUTE'
  ),
  'Authenticated clients can request a content-free inventory'
);
select extensions.ok(
  has_function_privilege(
    'authenticated',
    'public.read_personal_sync_changes(bigint,integer)',
    'EXECUTE'
  ),
  'Authenticated clients can read their cursor-scoped changes'
);
select extensions.ok(
  not has_function_privilege(
    'anon',
    'public.apply_personal_sync_batch(uuid,uuid,integer,jsonb)',
    'EXECUTE'
  ),
  'Anonymous callers cannot apply a personal sync batch'
);
select extensions.ok(
  not has_function_privilege('anon', 'public.personal_sync_inventory()', 'EXECUTE'),
  'Anonymous callers cannot inventory personal data'
);
select extensions.ok(
  not has_function_privilege(
    'anon',
    'public.read_personal_sync_changes(bigint,integer)',
    'EXECUTE'
  ),
  'Anonymous callers cannot download personal changes'
);

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('00000000-0000-0000-0000-000000000000', 'd1111111-1111-4111-8111-111111111111', 'authenticated', 'authenticated', 'personal-sync-a@example.com', '', '{}', '{}', now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'd2222222-2222-4222-8222-222222222222', 'authenticated', 'authenticated', 'personal-sync-b@example.com', '', '{}', '{}', now(), now());

select set_config('tenora_test.personal_sync_user_a', identity.user_id::text, true)
  from public.user_identities identity
 where identity.auth_user_id = 'd1111111-1111-4111-8111-111111111111';
select set_config('tenora_test.personal_sync_user_b', identity.user_id::text, true)
  from public.user_identities identity
 where identity.auth_user_id = 'd2222222-2222-4222-8222-222222222222';

set local role authenticated;
set local request.jwt.claims = '{"sub":"d1111111-1111-4111-8111-111111111111","role":"authenticated","is_anonymous":false}';

select extensions.is(
  (public.personal_sync_inventory()->>'recordCount')::bigint,
  0::bigint,
  'A new account has an empty server inventory'
);
select extensions.is(
  char_length(public.personal_sync_inventory()->>'fingerprint'),
  64,
  'Even an empty inventory has a deterministic SHA-256 fingerprint'
);

select set_config(
  'tenora_test.personal_sync_first_result',
  public.apply_personal_sync_batch(
    'a1111111-1111-4111-8111-111111111111',
    'b1111111-1111-4111-8111-111111111111',
    1,
    jsonb_build_array(jsonb_build_object(
      'clientMutationID', 'c1111111-1111-4111-8111-111111111111',
      'entity', 'task',
      'recordID', 'shared-record-id',
      'operation', 'upsert',
      'baseServerVersion', null,
      'payload', jsonb_build_object(
        'title', 'Secret title that inventory must never expose',
        'notes', 'Private notes'
      )
    ))
  )::text,
  true
);

select extensions.is(
  current_setting('tenora_test.personal_sync_first_result')::jsonb
    #>> '{acknowledgements,0,status}',
  'applied',
  'A valid first mutation is applied'
);
select extensions.is(
  (
    current_setting('tenora_test.personal_sync_first_result')::jsonb
      #>> '{acknowledgements,0,serverVersion}'
  )::bigint,
  1::bigint,
  'A new personal record starts at server version one'
);
select extensions.is(
  (public.personal_sync_inventory()->>'recordCount')::bigint,
  1::bigint,
  'The inventory counts the new record'
);
select extensions.ok(
  position(
    'Secret title that inventory must never expose'
    in public.personal_sync_inventory()::text
  ) = 0,
  'The reconciliation inventory contains no personal content'
);
select extensions.is(
  jsonb_array_length(public.read_personal_sync_changes(0, 200)->'changes'),
  1,
  'The first cursor read returns one change'
);
select extensions.is(
  public.read_personal_sync_changes(0, 200)
    #>> '{changes,0,payload,title}',
  'Secret title that inventory must never expose',
  'The authenticated owner can download the record payload'
);

reset role;
select extensions.is(
  (
    select record.owner_user_id
      from public.personal_sync_records record
     where record.record_id = 'shared-record-id'
  ),
  current_setting('tenora_test.personal_sync_user_a')::uuid,
  'The database derives ownership from the authenticated account'
);
select extensions.is(
  (select count(*)::integer from public.personal_sync_mutation_receipts),
  1,
  'A successful mutation receives one durable receipt'
);

set local role authenticated;
set local request.jwt.claims = '{"sub":"d1111111-1111-4111-8111-111111111111","role":"authenticated","is_anonymous":false}';

select extensions.is(
  public.apply_personal_sync_batch(
    'a2222222-2222-4222-8222-222222222222',
    'b1111111-1111-4111-8111-111111111111',
    1,
    jsonb_build_array(jsonb_build_object(
      'clientMutationID', 'c1111111-1111-4111-8111-111111111111',
      'entity', 'task',
      'recordID', 'shared-record-id',
      'operation', 'upsert',
      'baseServerVersion', null,
      'payload', jsonb_build_object(
        'title', 'Secret title that inventory must never expose',
        'notes', 'Private notes'
      )
    ))
  )->'acknowledgements'->0,
  current_setting('tenora_test.personal_sync_first_result')::jsonb
    ->'acknowledgements'->0,
  'Replaying the same mutation returns the original acknowledgement'
);

reset role;
select extensions.is(
  (select count(*)::integer from public.personal_sync_changes),
  1,
  'A replay does not append another change'
);

set local role authenticated;
set local request.jwt.claims = '{"sub":"d1111111-1111-4111-8111-111111111111","role":"authenticated","is_anonymous":false}';

select extensions.is(
  public.apply_personal_sync_batch(
    'a3333333-3333-4333-8333-333333333333',
    'b1111111-1111-4111-8111-111111111111',
    1,
    jsonb_build_array(jsonb_build_object(
      'clientMutationID', 'c1111111-1111-4111-8111-111111111111',
      'entity', 'task',
      'recordID', 'shared-record-id',
      'operation', 'delete',
      'baseServerVersion', 1
    ))
  ) #>> '{acknowledgements,0,failureCode}',
  'idempotency_key_reused',
  'A mutation identifier cannot be reused for different input'
);

select extensions.is(
  public.apply_personal_sync_batch(
    'a4444444-4444-4444-8444-444444444444',
    'b1111111-1111-4111-8111-111111111111',
    1,
    jsonb_build_array(jsonb_build_object(
      'clientMutationID', 'c2222222-2222-4222-8222-222222222222',
      'entity', 'task',
      'recordID', 'shared-record-id',
      'operation', 'upsert',
      'baseServerVersion', 99,
      'payload', jsonb_build_object('title', 'Stale overwrite')
    ))
  ) #>> '{acknowledgements,0,failureCode}',
  'server_version_mismatch',
  'A stale mutable edit becomes an explicit conflict'
);

select extensions.is(
  public.apply_personal_sync_batch(
    'a5555555-5555-4555-8555-555555555555',
    'b1111111-1111-4111-8111-111111111111',
    1,
    jsonb_build_array(jsonb_build_object(
      'clientMutationID', 'c3333333-3333-4333-8333-333333333333',
      'entity', 'task',
      'recordID', 'shared-record-id',
      'operation', 'upsert',
      'baseServerVersion', 1,
      'payload', jsonb_build_object('title', 'Updated private title')
    ))
  ) #>> '{acknowledgements,0,serverVersion}',
  '2',
  'A matching base version advances the server version'
);

select extensions.is(
  public.apply_personal_sync_batch(
    'a6666666-6666-4666-8666-666666666666',
    'b1111111-1111-4111-8111-111111111111',
    1,
    jsonb_build_array(jsonb_build_object(
      'clientMutationID', 'c4444444-4444-4444-8444-444444444444',
      'entity', 'task',
      'recordID', 'shared-record-id',
      'operation', 'delete',
      'baseServerVersion', 2
    ))
  ) #>> '{acknowledgements,0,serverVersion}',
  '3',
  'A matching delete creates a versioned tombstone'
);
select extensions.is(
  (public.personal_sync_inventory()->>'tombstoneCount')::bigint,
  1::bigint,
  'The content-free inventory counts tombstones'
);
select extensions.is(
  public.read_personal_sync_changes(0, 200)
    #>> '{changes,0,operation}',
  'delete',
  'Cursor reads converge old revisions to the current tombstone state'
);
select extensions.ok(
  public.read_personal_sync_changes(0, 200)
    #> '{changes,0,payload}' = 'null'::jsonb,
  'A deleted record never returns its former payload'
);
select extensions.is(
  jsonb_array_length(public.read_personal_sync_changes(0, 2)->'changes'),
  2,
  'Cursor pagination honors the requested page size'
);
select extensions.is(
  (public.read_personal_sync_changes(0, 2)->>'hasMore')::boolean,
  true,
  'Cursor pagination reports additional owner changes'
);

reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"d2222222-2222-4222-8222-222222222222","role":"authenticated","is_anonymous":false}';

select extensions.is(
  (public.personal_sync_inventory()->>'recordCount')::bigint,
  0::bigint,
  'Another authenticated adult cannot inventory the first adult records'
);
select extensions.is(
  jsonb_array_length(public.read_personal_sync_changes(0, 200)->'changes'),
  0,
  'Another authenticated adult cannot download the first adult changes'
);
select extensions.is(
  public.apply_personal_sync_batch(
    'a7777777-7777-4777-8777-777777777777',
    'b2222222-2222-4222-8222-222222222222',
    1,
    jsonb_build_array(jsonb_build_object(
      'clientMutationID', 'c5555555-5555-4555-8555-555555555555',
      'entity', 'task',
      'recordID', 'shared-record-id',
      'operation', 'upsert',
      'payload', jsonb_build_object('title', 'Second adult private title')
    ))
  ) #>> '{acknowledgements,0,status}',
  'applied',
  'Different adults may independently use the same local record identifier'
);

reset role;
select extensions.is(
  (
    select count(*)::integer
      from public.personal_sync_records record
     where record.record_id = 'shared-record-id'
  ),
  2,
  'Owner identity participates in the personal record primary key'
);

set local role authenticated;
set local request.jwt.claims = '{"sub":"d1111111-1111-4111-8111-111111111111","role":"authenticated","is_anonymous":false}';

select extensions.is(
  (public.personal_sync_inventory()->>'recordCount')::bigint,
  1::bigint,
  'The original adult inventory remains isolated after another adult writes'
);
select extensions.is(
  public.apply_personal_sync_batch(
    'a8888888-8888-4888-8888-888888888888',
    'b1111111-1111-4111-8111-111111111111',
    1,
    jsonb_build_array(jsonb_build_object(
      'clientMutationID', 'c6666666-6666-4666-8666-666666666666',
      'entity', 'unknown',
      'recordID', 'invalid-entity-record',
      'operation', 'upsert',
      'payload', jsonb_build_object('title', 'Never stored')
    ))
  ) #>> '{acknowledgements,0,failureCode}',
  'invalid_entity',
  'Invalid entity types are rejected without aborting the batch contract'
);
select extensions.is(
  (public.personal_sync_inventory()->>'recordCount')::bigint,
  1::bigint,
  'A rejected mutation does not create a record'
);
select extensions.throws_ok(
  $$select public.apply_personal_sync_batch(
      'a9999999-9999-4999-8999-999999999999',
      'b1111111-1111-4111-8111-111111111111',
      1,
      '{}'::jsonb
    )$$,
  '22023',
  'personal sync mutations must be a JSON array',
  'A malformed whole batch fails atomically'
);

select * from extensions.finish();
rollback;
