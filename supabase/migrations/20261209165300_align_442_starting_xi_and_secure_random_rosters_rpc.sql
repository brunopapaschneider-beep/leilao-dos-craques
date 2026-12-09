-- Alinha a validacao dos titulares ao esquema 4-4-2 e restringe
-- a RPC de montagem aleatoria aos usuarios autenticados.

create or replace function public.match_starting_xi_is_valid(p_starters jsonb)
returns boolean
language plpgsql
immutable
set search_path=public
as $function$
declare
  v_count integer;
begin
  if p_starters is null or jsonb_typeof(p_starters) <> 'array' then
    return false;
  end if;

  select count(*) into v_count
  from jsonb_array_elements(p_starters);

  if v_count <> 11 then
    return false;
  end if;

  return
    (select count(*) from jsonb_array_elements(p_starters) p where p->>'position' = 'Goleiro') >= 1
    and (select count(*) from jsonb_array_elements(p_starters) p where p->>'position' = 'Lateral-direito') >= 1
    and (select count(*) from jsonb_array_elements(p_starters) p where p->>'position' = 'Zagueiro') >= 2
    and (select count(*) from jsonb_array_elements(p_starters) p where p->>'position' = 'Lateral-esquerdo') >= 1
    and (select count(*) from jsonb_array_elements(p_starters) p where p->>'position' = 'Volante') >= 2
    and (select count(*) from jsonb_array_elements(p_starters) p where p->>'position' = 'Meio-campo') >= 2
    and (select count(*) from jsonb_array_elements(p_starters) p where p->>'position' = 'Atacante') >= 2;
end;
$function$;

create or replace function public.guard_match_starting_xi_positions()
returns trigger
language plpgsql
security definer
set search_path=public
as $function$
declare
  v_team jsonb;
  v_team_count integer := 0;
begin
  if new.match_state is null
     or coalesce(new.match_state->>'status', '') <> 'live' then
    return new;
  end if;

  if jsonb_typeof(new.match_state->'teams') <> 'object' then
    raise exception 'Partida inválida: equipes não encontradas.';
  end if;

  for v_team in
    select value from jsonb_each(new.match_state->'teams')
  loop
    v_team_count := v_team_count + 1;

    if not public.match_starting_xi_is_valid(v_team->'starters') then
      raise exception 'Escalação inválida no 4-4-2: titulares devem respeitar 1 goleiro, 1 lateral-direito, 2 zagueiros, 1 lateral-esquerdo, 2 volantes, 2 meio-campistas e 2 atacantes.';
    end if;
  end loop;

  if v_team_count <> 2 then
    raise exception 'Partida inválida: são necessárias exatamente duas equipes.';
  end if;

  return new;
end;
$function$;

revoke all on function public.create_random_rosters_23(uuid) from public;
revoke execute on function public.create_random_rosters_23(uuid) from anon;
grant execute on function public.create_random_rosters_23(uuid) to authenticated;
