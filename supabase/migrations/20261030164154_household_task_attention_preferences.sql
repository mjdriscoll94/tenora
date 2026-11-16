-- Private, per-adult attention state for shared household tasks.
-- Other household members can see the task, but never another adult's preference.

create table public.household_task_preferences (
  task_id uuid not null,
  household_id uuid not null,
  user_id uuid not null references public.tenora_users(id) on delete restrict,
  keep_in_front_until timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, task_id),
  constraint household_task_preferences_task_fkey
    foreign key (task_id, household_id)
    references public.household_tasks(id, household_id)
    on delete restrict
);

create index household_task_preferences_task_household_idx
  on public.household_task_preferences (task_id, household_id);
create index household_task_preferences_user_household_idx
  on public.household_task_preferences (user_id, household_id, keep_in_front_until desc);

create or replace function private.prepare_household_task_preference_write()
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

    if not exists (
      select 1
        from public.household_tasks task
       where task.id = new.task_id
         and task.household_id = new.household_id
         and task.deleted_at is null
    ) then
      raise exception 'attention preference requires an active household task' using errcode = '23514';
    end if;

    new.user_id := current_user_id;
    new.created_at := now();
    new.updated_at := new.created_at;
  else
    if new.task_id <> old.task_id
       or new.household_id <> old.household_id
       or new.user_id <> old.user_id
       or new.created_at <> old.created_at then
      raise exception 'attention preference identity cannot change' using errcode = '23514';
    end if;

    if current_user_id <> old.user_id
       or not private.is_active_household_member(old.household_id) then
      raise exception 'attention preference belongs to another adult' using errcode = '42501';
    end if;

    if not exists (
      select 1
        from public.household_tasks task
       where task.id = old.task_id
         and task.household_id = old.household_id
         and task.deleted_at is null
    ) then
      raise exception 'attention preference requires an active household task' using errcode = '23514';
    end if;

    new.updated_at := now();
  end if;

  return new;
end;
$$;

revoke all on function private.prepare_household_task_preference_write()
  from public, anon, authenticated;

create trigger before_household_task_preference_write
before insert or update on public.household_task_preferences
for each row execute function private.prepare_household_task_preference_write();

alter table public.household_task_preferences enable row level security;

create policy "adults can read only their own household task preferences"
on public.household_task_preferences for select to authenticated
using (
  user_id = private.current_tenora_user_id()
  and private.is_active_household_member(household_id)
);

create policy "adults can create only their own household task preferences"
on public.household_task_preferences for insert to authenticated
with check (
  user_id = private.current_tenora_user_id()
  and private.is_active_household_member(household_id)
);

create policy "adults can update only their own household task preferences"
on public.household_task_preferences for update to authenticated
using (
  user_id = private.current_tenora_user_id()
  and private.is_active_household_member(household_id)
)
with check (
  user_id = private.current_tenora_user_id()
  and private.is_active_household_member(household_id)
);

create policy "adults can delete only their own household task preferences"
on public.household_task_preferences for delete to authenticated
using (
  user_id = private.current_tenora_user_id()
  and private.is_active_household_member(household_id)
);

revoke all on table public.household_task_preferences from public, anon, authenticated;
grant select on table public.household_task_preferences to authenticated;
grant insert (task_id, household_id, keep_in_front_until)
  on table public.household_task_preferences to authenticated;
grant update (keep_in_front_until)
  on table public.household_task_preferences to authenticated;
grant delete on table public.household_task_preferences to authenticated;

comment on table public.household_task_preferences is
  'Private per-adult attention choices for shared tasks. Rows are never visible to other household members.';
