-- Cover the composite task/household foreign key used by comment authorization.

create index if not exists household_task_comments_task_household_idx
  on public.household_task_comments (task_id, household_id);
