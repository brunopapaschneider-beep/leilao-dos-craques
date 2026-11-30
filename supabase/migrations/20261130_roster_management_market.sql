-- LEILAO DOS CRAQUES - gestao do elenco e mercado
-- Migration-base. Aplicar somente depois da revisao da interface que filtra roster_status='active'.
-- Nao apaga nem reescreve o historico de partidas ou os registros antigos do elenco.

begin;

alter table public.roster
  add column if not exists roster_status text not null default 'active',
  add column if not exists original_cost numeric(12,2),
  add column if not exists released_at timestamptz,
  add column if not exists updated_at timestamptz not null default now();

alter table public.roster
  drop constraint if exists roster_roster_status_check;
alter table public.roster
  add constraint roster_roster_status_check
  check (roster_status in ('active','sold','released'));

update public.roster
set original_cost = coalesce(original_cost, winning_bid, 0)
where original_cost is null;

alter table public.participants
  add column if not exists market_credit numeric(12,2) not null default 0;

alter table public.participants
  drop constraint if exists participants_market_credit_nonnegative;
alter table public.participants
  add constraint participants_market_credit_nonnegative
  check (market_credit >= 0);

-- Preserva o custo original para dispensas futuras, inclusive em novas contratacoes.
create or replace function public.set_roster_original_cost()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.original_cost is null then
    new.original_cost := coalesce(new.winning_bid,0);
  end if;
  return new;
end;
$$;

drop trigger if exists trg_set_roster_original_cost on public.roster;
create trigger trg_set_roster_original_cost
before insert on public.roster
for each row execute function public.set_roster_original_cost();

-- Impede contratar ou transferir jogadores para posicoes excedentes
-- enquanto ainda existir alguma vaga na composicao principal de 18 atletas.
create or replace function public.guard_roster_position_quota()
returns trigger
language plpgsql
security definer
set search_path = public
as $
declare
  v_position_count integer;
  v_required integer;
  v_exclude_id uuid;
begin
  if coalesce(new.roster_status, 'active') <> 'active' then
    return new;
  end if;

  if tg_op = 'UPDATE' then
    v_exclude_id := old.id;
  end if;

  -- Serializa alteracoes do mesmo elenco antes de contar as vagas.
  perform 1
  from public.participants p
  where p.id = new.participant_id
    and p.room_id = new.room_id
  for update;
  if not found then
    raise exception 'Participante invalido para este elenco.';
  end if;

  if (
    select count(*)
    from public.roster r
    where r.room_id = new.room_id
      and r.participant_id = new.participant_id
      and coalesce(r.roster_status, 'active') = 'active'
      and (v_exclude_id is null or r.id <> v_exclude_id)
  ) < 18 and exists (
    select 1
    from (values
      ('Goleiro',2),('Lateral-direito',2),('Zagueiro',4),
      ('Lateral-esquerdo',2),('Volante',2),('Meio-campo',3),('Atacante',3)
    ) as quota(position, required_count)
    where (
      select count(*)
      from public.roster r
      where r.room_id = new.room_id
        and r.participant_id = new.participant_id
        and coalesce(r.roster_status, 'active') = 'active'
        and r.position = quota.position
        and (v_exclude_id is null or r.id <> v_exclude_id)
    ) < quota.required_count
  ) then
    v_required := case new.position
      when 'Goleiro' then 2 when 'Lateral-direito' then 2
      when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
      when 'Volante' then 2 when 'Meio-campo' then 3
      when 'Atacante' then 3 else 0 end;

    select count(*) into v_position_count
    from public.roster r
    where r.room_id = new.room_id
      and r.participant_id = new.participant_id
      and coalesce(r.roster_status, 'active') = 'active'
      and r.position = new.position
      and (v_exclude_id is null or r.id <> v_exclude_id);

    if v_required = 0 or v_position_count >= v_required then
      raise exception 'Priorize as vagas pendentes da composicao principal antes de contratar reservas.';
    end if;
  end if;

  return new;
end;
$;

drop trigger if exists trg_guard_roster_position_quota on public.roster;
create trigger trg_guard_roster_position_quota
before insert or update of participant_id, position, roster_status
on public.roster
for each row execute function public.guard_roster_position_quota();

create index if not exists idx_roster_active_participant
  on public.roster(room_id, participant_id, position)
  where roster_status = 'active';

create table if not exists public.player_transactions (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  roster_id uuid not null references public.roster(id),
  transaction_type text not null check (transaction_type in ('sale','release')),
  seller_id uuid not null references public.participants(id),
  buyer_id uuid references public.participants(id),
  amount numeric(12,2) not null check (amount >= 0),
  status text not null default 'pending'
    check (status in ('pending','accepted','rejected','cancelled','completed')),
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  check (
    (transaction_type = 'sale' and buyer_id is not null and amount > 0)
    or (transaction_type = 'release' and buyer_id is null)
  )
);

create index if not exists idx_player_transactions_room
  on public.player_transactions(room_id, created_at desc);
create unique index if not exists idx_one_pending_sale_per_roster
  on public.player_transactions(roster_id)
  where transaction_type = 'sale' and status = 'pending';

alter table public.player_transactions enable row level security;
drop policy if exists "room members read player transactions" on public.player_transactions;
create policy "room members read player transactions"
  on public.player_transactions for select to authenticated
  using (public.is_room_member(room_id));

revoke all on public.player_transactions from anon, authenticated;
grant select on public.player_transactions to authenticated;
grant select (market_credit) on public.participants to authenticated;

