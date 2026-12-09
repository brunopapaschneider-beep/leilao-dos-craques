-- Sorteio automático em duas etapas: primeiro 3 Lendas por participante; depois 20 jogadores comuns.
create or replace function public.create_random_legends_3(p_participant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_host public.participants;
  v_target public.participants;
  v_player public.player_catalog;
  v_count integer;
  v_added integer := 0;
begin
  select * into v_host
  from public.participants
  where id = p_participant_id and user_id = auth.uid() and is_host
  for update;

  if not found then
    raise exception 'Somente o organizador autenticado pode sortear as Lendas.';
  end if;

  perform 1 from public.rooms where id = v_host.room_id for update;

  if (select count(*) from public.participants where room_id = v_host.room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;

  if exists (select 1 from public.auction_lots where room_id = v_host.room_id and status = 'open') then
    raise exception 'Encerre a disputa aberta antes do sorteio automático.';
  end if;

  if exists (select 1 from public.roster where room_id = v_host.room_id and coalesce(roster_status,'active') = 'active') then
    raise exception 'O sorteio automático das Lendas só pode começar com os dois elencos vazios.';
  end if;

  select count(*) into v_count
  from public.player_catalog c
  where c.active and coalesce(c.is_legend,false)
    and not exists (
      select 1 from public.auction_lots l
      where l.room_id = v_host.room_id and l.status in ('open','sold')
        and (l.player_id = c.id or lower(trim(l.player_name)) = lower(trim(c.player_name)))
    );

  if v_count < 6 then
    raise exception 'São necessárias seis Lendas elegíveis no catálogo.';
  end if;

  for v_target in
    select * from public.participants
    where room_id = v_host.room_id
    order by created_at, id
    for update
  loop
    for v_player in
      select c.* from public.player_catalog c
      where c.active and coalesce(c.is_legend,false)
        and not exists (
          select 1 from public.roster r
          where r.room_id = v_host.room_id
            and (r.player_id = c.id or lower(trim(r.player_name)) = lower(trim(c.player_name)))
        )
        and not exists (
          select 1 from public.auction_lots l
          where l.room_id = v_host.room_id and l.status in ('open','sold')
            and (l.player_id = c.id or lower(trim(l.player_name)) = lower(trim(c.player_name)))
        )
      order by random()
      limit 3
    loop
      insert into public.roster
        (room_id, participant_id, player_id, player_name, position, winning_bid,
         is_legend, is_superstar, nationality, wiki_title, rating,
         image_url, image_source_url, profile_source_url, last_club,
         last_club_country, last_club_season, peak_career, peak_season,
         peak_club, peak_club_country, peak_club_crest_url, last_club_crest_url)
      values
        (v_host.room_id, v_target.id, v_player.id, v_player.player_name,
         v_player.position, 0, true, coalesce(v_player.is_superstar,false),
         v_player.nationality, v_player.wiki_title, v_player.rating,
         v_player.image_url, v_player.image_source_url, v_player.profile_source_url,
         v_player.last_club, v_player.last_club_country, v_player.last_club_season,
         v_player.peak_career, v_player.peak_season, v_player.peak_club,
         v_player.peak_club_country, v_player.peak_club_crest_url, v_player.last_club_crest_url);
      v_added := v_added + 1;
    end loop;

    select count(*) into v_count
    from public.roster
    where room_id = v_host.room_id and participant_id = v_target.id
      and coalesce(roster_status,'active') = 'active' and is_legend;

    if v_count <> 3 then
      raise exception 'Não foi possível atribuir exatamente três Lendas a cada participante.';
    end if;
  end loop;

  update public.rooms set auction_phase = 'legends_complete' where id = v_host.room_id;

  return jsonb_build_object(
    'completed', true,
    'phase', 'legends_complete',
    'players_added', v_added,
    'legends_per_participant', 3,
    'charged', false
  );
end;
$function$;

create or replace function public.create_random_players_20(p_participant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_host public.participants;
  v_target public.participants;
  v_player public.player_catalog;
  v_added integer := 0;
  v_added_target integer;
  v_total integer;
begin
  select * into v_host
  from public.participants
  where id = p_participant_id and user_id = auth.uid() and is_host
  for update;

  if not found then
    raise exception 'Somente o organizador autenticado pode completar os elencos.';
  end if;

  perform 1 from public.rooms where id = v_host.room_id for update;

  if (select count(*) from public.participants where room_id = v_host.room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;

  if exists (select 1 from public.auction_lots where room_id = v_host.room_id and status = 'open') then
    raise exception 'Encerre a disputa aberta antes de completar os elencos.';
  end if;

  if (select auction_phase from public.rooms where id = v_host.room_id) <> 'legends_complete' then
    raise exception 'Conclua primeiro o sorteio automático das Lendas.';
  end if;

  if exists (
    select 1 from public.participants p
    where p.room_id = v_host.room_id
      and (
        (select count(*) from public.roster r where r.room_id = v_host.room_id
          and r.participant_id = p.id and coalesce(r.roster_status,'active') = 'active') <> 3
        or
        (select count(*) from public.roster r where r.room_id = v_host.room_id
          and r.participant_id = p.id and coalesce(r.roster_status,'active') = 'active' and r.is_legend) <> 3
      )
  ) then
    raise exception 'Cada participante precisa ter exatamente três Lendas e nenhum outro jogador nesta etapa.';
  end if;

  select count(*) into v_total
  from public.player_catalog c
  where c.active and not coalesce(c.is_legend,false)
    and not exists (
      select 1 from public.roster r
      where r.room_id = v_host.room_id
        and (r.player_id = c.id or lower(trim(r.player_name)) = lower(trim(c.player_name)))
    )
    and not exists (
      select 1 from public.auction_lots l
      where l.room_id = v_host.room_id and l.status in ('open','sold')
        and (l.player_id = c.id or lower(trim(l.player_name)) = lower(trim(c.player_name)))
    );

  if v_total < 40 then
    raise exception 'O catálogo não possui 40 jogadores elegíveis para completar os dois elencos.';
  end if;

  for v_target in
    select * from public.participants
    where room_id = v_host.room_id
    order by created_at, id
    for update
  loop
    v_added_target := 0;

    while v_added_target < 20 loop
      select c.* into v_player
      from public.player_catalog c
      where c.active and not coalesce(c.is_legend,false)
        and (
          (select count(*) from public.roster r
            where r.room_id = v_host.room_id and r.participant_id = v_target.id
              and coalesce(r.roster_status,'active') = 'active') >= 18
          or
          (select count(*) from public.roster r
            where r.room_id = v_host.room_id and r.participant_id = v_target.id
              and coalesce(r.roster_status,'active') = 'active'
              and r.position = c.position)
            < case c.position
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
        and not exists (
          select 1 from public.roster r
          where r.room_id = v_host.room_id
            and coalesce(r.roster_status,'active') = 'active'
            and (r.player_id = c.id or lower(trim(r.player_name)) = lower(trim(c.player_name)))
        )
        and not exists (
          select 1 from public.auction_lots l
          where l.room_id = v_host.room_id and l.status in ('open','sold')
            and (l.player_id = c.id or lower(trim(l.player_name)) = lower(trim(c.player_name)))
        )
      order by random()
      limit 1;

      if not found then
        raise exception 'Catálogo insuficiente para completar as posições dos dois elencos sem repetição.';
      end if;

      insert into public.roster
        (room_id, participant_id, player_id, player_name, position, winning_bid,
         is_legend, is_superstar, nationality, wiki_title, rating,
         image_url, image_source_url, profile_source_url, last_club,
         last_club_country, last_club_season, peak_career, peak_season,
         peak_club, peak_club_country, peak_club_crest_url, last_club_crest_url)
      values
        (v_host.room_id, v_target.id, v_player.id, v_player.player_name,
         v_player.position, 0, false, coalesce(v_player.is_superstar,false),
         v_player.nationality, v_player.wiki_title, v_player.rating,
         v_player.image_url, v_player.image_source_url, v_player.profile_source_url,
         v_player.last_club, v_player.last_club_country, v_player.last_club_season,
         v_player.peak_career, v_player.peak_season, v_player.peak_club,
         v_player.peak_club_country, v_player.peak_club_crest_url, v_player.last_club_crest_url);

      v_added_target := v_added_target + 1;
      v_added := v_added + 1;
    end loop;
  end loop;

  update public.rooms set auction_phase = 'players' where id = v_host.room_id;

  return jsonb_build_object(
    'completed', true,
    'phase', 'players',
    'players_added', v_added,
    'players_per_participant', 23,
    'legends_per_participant', 3,
    'random_players_per_participant', 20,
    'charged', false
  );
end;
$function$;

revoke all on function public.create_random_legends_3(uuid) from public;
revoke execute on function public.create_random_legends_3(uuid) from anon;
grant execute on function public.create_random_legends_3(uuid) to authenticated;

revoke all on function public.create_random_players_20(uuid) from public;
revoke execute on function public.create_random_players_20(uuid) from anon;
grant execute on function public.create_random_players_20(uuid) to authenticated;
