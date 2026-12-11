-- Standardize room-first locking for pass and overbid response RPCs.
-- All auction business rules and roster/balance validations remain unchanged.
begin;

CREATE OR REPLACE FUNCTION public.pass_auction_lot(p_participant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_part public.participants;
  v_room_id uuid;
  v_lot public.auction_lots;
  v_catalog public.player_catalog;
  v_count integer;
  v_remaining_count integer := 0;
  v_remaining_id uuid;
begin
  if auth.uid() is null then raise exception 'Faça login primeiro.'; end if;

  select p.room_id into v_room_id
  from public.participants p
  where p.id=p_participant_id and p.user_id=auth.uid();
  if not found then raise exception 'Participante inválido ou não autenticado nesta sala.'; end if;

  -- Ordem uniforme: sala -> participantes (ordem estável) -> lote.
  perform 1 from public.rooms where id=v_room_id for update;
  if not found then raise exception 'Sala da disputa não encontrada.'; end if;

  perform p.id
  from public.participants p
  where p.room_id=v_room_id
  order by p.id
  for update;

  select p.* into v_part
  from public.participants p
  where p.id=p_participant_id
    and p.room_id=v_room_id
    and p.user_id=auth.uid();
  if not found then raise exception 'Participante inválido ou não autenticado nesta sala.'; end if;

  select l.* into v_lot
  from public.auction_lots l
  where l.room_id=v_part.room_id and l.status='open'
  order by l.created_at desc
  limit 1
  for update;
  if not found then raise exception 'Não há lote aberto nesta sala.'; end if;

  if v_lot.current_winner is not null then
    if v_lot.current_winner=v_part.id then
      raise exception 'Você está com o maior lance; aguarde o adversário passar ou cobrir.';
    end if;

    if v_lot.player_id is not null then
      if not public.can_acquire_catalog_player(v_part.room_id,v_lot.current_winner,v_lot.player_id) then
        raise exception 'O vencedor não pode contratar este atleta: limite de elenco ou vaga posicional atingida.';
      end if;
      select c.* into v_catalog from public.player_catalog c where c.id=v_lot.player_id;
    else
      if not public.can_add_roster_position(v_part.room_id,v_lot.current_winner,v_lot.position) then
        raise exception 'O vencedor não pode contratar este atleta: limite de elenco ou vaga posicional atingida.';
      end if;
    end if;

    update public.auction_lots
    set status='sold',closed_at=now(),awaiting_response_from=null,awaiting_response_at=null
    where id=v_lot.id and status='open';

    update public.participants
    set market_credit=market_credit-least(market_credit,v_lot.current_bid),
        spent=spent+greatest(0,v_lot.current_bid-market_credit)
    where id=v_lot.current_winner and room_id=v_part.room_id;

    insert into public.roster
      (room_id,participant_id,player_id,player_name,position,winning_bid,
       is_legend,is_superstar,rating,nationality,wiki_title,
       image_url,image_source_url,profile_source_url,last_club,last_club_country,
       last_club_season,peak_career,peak_season,peak_club,peak_club_country,
       peak_club_crest_url,last_club_crest_url)
    values
      (v_part.room_id,v_lot.current_winner,v_lot.player_id,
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
       coalesce(v_catalog.last_club_crest_url,v_lot.last_club_crest_url));

    return jsonb_build_object('passed',true,'closed',true,'winner',v_lot.current_winner,'lot_id',v_lot.id);
  end if;

  if v_lot.is_legend then
    select count(*),(array_agg(p.id order by p.created_at,p.id))[1]
      into v_remaining_count,v_remaining_id
    from public.participants p
    where p.room_id=v_part.room_id
      and (select count(*) from public.roster r
        where r.room_id=p.room_id and r.participant_id=p.id
          and coalesce(r.roster_status,'active')='active' and r.is_legend)<3;
    if v_remaining_count=1 and v_part.id<>v_remaining_id then
      raise exception 'Somente o participante que ainda precisa completar as lendas pode dispensar este atleta.';
    end if;
  end if;
  update public.participants set passed_lot_id=v_lot.id where id=v_part.id;
  select count(*) into v_count
  from public.participants
  where room_id=v_part.room_id and passed_lot_id=v_lot.id;

  if v_count>=2 or (v_lot.is_legend and v_remaining_count=1) then
    update public.auction_lots
    set status='unsold',closed_at=now()
    where id=v_lot.id and status='open';
  end if;

  if v_lot.is_legend and v_remaining_count=1 then
    update public.participants set passed_lot_id=null where room_id=v_part.room_id;
    update public.rooms set auction_phase='legends',legend_catalog_lock=true,draw_turn_participant_id=v_remaining_id where id=v_part.room_id;
  end if;
  return jsonb_build_object('passed',true,'closed',v_count>=2,'lot_id',v_lot.id);
end;
$function$;


CREATE OR REPLACE FUNCTION public.respond_to_overbid(p_action text, p_new_max numeric DEFAULT NULL::numeric, p_participant_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_part public.participants;
  v_room_id uuid;
  v_lot public.auction_lots;
  v_setting public.lot_proxy_settings;
  v_catalog public.player_catalog;
  v_min numeric;
  v_price numeric;
begin
  if auth.uid() is null then raise exception 'Faça login primeiro.'; end if;
  if p_action not in ('manual','automatic','decline') then raise exception 'Decisão inválida.'; end if;
  if p_participant_id is null then raise exception 'Participante não informado para esta decisão.'; end if;

  select p.room_id into v_room_id
  from public.participants p
  where p.id=p_participant_id and p.user_id=auth.uid();
  if not found then raise exception 'Participante inválido ou não autenticado nesta sala.'; end if;

  -- Ordem uniforme: sala -> participantes (ordem estável) -> lote.
  perform 1 from public.rooms where id=v_room_id for update;
  if not found then raise exception 'Sala da disputa não encontrada.'; end if;

  perform p.id
  from public.participants p
  where p.room_id=v_room_id
  order by p.id
  for update;

  select p.* into v_part
  from public.participants p
  where p.id=p_participant_id
    and p.room_id=v_room_id
    and p.user_id=auth.uid();
  if not found then raise exception 'Participante inválido ou não autenticado nesta sala.'; end if;

  select l.* into v_lot
  from public.auction_lots l
  where l.room_id=v_part.room_id and l.status='open'
  order by l.created_at desc
  limit 1
  for update;
  if not found or v_lot.awaiting_response_from is distinct from v_part.id then
    raise exception 'Não há uma decisão pendente para você neste lote.';
  end if;

  if p_action='decline' then
    if v_lot.current_winner is null then raise exception 'Não há lance vencedor para confirmar.'; end if;
    if v_lot.current_winner=v_part.id then raise exception 'Você não pode declinar sendo o atual vencedor.'; end if;

    if v_lot.player_id is not null then
      if not public.can_acquire_catalog_player(v_part.room_id,v_lot.current_winner,v_lot.player_id) then
        raise exception 'O vencedor não pode contratar este atleta: limite de elenco ou vaga posicional atingida.';
      end if;
      select c.* into v_catalog from public.player_catalog c where c.id=v_lot.player_id;
    else
      if not public.can_add_roster_position(v_part.room_id,v_lot.current_winner,v_lot.position) then
        raise exception 'O vencedor não pode contratar este atleta: limite de elenco ou vaga posicional atingida.';
      end if;
    end if;

    update public.auction_lots
    set status='sold',closed_at=now(),awaiting_response_from=null,awaiting_response_at=null
    where id=v_lot.id and status='open';

    update public.participants
    set market_credit=market_credit-least(market_credit,v_lot.current_bid),
        spent=spent+greatest(0,v_lot.current_bid-market_credit)
    where id=v_lot.current_winner and room_id=v_part.room_id;

    insert into public.roster
      (room_id,participant_id,player_id,player_name,position,winning_bid,
       is_legend,is_superstar,rating,nationality,wiki_title,
       image_url,image_source_url,profile_source_url,last_club,last_club_country,
       last_club_season,peak_career,peak_season,peak_club,peak_club_country,
       peak_club_crest_url,last_club_crest_url)
    values
      (v_part.room_id,v_lot.current_winner,v_lot.player_id,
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
       coalesce(v_catalog.last_club_crest_url,v_lot.last_club_crest_url));

    return jsonb_build_object('accepted',true,'declined',true,'closed',true,
      'winner',v_lot.current_winner,'lot_id',v_lot.id);
  end if;

  select s.* into v_setting
  from public.lot_proxy_settings s
  where s.lot_id=v_lot.id and s.participant_id=v_part.id
  for update;
  if not found then raise exception 'Configuração de lance não encontrada para este lote.'; end if;

  if p_action='manual' then
    if v_lot.player_id is not null then
      if not public.can_acquire_catalog_player(v_part.room_id,v_part.id,v_lot.player_id) then
        raise exception 'Você não pode contratar este atleta: limite de elenco, vaga posicional ou limite de Lendas/Superestrelas atingido.';
      end if;
    elsif not public.can_add_roster_position(v_part.room_id,v_part.id,v_lot.position) then
      raise exception 'Você não pode contratar este atleta: limite de elenco ou vaga posicional atingida.';
    end if;

    update public.lot_proxy_settings
    set bid_mode='manual',max_bid=null,updated_at=now()
    where lot_id=v_lot.id and participant_id=v_part.id;
    update public.auction_lots
    set awaiting_response_from=null,awaiting_response_at=null
    where id=v_lot.id;
    return jsonb_build_object('accepted',true,'mode','manual','waiting_for_manual_bid',true);
  end if;

  if v_lot.player_id is not null then
    if not public.can_acquire_catalog_player(v_part.room_id,v_part.id,v_lot.player_id) then
      raise exception 'Você não pode contratar este atleta: limite de elenco, vaga posicional ou limite de Lendas/Superestrelas atingido.';
    end if;
  elsif not public.can_add_roster_position(v_part.room_id,v_part.id,v_lot.position) then
    raise exception 'Você não pode contratar este atleta: limite de elenco ou vaga posicional atingida.';
  end if;
  if p_new_max is null or p_new_max<>trunc(p_new_max)
     or p_new_max<=v_lot.current_bid
     or p_new_max>(v_part.budget-v_part.spent+v_part.market_credit) then
    raise exception 'Novo máximo deve ser inteiro, maior que o lance atual e respeitar seu saldo.';
  end if;

  v_min:=v_lot.current_bid+greatest(1,v_setting.increment);
  if v_min>p_new_max then
    raise exception 'Novo máximo insuficiente para cobrir o próximo lance mínimo de %.',v_min;
  end if;
  v_price:=v_min;

  update public.lot_proxy_settings
  set max_bid=p_new_max,bid_mode='automatic',updated_at=now()
  where lot_id=v_lot.id and participant_id=v_part.id;
  update public.auction_lots
  set current_bid=v_price,current_winner=v_part.id,
      awaiting_response_from=null,awaiting_response_at=null
  where id=v_lot.id;
  insert into public.bids(lot_id,participant_id,amount)
  values(v_lot.id,v_part.id,v_price);

  return jsonb_build_object('accepted',true,'mode','automatic','current_bid',v_price,'lot_id',v_lot.id);
end;
$function$;


notify pgrst, 'reload schema';
commit;
