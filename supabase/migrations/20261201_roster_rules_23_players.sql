-- LEILAO DOS CRAQUES
-- Correcao das regras de elenco: 23 atletas (18 posicionais + 5 reservas).
-- Aplicar SOMENTE no projeto Supabase de TESTE.
-- Nao remove salas, elencos historicos, lotes ou partidas.

begin;

-- Metadados persistentes do catalogo no elenco contratado.
alter table public.roster
  add column if not exists player_id text,
  add column if not exists is_superstar boolean not null default false,
  add column if not exists nationality text,
  add column if not exists wiki_title text;

create index if not exists idx_roster_player_id_room_active
  on public.roster(room_id, player_id)
  where roster_status='active' and player_id is not null;

-- Verifica se um participante pode adquirir determinado atleta.
-- A identidade e sempre player_id; nome e usado apenas para registros legados sem ID.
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
  v_position_count integer;
  v_required integer;
begin
  select * into v_player
  from public.player_catalog
  where id=p_player_id and active;
  if not found then return false; end if;

  select count(*) into v_total
  from public.roster r
  where r.room_id=p_room_id and r.participant_id=p_participant_id
    and coalesce(r.roster_status,'active')='active';
  if v_total>=23 then return false; end if;

  if not public.can_add_roster_position(p_room_id,p_participant_id,v_player.position) then
    return false;
  end if;

  select count(*) filter (where r.is_legend),
         count(*) filter (where r.is_superstar)
  into v_legends,v_superstars
  from public.roster r
  where r.room_id=p_room_id and r.participant_id=p_participant_id
    and coalesce(r.roster_status,'active')='active';

  if coalesce(v_player.is_legend,false) and v_legends>=3 then return false; end if;
  if coalesce(v_player.is_superstar,false) and v_superstars>=3 then return false; end if;

  return true;
end;
$$;

revoke all on function public.can_acquire_catalog_player(uuid,uuid,text) from public;
grant execute on function public.can_acquire_catalog_player(uuid,uuid,text) to authenticated;

-- Trava definitiva no banco: no maximo tres lendas e tres superestrelas.
-- Primeiro resolve pelo ID. Somente registros antigos sem ID usam nome/lote como fallback.
create or replace function public.guard_roster_catalog_limits()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
declare
  v_catalog public.player_catalog;
  v_legend boolean;
  v_superstar boolean;
  v_count integer;
  v_exclude uuid;
  v_has_catalog boolean:=false;
begin
  if coalesce(new.roster_status,'active')<>'active' then return new; end if;
  if tg_op='UPDATE' then
    v_exclude:=old.id;
    if old.room_id=new.room_id and old.participant_id=new.participant_id
       and old.player_id is not distinct from new.player_id
       and old.is_legend=new.is_legend and old.is_superstar=new.is_superstar
       and coalesce(old.roster_status,'active')='active' then
      return new;
    end if;
  end if;

  if new.player_id is not null then
    select * into v_catalog from public.player_catalog where id=new.player_id;
    v_has_catalog:=found;
  end if;

  if v_has_catalog then
    v_legend:=coalesce(v_catalog.is_legend,false);
    v_superstar:=coalesce(v_catalog.is_superstar,false);
    new.player_name:=v_catalog.player_name;
    new.position:=v_catalog.position;
    new.is_legend:=v_legend;
    new.is_superstar:=v_superstar;
    new.rating:=v_catalog.rating;
    new.nationality:=v_catalog.nationality;
    new.wiki_title:=v_catalog.wiki_title;
  else
    v_legend:=coalesce(new.is_legend,false);
    v_superstar:=coalesce(new.is_superstar,false);
    if new.player_id is null then
      select c.is_legend,c.is_superstar into v_legend,v_superstar
      from public.player_catalog c
      where lower(trim(c.player_name))=lower(trim(new.player_name))
      order by c.id limit 1;
      if not found then
        select l.is_legend into v_legend
        from public.auction_lots l
        where l.room_id=new.room_id
          and lower(trim(l.player_name))=lower(trim(new.player_name))
        order by l.created_at desc limit 1;
      end if;
      v_legend:=coalesce(v_legend,new.is_legend,false);
      v_superstar:=coalesce(v_superstar,new.is_superstar,false);
      new.is_legend:=v_legend;
      new.is_superstar:=v_superstar;
    end if;
  end if;

  perform 1 from public.participants p
  where p.id=new.participant_id and p.room_id=new.room_id
  for update;
  if not found then raise exception 'Participante invalido para este elenco.'; end if;

  select count(*) into v_count
  from public.roster r
  where r.room_id=new.room_id and r.participant_id=new.participant_id
    and coalesce(r.roster_status,'active')='active'
    and r.is_legend
    and (v_exclude is null or r.id<>v_exclude);
  if v_legend and v_count>=3 then
    raise exception 'Limite atingido: cada equipe pode contratar no maximo 3 lendas.';
  end if;

  select count(*) into v_count
  from public.roster r
  where r.room_id=new.room_id and r.participant_id=new.participant_id
    and coalesce(r.roster_status,'active')='active'
    and r.is_superstar
    and (v_exclude is null or r.id<>v_exclude);
  if v_superstar and v_count>=3 then
    raise exception 'Limite atingido: cada equipe pode contratar no maximo 3 superestrelas.';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_guard_legend_roster_limit on public.roster;
