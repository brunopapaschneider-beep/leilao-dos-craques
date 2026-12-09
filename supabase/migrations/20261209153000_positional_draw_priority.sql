-- Prioriza o preenchimento posicional após a fase das três lendas.
-- A sequência é aplicada ao participante que inicia o sorteio; ao completar
-- as 18 vagas principais, o sorteio volta a ser aleatório para as vagas restantes.

CREATE OR REPLACE FUNCTION public.open_random_auction_lot(p_participant_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  v_target_position text;
begin

  select p.* into v_part
  from public.participants p
  where p.id=p_participant_id
    and p.user_id=auth.uid();

  if not found then
    raise exception 'Participante invalido ou nao autenticado nesta sala.';
  end if;

  select r.* into v_room
  from public.rooms r
  where r.id=v_part.room_id
  for update;

  if not found then
    raise exception 'Sala nao encontrada.';
  end if;

  if (
    select count(*)
    from public.participants
    where room_id=v_part.room_id
  ) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;

  if exists (
    select 1
    from public.auction_lots
    where room_id=v_part.room_id
      and status='open'
  ) then
    raise exception 'Finalize a disputa atual antes de sortear outro jogador.';
  end if;

  select p.* into v_other
  from public.participants p
  where p.room_id=v_part.room_id
    and p.id<>v_part.id
  order by p.created_at,p.id
  limit 1;

  select count(*) into v_part_legends
  from public.roster r
  where r.room_id=v_part.room_id
    and r.participant_id=v_part.id
    and r.is_legend
    and coalesce(r.roster_status,'active')='active';

  select count(*) into v_other_legends
  from public.roster r
  where r.room_id=v_part.room_id
    and r.participant_id=v_other.id
    and r.is_legend
    and coalesce(r.roster_status,'active')='active';

  v_phase:=coalesce(v_room.auction_phase,'legends');

  -- Se algum participante ainda nao completou as tres lendas,
  -- reabre temporariamente a fase de lendas antes do preenchimento final.
  if exists (
    select 1 from public.participants p
    where p.room_id=v_part.room_id
      and (
        select count(*) from public.roster r
        where r.room_id=p.room_id and r.participant_id=p.id
          and coalesce(r.roster_status,'active')='active' and r.is_legend
      ) < 3
  ) then
    v_phase:='legends';
    update public.rooms
    set auction_phase='legends', legend_catalog_lock=true
    where id=v_part.room_id;
  end if;
  v_turn:=v_room.draw_turn_participant_id;

  -- Recuperacao da sala de teste que ja concluiu as lendas.
  if v_phase='legends_complete' then
    if v_part_legends>=3 and v_other_legends>=3 then
      update public.rooms
      set auction_phase='players',
          legend_catalog_lock=false
      where id=v_part.room_id;

      v_phase:='players';
    else
      raise exception 'A fase das lendas ainda nao esta completa para os dois participantes.';
    end if;
  end if;

  -- Controle de turnos na fase das lendas.
  if v_phase='legends' then

    if v_part_legends>=3 and v_other_legends>=3 then
      update public.rooms
      set auction_phase='players',
          legend_catalog_lock=false
      where id=v_part.room_id;

      v_phase:='players';

    else

      select
        count(*),
        (array_agg(p.id order by p.created_at,p.id))[1]
      into v_remaining_count,v_remaining_id
      from public.participants p
      where p.room_id=v_part.room_id
        and (
          select count(*)
          from public.roster r
          where r.room_id=p.room_id
            and r.participant_id=p.id
            and r.is_legend
            and coalesce(r.roster_status,'active')='active'
        )<3;

      if v_remaining_count=1 then

        if v_part.id<>v_remaining_id then
          raise exception 'Somente o participante que ainda nao completou as tres lendas pode sortear.';
        end if;

      else

        if v_turn is null then
          select p.id into v_turn
          from public.participants p
          where p.room_id=v_part.room_id
          order by p.created_at,p.id
          limit 1;

          update public.rooms
          set draw_turn_participant_id=v_turn
          where id=v_part.room_id;
        end if;

        if v_part.id<>v_turn then
          raise exception 'Ainda nao e sua vez de sortear. Aguarde o outro participante.';
        end if;

      end if;
    end if;
  end if;

  -- Controle de turnos na fase dos jogadores.
  if v_phase='players' then

    if v_turn is null then
      select p.id into v_turn
      from public.participants p
      where p.room_id=v_part.room_id
      order by p.created_at,p.id
      limit 1;
    end if;

    if v_part.id<>v_turn then
      raise exception 'Ainda nao e sua vez de sortear. Aguarde o outro participante.';
    end if;

  end if;

  -- Sorteio de lendas: mantem o catalogo ja utilizado.
  if v_phase='legends' then

    select c.* into v_player
    from public.player_catalog c
    where c.active
      and c.is_legend

      and not exists (
        select 1
        from public.auction_lots l
        where l.room_id=v_part.room_id
          and (
            l.player_id=c.id
            or regexp_replace(
              lower(trim(l.player_name)),
              '[^[:alnum:]]','','g'
            )=regexp_replace(
              lower(trim(c.player_name)),
              '[^[:alnum:]]','','g'
            )
          )
      )

      and not exists (
        select 1
        from public.roster r
        where r.room_id=v_part.room_id
          and regexp_replace(
            lower(trim(r.player_name)),
            '[^[:alnum:]]','','g'
          )=regexp_replace(
            lower(trim(c.player_name)),
            '[^[:alnum:]]','','g'
          )
      )

      and exists (
        select 1
        from public.participants p
        where p.room_id=v_part.room_id
          and (
            select count(*)
            from public.roster r
            where r.participant_id=p.id
              and coalesce(r.roster_status,'active')='active'
          )<23
          and (
            (
              select count(*)
              from public.roster r
              where r.participant_id=p.id
                and coalesce(r.roster_status,'active')='active'
            )>=18
            or
            (
              select count(*)
              from public.roster r
              where r.participant_id=p.id
                and coalesce(r.roster_status,'active')='active'
                and r.position=c.position
            ) < case c.position
                when 'Goleiro' then 2
                when 'Lateral-direito' then 2
                when 'Zagueiro' then 4
                when 'Lateral-esquerdo' then 2
                when 'Volante' then 2
                when 'Meio-campo' then 3
                when 'Atacante' then 3
                else 0
              end
          )
      )

    order by random()
    limit 1;

    if not found then
      raise exception 'Nao ha lendas ineditas disponiveis no catalogo.';
    end if;

  elsif v_phase='players' then

    -- MERCADO GLOBAL:
    -- todos os clubes ativos e todos os jogadores vinculados a eles.
    -- A escolha do clube do participante nao restringe o sorteio.
    -- Nao exige player_catalog.active=true.

    -- A composição principal é preenchida nesta ordem, usando apenas atletas não lendários.
    select quota.position into v_target_position
    from (values
      (1, 'Goleiro', 2),
      (2, 'Lateral-direito', 2),
      (3, 'Zagueiro', 4),
      (4, 'Lateral-esquerdo', 2),
      (5, 'Volante', 2),
      (6, 'Meio-campo', 3),
      (7, 'Atacante', 3)
    ) as quota(priority, position, required_count)
    where (select count(*) from public.roster r
      where r.room_id=v_part.room_id and r.participant_id=v_part.id
        and coalesce(r.roster_status,'active')='active'
        and not coalesce(r.is_legend,false) and r.position=quota.position) < quota.required_count
    order by quota.priority
    limit 1;

    select c.* into v_player
    from public.player_catalog c
    where not c.is_legend
      and (v_target_position is null or c.position=v_target_position)

      and exists (
        select 1
        from public.club_players cp
        join public.clubs cl
          on cl.id=cp.club_id
        where cp.player_id=c.id
          and cp.season=2026
          and cp.squad_status='active'
          and cl.season=2026
          and cl.active=true
      )

      -- Nao repetir jogador na sala.
      and not exists (
        select 1
        from public.auction_lots l
        where l.room_id=v_part.room_id
          and (
            l.player_id=c.id
            or regexp_replace(
              lower(trim(l.player_name)),
              '[^[:alnum:]]','','g'
            )=regexp_replace(
              lower(trim(c.player_name)),
              '[^[:alnum:]]','','g'
            )
          )
      )

      and not exists (
        select 1
        from public.roster r
        where r.room_id=v_part.room_id
          and (
            r.player_id=c.id
            or regexp_replace(
              lower(trim(r.player_name)),
              '[^[:alnum:]]','','g'
            )=regexp_replace(
              lower(trim(c.player_name)),
              '[^[:alnum:]]','','g'
            )
          )
      )

      -- Respeitar vagas e composicao dos elencos.
      and exists (
        select 1
        from public.participants p
        where p.room_id=v_part.room_id
          and (
            select count(*)
            from public.roster r
            where r.participant_id=p.id
              and coalesce(r.roster_status,'active')='active'
          )<23
          and (
            (
              select count(*)
              from public.roster r
              where r.participant_id=p.id
                and coalesce(r.roster_status,'active')='active'
            )>=18
            or
            (
              select count(*)
              from public.roster r
              where r.participant_id=p.id
                and coalesce(r.roster_status,'active')='active'
                and r.position=c.position
            ) < case c.position
                when 'Goleiro' then 2
                when 'Lateral-direito' then 2
                when 'Zagueiro' then 4
                when 'Lateral-esquerdo' then 2
                when 'Volante' then 2
                when 'Meio-campo' then 3
                when 'Atacante' then 3
                else 0
              end
          )
      )

    order by random()
    limit 1;

    if not found then
      raise exception 'Nao ha jogadores elegiveis nos elencos ativos dos clubes cadastrados na temporada 2026.';
    end if;

  else
    raise exception 'Fase de leilao desconhecida: %',v_phase;
  end if;

  -- Criacao do lote. O trigger de perfil copia foto e historico do catalogo.
  insert into public.auction_lots
    (
      room_id,
      player_id,
      player_name,
      position,
      nationality,
      wiki_title,
      rating,
      is_superstar,
      is_legend,
      starting_bid,
      current_bid
    )
  values
    (
      v_part.room_id,
      v_player.id,
      v_player.player_name,
      v_player.position,
      v_player.nationality,
      v_player.wiki_title,
      v_player.rating,
      v_player.is_superstar,
      v_player.is_legend,
      1,
      1
    )
  returning * into v_lot;

  update public.rooms
  set status='active',
      auction_phase=v_phase,
      draw_turn_participant_id=case
        when v_phase='legends'
          and v_other_legends>=3
          and v_part_legends<3
        then v_part.id
        else v_other.id
      end
  where id=v_part.room_id;

  return v_lot.id;
end;
$function$

