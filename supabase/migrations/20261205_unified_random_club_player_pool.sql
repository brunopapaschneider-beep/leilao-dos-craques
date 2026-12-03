-- Leilao dos Craques: libera automaticamente o sorteio global apos as 6 lendas.
-- O mercado de jogadores comuns e formado por todos os atletas ativos em club_players
-- dos clubes ativos da temporada 2026. A escolha do clube do participante e apenas identidade,
-- nao filtro do sorteio.
-- Preserva lendas, lances, saldos, elencos, transacoes e historico.

begin;

-- Garante que os dados de perfil do catalogo acompanhem os lotes.
alter table public.auction_lots
  add column if not exists image_url text,
  add column if not exists image_source_url text,
  add column if not exists profile_source_url text,
  add column if not exists last_club text,
  add column if not exists last_club_country text,
  add column if not exists last_club_season text,
  add column if not exists peak_career text,
  add column if not exists peak_season text,
  add column if not exists peak_club text,
  add column if not exists peak_club_country text,
  add column if not exists peak_club_crest_url text,
  add column if not exists last_club_crest_url text;

-- Ao registrar a sexta lenda, libera a fase global de jogadores automaticamente.
create or replace function public.finish_legend_phase_when_complete()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
declare
  v_phase text;
  v_participants integer;
  v_complete integer;
begin
  if coalesce(new.roster_status,'active') <> 'active'
     or not coalesce(new.is_legend,false) then
    return new;
  end if;

  select r.auction_phase into v_phase
  from public.rooms r
  where r.id=new.room_id
  for update;

  if not found or v_phase <> 'legends' then
    return new;
  end if;

  select count(*) into v_participants
  from public.participants p
  where p.room_id=new.room_id;

  if v_participants <> 2 then
    return new;
  end if;

  select count(*) into v_complete
  from public.participants p
  where p.room_id=new.room_id
    and (select count(*) from public.roster x
         where x.room_id=new.room_id
           and x.participant_id=p.id
           and x.is_legend=true
           and coalesce(x.roster_status,'active')='active') >= 3;

  if v_complete = 2 then
    update public.rooms
    set auction_phase='players',
        legend_catalog_lock=false
    where id=new.room_id;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_finish_legend_phase_when_complete on public.roster;
create trigger trg_finish_legend_phase_when_complete
after insert or update of is_legend, roster_status, participant_id
on public.roster
for each row
execute function public.finish_legend_phase_when_complete();

