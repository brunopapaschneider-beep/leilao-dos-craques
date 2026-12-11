-- Bind auction bidding and private-limit lookup to the participant
-- explicitly selected by the current room. Retire ambiguous no-argument RPCs.
begin;

create or replace function public.place_auction_bid(
  p_participant_id uuid,
  p_amount numeric
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_part public.participants;
  v_other public.participants;
  v_lot public.auction_lots;
  v_room public.rooms;
  v_my_setting public.lot_proxy_settings;
  v_other_setting public.lot_proxy_settings;
  v_catalog public.player_catalog;
  v_min numeric;
  v_auto_price numeric;
  v_room_id uuid;
begin
  if auth.uid() is null then raise exception 'Faça login primeiro.'; end if;
  if p_participant_id is null then
    raise exception 'Participante não informado.';
  end if;

  -- Ordem uniforme: sala -> participantes (ordem estável) -> lote.
  select room_id into v_room_id
  from public.participants
  where id = p_participant_id and user_id = auth.uid();
  if not found then
    raise exception 'Participante inválido ou não autenticado nesta sala.';
  end if;

  select * into v_room
  from public.rooms
  where id = v_room_id
  for update;
  if not found then raise exception 'Sala da disputa não encontrada.'; end if;

  perform p.id
  from public.participants p
  where p.room_id = v_room_id
  order by p.id
  for update;

  select * into v_part
  from public.participants
  where id = p_participant_id
    and room_id = v_room_id
    and user_id = auth.uid();
  if not found then
    raise exception 'Participante inválido ou não autenticado nesta sala.';
  end if;

  select * into v_lot
  from public.auction_lots
  where room_id = v_room_id and status = 'open'
  order by created_at desc
  limit 1
  for update;
  if not found then raise exception 'Não há lote aberto.'; end if;

  if v_lot.player_id is not null then
    if not public.can_acquire_catalog_player(v_part.room_id, v_part.id, v_lot.player_id) then
      raise exception 'Você não pode contratar este atleta: limite de elenco, vaga posicional ou limite de Lendas/Superestrelas atingido.';
    end if;
  elsif not public.can_add_roster_position(v_part.room_id, v_part.id, v_lot.position) then
    raise exception 'Este jogador não preenche uma vaga disponível da sua composição principal ou seu elenco já possui 23 jogadores.';
  end if;
  if v_lot.awaiting_response_from is not null then
    raise exception 'A disputa está aguardando a decisão do participante que teve seu limite superado.';
  end if;

  select * into v_my_setting from public.lot_proxy_settings
  where lot_id = v_lot.id and participant_id = v_part.id;
  if not found or v_my_setting.bid_mode <> 'manual' then
    raise exception 'Ative o modo manual neste jogador antes de enviar lances manuais.';
  end if;
  if p_amount is null or p_amount <> trunc(p_amount) then
    raise exception 'Somente lances com valores inteiros são aceitos.';
  end if;
  if v_lot.current_winner = v_part.id then raise exception 'Você já possui o maior lance.'; end if;

  v_min := case
    when v_lot.current_winner is null then v_lot.starting_bid
    else v_lot.current_bid + greatest(1, ceil(v_room.increment))
  end;
  if p_amount < v_min then
    raise exception 'Lance inválido. O próximo lance inteiro mínimo é %.', v_min;
  end if;
  if p_amount > (v_part.budget - v_part.spent + v_part.market_credit) then
    raise exception 'Saldo insuficiente.';
  end if;

  update public.auction_lots
  set current_bid = p_amount, current_winner = v_part.id
  where id = v_lot.id;

  insert into public.bids(lot_id, participant_id, amount)
  values (v_lot.id, v_part.id, p_amount);

  update public.participants set passed_lot_id = null where id = v_part.id;

  select * into v_other
  from public.participants
  where room_id = v_part.room_id and id <> v_part.id
  order by created_at
  limit 1;

  if found then
    -- Se o adversario ja completou o elenco, ele nao precisa responder.
    if (v_lot.player_id is not null and not public.can_acquire_catalog_player(v_other.room_id, v_other.id, v_lot.player_id))
       or (v_lot.player_id is null and not public.can_add_roster_position(v_other.room_id, v_other.id, v_lot.position)) then
      update public.auction_lots
      set status = 'sold', closed_at = now(),
          awaiting_response_from = null, awaiting_response_at = null
      where id = v_lot.id;

      update public.participants
      set market_credit = market_credit - least(market_credit, v_lot.current_bid),
          spent = spent + greatest(0, v_lot.current_bid - market_credit)
      where id = v_part.id and room_id = v_part.room_id;

      select c.* into v_catalog from public.player_catalog c where c.id = v_lot.player_id;

      insert into public.roster (
        room_id,participant_id,player_id,player_name,position,winning_bid,
        is_legend,is_superstar,rating,nationality,wiki_title,image_url,
        image_source_url,profile_source_url,last_club,last_club_country,
        last_club_season,peak_career,peak_season,peak_club,peak_club_country,
        peak_club_crest_url,last_club_crest_url
      )
      values (
        v_part.room_id,v_part.id,v_lot.player_id,
        coalesce(v_catalog.player_name,v_lot.player_name),
        coalesce(v_catalog.position,v_lot.position),v_lot.current_bid,
        coalesce(v_catalog.is_legend,v_lot.is_legend,false),
        coalesce(v_catalog.is_superstar,v_lot.is_superstar,false),
        coalesce(v_catalog.rating,v_lot.rating),
        coalesce(v_catalog.nationality,v_lot.nationality),
        coalesce(v_catalog.wiki_title,v_lot.wiki_title),
        coalesce(v_catalog.image_url,v_lot.image_url),
        coalesce(v_catalog.image_source_url,v_lot.image_source_url),
        coalesce(v_catalog.profile_source_url,v_lot.profile_source_url),
        coalesce(v_catalog.last_club,v_lot.last_club),
        coalesce(v_catalog.last_club_country,v_lot.last_club_country),
        coalesce(v_catalog.last_club_season,v_lot.last_club_season),
        coalesce(v_catalog.peak_career,v_lot.peak_career),
        coalesce(v_catalog.peak_season,v_lot.peak_season),
        coalesce(v_catalog.peak_club,v_lot.peak_club),
        coalesce(v_catalog.peak_club_country,v_lot.peak_club_country),
        coalesce(v_catalog.peak_club_crest_url,v_lot.peak_club_crest_url),
        coalesce(v_catalog.last_club_crest_url,v_lot.last_club_crest_url)
      );

      return jsonb_build_object(
        'accepted',true,'automatic_close',true,'winner',v_part.id,'lot_id',v_lot.id
      );
    end if;

    select * into v_other_setting
    from public.lot_proxy_settings
    where lot_id = v_lot.id and participant_id = v_other.id;

    if found and v_other_setting.bid_mode = 'automatic'
       and (
         (v_lot.player_id is not null
           and public.can_acquire_catalog_player(v_other.room_id, v_other.id, v_lot.player_id))
         or
         (v_lot.player_id is null
           and public.can_add_roster_position(v_other.room_id, v_other.id, v_lot.position))
       ) then
      v_auto_price := p_amount + v_other_setting.increment;

      if v_auto_price <= v_other_setting.max_bid
         and v_auto_price <= (v_other.budget - v_other.spent + v_other.market_credit) then
        update public.auction_lots
        set current_bid = v_auto_price, current_winner = v_other.id
        where id = v_lot.id;

        insert into public.bids(lot_id,participant_id,amount)
        values (v_lot.id,v_other.id,v_auto_price);

        update public.participants set passed_lot_id = null where id = v_other.id;
        return jsonb_build_object(
          'accepted',true,'automatic_reply',true,'current_bid',v_auto_price
        );
      else
        update public.auction_lots
        set awaiting_response_from = v_other.id, awaiting_response_at = now()
        where id = v_lot.id;

        return jsonb_build_object(
          'accepted',true,'awaiting_response',true,'current_bid',p_amount
        );
      end if;
    end if;
  end if;

  return jsonb_build_object('accepted',true,'amount',p_amount,'automatic_reply',false);
end;
$function$;

create or replace function public.get_my_private_limit(p_participant_id uuid)
returns numeric
language sql
stable
security definer
set search_path to 'public'
as $function$
  select max_bid
  from public.participants
  where id = p_participant_id and user_id = auth.uid()
  limit 1
$function$;

revoke all on function public.place_auction_bid(numeric) from public;
revoke all on function public.place_auction_bid(numeric) from anon;
revoke all on function public.place_auction_bid(numeric) from authenticated;

revoke all on function public.place_auction_bid(uuid,numeric) from public;
revoke all on function public.place_auction_bid(uuid,numeric) from anon;
grant execute on function public.place_auction_bid(uuid,numeric) to authenticated;

revoke all on function public.get_my_private_limit() from public;
revoke all on function public.get_my_private_limit() from anon;
revoke all on function public.get_my_private_limit() from authenticated;

revoke all on function public.get_my_private_limit(uuid) from public;
revoke all on function public.get_my_private_limit(uuid) from anon;
grant execute on function public.get_my_private_limit(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
