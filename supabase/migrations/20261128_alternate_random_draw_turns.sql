-- Alterna a responsabilidade de sortear o próximo atleta entre os participantes.
-- A primeira chamada cabe ao Jogador 1 (primeiro participante criado na sala).
-- Depois de cada sorteio, a vez passa para o outro participante.

alter table public.rooms
  add column if not exists draw_turn_participant_id uuid
  references public.participants(id);

create or replace function public.open_random_auction_lot()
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
begin
  -- Identifica a sala do participante autenticado e trava a sala
  -- para evitar dois sorteios simultâneos.
  select p.* into v_part
  from public.participants p
  where p.user_id = auth.uid()
  order by p.created_at desc
  limit 1;

  if not found then
    raise exception 'Participante não encontrado nesta sala.';
  end if;

  select r.* into v_room
  from public.rooms r
  where r.id = v_part.room_id
  for update;

  if (select count(*) from public.participants where room_id = v_part.room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;

  if exists (
    select 1 from public.auction_lots
    where room_id = v_part.room_id and status = 'open'
  ) then
    raise exception 'Finalize a disputa atual antes de sortear outro jogador.';
  end if;

  -- Inicializa a vez pelo participante mais antigo (Jogador 1).
  v_turn := v_room.draw_turn_participant_id;
  if v_turn is null then
    select p.id into v_turn
    from public.participants p
    where p.room_id = v_part.room_id
    order by p.created_at, p.id
    limit 1;

    update public.rooms
    set draw_turn_participant_id = v_turn
    where id = v_part.room_id;
  end if;

  if v_part.id <> v_turn then
    raise exception 'Ainda não é sua vez de sortear. Aguarde o outro participante.';
  end if;

  select p.* into v_other
  from public.participants p
  where p.room_id = v_part.room_id
    and p.id <> v_part.id
  order by p.created_at, p.id
  limit 1;

  -- Mantém as quotas por participante: o jogador sorteado precisa
  -- ocupar uma vaga ainda necessária em pelo menos um dos elencos.
  select p.* into v_player
  from public.player_catalog p
  where p.active
    and p.nationality = 'Brasil'
    and not exists (
      select 1
      from public.auction_lots l
      where l.room_id = v_part.room_id
        and (l.player_id = p.id or lower(l.player_name) = lower(p.player_name))
    )
    and exists (
      select 1
      from public.participants participant
      where participant.room_id = v_part.room_id
        and (
          select count(*)
          from public.roster r
          where r.room_id = participant.room_id
            and r.participant_id = participant.id
            and r.position = p.position
        ) < case p.position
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
  order by random()
  limit 1;

  if not found then
    raise exception 'Não há jogadores brasileiros disponíveis para as vagas restantes dos elencos.';
  end if;

  insert into public.auction_lots
    (room_id, player_id, player_name, position, nationality, wiki_title, rating,
     is_superstar, starting_bid, current_bid)
  values
    (v_part.room_id, v_player.id, v_player.player_name, v_player.position,
     v_player.nationality, v_player.wiki_title, v_player.rating,
     v_player.is_superstar, 1, 1)
  returning * into v_lot;

  update public.rooms
  set status = 'active',
      draw_turn_participant_id = v_other.id
  where id = v_part.room_id;

  return v_lot.id;
end;
$$;

grant execute on function public.open_random_auction_lot() to authenticated;