drop trigger if exists trg_guard_roster_catalog_limits on public.roster;
create trigger trg_guard_roster_catalog_limits
before insert or update of participant_id,room_id,player_id,player_name,is_legend,is_superstar,roster_status
on public.roster
for each row execute function public.guard_roster_catalog_limits();

-- O encerramento do lote registra o ID e todos os dados principais do catalogo.
create or replace function public.pass_auction_lot()
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare
  v_part public.participants;
  v_lot public.auction_lots;
  v_count integer;
  v_catalog public.player_catalog;
begin
  if auth.uid() is null then raise exception 'Faca login primeiro.'; end if;
  select * into v_part from public.participants
  where user_id=auth.uid() order by created_at desc limit 1 for update;
  if not found then raise exception 'Participante nao encontrado.'; end if;

  select * into v_lot from public.auction_lots
  where room_id=v_part.room_id and status='open'
  order by created_at desc limit 1 for update;
  if not found then raise exception 'Nao ha lote aberto.'; end if;

  if v_lot.current_winner is not null then
    if v_lot.current_winner=v_part.id then
      raise exception 'Voce esta com o maior lance; aguarde o adversario passar ou cobrir.';
    end if;
    if v_lot.player_id is not null and not public.can_acquire_catalog_player(
      v_part.room_id,v_lot.current_winner,v_lot.player_id
    ) then raise exception 'O vencedor nao pode contratar este atleta: limite ou vaga posicional atingida.'; end if;

    update public.auction_lots
    set status='sold',closed_at=now(),awaiting_response_from=null,awaiting_response_at=null
    where id=v_lot.id;

    update public.participants
    set market_credit=market_credit-least(market_credit,v_lot.current_bid),
        spent=spent+greatest(0,v_lot.current_bid-market_credit)
    where id=v_lot.current_winner;

    if v_lot.player_id is not null then
      select * into v_catalog from public.player_catalog where id=v_lot.player_id;
    end if;
    insert into public.roster
      (room_id,participant_id,player_id,player_name,position,winning_bid,is_legend,is_superstar,rating,nationality,wiki_title)
    values
      (v_part.room_id,v_lot.current_winner,v_lot.player_id,
       coalesce(v_catalog.player_name,v_lot.player_name),
       coalesce(v_catalog.position,v_lot.position),v_lot.current_bid,
       coalesce(v_catalog.is_legend,v_lot.is_legend,false),
       coalesce(v_catalog.is_superstar,v_lot.is_superstar,false),
       coalesce(v_catalog.rating,v_lot.rating),
       coalesce(v_catalog.nationality,v_lot.nationality),
       coalesce(v_catalog.wiki_title,v_lot.wiki_title));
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

