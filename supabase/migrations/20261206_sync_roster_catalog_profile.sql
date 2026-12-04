-- Leilao dos Craques: sincronizacao permanente da ficha do catalogo para o elenco.
-- Complementa lotes e qualquer caminho de contratacao (lance, declinio ou rotina administrativa).
-- Nao altera lances, valores, vencedores, saldos ou jogadores ja contratados, exceto completar
-- campos historicos que estejam vazios a partir do catalogo de origem.

begin;

alter table public.roster
  add column if not exists player_id text,
  add column if not exists is_legend boolean not null default false,
  add column if not exists is_superstar boolean not null default false,
  add column if not exists rating integer,
  add column if not exists nationality text,
  add column if not exists wiki_title text,
  add column if not exists image_url text,
  add column if not exists image_source_url text,
  add column if not exists profile_source_url text,
  add column if not exists last_club text,
  add column if not exists last_club_country text,
  add column if not exists last_club_season text,
  add column if not exists peak_career text,
  add column if not exists peak_season text,
  add column if not exists peak_club text,
  add column if not exists peak_club_country text,
  add column if not exists peak_club_crest_url text,
  add column if not exists last_club_crest_url text;

-- Preenche automaticamente a ficha de qualquer jogador adicionado ao elenco.
create or replace function public.sync_roster_catalog_profile()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
declare
  v_catalog public.player_catalog;
  v_found boolean := false;
begin
  if new.player_id is not null then
    select c.* into v_catalog
    from public.player_catalog c
    where c.id=new.player_id;
    v_found := found;
  end if;

  if not v_found and new.player_name is not null then
    select c.* into v_catalog
    from public.player_catalog c
    where lower(trim(c.player_name))=lower(trim(new.player_name))
    order by c.active desc
    limit 1;
    v_found := found;
  end if;

  if v_found then
    new.player_id := coalesce(new.player_id,v_catalog.id);
    new.player_name := coalesce(new.player_name,v_catalog.player_name);
    new.position := coalesce(new.position,v_catalog.position);
    -- Em INSERT, false pode ser apenas o DEFAULT da coluna; o catalogo e a fonte canonica.
    if tg_op='INSERT' then
      new.is_legend := coalesce(v_catalog.is_legend,false);
      new.is_superstar := coalesce(v_catalog.is_superstar,false);
    else
      new.is_legend := coalesce(new.is_legend,v_catalog.is_legend,false);
      new.is_superstar := coalesce(new.is_superstar,v_catalog.is_superstar,false);
    end if;
    new.rating := coalesce(new.rating,v_catalog.rating);
    new.nationality := coalesce(new.nationality,v_catalog.nationality);
    new.wiki_title := coalesce(new.wiki_title,v_catalog.wiki_title);
    new.image_url := coalesce(nullif(new.image_url,''),v_catalog.image_url);
    new.image_source_url := coalesce(nullif(new.image_source_url,''),v_catalog.image_source_url);
    new.profile_source_url := coalesce(nullif(new.profile_source_url,''),v_catalog.profile_source_url);
    new.last_club := coalesce(nullif(new.last_club,''),v_catalog.last_club);
    new.last_club_country := coalesce(nullif(new.last_club_country,''),v_catalog.last_club_country);
    new.last_club_season := coalesce(nullif(new.last_club_season,''),v_catalog.last_club_season);
    new.peak_career := coalesce(nullif(new.peak_career,''),v_catalog.peak_career);
    new.peak_season := coalesce(nullif(new.peak_season,''),v_catalog.peak_season);
    new.peak_club := coalesce(nullif(new.peak_club,''),v_catalog.peak_club);
    new.peak_club_country := coalesce(nullif(new.peak_club_country,''),v_catalog.peak_club_country);
    new.peak_club_crest_url := coalesce(nullif(new.peak_club_crest_url,''),v_catalog.peak_club_crest_url);
    new.last_club_crest_url := coalesce(nullif(new.last_club_crest_url,''),v_catalog.last_club_crest_url);
  end if;

  return new;
end;
$$;

drop trigger if exists trg_sync_roster_catalog_profile on public.roster;
create trigger trg_sync_roster_catalog_profile
before insert or update of player_id,player_name
on public.roster
for each row
execute function public.sync_roster_catalog_profile();

-- Completa os registros de elenco existentes sem sobrescrever dados preenchidos.
update public.roster r
set player_id=coalesce(r.player_id,c.id),
    is_legend=coalesce(c.is_legend,false),
    is_superstar=coalesce(c.is_superstar,false),
    rating=coalesce(r.rating,c.rating),
    nationality=coalesce(r.nationality,c.nationality),
    wiki_title=coalesce(r.wiki_title,c.wiki_title),
    image_url=coalesce(nullif(r.image_url,''),c.image_url),
    image_source_url=coalesce(nullif(r.image_source_url,''),c.image_source_url),
    profile_source_url=coalesce(nullif(r.profile_source_url,''),c.profile_source_url),
    last_club=coalesce(nullif(r.last_club,''),c.last_club),
    last_club_country=coalesce(nullif(r.last_club_country,''),c.last_club_country),
    last_club_season=coalesce(nullif(r.last_club_season,''),c.last_club_season),
    peak_career=coalesce(nullif(r.peak_career,''),c.peak_career),
    peak_season=coalesce(nullif(r.peak_season,''),c.peak_season),
    peak_club=coalesce(nullif(r.peak_club,''),c.peak_club),
    peak_club_country=coalesce(nullif(r.peak_club_country,''),c.peak_club_country),
    peak_club_crest_url=coalesce(nullif(r.peak_club_crest_url,''),c.peak_club_crest_url),
    last_club_crest_url=coalesce(nullif(r.last_club_crest_url,''),c.last_club_crest_url)
from public.player_catalog c
where (r.player_id=c.id)
   or (r.player_id is null and lower(trim(r.player_name))=lower(trim(c.player_name)));

-- Diagnostico resumido da cobertura das fichas ja contratadas.
select
  count(*) as jogadores_no_elenco,
  count(*) filter (where image_url is not null and btrim(image_url)<>'') as com_foto,
  count(*) filter (where last_club is not null and btrim(last_club)<>'') as com_ultimo_clube,
  count(*) filter (where peak_career is not null and btrim(peak_career)<>'') as com_melhor_fase
from public.roster;

notify pgrst,'reload schema';
commit;
