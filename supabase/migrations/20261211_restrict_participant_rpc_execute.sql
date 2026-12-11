-- Restrict participant-scoped SECURITY DEFINER RPCs to authenticated callers.
-- The functions validate the exact participant against auth.uid() internally.
begin;

revoke all on function public.open_random_auction_lot(uuid) from public, anon;
grant execute on function public.open_random_auction_lot(uuid) to authenticated;

revoke all on function public.fill_remaining_rosters_randomly(uuid) from public, anon;
grant execute on function public.fill_remaining_rosters_randomly(uuid) to authenticated;

revoke all on function public.pass_auction_lot(uuid) from public, anon;
grant execute on function public.pass_auction_lot(uuid) to authenticated;

revoke all on function public.respond_to_overbid(text,numeric,uuid) from public, anon;
grant execute on function public.respond_to_overbid(text,numeric,uuid) to authenticated;

-- Retire legacy RPCs that infer the participant from the user's latest room.
-- The current client no longer calls either function.
revoke all on function public.open_auction_lot(text,text,numeric) from public, anon, authenticated;
revoke all on function public.set_my_private_limit(numeric) from public, anon, authenticated;

notify pgrst, 'reload schema';
commit;
