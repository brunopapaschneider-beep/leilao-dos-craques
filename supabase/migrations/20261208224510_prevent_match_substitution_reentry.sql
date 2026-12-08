CREATE OR REPLACE FUNCTION public.match_substitution_log_is_valid(p_old_team jsonb, p_new_team jsonb, p_minute integer)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
declare
  v_old_log jsonb := coalesce(p_old_team->'subLog','[]'::jsonb);
  v_new_log jsonb := coalesce(p_new_team->'subLog','[]'::jsonb);
  v_old_count integer;
  v_changes integer;
  v_appended integer := 0;
  v_prefix jsonb;
  v_entry jsonb;
  v_out_id text;
  v_in_id text;
  v_seen_out text[] := array[]::text[];
  v_seen_in text[] := array[]::text[];
begin
  if jsonb_typeof(v_old_log) <> 'array'
     or jsonb_typeof(v_new_log) <> 'array'
     or jsonb_typeof(p_old_team->'starters') <> 'array'
     or jsonb_typeof(p_new_team->'starters') <> 'array'
     or jsonb_typeof(p_old_team->'bench') <> 'array'
     or jsonb_typeof(p_new_team->'bench') <> 'array' then
    return false;
  end if;

  v_old_count := jsonb_array_length(v_old_log);

  select count(*) into v_changes
  from jsonb_array_elements(p_old_team->'starters') old_player
  where not exists (
    select 1
    from jsonb_array_elements(p_new_team->'starters') new_player
    where new_player->>'id' = old_player->>'id'
  );

  if jsonb_array_length(v_new_log) <> v_old_count + v_changes then
    return false;
  end if;

  select coalesce(jsonb_agg(value order by ord),'[]'::jsonb)
    into v_prefix
  from jsonb_array_elements(v_new_log) with ordinality x(value,ord)
  where ord <= v_old_count;

  if v_prefix <> v_old_log then
    return false;
  end if;

  -- Revalidate the complete historical log: one entry per player and no re-entry
  -- after a player has already left the field.
  for v_entry in
    select value
    from jsonb_array_elements(v_old_log) with ordinality x(value,ord)
    order by ord
  loop
    v_out_id := nullif(v_entry->>'out_id','');
    v_in_id := nullif(v_entry->>'in_id','');

    if v_out_id is null or v_in_id is null
       or v_out_id = v_in_id
       or v_out_id = any(v_seen_out)
       or v_in_id = any(v_seen_in)
       or v_in_id = any(v_seen_out) then
      return false;
    end if;

    v_seen_out := array_append(v_seen_out,v_out_id);
    v_seen_in := array_append(v_seen_in,v_in_id);
  end loop;

  -- Validate only the newly appended substitutions against the current lineups.
  for v_entry in
    select value
    from jsonb_array_elements(v_new_log) with ordinality x(value,ord)
    where ord > v_old_count
    order by ord
  loop
    v_out_id := nullif(v_entry->>'out_id','');
    v_in_id := nullif(v_entry->>'in_id','');

    if v_out_id is null or v_in_id is null
       or v_out_id = v_in_id
       or coalesce((v_entry->>'minute')::integer,-1) <> p_minute
       or v_out_id = any(v_seen_out)
       or v_in_id = any(v_seen_in)
       or v_in_id = any(v_seen_out) then
      return false;
    end if;

    if not exists (
      select 1 from jsonb_array_elements(p_old_team->'starters') p
      where p->>'id' = v_out_id and p->>'player_name' = v_entry->>'out'
    ) or exists (
      select 1 from jsonb_array_elements(p_new_team->'starters') p
      where p->>'id' = v_out_id
    ) then
      return false;
    end if;

    if not exists (
      select 1 from jsonb_array_elements(p_old_team->'bench') p
      where p->>'id' = v_in_id and p->>'player_name' = v_entry->>'in'
    ) or not exists (
      select 1 from jsonb_array_elements(p_new_team->'starters') p
      where p->>'id' = v_in_id
    ) then
      return false;
    end if;

    v_seen_out := array_append(v_seen_out,v_out_id);
    v_seen_in := array_append(v_seen_in,v_in_id);
    v_appended := v_appended + 1;
  end loop;

  return v_appended = v_changes;
exception when others then
  return false;
end;
$function$
;