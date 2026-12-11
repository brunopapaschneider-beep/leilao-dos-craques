-- Corrige o encerramento por desistência quando o lote é uma lenda.
-- A função original inseria o jogador no roster sem informar is_legend.
-- Como guard_legend_catalog_roster executa antes de guard_legend_roster_limit,
-- o primeiro gatilho recebia is_legend = NULL e podia bloquear a contratação.
--
-- Esta migration preserva a lógica atual de respond_to_overbid e passa a
-- inserir os metadados do catálogo/lote, incluindo is_legend explicitamente.

create or replace function public.respond_to_overbid(
    p_action text,
    p_new_max numeric default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
    v_part public.participants;
    v_lot public.auction_lots;
    v_setting public.lot_proxy_settings;
    v_catalog public.player_catalog;
    v_min numeric;
    v_price numeric;
begin
    if auth.uid() is null then
        raise exception 'Faça login primeiro.';
    end if;

    if p_action not in ('manual', 'automatic', 'decline') then
        raise exception 'Decisão inválida.';
    end if;

    select *
    into v_part
    from public.participants
    where user_id = auth.uid()
    order by created_at desc
    limit 1
    for update;

    if not found then
        raise exception 'Participante não encontrado.';
    end if;

    select *
    into v_lot
    from public.auction_lots
    where room_id = v_part.room_id
      and status = 'open'
    order by created_at desc
    limit 1
    for update;

    if not found
       or v_lot.awaiting_response_from is distinct from v_part.id then
        raise exception 'Não há uma decisão pendente para você.';
    end if;

    select *
    into v_setting
    from public.lot_proxy_settings
    where lot_id = v_lot.id
      and participant_id = v_part.id
    for update;

    if not found then
        raise exception 'Configuração de lance não encontrada.';
    end if;

    if p_action = 'decline' then
        if v_lot.current_winner is null then
            raise exception 'Não há lance vencedor para confirmar.';
        end if;

        -- Busca os dados originais do catálogo por ID e, como fallback,
        -- pelo nome normalizado. Isso também identifica lendas em lotes
        -- antigos que não tenham player_id preenchido.
        select *
        into v_catalog
        from public.player_catalog
        where (
            v_lot.player_id is not null
            and id = v_lot.player_id
        )
        or lower(trim(player_name)) = lower(trim(v_lot.player_name))
        order by
            case when id = v_lot.player_id then 0 else 1 end
        limit 1;

        -- Fecha o lote dentro da mesma transação da contratação.
        update public.auction_lots
        set status = 'sold',
            closed_at = now(),
            awaiting_response_from = null,
            awaiting_response_at = null
        where id = v_lot.id;

        -- Liquida o valor utilizando primeiro eventual crédito de mercado.
        update public.participants
        set market_credit =
                market_credit - least(market_credit, v_lot.current_bid),
            spent =
                spent + greatest(0, v_lot.current_bid - market_credit)
        where id = v_lot.current_winner;

        -- IMPORTANTE: is_legend é preenchido explicitamente antes dos
        -- gatilhos BEFORE INSERT do roster, evitando falso bloqueio na fase
        -- exclusiva de lendas.
        insert into public.roster (
            room_id,
            participant_id,
            player_id,
            player_name,
            position,
            winning_bid,
            is_legend,
            is_superstar,
            rating,
            nationality,
            wiki_title
        )
        values (
            v_part.room_id,
            v_lot.current_winner,
            v_lot.player_id,
            coalesce(v_catalog.player_name, v_lot.player_name),
            coalesce(v_catalog.position, v_lot.position),
            v_lot.current_bid,
            coalesce(v_catalog.is_legend, v_lot.is_legend, false),
            coalesce(v_catalog.is_superstar, v_lot.is_superstar, false),
            coalesce(v_catalog.rating, v_lot.rating),
            coalesce(v_catalog.nationality, v_lot.nationality),
            coalesce(v_catalog.wiki_title, v_lot.wiki_title)
        );

        return jsonb_build_object(
            'accepted', true,
            'declined', true,
            'closed', true,
            'winner', v_lot.current_winner
        );

    elsif p_action = 'manual' then
        update public.lot_proxy_settings
        set bid_mode = 'manual',
            max_bid = null,
            updated_at = now()
        where lot_id = v_lot.id
          and participant_id = v_part.id;

        update public.auction_lots
        set awaiting_response_from = null,
            awaiting_response_at = null
        where id = v_lot.id;

        return jsonb_build_object(
            'accepted', true,
            'mode', 'manual',
            'waiting_for_manual_bid', true
        );

    else
        if not public.can_add_roster_position(
            v_part.room_id,
            v_part.id,
            v_lot.position
        ) then
            raise exception 'Este jogador nao preenche uma vaga disponivel da sua composicao principal ou o elenco ja possui 23 jogadores.';
        end if;

        if p_new_max is null
           or p_new_max <> trunc(p_new_max)
           or p_new_max <= v_lot.current_bid
           or p_new_max > (
                v_part.budget - v_part.spent + v_part.market_credit
           ) then
            raise exception 'Novo máximo deve ser inteiro, maior que o lance atual e respeitar seu saldo.';
        end if;

        v_min := v_lot.current_bid + greatest(1, v_setting.increment);

        if v_min > p_new_max then
            raise exception 'Novo máximo insuficiente para cobrir o próximo lance mínimo de %.', v_min;
        end if;

        v_price := v_min;

        update public.lot_proxy_settings
        set max_bid = p_new_max,
            bid_mode = 'automatic',
            updated_at = now()
        where lot_id = v_lot.id
          and participant_id = v_part.id;

        update public.auction_lots
        set current_bid = v_price,
            current_winner = v_part.id,
            awaiting_response_from = null,
            awaiting_response_at = null
        where id = v_lot.id;

        insert into public.bids (lot_id, participant_id, amount)
        values (v_lot.id, v_part.id, v_price);

        return jsonb_build_object(
            'accepted', true,
            'mode', 'automatic',
            'current_bid', v_price
        );
    end if;
end;
$function$;

grant execute on function public.respond_to_overbid(text, numeric)
to authenticated;
