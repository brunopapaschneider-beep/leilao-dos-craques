revoke all on function public.start_room_match(uuid,jsonb,boolean) from public, anon, authenticated;
revoke all on function public.advance_room_match(uuid,jsonb) from public, anon, authenticated;
revoke all on function public.set_room_match_ready(uuid,boolean) from public, anon, authenticated;
grant execute on function public.start_room_match(uuid,jsonb,boolean) to authenticated;
grant execute on function public.advance_room_match(uuid,jsonb) to authenticated;
grant execute on function public.set_room_match_ready(uuid,boolean) to authenticated;
