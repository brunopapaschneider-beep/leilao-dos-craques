# Robô de descoberta de fotos — Leilão dos Craques

Ferramenta de descoberta e auditoria preliminar no Wikimedia Commons. **Não grava no Supabase, não aprova identidade e não atribui fotos automaticamente.**

## Requisitos
- Python 3.9 ou superior.
- Acesso à internet para consultar a API pública do Wikimedia Commons.
- Exportação CSV do catálogo **do projeto de teste**, com `id`, `player_name` e `club` (ou `last_club`) e, de preferência, `club` (ou `last_club` / `current_club`).
- Não exporte chaves, tokens, e-mails ou outros dados pessoais.

## 1. Preparar a lista
No Supabase de teste, use a consulta de leitura `export_catalog_for_photo_audit.sql`. Ela retorna ID, nome, clube, data de nascimento (se o campo existir) e QID (se houver), filtrando jogadores ativos, não lendários e sem foto.

A estrutura atual do projeto de teste foi inspecionada em modo somente leitura: `player_catalog` não possui coluna de data de nascimento. Por isso, `birth_date` sai vazio até que exista uma fonte/campo validado; a consulta não tenta inferir datas. O recorte atual contém 708 jogadores.

Salve a exportação como `players_without_photo.csv`. O QID e a data de nascimento são preservados no pipeline de sugestões para que a comparação biográfica funcione assim que os dados estiverem disponíveis.

## 2. Executar um piloto
```bash
python discover_commons.py --input players_without_photo.csv --output pilot_candidates.csv --limit 20
```
Se o resultado estiver adequado, execute a fila completa:
```bash
python discover_commons.py --input players_without_photo.csv --output photo_candidates.csv
```
O script consulta até oito resultados por atleta, com intervalo entre chamadas. Uma rodada completa pode demorar.

## 3. Busca estruturada por identidade (versão 1.3)

O relatório QID inclui `review_priority` para ordenar a revisão humana: `P1_FOOTBALL_AND_EXACT_NAME` (descrição de futebol + nome exato), `P2_REVIEW_CONTEXT` (evidência parcial ou descrição ausente) e `P3_WEAK_OR_NON_FOOTBALL` (evidência fraca ou descrição não relacionada). Essa prioridade é apenas uma fila de triagem; **todos os candidatos continuam exigindo confirmação manual de identidade** e nenhum QID é aprovado automaticamente.

O piloto 1.2 mostrou que exigir o nome completo no título elimina falsos positivos, mas também pode deixar de fora fotos legítimas. A versão 1.3 aceita uma coluna opcional `wikidata_qid` (por exemplo, `Q12345`) e consulta o Wikimedia Commons por `haswbstatement:P180=QID`, isto é, arquivos cujo dado estruturado "depicts" aponta para aquela entidade.

**Condição obrigatória:** o QID precisa ser previamente conferido em uma fonte confiável e associado ao jogador correto. Não preencher QIDs por aproximação de nome. A presença de P180 é evidência estruturada mais forte que coincidência de título, mas ainda exige conferir visualmente a pessoa, contexto, época e licença.

Exemplo de cabeçalho CSV:
```csv
player_id,player_name,club,wikidata_qid
id-do-jogador,Nome do Jogador,Clube,Q12345
```

Se `wikidata_qid` estiver ausente, o robô mantém o filtro estrito por título. QIDs inválidos são ignorados e não acionam a busca estruturada.

## 3. Revisão humana obrigatória
Para cada candidato, confirme manualmente: (1) identidade exata; (2) clube/competição/época coerentes; (3) licença permite o uso pretendido; (4) autor e atribuição identificados; (5) URL abre o arquivo correto; (6) não há duplicidade. Os campos de pontuação são filtros de triagem, não prova de identidade nem parecer jurídico. Licenças ausentes ou ambíguas não devem ser usadas. O CSV também registra `commons_restrictions`, `restriction_review` e `deletion_notice`, com sinalização conservadora para direitos de personalidade e avisos de eliminação. Ausência de metadados de restrição não equivale a autorização jurídica.

### Filtro conservador da versão 1.2
- Exclui extensões que não sejam arquivos raster comuns, como `.djvu`.
- Não gera candidato automático para nomes de uma palavra.
- Exige que todos os tokens do nome informado apareçam no título do arquivo; correspondências parciais são descartadas.
- Mesmo com correspondência nominal completa, o resultado permanece como `HUMAN_REVIEW_REQUIRED`; não é uma confirmação de identidade.
- Esse filtro pode deixar de encontrar fotos legítimas cujo título use apenas sobrenome, apelido ou nome abreviado. Nesse caso, a busca precisa de evidência externa adicional (por exemplo, dados estruturados de identificação), sem reduzir o critério de segurança por conveniência.