-- Sorteio global: todos os jogadores vinculados aos clubes ativos da temporada 2026.
-- Nao usa player_catalog.active, pois a ativacao do atleta e controlada por club_players.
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
  select p.* into v_part
  from public.participants p
  where p.id=p_participant_id and p.user_id=auth.uid();
  if not found then
    raise exception 'Participante invalido ou nao autenticado nesta sala.';
  end if;

  select r.* into v_room
  from public.rooms r
  where r.id=v_part.room_id
  for update;
  if not found then raise exception 'Sala nao encontrada.'; end if;

  if (select count(*) from public.participants where room_id=v_part.room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;

  if exists(select 1 from public.auction_lots where room_id=v_part.room_id and status='open') then
    raise exception 'Finalize a disputa atual antes de sortear outro jogador.';
  end if;

  select p.* into v_other
  from public.participants p
  where p.room_id=v_part.room_id and p.id<>v_part.id
  order by p.created_at,p.id
  limit 1;

  select count(*) into v_part_legends
  from public.roster r
  where r.room_id=v_part.room_id and r.participant_id=v_part.id
    and r.is_legend and coalesce(r.roster_status,'active')='active';

  select count(*) into v_other_legends
  from public.roster r
  where r.room_id=v_part.room_id and r.participant_id=v_other.id
    and r.is_legend and coalesce(r.roster_status,'active')='active';

  v_phase:=coalesce(v_room.auction_phase,'legends');
  v_turn:=v_room.draw_turn_participant_id;

  -- Compatibilidade e recuperacao segura de salas que ja estavam em legends_complete.
  if v_phase='legends_complete' then
    if v_part_legends>=3 and v_other_legends>=3 then
      update public.rooms
      set auction_phase='players',legend_catalog_lock=false
      where id=v_part.room_id;
      v_phase:='players';
    else
      raise exception 'A fase das lendas ainda nao esta completa para os dois participantes.';
    end if;
  end if;

  if v_phase='legends' then
    if v_part_legends>=3 and v_other_legends>=3 then
      update public.rooms set auction_phase='players',legend_catalog_lock=false
      where id=v_part.room_id;
      v_phase:='players';
    else
      select count(*),(array_agg(p.id order by p.created_at,p.id))[1]
      into v_remaining_count,v_remaining_id
      from public.participants p
      where p.room_id=v_part.room_id
        and (select count(*) from public.roster r
             where r.room_id=p.room_id and r.participant_id=p.id
               and r.is_legend and coalesce(r.roster_status,'active')='active')<3;

      if v_remaining_count=1 then
        if v_part.id<>v_remaining_id then
          raise exception 'Somente o participante que ainda nao completou as tres lendas pode sortear.';
        end if;
      else
        if v_turn is null then
          select p.id into v_turn from public.participants p
          where p.room_id=v_part.room_id order by p.created_at,p.id limit 1;
          update public.rooms set draw_turn_participant_id=v_turn where id=v_part.room_id;
        end if;
        if v_part.id<>v_turn then
          raise exception 'Ainda nao e sua vez de sortear. Aguarde o outro participante.';
        end if;
      end if;
    end if;
  end if;

  if v_phase='players' then
    if v_turn is null then
      select p.id into v_turn from public.participants p
      where p.room_id=v_part.room_id order by p.created_at,p.id limit 1;
    end if;
    if v_part.id<>v_turn then
      raise exception 'Ainda nao e sua vez de sortear. Aguarde o outro participante.';
    end if;
  end if;

  if v_phase='legends' then
    select c.* into v_player
    from public.player_catalog c
    where c.active and c.is_legend
      and not exists(
        select 1 from public.auction_lots l
        where l.room_id=v_part.room_id
          and (l.player_id=c.id or
            regexp_replace(lower(trim(l.player_name)),'[^[:alnum:]]','','g')=
            regexp_replace(lower(trim(c.player_name)),'[^[:alnum:]]','','g'))
      )
      and not exists(
        select 1 from public.roster r
        where r.room_id=v_part.room_id
          and regexp_replace(lower(trim(r.player_name)),'[^[:alnum:]]','','g')=
              regexp_replace(lower(trim(c.player_name)),'[^[:alnum:]]','','g')
      )
      and exists(
        select 1 from public.participants p
        where p.room_id=v_part.room_id
          and (select count(*) from public.roster r
               where r.participant_id=p.id and coalesce(r.roster_status,'active')='active')<23
          and (
            (select count(*) from public.roster r
             where r.participant_id=p.id and coalesce(r.roster_status,'active')='active')>=18
            or
            (select count(*) from public.roster r
             where r.participant_id=p.id and coalesce(r.roster_status,'active')='active'
               and r.position=c.position)
              < case c.position
                  when 'Goleiro' then 2 when 'Lateral-direito' then 2
                  when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
                  when 'Volante' then 2 when 'Meio-campo' then 3
                  when 'Atacante' then 3 else 0 end
          )
      )
    order by random()
    limit 1;

    if not found then
      raise exception 'Nao ha lendas ineditas disponiveis no catalogo para completar as vagas.';
    end if;
  elsif v_phase='players' then
    select c.* into v_player
    from public.player_catalog c
    where not c.is_legend
      and exists(
        select 1
        from public.club_players cp
        join public.clubs cl on cl.id=cp.club_id
        where cp.player_id=c.id
          and cp.season=2026
          and cp.squad_status='active'
          and cl.season=2026
          and cl.active=true
      )
      and not exists(
        select 1 from public.auction_lots l
        where l.room_id=v_part.room_id
          and (l.player_id=c.id or
            regexp_replace(lower(trim(l.player_name)),'[^[:alnum:]]','','g')=
            regexp_replace(lower(trim(c.player_name)),'[^[:alnum:]]','','g'))
      )
      and not exists(
        select 1 from public.roster r
        where r.room_id=v_part.room_id
          and (r.player_id=c.id or
            regexp_replace(lower(trim(r.player_name)),'[^[:alnum:]]','','g')=
            regexp_replace(lower(trim(c.player_name)),'[^[:alnum:]]','','g'))
      )
      and exists(
        select 1 from public.participants p
        where p.room_id=v_part.room_id
          and (select count(*) from public.roster r
               where r.participant_id=p.id and coalesce(r.roster_status,'active')='active')<23
          and (
            (select count(*) from public.roster r
             where r.participant_id=p.id and coalesce(r.roster_status,'active')='active')>=18
            or
            (select count(*) from public.roster r
             where r.participant_id=p.id and coalesce(r.roster_status,'active')='active'
               and r.position=c.position)
              < case c.position
                  when 'Goleiro' then 2 when 'Lateral-direito' then 2
                  when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2
                  when 'Volante' then 2 when 'Meio-campo' then 3
                  when 'Atacante' then 3 else 0 end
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

  insert into public.auction_lots
    (room_id,player_id,player_name,position,nationality,wiki_title,rating,
     is_superstar,is_legend,starting_bid,current_bid)
  values
    (v_part.room_id,v_player.id,v_player.player_name,v_player.position,
     v_player.nationality,v_player.wiki_title,v_player.rating,
     v_player.is_superstar,v_player.is_legend,1,1)
  returning * into v_lot;

  update public.rooms
  set status='active',
      auction_phase=v_phase,
      draw_turn_participant_id=case
        when v_phase='legends' and v_other_legends>=3 and v_part_legends<3
          then v_part.id
        else v_other.id
      end
  where id=v_part.room_id;

  return v_lot.id;
end;
$$;

grant execute on function public.open_random_auction_lot(uuid) to authenticated;

-- Libera tambem as salas de teste que ja completaram 3 lendas por participante.
-- Nao toca nas salas com fase incompleta nem altera qualquer contratacao.
update public.rooms rm
set auction_phase='players',legend_catalog_lock=false
where rm.auction_phase='legends_complete'
  and coalesce(rm.legend_catalog_lock,false)=true
  and (select count(*) from public.participants p where p.room_id=rm.id)=2
  and not exists(
    select 1 from public.participants p
    where p.room_id=rm.id
      and (select count(*) from public.roster r
           where r.room_id=rm.id and r.participant_id=p.id
             and r.is_legend=true and coalesce(r.roster_status,'active')='active')<3
  );

notify pgrst,'reload schema';
commit;

-- Diagnostico global do universo de sorteio: clubes e atletas ativos na temporada.
select
  count(distinct cl.id) as clubes_ativos_2026,
  count(distinct cp.player_id) as jogadores_disponiveis_2026
from public.clubs cl
join public.club_players cp on cp.club_id=cl.id
where cl.season=2026
  and cl.active=true
  and cp.season=2026
  and cp.squad_status='active';
