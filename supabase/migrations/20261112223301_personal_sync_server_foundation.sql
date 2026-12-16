-- Phase 4 private personal-record sync server foundation.
--
-- This migration creates the server-side contract only. The iOS read and write
-- feature gates remain disabled. Personal content is never mixed with household
-- tables, callers never provide an owner identifier, and raw tables are not
-- exposed to the mobile roles.

create table public.personal_sync_records (
  owner_user_id uuid not null
    references public.tenora_users(id) on delete cascade,
  entity_type text not null
    check (entity_type in (
      'task',
      'habit',
      'habitCompletion',
      'playerProgress',
      'gameUnlock'
    )),
  record_id text not null
    check (char_length(record_id) between 1 and 512),
  payload jsonb,
  content_hash text not null
    check (content_hash ~ '^[0-9a-f]{64}$'),
  server_version bigint not null
    check (server_version > 0),
  deleted_at timestamptz,
  last_change_revision bigint not null
    check (last_change_revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_user_id, entity_type, record_id),
  constraint personal_sync_records_payload_state_check
    check (
      (deleted_at is null and payload is not null)
      or (deleted_at is not null and payload is null)
    )
);

create table public.personal_sync_changes (
  revision bigint generated always as identity primary key,
  owner_user_id uuid not null
    references public.tenora_users(id) on delete cascade,
  entity_type text not null
    check (entity_type in (
      'task',
      'habit',
      'habitCompletion',
      'playerProgress',
      'gameUnlock'
    )),
  record_id text not null
    check (char_length(record_id) between 1 and 512),
  operation text not null
    check (operation in ('upsert', 'delete')),
  server_version bigint not null
    check (server_version > 0),
  content_hash text not null
    check (content_hash ~ '^[0-9a-f]{64}$'),
  changed_at timestamptz not null default now()
);

create table public.personal_sync_mutation_receipts (
  owner_user_id uuid not null
    references public.tenora_users(id) on delete cascade,
  client_mutation_id uuid not null,
  batch_id uuid not null,
  preparation_id uuid not null,
  schema_version integer not null
    check (schema_version > 0),
  request_hash text not null
    check (request_hash ~ '^[0-9a-f]{64}$'),
  result jsonb not null,
  created_at timestamptz not null default now(),
  primary key (owner_user_id, client_mutation_id)
);

create index personal_sync_records_owner_revision_idx
  on public.personal_sync_records (owner_user_id, last_change_revision);

create index personal_sync_changes_owner_revision_idx
  on public.personal_sync_changes (owner_user_id, revision);

create index personal_sync_mutation_receipts_owner_created_idx
  on public.personal_sync_mutation_receipts (owner_user_id, created_at);

alter table public.personal_sync_records enable row level security;
alter table public.personal_sync_changes enable row level security;
alter table public.personal_sync_mutation_receipts enable row level security;

create policy personal_sync_records_owner_read
  on public.personal_sync_records
  for select
  to authenticated
  using (owner_user_id = (select private.current_tenora_user_id()));

create policy personal_sync_changes_owner_read
  on public.personal_sync_changes
  for select
  to authenticated
  using (owner_user_id = (select private.current_tenora_user_id()));

create policy personal_sync_mutation_receipts_owner_read
  on public.personal_sync_mutation_receipts
  for select
  to authenticated
  using (owner_user_id = (select private.current_tenora_user_id()));

revoke all on table public.personal_sync_records
  from public, anon, authenticated;
revoke all on table public.personal_sync_changes
  from public, anon, authenticated;
revoke all on table public.personal_sync_mutation_receipts
  from public, anon, authenticated;
revoke all on sequence public.personal_sync_changes_revision_seq
  from public, anon, authenticated;

create or replace function private.personal_sync_hash(value jsonb)
returns text
language sql
immutable
strict
security invoker
set search_path = ''
as $$
  select encode(
    extensions.digest(convert_to(value::text, 'UTF8'), 'sha256'),
    'hex'
  );
$$;

