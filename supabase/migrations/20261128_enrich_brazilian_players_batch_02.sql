-- Segundo lote de enriquecimento do catálogo.
-- Somente identidades com correspondência consistente entre nome, posição e fontes.
-- Datas e clubes representam a informação publicada/localizada em 28/11/2026.
-- Melhor fase fica pendente quando a fonte consultada não sustenta uma conclusão objetiva.

update public.player_catalog
set last_club='Manchester United',
    last_club_country='Inglaterra',
    last_club_season='2026/27',
    peak_career='Temporada 2025/26: conquistou a Copa do Mundo de Clubes da FIFA com o Chelsea; também teve destaque no Strasbourg em 2024/25.',
    peak_season='2024/25–2025/26',
    profile_source_url='https://www.manutd.com/en/teams/mens-team/andrey-santos'
where id='br-0022-andreysantos';

update public.player_catalog
set last_club='Tottenham Hotspur',
    last_club_country='Inglaterra',
    last_club_season='2026/27',
    peak_career='Temporada 2023/24: destacou-se pelo Girona na La Liga, com 11 gols em 41 partidas, contribuindo para a classificação histórica do clube à Champions League.',
    peak_season='2023/24',
    profile_source_url='https://www.tottenhamhotspur.com/player/510281/savinho/biography'
where id='br-0024-savio2004';

update public.player_catalog
set last_club='FC Alverca (empréstimo do Crystal Palace)',
    last_club_country='Portugal',
    last_club_season='2026/27',
    peak_career='Temporada 2022: marcou seis gols em 23 jogos pelo Flamengo, equipe campeã da Copa do Brasil e da Libertadores.',
    peak_season='2022',
    profile_source_url='https://fcalvercafutebolsad.pt/matheus-franca-e-do-fc-alverca/'
where id='br-0026-matheusfranca';

update public.player_catalog
set last_club='Mantova (empréstimo do Torino)',
    last_club_country='Itália',
    last_club_season='2026/27',
    profile_source_url='https://theanalyst.com/players/6292/jonathan-silva'
where id='br-0023-jonathansilva';

update public.player_catalog
set last_club='Shabab Al-Ahli',
    last_club_country='Emirados Árabes Unidos',
    last_club_season='2026/27',
    profile_source_url='https://www.udalmeriasad.com/en/news/cerrado-el-traspaso-de-kaiky-al-shabab-al-ahli'
where id='br-0035-kaiky';

update public.player_catalog
set last_club='Inter U23 (empréstimo do Hellas Verona)',
    last_club_country='Itália',
    last_club_season='2026/27',
    profile_source_url='https://www.inter.it/en/news/charlys-new-player-inter-u23'
where id='br-0030-charlys';

update public.player_catalog
set last_club='Zenit',
    last_club_country='Rússia',
    last_club_season='2026/27',
    profile_source_url='https://www.sofascore.com/pt/football/player/felipe-augusto/1106681'
where id='br-0031-felipeaugusto';

update public.player_catalog
set last_club='Ferroviária',
    last_club_country='Brasil',
    last_club_season='2026',
    peak_career='Conquistou a Série B de 2018 pelo Fortaleza, a Série D de 2020 pelo Mirassol e a Série C de 2021 pelo Ituano.',
    peak_season='2018–2021',
    profile_source_url='https://ge.globo.com/google/amp/sp/ribeirao-preto-e-regiao/futebol/brasileirao-serie-c/noticia/2026/09/04/ferroviaria-confirma-contratacao-de-igor-henrique-ex-atletico-go.ghtml'
where id='br-0032-igorhenrique';

update public.player_catalog
set last_club='Corinthians (empréstimo do Al-Hilal)',
    last_club_country='Brasil',
    last_club_season='2026',
    profile_source_url='https://ge.globo.com/futebol/times/corinthians/noticia/2026/01/29/corinthians-anuncia-a-contratacao-de-kaio-cesar-por-emprestimo.ghtml'
where id='br-0033-kaiocesar';

update public.player_catalog
set last_club='Shakhtar Donetsk',
    last_club_country='Ucrânia',
    last_club_season='2026/27',
    profile_source_url='https://www.uefa.com/uefachampionsleague/clubs/players/250176491--vinicius-tobias/'
where id='br-0029-viniciustobias';

update public.player_catalog
set last_club='Pisa',
    last_club_country='Itália',
    last_club_season='2026/27',
    profile_source_url='https://www.transfermarkt.com.br/mateus-lusuardi/profil/spieler/1159022'
where id='br-0036-mateuslusuardi';

update public.player_catalog
set last_club='West Ham United',
    last_club_country='Inglaterra',
    last_club_season='2026/27',
    peak_career='Primeiro semestre de 2025/26: marcou dez gols em 13 jogos pelo Gil Vicente antes da transferência para o West Ham.',
    peak_season='2025/26',
    profile_source_url='https://www.whufc.com/en/teams/mens-team/pablo?page=1&tab=news'
where id='br-0037-pablo2004';

update public.player_catalog
set last_club='Shakhtar Donetsk',
    last_club_country='Ucrânia',
    last_club_season='2026/27',
    profile_source_url='https://www.upl.ua/en/people/view/70553'
where id='br-0038-marlongomes';

update public.player_catalog
set last_club='Vasco da Gama (empréstimo do Zenit; compra anunciada para janeiro de 2027)',
    last_club_country='Brasil',
    last_club_season='2026',
    profile_source_url='https://ge.globo.com/futebol/times/vasco/noticia/2026/11/18/vasco-compra-robert-renan-e-traca-plano-para-zagueiro-chegar-a-selecao.ghtml'
where id='br-0040-robertrenan';

-- Italo (2004), Dhônata, Kahuan Vinicius, Erick e Wendell (2004)
-- permanecem pendentes: as fontes encontradas não permitem confirmar a identidade
-- com segurança suficiente apenas pelo nome do catálogo.
