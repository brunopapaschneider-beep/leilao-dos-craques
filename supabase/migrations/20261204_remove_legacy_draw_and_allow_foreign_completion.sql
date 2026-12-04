-- Leilão dos Craques: alinhar o preenchimento automático à regra de atletas estrangeiros.
-- Remove a sobrecarga antiga sem argumentos de open_random_auction_lot; a aplicação usa p_participant_id.
-- Atualiza fill_remaining_rosters_randomly para aceitar qualquer nacionalidade no catálogo ativo.
-- Mantém limite de 23 atletas, três lendas, até três superestrelas, quotas e créditos.
-- Não altera registros históricos.

begin;

drop function if exists public.open_random_auction_lot();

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
$$;

grant execute on function public.fill_remaining_rosters_randomly(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
