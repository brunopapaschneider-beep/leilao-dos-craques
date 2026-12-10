begin;
create or replace function public.advance_championship_fixture_v2(p_fixture_id uuid, p_state jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_part public.participants;
  v_fixture public.championship_fixtures_v2;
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
  select * into v_fixture from public.championship_fixtures_v2 where id=p_fixture_id for update;
  if not found then raise exception 'Confronto não encontrado.'; end if;
  if not exists (select 1 from public.championship_members_v2 m
    where m.championship_id=v_fixture.championship_id
      and m.user_id=auth.uid() and m.role='organizer') then
    raise exception 'Somente o organizador pode avançar a partida.';
  end if;
  v_old:=v_fixture.match_state;
  if v_old is null or coalesce(v_old->>'status','')<>'live'
     or coalesce((v_old->>'paused')::boolean,false) is not true then
    raise exception 'A partida não está em uma pausa válida.';
  end if;

  select p.id::text,coalesce(e.club_name_snapshot,e.display_name_snapshot)
    into v_left_id,v_left_name
  from public.championship_entries_v2 e join public.participants p on p.id=e.participant_id
  where e.id=v_fixture.home_entry_id;
  select p.id::text,coalesce(e.club_name_snapshot,e.display_name_snapshot)
    into v_right_id,v_right_name
  from public.championship_entries_v2 e join public.participants p on p.id=e.participant_id
  where e.id=v_fixture.away_entry_id;

  if coalesce((v_old->'ready'->>v_left_id)::boolean,false) is not true
     or coalesce((v_old->'ready'->>v_right_id)::boolean,false) is not true then
    raise exception 'Os dois participantes precisam confirmar PRONTO antes de avançar.';
  end if;

  v_new_minute:=coalesce((v_old->>'minute')::integer,0)+15;
  if coalesce((p_state->>'minute')::integer,-1)<>v_new_minute then
    raise exception 'A partida deve avançar exatamente 15 minutos.';
  end if;
  if v_new_minute>90 then raise exception 'A partida já chegou ao fim.'; end if;

  v_left_team:=v_old->'teams'->v_left_id;
  v_right_team:=v_old->'teams'->v_right_id;
  if v_left_team is null or v_right_team is null then raise exception 'Escalações não encontradas.'; end if;

  -- O servidor calcula o desempenho e sorteia os gols uma única vez por bloco.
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
    v_series:=v_fixture.match_series;
    v_result:=jsonb_build_object(
      'match_id',v_old->>'match_id','played_at',now(),'teams',v_teams,
      'home',jsonb_build_object('goals',(v_score->>v_left_id)::integer,'avg',round(v_left_avg),'strength',round(v_left_strength)),
      'away',jsonb_build_object('goals',(v_score->>v_right_id)::integer,'avg',round(v_right_avg),'strength',round(v_right_strength)),
      'events',v_events,'winner',v_winner,'winner_id',v_winner_id,
      'series_id',case when coalesce((v_series->>'active')::boolean,false) then v_series->>'id' else null end,
      'game_number',case when coalesce((v_series->>'active')::boolean,false) then coalesce((v_series->>'game')::integer,1) else 1 end
    );
    v_history:=coalesce(v_fixture.match_history,'[]'::jsonb)||jsonb_build_array(v_result);

    if coalesce((v_series->>'active')::boolean,false) then
      v_wins:=coalesce(v_series->'wins','{}'::jsonb);
      if v_winner_id is not null then
        v_wins:=jsonb_set(v_wins,array[v_winner_id],to_jsonb(coalesce((v_wins->>v_winner_id)::integer,0)+1),true);
      end if;
      v_game:=coalesce((v_series->>'game')::integer,1);
      v_series:=jsonb_set(jsonb_set(v_series,'{wins}',v_wins,true),'{games_played}',to_jsonb(v_game),true);
      if coalesce((v_wins->>(v_series->'participants'->>0))::integer,0)>=2
         or coalesce((v_wins->>(v_series->'participants'->>1))::integer,0)>=2
         or v_game>=3 then
        v_series:=jsonb_set(v_series,'{active}','false'::jsonb,true);
        v_series:=jsonb_set(v_series,'{game}',to_jsonb(v_game),true);
      else
        v_series:=jsonb_set(v_series,'{game}',to_jsonb(v_game+1),true);
      end if;
      v_result:=jsonb_set(v_result,'{series_wins}',v_wins,true);
      v_history:=jsonb_set(v_history,array[(jsonb_array_length(v_history)-1)::text],v_result,true);
    end if;

    v_next_state:=jsonb_set(v_next_state,'{result}',v_result,true);
    v_next_state:=jsonb_set(v_next_state,'{series}',coalesce(v_series,'null'::jsonb),true);
    if coalesce((v_series->>'active')::boolean,false) then
      update public.championship_fixtures_v2
       set match_state=v_next_state,match_history=v_history,match_series=v_series,
           status='ready',home_score=null,away_score=null,finished_at=null
       where id=v_fixture.id;
    else
      update public.championship_fixtures_v2
       set match_state=v_next_state,match_history=v_history,match_series=v_series,
           status='finished',
           home_score=case when v_series is null then (v_score->>v_left_id)::integer
             else coalesce((select sum((h.item->'home'->>'goals')::integer)
               from jsonb_array_elements(v_history) h(item)
               where h.item->>'series_id'=v_series->>'id'),0) end,
           away_score=case when v_series is null then (v_score->>v_right_id)::integer
             else coalesce((select sum((h.item->'away'->>'goals')::integer)
               from jsonb_array_elements(v_history) h(item)
               where h.item->>'series_id'=v_series->>'id'),0) end,
           finished_at=now()
       where id=v_fixture.id;
    end if;
    return v_next_state;
  end if;

  update public.championship_fixtures_v2 set match_state=v_next_state,status='live' where id=v_fixture.id;
  return v_next_state;
end;
$$;
revoke all on function public.advance_championship_fixture_v2(uuid,jsonb) from public,anon;
grant execute on function public.advance_championship_fixture_v2(uuid,jsonb) to authenticated;
notify pgrst,'reload schema';
commit;