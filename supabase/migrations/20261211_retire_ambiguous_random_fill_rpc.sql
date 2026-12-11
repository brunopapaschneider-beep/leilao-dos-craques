-- The application now calls the explicit participant overload.
-- Retire the legacy no-argument RPC, which selected the latest host membership.
begin;

revoke all on function public.fill_remaining_rosters_randomly() from public;
revoke all on function public.fill_remaining_rosters_randomly() from anon;
revoke all on function public.fill_remaining_rosters_randomly() from authenticated;

notify pgrst, 'reload schema';
commit;