revoke all on function private.personal_sync_hash(jsonb)
  from public, anon, authenticated, service_role;

create or replace function public.apply_personal_sync_batch(
  p_batch_id uuid,
  p_preparation_id uuid,
  p_schema_version integer,
  p_mutations jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  caller_user_id uuid := private.current_tenora_user_id();
  mutation jsonb;
  mutation_ordinal bigint;
  mutation_id_text text;
  mutation_id uuid;
  entity_value text;
  record_id_value text;
  operation_value text;
  base_server_version bigint;
  has_base_server_version boolean;
  payload_value jsonb;
  request_hash_value text;
  content_hash_value text;
  existing_request_hash text;
  stored_result jsonb;
  acknowledgement jsonb;
  acknowledgements jsonb := '[]'::jsonb;
  failure_code text;
  existing_record public.personal_sync_records%rowtype;
  record_exists boolean;
  next_server_version bigint;
  next_revision bigint;
  high_water_revision bigint;
begin
  if (select auth.uid()) is null or caller_user_id is null then
    raise exception 'authenticated Tenora account required'
      using errcode = '42501';
  end if;

  if p_batch_id is null or p_preparation_id is null then
    raise exception 'batch and preparation identifiers are required'
      using errcode = '22023';
  end if;

  if p_schema_version is distinct from 1 then
    raise exception 'unsupported personal sync schema version'
      using errcode = '22023';
  end if;

  if p_mutations is null or jsonb_typeof(p_mutations) <> 'array' then
    raise exception 'personal sync mutations must be a JSON array'
      using errcode = '22023';
  end if;

  if jsonb_array_length(p_mutations) > 100 then
    raise exception 'personal sync batches may contain at most 100 mutations'
      using errcode = '22023';
  end if;

  if octet_length(convert_to(p_mutations::text, 'UTF8')) > 5242880 then
    raise exception 'personal sync batch exceeds the 5 MiB limit'
      using errcode = '22023';
  end if;

  -- Lock valid mutation keys and record keys in a stable order. This makes
  -- concurrent retries deterministic and prevents opposite-order batches from
  -- deadlocking each other.
  for mutation_id_text in
    select distinct item.value->>'clientMutationID'
      from jsonb_array_elements(p_mutations) as item(value)
     where jsonb_typeof(item.value) = 'object'
       and coalesce(item.value->>'clientMutationID', '')
         ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$'
     order by 1
  loop
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(
        caller_user_id::text || ':mutation:' || lower(mutation_id_text),
        0
      )
    );
  end loop;

  for mutation_id_text in
    select distinct
           item.value->>'entity' || ':' || item.value->>'recordID'
      from jsonb_array_elements(p_mutations) as item(value)
     where jsonb_typeof(item.value) = 'object'
       and item.value->>'entity' in (
         'task',
         'habit',
         'habitCompletion',
         'playerProgress',
         'gameUnlock'
       )
       and char_length(coalesce(item.value->>'recordID', '')) between 1 and 512
     order by 1
  loop
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(
        caller_user_id::text || ':record:' || mutation_id_text,
        0
      )
    );
  end loop;

  for mutation, mutation_ordinal in
    select item.value, item.ordinality
      from jsonb_array_elements(p_mutations) with ordinality
        as item(value, ordinality)
     order by item.ordinality
  loop
    mutation_id_text := null;
    mutation_id := null;
    entity_value := null;
    record_id_value := null;
    operation_value := null;
    base_server_version := null;
    has_base_server_version := false;
    payload_value := null;
    request_hash_value := null;
    content_hash_value := null;
    existing_request_hash := null;
    stored_result := null;
    acknowledgement := null;
    failure_code := null;

    if jsonb_typeof(mutation) <> 'object' then
      acknowledgement := jsonb_build_object(
        'clientMutationID', null,
        'status', 'rejected',
        'failureCode', 'invalid_mutation',
        'ordinal', mutation_ordinal
      );
      acknowledgements := acknowledgements || jsonb_build_array(acknowledgement);
      continue;
    end if;

    mutation_id_text := nullif(btrim(mutation->>'clientMutationID'), '');
    if mutation_id_text is null
       or mutation_id_text !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$' then
      acknowledgement := jsonb_build_object(
        'clientMutationID', mutation_id_text,
        'status', 'rejected',
        'failureCode', 'invalid_mutation_id',
        'ordinal', mutation_ordinal
      );
      acknowledgements := acknowledgements || jsonb_build_array(acknowledgement);
      continue;
    end if;

    mutation_id := mutation_id_text::uuid;
    request_hash_value := private.personal_sync_hash(mutation);

    select receipt.request_hash, receipt.result
      into existing_request_hash, stored_result
      from public.personal_sync_mutation_receipts receipt
     where receipt.owner_user_id = caller_user_id
       and receipt.client_mutation_id = mutation_id;

    if found then
      if existing_request_hash = request_hash_value then
        acknowledgements := acknowledgements || jsonb_build_array(stored_result);
      else
        acknowledgement := jsonb_build_object(
          'clientMutationID', lower(mutation_id::text),
          'status', 'rejected',
          'failureCode', 'idempotency_key_reused',
          'ordinal', mutation_ordinal
        );
        acknowledgements := acknowledgements || jsonb_build_array(acknowledgement);
      end if;
      continue;
    end if;

    entity_value := mutation->>'entity';
    record_id_value := mutation->>'recordID';
    operation_value := mutation->>'operation';

    if entity_value is null or entity_value not in (
      'task',
      'habit',
      'habitCompletion',
      'playerProgress',
      'gameUnlock'
    ) then
      failure_code := 'invalid_entity';
    elsif record_id_value is null
       or char_length(record_id_value) not between 1 and 512 then
      failure_code := 'invalid_record_id';
    elsif operation_value is null
       or operation_value not in ('upsert', 'delete') then
      failure_code := 'invalid_operation';
    end if;

    has_base_server_version := mutation ? 'baseServerVersion'
      and jsonb_typeof(mutation->'baseServerVersion') <> 'null';

    if failure_code is null and has_base_server_version then
      if jsonb_typeof(mutation->'baseServerVersion') <> 'number'
         or mutation->>'baseServerVersion' !~ '^[0-9]+$' then
        failure_code := 'invalid_base_server_version';
      else
        begin
          base_server_version := (mutation->>'baseServerVersion')::bigint;
        exception
          when invalid_text_representation or numeric_value_out_of_range then
            failure_code := 'invalid_base_server_version';
        end;
      end if;
    end if;

    if failure_code is null and operation_value = 'upsert' then
      if not (mutation ? 'payload')
         or jsonb_typeof(mutation->'payload') <> 'object' then
        failure_code := 'invalid_payload';
      elsif octet_length(convert_to((mutation->'payload')::text, 'UTF8')) > 524288 then
        failure_code := 'payload_too_large';
      else
        payload_value := mutation->'payload';
      end if;
    elsif failure_code is null and operation_value = 'delete' then
      if mutation ? 'payload'
         and jsonb_typeof(mutation->'payload') <> 'null' then
        failure_code := 'delete_payload_not_allowed';
      end if;
    end if;

    if failure_code is not null then
      acknowledgement := jsonb_build_object(
        'clientMutationID', lower(mutation_id::text),
        'entity', entity_value,
        'recordID', record_id_value,
        'status', 'rejected',
        'failureCode', failure_code,
        'ordinal', mutation_ordinal
      );

      insert into public.personal_sync_mutation_receipts (
        owner_user_id,
        client_mutation_id,
        batch_id,
        preparation_id,
        schema_version,
        request_hash,
        result
      ) values (
        caller_user_id,
        mutation_id,
        p_batch_id,
        p_preparation_id,
        p_schema_version,
        request_hash_value,
        acknowledgement
      );

      acknowledgements := acknowledgements || jsonb_build_array(acknowledgement);
      continue;
    end if;

    select record.*
      into existing_record
      from public.personal_sync_records record
     where record.owner_user_id = caller_user_id
       and record.entity_type = entity_value
       and record.record_id = record_id_value;
    record_exists := found;

    if operation_value = 'upsert' then
      content_hash_value := private.personal_sync_hash(payload_value);

      if record_exists
         and entity_value = 'habitCompletion'
         and existing_record.deleted_at is null
         and existing_record.content_hash = content_hash_value then
        acknowledgement := jsonb_build_object(
          'clientMutationID', lower(mutation_id::text),
          'entity', entity_value,
          'recordID', record_id_value,
          'status', 'applied',
          'deduplicated', true,
          'serverVersion', existing_record.server_version,
          'serverRevision', existing_record.last_change_revision,
          'contentHash', existing_record.content_hash,
          'ordinal', mutation_ordinal
        );
      elsif record_exists and existing_record.deleted_at is not null then
        acknowledgement := jsonb_build_object(
          'clientMutationID', lower(mutation_id::text),
          'entity', entity_value,
          'recordID', record_id_value,
          'status', 'conflict',
          'failureCode', 'remote_record_deleted',
          'currentServerVersion', existing_record.server_version,
          'serverRevision', existing_record.last_change_revision,
          'contentHash', existing_record.content_hash,
          'ordinal', mutation_ordinal
        );
      elsif record_exists
         and (not has_base_server_version
              or base_server_version <> existing_record.server_version) then
        acknowledgement := jsonb_build_object(
          'clientMutationID', lower(mutation_id::text),
          'entity', entity_value,
          'recordID', record_id_value,
          'status', 'conflict',
          'failureCode', 'server_version_mismatch',
          'currentServerVersion', existing_record.server_version,
          'serverRevision', existing_record.last_change_revision,
          'contentHash', existing_record.content_hash,
          'ordinal', mutation_ordinal
        );
      elsif not record_exists
         and has_base_server_version
         and base_server_version <> 0 then
        acknowledgement := jsonb_build_object(
          'clientMutationID', lower(mutation_id::text),
          'entity', entity_value,
          'recordID', record_id_value,
          'status', 'conflict',
          'failureCode', 'remote_record_missing',
          'ordinal', mutation_ordinal
        );
      end if;
    else
      content_hash_value := private.personal_sync_hash('{"deleted":true}'::jsonb);

      if record_exists and existing_record.deleted_at is not null then
        acknowledgement := jsonb_build_object(
          'clientMutationID', lower(mutation_id::text),
          'entity', entity_value,
          'recordID', record_id_value,
          'status', 'applied',
          'deduplicated', true,
          'serverVersion', existing_record.server_version,
          'serverRevision', existing_record.last_change_revision,
          'contentHash', existing_record.content_hash,
          'ordinal', mutation_ordinal
        );
      elsif record_exists
         and (not has_base_server_version
              or base_server_version <> existing_record.server_version) then
        acknowledgement := jsonb_build_object(
          'clientMutationID', lower(mutation_id::text),
          'entity', entity_value,
          'recordID', record_id_value,
          'status', 'conflict',
          'failureCode', 'server_version_mismatch',
          'currentServerVersion', existing_record.server_version,
          'serverRevision', existing_record.last_change_revision,
          'contentHash', existing_record.content_hash,
          'ordinal', mutation_ordinal
        );
      elsif not record_exists
         and has_base_server_version
         and base_server_version <> 0 then
        acknowledgement := jsonb_build_object(
          'clientMutationID', lower(mutation_id::text),
          'entity', entity_value,
          'recordID', record_id_value,
          'status', 'conflict',
          'failureCode', 'remote_record_missing',
          'ordinal', mutation_ordinal
        );
      end if;
    end if;

    if acknowledgement is null then
      next_server_version := case
        when record_exists then existing_record.server_version + 1
        else 1
      end;

      insert into public.personal_sync_changes (
        owner_user_id,
        entity_type,
        record_id,
        operation,
        server_version,
        content_hash
      ) values (
        caller_user_id,
        entity_value,
        record_id_value,
        operation_value,
        next_server_version,
        content_hash_value
      )
      returning revision into next_revision;

      insert into public.personal_sync_records (
        owner_user_id,
        entity_type,
        record_id,
        payload,
        content_hash,
        server_version,
        deleted_at,
        last_change_revision
      ) values (
        caller_user_id,
        entity_value,
        record_id_value,
        case when operation_value = 'upsert' then payload_value else null end,
        content_hash_value,
        next_server_version,
        case when operation_value = 'delete' then now() else null end,
        next_revision
      )
      on conflict (owner_user_id, entity_type, record_id) do update
        set payload = excluded.payload,
            content_hash = excluded.content_hash,
            server_version = excluded.server_version,
            deleted_at = excluded.deleted_at,
            last_change_revision = excluded.last_change_revision,
            updated_at = now();

      acknowledgement := jsonb_build_object(
        'clientMutationID', lower(mutation_id::text),
        'entity', entity_value,
        'recordID', record_id_value,
        'status', 'applied',
        'deduplicated', false,
        'serverVersion', next_server_version,
        'serverRevision', next_revision,
        'contentHash', content_hash_value,
        'ordinal', mutation_ordinal
      );
    end if;

    insert into public.personal_sync_mutation_receipts (
      owner_user_id,
      client_mutation_id,
      batch_id,
      preparation_id,
      schema_version,
      request_hash,
      result
    ) values (
      caller_user_id,
      mutation_id,
      p_batch_id,
      p_preparation_id,
      p_schema_version,
      request_hash_value,
      acknowledgement
    );

    acknowledgements := acknowledgements || jsonb_build_array(acknowledgement);
  end loop;

  select coalesce(max(change.revision), 0)
    into high_water_revision
    from public.personal_sync_changes change
   where change.owner_user_id = caller_user_id;

  return jsonb_build_object(
    'batchID', lower(p_batch_id::text),
    'preparationID', lower(p_preparation_id::text),
    'schemaVersion', p_schema_version,
    'acknowledgements', acknowledgements,
    'highWaterRevision', high_water_revision
  );
