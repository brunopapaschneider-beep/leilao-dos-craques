-- Leilão dos Craques: permitir atletas estrangeiros vinculados aos clubes brasileiros cadastrados.
-- O sorteio passa a considerar todos os jogadores ativos no catálogo, independentemente da nacionalidade.
-- Os estrangeiros serão ativados individualmente na carga dos elencos dos 40 clubes.
-- Preserva o controle de lendas, turnos, cotas, limite de 23 atletas e histórico de lotes.

begin;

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
  where r.room_id = v_part.room_id and r.participant_id = v_part.id and r.is_legend
               and coalesce(r.roster_status,'active')='active';
  select count(*) into v_other_legends
  from public.roster r
  where r.room_id = v_part.room_id and r.participant_id = v_other.id and r.is_legend
               and coalesce(r.roster_status,'active')='active';

  v_phase := coalesce(v_room.auction_phase, 'legends');
  v_turn := v_room.draw_turn_participant_id;

  if v_phase = 'legends' then
    if v_part_legends >= 3 and v_other_legends >= 3 then
      v_phase := 'legends_complete';
      update public.rooms set auction_phase = 'legends_complete' where id = v_part.room_id;
    else
      select count(*), (array_agg(p.id order by p.created_at, p.id))[1]
      into v_remaining_count, v_remaining_id
      from public.participants p
      where p.room_id = v_part.room_id
        and (select count(*) from public.roster r
             where r.room_id = p.room_id and r.participant_id = p.id and r.is_legend
                       and coalesce(r.roster_status,'active')='active') < 3;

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
    where c.active and c.is_legend
      and not exists (
        select 1 from public.auction_lots l
        where l.room_id = v_part.room_id
          and (l.player_id = c.id or regexp_replace(lower(trim(l.player_name)), '[^[:alnum:]]', '', 'g') = regexp_replace(lower(trim(c.player_name)), '[^[:alnum:]]', '', 'g'))
      )
      and not exists (
        select 1 from public.roster r
        where r.room_id = v_part.room_id
          and regexp_replace(lower(trim(r.player_name)), '[^[:alnum:]]', '', 'g') = regexp_replace(lower(trim(c.player_name)), '[^[:alnum:]]', '', 'g')
      )
      and exists (
        select 1 from public.participants participant
        where participant.room_id = v_part.room_id
          and (select count(*) from public.roster r where r.participant_id = participant.id and coalesce(r.roster_status,'active')='active') < 23
          and (
            (select count(*) from public.roster r where r.participant_id = participant.id and coalesce(r.roster_status,'active')='active') >= 18
            or (select count(*) from public.roster r
                where r.participant_id = participant.id and coalesce(r.roster_status,'active')='active' and r.position = c.position)
               < case c.position
                   when 'Goleiro' then 2 when 'Lateral-direito' then 2
                   when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
                   when 'Volante' then 2 when 'Meio-campo' then 3
                   when 'Atacante' then 3 else 0
                 end
          )
      )
    order by random() limit 1;

    if not found then
      raise exception 'Não há lendas inéditas disponíveis no catálogo para completar as vagas restantes. Revise o catálogo antes de continuar.';
    end if;
  end if;

  if v_phase = 'players' then
    select c.* into v_player
    from public.player_catalog c
    where c.active and not c.is_legend
      and not exists (
        select 1 from public.auction_lots l
        where l.room_id = v_part.room_id
          and (l.player_id = c.id or regexp_replace(lower(trim(l.player_name)), '[^[:alnum:]]', '', 'g') = regexp_replace(lower(trim(c.player_name)), '[^[:alnum:]]', '', 'g'))
      )
      and not exists (
        select 1 from public.roster r
        where r.room_id = v_part.room_id
          and regexp_replace(lower(trim(r.player_name)), '[^[:alnum:]]', '', 'g') = regexp_replace(lower(trim(c.player_name)), '[^[:alnum:]]', '', 'g')
      )
      and exists (
        select 1 from public.participants participant
        where participant.room_id = v_part.room_id
          and (select count(*) from public.roster r where r.participant_id = participant.id and coalesce(r.roster_status,'active')='active') < 23
          and (
            (select count(*) from public.roster r where r.participant_id = participant.id and coalesce(r.roster_status,'active')='active') >= 18
            or (select count(*) from public.roster r
                where r.participant_id = participant.id and coalesce(r.roster_status,'active')='active' and r.position = c.position)
               < case c.position
                   when 'Goleiro' then 2 when 'Lateral-direito' then 2
                   when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
                   when 'Volante' then 2 when 'Meio-campo' then 3
                   when 'Atacante' then 3 else 0
                 end
          )
      )
    order by random() limit 1;
  end if;

  if not found then
    raise exception 'Não há jogadores ativos disponíveis para as vagas restantes dos elencos.';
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

grant execute on function public.open_random_auction_lot(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
