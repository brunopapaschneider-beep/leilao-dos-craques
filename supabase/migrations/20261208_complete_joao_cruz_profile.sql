-- Completa o perfil do João Cruz no catálogo do Athletico-PR.
-- Fonte da trajetória: ge, matéria de 23/11/2026.
-- Fonte de identificação e vínculo: CBF.
-- A imagem é uma foto individual publicada pelo ge, creditada a Yan Guimarães/Athletico.com.br.

begin;

update public.player_catalog
set
  peak_career = case
    when peak_career is null or btrim(peak_career) = '' or lower(btrim(peak_career)) = 'cadastro em revisão'
    then 'Consolidação no profissional do Athletico Paranaense. Em 2026, alcançou a marca de 100 jogos pelo clube e somou 11 gols e 13 assistências em sua trajetória profissional pelo Furacão. Na temporada, marcou 5 gols e deu 7 assistências em 41 partidas, destacando-se pela criação de jogadas.'
    else peak_career
  end,
  peak_season = coalesce(nullif(btrim(peak_season), ''), '2026'),
  peak_club = coalesce(nullif(btrim(peak_club), ''), 'Athletico Paranaense'),
  peak_club_country = coalesce(nullif(btrim(peak_club_country), ''), 'Brasil'),
  profile_source_url = coalesce(
    nullif(btrim(profile_source_url), ''),
    'https://www.cbf.com.br/futebol-brasileiro/atletas/campeonato-brasileiro/serie-b/2026/650809'
  ),
  image_url = coalesce(
    nullif(btrim(image_url), ''),
    'https://s03.video.glbimg.com/x240/15272530.jpg'
  ),
  image_source_url = coalesce(
    nullif(btrim(image_source_url), ''),
    'https://ge.globo.com/pr/futebol/times/athletico-pr/noticia/2026/11/23/joao-cruz-completa-100-jogos-pelo-athletico-com-duas-assistencias-em-16-minutos-veja.ghtml'
  )
where player_name = 'João Cruz'
  and nationality = 'Brasil'
  and last_club = 'Athletico Paranaense';

-- Atualiza somente os dados biográficos do lote aberto.
-- Lance, vencedor, status, participante e valores permanecem intocados.
update public.auction_lots al
set
  image_url = coalesce(nullif(btrim(al.image_url), ''), pc.image_url),
  image_source_url = coalesce(nullif(btrim(al.image_source_url), ''), pc.image_source_url),
  profile_source_url = coalesce(nullif(btrim(al.profile_source_url), ''), pc.profile_source_url),
  peak_career = case
    when al.peak_career is null or btrim(al.peak_career) = '' or lower(btrim(al.peak_career)) = 'cadastro em revisão'
    then pc.peak_career
    else al.peak_career
  end,
  peak_season = coalesce(nullif(btrim(al.peak_season), ''), pc.peak_season),
  peak_club = coalesce(nullif(btrim(al.peak_club), ''), pc.peak_club),
  peak_club_country = coalesce(nullif(btrim(al.peak_club_country), ''), pc.peak_club_country)
from public.player_catalog pc
where al.player_name = 'João Cruz'
  and pc.player_name = 'João Cruz'
  and pc.nationality = 'Brasil'
  and pc.last_club = 'Athletico Paranaense'
  and al.status = 'open';

commit;

-- Diagnóstico do cadastro e da disputa atual.
select
  pc.id as player_id,
  pc.player_name,
  pc.peak_season,
  pc.peak_club,
  pc.peak_career,
  pc.image_url,
  pc.image_source_url,
  al.id as auction_lot_id,
  al.status as auction_status,
  al.current_bid,
  al.current_winner
from public.player_catalog pc
left join public.auction_lots al
  on al.player_name = pc.player_name
 and al.status = 'open'
where pc.player_name = 'João Cruz'
  and pc.nationality = 'Brasil'
  and pc.last_club = 'Athletico Paranaense';