end;
$$;

create or replace function public.personal_sync_inventory()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  caller_user_id uuid := private.current_tenora_user_id();
  record_count bigint;
  tombstone_count bigint;
  high_water_revision bigint;
  inventory_fingerprint text;
  entity_counts jsonb;
begin
  if (select auth.uid()) is null or caller_user_id is null then
    raise exception 'authenticated Tenora account required'
      using errcode = '42501';
  end if;

  select count(*),
         count(*) filter (where record.deleted_at is not null),
         coalesce(max(record.last_change_revision), 0),
         encode(
           extensions.digest(
             convert_to(
               coalesce(
                 string_agg(
                   record.entity_type || chr(31)
                   || record.record_id || chr(31)
                   || record.server_version::text || chr(31)
                   || record.content_hash || chr(31)
                   || (record.deleted_at is not null)::text,
                   chr(30)
                   order by record.entity_type, record.record_id
                 ),
                 ''
               ),
               'UTF8'
             ),
             'sha256'
           ),
           'hex'
         )
    into record_count,
         tombstone_count,
         high_water_revision,
         inventory_fingerprint
    from public.personal_sync_records record
   where record.owner_user_id = caller_user_id;

  select jsonb_object_agg(
           entity.name,
           jsonb_build_object(
             'recordCount', entity.record_count,
             'tombstoneCount', entity.tombstone_count
           )
           order by entity.name
         )
    into entity_counts
    from (
      select entity_name.name,
             count(record.record_id) as record_count,
             count(record.record_id) filter (
               where record.deleted_at is not null
             ) as tombstone_count
        from (values
          ('task'),
          ('habit'),
          ('habitCompletion'),
          ('playerProgress'),
          ('gameUnlock')
        ) as entity_name(name)
        left join public.personal_sync_records record
          on record.owner_user_id = caller_user_id
         and record.entity_type = entity_name.name
       group by entity_name.name
    ) as entity;

  return jsonb_build_object(
    'schemaVersion', 1,
    'recordCount', record_count,
    'tombstoneCount', tombstone_count,
    'highWaterRevision', high_water_revision,
    'fingerprint', inventory_fingerprint,
    'entities', entity_counts
  );
