begin;

create or replace function public.start_championship_fixture_v2(
  p_fixture_id uuid,p_state jsonb,p_best_of_three boolean default false
)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_fixture public.championship_fixtures_v2;
  v_left_id text;
  v_right_id text;
  v_series jsonb;
  v_history jsonb;
  v_left_roster integer;
  v_right_roster integer;
  v_left_team jsonb;
  v_right_team jsonb;
  v_teams jsonb;
  v_state jsonb;
begin
  if auth.uid() is null then raise exception 'Faça login para iniciar a partida.'; end if;
  select * into v_fixture from public.championship_fixtures_v2 where id=p_fixture_id for update;
  if not found then raise exception 'Confronto não encontrado.'; end if;
  if not exists (select 1 from public.championship_members_v2 m
    where m.championship_id=v_fixture.championship_id and m.user_id=auth.uid() and m.role='organizer') then
    raise exception 'Somente o organizador do campeonato pode iniciar a partida.';
  end if;
  if v_fixture.status not in ('pending','ready','finished') then
    raise exception 'O confronto já está em andamento.';
  end if;
  select p.id::text into v_left_id from public.championship_entries_v2 e
    join public.participants p on p.id=e.participant_id where e.id=v_fixture.home_entry_id;
  select p.id::text into v_right_id from public.championship_entries_v2 e
    join public.participants p on p.id=e.participant_id where e.id=v_fixture.away_entry_id;
  if v_left_id is null or v_right_id is null then
    raise exception 'Os dois participantes do confronto precisam estar ativos.';
  end if;
  select count(*) into v_left_roster from public.roster
    where participant_id=v_left_id::uuid and coalesce(roster_status,'active')='active';
  select count(*) into v_right_roster from public.roster
    where participant_id=v_right_id::uuid and coalesce(roster_status,'active')='active';
  if v_left_roster<>23 or v_right_roster<>23 then
    raise exception 'Os dois elencos precisam estar completos com 23 jogadores ativos.';
  end if;
  if p_state is null or jsonb_typeof(p_state)<>'object'
    or coalesce(p_state->>'minute','')<>'0'
    or jsonb_typeof(p_state->'teams')<>'object'
    or not ((p_state->'teams') ? v_left_id)
    or not ((p_state->'teams') ? v_right_id) then
    raise exception 'Configuração inicial da partida inválida.';
  end if;
  if not public.match_fixture_team_is_valid(p_state->'teams'->v_left_id,v_left_id::uuid)
    or not public.match_fixture_team_is_valid(p_state->'teams'->v_right_id,v_right_id::uuid) then
    raise exception 'Escalação inválida: confira os 23 atletas e a composição dos titulares.';
  end if;

  -- O servidor zera fadiga e limites de substituição; valores enviados pelo cliente não iniciam a partida.
  select jsonb_set(
           jsonb_set(
             jsonb_set(
               jsonb_set(
                 jsonb_set(p_state->'teams'->v_left_id,'{starters}',
                   coalesce((select jsonb_agg(jsonb_set(x.player,'{fatigue}','0'::jsonb,true))
                     from jsonb_array_elements(p_state->'teams'->v_left_id->'starters') x(player)),'[]'::jsonb),true),
                 '{bench}',
                   coalesce((select jsonb_agg(jsonb_set(x.player,'{fatigue}','0'::jsonb,true))
                     from jsonb_array_elements(p_state->'teams'->v_left_id->'bench') x(player)),'[]'::jsonb),true),
               '{substitutions}','0'::jsonb,true),
             '{subWindows}','0'::jsonb,true),
           '{lastSubMinute}','null'::jsonb,true)
    into v_left_team;
  v_left_team:=jsonb_set(v_left_team,'{subLog}','[]'::jsonb,true);

  select jsonb_set(
           jsonb_set(
             jsonb_set(
               jsonb_set(
                 jsonb_set(p_state->'teams'->v_right_id,'{starters}',
                   coalesce((select jsonb_agg(jsonb_set(x.player,'{fatigue}','0'::jsonb,true))
                     from jsonb_array_elements(p_state->'teams'->v_right_id->'starters') x(player)),'[]'::jsonb),true),
                 '{bench}',
                   coalesce((select jsonb_agg(jsonb_set(x.player,'{fatigue}','0'::jsonb,true))
                     from jsonb_array_elements(p_state->'teams'->v_right_id->'bench') x(player)),'[]'::jsonb),true),
               '{substitutions}','0'::jsonb,true),
             '{subWindows}','0'::jsonb,true),
           '{lastSubMinute}','null'::jsonb,true)
    into v_right_team;
  v_right_team:=jsonb_set(v_right_team,'{subLog}','[]'::jsonb,true);
  v_teams:=jsonb_build_object(v_left_id,v_left_team,v_right_id,v_right_team);

  v_history:=coalesce(v_fixture.match_history,'[]'::jsonb);
  if p_best_of_three then
    if coalesce((v_fixture.match_series->>'active')::boolean,false) then
      v_series:=v_fixture.match_series;
    else
      if v_fixture.match_series is not null then
        raise exception 'A série já foi encerrada. Não é permitido reiniciar o confronto.';
      end if;
      v_series:=jsonb_build_object('id',gen_random_uuid()::text,'active',true,'game',1,
        'wins',jsonb_build_object(v_left_id,0,v_right_id,0),
        'participants',jsonb_build_array(v_left_id,v_right_id));
    end if;
  else
    if v_fixture.match_history <> '[]'::jsonb then
      raise exception 'O confronto já possui histórico e não pode ser reiniciado como partida única.';
    end if;
    v_series:=null;
  end if;

  v_state:=jsonb_build_object(
    'match_id',gen_random_uuid()::text,
    'status','live',
    'minute',0,
    'paused',true,
    'teams',v_teams,
    'score',jsonb_build_object(v_left_id,0,v_right_id,0),
    'events','[]'::jsonb,
    'result',null,
    'series',coalesce(v_series,'null'::jsonb),
    'ready',jsonb_build_object(v_left_id,false,v_right_id,false)
  );

  update public.championship_fixtures_v2
   set match_state=v_state,match_history=v_history,match_series=v_series,status='live',
       started_at=coalesce(started_at,now()),finished_at=null,home_score=null,away_score=null
   where id=p_fixture_id;
  return v_state;
end;
$$;

revoke all on function public.start_championship_fixture_v2(uuid,jsonb,boolean) from public,anon;
grant execute on function public.start_championship_fixture_v2(uuid,jsonb,boolean) to authenticated;
notify pgrst,'reload schema';
commit;
