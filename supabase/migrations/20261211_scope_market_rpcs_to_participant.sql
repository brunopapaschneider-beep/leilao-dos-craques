-- Vincula as operacoes de mercado a sala e participante explicitamente autenticados.
-- Mantem as regras financeiras, de elenco e de lendas da migration-base.
begin;

create or replace function public.create_player_sale_offer(
  p_room_id uuid, p_participant_id uuid, p_roster_id uuid,
  p_buyer_id uuid, p_asking_price numeric
) returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v_seller public.participants;
  v_buyer public.participants;
  v_roster public.roster;
  v_room public.rooms;
  v_offer uuid;
  v_position_count integer;
  v_required_position integer;
begin
  if auth.uid() is null then raise exception 'Faca login para negociar jogadores.'; end if;
  if p_asking_price is null or p_asking_price <= 0 then
    raise exception 'Informe um valor de venda maior que zero.';
  end if;

  select * into v_room from public.rooms where id=p_room_id for update;
  if not found then raise exception 'Sala nao encontrada.'; end if;

  perform p.id from public.participants p
  where p.room_id=p_room_id order by p.id for update;

  select * into v_seller from public.participants
  where id=p_participant_id and room_id=p_room_id and user_id=auth.uid();
  if not found then raise exception 'Participante vendedor invalido para esta sala.'; end if;

  select * into v_buyer from public.participants
  where id=p_buyer_id and room_id=p_room_id and id<>p_participant_id;
  if not found then raise exception 'Comprador invalido para esta sala.'; end if;

  select * into v_roster from public.roster
  where id=p_roster_id and room_id=p_room_id
    and participant_id=p_participant_id and roster_status='active'
  for update;
  if not found then raise exception 'Jogador nao pertence ao seu elenco ativo.'; end if;

  if v_room.match_state is not null
     and coalesce(v_room.match_state->>'status','')='live' then
    raise exception 'Finalize a partida antes de negociar jogadores.';
  end if;
  if exists(select 1 from public.auction_lots where room_id=p_room_id and status='open') then
    raise exception 'Finalize o leilao aberto antes de enviar propostas de venda.';
  end if;
  if exists(select 1 from public.player_transactions
    where roster_id=p_roster_id and transaction_type='sale' and status='pending') then
    raise exception 'Este jogador ja possui uma proposta pendente.';
  end if;

  -- Nao permite criar uma proposta que jamais poderia ser aceita,
  -- pois deixaria o vendedor abaixo da composicao minima do 4-4-2.
  v_required_position:=case v_roster.position
    when 'Goleiro' then 2 when 'Lateral-direito' then 2
    when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
    when 'Volante' then 2 when 'Meio-campo' then 3
    when 'Atacante' then 3 else 0 end;
  select count(*) into v_position_count from public.roster
  where room_id=p_room_id and participant_id=p_participant_id
    and roster_status='active' and position=v_roster.position;
  if v_required_position=0 or v_position_count<=v_required_position then
    raise exception 'Nao e possivel oferecer este jogador: ele e necessario para manter a composicao minima do seu elenco.';
  end if;

  insert into public.player_transactions
    (room_id,roster_id,transaction_type,seller_id,buyer_id,amount)
  values (p_room_id,p_roster_id,'sale',p_participant_id,p_buyer_id,p_asking_price)
  returning id into v_offer;
  return v_offer;
end;
$$;

create or replace function public.respond_player_sale_offer(
  p_room_id uuid, p_participant_id uuid, p_transaction_id uuid, p_accept boolean
) returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_buyer public.participants;
  v_seller public.participants;
  v_offer public.player_transactions;
  v_roster public.roster;
  v_room public.rooms;
  v_credit_used numeric(12,2);
  v_budget_used numeric(12,2);
  v_balance numeric(12,2);
  v_legend_count integer;
  v_superstar_count integer;
  v_roster_count integer;
  v_required_position integer;
