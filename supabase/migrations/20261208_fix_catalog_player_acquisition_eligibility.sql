-- Leilao dos Craques
-- Corrige a elegibilidade de atletas vinculados a clubes ativos.
-- player_catalog.active=false nao significa indisponibilidade quando o atleta
-- pertence a um elenco ativo de clube na temporada 2026.

begin;

create or replace function public.can_acquire_catalog_player(
  p_room_id uuid,
  p_participant_id uuid,
  p_player_id text
)
returns boolean
language plpgsql
stable
security definer
set search_path=public
as $$
declare
  v_player public.player_catalog;
  v_total integer;
  v_legends integer;
  v_superstars integer;
  v_available boolean;
begin
  select c.* into v_player
  from public.player_catalog c
  where c.id=p_player_id;

  if not found then
    return false;
  end if;

  -- Mantem o catalogo legado ativo e inclui atletas dos clubes ativos de 2026,
  -- mesmo quando player_catalog.active esta false por regra de catalogacao.
  select (
    coalesce(v_player.active,false)
    or exists (
      select 1
      from public.club_players cp
      join public.clubs cl on cl.id=cp.club_id
      where cp.player_id=p_player_id
        and cp.squad_status='active'
        and cp.season=2026
        and cl.active=true
        and cl.season=2026
    )
  ) into v_available;

  if not coalesce(v_available,false) then
    return false;
  end if;

  select count(*) into v_total
  from public.roster r
  where r.room_id=p_room_id
    and r.participant_id=p_participant_id
    and coalesce(r.roster_status,'active')='active';

  if v_total>=23 then
    return false;
  end if;

  if not public.can_add_roster_position(p_room_id,p_participant_id,v_player.position) then
    return false;
  end if;

  select
    count(*) filter (where r.is_legend),
    count(*) filter (where r.is_superstar)
  into v_legends,v_superstars
  from public.roster r
  where r.room_id=p_room_id
    and r.participant_id=p_participant_id
    and coalesce(r.roster_status,'active')='active';

  if coalesce(v_player.is_legend,false) and v_legends>=3 then
    return false;
  end if;

  if coalesce(v_player.is_superstar,false) and v_superstars>=3 then
    return false;
  end if;

  return true;
end;
$$;

revoke all on function public.can_acquire_catalog_player(uuid,uuid,text) from public;
grant execute on function public.can_acquire_catalog_player(uuid,uuid,text) to authenticated;

notify pgrst,'reload schema';
commit;

-- Diagnostico: verifica elegibilidade do atleta que estava em disputa.
select
  c.id as player_id,
  c.player_name,
  c.active as player_catalog_active,
  exists (
    select 1
    from public.club_players cp
    join public.clubs cl on cl.id=cp.club_id
    where cp.player_id=c.id
      and cp.squad_status='active'
      and cp.season=2026
      and cl.active=true
      and cl.season=2026
  ) as vinculado_a_clube_ativo_2026
from public.player_catalog c
where c.id='br-athletico-leo-derik';