-- Resposta a sobrelance: mesma persistencia integral ao confirmar vencedor.
create or replace function public.respond_to_overbid(p_action text,p_new_max numeric default null)
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare
  v_part public.participants;
  v_lot public.auction_lots;
  v_setting public.lot_proxy_settings;
  v_min numeric;
  v_price numeric;
  v_catalog public.player_catalog;
begin
  if auth.uid() is null then raise exception 'Faca login primeiro.'; end if;
  if p_action not in ('manual','automatic','decline') then raise exception 'Decisao invalida.'; end if;
  select * into v_part from public.participants
  where user_id=auth.uid() order by created_at desc limit 1 for update;
  if not found then raise exception 'Participante nao encontrado.'; end if;
  select * into v_lot from public.auction_lots
  where room_id=v_part.room_id and status='open' order by created_at desc limit 1 for update;
  if not found or v_lot.awaiting_response_from is distinct from v_part.id then
    raise exception 'Nao ha decisao pendente para voce.';
  end if;
  select * into v_setting from public.lot_proxy_settings
  where lot_id=v_lot.id and participant_id=v_part.id for update;
  if not found then raise exception 'Configuracao de lance nao encontrada.'; end if;

  if p_action='decline' then
    if v_lot.current_winner is null then raise exception 'Nao ha lance vencedor para confirmar.'; end if;
    if v_lot.player_id is not null and not public.can_acquire_catalog_player(
      v_part.room_id,v_lot.current_winner,v_lot.player_id
    ) then raise exception 'O vencedor nao pode contratar este atleta: limite ou vaga posicional atingida.'; end if;
    update public.auction_lots set status='sold',closed_at=now(),
      awaiting_response_from=null,awaiting_response_at=null where id=v_lot.id;
    update public.participants
    set market_credit=market_credit-least(market_credit,v_lot.current_bid),
        spent=spent+greatest(0,v_lot.current_bid-market_credit)
    where id=v_lot.current_winner;
    if v_lot.player_id is not null then select * into v_catalog from public.player_catalog where id=v_lot.player_id; end if;
    insert into public.roster
      (room_id,participant_id,player_id,player_name,position,winning_bid,is_legend,is_superstar,rating,nationality,wiki_title)
    values
      (v_part.room_id,v_lot.current_winner,v_lot.player_id,
       coalesce(v_catalog.player_name,v_lot.player_name),coalesce(v_catalog.position,v_lot.position),
       v_lot.current_bid,coalesce(v_catalog.is_legend,v_lot.is_legend,false),
       coalesce(v_catalog.is_superstar,v_lot.is_superstar,false),
       coalesce(v_catalog.rating,v_lot.rating),coalesce(v_catalog.nationality,v_lot.nationality),
       coalesce(v_catalog.wiki_title,v_lot.wiki_title));
    return jsonb_build_object('accepted',true,'declined',true,'closed',true,'winner',v_lot.current_winner);
  elsif p_action='manual' then
    update public.lot_proxy_settings set bid_mode='manual',max_bid=null,updated_at=now()
    where lot_id=v_lot.id and participant_id=v_part.id;
    update public.auction_lots set awaiting_response_from=null,awaiting_response_at=null where id=v_lot.id;
    return jsonb_build_object('accepted',true,'mode','manual','waiting_for_manual_bid',true);
  else
    if v_lot.player_id is not null and not public.can_acquire_catalog_player(v_part.room_id,v_part.id,v_lot.player_id) then
      raise exception 'Voce nao pode contratar este atleta: limite ou vaga posicional atingida.';
    end if;
    if p_new_max is null or p_new_max<>trunc(p_new_max) or p_new_max<=v_lot.current_bid
       or p_new_max>(v_part.budget-v_part.spent+v_part.market_credit) then
      raise exception 'Novo maximo deve ser inteiro, maior que o lance atual e respeitar seu saldo.';
    end if;
    v_min:=v_lot.current_bid+greatest(1,v_setting.increment);
    if v_min>p_new_max then raise exception 'Novo maximo insuficiente para cobrir o proximo lance minimo de %.',v_min; end if;
    v_price:=v_min;
    update public.lot_proxy_settings set max_bid=p_new_max,bid_mode='automatic',updated_at=now()
    where lot_id=v_lot.id and participant_id=v_part.id;
    update public.auction_lots set current_bid=v_price,current_winner=v_part.id,
      awaiting_response_from=null,awaiting_response_at=null where id=v_lot.id;
    insert into public.bids(lot_id,participant_id,amount) values(v_lot.id,v_part.id,v_price);
    return jsonb_build_object('accepted',true,'mode','automatic','current_bid',v_price);
  end if;
