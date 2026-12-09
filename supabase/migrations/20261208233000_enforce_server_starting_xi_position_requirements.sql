-- Enforce the same 11-player positional composition on the server.
-- This protects both match creation and every subsequent team-state update.

create or replace function public.match_starting_xi_is_valid(p_starters jsonb)
returns boolean
language plpgsql
immutable
set search_path = public
as $$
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
    and (select count(*) from jsonb_array_elements(p_starters) p where p->>'position' = 'Meio-campo') >= 1
    and (select count(*) from jsonb_array_elements(p_starters) p where p->>'position' = 'Atacante') >= 3;
end;
$$;

create or replace function public.guard_match_starting_xi_positions()
returns trigger
language plpgsql
set search_path = public
as $$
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
      raise exception 'Escalação inválida: titulares devem respeitar 1 goleiro, 1 lateral-direito, 2 zagueiros, 1 lateral-esquerdo, 2 volantes, 1 meio-campo e 3 atacantes.';
    end if;
  end loop;

  if v_team_count <> 2 then
    raise exception 'Partida inválida: são necessárias exatamente duas equipes.';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_guard_match_starting_xi_positions on public.rooms;
create trigger trg_guard_match_starting_xi_positions
before insert or update on public.rooms
for each row execute function public.guard_match_starting_xi_positions();

revoke all on function public.match_starting_xi_is_valid(jsonb) from public, anon, authenticated;
revoke all on function public.guard_match_starting_xi_positions() from public, anon, authenticated;
revoke all on function public.match_team_strength(jsonb) from public, anon, authenticated;
