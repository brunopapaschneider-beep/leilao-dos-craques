-- Exportação somente leitura para auditoria de fotos/QIDs.
-- Executar no SQL Editor do projeto de TESTE e exportar o resultado como CSV.
-- to_jsonb(p) permite consultar campos opcionais sem falhar quando ainda não existem.
select
  p.id,
  p.player_name,
  coalesce(nullif(btrim(p.last_club), ''), '') as club,
  coalesce(nullif(btrim(p.nationality), ''), '') as catalog_nationality,
  coalesce(
    nullif(to_jsonb(p)->>'birth_date', ''),
    nullif(to_jsonb(p)->>'date_of_birth', ''),
    nullif(to_jsonb(p)->>'dob', ''),
    ''
  ) as birth_date,
  coalesce(to_jsonb(p)->>'wikidata_qid', '') as wikidata_qid
from public.player_catalog p
where p.active = true
  and p.is_legend = false
  and nullif(btrim(p.image_url), '') is null
order by p.player_name, p.id;
