-- Reabre a fase das lendas quando ainda houver participante sem 3 lendas.
-- Isso permite concluir a terceira lenda antes do preenchimento aleatorio dos elencos.
begin;
do $migration$
declare
  v_definition text;
  v_updated text;
  v_needle text := 'v_phase:=coalesce(v_room.auction_phase,''legends'');';
  v_replacement text := v_needle || E'\n\n  -- Se algum participante ainda nao completou as tres lendas,\n  -- reabre temporariamente a fase de lendas antes do preenchimento final.\n  if exists (\n    select 1 from public.participants p\n    where p.room_id=v_part.room_id\n      and (\n        select count(*) from public.roster r\n        where r.room_id=p.room_id and r.participant_id=p.id\n          and coalesce(r.roster_status,''active'')=''active'' and r.is_legend\n      ) < 3\n  ) then\n    v_phase:=''legends'';\n    update public.rooms\n    set auction_phase=''legends'', legend_catalog_lock=true\n    where id=v_part.room_id;\n  end if;';
begin
  v_definition:=pg_get_functiondef('public.open_random_auction_lot(uuid)'::regprocedure);
  if position(v_needle in v_definition)=0 then
    raise exception 'Nao foi possivel localizar o ponto de transicao da fase no sorteio. Migracao cancelada.';
  end if;
  v_updated:=replace(v_definition,v_needle,v_replacement);
  execute v_updated;
end;
$migration$;
notify pgrst,'reload schema';
commit;