-- Cria uma proposta de venda. O preco e definido manualmente pelo proprietario.
create or replace function public.create_player_sale_offer(
  p_roster_id uuid,
  p_buyer_id uuid,
  p_asking_price numeric
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_seller public.participants;
  v_buyer public.participants;
  v_roster public.roster;
  v_room public.rooms;
  v_room_id uuid;
  v_offer uuid;
begin
  if auth.uid() is null then raise exception 'Faca login para negociar jogadores.'; end if;
  if p_asking_price is null or p_asking_price <= 0 then
    raise exception 'Informe um valor de venda maior que zero.';
  end if;

  select room_id into v_room_id
  from public.participants
  where user_id = auth.uid()
  order by created_at desc
  limit 1;
  if v_room_id is null then raise exception 'Participante vendedor nao encontrado.'; end if;

  -- Todas as operacoes do mercado bloqueiam primeiro a sala, evitando deadlocks cruzados.
  select * into v_room from public.rooms where id = v_room_id for update;
  if not found then raise exception 'Sala nao encontrada.'; end if;

  select * into v_seller
  from public.participants
  where user_id = auth.uid() and room_id = v_room_id
  order by created_at desc
  limit 1
  for update;

  select * into v_roster
  from public.roster
  where id = p_roster_id
    and room_id = v_seller.room_id
    and participant_id = v_seller.id
    and roster_status = 'active'
  for update;
  if not found then raise exception 'Jogador nao pertence ao seu elenco ativo.'; end if;

  select * into v_buyer
  from public.participants
  where id = p_buyer_id and room_id = v_seller.room_id
    and id <> v_seller.id;
  if not found then raise exception 'Comprador invalido para esta sala.'; end if;

  if v_room.match_state is not null
     and coalesce(v_room.match_state->>'status','') = 'live' then
    raise exception 'Finalize a partida antes de negociar jogadores.';
  end if;

  if exists (
    select 1 from public.player_transactions
    where roster_id = p_roster_id
      and transaction_type = 'sale'
      and status = 'pending'
  ) then
    raise exception 'Este jogador ja possui uma proposta pendente.';
  end if;

  insert into public.player_transactions
    (room_id, roster_id, transaction_type, seller_id, buyer_id, amount)
  values
    (v_seller.room_id, p_roster_id, 'sale', v_seller.id, v_buyer.id, p_asking_price)
  returning id into v_offer;

  return v_offer;
end;
$$;

-- Comprador aceita ou recusa. Na aceitacao, a transferencia e atomica.
-- Creditos de mercado sao consumidos antes do orcamento original.
create or replace function public.respond_player_sale_offer(
  p_transaction_id uuid,
  p_accept boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public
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
  v_room_id uuid;
  v_legend_count integer;
  v_roster_count integer;
begin
  if auth.uid() is null then raise exception 'Faca login para responder a proposta.'; end if;

  select pt.room_id into v_room_id
  from public.player_transactions pt
  join public.participants p on p.id = pt.buyer_id
  where pt.id = p_transaction_id
    and p.user_id = auth.uid()
    and pt.transaction_type = 'sale'
    and pt.status = 'pending';
  if v_room_id is null then
    raise exception 'Proposta inexistente, encerrada ou nao destinada a voce.';
  end if;

  select * into v_room from public.rooms where id = v_room_id for update;
  if not found then raise exception 'Sala nao encontrada.'; end if;

  select * into v_buyer
  from public.participants
  where user_id = auth.uid() and room_id = v_room_id
  order by created_at desc
  limit 1
  for update;
  if not found then raise exception 'Comprador nao encontrado.'; end if;

  select * into v_offer
  from public.player_transactions
  where id = p_transaction_id
    and room_id = v_buyer.room_id
    and buyer_id = v_buyer.id
    and transaction_type = 'sale'
    and status = 'pending'
  for update;
  if not found then raise exception 'Proposta inexistente, encerrada ou nao destinada a voce.'; end if;

  if not p_accept then
    update public.player_transactions
    set status = 'rejected', completed_at = now()
    where id = v_offer.id;
    return jsonb_build_object('accepted', false, 'status', 'rejected');
  end if;

  if v_room.match_state is not null
     and coalesce(v_room.match_state->>'status','') = 'live' then
    raise exception 'Finalize a partida antes de concluir a transferencia.';
  end if;
  if exists (select 1 from public.auction_lots where room_id=v_buyer.room_id and status='open') then
    raise exception 'Finalize o leilao aberto antes de concluir a transferencia.';
  end if;

  select * into v_seller
  from public.participants
  where id = v_offer.seller_id and room_id = v_buyer.room_id
  for update;
  if not found then raise exception 'Vendedor nao encontrado.'; end if;

  select * into v_roster
  from public.roster
  where id = v_offer.roster_id
    and room_id = v_buyer.room_id
    and participant_id = v_seller.id
    and roster_status = 'active'
  for update;
  if not found then raise exception 'O jogador nao esta mais disponivel para venda.'; end if;

  select count(*) into v_roster_count
  from public.roster
  where room_id = v_buyer.room_id
    and participant_id = v_buyer.id
    and roster_status = 'active';
  if v_roster_count >= 23 then raise exception 'Seu elenco ja possui 23 jogadores.'; end if;

  if exists (
    select 1 from public.roster r
    where r.room_id=v_buyer.room_id
      and r.participant_id=v_buyer.id
      and r.roster_status='active'
      and (
        (v_roster.player_id is not null and r.player_id=v_roster.player_id)
        or lower(trim(r.player_name))=lower(trim(v_roster.player_name))
      )
  ) then
    raise exception 'Voce ja possui este jogador no elenco ativo.';
  end if;

  if exists (
    select 1 from (values
      ('Goleiro',2),('Lateral-direito',2),('Zagueiro',4),
      ('Lateral-esquerdo',2),('Volante',2),('Meio-campo',3),('Atacante',3)
    ) as quota(position,required_count)
    where (select count(*) from public.roster r
      where r.room_id=v_buyer.room_id and r.participant_id=v_buyer.id
        and r.roster_status='active' and r.position=quota.position) < quota.required_count
  ) then
    select count(*) into v_legend_count
    from public.roster
    where room_id = v_buyer.room_id
      and participant_id = v_buyer.id
      and roster_status = 'active'
      and position = v_roster.position;
    if v_legend_count >= case v_roster.position
      when 'Goleiro' then 2 when 'Lateral-direito' then 2
      when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
      when 'Volante' then 2 when 'Meio-campo' then 3
      when 'Atacante' then 3 else 0 end then
      raise exception 'A transferencia deve preencher primeiro uma vaga da composicao principal.';
    end if;
  end if;

  if coalesce(v_roster.is_legend, false) then
    select count(*) into v_legend_count
    from public.roster
    where room_id = v_buyer.room_id
      and participant_id = v_buyer.id
      and roster_status = 'active'
      and is_legend;
    if v_legend_count >= 3 then
      raise exception 'O limite de tres lendas ja foi atingido.';
    end if;
  end if;

  v_balance := v_buyer.budget - v_buyer.spent + v_buyer.market_credit;
  if v_balance < v_offer.amount then
    raise exception 'Saldo insuficiente para aceitar esta proposta.';
  end if;

  v_credit_used := least(v_buyer.market_credit, v_offer.amount);
  v_budget_used := v_offer.amount - v_credit_used;

  update public.participants
  set market_credit = market_credit - v_credit_used,
      spent = spent + v_budget_used
  where id = v_buyer.id;

  update public.participants
  set market_credit = market_credit + v_offer.amount
  where id = v_seller.id;

  update public.roster
  set participant_id = v_buyer.id,
      winning_bid = v_offer.amount,
      original_cost = v_offer.amount,
      updated_at = now()
  where id = v_roster.id;

  update public.player_transactions
  set status = 'accepted', completed_at = now()
  where id = v_offer.id;

  return jsonb_build_object(
    'accepted', true,
    'amount', v_offer.amount,
    'buyer_id', v_buyer.id,
    'seller_id', v_seller.id,
    'roster_id', v_roster.id
  );
end;
$$;

-- O vendedor pode cancelar sua proposta enquanto ela estiver pendente.
create or replace function public.cancel_player_sale_offer(p_transaction_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_room_id uuid;
  v_room public.rooms;
  v_offer public.player_transactions;
begin
  if auth.uid() is null then raise exception 'Faca login para cancelar a proposta.'; end if;

  select pt.room_id into v_room_id
  from public.player_transactions pt
  join public.participants p on p.id=pt.seller_id
  where pt.id=p_transaction_id
    and p.user_id=auth.uid()
    and pt.transaction_type='sale'
    and pt.status='pending';
  if v_room_id is null then
    raise exception 'Proposta inexistente, encerrada ou nao pertence a voce.';
  end if;

  select * into v_room from public.rooms where id=v_room_id for update;
  select * into v_offer from public.player_transactions
  where id=p_transaction_id and room_id=v_room_id
    and transaction_type='sale' and status='pending'
  for update;
  if not found then raise exception 'A proposta ja foi respondida.'; end if;

  update public.player_transactions
  set status='cancelled',completed_at=now()
  where id=v_offer.id;
  return jsonb_build_object('cancelled',true,'transaction_id',v_offer.id);
end;
$$;

-- Dispensa: devolve 100% do custo original como credito de mercado.
create or replace function public.release_roster_player(p_roster_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_part public.participants;
  v_room public.rooms;
  v_roster public.roster;
  v_refund numeric(12,2);
  v_room_id uuid;
begin
  if auth.uid() is null then raise exception 'Faca login para dispensar jogadores.'; end if;

  select room_id into v_room_id
  from public.participants
  where user_id = auth.uid()
  order by created_at desc
  limit 1;
  if v_room_id is null then raise exception 'Participante nao encontrado.'; end if;

  select * into v_room from public.rooms where id = v_room_id for update;
  if not found then raise exception 'Sala nao encontrada.'; end if;

  select * into v_part
  from public.participants
  where user_id = auth.uid() and room_id = v_room_id
  order by created_at desc
  limit 1
  for update;
  if v_room.match_state is not null
     and coalesce(v_room.match_state->>'status','') = 'live' then
    raise exception 'Finalize a partida antes de dispensar jogadores.';
  end if;
  if exists (select 1 from public.auction_lots where room_id=v_part.room_id and status='open') then
    raise exception 'Finalize o leilao aberto antes de dispensar jogadores.';
  end if;

  select * into v_roster
  from public.roster
  where id = p_roster_id
    and room_id = v_part.room_id
    and participant_id = v_part.id
    and roster_status = 'active'
  for update;
  if not found then raise exception 'Jogador nao pertence ao seu elenco ativo.'; end if;

  if exists (
    select 1 from public.player_transactions
    where roster_id = v_roster.id
      and transaction_type = 'sale'
      and status = 'pending'
  ) then
    raise exception 'Cancele ou resolva a proposta de venda antes da dispensa.';
  end if;

  v_refund := coalesce(v_roster.original_cost, v_roster.winning_bid, 0);

  update public.roster
  set roster_status = 'released',
      released_at = now(),
      updated_at = now()
  where id = v_roster.id;

  update public.participants
  set market_credit = market_credit + v_refund
  where id = v_part.id;

  insert into public.player_transactions
    (room_id, roster_id, transaction_type, seller_id, buyer_id, amount, status, completed_at)
  values
    (v_part.room_id, v_roster.id, 'release', v_part.id, null, v_refund, 'completed', now());

  return jsonb_build_object(
    'released', true,
    'refund', v_refund,
    'roster_id', v_roster.id
  );
end;
$$;

revoke all on function public.create_player_sale_offer(uuid, uuid, numeric) from public;
revoke all on function public.respond_player_sale_offer(uuid, boolean) from public;
revoke all on function public.cancel_player_sale_offer(uuid) from public;
revoke all on function public.release_roster_player(uuid) from public;
grant execute on function public.create_player_sale_offer(uuid, uuid, numeric) to authenticated;
grant execute on function public.respond_player_sale_offer(uuid, boolean) to authenticated;
grant execute on function public.cancel_player_sale_offer(uuid) to authenticated;
grant execute on function public.release_roster_player(uuid) to authenticated;


-- Reposicao por escolha do catalogo: abre um lote normal para uma vaga do elenco.
create or replace function public.open_replacement_auction_lot(p_player_id text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_part public.participants;
  v_room public.rooms;
  v_player public.player_catalog;
  v_lot public.auction_lots;
  v_count integer;
  v_position_count integer;
  v_required integer;
begin
  if auth.uid() is null then raise exception 'Faca login para abrir uma reposicao.'; end if;
  select * into v_part from public.participants
  where user_id=auth.uid()
  order by created_at desc limit 1;
  if not found then raise exception 'Participante nao encontrado.'; end if;
  select * into v_room from public.rooms where id=v_part.room_id for update;
  if (select count(*) from public.participants where room_id=v_part.room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;
  if v_part.budget-v_part.spent+v_part.market_credit < 1 then
    raise exception 'Saldo insuficiente: o lance inicial de reposicao e R$ 1,00.';
  end if;
  if v_room.match_state is not null
     and coalesce(v_room.match_state->>'status','') = 'live' then
    raise exception 'Finalize a partida antes de abrir uma reposicao.';
  end if;
  if exists(select 1 from public.auction_lots where room_id=v_part.room_id and status='open') then
    raise exception 'Finalize o lote atual antes de abrir uma reposicao.';
  end if;
  select * into v_player from public.player_catalog
  where id=p_player_id and active and upper(trim(nationality))='BRASIL';
  if not found then raise exception 'Jogador indisponivel no catalogo brasileiro.'; end if;
  if exists(
    select 1 from public.roster r
    where r.room_id=v_part.room_id and r.roster_status='active'
      and lower(trim(r.player_name))=lower(trim(v_player.player_name))
  ) then raise exception 'Este jogador ja esta em um dos elencos ativos.'; end if;
  select count(*) into v_count from public.roster
  where room_id=v_part.room_id and participant_id=v_part.id and roster_status='active';
  if v_count>=23 then raise exception 'Seu elenco ja possui 23 jogadores ativos.'; end if;
  if v_player.is_legend and (
    select count(*) from public.roster r
    where r.room_id=v_part.room_id and r.participant_id=v_part.id
      and r.roster_status='active' and r.is_legend
  ) >= 3 then
    raise exception 'Voce ja atingiu o limite de tres lendas.';
  end if;

  select count(*) into v_position_count from public.roster
  where room_id=v_part.room_id and participant_id=v_part.id
    and roster_status='active' and position=v_player.position;
  v_required:=case v_player.position
    when 'Goleiro' then 2 when 'Lateral-direito' then 2
    when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
    when 'Volante' then 2 when 'Meio-campo' then 3
    when 'Atacante' then 3 else 0 end;
  if v_count < 18 and exists (
    select 1 from (values
      ('Goleiro',2),('Lateral-direito',2),('Zagueiro',4),
      ('Lateral-esquerdo',2),('Volante',2),('Meio-campo',3),('Atacante',3)
    ) as quota(position,required_count)
    where (select count(*) from public.roster r
      where r.room_id=v_part.room_id and r.participant_id=v_part.id
        and r.roster_status='active' and r.position=quota.position) < quota.required_count
  ) and v_position_count>=v_required then
    raise exception 'A reposicao deve preencher primeiro uma vaga da composicao principal.';
  end if;

  if exists (
    select 1 from public.participants other_participant
    where other_participant.room_id = v_part.room_id
      and other_participant.id <> v_part.id
      and (select count(*) from public.roster r
           where r.participant_id = other_participant.id and r.roster_status='active') < 18
      and (select count(*) from public.roster r
           where r.participant_id = other_participant.id and r.roster_status='active'
             and r.position = v_player.position) >= case v_player.position
               when 'Goleiro' then 2 when 'Lateral-direito' then 2
               when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
               when 'Volante' then 2 when 'Meio-campo' then 3
               when 'Atacante' then 3 else 0 end
  ) then
    raise exception 'Este jogador nao atende a uma vaga principal do adversario; escolha outra reposicao.';
  end if;

  insert into public.auction_lots
    (room_id,player_id,player_name,position,nationality,wiki_title,rating,
     is_superstar,is_legend,starting_bid,current_bid)
  values
    (v_part.room_id,v_player.id,v_player.player_name,v_player.position,
     v_player.nationality,v_player.wiki_title,v_player.rating,
     v_player.is_superstar,v_player.is_legend,1,1)
  returning * into v_lot;
  update public.rooms set status='active' where id=v_part.room_id;
  return v_lot.id;
end;
$$;

grant execute on function public.open_replacement_auction_lot(text) to authenticated;

-- Os fluxos de lance tambem reconhecem o credito recebido em vendas e dispensas.
create or replace function public.place_auction_bid(p_amount numeric)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_part public.participants;
  v_other public.participants;
  v_lot public.auction_lots;
  v_room public.rooms;
  v_my_setting public.lot_proxy_settings;
  v_other_setting public.lot_proxy_settings;
  v_min numeric;
  v_auto_price numeric;
begin
  if auth.uid() is null then raise exception 'Faça login primeiro.'; end if;
  select * into v_part from public.participants
  where user_id=auth.uid() order by created_at desc limit 1 for update;
  if not found then raise exception 'Participante não encontrado.'; end if;

  select * into v_lot from public.auction_lots
  where room_id=v_part.room_id and status='open' order by created_at desc limit 1 for update;
  if not found then raise exception 'Não há lote aberto.'; end if;
  if v_lot.awaiting_response_from is not null then
    raise exception 'A disputa está aguardando a decisão do participante que teve seu limite superado.';
  end if;
  select * into v_room from public.rooms where id=v_part.room_id;
  select * into v_my_setting from public.lot_proxy_settings
  where lot_id=v_lot.id and participant_id=v_part.id;
  if not found or v_my_setting.bid_mode<>'manual' then
    raise exception 'Ative o modo manual neste jogador antes de enviar lances manuais.';
  end if;
  if p_amount is null or p_amount<>trunc(p_amount) then
    raise exception 'Somente lances com valores inteiros são aceitos.';
  end if;
  if v_lot.current_winner=v_part.id then raise exception 'Você já possui o maior lance.'; end if;
  v_min:=case when v_lot.current_winner is null then v_lot.starting_bid
              else v_lot.current_bid+greatest(1,ceil(v_room.increment)) end;
  if p_amount<v_min then raise exception 'Lance inválido. O próximo lance inteiro mínimo é %.',v_min; end if;
  if p_amount>(v_part.budget-v_part.spent+v_part.market_credit) then raise exception 'Saldo insuficiente.'; end if;

  update public.auction_lots set current_bid=p_amount,current_winner=v_part.id where id=v_lot.id;
  insert into public.bids(lot_id,participant_id,amount) values(v_lot.id,v_part.id,p_amount);
  update public.participants set passed_lot_id=null where id=v_part.id;

  select * into v_other from public.participants
  where room_id=v_part.room_id and id<>v_part.id order by created_at limit 1;
  if found then
    select * into v_other_setting from public.lot_proxy_settings
    where lot_id=v_lot.id and participant_id=v_other.id;
    if found and v_other_setting.bid_mode='automatic' then
      v_auto_price:=p_amount+v_other_setting.increment;
      if v_auto_price<=v_other_setting.max_bid
         and v_auto_price<=(v_other.budget-v_other.spent+v_other.market_credit) then
        update public.auction_lots set current_bid=v_auto_price,current_winner=v_other.id where id=v_lot.id;
        insert into public.bids(lot_id,participant_id,amount) values(v_lot.id,v_other.id,v_auto_price);
        update public.participants set passed_lot_id=null where id=v_other.id;
        return jsonb_build_object('accepted',true,'automatic_reply',true,'current_bid',v_auto_price);
      else
        update public.auction_lots
        set awaiting_response_from=v_other.id, awaiting_response_at=now()
        where id=v_lot.id;
        return jsonb_build_object('accepted',true,'awaiting_response',true,'current_bid',p_amount);
      end if;
    end if;
  end if;
  return jsonb_build_object('accepted',true,'amount',p_amount,'automatic_reply',false);
end;
$$;

create or replace function public.save_lot_proxy(
  p_lot_id uuid,
  p_max_bid numeric,
  p_increment numeric,
  p_mode text default 'automatic'
)
returns jsonb
language plpgsql security definer set search_path=public
as $$
declare
  v_part public.participants;
  v_other public.participants;
  v_lot public.auction_lots;
  v_my public.lot_proxy_settings;
  v_other_setting public.lot_proxy_settings;
  v_winner public.participants;
  v_loser public.participants;
  v_winner_setting public.lot_proxy_settings;
  v_loser_setting public.lot_proxy_settings;
  v_price numeric(12,2);
begin
  if auth.uid() is null then raise exception 'Faça login primeiro.'; end if;
  if p_mode not in ('automatic','manual') then raise exception 'Modo de lance inválido.'; end if;

  select * into v_part from public.participants
  where user_id=auth.uid() order by created_at desc limit 1 for update;
  if not found then raise exception 'Participante não encontrado.'; end if;

  select * into v_lot from public.auction_lots
  where id=p_lot_id and room_id=v_part.room_id for update;
  if not found or v_lot.status <> 'open' then raise exception 'Este lote não está aberto.'; end if;

  if p_increment is null or p_increment < 1 or p_increment <> trunc(p_increment) then
    raise exception 'O incremento deve ser um número inteiro maior ou igual a 1.';
  end if;

  if p_mode='automatic' then
    if p_max_bid is null or p_max_bid < v_lot.starting_bid
       or p_max_bid <> trunc(p_max_bid)
       or p_max_bid > (v_part.budget-v_part.spent+v_part.market_credit) then
      raise exception 'O máximo automático deve ser inteiro, cobrir o lance inicial e respeitar seu saldo.';
    end if;
  else
    p_max_bid := null;
  end if;

  insert into public.lot_proxy_settings(lot_id,participant_id,max_bid,increment,bid_mode)
  values(p_lot_id,v_part.id,p_max_bid,p_increment,p_mode)
  on conflict (lot_id,participant_id) do update
    set max_bid=excluded.max_bid, increment=excluded.increment,
        bid_mode=excluded.bid_mode, updated_at=now()
  returning * into v_my;

  select * into v_other from public.participants
  where room_id=v_part.room_id and id<>v_part.id
  order by created_at limit 1;
  if not found then
    return jsonb_build_object('accepted',true,'waiting_for_opponent',true,'mode',p_mode);
  end if;

  select * into v_other_setting from public.lot_proxy_settings
  where lot_id=p_lot_id and participant_id=v_other.id;

  if not found then
    return jsonb_build_object('accepted',true,'waiting_for_opponent',true,'mode',p_mode);
  end if;

  -- Dois automáticos: liquida a disputa imediatamente pelo menor preço necessário.
  if v_my.bid_mode='automatic' and v_other_setting.bid_mode='automatic' then
    if v_my.max_bid > v_other_setting.max_bid
       or (v_my.max_bid=v_other_setting.max_bid and v_my.created_at<=v_other_setting.created_at) then
      v_winner:=v_part; v_loser:=v_other;
      v_winner_setting:=v_my; v_loser_setting:=v_other_setting;
    else
      v_winner:=v_other; v_loser:=v_part;
      v_winner_setting:=v_other_setting; v_loser_setting:=v_my;
    end if;

    v_price:=greatest(v_lot.starting_bid,v_loser_setting.max_bid+v_winner_setting.increment);
    if v_lot.current_winner=v_loser.id then
      v_price:=greatest(v_price,v_lot.current_bid+v_winner_setting.increment);
    end if;

    if v_price<=v_winner_setting.max_bid
       and v_price<=(v_winner.budget-v_winner.spent+v_winner.market_credit) then
      update public.auction_lots set current_bid=v_price,current_winner=v_winner.id where id=v_lot.id;
      insert into public.bids(lot_id,participant_id,amount) values(v_lot.id,v_winner.id,v_price);
      update public.participants set passed_lot_id=null where id in (v_part.id,v_other.id);
      return jsonb_build_object('accepted',true,'resolved',true,'covered',true,
        'current_bid',v_price,'you_won',(v_winner.id=v_part.id));
    else
      return jsonb_build_object('accepted',true,'resolved',false,'covered',false,
        'waiting_for_manual',true);
    end if;
  end if;

  -- Se um modo automático for configurado depois de um lance manual,
  -- ele responde imediatamente se ainda tiver teto e saldo.
  if v_my.bid_mode='automatic' and v_lot.current_winner=v_other.id then
    v_price:=v_lot.current_bid+v_my.increment;
    if v_price<=v_my.max_bid and v_price<=(v_part.budget-v_part.spent+v_part.market_credit) then
      update public.auction_lots set current_bid=v_price,current_winner=v_part.id where id=v_lot.id;
      insert into public.bids(lot_id,participant_id,amount) values(v_lot.id,v_part.id,v_price);
      return jsonb_build_object('accepted',true,'automatic_reply',true,'current_bid',v_price);
    end if;
  elsif v_other_setting.bid_mode='automatic' and v_lot.current_winner=v_part.id then
    v_price:=v_lot.current_bid+v_other_setting.increment;
    if v_price<=v_other_setting.max_bid and v_price<=(v_other.budget-v_other.spent+v_other.market_credit) then
      update public.auction_lots set current_bid=v_price,current_winner=v_other.id where id=v_lot.id;
      insert into public.bids(lot_id,participant_id,amount) values(v_lot.id,v_other.id,v_price);
      return jsonb_build_object('accepted',true,'automatic_reply',true,'current_bid',v_price);
    end if;
  end if;

  return jsonb_build_object('accepted',true,'resolved',false,'mixed_modes',true);
end;
$$;

create or replace function public.respond_to_overbid(
  p_action text,
  p_new_max numeric default null
)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_part public.participants;
  v_lot public.auction_lots;
  v_setting public.lot_proxy_settings;
  v_min numeric;
  v_price numeric;
begin
  if auth.uid() is null then raise exception 'Faça login primeiro.'; end if;
  if p_action not in ('manual','automatic','decline') then raise exception 'Decisão inválida.'; end if;

  select * into v_part from public.participants
  where user_id=auth.uid() order by created_at desc limit 1 for update;
  if not found then raise exception 'Participante não encontrado.'; end if;

  select * into v_lot from public.auction_lots
  where room_id=v_part.room_id and status='open' order by created_at desc limit 1 for update;
  if not found or v_lot.awaiting_response_from is distinct from v_part.id then
    raise exception 'Não há uma decisão pendente para você.';
  end if;
  select * into v_setting from public.lot_proxy_settings
  where lot_id=v_lot.id and participant_id=v_part.id for update;
  if not found then raise exception 'Configuração de lance não encontrada.'; end if;

  if p_action='decline' then
    update public.auction_lots
    set status='sold', closed_at=now(), awaiting_response_from=null, awaiting_response_at=null
    where id=v_lot.id and current_winner is not null;
    if v_lot.current_winner is null then raise exception 'Não há lance vencedor para confirmar.'; end if;
    update public.participants
    set market_credit = market_credit - least(market_credit,v_lot.current_bid),
        spent = spent + greatest(0,v_lot.current_bid-market_credit)
    where id=v_lot.current_winner;
    insert into public.roster(room_id,participant_id,player_name,position,winning_bid)
    values(v_part.room_id,v_lot.current_winner,v_lot.player_name,v_lot.position,v_lot.current_bid);
    return jsonb_build_object('accepted',true,'declined',true,'closed',true,'winner',v_lot.current_winner);
  elsif p_action='manual' then
    update public.lot_proxy_settings set bid_mode='manual', max_bid=null, updated_at=now()
    where lot_id=v_lot.id and participant_id=v_part.id;
    update public.auction_lots set awaiting_response_from=null, awaiting_response_at=null where id=v_lot.id;
    return jsonb_build_object('accepted',true,'mode','manual','waiting_for_manual_bid',true);
  else
    if p_new_max is null or p_new_max<>trunc(p_new_max)
       or p_new_max<=v_lot.current_bid
       or p_new_max>(v_part.budget-v_part.spent+v_part.market_credit) then
      raise exception 'Novo máximo deve ser inteiro, maior que o lance atual e respeitar seu saldo.';
    end if;
    v_min:=v_lot.current_bid+greatest(1,v_setting.increment);
    if v_min>p_new_max then raise exception 'Novo máximo insuficiente para cobrir o próximo lance mínimo de %.',v_min; end if;
    v_price:=v_min;
    update public.lot_proxy_settings
    set max_bid=p_new_max, bid_mode='automatic', updated_at=now()
    where lot_id=v_lot.id and participant_id=v_part.id;
    update public.auction_lots
    set current_bid=v_price,current_winner=v_part.id,
        awaiting_response_from=null,awaiting_response_at=null
    where id=v_lot.id;
    insert into public.bids(lot_id,participant_id,amount) values(v_lot.id,v_part.id,v_price);
    return jsonb_build_object('accepted',true,'mode','automatic','current_bid',v_price);
  end if;
end;
$$;

-- Encerramento do lote com consumo do credito de mercado antes do orcamento base.
create or replace function public.pass_auction_lot()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_part public.participants;
  v_lot public.auction_lots;
  v_count integer;
begin
  if auth.uid() is null then raise exception 'Faca login primeiro.'; end if;

  select * into v_part from public.participants
  where user_id=auth.uid()
  order by created_at desc limit 1
  for update;
  if not found then raise exception 'Participante nao encontrado.'; end if;

  select * into v_lot from public.auction_lots
  where room_id=v_part.room_id and status='open'
  order by created_at desc limit 1
  for update;
  if not found then raise exception 'Nao ha lote aberto.'; end if;

  if v_lot.current_winner is not null then
    if v_lot.current_winner=v_part.id then
      raise exception 'Voce esta com o maior lance; aguarde o adversario passar ou cobrir.';
    end if;
    update public.auction_lots
    set status='sold',closed_at=now(),awaiting_response_from=null,awaiting_response_at=null
    where id=v_lot.id;
    update public.participants
    set market_credit=market_credit-least(market_credit,v_lot.current_bid),
        spent=spent+greatest(0,v_lot.current_bid-market_credit)
    where id=v_lot.current_winner;
    insert into public.roster(room_id,participant_id,player_name,position,winning_bid)
    values(v_part.room_id,v_lot.current_winner,v_lot.player_name,v_lot.position,v_lot.current_bid);
    return jsonb_build_object('passed',true,'closed',true,'winner',v_lot.current_winner);
  end if;

  update public.participants set passed_lot_id=v_lot.id where id=v_part.id;
  select count(*) into v_count from public.participants
  where room_id=v_part.room_id and passed_lot_id=v_lot.id;
  if v_count>=2 then
    update public.auction_lots set status='unsold',closed_at=now() where id=v_lot.id;
  end if;
  return jsonb_build_object('passed',true,'closed',v_count>=2);
end;
$$;

grant execute on function public.pass_auction_lot() to authenticated;

-- As travas de lendas e os sorteios consideram apenas atletas ativos.
create or replace function public.guard_legend_roster_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_legend boolean;
  v_count integer;
  v_exclude_id uuid;
begin
  if tg_op = 'UPDATE' then
    v_exclude_id := old.id;
    -- Preserva linhas lendárias históricas já existentes no mesmo elenco.
    -- A trava vale para novas contratações, não para revalidar o passado.
    if old.is_legend is true
       and new.is_legend is true
       and old.room_id = new.room_id
       and old.participant_id = new.participant_id then
      return new;
    end if;
  end if;

  select c.is_legend into v_legend
  from public.player_catalog c
  where lower(trim(c.player_name)) = lower(trim(new.player_name))
  limit 1;

  if not found then
    select l.is_legend into v_legend
    from public.auction_lots l
    where l.room_id = new.room_id
      and lower(trim(l.player_name)) = lower(trim(new.player_name))
    order by l.created_at desc
    limit 1;
  end if;

  new.is_legend := coalesce(v_legend, new.is_legend, false);
  if not new.is_legend then return new; end if;

  perform 1
  from public.participants p
  where p.id = new.participant_id and p.room_id = new.room_id
  for update;

  if not found then raise exception 'Participante inválido para este elenco.'; end if;

  select count(*) into v_count
  from public.roster r
  where r.room_id = new.room_id
    and r.participant_id = new.participant_id
    and r.is_legend
    and coalesce(r.roster_status,'active') = 'active'
    and (v_exclude_id is null or r.id <> v_exclude_id);

  if v_count >= 3 then
    raise exception 'Limite atingido: cada participante pode contratar no máximo 3 lendas.';
  end if;
  return new;
end;
$$;

create or replace function public.open_random_auction_lot(p_participant_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_part public.participants;
  v_other public.participants;
  v_room public.rooms;
  v_player public.player_catalog;
  v_lot public.auction_lots;
  v_turn uuid;
  v_phase text;
  v_part_legends integer;
  v_other_legends integer;
  v_remaining_count integer;
  v_remaining_id uuid;
begin
  select p.* into v_part
  from public.participants p
  where p.id = p_participant_id and p.user_id = auth.uid();
  if not found then raise exception 'Participante inválido ou não autenticado nesta sala.'; end if;

  select r.* into v_room
  from public.rooms r
  where r.id = v_part.room_id
  for update;
  if not found then raise exception 'Sala não encontrada.'; end if;

  if (select count(*) from public.participants where room_id = v_part.room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;
  if exists (select 1 from public.auction_lots where room_id = v_part.room_id and status = 'open') then
    raise exception 'Finalize a disputa atual antes de sortear outro jogador.';
  end if;

  select p.* into v_other
  from public.participants p
  where p.room_id = v_part.room_id and p.id <> v_part.id
  order by p.created_at, p.id
  limit 1;

  select count(*) into v_part_legends
  from public.roster r
  where r.room_id = v_part.room_id and r.participant_id = v_part.id and r.is_legend and r.roster_status='active';
  select count(*) into v_other_legends
  from public.roster r
  where r.room_id = v_part.room_id and r.participant_id = v_other.id and r.is_legend and r.roster_status='active';

  v_phase := coalesce(v_room.auction_phase, 'legends');
  v_turn := v_room.draw_turn_participant_id;

  if v_phase = 'legends' then
    if v_part_legends >= 3 and v_other_legends >= 3 then
      v_phase := 'players';
      update public.rooms set auction_phase = 'players' where id = v_part.room_id;
    else
      select count(*), (array_agg(p.id order by p.created_at, p.id))[1]
      into v_remaining_count, v_remaining_id
      from public.participants p
      where p.room_id = v_part.room_id
        and (select count(*) from public.roster r
             where r.room_id = p.room_id and r.participant_id = p.id and r.is_legend and r.roster_status='active') < 3;

      if v_remaining_count = 1 then
        if v_part.id <> v_remaining_id then
          raise exception 'Somente o participante que ainda não completou as três lendas pode sortear o próximo jogador.';
        end if;
      else
        if v_turn is null then
          select p.id into v_turn from public.participants p
          where p.room_id = v_part.room_id order by p.created_at, p.id limit 1;
          update public.rooms set draw_turn_participant_id = v_turn where id = v_part.room_id;
        end if;
        if v_part.id <> v_turn then
          raise exception 'Ainda não é sua vez de sortear. Aguarde o outro participante.';
        end if;
      end if;
    end if;
  end if;

  if v_phase = 'players' then
    if v_turn is null then
      select p.id into v_turn from public.participants p
      where p.room_id = v_part.room_id order by p.created_at, p.id limit 1;
    end if;
    if v_part.id <> v_turn then
      raise exception 'Ainda não é sua vez de sortear. Aguarde o outro participante.';
    end if;
  end if;

  if v_phase = 'legends' then
    select c.* into v_player
    from public.player_catalog c
    where c.active and upper(trim(c.nationality)) = 'BRASIL' and c.is_legend
      and not exists (
        select 1 from public.auction_lots l
        where l.room_id = v_part.room_id
          and (l.player_id = c.id or lower(l.player_name) = lower(c.player_name))
      )
      and not exists (
        select 1 from public.roster r
        where r.room_id = v_part.room_id and r.roster_status='active' and lower(r.player_name) = lower(c.player_name)
      )
      and exists (
        select 1 from public.participants participant
        where participant.room_id = v_part.room_id
          and (select count(*) from public.roster r
               where r.participant_id = participant.id and r.roster_status='active') < 23
      )
      -- O lote precisa ser elegivel para qualquer participante que ainda esteja
      -- montando a composicao principal; assim o vencedor nunca fica impedido
      -- de concluir a compra por uma posicao ja preenchida.
      and not exists (
        select 1 from public.participants participant
        where participant.room_id = v_part.room_id
          and (select count(*) from public.roster r
               where r.participant_id = participant.id and r.roster_status='active') < 18
          and (select count(*) from public.roster r
               where r.participant_id = participant.id and r.roster_status='active'
                 and r.position = c.position) >= case c.position
                   when 'Goleiro' then 2 when 'Lateral-direito' then 2
                   when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
                   when 'Volante' then 2 when 'Meio-campo' then 3
                   when 'Atacante' then 3 else 0 end
      )
    order by random() limit 1;

    if not found then
      v_phase := 'players';
      update public.rooms set auction_phase = 'players' where id = v_part.room_id;
    end if;
  end if;

  if v_phase = 'players' then
    select c.* into v_player
    from public.player_catalog c
    where c.active and upper(trim(c.nationality)) = 'BRASIL' and not c.is_legend
      and not exists (
        select 1 from public.auction_lots l
        where l.room_id = v_part.room_id
          and (l.player_id = c.id or lower(l.player_name) = lower(c.player_name))
      )
      and not exists (
        select 1 from public.roster r
        where r.room_id = v_part.room_id and r.roster_status='active' and lower(r.player_name) = lower(c.player_name)
      )
      and exists (
        select 1 from public.participants participant
        where participant.room_id = v_part.room_id
          and (select count(*) from public.roster r
               where r.participant_id = participant.id and r.roster_status='active') < 23
      )
      -- O lote precisa ser elegivel para qualquer participante que ainda esteja
      -- montando a composicao principal; assim o vencedor nunca fica impedido
      -- de concluir a compra por uma posicao ja preenchida.
      and not exists (
        select 1 from public.participants participant
        where participant.room_id = v_part.room_id
          and (select count(*) from public.roster r
               where r.participant_id = participant.id and r.roster_status='active') < 18
          and (select count(*) from public.roster r
               where r.participant_id = participant.id and r.roster_status='active'
                 and r.position = c.position) >= case c.position
                   when 'Goleiro' then 2 when 'Lateral-direito' then 2
                   when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
                   when 'Volante' then 2 when 'Meio-campo' then 3
                   when 'Atacante' then 3 else 0 end
      )
    order by random() limit 1;
  end if;

  if not found then
    raise exception 'Não há jogadores brasileiros disponíveis para as vagas restantes dos elencos.';
  end if;

  insert into public.auction_lots
    (room_id, player_id, player_name, position, nationality, wiki_title, rating,
     is_superstar, is_legend, starting_bid, current_bid)
  values
    (v_part.room_id, v_player.id, v_player.player_name, v_player.position,
     v_player.nationality, v_player.wiki_title, v_player.rating,
     v_player.is_superstar, v_player.is_legend, 1, 1)
  returning * into v_lot;

  update public.rooms
  set status = 'active',
      auction_phase = v_phase,
      draw_turn_participant_id = case
        when v_phase = 'legends' and v_other_legends >= 3 and v_part_legends < 3
          then v_part.id
        else v_other.id
      end
  where id = v_part.room_id;

  return v_lot.id;
end;
$$;

create or replace function public.fill_remaining_rosters_randomly()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_host public.participants;
  v_target public.participants;
  v_player public.player_catalog;
  v_added integer := 0;
  v_host_count integer;
  v_room_count integer;
begin
  select * into v_host
  from public.participants
  where user_id = auth.uid() and is_host
  order by created_at desc
  limit 1
  for update;

  if not found then raise exception 'Somente o organizador pode concluir os elencos.'; end if;
  if (select count(*) from public.participants where room_id = v_host.room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;
  if exists (select 1 from public.auction_lots where room_id = v_host.room_id and status = 'open') then
    raise exception 'Conclua ou encerre a disputa atual antes do preenchimento aleatório.';
  end if;
  if exists (
    select 1
    from public.participants p
    where p.room_id = v_host.room_id
      and p.budget - p.spent + p.market_credit >= 1
      and (select count(*) from public.roster r where r.participant_id = p.id and r.roster_status='active') < 23
  )
  and not exists (
    select 1 from public.participants p
    where p.room_id = v_host.room_id
      and (select count(*) from public.roster r where r.participant_id = p.id and r.roster_status='active') >= 23
  ) then
    raise exception 'O preenchimento aleatório só começa quando os dois saldos estiverem zerados ou um elenco já estiver completo.';
  end if;

  update public.rooms set auction_phase = 'players' where id = v_host.room_id;

  loop
    select p.* into v_target
    from public.participants p
    where p.room_id = v_host.room_id
      and (select count(*) from public.roster r where r.participant_id = p.id and r.roster_status='active') < 23
    order by random()
    limit 1
    for update;

    exit when not found;

    select c.* into v_player
    from public.player_catalog c
    where c.active
      and upper(trim(c.nationality)) = 'BRASIL'
      and not c.is_legend
      and not exists (
        select 1 from public.roster r
        where r.room_id = v_host.room_id and r.roster_status='active' and lower(r.player_name) = lower(c.player_name)
      )
      and not exists (
        select 1 from public.auction_lots l
        where l.room_id = v_host.room_id
          and (l.player_id = c.id or lower(l.player_name) = lower(c.player_name))
      )
      and (
        not exists (
          select 1 from (values
            ('Goleiro',2),('Lateral-direito',2),('Zagueiro',4),
            ('Lateral-esquerdo',2),('Volante',2),('Meio-campo',3),('Atacante',3)
          ) as quota(position,required_count)
          where (select count(*) from public.roster r
            where r.room_id=v_host.room_id and r.participant_id=v_target.id
              and r.roster_status='active' and r.position=quota.position) < quota.required_count
        )
        or (select count(*) from public.roster r
          where r.room_id=v_host.room_id and r.participant_id=v_target.id
            and r.roster_status='active' and r.position=c.position)
          < case c.position
            when 'Goleiro' then 2 when 'Lateral-direito' then 2
            when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
            when 'Volante' then 2 when 'Meio-campo' then 3
            when 'Atacante' then 3 else 0 end
      )
    order by random()
    limit 1;

    if not found then
      raise exception 'Catálogo sem jogadores brasileiros não lendários suficientes para completar os dois elencos.';
    end if;

    if coalesce(v_target.budget,0) - coalesce(v_target.spent,0) + coalesce(v_target.market_credit,0) < 1 then
      raise exception 'Saldo insuficiente: cada jogador do preenchimento final custa R$ 1,00. Nenhuma alteracao foi aplicada.';
    end if;

    -- Consome primeiro o credito de mercado e depois o orcamento base.
    update public.participants
    set market_credit = market_credit - least(market_credit, 1),
        spent = spent + greatest(0, 1 - market_credit)
    where id = v_target.id;

    insert into public.roster(room_id, participant_id, player_name, position, winning_bid, is_legend)
    values(v_host.room_id, v_target.id, v_player.player_name, v_player.position, 1, false);
    v_added := v_added + 1;
  end loop;

  select count(*) into v_host_count
  from public.roster r
  where r.room_id = v_host.room_id and r.participant_id = v_host.id and r.roster_status='active';

  select count(*) into v_room_count
  from public.roster r
  where r.room_id = v_host.room_id and r.roster_status='active';

  return jsonb_build_object(
    'completed', true,
    'players_added', v_added,
    'room_roster_count', v_room_count,
    'host_roster_count', v_host_count,
    'target_per_participant', 23
  );
end;
$$;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname='supabase_realtime'
      and schemaname='public'
      and tablename='player_transactions'
  ) then
    alter publication supabase_realtime add table public.player_transactions;
  end if;
end;
$$;

notify pgrst, 'reload schema';

commit;
