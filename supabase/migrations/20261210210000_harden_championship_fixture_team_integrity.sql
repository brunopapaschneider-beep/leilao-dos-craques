begin;

create or replace function public.match_fixture_team_is_valid(p_team jsonb, p_participant_id uuid)
returns boolean
language plpgsql
security definer
set search_path=public
as $$
declare
  v_starters integer;
  v_bench integer;
  v_unique integer;
  v_roster integer;
  v_owned integer;
begin
  if p_team is null or jsonb_typeof(p_team)<>'object'
    or jsonb_typeof(p_team->'starters')<>'array'
    or jsonb_typeof(p_team->'bench')<>'array'
    or coalesce(p_team->>'formation','')<>'4-4-2'
    or coalesce(p_team->>'tactic','equilibrado') not in ('equilibrado','ofensivo','defensivo','contra','posse')
    or coalesce(p_team->'coach'->>'name','') not in (
      'Telê Santana','Mário Zagallo','Luiz Felipe Scolari','Tite',
      'Vanderlei Luxemburgo','Muricy Ramalho','Cuca','Dorival Júnior',
      'Renato Gaúcho','Abel Braga'
    ) then return false; end if;

  select count(*),count(distinct x.value->>'id')
    into v_starters,v_unique from jsonb_array_elements(p_team->'starters') x(value);
  if v_starters<>11 or v_unique<>11
    or not public.match_starting_xi_is_valid(p_team->'starters') then return false; end if;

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

  select count(*) into v_owned from (
    select value as player from jsonb_array_elements(p_team->'starters')
    union all
    select value as player from jsonb_array_elements(p_team->'bench')
  ) submitted
  join public.roster r
    on r.id::text=submitted.player->>'id'
   and r.participant_id=p_participant_id
   and coalesce(r.roster_status,'active')='active'
   and r.player_name=submitted.player->>'player_name'
   and r.position=submitted.player->>'position'
   and r.rating=(submitted.player->>'rating')::integer
  where coalesce((submitted.player->>'fatigue')::numeric,0) between 0 and 100;
  if v_owned<>23 then return false; end if;

  return true;
exception when others then
  return false;
end;
$$;

create or replace function public.championship_team_strength_v2(p_team jsonb)
returns numeric
language plpgsql
immutable
set search_path=public
as $$
declare
  v_team jsonb:=p_team;
  v_attack numeric:=1;
  v_defense numeric:=1;
  v_control numeric:=1;
  v_name text:=coalesce(p_team->'coach'->>'name','');
begin
  case v_name
    when 'Telê Santana' then v_attack:=1.10; v_defense:=0.94; v_control:=1.02;
    when 'Mário Zagallo' then v_attack:=1.03; v_defense:=1.04; v_control:=1.04;
    when 'Luiz Felipe Scolari' then v_attack:=1.02; v_defense:=1.08; v_control:=1.00;
    when 'Tite' then v_attack:=1.02; v_defense:=1.07; v_control:=1.06;
    when 'Vanderlei Luxemburgo' then v_attack:=1.08; v_defense:=0.97; v_control:=1.05;
    when 'Muricy Ramalho' then v_attack:=0.97; v_defense:=1.10; v_control:=1.02;
    when 'Cuca' then v_attack:=1.06; v_defense:=1.01; v_control:=1.04;
    when 'Dorival Júnior' then v_attack:=1.04; v_defense:=1.03; v_control:=1.05;
    when 'Renato Gaúcho' then v_attack:=1.09; v_defense:=0.95; v_control:=1.00;
    when 'Abel Braga' then v_attack:=1.00; v_defense:=1.08; v_control:=1.03;
    else raise exception 'Técnico não autorizado para o campeonato.';
  end case;
  v_team:=jsonb_set(v_team,'{formation}','"4-4-2"'::jsonb,true);
  v_team:=jsonb_set(v_team,'{coach,attack}',to_jsonb(v_attack),true);
  v_team:=jsonb_set(v_team,'{coach,defense}',to_jsonb(v_defense),true);
  v_team:=jsonb_set(v_team,'{coach,control}',to_jsonb(v_control),true);
  return public.match_team_strength(v_team);
end;
$$;

do $$
declare
  v_def text;
  v_old text;
  v_new text;
begin
  select pg_get_functiondef('public.advance_championship_fixture_v2(uuid,jsonb)'::regprocedure) into v_def;
  v_old:='public.match_team_strength(v_left_team)';
  v_new:='public.championship_team_strength_v2(v_left_team)';
  if position(v_old in v_def)=0 then raise exception 'Não foi possível localizar o cálculo da equipe mandante.'; end if;
  v_def:=replace(v_def,v_old,v_new);
  v_old:='public.match_team_strength(v_right_team)';
  v_new:='public.championship_team_strength_v2(v_right_team)';
  if position(v_old in v_def)=0 then raise exception 'Não foi possível localizar o cálculo da equipe visitante.'; end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;

  select pg_get_functiondef('public.update_championship_fixture_team_v2(uuid,uuid,jsonb)'::regprocedure) into v_def;
  v_old:='  v_state:=v_fixture.match_state;';
  v_new:='  v_state:=v_fixture.match_state;
  if exists (
    select 1 from (
      select value as player from jsonb_array_elements(p_team->''starters'')
      union all
      select value as player from jsonb_array_elements(p_team->''bench'')
    ) submitted
    left join (
      select value as player from jsonb_array_elements(v_state->''teams''->p_team_id::text->''starters'')
      union all
      select value as player from jsonb_array_elements(v_state->''teams''->p_team_id::text->''bench'')
    ) previous on previous.player->>''id''=submitted.player->>''id''
    where previous.player is null
      or coalesce((submitted.player->>''fatigue'')::numeric,0)
         is distinct from coalesce((previous.player->>''fatigue'')::numeric,0)
  ) then
    raise exception ''A fadiga dos jogadores é controlada pelo servidor e não pode ser alterada manualmente.'';
  end if;';
  if position(v_old in v_def)=0 then raise exception 'Não foi possível localizar o ponto de validação da fadiga.'; end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;
end;
$$;

revoke all on function public.championship_team_strength_v2(jsonb) from public,anon,authenticated;
revoke all on function public.match_fixture_team_is_valid(jsonb,uuid) from public,anon,authenticated;
grant execute on function public.championship_team_strength_v2(jsonb) to authenticated;
grant execute on function public.match_fixture_team_is_valid(jsonb,uuid) to authenticated;
notify pgrst,'reload schema';
commit;