-- Keep the mobile client on least-privilege column grants while giving it one
-- race-safe command for inserting, updating, or clearing its private preference.

create or replace function public.set_household_task_attention(
  p_task_id uuid,
  p_household_id uuid,
  p_keep_in_front_until timestamptz
)
returns setof public.household_task_preferences
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if p_keep_in_front_until is null then
    delete from public.household_task_preferences
     where task_id = p_task_id
       and household_id = p_household_id;
    return;
  end if;

  return query
  insert into public.household_task_preferences (
    task_id,
    household_id,
    keep_in_front_until
  ) values (
    p_task_id,
    p_household_id,
    p_keep_in_front_until
  )
  on conflict (user_id, task_id) do update
    set keep_in_front_until = excluded.keep_in_front_until
  returning *;
end;
$$;

revoke all on function public.set_household_task_attention(uuid, uuid, timestamptz)
  from public, anon, authenticated;
grant execute on function public.set_household_task_attention(uuid, uuid, timestamptz)
  to authenticated;

comment on function public.set_household_task_attention(uuid, uuid, timestamptz) is
  'Creates, updates, or clears the authenticated adult''s private attention preference using table RLS and column grants.';
