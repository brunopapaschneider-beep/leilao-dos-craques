# Arquitetura de Campeonatos — Leilão dos Craques

Status: proposta técnica da Etapa 1. Não aplicada ao banco.

## 1. Diagnóstico confirmado

- `participants` pertence a `rooms`; o elenco também é isolado por `room_id`.
- `join_auction_room` rejeita a entrada quando já existem dois participantes.
- `start_room_match` exige exatamente dois participantes.
- `advance_room_match` identifica os dois lados como o primeiro e o último participante da sala e grava o estado em `rooms.match_state`.
- A interface atual assume `participants.length === 2` em sorteios, conclusão de elenco, mural e MatchCenter.
- Uma sala possui apenas um `match_state`; portanto, não comporta partidas simultâneas independentes.
- A estrutura atual de melhor de três é específica de um confronto de dois participantes.

Conclusão: aumentar o limite da sala sem separar os confrontos causaria colisão de estado e quebraria regras existentes.

## 2. Modelo-alvo

A sala continua sendo o ambiente de montagem dos elencos e leilão. Um campeonato é uma entidade própria vinculada a uma sala, e cada participante da sala entra no campeonato como uma equipe.

### Tabelas propostas

#### `championships`
- `id uuid primary key`
- `room_id uuid not null unique references rooms(id)`
- `name text not null`
- `format text not null` — primeira versão: `round_robin`
- `status text not null` — `draft`, `registration`, `scheduled`, `in_progress`, `finished`, `cancelled`
- `points_win smallint not null default 3`
- `points_draw smallint not null default 1`
- `points_loss smallint not null default 0`
- `tie_breakers jsonb not null` — ordem versionada dos critérios
- `settings jsonb not null default '{}'`
- `created_by uuid not null`
- timestamps

#### `championship_entries`
- `id uuid primary key`
- `championship_id uuid not null references championships(id)`
- `participant_id uuid not null references participants(id)`
- `display_name_snapshot text not null`
- `club_name_snapshot text`
- `seed integer`
- `status text not null` — `active`, `withdrawn`, `disqualified`
- `created_at timestamptz`
- Unique `(championship_id, participant_id)`

#### `championship_rounds`
- `id uuid primary key`
- `championship_id uuid not null references championships(id)`
- `round_number integer not null`
- `status text not null` — `pending`, `in_progress`, `completed`
- `scheduled_at timestamptz null`
- Unique `(championship_id, round_number)`

#### `championship_fixtures`
- `id uuid primary key`
- `championship_id uuid not null references championships(id)`
- `round_id uuid not null references championship_rounds(id)`
- `home_entry_id uuid not null references championship_entries(id)`
- `away_entry_id uuid not null references championship_entries(id)`
- `status text not null` — `pending`, `ready`, `live`, `finished`, `cancelled`
- `match_state jsonb`, `match_history jsonb not null default '[]'`, `match_series jsonb`
- `home_score integer`, `away_score integer`
- `started_at timestamptz`, `finished_at timestamptz`
- Unique `(round_id, home_entry_id, away_entry_id)`
- Check home and away are different entries

#### `championship_standings` — não será a fonte primária
Preferir uma VIEW calculada a partir de confrontos encerrados. Caso o volume exija cache, o cache deve ser reconstruível e atualizado transacionalmente pela RPC de encerramento.

## 3. Regras de integridade

1. Cada entry deve apontar para um participante da mesma sala vinculada ao campeonato.
2. Cada fixture deve ter duas entries ativas do mesmo campeonato, distintas entre si.
3. Cada participante pode aparecer no máximo uma vez por rodada.
4. Resultado oficial só pode ser gravado pela RPC de encerramento do confronto.
5. Classificação considera apenas fixtures `finished` e resultados oficiais.
6. Estatísticas por equipe: J, V, E, D, GP, GC, SG, PTS e aproveitamento.
7. Critérios iniciais de desempate: pontos, vitórias, confronto direto, saldo de gols e gols pró. Empates múltiplos no confronto direto precisam ser tratados como mini-tabela; não aplicar comparação simplista par a par.
8. A tabela de cada confronto mantém estado próprio. Nunca reutilizar `rooms.match_state` para partidas simultâneas.
9. O elenco e as transações continuam vinculados ao participante/sala. O campeonato apenas referencia esses dados; não duplica nem move elenco.
10. As regras atuais de partidas em sala de dois participantes permanecem compatíveis durante a migração.

## 4. Geração do todos-contra-todos

- Para N equipes, turno único: N × (N − 1) / 2 confrontos.
- Para N par: N − 1 rodadas, N/2 jogos por rodada.
- Para N ímpar: N rodadas, (N − 1)/2 jogos por rodada e uma folga por equipe.
- A geração deve ser determinística a partir de uma ordem/seed registrada, para que repetir a RPC não duplique rodadas ou partidas.
- A primeira versão será turno único. Returno fica como configuração futura, sem assumir que foi aprovado.

## 5. Estratégia de compatibilidade

Não remover nem reaproveitar os campos atuais `rooms.match_state`, `match_history`, `match_series` e `match_result` para campeonatos. Eles continuam atendendo partidas avulsas de dois participantes.

O motor de partidas será extraído/generalizado para operar sobre um par de participantes e um contêiner de partida. Para campeonato, esse contêiner será `championship_fixtures`; para partida avulsa, continuará sendo `rooms`.

## 6. Plano de implementação

1. Criar as quatro tabelas de campeonato, índices, constraints e RLS sem alterar dados existentes.
2. Criar RPCs seguras para criar campeonato, inscrever participantes e gerar calendário.
3. Criar uma VIEW de classificação calculada dos resultados encerrados.
4. Adaptar o motor para receber `fixture_id`, validar participantes/elencos e persistir apenas no fixture.
5. Implementar desconexão/reconexão e Comandante IA por fixture/equipe, com timeout de 30 segundos.
6. Criar interface de campeonato, calendário, partidas e tabela.
7. Testar concorrência, isolamento entre fixtures, desempates e compatibilidade com partidas avulsas.

## 7. Fora de escopo nesta etapa

- Não ampliar ainda o limite de participantes da sala de leilão.
- Não alterar sorteio automático, limites de lendas, mercado ou orçamento.
- Não migrar partidas históricas.
- Não aplicar migration no Supabase até revisão do desenho e implementação/testes em branch.
- Não publicar nem mesclar para produção.

## 8. Testes de aceite da Etapa 1

- Criar campeonato sem alterar a sala ou os elencos.
- Inscrever N participantes da mesma sala, sem duplicidade.
- Rejeitar participante de outra sala.
- Gerar calendário de 3, 4, 5 e 6 equipes.
- Confirmar que cada equipe joga uma vez por rodada, respeitando folga para N ímpar.
- Repetir geração sem duplicar calendário.
- Garantir que dois fixtures podem armazenar estados de partida diferentes simultaneamente.
