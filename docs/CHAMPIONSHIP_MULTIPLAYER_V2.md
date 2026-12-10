# Campeonato Multiplayer — Arquitetura v2 (clubes de salas independentes)

## Decisão arquitetural

O leilão permanece inalterado: cada sala de leilão continua com exatamente dois participantes e dois elencos. O campeonato é uma entidade independente que reúne clubes/participantes oriundos de várias salas.

Não ampliar o limite de participantes de `rooms`, não alterar os fluxos de sorteio/lances e não reaproveitar `rooms.match_state` para jogos do campeonato.

## Diagnóstico da implementação v1

A implementação inicial de campeonato está vinculada a uma única sala:
- `championships.room_id` é obrigatório e único.
- `championship_entries.participant_id` só aceita participantes da mesma sala do campeonato (trigger `guard_championship_entry_room`).
- RLS de campeonato usa `is_room_member(room_id)`.
- `create_championship`, inscrição e geração do calendário autorizam apenas o host daquela sala.
- O painel é montado dentro da sala de leilão e busca o campeonato pelo `room_id`.

Isso serve para um torneio entre os dois participantes da sala, mas não para uma liga de clubes oriundos de várias salas.

## Modelo de domínio proposto

### 1. Campeonato
`championships`
- `id`
- `name`
- `format` (primeira versão: `round_robin`)
- `status` (draft, registration, scheduled, in_progress, finished, cancelled)
- `created_by`
- configurações de pontos e critérios de desempate
- sem dependência obrigatória de `rooms.id`

### 2. Administradores e convites
`championship_members`
- `championship_id`
- `user_id`
- `role` (organizer, manager)
- status do convite/participação
- restrição única por campeonato e usuário

O criador é o organizador inicial. A entrada de outras equipes ocorre por convite/código de campeonato com validação no servidor; não por exposição de todos os participantes de outras salas.

### 3. Equipes inscritas
`championship_entries`
- `championship_id`
- `participant_id` (participante e clube já existentes na sala original)
- `source_room_id` (sala de origem, para auditoria e checagem de vínculo)
- snapshots de nome do participante e clube
- seed e status

A mesma equipe/participante não pode entrar duas vezes no mesmo campeonato. A inscrição não duplica nem transfere o elenco. O elenco continua na tabela `roster`, sob seu participante e sala de origem.

### 4. Rodadas e confrontos
Manter `championship_rounds` e `championship_fixtures`, mas remover a premissa de que todos os participantes pertencem à mesma sala.
Cada fixture mantém seu próprio `match_state`, `match_history`, `match_series`, placar e status.

## Regras de segurança obrigatórias

1. O usuário só pode inscrever um participante ao qual esteja autenticado/vinculado; o organizador só pode aceitar/gerenciar inscrições segundo o papel no campeonato.
2. A RPC valida que o participante e a sala de origem existem e que o usuário tem direito de inscrever aquela equipe.
3. O acesso de leitura às tabelas do campeonato é concedido apenas a membros/participantes daquele campeonato.
4. Um usuário só pode alterar a própria equipe no fixture em que ela está inscrita.
5. Apenas o organizador do campeonato (ou árbitro autorizado) pode iniciar/avançar partidas, se essa regra for mantida.
6. A RPC valida que os 23 IDs enviados pertencem ao elenco ativo do participante; 11 titulares respeitam a formação e 12 ficam no banco.
7. Nunca confiar em `participant_id`, `source_room_id`, nome de clube ou placar enviados pelo cliente sem validar no servidor.
8. Os resultados oficiais são gravados somente por RPC transacional; classificação é calculada a partir dos fixtures finalizados.
9. Não alterar `rooms.match_state`, `rooms.match_history`, `rooms.match_series` ou as RPCs do confronto avulso.
10. As permissões de leitura da sala de origem não podem ser ampliadas para revelar dados privados do outro participante ou de outras salas.

## Fluxo do usuário proposto

1. Cada clube conclui seu leilão normal em uma sala de dois participantes.
2. Um organizador cria um campeonato independente.
3. O organizador compartilha um código/convite.
4. O responsável por cada clube autentica-se e inscreve o seu próprio participante/clube.
5. O organizador confirma as inscrições e gera o calendário.
6. Cada fixture abre o motor isolado de partida, usando os elencos originais em leitura e salvando estado somente no fixture.
7. Resultados alimentam a classificação do campeonato.

## Migração segura a partir da v1

- Não apagar nem renomear as tabelas v1 já criadas no projeto de teste.
- Criar migração incremental e compatível: novas tabelas/colunas e RPCs v2, com nomes distintos durante validação.
- Não converter automaticamente campeonatos v1 nem alterar dados existentes sem plano explícito.
- Manter a v1 desativada na interface para novos campeonatos multi-sala até a v2 passar por testes.
- Só remover constraints/policies antigas depois de inventário de dados, migração testada e aprovação explícita.
- Não aplicar qualquer migração no projeto Supabase de produção.

## Correções identificadas antes da integração do motor

- Rever a regra de início da melhor de três. A série deve começar em 0–0 e terminar quando uma equipe alcançar duas vitórias, com no máximo três jogos; empates não contam como vitória.
- Impedir reinício indevido de fixture já finalizado, preservando histórico e placar oficial.
- Atualizar status da rodada e do campeonato com base nos fixtures.
- Validar concorrência e idempotência no servidor, incluindo tentativas simultâneas de avanço.
- Não conectar a interface atual do campeonato ao MatchCenter até as RPCs v2 e a autorização cross-room estarem validadas.

## Escopo desta etapa

Este documento registra a arquitetura v2 e os critérios de segurança. Nenhuma alteração no leilão, nos elencos, em partidas avulsas ou na produção é autorizada por esta etapa.
