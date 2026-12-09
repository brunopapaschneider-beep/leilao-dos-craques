CREATE OR REPLACE FUNCTION public.update_room_match_team(p_team_id uuid, p_team jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_part public.participants;
  v_room public.rooms;
  v_state jsonb;
  v_old_team jsonb;
  v_new_team jsonb;
  v_starters jsonb;
  v_bench jsonb;
  v_start_ids jsonb;
  v_bench_ids jsonb;
  v_all_ids jsonb;
  v_subs integer;
  v_windows integer;
  v_changes integer;
  v_old_subs integer;
  v_old_windows integer;
  v_expected_windows integer;
  v_old_last_minute integer;
  v_current_minute integer;
  v_old_log jsonb;
  v_new_log jsonb;
begin
  if auth.uid() is null then raise exception 'Faça login para alterar sua equipe.'; end if;
  select * into v_part from public.participants
   where user_id=auth.uid() and id=p_team_id limit 1;
  if not found then raise exception 'Participante não encontrado.'; end if;
  if v_part.id <> p_team_id then raise exception 'Você só pode alterar o próprio time.'; end if;
  if p_team is null or jsonb_typeof(p_team) <> 'object' then
    raise exception 'Equipe inválida.';
  end if;

  select * into v_room from public.rooms where id=v_part.room_id for update;
  v_state := v_room.match_state;
  if v_state is null or coalesce((v_state->>'paused')::boolean,false) is not true
     or coalesce(v_state->>'status','') <> 'live' then
    raise exception 'As alterações só podem ser feitas nas pausas da partida.';
  end if;

  v_old_team := v_state->'teams'->p_team_id::text;
  if v_old_team is null then raise exception 'Equipe da partida não encontrada.'; end if;
  if jsonb_typeof(p_team->'starters') <> 'array'
     or jsonb_typeof(p_team->'bench') <> 'array'
     or jsonb_array_length(p_team->'starters') <> 11
     or jsonb_array_length(p_team->'bench') <> 12 then
    raise exception 'A equipe deve manter 11 titulares e 12 reservas.';
  end if;

  v_start_ids := (select coalesce(jsonb_agg(x.player->'id'),'[]'::jsonb)
    from jsonb_array_elements(p_team->'starters') x(player));
  v_bench_ids := (select coalesce(jsonb_agg(x.player->'id'),'[]'::jsonb)
    from jsonb_array_elements(p_team->'bench') x(player));
  v_all_ids := v_start_ids || v_bench_ids;
  if (select count(distinct value #>> '{}') from jsonb_array_elements(v_all_ids)) <> 23
     or (select count(*) from jsonb_array_elements(v_all_ids)) <> 23 then
    raise exception 'A escalação contém jogadores repetidos ou ausentes.';
  end if;

  select count(*) into v_changes
  from jsonb_array_elements(coalesce(v_old_team->'starters','[]'::jsonb)) oldp
  where not exists (
    select 1 from jsonb_array_elements(p_team->'starters') newp
    where newp->'id'=oldp->'id'
  );

  v_old_subs := coalesce((v_old_team->>'substitutions')::integer,0);
  v_old_windows := coalesce((v_old_team->>'subWindows')::integer,0);
  v_subs := coalesce((p_team->>'substitutions')::integer,-1);
  v_windows := coalesce((p_team->>'subWindows')::integer,-1);
  v_current_minute := coalesce((v_state->>'minute')::integer,0);
  v_old_last_minute := nullif(v_old_team->>'lastSubMinute','')::integer;

  if v_subs <> v_old_subs + v_changes or v_subs > 5 then
    raise exception 'O número de substituições não corresponde às trocas realizadas.';
  end if;

  v_expected_windows := v_old_windows;
  if v_changes > 0 and v_current_minute <> 45
     and v_old_last_minute is distinct from v_current_minute then
    v_expected_windows := v_expected_windows + 1;
  end if;
  if v_windows <> v_expected_windows or v_windows > 3 then
    raise exception 'O número de janelas de substituição é inválido.';
  end if;

  if v_changes > 0 then
    if nullif(p_team->>'lastSubMinute','')::integer is distinct from v_current_minute then
      raise exception 'Minuto da substituição inválido.';
    end if;
  elsif p_team->'lastSubMinute' is distinct from v_old_team->'lastSubMinute' then
    raise exception 'O minuto da última substituição não pode ser alterado sem uma troca.';
  end if;

  v_old_log := coalesce(v_old_team->'subLog','[]'::jsonb);
  v_new_log := coalesce(p_team->'subLog','[]'::jsonb);
  if jsonb_typeof(v_new_log) <> 'array'
     or jsonb_array_length(v_new_log) <> jsonb_array_length(v_old_log) + v_changes
     or (select coalesce(jsonb_agg(value),'[]'::jsonb)
         from jsonb_array_elements(v_new_log) with ordinality x(value,ord)
         where ord <= jsonb_array_length(v_old_log)) <> v_old_log then
    raise exception 'O histórico de substituições não corresponde às alterações.';
  end if;

  v_starters := public.match_players_from_roster(p_team_id, v_start_ids, v_old_team);
  v_bench := public.match_players_from_roster(p_team_id, v_bench_ids, v_old_team);

  v_new_team := v_old_team;
  v_new_team := jsonb_set(v_new_team, '{starters}', v_starters, true);
  v_new_team := jsonb_set(v_new_team, '{bench}', v_bench, true);
  v_new_team := jsonb_set(v_new_team, '{substitutions}', to_jsonb(v_subs), true);
  v_new_team := jsonb_set(v_new_team, '{subWindows}', to_jsonb(v_windows), true);
  v_new_team := jsonb_set(v_new_team, '{lastSubMinute}', coalesce(p_team->'lastSubMinute','null'::jsonb), true);
  v_new_team := jsonb_set(v_new_team, '{subLog}', v_new_log, true);

  if p_team ? 'tactic' then
    if p_team->>'tactic' not in ('equilibrado','ofensivo','defensivo','contra','posse') then
      raise exception 'Estratégia tática inválida.';
    end if;
    v_new_team := jsonb_set(v_new_team, '{tactic}', p_team->'tactic', true);
  end if;
  if p_team ? 'formation' then
    if p_team->>'formation' not in ('4-4-2','4-3-3','3-5-2','4-2-3-1') then
      raise exception 'Formação tática inválida.';
    end if;
    v_new_team := jsonb_set(v_new_team, '{formation}', p_team->'formation', true);
  end if;

  v_state := jsonb_set(v_state, array['teams',p_team_id::text], v_new_team, true);
  v_state := jsonb_set(v_state, array['ready',p_team_id::text], 'false'::jsonb, true);
  update public.rooms set match_state=v_state where id=v_room.id;
  return v_state;
end;
$function$
;