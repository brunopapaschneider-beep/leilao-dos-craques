-- Leilão dos Craques — lote de fotografias verificadas (2026-11-29)
-- Atualiza somente IDs já existentes; não cria jogadores nem altera nomes, posições ou avaliações.
-- IDs ausentes no catálogo-base permanecem sem alteração e devem ser cadastrados com seus dados esportivos validados.

with photo_updates(id, image_url, image_source_url) as (
  values
    ('br-0525-denilson', 'https://commons.wikimedia.org/wiki/Special:FilePath/Den%C3%ADlson_de_Oliveira_Ara%C3%BAjo_01.jpg', 'https://commons.wikimedia.org/wiki/File:Den%C3%ADlson_de_Oliveira_Ara%C3%BAjo_01.jpg'),
    ('br-0904-gilbertosilva', 'https://commons.wikimedia.org/wiki/Special:FilePath/1_gilberto_silva_2017.jpg', 'https://commons.wikimedia.org/wiki/File:1_gilberto_silva_2017.jpg'),
    ('br-0917-junior', 'https://commons.wikimedia.org/wiki/Special:FilePath/Leovegildo_lins_da_gama_j%C3%BAnior.JPG', 'https://commons.wikimedia.org/wiki/File:Leovegildo_lins_da_gama_j%C3%BAnior.JPG'),
    ('br-0896-luisfabiano', 'https://commons.wikimedia.org/wiki/Special:FilePath/Lu%C3%ADs_Fabiano_Clemente.jpg', 'https://commons.wikimedia.org/wiki/File:Lu%C3%ADs_Fabiano_Clemente.jpg'),
    ('br-0914-manga', 'https://commons.wikimedia.org/wiki/Special:FilePath/Goleiro_Manga_durante_de_treinamento_em_janeiro_de_1960%2C_quando_atuava_pelo_Botafogo.jpg', 'https://commons.wikimedia.org/wiki/File:Goleiro_Manga_durante_de_treinamento_em_janeiro_de_1960,_quando_atuava_pelo_Botafogo.jpg'),
    ('lb-marcelo', 'https://commons.wikimedia.org/wiki/Special:FilePath/MarceloRealMadrid.JPG', 'https://commons.wikimedia.org/wiki/File:MarceloRealMadrid.JPG'),
    ('br-0944-maurosilva', 'https://commons.wikimedia.org/wiki/Special:FilePath/Maurosilva.png', 'https://commons.wikimedia.org/wiki/File:Maurosilva.png'),
    ('br-0906-moacyrbarbosa', 'https://commons.wikimedia.org/wiki/Special:FilePath/Vasco45_barbosa.jpg', 'https://commons.wikimedia.org/wiki/File:Vasco45_barbosa.jpg'),
    ('fw-neymar', 'https://commons.wikimedia.org/wiki/Special:FilePath/Neymar_Santos_2011.jpg', 'https://commons.wikimedia.org/wiki/File:Neymar_Santos_2011.jpg')
)
update public.player_catalog p
set image_url = u.image_url,
    image_source_url = u.image_source_url
from photo_updates u
where p.id = u.id;

-- Mantém os lotes já abertos/registrados sincronizados com o catálogo.
update public.auction_lots l
set image_url = p.image_url,
    image_source_url = p.image_source_url
from public.player_catalog p
where l.player_id = p.id
  and p.image_url is not null
  and p.id in (
    'br-0525-denilson','br-0904-gilbertosilva','br-0917-junior',
    'br-0896-luisfabiano','br-0914-manga','lb-marcelo',
    'br-0944-maurosilva','br-0906-moacyrbarbosa','fw-neymar'
  );