begin
  if auth.uid() is null then raise exception 'Faca login para responder a proposta.'; end if;

  select * into v_room from public.rooms where id=p_room_id for update;
  if not found then raise exception 'Sala nao encontrada.'; end if;
  perform p.id from public.participants p
  where p.room_id=p_room_id order by p.id for update;

  select * into v_buyer from public.participants
  where id=p_participant_id and room_id=p_room_id and user_id=auth.uid();
  if not found then raise exception 'Comprador invalido para esta sala.'; end if;

  select * into v_offer from public.player_transactions
  where id=p_transaction_id and room_id=p_room_id and buyer_id=p_participant_id
    and transaction_type='sale' and status='pending'
  for update;
  if not found then raise exception 'Proposta inexistente, encerrada ou nao destinada a voce.'; end if;

  if not p_accept then
    update public.player_transactions set status='rejected',completed_at=now()
    where id=v_offer.id;
    return jsonb_build_object('accepted',false,'status','rejected');
  end if;

  if v_room.match_state is not null
     and coalesce(v_room.match_state->>'status','')='live' then
    raise exception 'Finalize a partida antes de concluir a transferencia.';
  end if;
  if exists(select 1 from public.auction_lots where room_id=p_room_id and status='open') then
    raise exception 'Finalize o leilao aberto antes de concluir a transferencia.';
  end if;

  select * into v_seller from public.participants
  where id=v_offer.seller_id and room_id=p_room_id;
  if not found then raise exception 'Vendedor nao encontrado.'; end if;

  select * into v_roster from public.roster
  where id=v_offer.roster_id and room_id=p_room_id
    and participant_id=v_seller.id and roster_status='active'
  for update;
  if not found then raise exception 'O jogador nao esta mais disponivel para venda.'; end if;

  -- A venda nao pode desmontar a composicao minima do elenco vendedor.
  -- Reservas podem ser negociadas; jogadores necessarios as quotas do 4-4-2, nao.
  v_required_position:=case v_roster.position
    when 'Goleiro' then 2 when 'Lateral-direito' then 2
    when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
    when 'Volante' then 2 when 'Meio-campo' then 3
    when 'Atacante' then 3 else 0 end;
  select count(*) into v_legend_count from public.roster
  where room_id=p_room_id and participant_id=v_seller.id
    and roster_status='active' and position=v_roster.position;
  if v_required_position=0 or v_legend_count<=v_required_position then
    raise exception 'Nao e permitido vender este jogador: ele e necessario para manter a composicao minima do seu elenco.';
  end if;

  select count(*) into v_roster_count from public.roster
  where room_id=p_room_id and participant_id=p_participant_id and roster_status='active';
  if v_roster_count>=23 then raise exception 'Seu elenco ja possui 23 jogadores.'; end if;

  if exists(select 1 from public.roster r
    where r.room_id=p_room_id and r.participant_id=p_participant_id and r.roster_status='active'
      and ((v_roster.player_id is not null and r.player_id=v_roster.player_id)
        or lower(trim(r.player_name))=lower(trim(v_roster.player_name)))) then
    raise exception 'Voce ja possui este jogador no elenco ativo.';
  end if;

  if exists(select 1 from (values
    ('Goleiro',2),('Lateral-direito',2),('Zagueiro',4),
    ('Lateral-esquerdo',2),('Volante',2),('Meio-campo',3),('Atacante',3)
  ) as quota(position,required_count)
  where (select count(*) from public.roster r
    where r.room_id=p_room_id and r.participant_id=p_participant_id
      and r.roster_status='active' and r.position=quota.position)<quota.required_count) then
    select count(*) into v_legend_count from public.roster
    where room_id=p_room_id and participant_id=p_participant_id
      and roster_status='active' and position=v_roster.position;
    v_required_position:=case v_roster.position
      when 'Goleiro' then 2 when 'Lateral-direito' then 2
      when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
      when 'Volante' then 2 when 'Meio-campo' then 3
      when 'Atacante' then 3 else 0 end;
    if v_legend_count>=v_required_position then
      raise exception 'A transferencia deve preencher primeiro uma vaga da composicao principal.';
    end if;
  end if;

  if coalesce(v_roster.is_legend,false) then
    select count(*) into v_legend_count from public.roster
    where room_id=p_room_id and participant_id=p_participant_id
      and roster_status='active' and is_legend;
    if v_legend_count>=3 then raise exception 'O limite de tres lendas ja foi atingido.'; end if;
  end if;

  if coalesce(v_roster.is_superstar,false) then
    select count(*) into v_superstar_count from public.roster
    where room_id=p_room_id and participant_id=p_participant_id
      and roster_status='active' and is_superstar;
    if v_superstar_count>=3 then raise exception 'O limite de tres superestrelas ja foi atingido.'; end if;
  end if;

  v_balance:=v_buyer.budget-v_buyer.spent+v_buyer.market_credit;
  if v_balance<v_offer.amount then raise exception 'Saldo insuficiente para aceitar esta proposta.'; end if;
  v_credit_used:=least(v_buyer.market_credit,v_offer.amount);
  v_budget_used:=v_offer.amount-v_credit_used;

  update public.participants set market_credit=market_credit-v_credit_used,
    spent=spent+v_budget_used where id=v_buyer.id;
  update public.participants set market_credit=market_credit+v_offer.amount where id=v_seller.id;
  update public.roster set participant_id=v_buyer.id,winning_bid=v_offer.amount,
    original_cost=v_offer.amount,updated_at=now() where id=v_roster.id;
  update public.player_transactions set status='accepted',completed_at=now() where id=v_offer.id;

  return jsonb_build_object('accepted',true,'amount',v_offer.amount,
    'buyer_id',v_buyer.id,'seller_id',v_seller.id,'roster_id',v_roster.id);
end;
$$;

create or replace function public.cancel_player_sale_offer(
  p_room_id uuid, p_participant_id uuid, p_transaction_id uuid
) returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_room public.rooms;
  v_seller public.participants;
  v_offer public.player_transactions;
