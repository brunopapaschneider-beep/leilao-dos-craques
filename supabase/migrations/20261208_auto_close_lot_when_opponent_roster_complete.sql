-- Quando o participante adversario ja completou o elenco/nao pode adquirir
-- a posicao, nao exigir declinio ou resposta: fechar o lote e confirmar
-- automaticamente a contratacao do participante que deu o lance.
begin;
do $migration$
declare
  v_definition text;
  v_updated text;
  v_needle text;
  v_replacement text;
begin
  v_definition := pg_get_functiondef('public.place_auction_bid(numeric)'::regprocedure);
  v_needle := '  v_other_setting public.lot_proxy_settings;';
  if position(v_needle in v_definition)=0 then raise exception 'Declaracao de variaveis nao localizada.'; end if;
  v_updated := replace(v_definition,v_needle,v_needle || chr(13)||chr(10)||'  v_catalog public.player_catalog;');
  v_needle := 'if found then' || chr(13)||chr(10) ||
    '    select * into v_other_setting from public.lot_proxy_settings' || chr(13)||chr(10) ||
    '    where lot_id=v_lot.id and participant_id=v_other.id;';
  v_replacement := 'if found then' || chr(13)||chr(10) ||
    '    if not public.can_add_roster_position(v_other.room_id,v_other.id,v_lot.position) then' || chr(13)||chr(10) ||
    '      update public.auction_lots set status=''sold'',closed_at=now(),awaiting_response_from=null,awaiting_response_at=null where id=v_lot.id;' || chr(13)||chr(10) ||
    '      update public.participants set market_credit=market_credit-least(market_credit,v_lot.current_bid),spent=spent+greatest(0,v_lot.current_bid-market_credit) where id=v_part.id and room_id=v_part.room_id;' || chr(13)||chr(10) ||
    '      select c.* into v_catalog from public.player_catalog c where c.id=v_lot.player_id;' || chr(13)||chr(10) ||
    '      insert into public.roster (room_id,participant_id,player_id,player_name,position,winning_bid,is_legend,is_superstar,rating,nationality,wiki_title,image_url,image_source_url,profile_source_url,last_club,last_club_country,last_club_season,peak_career,peak_season,peak_club,peak_club_country,peak_club_crest_url,last_club_crest_url)' || chr(13)||chr(10) ||
    '      values (v_part.room_id,v_part.id,v_lot.player_id,coalesce(v_catalog.player_name,v_lot.player_name),coalesce(v_catalog.position,v_lot.position),v_lot.current_bid,coalesce(v_catalog.is_legend,v_lot.is_legend,false),coalesce(v_catalog.is_superstar,v_lot.is_superstar,false),coalesce(v_catalog.rating,v_lot.rating),coalesce(v_catalog.nationality,v_lot.nationality),coalesce(v_catalog.wiki_title,v_lot.wiki_title),coalesce(v_catalog.image_url,v_lot.image_url),coalesce(v_catalog.image_source_url,v_lot.image_source_url),coalesce(v_catalog.profile_source_url,v_lot.profile_source_url),coalesce(v_catalog.last_club,v_lot.last_club),coalesce(v_catalog.last_club_country,v_lot.last_club_country),coalesce(v_catalog.last_club_season,v_lot.last_club_season),coalesce(v_catalog.peak_career,v_lot.peak_career),coalesce(v_catalog.peak_season,v_lot.peak_season),coalesce(v_catalog.peak_club,v_lot.peak_club),coalesce(v_catalog.peak_club_country,v_lot.peak_club_country),coalesce(v_catalog.peak_club_crest_url,v_lot.peak_club_crest_url),coalesce(v_catalog.last_club_crest_url,v_lot.last_club_crest_url));' || chr(13)||chr(10) ||
    '      return jsonb_build_object(''accepted'',true,''automatic_close'',true,''winner'',v_part.id,''lot_id'',v_lot.id);' || chr(13)||chr(10) ||
    '    end if;' || chr(13)||chr(10) ||
    '    select * into v_other_setting from public.lot_proxy_settings' || chr(13)||chr(10) ||
    '    where lot_id=v_lot.id and participant_id=v_other.id;';
  if position(v_needle in v_updated)=0 then raise exception 'Ponto de resposta do adversario nao localizado.'; end if;
  v_updated := replace(v_updated,v_needle,v_replacement);
  execute v_updated;
end;
$migration$;
notify pgrst,'reload schema';
commit;