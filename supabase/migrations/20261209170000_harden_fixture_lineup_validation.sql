begin;
create or replace function public.match_fixture_team_is_valid(p_team jsonb,p_participant_id uuid)
returns boolean language plpgsql security definer set search_path=public as $$
declare v_starters integer; v_bench integer; v_unique integer; v_roster integer; v_owned integer;
begin
  if p_team is null or jsonb_typeof(p_team)<>'object'
    or jsonb_typeof(p_team->'starters')<>'array'
    or jsonb_typeof(p_team->'bench')<>'array' then return false; end if;
  select count(*),count(distinct x.value->>'id')
    into v_starters,v_unique from jsonb_array_elements(p_team->'starters') x(value);
  if v_starters<>11 or v_unique<>11 or not public.match_starting_xi_is_valid(p_team->'starters') then return false; end if;
  select count(*) into v_bench from jsonb_array_elements(p_team->'bench');
  if v_bench<>12 then return false; end if;
  select count(*) into v_unique from (
    select value->>'id' id from jsonb_array_elements(p_team->'starters')
    union all
    select value->>'id' id from jsonb_array_elements(p_team->'bench')
  ) ids where id is not null;
  if v_unique<>23 or (
    select count(distinct id) from (
      select value->>'id' id from jsonb_array_elements(p_team->'starters')
      union all
      select value->>'id' id from jsonb_array_elements(p_team->'bench')
    ) ids
  )<>23 then return false; end if;
  select count(*) into v_roster from public.roster
   where participant_id=p_participant_id and coalesce(roster_status,'active')='active';
  if v_roster<>23 then return false; end if;
  select count(*) into v_owned from public.roster r
  where r.participant_id=p_participant_id and coalesce(r.roster_status,'active')='active'
    and r.id::text in (
      select value->>'id' from jsonb_array_elements(p_team->'starters')
      union
      select value->>'id' from jsonb_array_elements(p_team->'bench')
    );
  return v_owned=23;
end;
$$;


create or replace function public.start_championship_fixture(
  p_fixture_id uuid,p_state jsonb,p_best_of_three boolean default false
)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_fixture public.championship_fixtures;
  v_part public.participants;
  v_left_id text;
  v_right_id text;
  v_series jsonb;
  v_left_wins integer;
  v_right_wins integer;
  v_history jsonb;
  v_left_roster integer;
  v_right_roster integer;
begin
  if auth.uid() is null then raise exception 'Faça login para iniciar a partida.'; end if;
  select * into v_fixture from public.championship_fixtures where id=p_fixture_id for update;
  if not found then raise exception 'Confronto não encontrado.'; end if;
  select p.* into v_part
  from public.participants p join public.championships c on c.room_id=p.room_id
  where c.id=v_fixture.championship_id and p.user_id=auth.uid() and p.is_host limit 1;
  if not found then raise exception 'Somente o organizador pode iniciar a partida.'; end if;
  if v_fixture.status not in ('pending','ready','finished') then
    raise exception 'O confronto já está em andamento.';
  end if;

  select p.id::text into v_left_id
  from public.championship_entries e join public.participants p on p.id=e.participant_id
  where e.id=v_fixture.home_entry_id;
  select p.id::text into v_right_id
  from public.championship_entries e join public.participants p on p.id=e.participant_id
  where e.id=v_fixture.away_entry_id;

  select count(*) into v_left_roster from public.roster where participant_id=v_left_id::uuid and coalesce(roster_status,'active')='active';
  select count(*) into v_right_roster from public.roster where participant_id=v_right_id::uuid and coalesce(roster_status,'active')='active';
  if v_left_roster<>23 or v_right_roster<>23 then
    raise exception 'Os dois elencos precisam estar completos com 23 jogadores ativos.';
  end if;
  if not public.match_fixture_team_is_valid(p_state->'teams'->v_left_id,v_left_id::uuid)
     or not public.match_fixture_team_is_valid(p_state->'teams'->v_right_id,v_right_id::uuid) then
    raise exception 'Escalação inválida: confira os 23 atletas e a composição dos 11 titulares.';
  end if;
  if p_state is null or jsonb_typeof(p_state)<>'object'
    or coalesce(p_state->>'minute','')<>'0'
    or jsonb_typeof(p_state->'teams')<>'object'
    or not ((p_state->'teams') ? v_left_id)
    or not ((p_state->'teams') ? v_right_id) then
    raise exception 'Configuração inicial da partida inválida.';
  end if;

  v_history:=coalesce(v_fixture.match_history,'[]'::jsonb);
  if p_best_of_three then
    if coalesce((v_fixture.match_series->>'active')::boolean,false) then
      v_series:=v_fixture.match_series;
    else
      select count(*) into v_left_wins from jsonb_array_elements(v_history) h(item) where h.item->>'winner_id'=v_left_id;
      select count(*) into v_right_wins from jsonb_array_elements(v_history) h(item) where h.item->>'winner_id'=v_right_id;
      if v_left_wins<1 or v_right_wins<1 then
        raise exception 'A melhor de três exige ao menos uma vitória de cada equipe antes de iniciar.';
      end if;
      v_series:=jsonb_build_object('id',gen_random_uuid()::text,'active',true,'game',1,
        'wins',jsonb_build_object(v_left_id,0,v_right_id,0),
        'participants',jsonb_build_array(v_left_id,v_right_id));
    end if;
  else
    v_series:=null;
  end if;

  update public.championship_fixtures
  set match_state=jsonb_set(jsonb_set(p_state,'{series}',coalesce(v_series,'null'::jsonb),true),
       '{ready}',jsonb_build_object(v_left_id,false,v_right_id,false),true),
      match_history=coalesce(match_history,'[]'::jsonb),match_series=v_series,
      status='live',started_at=coalesce(started_at,now()),finished_at=null,
      home_score=null,away_score=null
  where id=p_fixture_id;

  return jsonb_set(jsonb_set(p_state,'{series}',coalesce(v_series,'null'::jsonb),true),
       '{ready}',jsonb_build_object(v_left_id,false,v_right_id,false),true);
