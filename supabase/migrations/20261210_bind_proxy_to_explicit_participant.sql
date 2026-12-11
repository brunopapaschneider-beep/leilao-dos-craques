-- Bind proxy settings to the exact participant and serialize by room.
-- Preserve all existing proxy bidding and automatic-response rules.
begin;

CREATE OR REPLACE FUNCTION public.save_lot_proxy(p_lot_id uuid, p_max_bid numeric, p_increment numeric, p_mode text, p_participant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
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
    v_room_id uuid;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Faça login primeiro.';
    END IF;

    IF p_mode NOT IN ('automatic', 'manual') THEN
        RAISE EXCEPTION 'Modo de lance inválido.';
    END IF;

    IF p_participant_id IS NULL THEN
        RAISE EXCEPTION 'Participante não informado para esta configuração.';
    END IF;

    -- Ordem de bloqueio: sala, participantes em ordem estável, lote.
    -- A identidade do participante vem do ID explícito, nunca da data de criação.
    SELECT l.room_id INTO v_room_id
    FROM public.auction_lots l
    WHERE l.id = p_lot_id AND l.status = 'open';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Este lote não está aberto.';
    END IF;

    PERFORM 1 FROM public.rooms r WHERE r.id = v_room_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Sala da disputa não encontrada.';
    END IF;

    PERFORM p.id
    FROM public.participants p
    WHERE p.room_id = v_room_id
    ORDER BY p.id
    FOR UPDATE;

    SELECT * INTO v_part
    FROM public.participants
    WHERE id = p_participant_id
      AND room_id = v_room_id
      AND user_id = auth.uid();
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Participante inválido ou não autenticado nesta sala.';
    END IF;

    SELECT * INTO v_lot
    FROM public.auction_lots
    WHERE id = p_lot_id
      AND room_id = v_room_id
      AND status = 'open'
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Este lote não está mais aberto.';
    END IF;

    IF p_increment IS NULL
       OR p_increment < 1
       OR p_increment <> trunc(p_increment) THEN
        RAISE EXCEPTION
            'O incremento deve ser um número inteiro maior ou igual a 1.';
    END IF;

    IF p_mode = 'automatic' THEN
        IF p_max_bid IS NULL
           OR p_max_bid < v_lot.starting_bid
           OR p_max_bid <> trunc(p_max_bid)
           OR p_max_bid >
              (v_part.budget - v_part.spent + v_part.market_credit) THEN
            RAISE EXCEPTION
                'O máximo automático deve ser inteiro, cobrir o lance inicial e respeitar seu saldo.';
        END IF;
    ELSE
        p_max_bid := NULL;
    END IF;

    -- Salva ou atualiza a configuração privada do participante.
    INSERT INTO public.lot_proxy_settings (
        lot_id,
        participant_id,
        max_bid,
        increment,
        bid_mode
    )
    VALUES (
        p_lot_id,
        v_part.id,
        p_max_bid,
        p_increment,
        p_mode
    )
    ON CONFLICT (lot_id, participant_id)
    DO UPDATE SET
        max_bid = EXCLUDED.max_bid,
        increment = EXCLUDED.increment,
        bid_mode = EXCLUDED.bid_mode,
        updated_at = now()
    RETURNING *
    INTO v_my;

    -- Localiza o adversário na mesma sala.
    SELECT *
    INTO v_other
    FROM public.participants
    WHERE room_id = v_part.room_id
      AND id <> v_part.id
    ORDER BY created_at, id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'accepted', true,
            'waiting_for_opponent', true,
            'mode', p_mode
        );
    END IF;

    SELECT *
    INTO v_other_setting
    FROM public.lot_proxy_settings
    WHERE lot_id = p_lot_id
      AND participant_id = v_other.id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'accepted', true,
            'waiting_for_opponent', true,
            'mode', p_mode
        );
    END IF;

    -- CENÁRIO 1: os dois participantes estão no automático.
    IF v_my.bid_mode = 'automatic'
       AND v_other_setting.bid_mode = 'automatic' THEN

        -- Define o vencedor pelo maior limite privado.
        -- Em caso de empate, prevalece a configuração mais antiga.
        IF v_my.max_bid > v_other_setting.max_bid
           OR (
               v_my.max_bid = v_other_setting.max_bid
               AND v_my.created_at <= v_other_setting.created_at
           ) THEN
            v_winner := v_part;
            v_loser := v_other;
            v_winner_setting := v_my;
            v_loser_setting := v_other_setting;
        ELSE
            v_winner := v_other;
            v_loser := v_part;
            v_winner_setting := v_other_setting;
            v_loser_setting := v_my;
        END IF;

        -- Calcula o menor valor necessário para vencer.
        v_price := GREATEST(
            v_lot.starting_bid,
            v_loser_setting.max_bid + v_winner_setting.increment
        );

        -- Se o perdedor já era o vencedor público,
        -- o novo lance precisa superar também o valor atual.
        IF v_lot.current_winner = v_loser.id THEN
            v_price := GREATEST(
                v_price,
                v_lot.current_bid + v_winner_setting.increment
            );
        END IF;

        -- PROTEÇÃO DE IDEMPOTÊNCIA:
        -- Se o vencedor e o valor calculado já estão registrados
        -- no lote, não atualiza nem insere outro lance.
        IF v_lot.current_winner = v_winner.id
           AND v_lot.current_bid >= v_price THEN
            RETURN jsonb_build_object(
                'accepted', true,
                'resolved', true,
                'already_resolved', true,
                'covered', true,
                'current_bid', v_lot.current_bid,
                'you_won', (v_winner.id = v_part.id)
            );
        END IF;

        -- Confere limite privado e saldo disponível.
        IF v_price <= v_winner_setting.max_bid
           AND v_price <= (
               v_winner.budget
               - v_winner.spent
               + v_winner.market_credit
           ) THEN

            UPDATE public.auction_lots
            SET
                current_bid = v_price,
                current_winner = v_winner.id
            WHERE id = v_lot.id;

            INSERT INTO public.bids (
                lot_id,
                participant_id,
                amount
            )
            VALUES (
                v_lot.id,
                v_winner.id,
                v_price
            );

            UPDATE public.participants
            SET passed_lot_id = NULL
            WHERE id IN (v_part.id, v_other.id);

            RETURN jsonb_build_object(
                'accepted', true,
                'resolved', true,
                'covered', true,
                'current_bid', v_price,
                'you_won', (v_winner.id = v_part.id)
            );
        ELSE
            RETURN jsonb_build_object(
                'accepted', true,
                'resolved', false,
                'covered', false,
                'waiting_for_manual', true
            );
        END IF;
    END IF;

    -- CENÁRIO 2: configuração automática depois de lance do adversário.
    IF v_my.bid_mode = 'automatic'
       AND v_lot.current_winner = v_other.id THEN

        v_price := v_lot.current_bid + v_my.increment;

        IF v_price <= v_my.max_bid
           AND v_price <= (
               v_part.budget
               - v_part.spent
               + v_part.market_credit
           ) THEN

            UPDATE public.auction_lots
            SET
                current_bid = v_price,
                current_winner = v_part.id
            WHERE id = v_lot.id;

            INSERT INTO public.bids (
                lot_id,
                participant_id,
                amount
            )
            VALUES (
                v_lot.id,
                v_part.id,
                v_price
            );

            UPDATE public.participants
            SET passed_lot_id = NULL
            WHERE id = v_part.id;

            RETURN jsonb_build_object(
                'accepted', true,
                'automatic_reply', true,
                'current_bid', v_price
            );
        END IF;
    END IF;

    -- CENÁRIO 3: o adversário está no automático
    -- e o participante atual possui o maior lance.
    IF v_other_setting.bid_mode = 'automatic'
       AND v_lot.current_winner = v_part.id THEN

        v_price := v_lot.current_bid + v_other_setting.increment;

        IF v_price <= v_other_setting.max_bid
           AND v_price <= (
               v_other.budget
               - v_other.spent
               + v_other.market_credit
           ) THEN

            UPDATE public.auction_lots
            SET
                current_bid = v_price,
                current_winner = v_other.id
            WHERE id = v_lot.id;

            INSERT INTO public.bids (
                lot_id,
                participant_id,
                amount
            )
            VALUES (
                v_lot.id,
                v_other.id,
                v_price
            );

            UPDATE public.participants
            SET passed_lot_id = NULL
            WHERE id = v_other.id;

            RETURN jsonb_build_object(
                'accepted', true,
                'automatic_reply', true,
                'current_bid', v_price
            );
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'accepted', true,
        'resolved', false,
        'mixed_modes', true
    );
END;
$function$


revoke all on function public.save_lot_proxy(uuid,numeric,numeric,text,uuid) from public;
revoke all on function public.save_lot_proxy(uuid,numeric,numeric,text,uuid) from anon;
grant execute on function public.save_lot_proxy(uuid,numeric,numeric,text,uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
