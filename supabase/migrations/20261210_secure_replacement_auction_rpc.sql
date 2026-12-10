-- Restrict replacement-lot creation to authenticated participants only.
-- The function is SECURITY DEFINER and must not inherit PostgreSQL's default
-- EXECUTE privilege for PUBLIC.
begin;

revoke all on function public.open_replacement_auction_lot(text) from public;
revoke all on function public.open_replacement_auction_lot(text) from anon;
grant execute on function public.open_replacement_auction_lot(text) to authenticated;

notify pgrst, 'reload schema';
commit;
