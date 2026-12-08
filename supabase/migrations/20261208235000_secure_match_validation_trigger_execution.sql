-- Ensure database trigger validators can invoke their private helper functions
-- regardless of whether the initiating RPC is called by an authenticated participant.

create or replace function public.guard_match_starting_xi_positions()
returns trigger
language plpgsql
security definer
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

create or replace function public.guard_match_substitution_log()
returns trigger
language plpgsql
security definer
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

revoke all on function public.guard_match_starting_xi_positions() from public, anon, authenticated;
revoke all on function public.guard_match_substitution_log() from public, anon, authenticated;
