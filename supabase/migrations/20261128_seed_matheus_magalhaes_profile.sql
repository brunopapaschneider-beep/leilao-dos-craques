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