end;
$$;

-- Sorteio corrigido: nunca abandona a fase das lendas por falta de candidatos.
-- O sorteio usa ID para atletas catalogados, preservando homonimos.
create or replace function public.open_random_auction_lot(p_participant_id uuid)
returns uuid
language plpgsql
security definer
set search_path=public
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
  select * into v_part from public.participants
  where id=p_participant_id and user_id=auth.uid();
  if not found then raise exception 'Participante invalido ou nao autenticado nesta sala.'; end if;
  select * into v_room from public.rooms where id=v_part.room_id for update;
  if not found then raise exception 'Sala nao encontrada.'; end if;
  if (select count(*) from public.participants where room_id=v_part.room_id)<>2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;
  if exists(select 1 from public.auction_lots where room_id=v_part.room_id and status='open') then
    raise exception 'Finalize a disputa atual antes de sortear outro jogador.';
  end if;

  select * into v_other from public.participants
  where room_id=v_part.room_id and id<>v_part.id order by created_at,id limit 1;
  select count(*) into v_part_legends from public.roster
  where room_id=v_part.room_id and participant_id=v_part.id and is_legend and coalesce(roster_status,'active')='active';
  select count(*) into v_other_legends from public.roster
  where room_id=v_part.room_id and participant_id=v_other.id and is_legend and coalesce(roster_status,'active')='active';

  v_phase:=coalesce(v_room.auction_phase,'legends');
  v_turn:=v_room.draw_turn_participant_id;
  if v_phase='legends' then
    if v_part_legends>=3 and v_other_legends>=3 then
      v_phase:='players';
    else
      select count(*),(array_agg(p.id order by p.created_at,p.id))[1]
      into v_remaining_count,v_remaining_id
      from public.participants p
      where p.room_id=v_part.room_id
        and (select count(*) from public.roster r where r.room_id=p.room_id
          and r.participant_id=p.id and r.is_legend and coalesce(r.roster_status,'active')='active')<3;
      if v_remaining_count=1 then
        if v_part.id<>v_remaining_id then
          raise exception 'Somente quem ainda precisa completar tres lendas pode sortear.';
        end if;
      else
        if v_turn is null then
          select id into v_turn from public.participants where room_id=v_part.room_id order by created_at,id limit 1;
        end if;
        if v_part.id<>v_turn then raise exception 'Ainda nao e sua vez de sortear.'; end if;
      end if;
    end if;
  elsif v_phase='players' then
    if v_turn is null then
      select id into v_turn from public.participants where room_id=v_part.room_id order by created_at,id limit 1;
    end if;
    if v_part.id<>v_turn then raise exception 'Ainda nao e sua vez de sortear.'; end if;
  else
    raise exception 'Fase de leilao invalida.';
  end if;

  if v_phase='legends' then
    select c.* into v_player
    from public.player_catalog c
    where c.active and upper(trim(c.nationality))='BRASIL' and c.is_legend
      and public.can_acquire_catalog_player(v_part.room_id,v_part.id,c.id)
      and not exists(select 1 from public.auction_lots l where l.room_id=v_part.room_id
        and l.status in ('open','sold') and
        (l.player_id=c.id or (l.player_id is null and lower(trim(l.player_name))=lower(trim(c.player_name)))))
      and not exists(select 1 from public.roster r where r.room_id=v_part.room_id
        and coalesce(r.roster_status,'active')='active' and
        (r.player_id=c.id or (r.player_id is null and lower(trim(r.player_name))=lower(trim(c.player_name)))))
    order by random() limit 1;
    if not found then
      raise exception 'Nao ha lendas disponiveis que preencham uma vaga valida. A fase das lendas foi preservada.';
    end if;
  else
    select c.* into v_player
    from public.player_catalog c
    where c.active and upper(trim(c.nationality))='BRASIL' and not c.is_legend
      and public.can_acquire_catalog_player(v_part.room_id,v_part.id,c.id)
      and not exists(select 1 from public.auction_lots l where l.room_id=v_part.room_id
        and l.status in ('open','sold') and
        (l.player_id=c.id or (l.player_id is null and lower(trim(l.player_name))=lower(trim(c.player_name)))))
      and not exists(select 1 from public.roster r where r.room_id=v_part.room_id
        and coalesce(r.roster_status,'active')='active' and
        (r.player_id=c.id or (r.player_id is null and lower(trim(r.player_name))=lower(trim(c.player_name)))))
    order by random() limit 1;
    if not found then raise exception 'Nao ha jogadores brasileiros disponiveis para as vagas restantes.'; end if;
  end if;

  insert into public.auction_lots
    (room_id,player_id,player_name,position,nationality,wiki_title,rating,is_superstar,is_legend,starting_bid,current_bid)
  values
    (v_part.room_id,v_player.id,v_player.player_name,v_player.position,v_player.nationality,
     v_player.wiki_title,v_player.rating,v_player.is_superstar,v_player.is_legend,1,1)
  returning * into v_lot;

  update public.rooms set status='active',auction_phase=v_phase,
    draw_turn_participant_id=case
      when v_phase='legends' and v_other_legends>=3 and v_part_legends<3 then v_part.id
      else v_other.id end
  where id=v_part.room_id;
  return v_lot.id;