end;
$$;

create or replace function public.read_personal_sync_changes(
  p_after_revision bigint default 0,
  p_limit integer default 200
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  caller_user_id uuid := private.current_tenora_user_id();
  changes jsonb;
  next_revision bigint;
  high_water_revision bigint;
begin
  if (select auth.uid()) is null or caller_user_id is null then
    raise exception 'authenticated Tenora account required'
      using errcode = '42501';
  end if;

  if p_after_revision is null or p_after_revision < 0 then
    raise exception 'personal sync revision must be zero or greater'
      using errcode = '22023';
  end if;

  if p_limit is null or p_limit not between 1 and 500 then
    raise exception 'personal sync change limit must be between 1 and 500'
      using errcode = '22023';
  end if;

  with page as (
    select change.revision,
           change.entity_type,
           change.record_id,
           record.server_version,
           record.content_hash,
           record.updated_at as changed_at,
           record.payload,
           record.deleted_at
      from public.personal_sync_changes change
      join public.personal_sync_records record
        on record.owner_user_id = change.owner_user_id
       and record.entity_type = change.entity_type
       and record.record_id = change.record_id
     where change.owner_user_id = caller_user_id
       and change.revision > p_after_revision
     order by change.revision
     limit p_limit
  )
  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'revision', page.revision,
               'entity', page.entity_type,
               'recordID', page.record_id,
               'operation', case
                 when page.deleted_at is not null then 'delete'
                 else 'upsert'
               end,
               'serverVersion', page.server_version,
               'contentHash', page.content_hash,
               'payload', page.payload,
               'deletedAt', page.deleted_at,
               'changedAt', page.changed_at
             )
             order by page.revision
           ),
           '[]'::jsonb
         ),
         coalesce(max(page.revision), p_after_revision)
    into changes, next_revision
    from page;

  select coalesce(max(change.revision), 0)
    into high_water_revision
    from public.personal_sync_changes change
   where change.owner_user_id = caller_user_id;

  return jsonb_build_object(
    'schemaVersion', 1,
    'changes', changes,
    'nextRevision', next_revision,
    'highWaterRevision', high_water_revision,
    'hasMore', next_revision < high_water_revision
  );
