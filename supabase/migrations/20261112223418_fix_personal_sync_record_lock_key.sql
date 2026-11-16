-- PostgreSQL gives the JSON extraction operator lower precedence than the
-- adjacent concatenation expression in this lock-key query. Parenthesize both
-- extracted values without duplicating the full batch command definition.

do $migration$
declare
  function_definition text;
  corrected_definition text;
  original_expression constant text :=
    'item.value->>''entity'' || '':'' || item.value->>''recordID''';
  corrected_expression constant text :=
    '(item.value->>''entity'') || '':'' || (item.value->>''recordID'')';
begin
  select pg_get_functiondef(
           'public.apply_personal_sync_batch(uuid,uuid,integer,jsonb)'::regprocedure
         )
    into function_definition;

  corrected_definition := replace(
    function_definition,
    original_expression,
    corrected_expression
  );

  if corrected_definition = function_definition then
    raise exception 'personal sync record lock expression was not found';
  end if;

  execute corrected_definition;
end;
$migration$;
