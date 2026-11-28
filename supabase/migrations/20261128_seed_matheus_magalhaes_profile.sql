-- Cadastro verificado de Matheus Lima Magalhães.
-- Fontes: UEFA (perfil e clube na temporada 2026/27) e ogol/Zerozero (histórico e títulos).
-- Não cadastrar fotografia sem URL de imagem individual conferida.

update public.player_catalog
set
  last_club = 'Estrela Vermelha (Crvena Zvezda)',
  last_club_country = 'Sérvia',
  last_club_season = '2026/27',
  peak_career = 'SC Braga — período de maior continuidade e destaque; conquistou duas Taças de Portugal e duas Taças da Liga.',
  peak_season = '2015/16 a 2023/24',
  profile_source_url = 'https://www.ogol.com.br/jogador/matheus-magalhaes/147075',
  image_url = null,
  image_source_url = null
where lower(trim(player_name)) in ('matheus magalhães', 'matheus magalhaes');


-- Sincroniza também um lote aberto desse atleta, caso já esteja em disputa.
update public.auction_lots l
set
  last_club = p.last_club,
  last_club_country = p.last_club_country,
  last_club_season = p.last_club_season,
  peak_career = p.peak_career,
  peak_season = p.peak_season,
  profile_source_url = p.profile_source_url,
  image_url = p.image_url,
  image_source_url = p.image_source_url
from public.player_catalog p
where l.player_id = p.id
  and lower(trim(p.player_name)) in ('matheus magalhães', 'matheus magalhaes')
  and l.status = 'open';