## 5. Aplicação no banco
Esta versão não escreve no banco e não gera SQL de atualização. Depois da revisão, preparar um arquivo separado de aprovados com ID, página de origem, URL, autor e licença. A aplicação será uma etapa posterior, com confirmação explícita, sempre primeiro no projeto de teste.

## Segurança e limites
- Nunca coloque `service_role` no script, CSV ou repositório.
- Não execute no banco de produção.
- A API pode limitar consultas; em caso de erro, aguarde e repita lotes menores.
- O Commons pode retornar homônimos, fotos históricas e metadados incompletos. A ferramenta não decide sozinha.


## 6. Workflow de lotes com checkpoint

O workflow `.github/workflows/photo-audit-pilot.yml` possui dois modos:

- **Push na branch do PR:** executa somente compilação e testes unitários. Não consulta as APIs nem processa jogadores.
- **Execução manual (Actions → Photo audit resumable batches → Run workflow):** processa o CSV selecionado, por padrão até 100 jogadores, em dois jobs independentes (Commons e Wikidata).

Parâmetros da execução manual:
- `batch_id`: identificador estável do lote, por exemplo `lote-01`.
- `input_csv`: caminho do CSV dentro do repositório.
- `batch_size`: máximo de jogadores; padrão 100.
- `delay`: intervalo entre jogadores; padrão 1,5 segundo.

Antes de restaurar cache, o workflow valida os parâmetros manuais: `batch_id` aceita até 41 caracteres alfanuméricos, hífen ou sublinhado; `input_csv` precisa apontar para um arquivo existente dentro de `scripts/photo-audit/`; `batch_size` deve estar entre 1 e 100; e `delay` entre 0 e 60 segundos. Isso evita caminhos fora da pasta de auditoria e identificadores de diretório inválidos.

O runner valida IDs ausentes e duplicados em **todo o CSV de entrada**, mesmo quando `--limit` seleciona apenas parte dos registros. Ao retomar, o checkpoint é comparado com o conjunto completo de IDs do arquivo, não apenas com os IDs do limite atual. Assim, um checkpoint válido com jogadores já concluídos além do limite de uma execução menor não é rejeitado indevidamente.

O `run_batch.py` processa um jogador por vez e atualiza o CSV e o checkpoint após cada jogador. O checkpoint guarda os IDs concluídos e as falhas pendentes. IDs duplicados bloqueiam a execução. O SHA-256 do CSV é conferido antes de reutilizar o checkpoint; se o conteúdo do arquivo mudar, o checkpoint antigo não é reaproveitado. O checkpoint também tem versão de esquema; quando o formato dos resultados muda, checkpoints antigos são descartados para não produzir colunas novas vazias.

O checkpoint é preservado no cache do GitHub Actions, separado por lote e por modalidade (Commons/QID). Para retomar, execute novamente o mesmo `batch_id` com o mesmo CSV. Jogadores já concluídos são ignorados; falhas permanecem pendentes para nova tentativa. Use um novo `batch_id` para iniciar um processamento independente.

Os jobs manuais são serializados para evitar lotes concorrentes. A execução de push é somente validação. O workflow permanece em modo somente leitura: não grava no Supabase, não aprova imagens e não altera produção.

**Limitação operacional:** o checkpoint é salvo ao final de cada jogador e no encerramento do job. Uma interrupção abrupta do runner antes da etapa de salvamento do cache pode perder o progresso desde o último cache publicado; o CSV/checkpoint do artefato do run também deve ser preservado para auditoria. Antes de iniciar os oito lotes, validar uma execução manual controlada e uma retomada real a partir de checkpoint.

## 7. Processamento integral em paralelo — 708 jogadores

O workflow `.github/workflows/photo-audit-pilot.yml` agora possui uma matriz para executar os oito CSVs do catálogo em paralelo, tanto para Commons quanto para sugestões de QID:

- Lotes 01 a 07: 100 jogadores por lote.
- Lote 08: 8 jogadores.
- Total: 708 jogadores.
- Até quatro jobs simultâneos por modalidade (Commons e Wikidata).
- Checkpoint independente por lote e modalidade; o mesmo CSV mantém o checkpoint nas retomadas.
- Artefato individual por lote e modalidade, com CSV e checkpoint.

