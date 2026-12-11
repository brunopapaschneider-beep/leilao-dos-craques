-- Restrict every participant-scoped SECURITY DEFINER RPC to authenticated callers.
-- Explicit participant IDs are validated inside each function; PUBLIC must not
-- be able to invoke these entry points without an authenticated session.
begin;

revoke all on function public.open_random_auction_lot(uuid) from public, anon;
grant execute on function public.open_random_auction_lot(uuid) to authenticated;

revoke all on function public.fill_remaining_rosters_randomly(uuid) from public, anon;
grant execute on function public.fill_remaining_rosters_randomly(uuid) to authenticated;

revoke all on function public.save_lot_proxy(uuid,numeric,numeric,text,uuid) from public, anon;
grant execute on function public.save_lot_proxy(uuid,numeric,numeric,text,uuid) to authenticated;

revoke all on function public.pass_auction_lot(uuid) from public, anon;
grant execute on function public.pass_auction_lot(uuid) to authenticated;

revoke all on function public.respond_to_overbid(text,numeric,uuid) from public, anon;
grant execute on function public.respond_to_overbid(text,numeric,uuid) to authenticated;

revoke all on function public.set_my_club_for_participant(uuid,text,text) from public, anon;
grant execute on function public.set_my_club_for_participant(uuid,text,text) to authenticated;

revoke all on function public.create_random_legends_3(uuid) from public, anon;
grant execute on function public.create_random_legends_3(uuid) to authenticated;

revoke all on function public.create_random_players_20(uuid) from public, anon;
grant execute on function public.create_random_players_20(uuid) to authenticated;

revoke all on function public.create_random_rosters_23(uuid) from public, anon;
grant execute on function public.create_random_rosters_23(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