end;
$$;

-- Preenchimento final: assinatura UUID usada pela interface; completa ate 23.
-- Cada atleta custa R$ 1,00, consome credito de mercado primeiro e preserva os IDs.
create or replace function public.fill_remaining_rosters_randomly(p_participant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare
  v_host public.participants;
  v_target public.participants;
  v_player public.player_catalog;
  v_added integer:=0;
  v_host_count integer;
  v_room_count integer;
  v_target_count integer;
  v_legends integer;
  v_superstars integer;
  v_required integer;
  v_position_count integer;
begin
  select * into v_host from public.participants
  where id=p_participant_id and user_id=auth.uid() and is_host
  for update;
  if not found then raise exception 'Somente o organizador autenticado pode concluir os elencos.'; end if;
  perform 1 from public.rooms where id=v_host.room_id for update;
  if (select count(*) from public.participants where room_id=v_host.room_id)<>2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;
  if exists(select 1 from public.auction_lots where room_id=v_host.room_id and status='open') then
    raise exception 'Conclua o lote aberto antes do preenchimento final.';
  end if;
  if exists(select 1 from public.participants p where p.room_id=v_host.room_id
    and (select count(*) from public.roster r where r.room_id=p.room_id and r.participant_id=p.id
      and coalesce(r.roster_status,'active')='active')<3) then
    raise exception 'Os dois participantes precisam completar as tres lendas antes do preenchimento final.';
  end if;
  if exists(select 1 from public.participants p where p.room_id=v_host.room_id
    and p.budget-p.spent+p.market_credit>=1
    and (select count(*) from public.roster r where r.room_id=p.room_id and r.participant_id=p.id
      and coalesce(r.roster_status,'active')='active')<23)
    and not exists(select 1 from public.participants p where p.room_id=v_host.room_id
      and (select count(*) from public.roster r where r.room_id=p.room_id and r.participant_id=p.id
        and coalesce(r.roster_status,'active')='active')>=23) then
    raise exception 'O preenchimento final so inicia quando ambos os saldos forem inferiores a R$ 1,00 ou um elenco estiver completo.';
  end if;

  loop
    select * into v_target from public.participants p
    where p.room_id=v_host.room_id
      and (select count(*) from public.roster r where r.room_id=p.room_id and r.participant_id=p.id
        and coalesce(r.roster_status,'active')='active')<23
    order by p.created_at,p.id limit 1 for update;
    exit when not found;

    select count(*) into v_target_count from public.roster r
    where r.room_id=v_host.room_id and r.participant_id=v_target.id
      and coalesce(r.roster_status,'active')='active';
    select count(*) filter(where is_legend),count(*) filter(where is_superstar)
      into v_legends,v_superstars
    from public.roster r where r.room_id=v_host.room_id and r.participant_id=v_target.id
      and coalesce(r.roster_status,'active')='active';

    select c.* into v_player
    from public.player_catalog c
    where c.active and upper(trim(c.nationality))='BRASIL' and not c.is_legend
      and (not c.is_superstar or v_superstars<3)
      and not exists(select 1 from public.roster r where r.room_id=v_host.room_id
        and coalesce(r.roster_status,'active')='active' and
        (r.player_id=c.id or (r.player_id is null and lower(trim(r.player_name))=lower(trim(c.player_name)))))
      and not exists(select 1 from public.auction_lots l where l.room_id=v_host.room_id
        and l.status in ('open','sold') and
        (l.player_id=c.id or (l.player_id is null and lower(trim(l.player_name))=lower(trim(c.player_name)))))
      and (
        (v_target_count>=18 and (
          (select count(*) from public.roster r where r.room_id=v_host.room_id
            and r.participant_id=v_target.id and coalesce(r.roster_status,'active')='active'
            and r.position='Goleiro')>=3 or c.position='Goleiro'
        ))
        or (v_target_count<18 and
          (select count(*) from public.roster r where r.room_id=v_host.room_id and r.participant_id=v_target.id
            and coalesce(r.roster_status,'active')='active' and r.position=c.position)
          < case c.position when 'Goleiro' then 2 when 'Lateral-direito' then 2
            when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2 when 'Volante' then 2
            when 'Meio-campo' then 3 when 'Atacante' then 3 else 0 end)
      )
    order by
      case when v_target_count<18 then
        case c.position when 'Goleiro' then 1 when 'Lateral-direito' then 2
          when 'Zagueiro' then 3 when 'Lateral-esquerdo' then 4 when 'Volante' then 5
          when 'Meio-campo' then 6 when 'Atacante' then 7 else 99 end
        else 0 end,
      random()
    limit 1;

    if not found then raise exception 'Catalogo insuficiente para completar os elencos sem violar as regras.'; end if;
    if v_target.budget-v_target.spent+v_target.market_credit<1 then
      raise exception 'Saldo insuficiente: cada atleta do preenchimento final custa R$ 1,00.';
    end if;

    update public.participants set
      market_credit=market_credit-least(market_credit,1),
      spent=spent+greatest(0,1-market_credit)
    where id=v_target.id;

    insert into public.roster
      (room_id,participant_id,player_id,player_name,position,winning_bid,is_legend,is_superstar,rating,nationality,wiki_title)
    values
      (v_host.room_id,v_target.id,v_player.id,v_player.player_name,v_player.position,1,
       v_player.is_legend,v_player.is_superstar,v_player.rating,v_player.nationality,v_player.wiki_title);
    v_added:=v_added+1;
  end loop;

  select count(*) into v_host_count from public.roster
  where room_id=v_host.room_id and participant_id=v_host.id
    and coalesce(roster_status,'active')='active';
  select count(*) into v_room_count from public.roster
  where room_id=v_host.room_id and coalesce(roster_status,'active')='active';
  update public.rooms set auction_phase='players' where id=v_host.room_id;
  return jsonb_build_object('completed',true,'players_added',v_added,
    'room_roster_count',v_room_count,'host_roster_count',v_host_count,'target_per_participant',23);
end;
$$;

grant execute on function public.open_random_auction_lot(uuid) to authenticated;
grant execute on function public.pass_auction_lot() to authenticated;
grant execute on function public.respond_to_overbid(text,numeric) to authenticated;
grant execute on function public.fill_remaining_rosters_randomly(uuid) to authenticated;

notify pgrst,'reload schema';
commit;
