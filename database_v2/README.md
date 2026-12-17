# Joga Contra — Banco de dados `joga_contra_v2` (MySQL 8.4 LTS)

Banco novo, em português, criado a partir de [docs/AUDITORIA_DADOS_DINAMICOS.md](../docs/AUDITORIA_DADOS_DINAMICOS.md). Ele **não substitui nem altera** o banco antigo `joga_contra` nem a pasta `database/`.

## Índice

1. [Arquivos e ordem de execução](#1-arquivos-e-ordem-de-execução)
2. [Decisões aplicadas](#2-decisões-aplicadas)
3. [Dicionário de dados](#3-dicionário-de-dados)
4. [Diagrama entidade-relacionamento](#4-diagrama-entidade-relacionamento)
5. [Chaves estrangeiras e cardinalidades](#5-chaves-estrangeiras-e-cardinalidades)
6. [Regras de integridade e responsabilidades](#6-regras-de-integridade-e-responsabilidades)
7. [Importação no MySQL Workbench](#7-importação-no-mysql-workbench)
8. [Consultas de validação e exemplos](#8-consultas-de-validação-e-exemplos)
9. [Relatório de compatibilidade com a API e o Flutter](#9-relatório-de-compatibilidade-com-a-api-e-o-flutter)
10. [Segurança](#10-segurança)
11. [Validação realizada](#11-validação-realizada)

---

## 1. Arquivos e ordem de execução

| Ordem | Arquivo | Conteúdo | Pode repetir? |
|---|---|---|---|
| 1 | [01_esquema.sql](01_esquema.sql) | Banco, 22 tabelas, PKs, 42 FKs, UNIQUEs, 83 CHECKs, índices | Não: falha se as tabelas já existirem (proteção contra sobrescrita) |
| 2 | [02_rotinas.sql](02_rotinas.sql) | 17 gatilhos, 2 funções (`fn_inicio_local`, `fn_quando_texto`) e 8 procedimentos transacionais; evento opcional comentado | Não (falha se já existirem) |
| 3 | [03_dados_referencia.sql](03_dados_referencia.sql) | Estados, modalidades, categorias, níveis, mandos, critérios | **Sim** (idempotente) |
| 4 | [04_visoes.sql](04_visoes.sql) | 5 visões com os dados calculados para a API | Não (falha se já existirem) |
| 5 | [05_validacao.sql](05_validacao.sql) | Somente `SELECT`/`EXPLAIN`: confere a estrutura e traz consultas de exemplo | Sim |
| 6 | [06_testes_regras.sql](06_testes_regras.sql) | 97 testes automáticos das regras. **Somente em banco de teste** | Sim (limpa o que cria) |
| 7 | [07_cadastro_simplificado.sql](07_cadastro_simplificado.sql) | Migração: categoria e quantidade de jogadores do time ficam opcionais (`vis_perfis_times` com `LEFT JOIN`). **Só para bancos criados antes**: 01 e 04 já trazem o resultado. Aplicada no `joga_contra_v2` em 10/11/2026 | Sim (idempotente) |
| 8 | [08_anuncio_simplificado.sql](08_anuncio_simplificado.sql) | Migração: anúncio sem categoria e quantidade obrigatórias, coluna `duracao_minutos`, busca com `LEFT JOIN` e chat só após o aceite (gatilho de mensagens). **Só para bancos criados antes**: 01, 02 e 04 já trazem o resultado. Aplicada no `joga_contra_v2` em 10/11/2026 | Não (ADD COLUMN) |
| 9 | [09_modalidades.sql](09_modalidades.sql) | Modalidades: Society/Futebol Sintético, Futsal (antes "Futebol de quadra"), Futebol de Campo e Futebol de Campo Reduzido. Só cadastro de referência; anúncios antigos mantêm o id. Aplicada no `joga_contra_v2` em 23/11/2026 | Sim (idempotente) |
| 10 | [10_mensagens_entrega.sql](10_mensagens_entrega.sql) | Migração: coluna `mensagens.data_entrega` (estados do chat: enviada, entregue, visualizada) e gatilho de mensagens recriado para aceitar a entrega uma única vez. Não altera mensagens existentes. **Só para bancos criados antes**: 01 e 02 já trazem o resultado. Aplicada no `joga_contra_v2` em 23/11/2026 | Não (ADD COLUMN) |
| 11 | [11_conflito_horario.sql](11_conflito_horario.sql) | Regra do mesmo horário: cria `fn_inicio_local` e recria `proc_confirmar_solicitacao`. Ao aceitar um desafio, as outras solicitações **pendentes** do mesmo time desafiante para jogos na mesma data e hora local são encerradas (com motivo, sem apagar) na mesma transação, e os capitães afetados são avisados. Só rotinas: não altera tabelas nem dados. **Só para bancos criados antes**: 02 já traz o resultado. Aplicada no `joga_contra_v2` em 23/11/2026 | Sim (remove e recria as rotinas) |
| 12 | [12_notificacoes_central.sql](12_notificacoes_central.sql) | Central de notificações: coluna `notificacoes.chave_evento` com UNIQUE (destinatário, chave) para não duplicar avisos, índice da lista paginada, tipo `aviso` e gatilho de imutabilidade recriado. Não altera nem apaga notificações. **Só para bancos criados antes**: 01 e 02 já trazem o resultado. Aplicada no `joga_contra_v2` em 25/11/2026 | Não (ADD COLUMN) |
| 13 | [13_notificacoes_eventos.sql](13_notificacoes_eventos.sql) | Notificações dos eventos (fase 2): tipo `solicitacao_enviada`, função `fn_quando_texto` ('26/11 às 21h' no horário local) e procedimentos `proc_confirmar_solicitacao`, `proc_recusar_solicitacao`, `proc_cancelar_partida`, `proc_excluir_anuncio` e `proc_expirar_anuncios` recriados só nos textos, destinatários e `chave_evento` das notificações (tabela em `backend/README.md`, "Notificações dos eventos"). Não altera regras nem dados. **Só para bancos criados antes**: 01 e 02 já trazem o resultado. Aplicada no `joga_contra_v2` em 25/11/2026 | Sim (remove e recria as rotinas) |
| 14 | [14_push.sql](14_push.sql) | Push (Firebase Cloud Messaging): tabelas `dispositivos_push` (aparelhos; token UNIQUE, uma conta por token; nada é apagado) e `envios_push` (fila outbox, uma linha por notificação) e gatilho `gat_notificacoes_depois_inserir`, que põe cada notificação nova e não lida na fila na mesma transação do evento. Notificações já existentes não entram na fila. **Só para bancos criados antes**: 01 e 02 já trazem o resultado. Aplicada no `joga_contra_v2` em 25/11/2026 | Não (CREATE TABLE) |
| 15 | [15_presenca_chat.sql](15_presenca_chat.sql) | Presença no chat: tabela `conversas_abertas` (capitão, conversa, aberta, último acesso), atualizada pela API quando o app consulta as mensagens ou avisa que saiu. Com a conversa aberta (< 12 s), mensagens novas geram notificação já lida e sem push. Não altera dados. **Só para bancos criados antes**: 01 já traz o resultado. Aplicada no `joga_contra_v2` em 25/11/2026 | Não (CREATE TABLE) |
| 16 | [16_lembretes_preferencias.sql](16_lembretes_preferencias.sql) | Lembretes de jogo e preferências: tipo `lembrete_partida`, tabelas `lembretes_partidas` (controle: partida + tipo + horário, `enviado`/`pulado`) e `preferencias_notificacoes` (categorias por capitão; sem linha = tudo ativo) e gatilho `gat_notificacoes_antes_inserir` (categoria desativada: registra já lida, sem push). Não altera dados. **Só para bancos criados antes**: 01 e 02 já trazem o resultado. Aplicada no `joga_contra_v2` em 25/11/2026 | Não (CREATE TABLE) |
| 17 | [17_reabrir_anuncio.sql](17_reabrir_anuncio.sql) | Ciclo do anúncio: partida confirmada e cancelada **antes do início** reabre o anúncio (`encerrado` → `ativo`). Coluna gerada `partidas.chave_ativa` + UNIQUE `un_partidas_anuncio_ativa` (no máximo **uma partida ativa** — confirmada ou realizada — por anúncio; as canceladas ficam no histórico); remove `un_partidas_anuncio` e `un_solicitacoes_confronto_confirmada`; recria o gatilho `gat_anuncios_partidas_antes_atualizar` e os procedimentos `proc_cancelar_partida` (novo 4º parâmetro `p_reabrir_anuncio`) e `proc_excluir_anuncio`. Não altera nem apaga dados. **Só para bancos criados antes**: 01 e 02 já trazem o resultado. Aplicada no `joga_contra_v2` em 09/12/2026 | Não (ADD COLUMN) |
| 18 | [18_push_latencia.sql](18_push_latencia.sql) | Push imediato: coluna `envios_push.data_inicio_processamento` (primeira vez que a fila pegou o envio), para medir a espera na fila e o tempo até o Firebase aceitar (`npm run push:latencia`). Não altera nem apaga dados. **Só para bancos criados antes**: 01 já traz a coluna. Aplicada no `joga_contra_v2` em 09/12/2026 | Não (ADD COLUMN) |
| 19 | [19_encerramento_avaliacoes.sql](19_encerramento_avaliacoes.sql) | Encerramento pela duração e avaliação entre equipes. Em `partidas`: `duracao_minutos` (copiada do anúncio na confirmação, de 15 a 600, imutável) e o retrato dos dois times no encerramento (`nome_time_*`, `sigla_time_*`, `url_escudo_*`, gravados uma única vez). Em `avaliacoes`: `nota` geral de 1 a 5 e `id_usuario_avaliador`, que o gatilho exige nas avaliações novas (nas antigas ficam NULL). Cria o procedimento `proc_concluir_partida` (uma partida por transação, com `FOR UPDATE`, idempotente) e reescreve `proc_marcar_partidas_realizadas` para usá-lo. Recria os gatilhos de partidas e de avaliações e as visões `vis_notas_avaliacoes` (nova) e `vis_estatisticas_times`. Não altera nem apaga dados. **Só para bancos criados antes**: 01, 02 e 04 já trazem o resultado. Aplicada no `joga_contra_v2` em 16/12/2026 | Não (ADD COLUMN) |
| 20 | [20_locais_google.sql](20_locais_google.sql) | Local da partida do Google Places: não existe mais local digitado. Em `anuncios_partidas` e `partidas`: `google_place_id` (Place ID, `ascii_bin`, formato do Google), `cep` (00000-000) e `data_local_google` (momento da consulta ao Place Details; existe junto com o Place ID), com CHECKs e o índice `ind_anuncios_partidas_google_place`. Recria os gatilhos de inserção e atualização das duas tabelas: anúncio novo exige Place ID, `data_local_google` e coordenadas; o Place ID não pode ser removido; trocar o local exige outro estabelecimento do Google (nova `data_local_google`); a partida copia os três campos do anúncio e não os altera. Permite só apagar latitude/longitude (retenção de 30 dias dos termos do Google), inclusive em anúncio excluído. Recria `vis_anuncios_disponiveis` com `cep` e `google_place_id`. Anúncios e partidas antigos (sem Place ID) continuam válidos. Não altera nem apaga dados. **Só para bancos criados antes**: 01, 02 e 04 já trazem o resultado. Aplicada no `joga_contra_v2` em 16/12/2026 (backup antes da aplicação em `D:\Joga Contra\backups\joga_contra_v2_antes_migracao20_20261216_155227.sql`) | Não (ADD COLUMN) |

Nenhum script contém `DROP DATABASE` ou `DROP TABLE`. O 06 remove apenas os registros e os procedimentos auxiliares `teste_*` que ele mesmo criou.

## 2. Decisões aplicadas

As regras obrigatórias do pedido foram aplicadas. Nos pontos que a auditoria deixou em aberto, usei os padrões propostos no prompt da etapa 2:

| Tema | Decisão |
|---|---|
| Capitão | Um time por capitão e um capitão por time (`un_times_capitao`) |
| Jogadores | Sem cadastro individual. Não há tabela de membros nem papéis de permissão |
| Quantidade de jogadores | Time: 5 a 60. Anúncio e partida: 5 a 30 **por equipe** |
| Nível técnico | **Obrigatório no anúncio** (regra 10). Opcional no time (o cadastro do app permite deixar em branco) |
| Anúncio indisponível | Status `encerrado` (partida confirmada). Os outros status são `ativo`, `pausado` e `expirado` |
| Partida cancelada | Cancelada **antes do início**, o anúncio volta a `ativo` e aceita novos desafios, se não foi excluído e não tem outra partida ativa. O capitão anunciante pode pedir para não reabrir (`p_reabrir_anuncio = FALSE`); o pedido do desafiante é ignorado. A solicitação aceita continua `confirmada` e a partida continua `cancelada` (histórico); as solicitações encerradas não voltam. Anúncio vencido nunca reabre |
| Partida realizada ("Concluído") | Fim = início + duração da partida (`partidas.duracao_minutos`, copiada do anúncio). A cada minuto, a API chama `proc_concluir_partida` para cada partida `confirmada` cujo fim já passou. Na mesma transação, o procedimento muda o status para `realizada`, grava em `data_realizacao` o horário efetivo do encerramento, guarda o retrato dos dois times e envia a notificação "Partida concluída!" aos dois capitães (`chave_evento` `partida_concluida:<id>`). Canceladas nunca são concluídas. Partidas antigas sem duração usam `HORAS_PARTIDA_REALIZADA` (padrão 3 h) |
| Avaliação | Uma por time e partida (`un_avaliacoes_partida_avaliador`), só em partida `realizada`, só pelo capitão de um dos dois times e sempre sobre o adversário. Nota geral de 1 a 5 e comentário opcional. É imutável, então não há como sobrescrevê-la. Nenhum capitão é obrigado a avaliar |
| Expiração de anúncio | Rotina `proc_expirar_anuncios()`, agendada pela API (há um evento MySQL opcional, comentado) |
| Placar | Opcional, só em partida `realizada`, registrado pela API |
| Vagas disponíveis | **Não incluído**: não existe no app nem no protótipo |
| Mando de campo, taxa, bairro, endereço | Mantidos e opcionais |
| Tabela `perfis` | **Não criada**: o perfil do capitão está em `usuarios` e o do time em `times`. Uma tabela separada duplicaria dados (relação 1:1) |
| Login com Google | Fora do escopo |
| Identificadores | UUID `CHAR(36)` em minúsculas, gerado pela API (e por `UUID()` nos procedimentos). As referências usam inteiros fixos |
| Datas | `DATETIME(3)` em UTC |
| Exclusão | Lógica (`data_exclusao` / `data_arquivamento`). FKs sem `CASCADE` (`RESTRICT`) |

Convenção de nomes: tudo em português, minúsculas e `snake_case`, sem acentos. Prefixos: `ce_` (chave estrangeira), `un_` (unicidade), `vr_` (verificação), `ind_` (índice), `gat_` (gatilho), `proc_` (procedimento), `vis_` (visão). A chave primária sempre se chama `PRIMARY` (imposição do MySQL). Os termos técnicos `hash`, `url` e `email` foram mantidos por não terem equivalente usual em português.

---

## 3. Dicionário de dados

Legenda: **PK** chave primária · **FK** chave estrangeira · **UN** único · **S** obrigatório · **N** opcional. `uuid` = `CHAR(36) ascii_bin`. `data` = `DATETIME(3)` em UTC.

### 3.1 Cadastros de referência

As tabelas `modalidades`, `categorias_etarias`, `niveis_tecnicos`, `mandos_campo` e `criterios_avaliacao` têm a mesma estrutura:

| Coluna | Tipo | Obr. | Descrição |
|---|---|---|---|
| `id_<entidade>` | TINYINT UNSIGNED | S | PK (`id_modalidade`, `id_categoria_etaria`, `id_nivel_tecnico`, `id_mando_campo`, `id_criterio`) |
| `codigo` | VARCHAR(30) ascii | S | UN. Código estável usado pelo app (`society`, `sub_19`...). Só `[a-z0-9_]` |
| `nome` | VARCHAR(60) | S | Texto exibido |
| `ordem` | SMALLINT UNSIGNED | S | Ordem de exibição |
| `ativo` | BOOLEAN | S | Itens inativos somem das listas, mas preservam o histórico |
| `data_criacao`, `data_atualizacao` | data | S | Auditoria |
| `idade_maxima` | TINYINT UNSIGNED | N | **Só em `categorias_etarias`**: 15, 17, 19 ou NULL (Livre) |

**`estados`**: `sigla` CHAR(2) PK (duas letras maiúsculas) · `nome` VARCHAR(40) UN · `ativo` BOOLEAN.

### 3.2 `usuarios`: capitães (os únicos com conta)

| Coluna | Tipo | Obr. | Descrição |
|---|---|---|---|
| `id_usuario` | uuid | S | PK |
| `nome` | VARCHAR(120) | S | Nome do capitão |
| `email` | VARCHAR(254) | S | UN, sem diferenciar maiúsculas. **Dado pessoal** |
| `hash_senha` | VARCHAR(255) ascii | S | Hash bcrypt/argon2 gerado pela API (mín. 50 caracteres). Nunca a senha |
| `telefone` | VARCHAR(20) | N | **Dado pessoal** |
| `url_foto` | VARCHAR(500) | N | Foto de perfil (upload ainda não existe) |
| `cidade` | VARCHAR(100) | N | |
| `sigla_estado` | CHAR(2) | N | FK `estados` |
| `status_conta` | VARCHAR(20) | S | `ativa` (padrão), `suspensa`, `excluida` |
| `data_verificacao_email` | data | N | |
| `data_criacao`, `data_atualizacao` | data | S | |
| `data_exclusao` | data | N | Preenchida se e somente se `status_conta = 'excluida'` |

### 3.3 `codigos_recuperacao_senha`

| Coluna | Tipo | Obr. | Descrição |
|---|---|---|---|
| `id_codigo` | uuid | S | PK |
| `id_usuario` | uuid | S | FK `usuarios` |
| `hash_codigo` | BINARY(32) | S | UN. SHA-256 do código enviado por e-mail |
| `data_expiracao` | data | S | Posterior à criação |
| `data_uso` | data | N | Uso único |
| `data_criacao` | data | S | |

Uso pela API (recuperação de senha por e-mail, sem mudança de estrutura): validade de 30 minutos; só o pedido mais recente de cada conta é aceito (os anteriores ficam como histórico); no máximo 3 pedidos por conta por hora; a troca de senha trava o pedido e a conta (`FOR UPDATE`) e grava `data_uso` na mesma transação. Nenhum registro é apagado. Detalhes em `backend/README.md`, seção "Recuperação de senha".

### 3.4 `times`

| Coluna | Tipo | Obr. | Descrição |
|---|---|---|---|
| `id_time` | uuid | S | PK |
| `id_capitao` | uuid | S | FK `usuarios`, **UN** (exatamente um capitão; um time por capitão) |
| `nome` | VARCHAR(120) | S | |
| `sigla` | VARCHAR(4) | N | Texto do escudo. Se NULL, o app deriva do nome |
| `url_escudo` | VARCHAR(500) | N | |
| `cidade` | VARCHAR(100) | S | |
| `sigla_estado` | CHAR(2) | S | FK `estados` |
| `bairro` | VARCHAR(100) | N | |
| `quantidade_jogadores` | TINYINT UNSIGNED | S | Informada pelo capitão, de 5 a 60 |
| `id_categoria_etaria` | TINYINT UNSIGNED | S | FK |
| `id_nivel_tecnico` | TINYINT UNSIGNED | N | FK |
| `descricao` | VARCHAR(2000) | N | "Sobre o time" |
| `ano_fundacao` | SMALLINT UNSIGNED | N | De 1900 a 2100 |
| `telefone_contato` | VARCHAR(20) | N | Contato público do time (escolhido pelo capitão) |
| `verificado` | BOOLEAN | S | Padrão FALSE |
| `data_criacao`, `data_atualizacao` | data | S | |
| `data_arquivamento` | data | N | Time desativado (não pode ser reativado por atualização direta) |

### 3.5 `times_modalidades`

`id_time` (FK) + `id_modalidade` (FK) formam a PK composta. Também tem `data_criacao`. Guarda as modalidades praticadas pelo time.

### 3.6 `anuncios_partidas`

| Coluna | Tipo | Obr. | Descrição |
|---|---|---|---|
| `id_anuncio` | uuid | S | PK |
| `id_time` | uuid | S | FK `times`: anunciante, imutável |
| `id_modalidade` | TINYINT UNSIGNED | S | FK |
| `id_categoria_etaria` | TINYINT UNSIGNED | S | FK |
| `id_nivel_tecnico` | TINYINT UNSIGNED | **S** | FK (regra 10) |
| `id_mando_campo` | TINYINT UNSIGNED | N | FK |
| `quantidade_jogadores` | TINYINT UNSIGNED | S | Por equipe, de 5 a 30 |
| `data_hora_inicio` | data | S | Precisa ser futura ao criar ou remarcar |
| `cidade` | VARCHAR(100) | S | |
| `sigla_estado` | CHAR(2) | S | FK `estados` |
| `bairro` | VARCHAR(100) | N | |
| `nome_local` | VARCHAR(160) | S | Nome do estabelecimento no Google Places (nos anúncios antigos, digitado) |
| `endereco` | VARCHAR(255) | N | Endereço completo do Google |
| `cep` | CHAR(9) | N | `00000-000`, quando o Google informa |
| `latitude`, `longitude` | DECIMAL(9,6) | N | Do Google Places; sempre em par e dentro dos limites. Obrigatórias ao criar (gatilho). Apagadas (NULL) pela API 30 dias após `data_local_google` |
| `google_place_id` | VARCHAR(255) ascii_bin | N* | Place ID do estabelecimento. *Obrigatório nos anúncios novos (gatilho); NULL só nos antigos. Não pode ser removido |
| `data_local_google` | data | N | Quando o local foi conferido no Place Details. Junto com o Place ID (os dois ou nenhum) |
| `valor_aluguel_por_time` | DECIMAL(10,2) | N | ≥ 0 |
| `descricao` | VARCHAR(1000) | N | "Observações" |
| `status` | VARCHAR(20) | S | `ativo`, `pausado`, `encerrado`, `expirado` |
| `data_criacao`, `data_atualizacao` | data | S | |
| `data_exclusao` | data | N | Exclusão lógica |

### 3.7 `solicitacoes_confronto`

| Coluna | Tipo | Obr. | Descrição |
|---|---|---|---|
| `id_solicitacao` | uuid | S | PK |
| `id_anuncio` | uuid | S | Parte da FK composta para o anúncio |
| `id_time_anunciante` | uuid | S | Preenchido pelo gatilho a partir do anúncio. FK composta (`id_anuncio`, `id_time_anunciante`) → `anuncios_partidas(id_anuncio, id_time)` |
| `id_time_solicitante` | uuid | S | FK `times`. Diferente do anunciante |
| `status` | VARCHAR(20) | S | `pendente`, `confirmada`, `recusada`, `cancelada`, `encerrada` |
| `mensagem_inicial` | VARCHAR(1000) | N | |
| `data_confirmacao_anunciante` | data | N | Concordância do time anunciante |
| `data_confirmacao_solicitante` | data | N | Concordância do time solicitante |
| `data_resposta` | data | N | Preenchida se e somente se não estiver pendente |
| `motivo_encerramento` | VARCHAR(255) | N | Obrigatório quando `encerrada` |
| `data_criacao` | data | S | Data da solicitação |
| `data_atualizacao` | data | S | |
| `chave_pendente` | CHAR(36), gerada | — | `id_time_solicitante` quando pendente. Garante uma pendente por time e anúncio |
| `chave_confirmada` | TINYINT, gerada | — | 1 quando confirmada. Desde a migração 17 não tem mais UNIQUE: um anúncio reaberto pode ter uma nova solicitação confirmada. O limite passou para `partidas` (`un_partidas_anuncio_ativa`) |

### 3.8 `mensagens`

| Coluna | Tipo | Obr. | Descrição |
|---|---|---|---|
| `id_mensagem` | uuid | S | PK |
| `id_solicitacao` | uuid | S | FK |
| `id_time_remetente` | uuid | S | FK `times`. Precisa ser um dos dois times da solicitação |
| `id_usuario_remetente` | uuid | S | FK `usuarios`. Precisa ser o capitão do time remetente |
| `texto` | VARCHAR(1000) | S | Não pode ser vazio. Imutável |
| `data_envio` | data | S | |
| `data_entrega` | data | N | O app do outro capitão recebeu a mensagem (✓✓ "entregue"). Registrada uma única vez, nunca pelo remetente |
| `data_leitura` | data | N | O outro capitão abriu a conversa (✓✓ "visualizada"). Registrada uma única vez, nunca pelo remetente |

### 3.9 `partidas`

| Coluna | Tipo | Obr. | Descrição |
|---|---|---|---|
| `id_partida` | uuid | S | PK |
| `id_solicitacao` | uuid | S | UN. FK composta para a solicitação confirmada |
| `id_anuncio` | uuid | S | FK. Várias partidas por anúncio ao longo do tempo, mas no máximo **uma ativa** (`un_partidas_anuncio_ativa`) |
| `id_time_anunciante`, `id_time_adversario` | uuid | S | FKs `times`. Diferentes entre si |
| `id_modalidade`, `quantidade_jogadores`, `data_hora_inicio`, `nome_local`, `endereco`, `cep`, `cidade`, `sigla_estado`, `latitude`, `longitude`, `google_place_id`, `data_local_google`, `valor_aluguel_por_time` | conforme o anúncio | S/N | **Cópia** dos dados combinados. Imutável, exceto latitude/longitude, que só podem virar NULL (retenção de 30 dias do Google) |
| `status` | VARCHAR(20) | S | `confirmada`, `realizada`, `cancelada` |
| `gols_anunciante`, `gols_adversario` | TINYINT UNSIGNED | N | Os dois juntos, só quando `realizada` |
| `id_time_cancelou` | uuid | N | FK `times`. Obrigatório quando cancelada (um dos dois times) |
| `motivo_cancelamento` | VARCHAR(500) | N | |
| `data_cancelamento` | data | N | Obrigatória quando cancelada |
| `duracao_minutos` | SMALLINT UNSIGNED | N | Duração combinada (de 15 a 600), copiada do anúncio pelo gatilho na confirmação. Imutável. NULL nas partidas antigas |
| `data_realizacao` | data | N | Obrigatória quando realizada: horário efetivo do encerramento |
| `nome_time_anunciante`, `sigla_time_anunciante`, `url_escudo_anunciante` e os três `_adversario` | VARCHAR | N | Retrato dos times no encerramento, para que o histórico não mude se o time trocar de nome ou de escudo. Gravados uma única vez |
| `data_criacao` | data | S | Momento da confirmação |
| `data_atualizacao` | data | S | |
| `chave_ativa` | TINYINT, gerada | — | 1 quando `confirmada` ou `realizada`, NULL quando `cancelada`. UNIQUE (`id_anuncio`, `chave_ativa`): no máximo uma partida ativa por anúncio |

### 3.10 `avaliacoes` e `notas_avaliacao`

`avaliacoes`: `id_avaliacao` uuid PK · `id_partida` FK · `id_time_avaliador` FK · `id_time_avaliado` FK · `id_usuario_avaliador` FK `usuarios` · `nota` TINYINT de 1 a 5 · `comentario` VARCHAR(1000) N · `data_criacao`. É **imutável** (por isso não tem `data_atualizacao`). Tem UN (`id_partida`, `id_time_avaliador`): uma avaliação por time e partida, também em pedidos simultâneos. O gatilho `gat_avaliacoes_antes_inserir` exige partida `realizada` entre os dois times, a nota e, em `id_usuario_avaliador`, o capitão do time avaliador. Essa exigência vale desde a migração 19: nas avaliações antigas os dois campos ficam NULL e a nota é a média dos critérios.

`notas_avaliacao`: `id_avaliacao` FK + `id_criterio` FK formam a PK. `nota` TINYINT de 1 a 5, imutável. Opcional desde a migração 19: o app atual envia só a nota geral e as versões antigas ainda enviam os critérios.

### 3.11 `notificacoes`

| Coluna | Tipo | Obr. | Descrição |
|---|---|---|---|
| `id_notificacao` | uuid | S | PK |
| `id_usuario_destinatario` | uuid | S | FK `usuarios` (capitão) |
| `tipo` | VARCHAR(40) | S | `solicitacao_recebida`, `mensagem_recebida`, `partida_confirmada`, `partida_cancelada`, `solicitacao_encerrada`, `solicitacao_recusada`, `anuncio_expirando`, `avaliacao_pendente`, `aviso` (aviso geral), `solicitacao_enviada` (registro de quem enviou o desafio), `lembrete_partida` (24 h, 2 h e 30 min antes) |
| `titulo` | VARCHAR(160) | S | |
| `mensagem` | VARCHAR(500) | S | |
| `id_anuncio` / `id_solicitacao` / `id_partida` | uuid | N | FKs. No máximo uma preenchida (destino ao tocar) |
| `chave_evento` | VARCHAR(150) ascii | N | Evento de origem (ex.: `mensagem_recebida:<id>`). UN com o destinatário: um evento gera no máximo uma notificação por pessoa, mesmo com tentativas repetidas. NULL nas antigas e nas dos procedimentos |
| `data_leitura` | data | N | Só a leitura pode ser registrada, uma vez |
| `data_criacao` | data | S | |

Índices: `ind_notificacoes_destinatario` (destinatário, leitura, criação) para contar não lidas e `ind_notificacoes_lista` (destinatário, criação, id) para a lista paginada. O gatilho `gat_notificacoes_antes_atualizar` impede alterar qualquer coluna além da leitura; não há exclusão.

### 3.12 Visões (dados calculados, nada armazenado)

| Visão | Colunas principais | Uso no app |
|---|---|---|
| `vis_notas_avaliacoes` | Avaliação com `nota` efetiva (a nota geral ou, nas antigas, a média dos critérios) | Avaliações e reputação do time |
| `vis_estatisticas_times` | `id_time`, `total_partidas_realizadas`, `media_avaliacao` (1 casa; NULL sem avaliações, nunca uma nota automática), `total_avaliacoes` | Estatísticas do Início e do Perfil |
| `vis_perfis_times` | Time + nomes de categoria/nível + `nome_capitao` + estatísticas. **Sem e-mail ou telefone pessoal** | `GET /times/:id` |
| `vis_anuncios_disponiveis` | Anúncio ativo, futuro e não excluído (com `cep` e `google_place_id`) + time + nomes das referências + `total_solicitacoes` | Busca, Início, Mapa |
| `vis_resumo_solicitacoes` | `ultima_mensagem`, `data_ultima_mensagem`, `nao_lidas_anunciante`, `nao_lidas_solicitante` | Lista de conversas |

---

## 4. Diagrama entidade-relacionamento

```mermaid
erDiagram
    estados ||--o{ usuarios : "sigla_estado"
    estados ||--o{ times : "sigla_estado"
    estados ||--o{ anuncios_partidas : "sigla_estado"
    estados ||--o{ partidas : "sigla_estado"

    usuarios ||--o| times : "capitao (1:1)"
    usuarios ||--o{ codigos_recuperacao_senha : "possui"
    usuarios ||--o{ notificacoes : "recebe"
    usuarios ||--o{ mensagens : "envia"

    categorias_etarias ||--o{ times : ""
    niveis_tecnicos ||--o{ times : ""
    times ||--o{ times_modalidades : "pratica"
    modalidades ||--o{ times_modalidades : ""

    times ||--o{ anuncios_partidas : "publica"
    modalidades ||--o{ anuncios_partidas : ""
    categorias_etarias ||--o{ anuncios_partidas : ""
    niveis_tecnicos ||--o{ anuncios_partidas : ""
    mandos_campo |o--o{ anuncios_partidas : ""

    anuncios_partidas ||--o{ solicitacoes_confronto : "recebe"
    times ||--o{ solicitacoes_confronto : "solicita"
    solicitacoes_confronto ||--o{ mensagens : "conversa"

    solicitacoes_confronto ||--o| partidas : "gera"
    anuncios_partidas ||--o| partidas : "origina"
    times ||--o{ partidas : "anunciante / adversario"
    modalidades ||--o{ partidas : ""

    partidas ||--o{ avaliacoes : "recebe (max 2)"
    times ||--o{ avaliacoes : "avalia / e avaliado"
    avaliacoes ||--|{ notas_avaliacao : "tem"
    criterios_avaliacao ||--o{ notas_avaliacao : ""

    anuncios_partidas |o--o{ notificacoes : "referencia"
    solicitacoes_confronto |o--o{ notificacoes : "referencia"
    partidas |o--o{ notificacoes : "referencia"

    usuarios {
        uuid id_usuario PK
        varchar email UK
        varchar hash_senha
        varchar status_conta
    }
    times {
        uuid id_time PK
        uuid id_capitao FK,UK
        varchar nome
        tinyint quantidade_jogadores
    }
    anuncios_partidas {
        uuid id_anuncio PK
        uuid id_time FK
        tinyint id_nivel_tecnico FK
        datetime data_hora_inicio
        varchar status
    }
    solicitacoes_confronto {
        uuid id_solicitacao PK
        uuid id_anuncio FK
        uuid id_time_anunciante FK
        uuid id_time_solicitante FK
        varchar status
        datetime data_confirmacao_anunciante
        datetime data_confirmacao_solicitante
    }
    partidas {
        uuid id_partida PK
        uuid id_solicitacao FK,UK
        uuid id_anuncio FK,UK
        varchar status
    }
```

O diagrama é renderizado pelo GitHub e pelo VS Code (extensão Mermaid). No Workbench, use **Database › Reverse Engineer** sobre `joga_contra_v2` para gerar o EER.

---

## 5. Chaves estrangeiras e cardinalidades

Todas as FKs usam `ON DELETE RESTRICT` e `ON UPDATE RESTRICT`, o padrão do MySQL: nenhum histórico é apagado em cascata.

| Tabela (filha) | Restrição | Colunas | Referência | Cardinalidade |
|---|---|---|---|---|
| usuarios | `ce_usuarios_estados` | sigla_estado | estados | N:0..1 |
| codigos_recuperacao_senha | `ce_codigos_recuperacao_senha_usuarios` | id_usuario | usuarios | N:1 |
| times | `ce_times_usuarios` | id_capitao (UN) | usuarios | **1:1** |
| times | `ce_times_estados` | sigla_estado | estados | N:1 |
| times | `ce_times_categorias_etarias` | id_categoria_etaria | categorias_etarias | N:1 |
| times | `ce_times_niveis_tecnicos` | id_nivel_tecnico | niveis_tecnicos | N:0..1 |
| times_modalidades | `ce_times_modalidades_times` / `_modalidades` | id_time / id_modalidade | times / modalidades | **N:N** |
| anuncios_partidas | `ce_anuncios_partidas_times` | id_time | times | 1 time : N anúncios |
| anuncios_partidas | `ce_anuncios_partidas_modalidades` / `_categorias_etarias` / `_niveis_tecnicos` | ... | referências | N:1 |
| anuncios_partidas | `ce_anuncios_partidas_mandos_campo` | id_mando_campo | mandos_campo | N:0..1 |
| anuncios_partidas | `ce_anuncios_partidas_estados` | sigla_estado | estados | N:1 |
| solicitacoes_confronto | `ce_solicitacoes_confronto_anuncios_partidas` | (id_anuncio, id_time_anunciante) | anuncios_partidas (id_anuncio, id_time) | 1 anúncio : N solicitações |
| solicitacoes_confronto | `ce_solicitacoes_confronto_times` | id_time_solicitante | times | 1 time : N solicitações |
| mensagens | `ce_mensagens_solicitacoes_confronto` | id_solicitacao | solicitacoes_confronto | 1:N |
| mensagens | `ce_mensagens_times` / `ce_mensagens_usuarios` | id_time_remetente / id_usuario_remetente | times / usuarios | N:1 |
| partidas | `ce_partidas_solicitacoes_confronto` | (id_solicitacao, id_anuncio, id_time_anunciante, id_time_adversario) | solicitacoes_confronto (id_solicitacao, id_anuncio, id_time_anunciante, id_time_solicitante) | **1:0..1** (UN id_solicitacao) |
| partidas | `ce_partidas_anuncios_partidas` | id_anuncio (UN) | anuncios_partidas | **1:0..1** |
| partidas | `ce_partidas_time_anunciante` / `_time_adversario` / `_time_cancelou` | ... | times | N:1 / N:0..1 |
| partidas | `ce_partidas_modalidades` / `ce_partidas_estados` | ... | referências | N:1 |
| avaliacoes | `ce_avaliacoes_partidas` | id_partida | partidas | 1 partida : 0..2 avaliações |
| avaliacoes | `ce_avaliacoes_time_avaliador` / `_time_avaliado` | ... | times | N:1 |
| notas_avaliacao | `ce_notas_avaliacao_avaliacoes` / `_criterios_avaliacao` | ... | avaliacoes / criterios_avaliacao | 1 avaliação : N notas |
| notificacoes | `ce_notificacoes_usuarios` | id_usuario_destinatario | usuarios | 1:N |
| notificacoes | `ce_notificacoes_anuncios_partidas` / `_solicitacoes_confronto` / `_partidas` | ... | ... | N:0..1 (no máximo uma) |

Por que as FKs compostas: elas garantem pelo próprio banco que a solicitação aponta para o time realmente dono do anúncio, e que a partida usa exatamente os mesmos anúncio e times da solicitação confirmada. As FKs diretas de `partidas` para `times` e `anuncios_partidas` repetem essa garantia de propósito, para deixar as relações explícitas em ferramentas como o EER do Workbench e para o otimizador.

---

## 6. Regras de integridade e responsabilidades

### 6.1 Regras de negócio obrigatórias

| # | Regra | Como é garantida | Camada |
|---|---|---|---|
| 1 | Cada time tem exatamente um capitão | `times.id_capitao NOT NULL` + `un_times_capitao` + gatilho exige conta ativa | Banco |
| 2 | Jogadores sem cadastro individual | Não existe tabela de membros | Modelo |
| 3 | Quantidade de jogadores informada pelo capitão | `times.quantidade_jogadores NOT NULL`, de 5 a 60 | Banco + API (formulário) |
| 4 | Um time publica vários anúncios | `anuncios_partidas.id_time` (1:N); gatilho exige time e capitão ativos | Banco |
| 5 | Um anúncio recebe solicitações de vários times | 1:N; uma pendente por time (`un_solicitacoes_confronto_pendente`); sem autossolicitação (CHECK + gatilho) | Banco |
| 6 | Confirmação exige as duas equipes | Duas datas de confirmação; `vr_solicitacoes_confronto_confirmada` impede `confirmada` sem as duas; confirmação não pode ser desfeita (gatilho) | Banco + `proc_confirmar_solicitacao` |
| 7 | Após a confirmação, o anúncio fica indisponível | O procedimento muda o status para `encerrado`. O gatilho só aceita `encerrado` com partida **ativa** e impede editar; excluir só é bloqueado enquanto houver partida ativa. Reabrir (`encerrado` → `ativo`) só é aceito sem partida ativa, sem exclusão e com início no futuro — é o que `proc_cancelar_partida` faz ao cancelar antes do jogo. A visão de busca só mostra `ativo` | Procedimento + gatilho |
| 8 | As demais solicitações são encerradas automaticamente | Na mesma transação da confirmação | `proc_confirmar_solicitacao` |
| 9 | Capitães não selecionados são notificados | Uma notificação `solicitacao_encerrada` por capitão afetado, na mesma transação | `proc_confirmar_solicitacao` |
| 10 | Anúncio tem modalidade, categoria e nível | As três FKs `NOT NULL` | Banco |
| 11 | Um time não joga duas partidas ao mesmo tempo | Ao aceitar um desafio, as outras solicitações **pendentes** do mesmo time desafiante para jogos com a mesma data e hora **local** de início (`fn_inicio_local`: instante UTC + fuso da UF) viram `encerrada`, com `motivo_encerramento`; só o capitão desafiante recebe `solicitacao_encerrada` ("Solicitação encerrada por conflito de horário"), uma por solicitação encerrada. Nunca a aceita, nunca as de outros times, nada é apagado | `proc_confirmar_solicitacao` |

### 6.2 Confirmação: transação e concorrência

`CALL proc_confirmar_solicitacao(id_solicitacao, id_usuario)`:

1. Lê o anúncio e o time desafiante da solicitação (imutáveis) e abre a transação (`START TRANSACTION`).
2. Bloqueia **o time desafiante** (`SELECT ... FOR UPDATE` em `times`). Os aceites de desafios do mesmo time acontecem um de cada vez, e ele não consegue criar solicitação nova até o fim (a FK de `solicitacoes_confronto` lê o time com bloqueio compartilhado).
3. Bloqueia **o anúncio**. Toda confirmação do mesmo anúncio passa por esse bloqueio, então elas acontecem uma de cada vez. A ordem é sempre time → anúncio → solicitação.
4. Bloqueia e relê a solicitação; valida se está pendente, se o anúncio está ativo, não excluído e com data futura, e se o usuário é capitão de um dos dois times.
5. Registra a data de confirmação do lado do usuário. Repetir a chamada não altera a data.
6. Se os dois lados confirmaram: a solicitação vira `confirmada`, a **partida** é criada com cópia dos dados, o anúncio vira `encerrado`, os capitães afetados são **notificados**, as demais pendentes do anúncio são **encerradas** e os dois envolvidos recebem `partida_confirmada`.
7. **Mesmo dia e horário** (regra 11): as outras solicitações pendentes do time desafiante cujo jogo começa na mesma data e hora local (`fn_inicio_local(data_hora_inicio, sigla_estado)` igual à do jogo aceito, com precisão de minuto) viram `encerrada`, com `motivo_encerramento` = "O time desafiante já tem partida confirmada neste dia e horário.". O dono de cada anúncio recebe "Desafio retirado." e o capitão desafiante recebe "Desafio encerrado." (`solicitacao_encerrada`). Os anúncios dessas solicitações são lidos sem bloqueio (evita impasse com quem confirma aqueles anúncios); o `UPDATE` relê o status atual e só fecha o que ainda está pendente.
8. `COMMIT`. Em qualquer erro: `ROLLBACK` e o erro é repassado à API (`RESIGNAL`).

Data e hora **local**: o banco guarda o instante em UTC; `fn_inicio_local` soma o fuso da UF do anúncio (AC −5; AM, MS, MT, RO, RR −4; demais −3; sem horário de verão desde 2019), os mesmos de `backend/src/services/fuso.ts` — o teste de integração confere as 27 UFs. Assim, 21:00 em SP e 21:00 em MS contam como o mesmo horário; 20:00 em MS (o mesmo instante de 21:00 em SP) não.

Dois aceites simultâneos para o mesmo time e horário: o bloqueio do time põe um atrás do outro; o segundo encontra a sua solicitação já `encerrada` e recebe `Esta solicitação não está mais em aberto.` (HTTP 409). Se o MySQL ainda assim apontar um impasse (*deadlock*) entre aceites cruzados, a transação inteira é desfeita e a API repete a chamada (até 3 vezes).

Barreiras extras que funcionam **mesmo que alguém altere as tabelas sem usar o procedimento**:
- `un_partidas_anuncio_ativa`: no máximo uma partida **ativa** (confirmada ou realizada) por anúncio. Partidas canceladas não contam, o que permite reabrir o anúncio (migração 17).
- `un_partidas_solicitacao`: no máximo uma partida por solicitação.
- O gatilho de inserção de solicitação lê o anúncio com `FOR SHARE`. Se uma confirmação estiver em andamento, ele espera e enxerga o status já `encerrado`, o que impede uma solicitação "fantasma" num anúncio recém-fechado.

Teste realizado: em 20 rodadas, duas sessões paralelas tentaram confirmar duas solicitações diferentes do mesmo anúncio. Em **todas**, exatamente uma venceu, uma partida foi criada, a outra solicitação foi encerrada e notificada, e a sessão perdedora recebeu `Esta solicitação não está mais em aberto.`

### 6.3 Quem faz o quê

| Responsabilidade | Banco | API |
|---|---|---|
| Tipos, obrigatoriedade, domínios (CHECK), unicidade, FKs | ✔ | Valida antes também (mensagens amigáveis via zod) |
| Transições de status (anúncio, solicitação, partida) | ✔ gatilhos | Chama os procedimentos |
| Confirmação, recusa, desistência, cancelamento de partida, exclusão de anúncio | ✔ procedimentos `proc_*` (atômicos) | Autentica, passa o `id_usuario` da sessão e chama `CALL` **fora de transação aberta** |
| Cadastro capitão + time + modalidades | Restrições e gatilhos | **Transação da API**: `INSERT usuarios`, `INSERT times`, `INSERT times_modalidades` |
| Hash de senha e de código de recuperação | Só armazena | Gera (bcrypt custo ≥ 12; SHA-256 do código) |
| Autorização de leitura (quem vê o quê) | Visões sem dados pessoais | Filtra pelo time do usuário logado |
| Criar `solicitacao_recebida`, `mensagem_recebida`, `anuncio_expirando` | Tabela e CHECK de tipo | Insere junto da ação, na mesma transação |
| Rotinas temporais (expirar, concluir partidas) | `proc_expirar_anuncios`, `proc_concluir_partida`, `proc_marcar_partidas_realizadas` | Agendadas pela API (encerramento a cada minuto, expiração a cada hora); há um `EVENT` opcional comentado |
| Distância, paginação, busca por texto | Índices | Calcula e filtra |
| Registro de placar | CHECK (só em realizada) | Define quem pode informar |

Todos os erros de regra usam `SQLSTATE 45000` (errno 1644) com mensagem em português. O `error-handler.ts` atual já converte isso em HTTP 409.

---

## 7. Importação no MySQL Workbench

1. **Faça backup** antes de qualquer coisa: *Server › Data Export* do banco `joga_contra` existente (ou `mysqldump`). Os scripts não tocam nele, mas é a prática segura.
2. Conecte-se ao servidor MySQL 8.4 com um usuário administrador (precisa de `CREATE`, `CREATE ROUTINE`, `TRIGGER`, `CREATE VIEW`).
3. Confirme que `joga_contra_v2` ainda **não existe**: `SHOW DATABASES LIKE 'joga_contra_v2';`.
4. Abra *File › Open SQL Script…* e escolha `01_esquema.sql`. Execute com o raio (⚡ *Execute the selected portion or everything*). Confira em *Output* que não houve erro.
5. Repita com `02_rotinas.sql`. O Workbench entende `DELIMITER $$`. Se o servidor tiver log binário ativo e aparecer o erro 1419, um administrador precisa executar `SET GLOBAL log_bin_trust_function_creators = 1;`.
6. Execute `03_dados_referencia.sql` e depois `04_visoes.sql`.
7. Execute `05_validacao.sql` e confira: **17 tabelas, 4 visões, 15 gatilhos, 7 procedimentos**, dados de referência **27/2/4/3/3/4** e nenhuma linha em "tabela_faltando" e "fora_do_padrao".
8. (Opcional, só em ambiente de teste) Execute `06_testes_regras.sql`. O resultado final deve ser **59 aprovados / 0 reprovados**.
9. Para o diagrama EER: *Database › Reverse Engineer…* e selecione `joga_contra_v2`.

Pela linha de comando (PowerShell), na pasta `database_v2`:

```powershell
$mysql = "C:\Program Files\MySQL\MySQL Server 8.4\bin\mysql.exe"
Get-Content 01_esquema.sql, 02_rotinas.sql, 03_dados_referencia.sql, 04_visoes.sql -Encoding UTF8 -Raw |
  & $mysql -u SEU_USUARIO_ADMIN -p --default-character-set=utf8mb4
```

Configuração da API (`backend/.env`, quando ela for adaptada): `DB_NAME=joga_contra_v2` e a conexão com `timezone: 'Z'` executando `SET time_zone = '+00:00'`, como o `config/db.ts` atual já faz.

---

## 8. Consultas de validação e exemplos

[05_validacao.sql](05_validacao.sql) contém:

- **Parte A** (estrutura): versão, contagem de objetos, tabelas faltando, dados de referência, listagem de FKs, gatilhos, procedimentos e conferência da convenção de nomes.
- **Parte B** (funcionalidades): `GET /referencias`, login, perfil do time, busca de anúncios com filtros, meus anúncios, conversas com não lidas, mensagens, próxima partida, minhas partidas com "avaliada pelo meu time", avaliações recebidas, notificações e `EXPLAIN` das consultas mais frequentes.

Exemplos das operações de escrita principais:

```sql
-- Tenho interesse
INSERT INTO solicitacoes_confronto (id_solicitacao, id_anuncio, id_time_solicitante, mensagem_inicial)
VALUES (?, ?, ?, ?);            -- id_time_anunciante é preenchido pelo gatilho

-- Confirmar partida (cada capitão chama uma vez)
CALL proc_confirmar_solicitacao(?, ?);   -- retorna id_partida quando os dois confirmaram

-- Recusar / desistir / cancelar partida / excluir anúncio
CALL proc_recusar_solicitacao(?, ?);
CALL proc_cancelar_solicitacao(?, ?);
CALL proc_cancelar_partida(?, ?, 'motivo', TRUE);  -- 4º: reabrir o anúncio (só vale para o anunciante); retorna anuncio_reaberto
CALL proc_excluir_anuncio(?, ?);

-- Pausar / reativar anúncio
UPDATE anuncios_partidas SET status = 'pausado' WHERE id_anuncio = ? AND id_time = ?;

-- Rotinas agendadas
CALL proc_expirar_anuncios();                                   -- a cada hora
CALL proc_concluir_partida(?, UTC_TIMESTAMP(3), 180, @concluida); -- a cada minuto, por partida vencida; 180 = minutos para partidas sem duração
CALL proc_marcar_partidas_realizadas(3);                        -- alternativa em lote (todas as vencidas)
```

---

## 9. Relatório de compatibilidade com a API e o Flutter

### 9.1 Mapeamento coluna → JSON (contrato já usado por `lib/models/`)

A API converte `snake_case` para camelCase e aninha as referências como `{id, codigo, nome, ordem}`.

| Modelo Flutter | Campo JSON | Origem no banco |
|---|---|---|
| `ItemReferencia` | `id`, `codigo`, `nome`, `ordem` | `id_*`, `codigo`, `nome`, `ordem` das tabelas de referência |
| `Estado` | `sigla`, `nome` | `estados` |
| `Usuario` | `idUsuario`, `nome`, `email`, `telefone`, `urlFoto`, `cidade`, `siglaEstado` | `usuarios` (só para o próprio usuário) |
| `Time` | `idTime`, `idCapitao`, `nome`, `sigla`, `urlEscudo`, `cidade`, `siglaEstado`, `bairro`, `quantidadeJogadores`, `descricao`, `anoFundacao`, `telefoneContato`, `verificado` | `times` |
| `Time` | `categoriaEtaria`, `nivelTecnico` | joins de referência (`vis_perfis_times`) |
| `Time` | `modalidades[]` | `times_modalidades` + `modalidades` |
| `Time` | `nomeCapitao`, `totalPartidasRealizadas`, `mediaAvaliacao`, `totalAvaliacoes` | `vis_perfis_times` / `vis_estatisticas_times` |
| `ResumoTime` | `idTime`, `nome`, `sigla`, `urlEscudo`, `cidade`, `siglaEstado`, `nomeCapitao` | `times` + `usuarios.nome` |
| `AnuncioPartida` | `idAnuncio`, `quantidadeJogadores`, `dataHoraInicio` (ISO UTC com `Z`), `cidade`, `siglaEstado`, `bairro`, `nomeLocal`, `endereco`, `valorAluguelPorTime` (número), `descricao`, `status` | `anuncios_partidas` |
| `AnuncioPartida` | `time`, `modalidade`, `categoriaEtaria`, `nivelTecnico`, `mandoCampo`, `totalSolicitacoes` | `vis_anuncios_disponiveis` (ou os mesmos joins para "meus anúncios") |
| `AnuncioPartida` | `distanciaKm` | **Calculado pela API** com `latitude`/`longitude` (Haversine ou `ST_Distance_Sphere`) |
| `SolicitacaoConfronto` | `idSolicitacao`, `status`, `mensagemInicial`, `dataSolicitacao` (= `data_criacao`), `dataResposta` | `solicitacoes_confronto` |
| `SolicitacaoConfronto` | `confirmadoAnunciante`, `confirmadoSolicitante` | `data_confirmacao_* IS NOT NULL` |
| `SolicitacaoConfronto` | `idPartida` | `partidas.id_partida` por `id_solicitacao` |
| `SolicitacaoConfronto` | `ultimaMensagem`, `dataUltimaMensagem`, `mensagensNaoLidas` | `vis_resumo_solicitacoes` (`nao_lidas_*` do lado do usuário) |
| `Mensagem` | `idMensagem`, `idSolicitacao`, `idTimeRemetente`, `texto`, `dataEnvio` | `mensagens` |
| `Partida` | `idPartida`, `idAnuncio`, `idSolicitacao`, `dataHoraInicio`, `nomeLocal`, `endereco`, `cidade`, `siglaEstado`, `status`, `golsAnunciante`, `golsAdversario` | `partidas` |
| `Partida` | `timeAnunciante`, `timeAdversario`, `modalidade` | joins |
| `Partida` | `avaliadaPeloMeuTime` | `EXISTS` em `avaliacoes` (consulta B10) |
| `NovaAvaliacao` | `notas[{idCriterio, nota}]`, `comentario` | `avaliacoes` + `notas_avaliacao` (inserir na mesma transação) |
| `AvaliacaoRecebida` | `notaMedia`, `comentario`, `timeAvaliador`, `dataAvaliacao` | consulta B11 |
| `Notificacao` | `idNotificacao`, `tipo`, `titulo`, `mensagem`, `idAnuncio`, `idSolicitacao`, `idPartida`, `dataCriacao` | `notificacoes` |
| `Notificacao` | `lida` | `data_leitura IS NOT NULL` |

Os códigos de status e de tipo de notificação no banco são **idênticos** aos enums do Flutter (`StatusAnuncio`, `StatusSolicitacao`, `StatusPartida`, `TipoNotificacao`), e os ids das referências batem com os dados de demonstração do app.

### 9.2 Divergências e ajustes pendentes

**Flutter.** Pequenos ajustes, não feitos porque nesta etapa o app não deve ser alterado:

| Item | Hoje no app | Banco | Ajuste |
|---|---|---|---|
| Jogadores por equipe no anúncio | Validação 2–30 (`activity_screens.dart`) | 5–30 | Mudar a validação para 5–30 |
| Jogadores do time no cadastro | Validação 1–60 (`account_screens.dart`) | 5–60 | Mudar a validação para 5–60 |
| Nível técnico do anúncio | `RascunhoAnuncio.idNivelTecnico` é `int?` | Obrigatório | O formulário já exige; tornar o tipo `int` não-nulo |
| Distância | `FiltroAnuncios.raioKm` sem a posição do usuário | Coordenadas opcionais no anúncio | Enviar `latitude`/`longitude` do aparelho quando houver geolocalização |
| Cancelar partida com motivo | Não pede motivo | `motivo_cancelamento` opcional | Opcional: campo de motivo no diálogo |

**API Express (próxima etapa).** Incompatível com este banco hoje:

1. Todas as consultas usam o schema antigo (`users`, `teams`, `game_listings`, `game_interests`, `team_members`...).
2. Remover `team_members`, os papéis e `requireActiveMembership`. A autorização passa a ser "o usuário logado é o `id_capitao` do time".
3. `/auth/cadastro`: transação com `usuarios` + `times` + `times_modalidades`.
4. Confirmar, recusar, cancelar e excluir via `CALL proc_*` em vez de `UPDATE` direto.
5. Novas rotas: `/referencias`, `/solicitacoes/*`, `/partidas/*`, `/notificacoes/*`, `/times/:id/avaliacoes`, mensagens e recuperação de senha (contrato na seção 8 da auditoria).
6. Agendar as duas rotinas temporais.
7. `seed-reference.ts` e `verify-schema.ts` apontam para o schema antigo; substituir por `03_dados_referencia.sql` e `05_validacao.sql`.

---

## 10. Segurança

- Senhas e códigos de recuperação só como hash (`hash_senha` com no mínimo 50 caracteres por CHECK; `hash_codigo BINARY(32)`). Os scripts não contêm credenciais.
- Dados pessoais (`usuarios.email`, `usuarios.telefone`) não aparecem nas visões públicas. Use `vis_perfis_times` para perfis de outros times.
- Não há `ON DELETE CASCADE`. A exclusão é lógica, e as FKs impedem apagar registros com histórico. Para pedidos de exclusão (LGPD): `status_conta = 'excluida'`, `data_exclusao = agora` e anonimização de nome, e-mail (por exemplo `excluido+<id>@invalid`) e telefone pela API.
- **Usuário de aplicação com privilégio mínimo** (execute como administrador, trocando a senha):

```sql
CREATE USER 'joga_contra_api'@'%' IDENTIFIED BY 'TROQUE_POR_UMA_SENHA_FORTE';
GRANT SELECT ON joga_contra_v2.* TO 'joga_contra_api'@'%';
GRANT INSERT, UPDATE ON joga_contra_v2.usuarios TO 'joga_contra_api'@'%';
GRANT INSERT, UPDATE ON joga_contra_v2.codigos_recuperacao_senha TO 'joga_contra_api'@'%';
GRANT INSERT, UPDATE ON joga_contra_v2.times TO 'joga_contra_api'@'%';
GRANT INSERT, DELETE ON joga_contra_v2.times_modalidades TO 'joga_contra_api'@'%';
GRANT INSERT, UPDATE ON joga_contra_v2.anuncios_partidas TO 'joga_contra_api'@'%';
GRANT INSERT ON joga_contra_v2.solicitacoes_confronto TO 'joga_contra_api'@'%';
GRANT INSERT, UPDATE ON joga_contra_v2.mensagens TO 'joga_contra_api'@'%';
GRANT UPDATE ON joga_contra_v2.partidas TO 'joga_contra_api'@'%';      -- placar
GRANT INSERT ON joga_contra_v2.avaliacoes TO 'joga_contra_api'@'%';
GRANT INSERT ON joga_contra_v2.notas_avaliacao TO 'joga_contra_api'@'%';
GRANT INSERT, UPDATE ON joga_contra_v2.notificacoes TO 'joga_contra_api'@'%';
GRANT EXECUTE ON joga_contra_v2.* TO 'joga_contra_api'@'%';
```

O usuário da API **não tem `UPDATE` em `solicitacoes_confronto`**. Confirmar, recusar e cancelar só são possíveis pelos procedimentos (que rodam com os privilégios do definidor), o que fecha o atalho de alterar status direto pela API. Ele também não tem `DELETE` nas tabelas de histórico nem privilégios de DDL. Em produção, troque `'%'` pelo host da API e exija TLS (`REQUIRE SSL`).

---

## 11. Validação realizada

Todos os scripts foram executados numa **instância MySQL 8.4.13 temporária e isolada**: pasta de dados própria, porta 3399, sem ler o `my.ini` do serviço, descartada ao final. O serviço `MySQL84` e o banco `joga_contra` não foram tocados.

| Verificação | Resultado |
|---|---|
| 01 a 04 num servidor vazio | Sem erros |
| Reexecutar 01 com o banco já criado | Falha na 1ª tabela (`ERROR 1050`), sem apagar nada |
| 03 executado três vezes | Sem duplicar registros (27 UFs, 2, 4, 3, 3, 4) |
| 05 (estrutura) | 17 tabelas, 4 visões, 15 gatilhos, 7 procedimentos, 35 FKs, 65 CHECKs; nenhum nome fora do padrão |
| 06 (regras) | **59 aprovados, 0 reprovados**; limpeza deixou 0 linhas |
| Concorrência (2 sessões, mesmo anúncio) | **20/20 rodadas corretas** |
| Índices (`EXPLAIN` com 3.000 anúncios) | Busca por UF/cidade usa `ind_anuncios_partidas_busca_local` (`range`); notificações usam `ind_notificacoes_destinatario` (`ref`) |
| Bloqueio de linhas no procedimento | `FOR UPDATE` bloqueia 1 linha (medido em `performance_schema.data_locks`) |

Revalidação em 09/12/2026 (migração 17), num banco **temporário separado** no mesmo servidor (`joga_contra_v2_verif17f`, nome trocado em todos os scripts; o `joga_contra_v2` não foi usado):

| Verificação | Resultado |
|---|---|
| 01 a 04 num banco vazio | Sem erros, depois de restaurar o `$'` no fim de duas regex de UUID em `01_esquema.sql` (`vr_dispositivos_push_id`, `vr_envios_push_id`), que tinham sido gravadas com uma quebra de linha no lugar e impediam o 01 de rodar. O `14_push.sql` e o banco real estavam corretos |
| 06 (regras) | **59 aprovados, 0 reprovados**. Ajustes no roteiro: a limpeza apaga também `envios_push`, `lembretes_partidas`, `preferencias_notificacoes` e `dispositivos_push` dos usuários de teste; o teste "Marcar notificação como lida" só marca as não lidas (as notificações de ação da própria pessoa já nascem lidas e o gatilho proíbe alterar uma leitura registrada). O cenário de cancelamento agora espera o anúncio reaberto |
| Ciclo do anúncio (A–E) | 6/6 no teste de integração `backend/tests/anuncio-ciclo.integracao.test.ts` |

| Privilégio mínimo (seção 10) | GRANTs aplicados: a API é **negada** em `UPDATE` de `solicitacoes_confronto`, `DELETE` de `partidas` e `DROP`, e **consegue** confirmar a partida via `proc_confirmar_solicitacao` |

Revalidação em 16/12/2026 (migração 20), em bancos **temporários separados** no mesmo servidor (nome trocado em todos os scripts; o `joga_contra_v2` só recebeu a migração 20, depois do backup):

| Verificação | Resultado |
|---|---|
| 01 a 04 num banco vazio (`joga_contra_v2_verif20r`) | Sem erros |
| 06 (regras) | **97 aprovados, 0 reprovados**, inclusive a seção "Local do Google Places (20)": local digitado, Place ID sem coordenadas, Place ID ou CEP fora do formato e latitude fora da faixa recusados; remoção do Place ID e troca do local sem nova consulta recusadas; cópia para a partida; apagar coordenadas (também em anúncio excluído) aceito |
| 20 aplicada numa cópia do banco com dados antigos (`joga_contra_v2_verif20m`) | Estrutura final idêntica à de uma instalação nova (01 a 04), salvo a forma de escrever os CHECKs (`_ascii` × `_utf8mb4`, efeito do ALTER TABLE) e a posição de um comentário no gatilho `gat_mensagens_antes_inserir`, anterior a esta migração; anúncios e partidas antigos sem Place ID continuam legíveis |
| `joga_contra_v2` depois da 20 | 3 colunas novas em `anuncios_partidas`, `partidas` e na visão; 83 CHECKs |
| API com o banco (`backend/tests/integracao.test.ts`, banco temporário) | Local obrigatório, gravado, copiado na partida e coordenadas apagadas após 30 dias |

Observações para a API (colunas de identificador e status são `ascii_bin`):
- Variáveis de sessão (`SET @x = '...'`) são `utf8mb4` e, comparadas a colunas `ascii_bin`, impedem o uso de índice. Literais e parâmetros preparados (como os do `mysql2.execute`) usam o índice normalmente. O script 05 já declara suas variáveis em `ascii`.
- Não concatene no SQL texto com acento junto de colunas `ascii` (ex.: `CONCAT('anúncio: ', status)` gera `ERROR 1267`). Monte esses textos na API.
