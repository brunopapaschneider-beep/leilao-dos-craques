begin;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname='supabase_realtime'
      and schemaname='public'
      and tablename='championship_fixtures_v2'
  ) then
    alter publication supabase_realtime add table public.championship_fixtures_v2;
  end if;
end
$$;

commit;
