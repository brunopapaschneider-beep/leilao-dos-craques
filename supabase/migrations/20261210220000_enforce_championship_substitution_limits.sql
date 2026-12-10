begin;

create or replace function public.championship_substitution_update_is_valid(
  p_old_team jsonb, p_new_team jsonb, p_minute integer
)
returns boolean
language plpgsql
immutable
set search_path=public
as $$
declare
  v_out_ids text[];
  v_in_ids text[];
  v_old_subs integer;
  v_new_subs integer;
  v_old_windows integer;
  v_new_windows integer;
  v_expected_windows integer;
  v_old_log jsonb;
  v_new_log jsonb;
  v_last jsonb;
begin
  if p_old_team is null or p_new_team is null then return false; end if;
  v_old_subs:=coalesce((p_old_team->>'substitutions')::integer,0);
  v_new_subs:=coalesce((p_new_team->>'substitutions')::integer,0);
  v_old_windows:=coalesce((p_old_team->>'subWindows')::integer,0);
  v_new_windows:=coalesce((p_new_team->>'subWindows')::integer,0);
  v_old_log:=coalesce(p_old_team->'subLog','[]'::jsonb);
  v_new_log:=coalesce(p_new_team->'subLog','[]'::jsonb);

  select array_agg(oldp->>'id') into v_out_ids
  from jsonb_array_elements(p_old_team->'starters') oldp
  where not exists (
    select 1 from jsonb_array_elements(p_new_team->'starters') newp
    where newp->>'id'=oldp->>'id'
  );
  select array_agg(newp->>'id') into v_in_ids
  from jsonb_array_elements(p_new_team->'starters') newp
  where not exists (
    select 1 from jsonb_array_elements(p_old_team->'starters') oldp
    where oldp->>'id'=newp->>'id'
  );

  if coalesce(cardinality(v_out_ids),0)=0 and coalesce(cardinality(v_in_ids),0)=0 then
    return v_new_subs=v_old_subs
      and v_new_windows=v_old_windows
      and v_new_log=v_old_log
      and coalesce(p_new_team->>'lastSubMinute','')=coalesce(p_old_team->>'lastSubMinute','');
  end if;

  if coalesce(cardinality(v_out_ids),0)<>1 or coalesce(cardinality(v_in_ids),0)<>1
    or v_new_subs<>v_old_subs+1 or v_new_subs>5
    or jsonb_typeof(v_new_log)<>'array'
    or jsonb_array_length(v_new_log)<>jsonb_array_length(v_old_log)+1 then
    return false;
  end if;

  v_expected_windows:=v_old_windows+
    case when coalesce((p_old_team->>'lastSubMinute')::integer,-999)=p_minute
               or p_minute=45 then 0 else 1 end;
  if v_new_windows<>v_expected_windows or v_new_windows>3
    or coalesce((p_new_team->>'lastSubMinute')::integer,-1)<>p_minute then
    return false;
  end if;

  v_last:=v_new_log->(jsonb_array_length(v_new_log)-1);
  if v_last->>'out_id'<>v_out_ids[1] or v_last->>'in_id'<>v_in_ids[1]
    or coalesce((v_last->>'minute')::integer,-1)<>p_minute
    or (select count(*) from jsonb_array_elements(v_old_log))<>
       (select count(*) from jsonb_array_elements(v_new_log)-1) then
    return false;
  end if;

  if exists (
    select 1 from jsonb_array_elements(v_old_log) h
    where h->>'out_id'=v_in_ids[1] or h->>'in_id'=v_in_ids[1]
  ) then return false; end if;

  return true;
exception when others then
  return false;
end;
$$;

do $$
declare
  v_def text;
  v_old text;
  v_new text;
begin
  select pg_get_functiondef('public.update_championship_fixture_team_v2(uuid,uuid,jsonb)'::regprocedure)
    into v_def;
  v_old:='  v_state:=jsonb_set(v_state,array[''teams'',p_team_id::text],p_team,true);';
  v_new:='  if not public.championship_substitution_update_is_valid(
    v_state->''teams''->p_team_id::text,p_team,coalesce((v_state->>''minute'')::integer,0)
  ) then
    raise exception ''Substituição inválida: confira os limites de cinco trocas e três janelas.'';
  end if;
  v_state:=jsonb_set(v_state,array[''teams'',p_team_id::text],p_team,true);';
  if position(v_old in v_def)=0 then
    raise exception 'Não foi possível localizar o ponto de gravação da escalação.';
  end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;
end;
$$;

revoke all on function public.championship_substitution_update_is_valid(jsonb,jsonb,integer) from public,anon,authenticated;
grant execute on function public.championship_substitution_update_is_valid(jsonb,jsonb,integer) to authenticated;
notify pgrst,'reload schema';
commit;