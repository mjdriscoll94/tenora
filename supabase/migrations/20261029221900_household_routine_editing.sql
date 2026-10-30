-- Allow active members to edit the user-controlled details of an explicitly shared
-- household routine. RLS and the existing trigger continue to enforce household
-- membership, assignee validity, actor attribution, and optimistic version changes.

grant update (title, notes, weekdays, assigned_to)
  on table public.household_routines to authenticated;
