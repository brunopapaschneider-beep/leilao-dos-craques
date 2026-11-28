-- Primeiro lote de enriquecimento do catálogo (20 primeiros registros).
-- Atualiza apenas atletas com correspondência suficientemente segura.
-- Não preenche fotos nem "melhor fase" sem URL/imagem ou evidência específica verificável.
-- Registros ambíguos permanecem pendentes para revisão manual.

update public.player_catalog
set last_club='CD Nacional (empréstimo do Paris Saint-Germain)',
    last_club_country='Portugal',
    last_club_season='2026/27',
    profile_source_url='https://www.psg.fr/en/content/pr-renato-marin-joins-cd-nacional-on-season-long-loan'
where id='br-0002-renatomarin';

update public.player_catalog
set last_club='Zenit',
    last_club_country='Rússia',
    last_club_season='2026',
    peak_career='Campeão do Campeonato Sul-Americano Sub-20 com a Seleção Brasileira; também conquistou títulos nacionais pelo Zenit.',
    peak_season='2023–24',
    profile_source_url='https://pt.wikipedia.org/wiki/Pedrinho_(futebolista,_2006)'
where id='br-0003-pedrinho2006';

update public.player_catalog
set last_club='Cremonese (empréstimo do Como 1907)',
    last_club_country='Itália',
    last_club_season='2026/27',
    profile_source_url='https://www.soccerway.com/player/jack-fellipe/4bKWOzzb/'
where id='br-0004-fellipejack';

update public.player_catalog
set last_club='Union Saint-Gilloise Sub-23',
    last_club_country='Bélgica',
    last_club_season='2026',
    profile_source_url='https://www.transfermarkt.com.br/rafael-devisate/profil/spieler/1161411'
where id='br-0005-rafaeldevisate';

update public.player_catalog
set last_club='RC Strasbourg',
    last_club_country='França',
    last_club_season='2026/27',
    profile_source_url='https://www.chelseafc.com/en/news/article/deivid-washington-completes-permanent-transfer'
where id='br-0006-deividwashington';

update public.player_catalog
set last_club='Shakhtar Donetsk',
    last_club_country='Ucrânia',
    last_club_season='2026/27',
    profile_source_url='https://www.transfermarkt.com.br/newerton/profil/spieler/1082823'
where id='br-0007-newerton';

update public.player_catalog
set last_club='ABC Futebol Clube',
    last_club_country='Brasil',
    last_club_season='2026',
    profile_source_url='https://www.transfermarkt.com/mateus-bernardo/profil/spieler/1086419'
where id='br-0009-mateusbernardo';

update public.player_catalog
set last_club='Al-Nassr',
    last_club_country='Arábia Saudita',
    last_club_season='2026',
    profile_source_url='https://en.wikipedia.org/wiki/%C3%82ngelo_Gabriel'
where id='br-0010-angelo';

update public.player_catalog
set last_club='AO Egaleo',
    last_club_country='Grécia',
    last_club_season='2025/26',
    profile_source_url='https://www.transfermarkt.com/guilherme-zimovski/profil/spieler/973575'
where id='br-0012-guilhermezimovski';

update public.player_catalog
set last_club='Juventude',
    last_club_country='Brasil',
    last_club_season='2026',
    profile_source_url='https://www.transfermarkt.com.br/ze-henrique/profil/spieler/1031409'
where id='br-0015-zehenrique';

update public.player_catalog
set last_club='Al Dhafra',
    last_club_country='Emirados Árabes Unidos',
    last_club_season='2026',
    peak_career='Destaque no Cruzeiro Sub-20, com 23 gols entre 2021 e 2023; também foi eleito melhor jogador brasileiro de uma rodada do campeonato saudita.',
    peak_season='2021–2023 e 2026',
    profile_source_url='https://ge.globo.com/google/amp/ro/noticia/2026/08/06/ex-cruzeiro-atacante-rondoniense-arielson-troca-de-clube-no-oriente-medio-e-assina-com-o-al-dhafra.ghtml'
where id='br-0016-arielson';

update public.player_catalog
set last_club='Shakhtar Donetsk',
    last_club_country='Ucrânia',
    last_club_season='2026/27',
    peak_career='Temporada 2025/26: participou da campanha de títulos nacionais do Shakhtar e marcou gols na liga ucraniana.',
    peak_season='2025/26',
    profile_source_url='https://upl.ua/en/people/view/70361'
where id='br-0017-eguinaldo';

update public.player_catalog
set last_club='Santa Cruz',
    last_club_country='Brasil',
    last_club_season='2026',
    profile_source_url='https://www.transfermarkt.com.br/gabriel-souza/profil/spieler/994229'
where id='br-0018-gabrielsouza2004';

update public.player_catalog
set last_club='Sporting CP',
    last_club_country='Portugal',
    last_club_season='2026/27',
    peak_career='Temporada 2023/24: realizou 11 partidas pelo CD Feirense na Liga Portugal.',
    peak_season='2023/24',
    profile_source_url='https://www.ligaportugal.pt/jogador/77515/diego-calai/20262027/303'
where id='br-0019-diegocalai';

-- Felipe Rodriguez-Gentile: nacionalidade divergente entre fontes; não atualizar até revisão.
-- Luis Pires, Vitinho (2004), Zé Henrique e demais registros sem correspondência segura
-- permanecem pendentes. Fotos não são inseridas sem URL individual confirmada.
