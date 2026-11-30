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
revoke all on function public.release_roster_player(uuid) from public;
grant execute on function public.create_player_sale_offer(uuid, uuid, numeric) to authenticated;
grant execute on function public.respond_player_sale_offer(uuid, boolean) to authenticated;
grant execute on function public.release_roster_player(uuid) to authenticated;

notify pgrst, 'reload schema';

commit;
