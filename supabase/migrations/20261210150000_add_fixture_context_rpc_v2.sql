begin;
create or replace function public.get_championship_fixture_context_v2(p_fixture_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_fixture public.championship_fixtures_v2;
  v_home public.championship_entries_v2;
  v_away public.championship_entries_v2;
  v_home_part public.participants;
  v_away_part public.participants;
  v_home_roster jsonb;
  v_away_roster jsonb;
  v_is_organizer boolean;
begin
  if auth.uid() is null then raise exception 'Faça login para consultar o confronto.'; end if;
  select * into v_fixture from public.championship_fixtures_v2
   where id=p_fixture_id;
  if not found then raise exception 'Confronto não encontrado.'; end if;
  select exists(select 1 from public.championship_members_v2 m
    where m.championship_id=v_fixture.championship_id
      and m.user_id=auth.uid() and m.role='organizer') into v_is_organizer;
  select * into v_home from public.championship_entries_v2 where id=v_fixture.home_entry_id;
  select * into v_away from public.championship_entries_v2 where id=v_fixture.away_entry_id;
  select * into v_home_part from public.participants where id=v_home.participant_id;
  select * into v_away_part from public.participants where id=v_away.participant_id;
  if not v_is_organizer and auth.uid() not in (v_home_part.user_id,v_away_part.user_id) then
    raise exception 'Somente os clubes deste confronto e o organizador podem consultar as escalações.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',r.id,'player_name',r.player_name,'position',r.position,'is_legend',r.is_legend,
    'rating',r.rating,'image_url',r.image_url,'nationality',r.nationality,
    'wiki_title',r.wiki_title,'last_club',r.last_club,'last_club_country',r.last_club_country,
    'last_club_season',r.last_club_season,'peak_career',r.peak_career,
    'peak_season',r.peak_season,'roster_status',r.roster_status
  ) order by r.created_at,r.id),'[]'::jsonb) into v_home_roster
  from public.roster r where r.participant_id=v_home.participant_id
    and coalesce(r.roster_status,'active')='active';
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',r.id,'player_name',r.player_name,'position',r.position,'is_legend',r.is_legend,
    'rating',r.rating,'image_url',r.image_url,'nationality',r.nationality,
    'wiki_title',r.wiki_title,'last_club',r.last_club,'last_club_country',r.last_club_country,
    'last_club_season',r.last_club_season,'peak_career',r.peak_career,
    'peak_season',r.peak_season,'roster_status',r.roster_status
  ) order by r.created_at,r.id),'[]'::jsonb) into v_away_roster
  from public.roster r where r.participant_id=v_away.participant_id
    and coalesce(r.roster_status,'active')='active';
  return jsonb_build_object(
    'fixture_id',v_fixture.id,'championship_id',v_fixture.championship_id,
    'round_id',v_fixture.round_id,'status',v_fixture.status,
    'match_state',v_fixture.match_state,'match_history',v_fixture.match_history,
    'match_series',v_fixture.match_series,'home_score',v_fixture.home_score,
    'away_score',v_fixture.away_score,
    'teams',jsonb_build_array(
      jsonb_build_object('participant_id',v_home_part.id,'user_id',v_home_part.user_id,
        'display_name',v_home.display_name_snapshot,'club_name',v_home.club_name_snapshot,
        'roster',v_home_roster),
      jsonb_build_object('participant_id',v_away_part.id,'user_id',v_away_part.user_id,
        'display_name',v_away.display_name_snapshot,'club_name',v_away.club_name_snapshot,
        'roster',v_away_roster)
    )
  );
end;
$$;
revoke all on function public.get_championship_fixture_context_v2(uuid) from public,anon;
grant execute on function public.get_championship_fixture_context_v2(uuid) to authenticated;
notify pgrst,'reload schema';
commit;