A execução integral é disparada por um commit na branch `feature/robot-auditoria-fotos` com mensagem iniciada por `[run-photo-audit] EXECUTE_ALL_BATCHES`. A execução manual do workflow principal continua disponível para um lote isolado.

O workflow auxiliar `photo-audit-all-batches.yml` fica restrito ao disparo manual, para evitar duplicidade com o disparo automático do workflow principal.

**Atenção:** a matriz automatiza descoberta e triagem, não valida identidade nem licença. Os resultados devem ser revisados por pessoa antes de qualquer uso. Nenhuma escrita no Supabase ou alteração em produção é feita por esses jobs.

## 8. Resultado da execução integral — 15/12/2026

A execução em matriz dos oito lotes foi concluída. O escopo total foi de 708 jogadores.

### Wikimedia Commons
- 708/708 jogadores pesquisados.
- 721 linhas de resultados de busca.
- 35 arquivos candidatos associados a 22 jogadores.
- 3 candidatos sinalizados pelo título como prováveis falsos positivos.
- 32 arquivos permanecem pendentes de inspeção visual e validação de identidade, autoria, licença, página de origem e direitos de uso.

### Wikidata
- 8/8 lotes concluídos.
- 3.613 combinações únicas de jogador e QID candidato após deduplicação.
- 708/708 jogadores cobertos.
- 728 candidatos na fila P1, distribuídos por 482 jogadores.
- 387 candidatos P2 e 2.418 candidatos P3.

A prioridade P1 significa apenas nome exato e descrição associada a futebol. **Não é confirmação de identidade.** Antes de associar qualquer QID, verificar dados biográficos (especialmente data/local de nascimento), clubes, aliases e fontes independentes. Homônimos e entidades com descrição incompleta permanecem em revisão.

### Execuções e segurança
- Run 49547862584: 16/16 jobs concluídos com sucesso.
- Run 49547939639: 17 jobs concluídos com sucesso e 2 jobs auxiliares ignorados por condição; sem falhas.
- As duas execuções concorrentes iniciais foram finalizadas. O workflow auxiliar permanece limitado a execução manual.
- Nenhum dado foi gravado no Supabase; nenhum QID ou imagem foi aprovado automaticamente; não houve merge nem alteração em produção.

### Próxima etapa
Executar validação biográfica em lotes paralelos para os 728 candidatos P1 e inspeção visual/licença dos 35 arquivos do Commons. Qualquer aplicação posterior deverá ocorrer em fluxo separado, com revisão e aprovação explícitas, primeiro no projeto de teste.


## 9. Validação biográfica estruturada dos candidatos P1

O workflow `.github/workflows/qid-biographical-context.yml` consulta, em oito jobs paralelos, os dados estruturados dos QIDs candidatos P1: data e local de nascimento, nacionalidade, ocupação e clubes associados. Os resultados ajudam a priorizar a conferência manual e sinalizam correspondência textual entre o clube do catálogo e os clubes associados à entidade.

A saída é evidência para revisão, não decisão de identidade. Como o catálogo pode não conter data/local de nascimento para confronto, todos os registros permanecem pendentes de validação do lado do jogador. Nenhuma associação automática, escrita no Supabase ou alteração de produção é realizada. O workflow é disparado após atualização dos arquivos da auditoria ou manualmente, informando o ID de uma execução concluída.


## 10. Qualidade das datas biográficas — atualização 15/12/2026

A primeira execução do enriquecimento retornou 728 registros P1. A auditoria identificou 34 registros com datas completas conflitantes, 10 com data parcial compatível com uma data completa e 5 sem data de nascimento. Portanto, a data não deve ser tratada como evidência conclusiva sem avaliar a qualidade da declaração.

A versão 1.0.2 do `validate_qid_biography.py` preserva todas as declarações P569 e acrescenta:
- `wikidata_birth_date_preferred`: valores marcados como preferred no Wikidata;
- `wikidata_birth_date_status`: classifica datas únicas, parciais compatíveis, conflitos e ausência;
- `wikidata_birth_date_claim_count`: quantidade de valores distintos coletados.

A classificação não escolhe silenciosamente uma data nem resolve divergências. A nova execução deve gerar novamente os oito relatórios antes de usar os dados para priorização humana.

### Comparação com a data de nascimento do catálogo

O validador também aceita, opcionalmente, uma coluna de nascimento do lado do catálogo. São reconhecidos os cabeçalhos `birth_date`, `date_of_birth`, `dob` ou `birthdate`, nos formatos ISO (`AAAA-MM-DD`), brasileiro (`DD/MM/AAAA`) ou `DD-MM-AAAA`. A data é preservada e normalizada sem completar dia ou mês ausente.

