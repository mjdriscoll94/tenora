-- Recurring household responsibilities and dated check-ins.
-- Personal habits and their completion history remain local-only and separate.

create table public.household_routines (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id) on delete restrict,
  title text not null,
  notes text not null default '',
  status text not null default 'active',
  weekdays smallint[] not null,
  assigned_to uuid references public.tenora_users(id) on delete restrict,
  created_by uuid not null references public.tenora_users(id) on delete restrict,
  updated_by uuid not null references public.tenora_users(id) on delete restrict,
  version bigint not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  archived_at timestamptz,
  constraint household_routines_id_household_unique unique (id, household_id),
  constraint household_routines_title_check
    check (char_length(btrim(title)) between 1 and 200),
  constraint household_routines_notes_check
    check (char_length(notes) <= 4000),
  constraint household_routines_status_check
    check (status in ('active', 'paused')),
  constraint household_routines_weekdays_check check (
    cardinality(weekdays) between 1 and 7
    and weekdays <@ array[1, 2, 3, 4, 5, 6, 7]::smallint[]
  ),
  constraint household_routines_version_check check (version >= 1)
);

create index household_routines_household_active_idx
  on public.household_routines (household_id, status, created_at desc)
  where archived_at is null;
create index household_routines_assigned_active_idx
  on public.household_routines (assigned_to, status)
  where assigned_to is not null and archived_at is null;
create index household_routines_created_by_idx
  on public.household_routines (created_by);
create index household_routines_updated_by_idx
  on public.household_routines (updated_by);

create table public.household_routine_completions (
  id uuid primary key default gen_random_uuid(),
  routine_id uuid not null,
  household_id uuid not null,
  occurrence_date date not null,
  completed_by uuid not null references public.tenora_users(id) on delete restrict,
  completed_at timestamptz not null default now(),
  constraint household_routine_completions_routine_fkey
    foreign key (routine_id, household_id)
    references public.household_routines(id, household_id)
    on delete restrict,
  constraint household_routine_completions_occurrence_unique
    unique (routine_id, occurrence_date)
);

create index household_routine_completions_routine_household_idx
  on public.household_routine_completions (routine_id, household_id);
create index household_routine_completions_household_date_idx
  on public.household_routine_completions (household_id, occurrence_date desc);
create index household_routine_completions_completed_by_idx
  on public.household_routine_completions (completed_by);

create or replace function private.prepare_household_routine_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_user_id uuid := private.current_tenora_user_id();
begin
  if current_user_id is null then
    raise exception 'sign in required' using errcode = '42501';
  end if;

  if tg_op = 'INSERT' then
    if not private.is_active_household_member(new.household_id) then
      raise exception 'active household membership required' using errcode = '42501';
    end if;

    new.created_by := current_user_id;
    new.updated_by := current_user_id;
    new.version := 1;
    new.created_at := now();
    new.updated_at := new.created_at;
    new.archived_at := null;
  else
    if new.id <> old.id
       or new.household_id <> old.household_id
       or new.created_by <> old.created_by
       or new.created_at <> old.created_at then
      raise exception 'routine identity and household cannot change' using errcode = '23514';
    end if;

    if not private.is_active_household_member(old.household_id) then
      raise exception 'active household membership required' using errcode = '42501';
    end if;

    new.updated_by := current_user_id;
    new.updated_at := now();
    new.version := old.version + 1;

    if old.archived_at is null and new.archived_at is not null then
      new.archived_at := now();
    else
      new.archived_at := old.archived_at;
    end if;
  end if;

  new.title := btrim(new.title);
  select array_agg(day order by day)::smallint[]
    into new.weekdays
    from (select distinct unnest(new.weekdays) as day) normalized;

  if new.assigned_to is not null and not exists (
    select 1
      from public.household_memberships membership
     where membership.household_id = new.household_id
       and membership.user_id = new.assigned_to
       and membership.status = 'active'
  ) then
    raise exception 'assignee must be an active household member' using errcode = '23514';
  end if;

  return new;
end;
$$;

create or replace function private.prepare_household_routine_completion_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_user_id uuid := private.current_tenora_user_id();
begin
  if current_user_id is null then
    raise exception 'sign in required' using errcode = '42501';
  end if;

  if not private.is_active_household_member(new.household_id) then
    raise exception 'active household membership required' using errcode = '42501';
  end if;

  if not exists (
    select 1
      from public.household_routines routine
     where routine.id = new.routine_id
       and routine.household_id = new.household_id
       and routine.status = 'active'
       and routine.archived_at is null
       and (extract(dow from new.occurrence_date)::integer + 1) = any(routine.weekdays)
  ) then
    raise exception 'active routine is not scheduled for that day' using errcode = '23514';
  end if;

  new.completed_by := current_user_id;
  new.completed_at := now();
  return new;
end;
$$;

revoke all on function private.prepare_household_routine_write()
  from public, anon, authenticated;
revoke all on function private.prepare_household_routine_completion_write()
  from public, anon, authenticated;

create trigger before_household_routine_write
before insert or update on public.household_routines
for each row execute function private.prepare_household_routine_write();

create trigger before_household_routine_completion_write
before insert on public.household_routine_completions
for each row execute function private.prepare_household_routine_completion_write();

alter table public.household_routines enable row level security;
alter table public.household_routine_completions enable row level security;

create policy "active members can read household routines"
on public.household_routines for select to authenticated
using (private.is_active_household_member(household_id));

create policy "active members can create household routines"
on public.household_routines for insert to authenticated
with check (
  private.is_active_household_member(household_id)
  and created_by = private.current_tenora_user_id()
  and updated_by = private.current_tenora_user_id()
);

create policy "active members can update household routines"
on public.household_routines for update to authenticated
using (private.is_active_household_member(household_id))
with check (
  private.is_active_household_member(household_id)
  and updated_by = private.current_tenora_user_id()
);

create policy "active members can read household routine completions"
on public.household_routine_completions for select to authenticated
using (private.is_active_household_member(household_id));

create policy "active members can complete household routines"
on public.household_routine_completions for insert to authenticated
with check (
  private.is_active_household_member(household_id)
  and completed_by = private.current_tenora_user_id()
);

create policy "active members can reopen household routines"
on public.household_routine_completions for delete to authenticated
using (private.is_active_household_member(household_id));

revoke all on table public.household_routines from public, anon, authenticated;
revoke all on table public.household_routine_completions from public, anon, authenticated;

grant select on table public.household_routines to authenticated;
grant insert (household_id, title, notes, status, weekdays, assigned_to)
  on table public.household_routines to authenticated;
grant update (status, archived_at)
  on table public.household_routines to authenticated;

grant select on table public.household_routine_completions to authenticated;
grant insert (routine_id, household_id, occurrence_date)
  on table public.household_routine_completions to authenticated;
grant delete on table public.household_routine_completions to authenticated;

comment on table public.household_routines is
  'Explicitly household-visible recurring responsibilities. Personal habits remain local-only.';
comment on table public.household_routine_completions is
  'Dated household routine check-ins with database-assigned adult attribution.';
