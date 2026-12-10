begin;
revoke all on public.championships_v2,public.championship_members_v2,
  public.championship_entries_v2,public.championship_rounds_v2,public.championship_fixtures_v2
from public,anon,authenticated;
grant select on public.championships_v2,public.championship_members_v2,
  public.championship_entries_v2,public.championship_rounds_v2,public.championship_fixtures_v2
to authenticated;
notify pgrst,'reload schema';
commit;