end;
$$;
create or replace function public.update_championship_fixture_team(p_fixture_id uuid,p_team_id uuid,p_team jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_fixture public.championship_fixtures; v_part public.participants; v_state jsonb;
begin
  if auth.uid() is null then raise exception 'Faça login para alterar sua equipe.'; end if;
  select * into v_fixture from public.championship_fixtures where id=p_fixture_id for update;
  if not found then raise exception 'Confronto não encontrado.'; end if;
  select * into v_part from public.participants
   where id=p_team_id and user_id=auth.uid();
  if not found then raise exception 'Você só pode alterar o próprio time.'; end if;
  if not exists (
    select 1 from public.championship_entries e
    where e.championship_id=v_fixture.championship_id and e.participant_id=v_part.id and e.status='active'
      and e.id in (v_fixture.home_entry_id,v_fixture.away_entry_id)
  ) then raise exception 'Sua equipe não participa deste confronto.'; end if;
  if p_team is null or jsonb_typeof(p_team)<>'object'
    or jsonb_typeof(p_team->'starters') is distinct from 'array'
    or jsonb_typeof(p_team->'bench') is distinct from 'array'
    or jsonb_array_length(p_team->'starters')<>11
    or coalesce((p_team->>'substitutions')::integer,0) not between 0 and 5
    or coalesce((p_team->>'subWindows')::integer,0) not between 0 and 3 then
    raise exception 'Escalação ou limite de substituições inválido.';
  end if;
  if not public.match_fixture_team_is_valid(p_team,p_team_id) then
    raise exception 'Escalação inválida: os 23 jogadores devem pertencer ao elenco e os titulares devem respeitar as posições obrigatórias.';
  end if;
  v_state:=v_fixture.match_state;
  if v_state is null or coalesce(v_state->>'status','')<>'live'
    or coalesce((v_state->>'paused')::boolean,false) is not true then
    raise exception 'As alterações só podem ser feitas nas pausas da partida.';
  end if;
  v_state:=jsonb_set(v_state,array['teams',p_team_id::text],p_team,true);
  v_state:=jsonb_set(v_state,array['ready',p_team_id::text],'false'::jsonb,true);
  update public.championship_fixtures set match_state=v_state where id=p_fixture_id;
  return v_state;
end;
$$;
revoke all on function public.match_fixture_team_is_valid(jsonb,uuid) from public,anon,authenticated;
notify pgrst,'reload schema';
commit;