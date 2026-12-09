-- Quando apenas um participante ainda precisa completar as três lendas,
-- a dispensa de uma lenda encerra o lote imediatamente e mantém o sorteio
-- exclusivamente com esse participante. O outro não precisa passar o lote.
begin;
do $migration$
declare
  v_definition text;
  v_updated text;
  v_old text;
  v_new text;
begin
  v_definition := pg_get_functiondef('public.pass_auction_lot(uuid)'::regprocedure);

  v_old := '  v_count integer;';
  v_new := v_old || chr(10) || '  v_remaining_count integer := 0;' || chr(10) || '  v_remaining_id uuid;';
  if position(v_old in v_definition)=0 then
    raise exception 'Declaracao de variaveis nao localizada.';
  end if;
  v_updated := replace(v_definition,v_old,v_new);

  v_old := '  update public.participants set passed_lot_id=v_lot.id where id=v_part.id;';
  v_new := '  if v_lot.is_legend then' || chr(10) ||
    '    select count(*),(array_agg(p.id order by p.created_at,p.id))[1]' || chr(10) ||
    '      into v_remaining_count,v_remaining_id' || chr(10) ||
    '    from public.participants p' || chr(10) ||
    '    where p.room_id=v_part.room_id' || chr(10) ||
    '      and (select count(*) from public.roster r' || chr(10) ||
    '        where r.room_id=p.room_id and r.participant_id=p.id' || chr(10) ||
    '          and coalesce(r.roster_status,''active'')=''active'' and r.is_legend)<3;' || chr(10) ||
    '    if v_remaining_count=1 and v_part.id<>v_remaining_id then' || chr(10) ||
    '      raise exception ''Somente o participante que ainda precisa completar as lendas pode dispensar este atleta.'';' || chr(10) ||
    '    end if;' || chr(10) ||
    '  end if;' || chr(10) || v_old;
  if position(v_old in v_updated)=0 then
    raise exception 'Ponto de registro de dispensa nao localizado.';
  end if;
  v_updated := replace(v_updated,v_old,v_new);

  v_old := '  if v_count>=2 then';
  v_new := '  if v_count>=2 or (v_lot.is_legend and v_remaining_count=1) then';
  if position(v_old in v_updated)=0 then
    raise exception 'Condicao de encerramento nao localizada.';
  end if;
  v_updated := replace(v_updated,v_old,v_new);

  v_old := '  return jsonb_build_object(''passed'',true,''closed'',v_count>=2,''lot_id'',v_lot.id);';
  v_new := '  if v_lot.is_legend and v_remaining_count=1 then' || chr(10) ||
    '    update public.participants set passed_lot_id=null where room_id=v_part.room_id;' || chr(10) ||
    '    update public.rooms set auction_phase=''legends'',legend_catalog_lock=true,draw_turn_participant_id=v_remaining_id where id=v_part.room_id;' || chr(10) ||
    '  end if;' || chr(10) ||
    '  return jsonb_build_object(''passed'',true,''closed'',(v_count>=2 or (v_lot.is_legend and v_remaining_count=1)),''lot_id'',v_lot.id);';
  if position(v_old in v_updated)=0 then
    raise exception 'Retorno de dispensa nao localizado.';
  end if;
  v_updated := replace(v_updated,v_old,v_new);

  execute v_updated;
end;
$migration$;
notify pgrst,'reload schema';
commit;
