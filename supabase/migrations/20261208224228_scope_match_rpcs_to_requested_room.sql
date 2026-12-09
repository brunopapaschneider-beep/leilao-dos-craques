drop function public.start_room_match(jsonb, boolean);
drop function public.advance_room_match(jsonb);
drop function public.set_room_match_ready(boolean);

CREATE OR REPLACE FUNCTION public.start_room_match(p_room_id uuid, p_state jsonb, p_best_of_three boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_part public.participants;
  v_room public.rooms;
  v_count integer;
  v_left_id text;
  v_right_id text;
  v_series jsonb;
  v_state jsonb;
  v_teams jsonb := '{}'::jsonb;
  v_input_team jsonb;
  v_team jsonb;
  v_starters jsonb;
  v_bench jsonb;
  v_participant public.participants;
begin
  if auth.uid() is null then raise exception 'Faça login para iniciar a partida.'; end if;
  select * into v_part from public.participants
   where user_id = auth.uid() and room_id=p_room_id limit 1;
  if not found or not v_part.is_host then raise exception 'Somente o organizador pode iniciar a partida.'; end if;

  select * into v_room from public.rooms where id = v_part.room_id for update;
  if not found then raise exception 'Sala não encontrada.'; end if;
  if v_room.match_state is not null and coalesce(v_room.match_state->>'status','') <> 'finished'
     then raise exception 'Já existe uma partida em andamento.'; end if;
  if coalesce((v_room.match_series->>'active')::boolean,false) and not coalesce(p_best_of_three,false) then
    raise exception 'A série melhor de três está em andamento. Inicie o próximo jogo da série.';
  end if;

  select count(*) into v_count from public.participants where room_id = v_room.id;
  if v_count <> 2 then raise exception 'São necessários dois participantes.'; end if;
  if exists (
    select 1 from public.participants p
    where p.room_id = v_room.id and not public.match_roster_is_valid(p.id)
  ) then
    raise exception 'Elenco inválido: são necessários 23 jogadores ativos e os mínimos posicionais exigidos.';
  end if;

  select id::text into v_left_id from public.participants where room_id=v_room.id order by created_at limit 1;
  select id::text into v_right_id from public.participants where room_id=v_room.id order by created_at desc limit 1;

  if p_state is null or jsonb_typeof(p_state) <> 'object'
     or coalesce(p_state->>'minute','') <> '0'
     or jsonb_typeof(p_state->'teams') <> 'object'
     or not ((p_state->'teams') ? v_left_id)
     or not ((p_state->'teams') ? v_right_id) then
    raise exception 'Configuração inicial da partida inválida.';
  end if;

  for v_participant in
    select * from public.participants where room_id=v_room.id order by created_at
  loop
    v_input_team := p_state->'teams'->v_participant.id::text;
    if jsonb_typeof(v_input_team->'starters') <> 'array'
       or jsonb_typeof(v_input_team->'bench') <> 'array'
       or jsonb_array_length(v_input_team->'starters') <> 11
       or jsonb_array_length(v_input_team->'bench') <> 12 then
      raise exception 'Cada equipe deve ter 11 titulares e 12 reservas.';
    end if;

    v_starters := public.match_players_from_roster(
      v_participant.id,
      (select coalesce(jsonb_agg(x.player->'id'),'[]'::jsonb)
       from jsonb_array_elements(v_input_team->'starters') x(player))
    );
    v_bench := public.match_players_from_roster(
      v_participant.id,
      (select coalesce(jsonb_agg(x.player->'id'),'[]'::jsonb)
       from jsonb_array_elements(v_input_team->'bench') x(player))
    );

    if (select count(distinct value #>> '{}')
        from jsonb_array_elements(v_starters || v_bench)) <> 23 then
      raise exception 'A equipe precisa utilizar os 23 jogadores do elenco, sem repetição.';
    end if;

    v_team := v_input_team;
    v_team := jsonb_set(v_team, '{starters}', v_starters, true);
    v_team := jsonb_set(v_team, '{bench}', v_bench, true);
    v_team := jsonb_set(v_team, '{participant}', to_jsonb(v_participant), true);
    v_teams := jsonb_set(v_teams, array[v_participant.id::text], v_team, true);
  end loop;

  if p_best_of_three then
    if coalesce((v_room.match_series->>'active')::boolean,false) then
      v_series := v_room.match_series;
    else
      v_series := jsonb_build_object(
        'id', gen_random_uuid()::text,
        'active', true,
        'game', 1,
        'wins', jsonb_build_object(v_left_id,0,v_right_id,0),
        'participants', jsonb_build_array(v_left_id,v_right_id)
      );
    end if;
  else
    v_series := null;
  end if;

  v_state := jsonb_set(p_state, '{teams}', v_teams, true);
  v_state := jsonb_set(v_state, '{series}', coalesce(v_series,'null'::jsonb), true);
  v_state := jsonb_set(v_state, '{ready}', jsonb_build_object(v_left_id,false,v_right_id,false), true);
  v_state := jsonb_set(v_state, '{score}', jsonb_build_object(v_left_id,0,v_right_id,0), true);
  v_state := jsonb_set(v_state, '{events}', '[]'::jsonb, true);
  v_state := jsonb_set(v_state, '{paused}', 'true'::jsonb, true);
  v_state := jsonb_set(v_state, '{status}', '"live"'::jsonb, true);

  update public.rooms set match_state=v_state,match_result=null,match_series=v_series
   where id=v_room.id;
  return v_state;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.advance_room_match(p_room_id uuid, p_state jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_part public.participants;
  v_room public.rooms;
  v_old jsonb;
  v_new_minute integer;
  v_left_id text;
  v_right_id text;
  v_left_name text;
  v_right_name text;
  v_left_team jsonb;
  v_right_team jsonb;
  v_teams jsonb;
  v_left_starters jsonb;
  v_right_starters jsonb;
  v_left_strength numeric;
  v_right_strength numeric;
  v_left_avg numeric;
  v_right_avg numeric;
  v_left_lambda numeric;
  v_right_lambda numeric;
  v_left_goals integer := 0;
  v_right_goals integer := 0;
  v_score jsonb;
  v_events jsonb;
  v_names text[];
  v_player text;
  v_event_minute integer;
  v_i integer;
  v_next_state jsonb;
  v_result jsonb;
  v_history jsonb;
  v_series jsonb;
  v_wins jsonb;
  v_winner text;
  v_winner_id text;
  v_game integer;
begin
  if auth.uid() is null then raise exception 'Faça login para avançar a partida.'; end if;
  select * into v_part from public.participants
   where user_id=auth.uid() and room_id=p_room_id limit 1;
  if not found or not v_part.is_host then raise exception 'Somente o organizador pode avançar a partida.'; end if;

  select * into v_room from public.rooms where id=v_part.room_id for update;
  v_old:=v_room.match_state;
  if v_old is null or coalesce(v_old->>'status','')<>'live'
     or coalesce((v_old->>'paused')::boolean,false) is not true then
    raise exception 'A partida não está em uma pausa válida.'; end if;

  select id::text,display_name into v_left_id,v_left_name
    from public.participants where room_id=v_part.room_id order by created_at limit 1;
  select id::text,display_name into v_right_id,v_right_name
    from public.participants where room_id=v_part.room_id order by created_at desc limit 1;

  if coalesce((v_old->'ready'->>v_left_id)::boolean,false) is not true
     or coalesce((v_old->'ready'->>v_right_id)::boolean,false) is not true then
    raise exception 'Os dois participantes precisam confirmar PRONTO antes de avançar.'; end if;

  v_new_minute:=coalesce((v_old->>'minute')::integer,0)+15;
  if coalesce((p_state->>'minute')::integer,-1)<>v_new_minute then
    raise exception 'A partida deve avançar exatamente 15 minutos.'; end if;
  if v_new_minute>90 then raise exception 'A partida já chegou ao fim.'; end if;

  v_left_team:=v_old->'teams'->v_left_id;
  v_right_team:=v_old->'teams'->v_right_id;
  if v_left_team is null or v_right_team is null then raise exception 'Escalações não encontradas.'; end if;

  v_left_strength:=public.match_team_strength(v_left_team);
  v_right_strength:=public.match_team_strength(v_right_team);
  select coalesce(avg(coalesce((x.player->>'rating')::numeric,75)),75)
    into v_left_avg from jsonb_array_elements(v_left_team->'starters') as x(player);
  select coalesce(avg(coalesce((x.player->>'rating')::numeric,75)),75)
    into v_right_avg from jsonb_array_elements(v_right_team->'starters') as x(player);
  v_left_lambda:=greatest(0.07,least(0.72,0.23+(v_left_strength-v_right_avg)/115));
  v_right_lambda:=greatest(0.07,least(0.72,0.23+(v_right_strength-v_left_avg)/115));

  for v_i in 1..3 loop
    if random()<v_left_lambda then v_left_goals:=v_left_goals+1; end if;
    if random()<v_right_lambda then v_right_goals:=v_right_goals+1; end if;
  end loop;

  v_events:=coalesce(v_old->'events','[]'::jsonb);
  select array_agg(coalesce(x.player->>'player_name','Gol'))
    into v_names from jsonb_array_elements(v_left_team->'starters') as x(player)
   where x.player->>'position' in ('Atacante','Meio-campo','Volante');
  if coalesce(array_length(v_names,1),0)=0 then v_names:=array['Gol']; end if;
  for v_i in 1..v_left_goals loop
    v_player:=v_names[1+floor(random()*array_length(v_names,1))::integer];
    v_event_minute:=coalesce((v_old->>'minute')::integer,0)+1+floor(random()*15)::integer;
    v_events:=v_events||jsonb_build_array(jsonb_build_object('team',v_left_name,'participant_id',v_left_id,'player',v_player,'minute',v_event_minute,'type','goal'));
  end loop;

  select array_agg(coalesce(x.player->>'player_name','Gol'))
    into v_names from jsonb_array_elements(v_right_team->'starters') as x(player)
   where x.player->>'position' in ('Atacante','Meio-campo','Volante');
  if coalesce(array_length(v_names,1),0)=0 then v_names:=array['Gol']; end if;
  for v_i in 1..v_right_goals loop
    v_player:=v_names[1+floor(random()*array_length(v_names,1))::integer];
    v_event_minute:=coalesce((v_old->>'minute')::integer,0)+1+floor(random()*15)::integer;
    v_events:=v_events||jsonb_build_array(jsonb_build_object('team',v_right_name,'participant_id',v_right_id,'player',v_player,'minute',v_event_minute,'type','goal'));
  end loop;

  select coalesce(jsonb_agg(jsonb_set(x.player,'{fatigue}',to_jsonb(least(100,coalesce((x.player->>'fatigue')::numeric,0)+9)),true)),'[]'::jsonb)
    into v_left_starters from jsonb_array_elements(v_left_team->'starters') as x(player);
  select coalesce(jsonb_agg(jsonb_set(x.player,'{fatigue}',to_jsonb(least(100,coalesce((x.player->>'fatigue')::numeric,0)+9)),true)),'[]'::jsonb)
    into v_right_starters from jsonb_array_elements(v_right_team->'starters') as x(player);
  v_left_team:=jsonb_set(v_left_team,'{starters}',v_left_starters,true);
  v_right_team:=jsonb_set(v_right_team,'{starters}',v_right_starters,true);
  v_teams:=jsonb_set(jsonb_set(v_old->'teams',array[v_left_id],v_left_team,true),array[v_right_id],v_right_team,true);

  v_score:=coalesce(v_old->'score','{}'::jsonb);
  v_score:=jsonb_set(v_score,array[v_left_id],to_jsonb(coalesce((v_score->>v_left_id)::integer,0)+v_left_goals),true);
  v_score:=jsonb_set(v_score,array[v_right_id],to_jsonb(coalesce((v_score->>v_right_id)::integer,0)+v_right_goals),true);

  select coalesce(jsonb_agg(e.event order by (e.event->>'minute')::integer, e.ord),'[]'::jsonb)
    into v_events
  from jsonb_array_elements(v_events) with ordinality e(event,ord);

  v_next_state:=jsonb_set(v_old,'{teams}',v_teams,true);
  v_next_state:=jsonb_set(v_next_state,'{score}',v_score,true);
  v_next_state:=jsonb_set(v_next_state,'{events}',v_events,true);
  v_next_state:=jsonb_set(v_next_state,'{minute}',to_jsonb(v_new_minute),true);
  v_next_state:=jsonb_set(v_next_state,'{status}',to_jsonb(case when v_new_minute=90 then 'finished' else 'live' end),true);
  v_next_state:=jsonb_set(v_next_state,'{ready}',jsonb_build_object(v_left_id,false,v_right_id,false),true);

  if v_new_minute=90 then
    v_winner_id:=case when coalesce((v_score->>v_left_id)::integer,0)=coalesce((v_score->>v_right_id)::integer,0) then null
      when (v_score->>v_left_id)::integer>(v_score->>v_right_id)::integer then v_left_id else v_right_id end;
    v_winner:=case when v_winner_id is null then 'Empate' when v_winner_id=v_left_id then v_left_name else v_right_name end;
    v_series:=v_room.match_series;
    v_result:=jsonb_build_object(
      'match_id',v_old->>'match_id','played_at',now(),'teams',v_teams,
      'home',jsonb_build_object('goals',(v_score->>v_left_id)::integer,'avg',round(v_left_avg),'strength',round(v_left_strength)),
      'away',jsonb_build_object('goals',(v_score->>v_right_id)::integer,'avg',round(v_right_avg),'strength',round(v_right_strength)),
      'events',v_events,'winner',v_winner,'winner_id',v_winner_id,
      'series_id',case when coalesce((v_series->>'active')::boolean,false) then v_series->>'id' else null end
    );
    v_next_state:=jsonb_set(v_next_state,'{result}',v_result,true);
    v_next_state:=jsonb_set(v_next_state,'{series}',coalesce(v_series,'null'::jsonb),true);
    v_history:=coalesce(v_room.match_history,'[]'::jsonb)||jsonb_build_array(v_result);

    if coalesce((v_series->>'active')::boolean,false) then
      v_wins:=coalesce(v_series->'wins','{}'::jsonb);
      if v_winner_id is not null then
        v_wins:=jsonb_set(v_wins,array[v_winner_id],to_jsonb(coalesce((v_wins->>v_winner_id)::integer,0)+1),true);
      end if;
      v_game:=coalesce((v_series->>'game')::integer,1)+1;
      v_series:=jsonb_set(jsonb_set(v_series,'{wins}',v_wins,true),'{game}',to_jsonb(v_game),true);
      if coalesce((v_wins->>(v_series->'participants'->>0))::integer,0)>=2
         or coalesce((v_wins->>(v_series->'participants'->>1))::integer,0)>=2
         or v_game>3 then
        v_series:=jsonb_set(v_series,'{active}','false'::jsonb,true);
      end if;
    end if;
    v_next_state:=jsonb_set(v_next_state,'{series}',coalesce(v_series,'null'::jsonb),true);
    update public.rooms set match_state=v_next_state,match_result=v_result,match_history=v_history,match_series=v_series where id=v_room.id;
    return v_next_state;
  end if;

  update public.rooms set match_state=v_next_state where id=v_room.id;
  return v_next_state;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.set_room_match_ready(p_room_id uuid, p_ready boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_part public.participants;
  v_room public.rooms;
  v_state jsonb;
begin
  if auth.uid() is null then raise exception 'Faça login para confirmar presença.'; end if;
  select * into v_part from public.participants where user_id=auth.uid() and room_id=p_room_id limit 1;
  if not found then raise exception 'Participante não encontrado.'; end if;
  select * into v_room from public.rooms where id=v_part.room_id for update;
  v_state := v_room.match_state;
  if v_state is null or coalesce(v_state->>'status','') <> 'live'
     or coalesce((v_state->>'paused')::boolean,false) is not true then
    raise exception 'A confirmação só pode ser feita durante uma pausa.';
  end if;
  v_state := jsonb_set(v_state,array['ready',v_part.id::text],to_jsonb(p_ready),true);
  update public.rooms set match_state=v_state where id=v_room.id;
  return v_state;
end;
$function$
;
