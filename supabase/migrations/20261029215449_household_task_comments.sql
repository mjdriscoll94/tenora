-- Append-only household task discussion. Personal task notes remain local-only.

create table public.household_task_comments (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null,
  household_id uuid not null,
  author_user_id uuid not null references public.tenora_users(id) on delete restrict,
  body text not null,
  created_at timestamptz not null default now(),
  constraint household_task_comments_task_fkey
    foreign key (task_id, household_id)
    references public.household_tasks(id, household_id)
    on delete restrict,
  constraint household_task_comments_body_check
    check (char_length(btrim(body)) between 1 and 2000)
);

create index household_task_comments_task_timeline_idx
  on public.household_task_comments (task_id, created_at);
create index household_task_comments_household_idx
  on public.household_task_comments (household_id);
create index household_task_comments_author_idx
  on public.household_task_comments (author_user_id);

create or replace function private.prepare_household_task_comment_write()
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
      from public.household_tasks task
     where task.id = new.task_id
       and task.household_id = new.household_id
       and task.deleted_at is null
  ) then
    raise exception 'active household task required' using errcode = '23514';
  end if;

  new.author_user_id := current_user_id;
  new.body := btrim(new.body);
  new.created_at := now();
  return new;
end;
$$;

revoke all on function private.prepare_household_task_comment_write()
  from public, anon, authenticated;

create trigger before_household_task_comment_insert
before insert on public.household_task_comments
for each row execute function private.prepare_household_task_comment_write();

alter table public.household_task_comments enable row level security;

create policy "active members can read household task comments"
on public.household_task_comments for select to authenticated
using (private.is_active_household_member(household_id));

create policy "active members can add household task comments"
on public.household_task_comments for insert to authenticated
with check (
  private.is_active_household_member(household_id)
  and author_user_id = private.current_tenora_user_id()
);

revoke all on table public.household_task_comments from public, anon, authenticated;
grant select on table public.household_task_comments to authenticated;
grant insert (task_id, household_id, body)
  on table public.household_task_comments to authenticated;

comment on table public.household_task_comments is
  'Append-only discussion for explicitly shared household tasks. Personal task notes remain local-only.';