O relatório acrescenta `catalog_birth_date` e `birth_date_comparison_status`, com estados como `EXACT_MATCH`, `PARTIAL_COMPATIBLE`, `MISMATCH`, `WIKIDATA_DATE_CONFLICT` e `CATALOG_DATE_MISSING`. Um conflito no Wikidata bloqueia a comparação automática; nenhuma dessas classificações aprova a identidade.

**Exportação do catálogo:** os oito arquivos de lote foram atualizados a partir de uma leitura do projeto de teste e agora incluem `birth_date`. O campo está vazio nos 708 registros porque a tabela `player_catalog` ainda não possui data de nascimento. O script `suggest_qids.py` e o runner preservam a coluna até o enriquecimento biográfico; assim, quando o catálogo passar a fornecer datas verificadas, elas não serão descartadas no meio do fluxo. Não buscar nem inferir nascimento apenas pelo nome.

## 11. Resultado do enriquecimento biográfico corrigido — 15/12/2026

A execução corrigida do workflow `QID biographical context — 708 players` foi concluída com sucesso no run [49554706593](https://github.com/brunopapaschneider-beep/leilao-dos-craques/actions/runs/49554706593): 8/8 lotes concluídos, 728 registros P1 enriquecidos e oito artefatos gerados. A validação de código/testes também concluiu com sucesso no run [49554706596](https://github.com/brunopapaschneider-beep/leilao-dos-craques/actions/runs/49554706596).

### Qualidade das datas do Wikidata
- 679 registros com uma data completa única.
- 34 registros com datas completas conflitantes, distribuídos por 33 jogadores.
- 10 registros com data parcial compatível com uma completa.
- 5 registros sem data.

### Comparação com o catálogo
Os oito CSVs de entrada utilizados nesta execução não incluem data de nascimento do catálogo. Por isso, os 728 registros retornaram `CATALOG_DATE_MISSING`. A capacidade de comparação está implementada e testada, mas não foi possível comparar datas reais do lado do jogador nesta execução. Não inferir ou preencher a data por aproximação de nome.

### Clube e identidade
- 44 registros (44 jogadores) com correspondência textual entre o clube do catálogo e clubes associados ao QID.
- 416 registros sem correspondência textual.
- 268 registros sem clubes associados disponíveis no QID.
- Os 44 matches são apenas indícios: não confirmam identidade, vínculo atual ou época. A revisão humana continua obrigatória.

Os relatórios devem ser tratados como evidência de triagem. Nenhum QID foi aprovado ou associado automaticamente; não houve escrita no Supabase, alteração em produção ou merge.


## 12. Comparação conservadora de nacionalidade — 15/12/2026

O validador também aceita `catalog_nationality` (ou `nationality`) na entrada e compara com os rótulos de nacionalidade P27 do Wikidata. A comparação remove diferenças de acentuação e pontuação, mas exige igualdade textual normalizada; não presume equivalência de gentílicos, traduções ou nacionalidades históricas. Estados: `EXACT_TEXT_MATCH`, `NO_EXACT_TEXT_MATCH`, `CATALOG_NATIONALITY_MISSING` e `WIKIDATA_NATIONALITY_MISSING`. É um sinal auxiliar, não prova de identidade.

## 13. Execução integral — checkpoint operacional 16/12/2026

A execução integral da matriz deve ser disparada na branch `feature/robot-auditoria-fotos` por um commit cujo assunto comece exatamente com `[run-photo-audit] EXECUTE_ALL_BATCHES`. Como o workflow auxiliar não está conectado a uma ação de dispatch nesta integração, o disparo por push é o caminho operacional utilizado. O commit precisa alterar um arquivo dentro de `scripts/photo-audit/**`, pois o workflow possui filtro de caminhos.

A matriz esperada é de 8 lotes Commons + 8 lotes Wikidata, com até quatro jobs simultâneos por modalidade. Cada job deve publicar CSV e checkpoint próprios. A execução só será considerada concluída após conferir os 16 jobs e os artefatos; o sucesso do job de validação unitária, isoladamente, não comprova execução dos lotes.

O checkpoint deve ser retomado por lote/modalidade, sem reiniciar os lotes já concluídos. Não alterar os CSVs de entrada durante a execução. Nenhuma aprovação de identidade/licença, escrita no Supabase, migração ou alteração de produção é permitida por este fluxo.
