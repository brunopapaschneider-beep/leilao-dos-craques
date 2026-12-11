-- Standardize room-first locking for explicit-host random roster operations.
-- Keep all eligibility, catalog, roster-size, legend and budget rules intact.
begin;

CREATE OR REPLACE FUNCTION public.create_random_legends_3(p_participant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_host public.participants;
  v_room_id uuid;
  v_target public.participants;
  v_player public.player_catalog;
  v_count integer;
  v_added integer := 0;
begin
  select p.room_id into v_room_id
  from public.participants p
  where p.id = p_participant_id and p.user_id = auth.uid() and p.is_host;
  if not found then
    raise exception 'Somente o organizador autenticado pode sortear as Lendas.';
  end if;

  -- Ordem uniforme: sala -> participantes (ordem estável) -> mutações do elenco.
  perform 1 from public.rooms where id = v_room_id for update;
  if not found then raise exception 'Sala da disputa não encontrada.'; end if;

  perform p.id
  from public.participants p
  where p.room_id = v_room_id
  order by p.id
  for update;

  select * into v_host
  from public.participants
  where id = p_participant_id and room_id = v_room_id
    and user_id = auth.uid() and is_host;
  if not found then
    raise exception 'Somente o organizador autenticado pode sortear as Lendas.';
  end if;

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
        and (
          not coalesce(c.is_superstar,false)
          or (select count(*) from public.roster r
              where r.room_id=v_host.room_id and r.participant_id=v_target.id
                and coalesce(r.roster_status,'active')='active' and r.is_superstar)<3
        )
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


CREATE OR REPLACE FUNCTION public.create_random_players_20(p_participant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_host public.participants;
  v_room_id uuid;
  v_target public.participants;
  v_player public.player_catalog;
  v_added integer := 0;
  v_added_target integer;
  v_total integer;
begin
  select p.room_id into v_room_id
  from public.participants p
  where p.id = p_participant_id and p.user_id = auth.uid() and p.is_host;
  if not found then
    raise exception 'Somente o organizador autenticado pode completar os elencos.';
  end if;

  -- Ordem uniforme: sala -> participantes (ordem estável) -> mutações do elenco.
  perform 1 from public.rooms where id = v_room_id for update;
  if not found then raise exception 'Sala da disputa não encontrada.'; end if;

  perform p.id
  from public.participants p
  where p.room_id = v_room_id
  order by p.id
  for update;

  select * into v_host
  from public.participants
  where id = p_participant_id and room_id = v_room_id
    and user_id = auth.uid() and is_host;
  if not found then
    raise exception 'Somente o organizador autenticado pode completar os elencos.';
  end if;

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
          not coalesce(c.is_superstar,false)
          or (select count(*) from public.roster r
              where r.room_id=v_host.room_id and r.participant_id=v_target.id
                and coalesce(r.roster_status,'active')='active' and r.is_superstar)<3
        )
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


CREATE OR REPLACE FUNCTION public.create_random_rosters_23(p_participant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_host public.participants;
  v_room_id uuid;
  v_target public.participants;
  v_player public.player_catalog;
  v_added integer := 0;
  v_added_target integer;
  v_room_count integer;
  v_legends_target integer;
begin
  select p.room_id into v_room_id
  from public.participants p
  where p.id = p_participant_id and p.user_id = auth.uid() and p.is_host;
  if not found then
    raise exception 'Somente o organizador autenticado pode montar os elencos aleatórios.';
  end if;

  -- Ordem uniforme: sala -> participantes (ordem estável) -> mutações do elenco.
  perform 1 from public.rooms where id = v_room_id for update;
  if not found then raise exception 'Sala da disputa não encontrada.'; end if;

  perform p.id
  from public.participants p
  where p.room_id = v_room_id
  order by p.id
  for update;

  select * into v_host
  from public.participants
  where id = p_participant_id and room_id = v_room_id
    and user_id = auth.uid() and is_host;
  if not found then
    raise exception 'Somente o organizador autenticado pode montar os elencos aleatórios.';
  end if;

  if (select count(*) from public.participants where room_id = v_host.room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;

  if exists (select 1 from public.auction_lots where room_id = v_host.room_id and status = 'open') then
    raise exception 'Encerre qualquer disputa aberta antes da montagem automática.';
  end if;

  if exists (
    select 1 from public.roster
    where room_id = v_host.room_id and coalesce(roster_status,'active') = 'active'
  ) then
    raise exception 'A montagem automática só pode ser executada em uma sala com os dois elencos vazios.';
  end if;

  if (select count(*) from public.player_catalog c
      where c.active and coalesce(c.is_legend,false)
        and not exists (
          select 1 from public.auction_lots l
          where l.room_id = v_host.room_id and l.status in ('open','sold')
            and (l.player_id = c.id or lower(trim(l.player_name)) = lower(trim(c.player_name)))
        )) < 6 then
    raise exception 'O catálogo não possui seis Lendas elegíveis para os dois elencos.';
  end if;

  if (select count(*) from public.player_catalog c
      where c.active and not coalesce(c.is_legend,false)
        and not exists (
          select 1 from public.auction_lots l
          where l.room_id = v_host.room_id and l.status in ('open','sold')
            and (l.player_id = c.id or lower(trim(l.player_name)) = lower(trim(c.player_name)))
        )) < 40 then
    raise exception 'O catálogo não possui 40 jogadores não lendários elegíveis.';
  end if;

  -- ETAPA 1: distribuir as três lendas para CADA participante antes
  -- de inserir qualquer jogador comum. O trigger libera a fase comum
  -- somente quando ambos alcançam 3/3 lendas.
  for v_target in
    select * from public.participants
    where room_id = v_host.room_id
    order by created_at, id
    for update
  loop
    v_legends_target := 0;

    for v_player in
      select c.* from public.player_catalog c
      where c.active and coalesce(c.is_legend,false)
        and (
          not coalesce(c.is_superstar,false)
          or (select count(*) from public.roster r
              where r.room_id=v_host.room_id and r.participant_id=v_target.id
                and coalesce(r.roster_status,'active')='active' and r.is_superstar)<3
        )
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
      v_legends_target := v_legends_target + 1;
      v_added := v_added + 1;
    end loop;

    if v_legends_target <> 3 then
      raise exception 'Não foi possível selecionar três Lendas distintas para cada participante.';
    end if;
  end loop;

  -- ETAPA 2: com as seis lendas já inseridas e a fase comum liberada,
  -- completar cada elenco com vinte jogadores comuns, sem repetição.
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
          not coalesce(c.is_superstar,false)
          or (select count(*) from public.roster r
              where r.room_id=v_host.room_id and r.participant_id=v_target.id
                and coalesce(r.roster_status,'active')='active' and r.is_superstar)<3
        )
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

  select count(*) into v_room_count
  from public.roster
  where room_id = v_host.room_id and coalesce(roster_status,'active') = 'active';

  return jsonb_build_object(
    'completed', true,
    'players_added', v_added,
    'players_per_participant', 23,
    'legends_per_participant', 3,
    'random_players_per_participant', 20,
    'room_roster_count', v_room_count,
    'charged', false
  );
end;
$function$;


CREATE OR REPLACE FUNCTION public.fill_remaining_rosters_randomly(p_participant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_host public.participants;
  v_room_id uuid;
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
  select p.room_id into v_room_id
  from public.participants p
  where p.id = p_participant_id and p.user_id = auth.uid() and p.is_host;
  if not found then
    raise exception 'Somente o organizador autenticado pode concluir os elencos.';
  end if;

  -- Ordem uniforme: sala -> participantes (ordem estável) -> mutações do elenco.
  perform 1 from public.rooms where id = v_room_id for update;
  if not found then raise exception 'Sala da disputa não encontrada.'; end if;

  perform p.id
  from public.participants p
  where p.room_id = v_room_id
  order by p.id
  for update;

  select * into v_host
  from public.participants
  where id = p_participant_id and room_id = v_room_id
    and user_id = auth.uid() and is_host;
  if not found then
    raise exception 'Somente o organizador autenticado pode concluir os elencos.';
  end if;
  if (select count(*) from public.participants where room_id=v_host.room_id)<>2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;
  if exists(select 1 from public.auction_lots where room_id=v_host.room_id and status='open') then
    raise exception 'Conclua o lote aberto antes do preenchimento final.';
  end if;
  if exists(select 1 from public.participants p where p.room_id=v_host.room_id
    and (select count(*) from public.roster r where r.room_id=p.room_id and r.participant_id=p.id
      and coalesce(r.roster_status,'active')='active' and r.is_legend)<3) then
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
    where c.active and not c.is_legend
      and (not c.is_superstar or v_superstars<3)
      and not exists(select 1 from public.roster r where r.room_id=v_host.room_id
        and coalesce(r.roster_status,'active')='active' and
        (r.player_id=c.id or (r.player_id is null and lower(trim(r.player_name))=lower(trim(c.player_name)))))
      and not exists(select 1 from public.auction_lots l where l.room_id=v_host.room_id
        and l.status in ('open','sold') and
        (l.player_id=c.id or (l.player_id is null and lower(trim(l.player_name))=lower(trim(c.player_name)))))
      and (
        -- As 18 vagas principais respeitam as quotas do 4-4-2.
        -- Depois delas, as cinco reservas podem ocupar qualquer posição.
        v_target_count>=18
        or (
          v_target_count<18
          and (select count(*) from public.roster r
            where r.room_id=v_host.room_id and r.participant_id=v_target.id
              and coalesce(r.roster_status,'active')='active' and r.position=c.position)
            < case c.position when 'Goleiro' then 2 when 'Lateral-direito' then 2
              when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2 when 'Volante' then 2
              when 'Meio-campo' then 3 when 'Atacante' then 3 else 0 end
        )
      )
    order by
      case when v_target_count<18 then
        case c.position when 'Goleiro' then 1 when 'Lateral-direito' then 2
          when 'Zagueiro' then 3 when 'Lateral-esquerdo' then 4 when 'Volante' then 5
          when 'Meio-campo' then 6 when 'Atacante' then 7 else 99 end
        else 0 end,
      random()
    limit 1;

    if not found then raise exception 'Catálogo insuficiente de jogadores ativos para completar os elencos sem violar as regras.'; end if;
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
$function$;


notify pgrst, 'reload schema';
commit;
