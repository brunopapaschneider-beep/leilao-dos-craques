create or replace function public.guard_legend_proxy_limit()
returns trigger language plpgsql security definer set search_path = public
as $function$
declare v_room_id uuid; v_is_legend boolean; v_count integer;
begin
  select l.room_id,l.is_legend into v_room_id,v_is_legend
  from public.auction_lots l where l.id=new.lot_id;
  if not found or not coalesce(v_is_legend,false) then return new; end if;
  perform 1 from public.participants p
  where p.id=new.participant_id and p.room_id=v_room_id for update;
  if not found then raise exception 'Participante inválido para este lote.'; end if;
  select count(*) into v_count from public.roster r
  where r.room_id=v_room_id and r.participant_id=new.participant_id
    and r.is_legend and coalesce(r.roster_status,'active')='active';
  if v_count>=3 then raise exception 'Você já contratou 3 lendas e não pode configurar lances para outra.'; end if;
  return new;
end;
$function$;

create or replace function public.guard_legend_bid_limit()
returns trigger language plpgsql security definer set search_path = public
as $function$
declare v_room_id uuid; v_is_legend boolean; v_count integer;
begin
  select l.room_id,l.is_legend into v_room_id,v_is_legend
  from public.auction_lots l where l.id=new.lot_id for update;
  if not found or not coalesce(v_is_legend,false) then return new; end if;
  perform 1 from public.participants p
  where p.id=new.participant_id and p.room_id=v_room_id for update;
  if not found then raise exception 'Participante inválido para este lote.'; end if;
  select count(*) into v_count from public.roster r
  where r.room_id=v_room_id and r.participant_id=new.participant_id
    and r.is_legend and coalesce(r.roster_status,'active')='active';
  if v_count>=3 then raise exception 'Você já contratou 3 lendas e não pode disputar outra.'; end if;
  return new;
end;
$function$;
notify pgrst,'reload schema';