-- Leilao dos Craques: propaga ficha historica e imagem do catalogo para cada lote.
-- Aplicar no Supabase SQL Editor antes de continuar a fase das lendas.
-- Nao altera lances, vencedores, valores, elenco ou historico.

begin;

alter table public.auction_lots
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

create or replace function public.sync_auction_lot_catalog_profile()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_player public.player_catalog;
begin
  if new.player_id is null then
    return new;
  end if;

  select c.* into v_player
  from public.player_catalog c
  where c.id = new.player_id;

  if not found then
    return new;
  end if;

  new.image_url := coalesce(new.image_url, v_player.image_url);
  new.image_source_url := coalesce(new.image_source_url, v_player.image_source_url);
  new.profile_source_url := coalesce(new.profile_source_url, v_player.profile_source_url);
  new.last_club := coalesce(new.last_club, v_player.last_club);
  new.last_club_country := coalesce(new.last_club_country, v_player.last_club_country);
  new.last_club_season := coalesce(new.last_club_season, v_player.last_club_season);
  new.peak_career := coalesce(new.peak_career, v_player.peak_career);
  new.peak_season := coalesce(new.peak_season, v_player.peak_season);
  new.peak_club := coalesce(new.peak_club, v_player.peak_club);
  new.peak_club_country := coalesce(new.peak_club_country, v_player.peak_club_country);
  new.peak_club_crest_url := coalesce(new.peak_club_crest_url, v_player.peak_club_crest_url);
  new.last_club_crest_url := coalesce(new.last_club_crest_url, v_player.last_club_crest_url);

  return new;
end;
$$;

drop trigger if exists trg_sync_auction_lot_catalog_profile on public.auction_lots;
create trigger trg_sync_auction_lot_catalog_profile
before insert or update of player_id
on public.auction_lots
for each row
execute function public.sync_auction_lot_catalog_profile();

-- Recupera tambem os lotes ja criados nesta sala e em outras salas,
-- sem substituir informacoes historicas que ja estejam preenchidas.
update public.auction_lots l
set image_url = coalesce(l.image_url, c.image_url),
    image_source_url = coalesce(l.image_source_url, c.image_source_url),
    profile_source_url = coalesce(l.profile_source_url, c.profile_source_url),
    last_club = coalesce(l.last_club, c.last_club),
    last_club_country = coalesce(l.last_club_country, c.last_club_country),
    last_club_season = coalesce(l.last_club_season, c.last_club_season),
    peak_career = coalesce(l.peak_career, c.peak_career),
    peak_season = coalesce(l.peak_season, c.peak_season),
    peak_club = coalesce(l.peak_club, c.peak_club),
    peak_club_country = coalesce(l.peak_club_country, c.peak_club_country),
    peak_club_crest_url = coalesce(l.peak_club_crest_url, c.peak_club_crest_url),
    last_club_crest_url = coalesce(l.last_club_crest_url, c.last_club_crest_url)
from public.player_catalog c
where l.player_id = c.id;

notify pgrst, 'reload schema';
commit;

-- Diagnostico: mostra quantas lendas ainda estao sem ficha completa na origem.
select
  count(*) filter (where image_url is null or btrim(image_url) = '') as lendas_sem_foto,
  count(*) filter (where last_club is null or btrim(last_club) = '') as lendas_sem_ultimo_clube,
  count(*) filter (where peak_career is null or btrim(peak_career) = '') as lendas_sem_melhor_fase,
  count(*) as total_lendas
from public.player_catalog
where is_legend = true and active = true;
