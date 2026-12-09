-- Impede disputar posições já completas na composição principal.
-- As cinco vagas flexíveis do elenco de 23 permanecem reservadas ao preenchimento final automático.
begin;
create or replace function public.can_add_roster_position(p_room_id uuid,p_participant_id uuid,p_position text)
returns boolean language plpgsql stable security definer set search_path=public as $function$
declare v_total integer; v_position_count integer; v_required integer;
begin
 select count(*) into v_total from public.roster r where r.room_id=p_room_id and r.participant_id=p_participant_id and coalesce(r.roster_status,'active')='active';
 if v_total>=23 or v_total>=18 then return false; end if;
 v_required:=case p_position when 'Goleiro' then 2 when 'Lateral-direito' then 2 when 'Zagueiro' then 4 when 'Lateral-esquerdo' then 2 when 'Volante' then 2 when 'Meio-campo' then 3 when 'Atacante' then 3 else 0 end;
 if v_required=0 then return false; end if;
 select count(*) into v_position_count from public.roster r where r.room_id=p_room_id and r.participant_id=p_participant_id and coalesce(r.roster_status,'active')='active' and r.position=p_position;
 return v_position_count<v_required;
end;
$function$;
do $migration$
declare v_definition text; v_updated text;
v_replacement text := 'and exists ('||chr(10)||'        select 1 from public.participants eligible_participant'||chr(10)||'        where eligible_participant.room_id=v_part.room_id'||chr(10)||'          and public.can_add_roster_position(v_part.room_id,eligible_participant.id,c.position)'||chr(10)||'      )'||chr(10)||'    order by random()'||chr(10)||'    limit 1;';
begin
 v_definition:=pg_get_functiondef('public.open_random_auction_lot(uuid)'::regprocedure);
 v_updated:=regexp_replace(v_definition,'order by random\(\)\s+limit 1;',v_replacement,'g');
 if v_updated=v_definition then raise exception 'Não foi possível localizar os pontos de seleção do sorteio. Migração cancelada.'; end if;
 execute v_updated;
end;
$migration$;
grant execute on function public.can_add_roster_position(uuid,uuid,text) to authenticated;

-- Não permite que uma decisão pendente reative lance manual/automático
-- para participante que já não possui vaga posicional elegível. Declinar segue permitido.
do $migration$
declare
  v_definition text;
  v_updated text;
  v_needle text := 'if p_action=''decline'' then';
  v_replacement text := 'if p_action<>''decline'' and not public.can_add_roster_position(v_part.room_id,v_part.id,v_lot.position) then' || chr(10) ||
    '    raise exception ''Você já completou as vagas posicionais necessárias e não pode continuar nesta disputa.'';' || chr(10) ||
    '  end if;' || chr(10) ||
    '  if p_action=''decline'' then';
begin
  v_definition:=pg_get_functiondef('public.respond_to_overbid(text,numeric,uuid)'::regprocedure);
  if position(v_needle in v_definition)=0 then
    raise exception 'Não foi possível localizar a validação de decisão de lance. Migração cancelada.';
  end if;
  v_updated:=replace(v_definition,v_needle,v_replacement);
  execute v_updated;
end;
$migration$;

notify pgrst,'reload schema';
commit;
