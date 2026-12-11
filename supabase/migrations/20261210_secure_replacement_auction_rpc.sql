-- Bind replacement auctions to the room currently selected by the participant.
-- Disable the legacy one-argument RPC so clients cannot fall back to an
-- ambiguous "most recent participant" lookup.
begin;

revoke all on function public.open_replacement_auction_lot(text) from public;
revoke all on function public.open_replacement_auction_lot(text) from anon;
revoke all on function public.open_replacement_auction_lot(text) from authenticated;

create or replace function public.open_replacement_auction_lot(
  p_room_id uuid,
  p_player_id text
)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_part public.participants;
  v_room public.rooms;
  v_player public.player_catalog;
  v_lot public.auction_lots;
  v_count integer;
  v_position_count integer;
  v_superstar_count integer;
  v_required integer;
begin
  if auth.uid() is null then
    raise exception 'Faca login para abrir uma reposicao.';
  end if;

  -- Resolve the room without locking, then use the common lock order:
  -- room -> all participants in stable ID order -> auction lot.
  select id into v_part.id
  from public.participants
  where room_id = p_room_id and user_id = auth.uid()
  limit 1;

  if not found then
    raise exception 'Voce nao participa desta sala.';
  end if;

  select * into v_room
  from public.rooms
  where id = p_room_id
  for update;

  if not found then
    raise exception 'Sala nao encontrada.';
  end if;

  perform p.id
  from public.participants p
  where p.room_id = p_room_id
  order by p.id
  for update;

  select * into v_part
  from public.participants
  where id = v_part.id
    and room_id = p_room_id
    and user_id = auth.uid();

  if not found then
    raise exception 'Voce nao participa desta sala.';
  end if;

  if (select count(*) from public.participants where room_id = p_room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;

  if v_part.budget - v_part.spent + v_part.market_credit < 1 then
    raise exception 'Saldo insuficiente: o lance inicial de reposicao e R$ 1,00.';
  end if;

  if v_room.match_state is not null
     and coalesce(v_room.match_state->>'status','') = 'live' then
    raise exception 'Finalize a partida antes de abrir uma reposicao.';
  end if;

  if exists (
    select 1 from public.auction_lots
    where room_id = p_room_id and status = 'open'
  ) then
    raise exception 'Finalize o lote atual antes de abrir uma reposicao.';
  end if;

  select * into v_player
  from public.player_catalog
  where id = p_player_id and active and upper(trim(nationality)) = 'BRASIL';

  if not found then
    raise exception 'Jogador indisponivel no catalogo brasileiro.';
  end if;

  if exists (
    select 1 from public.roster r
    where r.room_id = p_room_id and r.roster_status = 'active'
      and lower(trim(r.player_name)) = lower(trim(v_player.player_name))
  ) then
    raise exception 'Este jogador ja esta em um dos elencos ativos.';
  end if;

  select count(*) into v_count
  from public.roster
  where room_id = p_room_id
    and participant_id = v_part.id
    and roster_status = 'active';

  if not public.can_add_roster_position(p_room_id, v_part.id, v_player.position) then
    raise exception 'Este jogador nao preenche uma vaga disponivel da sua composicao principal ou o elenco ja possui 23 jogadores.';
  end if;

  if v_player.is_legend and (
    select count(*) from public.roster r
    where r.room_id = p_room_id and r.participant_id = v_part.id
      and r.roster_status = 'active' and r.is_legend
  ) >= 3 then
    raise exception 'Voce ja atingiu o limite de tres lendas.';
  end if;

  if v_player.is_superstar then
    select count(*) into v_superstar_count from public.roster r
    where r.room_id = p_room_id and r.participant_id = v_part.id
      and r.roster_status = 'active' and r.is_superstar;
    if v_superstar_count >= 3 then
      raise exception 'Voce ja atingiu o limite de tres superestrelas.';
    end if;
  end if;

  select count(*) into v_position_count
  from public.roster
  where room_id = p_room_id
    and participant_id = v_part.id
    and roster_status = 'active'
    and position = v_player.position;

  v_required := case v_player.position
    when 'Goleiro' then 2
    when 'Lateral-direito' then 2
    when 'Zagueiro' then 4
    when 'Lateral-esquerdo' then 2
    when 'Volante' then 2
    when 'Meio-campo' then 3
    when 'Atacante' then 3
    else 0
  end;

  if v_count < 18 and exists (
    select 1 from (values
      ('Goleiro',2),('Lateral-direito',2),('Zagueiro',4),
      ('Lateral-esquerdo',2),('Volante',2),('Meio-campo',3),('Atacante',3)
    ) as quota(position, required_count)
    where (
      select count(*) from public.roster r
      where r.room_id = p_room_id and r.participant_id = v_part.id
        and r.roster_status = 'active' and r.position = quota.position
    ) < quota.required_count
  ) and v_position_count >= v_required then
    raise exception 'A reposicao deve preencher primeiro uma vaga da composicao principal.';
  end if;

  insert into public.auction_lots
    (room_id, player_id, player_name, position, nationality, wiki_title, rating,
     is_superstar, is_legend, starting_bid, current_bid)
  values
    (p_room_id, v_player.id, v_player.player_name, v_player.position,
     v_player.nationality, v_player.wiki_title, v_player.rating,
     v_player.is_superstar, v_player.is_legend, 1, 1)
  returning * into v_lot;

  update public.rooms set status = 'active' where id = p_room_id;
  return v_lot.id;
end;
$function$;

revoke all on function public.open_replacement_auction_lot(uuid, text) from public;
revoke all on function public.open_replacement_auction_lot(uuid, text) from anon;
grant execute on function public.open_replacement_auction_lot(uuid, text) to authenticated;

notify pgrst, 'reload schema';
commit;