end;
$$;

revoke all on function public.apply_personal_sync_batch(uuid, uuid, integer, jsonb)
  from public, anon, authenticated;
revoke all on function public.personal_sync_inventory()
  from public, anon, authenticated;
revoke all on function public.read_personal_sync_changes(bigint, integer)
  from public, anon, authenticated;

grant execute on function public.apply_personal_sync_batch(uuid, uuid, integer, jsonb)
  to authenticated;
grant execute on function public.personal_sync_inventory()
  to authenticated;
grant execute on function public.read_personal_sync_changes(bigint, integer)
  to authenticated;

comment on table public.personal_sync_records is
  'Current private personal-record state. Accessible to mobile clients only through authenticated sync commands.';
comment on table public.personal_sync_changes is
  'Owner-scoped cursor log for convergent personal-record downloads. Payloads remain in the current-state table.';
comment on table public.personal_sync_mutation_receipts is
  'Durable idempotency receipts keyed by authenticated owner and client mutation identifier.';
comment on function public.apply_personal_sync_batch(uuid, uuid, integer, jsonb) is
  'Applies at most 100 owner-derived personal mutations and returns a durable acknowledgement for each valid mutation identifier.';
comment on function public.personal_sync_inventory() is
  'Returns counts and a deterministic fingerprint without returning record identifiers or personal content.';
comment on function public.read_personal_sync_changes(bigint, integer) is
  'Returns the authenticated adult''s current personal-record states after a monotonic change cursor.';