begin
  if auth.uid() is null then raise exception 'Faca login para cancelar a proposta.'; end if;
  select * into v_room from public.rooms where id=p_room_id for update;
  if not found then raise exception 'Sala nao encontrada.'; end if;
  perform p.id from public.participants p
  where p.room_id=p_room_id order by p.id for update;
  select * into v_seller from public.participants
  where id=p_participant_id and room_id=p_room_id and user_id=auth.uid();
  if not found then raise exception 'Participante vendedor invalido para esta sala.'; end if;

  select * into v_offer from public.player_transactions
  where id=p_transaction_id and room_id=p_room_id and seller_id=p_participant_id
    and transaction_type='sale' and status='pending'
  for update;
  if not found then raise exception 'Proposta inexistente, encerrada ou nao pertence a voce.'; end if;
  update public.player_transactions set status='cancelled',completed_at=now() where id=v_offer.id;
  return jsonb_build_object('cancelled',true,'transaction_id',v_offer.id);
end;
$$;

create or replace function public.release_roster_player(
  p_room_id uuid, p_participant_id uuid, p_roster_id uuid
) returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_part public.participants;
  v_room public.rooms;
  v_roster public.roster;
  v_refund numeric(12,2);
  v_position_count integer;
  v_required_position integer;
begin
  if auth.uid() is null then raise exception 'Faca login para dispensar jogadores.'; end if;
  select * into v_room from public.rooms where id=p_room_id for update;
  if not found then raise exception 'Sala nao encontrada.'; end if;
  perform p.id from public.participants p
  where p.room_id=p_room_id order by p.id for update;
  select * into v_part from public.participants
  where id=p_participant_id and room_id=p_room_id and user_id=auth.uid();
  if not found then raise exception 'Participante invalido para esta sala.'; end if;

  if v_room.match_state is not null
     and coalesce(v_room.match_state->>'status','')='live' then
    raise exception 'Finalize a partida antes de dispensar jogadores.';
  end if;
  if exists(select 1 from public.auction_lots where room_id=p_room_id and status='open') then
    raise exception 'Finalize o leilao aberto antes de dispensar jogadores.';
  end if;

  select * into v_roster from public.roster
  where id=p_roster_id and room_id=p_room_id
    and participant_id=p_participant_id and roster_status='active'
  for update;
  if not found then raise exception 'Jogador nao pertence ao seu elenco ativo.'; end if;
  if exists(select 1 from public.player_transactions
    where roster_id=v_roster.id and transaction_type='sale' and status='pending') then
    raise exception 'Cancele ou resolva a proposta de venda antes da dispensa.';
  end if;

  -- A dispensa só pode retirar excedentes; protege as vagas mínimas do 4-4-2.
  v_required_position:=case v_roster.position
    when 'Goleiro' then 2 when 'Lateral-direito' then 2
    when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
    when 'Volante' then 2 when 'Meio-campo' then 3
    when 'Atacante' then 3 else 0 end;
  select count(*) into v_position_count from public.roster
  where room_id=p_room_id and participant_id=p_participant_id
    and roster_status='active' and position=v_roster.position;
  if v_required_position=0 or v_position_count<=v_required_position then
    raise exception 'Nao e permitido dispensar este jogador: ele e necessario para manter a composicao minima do seu elenco.';
  end if;

  v_refund:=coalesce(v_roster.original_cost,v_roster.winning_bid,0);
  update public.roster set roster_status='released',released_at=now(),updated_at=now()
  where id=v_roster.id;
  update public.participants set market_credit=market_credit+v_refund where id=v_part.id;
  insert into public.player_transactions
    (room_id,roster_id,transaction_type,seller_id,buyer_id,amount,status,completed_at)
  values (p_room_id,v_roster.id,'release',v_part.id,null,v_refund,'completed',now());
  return jsonb_build_object('released',true,'refund',v_refund,'roster_id',v_roster.id);
end;
$$;

-- Retira permissao das assinaturas antigas e libera somente as novas para usuarios autenticados.
revoke all on function public.create_player_sale_offer(uuid,uuid,numeric) from public, anon, authenticated;
revoke all on function public.respond_player_sale_offer(uuid,boolean) from public, anon, authenticated;
revoke all on function public.cancel_player_sale_offer(uuid) from public, anon, authenticated;
revoke all on function public.release_roster_player(uuid) from public, anon, authenticated;
revoke all on function public.create_player_sale_offer(uuid,uuid,uuid,uuid,numeric) from public, anon;
revoke all on function public.respond_player_sale_offer(uuid,uuid,uuid,boolean) from public, anon;
revoke all on function public.cancel_player_sale_offer(uuid,uuid,uuid) from public, anon;
revoke all on function public.release_roster_player(uuid,uuid,uuid) from public, anon;
grant execute on function public.create_player_sale_offer(uuid,uuid,uuid,uuid,numeric) to authenticated;
grant execute on function public.respond_player_sale_offer(uuid,uuid,uuid,boolean) to authenticated;
grant execute on function public.cancel_player_sale_offer(uuid,uuid,uuid) to authenticated;
grant execute on function public.release_roster_player(uuid,uuid,uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
