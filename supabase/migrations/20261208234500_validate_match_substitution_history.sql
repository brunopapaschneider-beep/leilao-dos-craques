-- Verify that every recorded substitution corresponds to a real starter/bench exchange.
-- The browser sends stable roster IDs in each new substitution log entry.

create or replace function public.match_substitution_log_is_valid(
  p_old_team jsonb,
  p_new_team jsonb,
  p_minute integer
)
returns boolean
language plpgsql
immutable
set search_path = public
as $$
declare
  v_old_log jsonb := coalesce(p_old_team->'subLog','[]'::jsonb);
  v_new_log jsonb := coalesce(p_new_team->'subLog','[]'::jsonb);
  v_old_count integer;
  v_changes integer;
  v_appended integer;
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
     or jsonb_typeof(p_old_team->'bench') <> 'array' then
    return false;
  end if;

  select count(*) into v_old_count from jsonb_array_elements(v_old_log);

  select count(*) into v_changes
  from jsonb_array_elements(p_old_team->'starters') old_player
  where not exists (
    select 1
    from jsonb_array_elements(p_new_team->'starters') new_player
    where new_player->>'id' = old_player->>'id'
  );

  if v_changes = 0 then
    return v_new_log = v_old_log;
  end if;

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

  v_appended := 0;
  for v_entry in
    select value
    from jsonb_array_elements(v_new_log) with ordinality x(value,ord)
    where ord > v_old_count
  loop
    v_out_id := nullif(v_entry->>'out_id','');
    v_in_id := nullif(v_entry->>'in_id','');

    if v_out_id is null or v_in_id is null
       or coalesce((v_entry->>'minute')::integer,-1) <> p_minute
       or v_out_id = any(v_seen_out)
       or v_in_id = any(v_seen_in) then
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
$$;

create or replace function public.guard_match_substitution_log()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_team_key text;
  v_old_team jsonb;
  v_new_team jsonb;
  v_minute integer;
begin
  if old.match_state is null
     or new.match_state is null
     or coalesce(old.match_state->>'status','') <> 'live'
     or coalesce(new.match_state->>'status','') <> 'live'
     or old.match_state->'teams' is null
     or new.match_state->'teams' is null then
    return new;
  end if;

  v_minute := coalesce((new.match_state->>'minute')::integer,0);

  for v_team_key in select jsonb_object_keys(new.match_state->'teams')
  loop
    v_old_team := old.match_state->'teams'->v_team_key;
    v_new_team := new.match_state->'teams'->v_team_key;

    if v_old_team is not null
       and not public.match_substitution_log_is_valid(v_old_team,v_new_team,v_minute) then
      raise exception 'Histórico de substituições inválido: cada troca deve corresponder a um titular que saiu e um reserva que entrou.';
    end if;
  end loop;

  return new;
end;
$$;

drop trigger if exists trg_guard_match_substitution_log on public.rooms;
create trigger trg_guard_match_substitution_log
before update of match_state on public.rooms
for each row execute function public.guard_match_substitution_log();

revoke all on function public.match_substitution_log_is_valid(jsonb,jsonb,integer) from public, anon, authenticated;
revoke all on function public.guard_match_substitution_log() from public, anon, authenticated;
