-- =============================================================================
-- Joga Contra — banco joga_contra_v2 — MySQL 8.4 LTS
-- 02_rotinas.sql: gatilhos (validação defensiva) e procedimentos (operações
-- transacionais de várias linhas).
--
-- Execute depois de 01_esquema.sql. Requer privilégio CREATE ROUTINE e TRIGGER.
-- Se o servidor usar log binário, pode ser necessário
-- SET GLOBAL log_bin_trust_function_creators = 1 (decisão do administrador).
--
-- Divisão de responsabilidades (detalhada no README):
--   * Restrições (CHECK, UNIQUE, FK) ............ invariantes de cada linha.
--   * Gatilhos ................................... validações que dependem de
--     outras tabelas e transições de status. Nunca alteram outras linhas.
--   * Procedimentos proc_* ....................... operações que mudam várias
--     linhas e precisam ser atômicas (confirmar, recusar, cancelar, excluir,
--     expirar). Cada procedimento abre e fecha a própria transação: a API deve
--     chamá-lo FORA de uma transação aberta (em modo autocommit).
--   * API ........................................ autenticação, autorização
--     por sessão, hash de senha, cadastro de usuário + time numa transação,
--     montagem do JSON, rotinas agendadas.
--
-- Mensagens de erro: SQLSTATE '45000' com texto em português (até 128
-- caracteres). A API converte ER_SIGNAL_EXCEPTION (1644) em HTTP 409.
-- =============================================================================

USE joga_contra_v2;

DELIMITER $$

-- -----------------------------------------------------------------------------
-- Gatilhos: times
-- -----------------------------------------------------------------------------

CREATE TRIGGER gat_times_antes_inserir
BEFORE INSERT ON times FOR EACH ROW
BEGIN
  IF NOT EXISTS (SELECT 1 FROM usuarios
                 WHERE id_usuario = NEW.id_capitao AND status_conta = 'ativa') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O capitão precisa ter uma conta ativa.';
  END IF;
  IF NEW.data_arquivamento IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Um time novo não pode nascer arquivado.';
  END IF;
END$$

CREATE TRIGGER gat_times_antes_atualizar
BEFORE UPDATE ON times FOR EACH ROW
BEGIN
  IF NEW.id_capitao <> OLD.id_capitao AND NOT EXISTS (
       SELECT 1 FROM usuarios WHERE id_usuario = NEW.id_capitao AND status_conta = 'ativa') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O novo capitão precisa ter uma conta ativa.';
  END IF;
  IF OLD.data_arquivamento IS NOT NULL AND NEW.data_arquivamento IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Um time arquivado não pode ser reativado por atualização direta.';
  END IF;
END$$

-- -----------------------------------------------------------------------------
-- Gatilhos: anúncios
-- -----------------------------------------------------------------------------

CREATE TRIGGER gat_anuncios_partidas_antes_inserir
BEFORE INSERT ON anuncios_partidas FOR EACH ROW
BEGIN
  IF NEW.status <> 'ativo' OR NEW.data_exclusao IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Um anúncio novo deve começar ativo.';
  END IF;
  IF NEW.data_hora_inicio <= UTC_TIMESTAMP(3) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A data e o horário da partida devem ser futuros.';
  END IF;
  -- Local: somente estabelecimento selecionado no Google Places (nunca digitado).
  IF NEW.google_place_id IS NULL OR NEW.data_local_google IS NULL OR NEW.latitude IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O local da partida deve ser um estabelecimento selecionado no Google Places.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM times t JOIN usuarios u ON u.id_usuario = t.id_capitao
                 WHERE t.id_time = NEW.id_time AND t.data_arquivamento IS NULL
                   AND u.status_conta = 'ativa') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Somente times ativos com capitão ativo podem anunciar.';
  END IF;
END$$

CREATE TRIGGER gat_anuncios_partidas_antes_atualizar
BEFORE UPDATE ON anuncios_partidas FOR EACH ROW
corpo: BEGIN
  DECLARE v_partida_ativa BOOLEAN DEFAULT FALSE;
  DECLARE v_local_alterado BOOLEAN DEFAULT FALSE;

  IF NEW.id_time <> OLD.id_time THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O time dono do anúncio não pode ser alterado.';
  END IF;

  -- Retenção das coordenadas do Google (até 30 dias): apagar latitude e
  -- longitude, sem mudar mais nada, é permitido em qualquer situação.
  IF NEW.latitude IS NULL AND NEW.longitude IS NULL AND OLD.latitude IS NOT NULL
     AND NEW.status <=> OLD.status AND NEW.data_exclusao <=> OLD.data_exclusao
     AND NEW.data_hora_inicio <=> OLD.data_hora_inicio AND NEW.duracao_minutos <=> OLD.duracao_minutos
     AND NEW.id_modalidade <=> OLD.id_modalidade AND NEW.id_categoria_etaria <=> OLD.id_categoria_etaria
     AND NEW.id_nivel_tecnico <=> OLD.id_nivel_tecnico AND NEW.id_mando_campo <=> OLD.id_mando_campo
     AND NEW.quantidade_jogadores <=> OLD.quantidade_jogadores
     AND NEW.valor_aluguel_por_time <=> OLD.valor_aluguel_por_time AND NEW.descricao <=> OLD.descricao
     AND NEW.nome_local <=> OLD.nome_local AND NEW.endereco <=> OLD.endereco AND NEW.bairro <=> OLD.bairro
     AND NEW.cidade <=> OLD.cidade AND NEW.sigla_estado <=> OLD.sigla_estado AND NEW.cep <=> OLD.cep
     AND NEW.google_place_id <=> OLD.google_place_id AND NEW.data_local_google <=> OLD.data_local_google THEN
    LEAVE corpo;
  END IF;

  IF OLD.data_exclusao IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Anúncio excluído não pode ser alterado.';
  END IF;

  SET v_partida_ativa = EXISTS (SELECT 1 FROM partidas
                                 WHERE id_anuncio = NEW.id_anuncio
                                   AND status IN ('confirmada', 'realizada'));

  -- Transições: ativo <-> pausado; ativo|pausado -> encerrado|expirado;
  -- encerrado -> ativo (reabertura após partida cancelada, regras abaixo).
  IF NEW.status <> OLD.status AND NOT (
       (OLD.status = 'ativo'     AND NEW.status IN ('pausado', 'encerrado', 'expirado')) OR
       (OLD.status = 'pausado'   AND NEW.status IN ('ativo', 'encerrado', 'expirado')) OR
       (OLD.status = 'encerrado' AND NEW.status = 'ativo')) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Transição de status do anúncio não permitida.';
  END IF;
  IF OLD.status = 'encerrado' AND NEW.status = 'ativo' AND (
       v_partida_ativa OR NEW.data_exclusao IS NOT NULL
       OR NEW.data_hora_inicio <= UTC_TIMESTAMP(3)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O anúncio não pode ser reaberto.';
  END IF;
  -- "encerrado" (indisponível) somente com a partida ativa já criada.
  IF NEW.status = 'encerrado' AND OLD.status <> 'encerrado' AND NOT v_partida_ativa THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O anúncio só é encerrado pela confirmação de uma partida.';
  END IF;
  IF NEW.data_exclusao IS NOT NULL AND v_partida_ativa THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Anúncio com partida confirmada não pode ser excluído.';
  END IF;

  -- Local: o estabelecimento do Google não sai do anúncio, e trocar o local
  -- exige um estabelecimento novo do Google Places (Place ID e data novos).
  -- Coordenadas indo para NULL não contam como troca (retenção).
  IF OLD.google_place_id IS NOT NULL AND NEW.google_place_id IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O estabelecimento do Google Places não pode ser removido do anúncio.';
  END IF;
  SET v_local_alterado =
        NOT (OLD.nome_local <=> NEW.nome_local) OR NOT (OLD.endereco <=> NEW.endereco)
     OR NOT (OLD.bairro <=> NEW.bairro) OR NOT (OLD.cidade <=> NEW.cidade)
     OR NOT (OLD.sigla_estado <=> NEW.sigla_estado) OR NOT (OLD.cep <=> NEW.cep)
     OR NOT (OLD.google_place_id <=> NEW.google_place_id)
     OR (NEW.latitude IS NOT NULL AND NOT (OLD.latitude <=> NEW.latitude))
     OR (NEW.longitude IS NOT NULL AND NOT (OLD.longitude <=> NEW.longitude));
  IF v_local_alterado AND (NEW.google_place_id IS NULL OR NEW.latitude IS NULL
       OR NEW.data_local_google IS NULL OR NEW.data_local_google <=> OLD.data_local_google) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O local da partida deve ser um estabelecimento selecionado no Google Places.';
  END IF;

  -- Conteúdo congelado enquanto encerrado/expirado.
  IF OLD.status IN ('encerrado', 'expirado') AND (
       NOT (OLD.data_hora_inicio <=> NEW.data_hora_inicio) OR NOT (OLD.nome_local <=> NEW.nome_local)
       OR NOT (OLD.endereco <=> NEW.endereco) OR NOT (OLD.cidade <=> NEW.cidade)
       OR NOT (OLD.sigla_estado <=> NEW.sigla_estado) OR NOT (OLD.id_modalidade <=> NEW.id_modalidade)
       OR NOT (OLD.google_place_id <=> NEW.google_place_id) OR NOT (OLD.cep <=> NEW.cep)
       OR NOT (OLD.id_categoria_etaria <=> NEW.id_categoria_etaria)
       OR NOT (OLD.id_nivel_tecnico <=> NEW.id_nivel_tecnico)
       OR NOT (OLD.quantidade_jogadores <=> NEW.quantidade_jogadores)
       OR NOT (OLD.valor_aluguel_por_time <=> NEW.valor_aluguel_por_time)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Anúncio encerrado ou expirado não pode ser editado.';
  END IF;

  IF OLD.status IN ('ativo', 'pausado') AND NEW.status IN ('ativo', 'pausado')
     AND NOT (OLD.data_hora_inicio <=> NEW.data_hora_inicio)
     AND NEW.data_hora_inicio <= UTC_TIMESTAMP(3) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A data e o horário da partida devem ser futuros.';
  END IF;
END$$

-- -----------------------------------------------------------------------------
-- Gatilhos: solicitações de confronto
-- -----------------------------------------------------------------------------

CREATE TRIGGER gat_solicitacoes_confronto_antes_inserir
BEFORE INSERT ON solicitacoes_confronto FOR EACH ROW
BEGIN
  DECLARE v_time CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_status VARCHAR(20) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_inicio DATETIME(3);
  DECLARE v_exclusao DATETIME(3);

  -- FOR SHARE: espera uma confirmação em andamento no mesmo anúncio terminar e
  -- lê o status já confirmado (evita nova solicitação em anúncio recém-encerrado).
  SELECT id_time, status, data_hora_inicio, data_exclusao
    INTO v_time, v_status, v_inicio, v_exclusao
    FROM anuncios_partidas WHERE id_anuncio = NEW.id_anuncio
    FOR SHARE;

  IF v_time IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Anúncio não encontrado.';
  END IF;
  IF NEW.id_time_anunciante IS NULL THEN
    SET NEW.id_time_anunciante = v_time;
  ELSEIF NEW.id_time_anunciante <> v_time THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O time anunciante não corresponde ao anúncio.';
  END IF;
  IF v_status <> 'ativo' OR v_exclusao IS NOT NULL OR v_inicio <= UTC_TIMESTAMP(3) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Este anúncio não está disponível para novas solicitações.';
  END IF;
  IF NEW.id_time_solicitante = v_time THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Um time não pode solicitar o próprio anúncio.';
  END IF;
  IF NEW.status <> 'pendente' OR NEW.data_resposta IS NOT NULL
     OR NEW.data_confirmacao_anunciante IS NOT NULL OR NEW.data_confirmacao_solicitante IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Uma solicitação nova deve começar pendente e sem confirmações.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM times t JOIN usuarios u ON u.id_usuario = t.id_capitao
                 WHERE t.id_time = NEW.id_time_solicitante AND t.data_arquivamento IS NULL
                   AND u.status_conta = 'ativa') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Somente times ativos com capitão ativo podem solicitar confronto.';
  END IF;
END$$

CREATE TRIGGER gat_solicitacoes_confronto_antes_atualizar
BEFORE UPDATE ON solicitacoes_confronto FOR EACH ROW
BEGIN
  IF NEW.id_anuncio <> OLD.id_anuncio OR NEW.id_time_anunciante <> OLD.id_time_anunciante
     OR NEW.id_time_solicitante <> OLD.id_time_solicitante THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Anúncio e times de uma solicitação não podem ser alterados.';
  END IF;
  -- Somente pendente muda de status; os demais são finais.
  IF NEW.status <> OLD.status AND OLD.status <> 'pendente' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A solicitação já foi finalizada.';
  END IF;
  -- Confirmações só são registradas enquanto pendente e nunca são desfeitas.
  IF (OLD.data_confirmacao_anunciante IS NOT NULL
        AND NOT (OLD.data_confirmacao_anunciante <=> NEW.data_confirmacao_anunciante))
     OR (OLD.data_confirmacao_solicitante IS NOT NULL
        AND NOT (OLD.data_confirmacao_solicitante <=> NEW.data_confirmacao_solicitante)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Uma confirmação registrada não pode ser desfeita.';
  END IF;
  IF OLD.status <> 'pendente' AND (
       NOT (OLD.data_confirmacao_anunciante <=> NEW.data_confirmacao_anunciante)
       OR NOT (OLD.data_confirmacao_solicitante <=> NEW.data_confirmacao_solicitante)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A solicitação já foi finalizada.';
  END IF;
  -- Confirmar exige anúncio ainda ativo e futuro.
  IF NEW.status = 'confirmada' AND OLD.status = 'pendente' AND NOT EXISTS (
       SELECT 1 FROM anuncios_partidas
       WHERE id_anuncio = NEW.id_anuncio AND status = 'ativo' AND data_exclusao IS NULL
         AND data_hora_inicio > UTC_TIMESTAMP(3)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O anúncio não está mais disponível para confirmação.';
  END IF;
END$$

-- -----------------------------------------------------------------------------
-- Gatilhos: mensagens
-- -----------------------------------------------------------------------------

CREATE TRIGGER gat_mensagens_antes_inserir
BEFORE INSERT ON mensagens FOR EACH ROW
-- O chat só existe depois que o time anunciante aceita a solicitação.
BEGIN
  IF NOT EXISTS (
       SELECT 1 FROM solicitacoes_confronto s
       JOIN times t ON t.id_time = NEW.id_time_remetente
       WHERE s.id_solicitacao = NEW.id_solicitacao
         AND NEW.id_time_remetente IN (s.id_time_anunciante, s.id_time_solicitante)
         AND t.id_capitao = NEW.id_usuario_remetente
         AND s.status = 'confirmada') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O chat é liberado quando o time anunciante aceita o desafio.';
  END IF;
  IF NEW.data_leitura IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Uma mensagem nova não pode estar lida.';
  END IF;
END$$

CREATE TRIGGER gat_mensagens_antes_atualizar
BEFORE UPDATE ON mensagens FOR EACH ROW
BEGIN
  IF NOT (OLD.texto <=> NEW.texto) OR NOT (OLD.id_solicitacao <=> NEW.id_solicitacao)
     OR NOT (OLD.id_time_remetente <=> NEW.id_time_remetente)
     OR NOT (OLD.id_usuario_remetente <=> NEW.id_usuario_remetente)
     OR NOT (OLD.data_envio <=> NEW.data_envio)
     OR (OLD.data_entrega IS NOT NULL AND NOT (OLD.data_entrega <=> NEW.data_entrega))
     OR (OLD.data_leitura IS NOT NULL AND NOT (OLD.data_leitura <=> NEW.data_leitura)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Mensagens são imutáveis; apenas a entrega e a leitura podem ser registradas.';
  END IF;
END$$

-- -----------------------------------------------------------------------------
-- Gatilhos: partidas
-- -----------------------------------------------------------------------------

CREATE TRIGGER gat_partidas_antes_inserir
BEFORE INSERT ON partidas FOR EACH ROW
BEGIN
  IF NEW.status <> 'confirmada' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Uma partida nova deve começar confirmada.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM solicitacoes_confronto
                 WHERE id_solicitacao = NEW.id_solicitacao AND status = 'confirmada') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A partida exige uma solicitação confirmada pelas duas equipes.';
  END IF;
  -- Duração combinada: cópia do anúncio (editar o anúncio depois não muda a partida).
  IF NEW.duracao_minutos IS NULL THEN
    SET NEW.duracao_minutos = (SELECT duracao_minutos FROM anuncios_partidas WHERE id_anuncio = NEW.id_anuncio);
  END IF;
  -- Estabelecimento do Google: cópia do anúncio, como o nome e o endereço.
  IF NEW.google_place_id IS NULL THEN
    SET NEW.google_place_id = (SELECT google_place_id FROM anuncios_partidas WHERE id_anuncio = NEW.id_anuncio),
        NEW.cep = (SELECT cep FROM anuncios_partidas WHERE id_anuncio = NEW.id_anuncio),
        NEW.data_local_google = (SELECT data_local_google FROM anuncios_partidas WHERE id_anuncio = NEW.id_anuncio);
  END IF;
END$$

CREATE TRIGGER gat_partidas_antes_atualizar
BEFORE UPDATE ON partidas FOR EACH ROW
BEGIN
  IF NEW.status <> OLD.status AND NOT (OLD.status = 'confirmada' AND NEW.status IN ('realizada', 'cancelada')) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Transição de status da partida não permitida.';
  END IF;
  -- Dados combinados são imutáveis. Das coordenadas, só a retenção (apagar).
  IF NOT (OLD.id_solicitacao <=> NEW.id_solicitacao) OR NOT (OLD.id_anuncio <=> NEW.id_anuncio)
     OR NOT (OLD.id_time_anunciante <=> NEW.id_time_anunciante)
     OR NOT (OLD.id_time_adversario <=> NEW.id_time_adversario)
     OR NOT (OLD.id_modalidade <=> NEW.id_modalidade)
     OR NOT (OLD.quantidade_jogadores <=> NEW.quantidade_jogadores)
     OR NOT (OLD.data_hora_inicio <=> NEW.data_hora_inicio)
     OR NOT (OLD.duracao_minutos <=> NEW.duracao_minutos)
     OR NOT (OLD.nome_local <=> NEW.nome_local) OR NOT (OLD.endereco <=> NEW.endereco)
     OR NOT (OLD.cidade <=> NEW.cidade) OR NOT (OLD.sigla_estado <=> NEW.sigla_estado)
     OR NOT (OLD.cep <=> NEW.cep) OR NOT (OLD.google_place_id <=> NEW.google_place_id)
     OR NOT (OLD.data_local_google <=> NEW.data_local_google)
     OR (NEW.latitude IS NOT NULL AND NOT (OLD.latitude <=> NEW.latitude))
     OR (NEW.longitude IS NOT NULL AND NOT (OLD.longitude <=> NEW.longitude))
     OR NOT (OLD.valor_aluguel_por_time <=> NEW.valor_aluguel_por_time) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Os dados combinados da partida não podem ser alterados.';
  END IF;
  -- Histórico dos times: gravado uma vez, no encerramento.
  IF (OLD.nome_time_anunciante IS NOT NULL AND NOT (OLD.nome_time_anunciante <=> NEW.nome_time_anunciante))
     OR (OLD.nome_time_adversario IS NOT NULL AND NOT (OLD.nome_time_adversario <=> NEW.nome_time_adversario))
     OR (OLD.nome_time_anunciante IS NOT NULL AND (NOT (OLD.sigla_time_anunciante <=> NEW.sigla_time_anunciante)
                                                OR NOT (OLD.url_escudo_anunciante <=> NEW.url_escudo_anunciante)))
     OR (OLD.nome_time_adversario IS NOT NULL AND (NOT (OLD.sigla_time_adversario <=> NEW.sigla_time_adversario)
                                                OR NOT (OLD.url_escudo_adversario <=> NEW.url_escudo_adversario))) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O histórico da partida não pode ser alterado.';
  END IF;
  IF OLD.status = 'cancelada' AND (
       NOT (OLD.gols_anunciante <=> NEW.gols_anunciante) OR NOT (OLD.gols_adversario <=> NEW.gols_adversario)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Partida cancelada não recebe placar.';
  END IF;
END$$

-- -----------------------------------------------------------------------------
-- Gatilhos: avaliações e notas (imutáveis)
-- -----------------------------------------------------------------------------

CREATE TRIGGER gat_avaliacoes_antes_inserir
BEFORE INSERT ON avaliacoes FOR EACH ROW
BEGIN
  IF NOT EXISTS (
       SELECT 1 FROM partidas p
       WHERE p.id_partida = NEW.id_partida AND p.status = 'realizada'
         AND ((p.id_time_anunciante = NEW.id_time_avaliador AND p.id_time_adversario = NEW.id_time_avaliado)
           OR (p.id_time_adversario = NEW.id_time_avaliador AND p.id_time_anunciante = NEW.id_time_avaliado))) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A avaliação exige uma partida realizada entre os dois times.';
  END IF;
  IF NEW.nota IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A avaliação exige uma nota de 1 a 5.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM times t
                  WHERE t.id_time = NEW.id_time_avaliador AND t.id_capitao = NEW.id_usuario_avaliador) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Somente o capitão do time avaliador pode avaliar.';
  END IF;
END$$

CREATE TRIGGER gat_avaliacoes_antes_atualizar
BEFORE UPDATE ON avaliacoes FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Avaliações não podem ser alteradas.';
END$$

CREATE TRIGGER gat_notas_avaliacao_antes_inserir
BEFORE INSERT ON notas_avaliacao FOR EACH ROW
BEGIN
  IF NOT EXISTS (SELECT 1 FROM criterios_avaliacao WHERE id_criterio = NEW.id_criterio AND ativo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Critério de avaliação inativo ou inexistente.';
  END IF;
END$$

CREATE TRIGGER gat_notas_avaliacao_antes_atualizar
BEFORE UPDATE ON notas_avaliacao FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Notas de avaliação não podem ser alteradas.';
END$$

-- -----------------------------------------------------------------------------
-- Gatilhos: notificações
-- -----------------------------------------------------------------------------

CREATE TRIGGER gat_notificacoes_antes_atualizar
BEFORE UPDATE ON notificacoes FOR EACH ROW
BEGIN
  IF NOT (OLD.id_usuario_destinatario <=> NEW.id_usuario_destinatario) OR NOT (OLD.tipo <=> NEW.tipo)
     OR NOT (OLD.titulo <=> NEW.titulo) OR NOT (OLD.mensagem <=> NEW.mensagem)
     OR NOT (OLD.id_anuncio <=> NEW.id_anuncio) OR NOT (OLD.id_solicitacao <=> NEW.id_solicitacao)
     OR NOT (OLD.id_partida <=> NEW.id_partida) OR NOT (OLD.chave_evento <=> NEW.chave_evento)
     OR (OLD.data_leitura IS NOT NULL AND NOT (OLD.data_leitura <=> NEW.data_leitura)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Notificações são imutáveis; apenas a leitura pode ser registrada.';
  END IF;
END$$

-- Categoria desativada pelo destinatário: registra já lida (histórico, sem
-- contar no sino e sem push). Vale para as notificações da API e dos procedimentos.
CREATE TRIGGER gat_notificacoes_antes_inserir
BEFORE INSERT ON notificacoes FOR EACH ROW
BEGIN
  DECLARE v_categoria VARCHAR(10) DEFAULT CASE
    WHEN NEW.tipo IN ('solicitacao_recebida', 'solicitacao_enviada', 'solicitacao_recusada', 'solicitacao_encerrada')
      THEN 'desafios'
    WHEN NEW.tipo IN ('partida_confirmada', 'partida_cancelada', 'avaliacao_pendente', 'anuncio_expirando')
      THEN 'jogos'
    WHEN NEW.tipo = 'mensagem_recebida' THEN 'chat'
    WHEN NEW.tipo = 'lembrete_partida' THEN 'lembretes'
    ELSE NULL
  END;
  IF v_categoria IS NOT NULL AND NEW.data_leitura IS NULL AND EXISTS (
      SELECT 1 FROM preferencias_notificacoes p
       WHERE p.id_usuario = NEW.id_usuario_destinatario
         AND ((v_categoria = 'desafios' AND p.desafios = 0) OR (v_categoria = 'jogos' AND p.jogos = 0)
           OR (v_categoria = 'chat' AND p.chat = 0) OR (v_categoria = 'lembretes' AND p.lembretes = 0))) THEN
    SET NEW.data_leitura = NEW.data_criacao;
  END IF;
END$$

-- Toda notificação nova ainda não lida entra na fila de push, na mesma
-- transação que a criou. As já lidas (registro de uma ação da própria pessoa)
-- não geram push.
CREATE TRIGGER gat_notificacoes_depois_inserir
AFTER INSERT ON notificacoes FOR EACH ROW
BEGIN
  IF NEW.data_leitura IS NULL THEN
    INSERT INTO envios_push (id_envio, id_notificacao, proxima_tentativa, data_criacao)
    VALUES (UUID(), NEW.id_notificacao, NEW.data_criacao, NEW.data_criacao);
  END IF;
END$$

-- =============================================================================
-- Funções
-- =============================================================================

-- Data e hora local de início ('AAAA-MM-DD HH:MM') de uma partida, a partir do
-- instante em UTC e da UF onde ela acontece — o horário que as pessoas
-- escolheram no anúncio. Mesmos fusos de backend/src/services/fuso.ts (o Brasil
-- não tem horário de verão desde 2019; o teste de integração confere os dois).
CREATE FUNCTION fn_inicio_local(
  p_inicio DATETIME(3),
  p_uf     CHAR(2) CHARACTER SET ascii COLLATE ascii_bin)
RETURNS CHAR(16) CHARACTER SET ascii
DETERMINISTIC NO SQL
RETURN DATE_FORMAT(
  DATE_SUB(p_inicio, INTERVAL CASE
    WHEN p_uf = 'AC' THEN 5
    WHEN p_uf IN ('AM', 'MS', 'MT', 'RO', 'RR') THEN 4
    ELSE 3
  END HOUR),
  '%Y-%m-%d %H:%i')$$

-- Data e hora local para os textos das notificações: '26/11 às 21h' ou
-- '26/11 às 21h30'. Mesmo formato de textoQuando() em backend/src/services/fuso.ts.
CREATE FUNCTION fn_quando_texto(
  p_inicio DATETIME(3),
  p_uf     CHAR(2) CHARACTER SET ascii COLLATE ascii_bin)
RETURNS VARCHAR(20) CHARACTER SET utf8mb4
DETERMINISTIC NO SQL
BEGIN
  -- utf8mb4: o texto final tem acento (' às ').
  DECLARE v_local VARCHAR(16) CHARACTER SET utf8mb4 DEFAULT fn_inicio_local(p_inicio, p_uf);
  RETURN CONCAT(SUBSTRING(v_local, 9, 2), '/', SUBSTRING(v_local, 6, 2), ' às ',
                SUBSTRING(v_local, 12, 2), 'h',
                IF(SUBSTRING(v_local, 15, 2) = '00', '', SUBSTRING(v_local, 15, 2)));
END$$

-- =============================================================================
-- Procedimentos transacionais
-- =============================================================================

-- Confirma a concordância de um dos times. Quando os dois lados confirmam, na
-- mesma transação: confirma a solicitação, cria a partida (cópia dos dados do
-- anúncio), deixa o anúncio indisponível (encerrado), encerra as demais
-- solicitações pendentes e notifica os capitães afetados e os envolvidos.
--
-- Mesmo dia e horário (23/11/2026): o time desafiante não joga duas partidas ao
-- mesmo tempo. Na mesma transação, as OUTRAS solicitações pendentes dele para
-- jogos com a mesma data e hora local de início (fn_inicio_local) são
-- encerradas — nunca a aceita, nunca as de outros times, nunca apagadas — e só
-- o capitão desafiante (o time que teve as solicitações encerradas) é avisado.
--
-- Notificações (25/11/2026), todas na mesma transação e com chave_evento (uma
-- por evento e destinatário): "Desafio aceito!" ao desafiante, com adversário,
-- data, hora, local e a liberação do chat (não há aviso separado de chat);
-- "Partida confirmada" ao anunciante, já lida (foi ele quem aceitou);
-- "Solicitação encerrada" aos outros desafiantes do anúncio e "Solicitação
-- encerrada por conflito de horário" ao desafiante, uma por solicitação.
--
-- Concorrência: 1º o time desafiante é bloqueado (FOR UPDATE), serializando os
-- aceites de desafios do mesmo time — de dois aceites simultâneos para o mesmo
-- horário, o segundo encontra a sua solicitação já encerrada e é recusado — e
-- impedindo que ele crie solicitação nova até o fim (a FK de
-- solicitacoes_confronto lê o time com bloqueio compartilhado). 2º o anúncio,
-- serializando as confirmações do mesmo anúncio; 3º a solicitação. Os índices
-- únicos un_solicitacoes_confronto_confirmada e un_partidas_anuncio impedem uma
-- segunda confirmação mesmo que alguém altere as tabelas sem este procedimento.
-- Qualquer erro desfaz tudo (ROLLBACK no tratador de exceções).
--
-- Retorna uma linha: id_solicitacao, status, data_confirmacao_anunciante,
-- data_confirmacao_solicitante, id_partida (NULL se ainda falta um lado).
CREATE PROCEDURE proc_confirmar_solicitacao(
  IN p_id_solicitacao CHAR(36) CHARACTER SET ascii COLLATE ascii_bin,
  IN p_id_usuario     CHAR(36) CHARACTER SET ascii COLLATE ascii_bin)
BEGIN
  DECLARE v_id_anuncio CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_anunciante CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_solicitante CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_status_solicitacao VARCHAR(20);
  DECLARE v_status_anuncio VARCHAR(20);
  DECLARE v_inicio DATETIME(3);
  DECLARE v_uf CHAR(2) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_inicio_local CHAR(16) CHARACTER SET ascii;
  DECLARE v_mesmo_horario JSON DEFAULT NULL;
  DECLARE v_motivo_horario VARCHAR(255)
    DEFAULT 'O time desafiante já tem partida confirmada neste dia e horário.';
  DECLARE v_exclusao DATETIME(3);
  DECLARE v_conf_anunciante DATETIME(3);
  DECLARE v_conf_solicitante DATETIME(3);
  DECLARE v_nome_anunciante VARCHAR(120);
  DECLARE v_nome_solicitante VARCHAR(120);
  DECLARE v_capitao_anunciante CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_capitao_solicitante CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_id_partida CHAR(36) CHARACTER SET ascii COLLATE ascii_bin DEFAULT NULL;
  DECLARE v_agora DATETIME(3) DEFAULT UTC_TIMESTAMP(3);
  DECLARE v_quando VARCHAR(20);
  DECLARE v_local VARCHAR(200);

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  -- id_anuncio e o time desafiante são imutáveis: lidos antes da transação,
  -- para que a fotografia de leitura dela só comece depois dos bloqueios.
  SELECT id_anuncio, id_time_solicitante INTO v_id_anuncio, v_solicitante
    FROM solicitacoes_confronto WHERE id_solicitacao = p_id_solicitacao;
  IF v_id_anuncio IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solicitação não encontrada.';
  END IF;

  START TRANSACTION;

  -- 1º bloqueio: time desafiante (ordem fixa time -> anúncio -> solicitações).
  SELECT id_time INTO v_solicitante
    FROM times WHERE id_time = v_solicitante
    FOR UPDATE;

  -- 2º bloqueio: anúncio.
  SELECT status, data_hora_inicio, sigla_estado, data_exclusao,
         COALESCE(NULLIF(TRIM(nome_local), ''), cidade)
    INTO v_status_anuncio, v_inicio, v_uf, v_exclusao, v_local
    FROM anuncios_partidas WHERE id_anuncio = v_id_anuncio
    FOR UPDATE;

  -- 3º bloqueio: a solicitação, relida após obter os bloqueios anteriores.
  SELECT s.status, s.id_time_anunciante, s.id_time_solicitante,
         s.data_confirmacao_anunciante, s.data_confirmacao_solicitante
    INTO v_status_solicitacao, v_anunciante, v_solicitante, v_conf_anunciante, v_conf_solicitante
    FROM solicitacoes_confronto s WHERE s.id_solicitacao = p_id_solicitacao
    FOR UPDATE;

  IF v_status_solicitacao <> 'pendente' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Esta solicitação não está mais em aberto.';
  END IF;
  IF v_status_anuncio <> 'ativo' OR v_exclusao IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O anúncio não está mais disponível para confirmação.';
  END IF;
  IF v_inicio <= v_agora THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A data da partida já passou.';
  END IF;

  SELECT t.nome, t.id_capitao INTO v_nome_anunciante, v_capitao_anunciante
    FROM times t WHERE t.id_time = v_anunciante;
  SELECT t.nome, t.id_capitao INTO v_nome_solicitante, v_capitao_solicitante
    FROM times t WHERE t.id_time = v_solicitante;

  IF NOT EXISTS (SELECT 1 FROM usuarios WHERE id_usuario = p_id_usuario AND status_conta = 'ativa') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Conta do usuário inativa ou inexistente.';
  END IF;

  -- Registra o lado do usuário (idempotente: repetir não altera a data).
  IF p_id_usuario = v_capitao_anunciante THEN
    SET v_conf_anunciante = COALESCE(v_conf_anunciante, v_agora);
  ELSEIF p_id_usuario = v_capitao_solicitante THEN
    SET v_conf_solicitante = COALESCE(v_conf_solicitante, v_agora);
  ELSE
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Somente os capitães dos dois times podem confirmar a partida.';
  END IF;

  UPDATE solicitacoes_confronto
     SET data_confirmacao_anunciante = v_conf_anunciante,
         data_confirmacao_solicitante = v_conf_solicitante
   WHERE id_solicitacao = p_id_solicitacao;

  IF v_conf_anunciante IS NOT NULL AND v_conf_solicitante IS NOT NULL THEN
    -- a) solicitação confirmada
    UPDATE solicitacoes_confronto
       SET status = 'confirmada', data_resposta = v_agora
     WHERE id_solicitacao = p_id_solicitacao;

    -- b) partida com cópia dos dados combinados
    SET v_id_partida = UUID();
    INSERT INTO partidas (
      id_partida, id_solicitacao, id_anuncio, id_time_anunciante, id_time_adversario,
      id_modalidade, quantidade_jogadores, data_hora_inicio, nome_local, endereco,
      cidade, sigla_estado, latitude, longitude, valor_aluguel_por_time, data_criacao)
    SELECT v_id_partida, p_id_solicitacao, a.id_anuncio, a.id_time, v_solicitante,
           a.id_modalidade, a.quantidade_jogadores, a.data_hora_inicio, a.nome_local, a.endereco,
           a.cidade, a.sigla_estado, a.latitude, a.longitude, a.valor_aluguel_por_time, v_agora
      FROM anuncios_partidas a WHERE a.id_anuncio = v_id_anuncio;

    -- c) anúncio indisponível
    UPDATE anuncios_partidas SET status = 'encerrado' WHERE id_anuncio = v_id_anuncio;

    SET v_quando = fn_quando_texto(v_inicio, v_uf);

    -- d) alerta aos capitães cujas solicitações serão encerradas
    INSERT INTO notificacoes (id_notificacao, id_usuario_destinatario, tipo, titulo, mensagem,
                              id_solicitacao, chave_evento, data_criacao)
    SELECT UUID(), t.id_capitao, 'solicitacao_encerrada',
           'Solicitação encerrada',
           LEFT(CONCAT('Sua solicitação para jogar contra o time ', v_nome_anunciante,
                       ' foi encerrada: o jogo de ', v_quando, ' foi confirmado com outro time.'), 500),
           s.id_solicitacao, CONCAT('solicitacao_encerrada:', s.id_solicitacao), v_agora
      FROM solicitacoes_confronto s
      JOIN times t ON t.id_time = s.id_time_solicitante
     WHERE s.id_anuncio = v_id_anuncio AND s.status = 'pendente'
       AND s.id_solicitacao <> p_id_solicitacao;

    -- e) encerramento automático das demais solicitações
    UPDATE solicitacoes_confronto
       SET status = 'encerrada', data_resposta = v_agora,
           motivo_encerramento = 'Partida confirmada com outro time.'
     WHERE id_anuncio = v_id_anuncio AND status = 'pendente'
       AND id_solicitacao <> p_id_solicitacao;

    -- e2) mesmo dia e horário: as outras solicitações PENDENTES do time
    --     desafiante para jogos com a mesma data e hora local de início.
    --     Leitura sem bloqueio dos anúncios (evita impasse com quem confirma
    --     aqueles anúncios); o time está bloqueado desde o início, então nenhuma
    --     solicitação nova dele aparece até o COMMIT. O UPDATE relê o status
    --     atual com bloqueio: só encerra o que ainda está pendente.
    SET v_inicio_local = fn_inicio_local(v_inicio, v_uf);
    SELECT JSON_ARRAYAGG(s.id_solicitacao) INTO v_mesmo_horario
      FROM solicitacoes_confronto s
      JOIN anuncios_partidas a ON a.id_anuncio = s.id_anuncio
     WHERE s.id_time_solicitante = v_solicitante AND s.status = 'pendente'
       AND s.id_solicitacao <> p_id_solicitacao AND s.id_anuncio <> v_id_anuncio
       AND fn_inicio_local(a.data_hora_inicio, a.sigla_estado) = v_inicio_local;

    IF v_mesmo_horario IS NOT NULL THEN
      UPDATE solicitacoes_confronto
         SET status = 'encerrada', data_resposta = v_agora,
             motivo_encerramento = v_motivo_horario
       WHERE id_time_solicitante = v_solicitante AND status = 'pendente'
         AND id_solicitacao <> p_id_solicitacao
         AND id_solicitacao MEMBER OF (v_mesmo_horario);

      -- Aviso só ao time que teve as solicitações encerradas (uma por
      -- solicitação efetivamente encerrada agora).
      INSERT INTO notificacoes (id_notificacao, id_usuario_destinatario, tipo, titulo, mensagem,
                                id_solicitacao, chave_evento, data_criacao)
      SELECT UUID(), v_capitao_solicitante, 'solicitacao_encerrada',
             'Solicitação encerrada por conflito de horário',
             LEFT(CONCAT('Como seu desafio contra o time ', v_nome_anunciante, ' foi confirmado para ',
                         v_quando, ', sua solicitação para o jogo do time ', ta.nome,
                         ' nesse mesmo horário foi encerrada.'), 500),
             s.id_solicitacao, CONCAT('solicitacao_encerrada:', s.id_solicitacao), v_agora
        FROM solicitacoes_confronto s
        JOIN times ta ON ta.id_time = s.id_time_anunciante
       WHERE s.id_solicitacao MEMBER OF (v_mesmo_horario)
         AND s.status = 'encerrada' AND s.data_resposta = v_agora
         AND s.motivo_encerramento = v_motivo_horario;
    END IF;

    -- f) aviso aos dois capitães envolvidos. O texto já informa que o chat foi
    --    liberado (a conversa abre com a solicitação confirmada), sem aviso à
    --    parte. Quem deu o aceite recebe o seu já lido: registro no histórico,
    --    sem contar como novidade.
    INSERT INTO notificacoes (id_notificacao, id_usuario_destinatario, tipo, titulo, mensagem,
                              id_partida, chave_evento, data_criacao, data_leitura)
    VALUES
      (UUID(), v_capitao_solicitante, 'partida_confirmada', 'Desafio aceito!',
       LEFT(CONCAT('Seu desafio foi aceito! O jogo contra o time ', v_nome_anunciante, ' será em ',
                   v_quando, ', em ', v_local, '. O chat com o outro capitão já está liberado.'), 500),
       v_id_partida, CONCAT('desafio_aceito:', p_id_solicitacao), v_agora,
       IF(p_id_usuario = v_capitao_solicitante, v_agora, NULL)),
      (UUID(), v_capitao_anunciante, 'partida_confirmada', 'Partida confirmada',
       LEFT(CONCAT('Você aceitou o desafio do time ', v_nome_solicitante, '. O jogo será em ',
                   v_quando, ', em ', v_local, '. O chat com o outro capitão já está liberado.'), 500),
       v_id_partida, CONCAT('desafio_aceito:', p_id_solicitacao), v_agora,
       IF(p_id_usuario = v_capitao_anunciante, v_agora, NULL));
  END IF;

  COMMIT;

  SELECT s.id_solicitacao, s.status, s.data_confirmacao_anunciante, s.data_confirmacao_solicitante,
         v_id_partida AS id_partida
    FROM solicitacoes_confronto s WHERE s.id_solicitacao = p_id_solicitacao;
END$$

-- Recusa pelo capitão anunciante. Notifica o capitão solicitante.
CREATE PROCEDURE proc_recusar_solicitacao(
  IN p_id_solicitacao CHAR(36) CHARACTER SET ascii COLLATE ascii_bin,
  IN p_id_usuario     CHAR(36) CHARACTER SET ascii COLLATE ascii_bin)
BEGIN
  DECLARE v_status VARCHAR(20);
  DECLARE v_capitao_anunciante CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_capitao_solicitante CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_nome_anunciante VARCHAR(120);
  DECLARE v_quando VARCHAR(20);
  DECLARE v_agora DATETIME(3) DEFAULT UTC_TIMESTAMP(3);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  START TRANSACTION;
  SELECT s.status, ta.id_capitao, ts.id_capitao, ta.nome,
         fn_quando_texto(a.data_hora_inicio, a.sigla_estado)
    INTO v_status, v_capitao_anunciante, v_capitao_solicitante, v_nome_anunciante, v_quando
    FROM solicitacoes_confronto s
    JOIN times ta ON ta.id_time = s.id_time_anunciante
    JOIN times ts ON ts.id_time = s.id_time_solicitante
    JOIN anuncios_partidas a ON a.id_anuncio = s.id_anuncio
   WHERE s.id_solicitacao = p_id_solicitacao
   FOR UPDATE OF s;

  IF v_status IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solicitação não encontrada.';
  END IF;
  IF NOT (p_id_usuario <=> v_capitao_anunciante) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Somente o capitão do time anunciante pode recusar.';
  END IF;
  IF v_status <> 'pendente' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Esta solicitação não está mais em aberto.';
  END IF;

  UPDATE solicitacoes_confronto SET status = 'recusada', data_resposta = v_agora
   WHERE id_solicitacao = p_id_solicitacao;
  INSERT INTO notificacoes (id_notificacao, id_usuario_destinatario, tipo, titulo, mensagem,
                            id_solicitacao, chave_evento, data_criacao)
  VALUES (UUID(), v_capitao_solicitante, 'solicitacao_recusada', 'Solicitação encerrada',
          LEFT(CONCAT('Sua solicitação para jogar contra o time ', v_nome_anunciante, ' em ',
                      v_quando, ' foi recusada.'), 500),
          p_id_solicitacao, CONCAT('solicitacao_encerrada:', p_id_solicitacao), v_agora);
  COMMIT;
END$$

-- Desistência pelo capitão solicitante.
CREATE PROCEDURE proc_cancelar_solicitacao(
  IN p_id_solicitacao CHAR(36) CHARACTER SET ascii COLLATE ascii_bin,
  IN p_id_usuario     CHAR(36) CHARACTER SET ascii COLLATE ascii_bin)
BEGIN
  DECLARE v_status VARCHAR(20);
  DECLARE v_capitao_solicitante CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  START TRANSACTION;
  SELECT s.status, t.id_capitao INTO v_status, v_capitao_solicitante
    FROM solicitacoes_confronto s JOIN times t ON t.id_time = s.id_time_solicitante
   WHERE s.id_solicitacao = p_id_solicitacao
   FOR UPDATE OF s;

  IF v_status IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solicitação não encontrada.';
  END IF;
  IF NOT (p_id_usuario <=> v_capitao_solicitante) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Somente o capitão do time solicitante pode cancelar.';
  END IF;
  IF v_status <> 'pendente' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Esta solicitação não está mais em aberto.';
  END IF;

  UPDATE solicitacoes_confronto SET status = 'cancelada', data_resposta = UTC_TIMESTAMP(3)
   WHERE id_solicitacao = p_id_solicitacao;
  COMMIT;
END$$

-- Cancelamento de partida confirmada por um dos capitães. O anúncio permanece
-- encerrado (decisão aprovada). Notifica os dois capitães: o do outro time
-- ("Jogo cancelado", com data, hora e motivo) e quem cancelou (registro no
-- histórico, já lido).
CREATE PROCEDURE proc_cancelar_partida(
  IN p_id_partida      CHAR(36) CHARACTER SET ascii COLLATE ascii_bin,
  IN p_id_usuario      CHAR(36) CHARACTER SET ascii COLLATE ascii_bin,
  IN p_motivo          VARCHAR(500),
  IN p_reabrir_anuncio BOOLEAN)
BEGIN
  DECLARE v_id_anuncio CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_status VARCHAR(20);
  DECLARE v_inicio DATETIME(3);
  DECLARE v_time_anunciante CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_time_adversario CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_capitao_anunciante CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_capitao_adversario CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_nome_anunciante VARCHAR(120);
  DECLARE v_nome_adversario VARCHAR(120);
  DECLARE v_time_cancelou CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_avisar CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_nome_cancelou VARCHAR(120);
  DECLARE v_nome_outro VARCHAR(120);
  DECLARE v_quando VARCHAR(20);
  DECLARE v_motivo VARCHAR(500);
  DECLARE v_status_anuncio VARCHAR(20);
  DECLARE v_inicio_anuncio DATETIME(3);
  DECLARE v_exclusao DATETIME(3);
  DECLARE v_reabrir BOOLEAN DEFAULT FALSE;
  DECLARE v_situacao_anuncio VARCHAR(160) DEFAULT '';
  DECLARE v_agora DATETIME(3) DEFAULT UTC_TIMESTAMP(3);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  -- O anúncio da partida é imutável: lido antes da transação, para bloquear
  -- na mesma ordem do aceite (anúncio -> partida) e evitar impasse.
  SELECT id_anuncio INTO v_id_anuncio FROM partidas WHERE id_partida = p_id_partida;
  IF v_id_anuncio IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Partida não encontrada.';
  END IF;

  START TRANSACTION;
  SELECT status, data_hora_inicio, data_exclusao
    INTO v_status_anuncio, v_inicio_anuncio, v_exclusao
    FROM anuncios_partidas WHERE id_anuncio = v_id_anuncio
    FOR UPDATE;

  SELECT p.status, p.data_hora_inicio, p.id_time_anunciante, p.id_time_adversario,
         ta.id_capitao, tv.id_capitao, ta.nome, tv.nome,
         fn_quando_texto(p.data_hora_inicio, p.sigla_estado)
    INTO v_status, v_inicio, v_time_anunciante, v_time_adversario,
         v_capitao_anunciante, v_capitao_adversario, v_nome_anunciante, v_nome_adversario,
         v_quando
    FROM partidas p
    JOIN times ta ON ta.id_time = p.id_time_anunciante
    JOIN times tv ON tv.id_time = p.id_time_adversario
   WHERE p.id_partida = p_id_partida
   FOR UPDATE OF p;

  -- Cancelar duas vezes: a segunda encontra a partida já cancelada e não muda nada.
  IF v_status <> 'confirmada' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Somente partidas confirmadas podem ser canceladas.';
  END IF;
  IF p_id_usuario = v_capitao_anunciante THEN
    SET v_time_cancelou = v_time_anunciante, v_avisar = v_capitao_adversario,
        v_nome_cancelou = v_nome_anunciante, v_nome_outro = v_nome_adversario;
  ELSEIF p_id_usuario = v_capitao_adversario THEN
    SET v_time_cancelou = v_time_adversario, v_avisar = v_capitao_anunciante,
        v_nome_cancelou = v_nome_adversario, v_nome_outro = v_nome_anunciante;
  ELSE
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Somente os capitães dos dois times podem cancelar a partida.';
  END IF;

  SET v_motivo = NULLIF(TRIM(p_motivo), '');
  UPDATE partidas
     SET status = 'cancelada', id_time_cancelou = v_time_cancelou,
         motivo_cancelamento = v_motivo, data_cancelamento = v_agora
   WHERE id_partida = p_id_partida;

  -- Reabre o anúncio: ainda antes do início, não excluído, encerrado por esta
  -- partida (sem outra ativa) e sem o capitão do anúncio ter decidido não reabrir.
  -- Só o capitão do anúncio decide; quem desafiou não fecha o anúncio do outro.
  SET v_reabrir = v_status_anuncio = 'encerrado' AND v_exclusao IS NULL
      AND v_inicio_anuncio > v_agora
      AND NOT (p_id_usuario = v_capitao_anunciante AND NOT COALESCE(p_reabrir_anuncio, TRUE))
      AND NOT EXISTS (SELECT 1 FROM partidas WHERE id_anuncio = v_id_anuncio
                        AND status IN ('confirmada', 'realizada'));
  IF v_reabrir THEN
    UPDATE anuncios_partidas SET status = 'ativo' WHERE id_anuncio = v_id_anuncio;
    SET v_situacao_anuncio = ' O anúncio voltou a receber desafios de outros times.';
  ELSE
    SET v_situacao_anuncio = ' O anúncio não recebe novos desafios.';
  END IF;

  -- Aviso aos dois capitães (o de quem cancelou já lido). O capitão do anúncio
  -- fica sabendo se ele foi reaberto; nenhum outro time é avisado.
  INSERT INTO notificacoes (id_notificacao, id_usuario_destinatario, tipo, titulo, mensagem,
                            id_partida, chave_evento, data_criacao, data_leitura)
  VALUES
    (UUID(), v_avisar, 'partida_cancelada', 'Jogo cancelado',
     LEFT(CONCAT('O jogo contra o time ', v_nome_cancelou, ', previsto para ', v_quando,
                 ', foi cancelado.',
                 -- Ponto entre o motivo e a frase sobre o anúncio, se faltar.
                 IF(v_motivo IS NULL, '', CONCAT(' Motivo: ', v_motivo,
                    IF(v_avisar = v_capitao_anunciante AND v_motivo NOT REGEXP '[.!?]$', '.', ''))),
                 IF(v_avisar = v_capitao_anunciante, v_situacao_anuncio, '')), 500),
     p_id_partida, CONCAT('partida_cancelada:', p_id_partida), v_agora, NULL),
    (UUID(), p_id_usuario, 'partida_cancelada', 'Jogo cancelado',
     LEFT(CONCAT('Você cancelou o jogo contra o time ', v_nome_outro, ', previsto para ', v_quando,
                 '. O outro capitão foi avisado.',
                 IF(p_id_usuario = v_capitao_anunciante, v_situacao_anuncio, '')), 500),
     p_id_partida, CONCAT('partida_cancelada:', p_id_partida), v_agora, v_agora);
  COMMIT;

  SELECT v_reabrir AS anuncio_reaberto;
END$$

-- Exclusão lógica de anúncio pelo capitão dono. Solicitações pendentes são
-- encerradas e os capitães solicitantes notificados.
CREATE PROCEDURE proc_excluir_anuncio(
  IN p_id_anuncio CHAR(36) CHARACTER SET ascii COLLATE ascii_bin,
  IN p_id_usuario CHAR(36) CHARACTER SET ascii COLLATE ascii_bin)
BEGIN
  DECLARE v_status VARCHAR(20);
  DECLARE v_exclusao DATETIME(3);
  DECLARE v_capitao CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_nome_time VARCHAR(120);
  DECLARE v_quando VARCHAR(20);
  DECLARE v_agora DATETIME(3) DEFAULT UTC_TIMESTAMP(3);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  START TRANSACTION;
  SELECT a.status, a.data_exclusao, t.id_capitao, t.nome,
         fn_quando_texto(a.data_hora_inicio, a.sigla_estado)
    INTO v_status, v_exclusao, v_capitao, v_nome_time, v_quando
    FROM anuncios_partidas a JOIN times t ON t.id_time = a.id_time
   WHERE a.id_anuncio = p_id_anuncio
   FOR UPDATE OF a;

  IF v_status IS NULL OR v_exclusao IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Anúncio não encontrado.';
  END IF;
  IF NOT (p_id_usuario <=> v_capitao) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Somente o capitão do time pode excluir o anúncio.';
  END IF;
  IF EXISTS (SELECT 1 FROM partidas WHERE id_anuncio = p_id_anuncio
               AND status IN ('confirmada', 'realizada')) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Anúncio com partida confirmada não pode ser excluído.';
  END IF;

  INSERT INTO notificacoes (id_notificacao, id_usuario_destinatario, tipo, titulo, mensagem,
                            id_solicitacao, chave_evento, data_criacao)
  SELECT UUID(), t.id_capitao, 'solicitacao_encerrada', 'Solicitação encerrada',
         LEFT(CONCAT('Sua solicitação para jogar contra o time ', v_nome_time,
                     ' foi encerrada: o anúncio do jogo de ', v_quando, ' foi removido.'), 500),
         s.id_solicitacao, CONCAT('solicitacao_encerrada:', s.id_solicitacao), v_agora
    FROM solicitacoes_confronto s JOIN times t ON t.id_time = s.id_time_solicitante
   WHERE s.id_anuncio = p_id_anuncio AND s.status = 'pendente';
  UPDATE solicitacoes_confronto
     SET status = 'encerrada', data_resposta = v_agora, motivo_encerramento = 'Anúncio removido pelo time.'
   WHERE id_anuncio = p_id_anuncio AND status = 'pendente';
  UPDATE anuncios_partidas SET data_exclusao = v_agora WHERE id_anuncio = p_id_anuncio;
  COMMIT;
END$$

-- Rotina agendada: anúncios ativos/pausados com data vencida passam a expirado
-- e suas solicitações pendentes são encerradas (com notificação).
-- Retorna a quantidade de anúncios expirados.
CREATE PROCEDURE proc_expirar_anuncios()
BEGIN
  DECLARE v_agora DATETIME(3) DEFAULT UTC_TIMESTAMP(3);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  START TRANSACTION;
  CREATE TEMPORARY TABLE IF NOT EXISTS tmp_anuncios_expirados (
    id_anuncio CHAR(36) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY
  ) ENGINE = InnoDB;
  DELETE FROM tmp_anuncios_expirados;

  INSERT INTO tmp_anuncios_expirados (id_anuncio)
  SELECT id_anuncio FROM anuncios_partidas
   WHERE status IN ('ativo', 'pausado') AND data_exclusao IS NULL AND data_hora_inicio <= v_agora
   FOR UPDATE;

  INSERT INTO notificacoes (id_notificacao, id_usuario_destinatario, tipo, titulo, mensagem,
                            id_solicitacao, chave_evento, data_criacao)
  SELECT UUID(), t.id_capitao, 'solicitacao_encerrada', 'Solicitação encerrada',
         LEFT(CONCAT('Sua solicitação para jogar contra o time ', ta.nome, ' foi encerrada: o jogo de ',
                     fn_quando_texto(a.data_hora_inicio, a.sigla_estado),
                     ' expirou sem partida confirmada.'), 500),
         s.id_solicitacao, CONCAT('solicitacao_encerrada:', s.id_solicitacao), v_agora
    FROM solicitacoes_confronto s
    JOIN tmp_anuncios_expirados x ON x.id_anuncio = s.id_anuncio
    JOIN anuncios_partidas a ON a.id_anuncio = s.id_anuncio
    JOIN times t ON t.id_time = s.id_time_solicitante
    JOIN times ta ON ta.id_time = a.id_time
   WHERE s.status = 'pendente';

  UPDATE solicitacoes_confronto s
    JOIN tmp_anuncios_expirados x ON x.id_anuncio = s.id_anuncio
     SET s.status = 'encerrada', s.data_resposta = v_agora, s.motivo_encerramento = 'Anúncio expirado.'
   WHERE s.status = 'pendente';

  UPDATE anuncios_partidas a
    JOIN tmp_anuncios_expirados x ON x.id_anuncio = a.id_anuncio
     SET a.status = 'expirado';

  SELECT COUNT(*) AS anuncios_expirados FROM tmp_anuncios_expirados;
  DROP TEMPORARY TABLE tmp_anuncios_expirados;
  COMMIT;
END$$

-- Rotina agendada: partidas confirmadas cujo início passou há p_horas viram
-- realizadas; os dois capitães recebem o convite para avaliar.
-- Retorna a quantidade de partidas atualizadas.
CREATE PROCEDURE proc_concluir_partida(
  IN p_id_partida CHAR(36) CHARACTER SET ascii COLLATE ascii_bin,
  IN p_agora DATETIME(3),
  IN p_minutos_sem_duracao INT UNSIGNED,
  OUT p_concluida TINYINT)
BEGIN
  DECLARE v_agora DATETIME(3) DEFAULT COALESCE(p_agora, UTC_TIMESTAMP(3));
  DECLARE v_status VARCHAR(20);
  DECLARE v_fim DATETIME(3);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  SET p_concluida = 0;
  START TRANSACTION;
  -- Bloqueia só a partida (não o anúncio): cancelamento simultâneo espera aqui.
  SELECT p.status,
         p.data_hora_inicio + INTERVAL COALESCE(p.duracao_minutos, a.duracao_minutos, p_minutos_sem_duracao) MINUTE
    INTO v_status, v_fim
    FROM partidas p
    JOIN anuncios_partidas a ON a.id_anuncio = p.id_anuncio
   WHERE p.id_partida = p_id_partida
     FOR UPDATE OF p;

  IF v_status = 'confirmada' AND v_fim IS NOT NULL AND v_fim <= v_agora THEN
    UPDATE partidas p
      JOIN times ta ON ta.id_time = p.id_time_anunciante
      JOIN times tv ON tv.id_time = p.id_time_adversario
       SET p.status = 'realizada', p.data_realizacao = v_agora,
           p.nome_time_anunciante = ta.nome, p.sigla_time_anunciante = ta.sigla,
           p.url_escudo_anunciante = ta.url_escudo,
           p.nome_time_adversario = tv.nome, p.sigla_time_adversario = tv.sigla,
           p.url_escudo_adversario = tv.url_escudo
     WHERE p.id_partida = p_id_partida;

    -- Um aviso por capitão, com o nome do adversário dele.
    INSERT INTO notificacoes (id_notificacao, id_usuario_destinatario, tipo, titulo, mensagem,
                              id_partida, chave_evento, data_criacao)
    SELECT UUID(), eu.id_capitao, 'avaliacao_pendente', 'Partida concluída!',
           CONCAT('A partida contra o time ', outro.nome,
                  ' foi concluída. Avalie a equipe adversária e compartilhe sua experiência.'),
           p.id_partida, CONCAT('partida_concluida:', p.id_partida), UTC_TIMESTAMP(3)
      FROM partidas p
      JOIN times eu ON eu.id_time IN (p.id_time_anunciante, p.id_time_adversario)
      JOIN times outro ON outro.id_time IN (p.id_time_anunciante, p.id_time_adversario)
                      AND outro.id_time <> eu.id_time
     WHERE p.id_partida = p_id_partida;
    SET p_concluida = 1;
  END IF;
  COMMIT;
END$$

CREATE PROCEDURE proc_marcar_partidas_realizadas(IN p_horas_sem_duracao SMALLINT UNSIGNED)
BEGIN
  DECLARE v_minutos INT UNSIGNED DEFAULT COALESCE(p_horas_sem_duracao, 3) * 60;
  DECLARE v_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin;
  DECLARE v_concluida TINYINT;
  DECLARE v_total INT DEFAULT 0;

  CREATE TEMPORARY TABLE IF NOT EXISTS tmp_partidas_vencidas (
    id_partida CHAR(36) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY
  ) ENGINE = InnoDB;
  DELETE FROM tmp_partidas_vencidas;
  INSERT INTO tmp_partidas_vencidas (id_partida)
  SELECT p.id_partida
    FROM partidas p
    JOIN anuncios_partidas a ON a.id_anuncio = p.id_anuncio
   WHERE p.status = 'confirmada'
     AND p.data_hora_inicio + INTERVAL COALESCE(p.duracao_minutos, a.duracao_minutos, v_minutos) MINUTE
         <= UTC_TIMESTAMP(3);

  -- Uma transação por partida (proc_concluir_partida confere tudo de novo).
  SET v_id = (SELECT MIN(id_partida) FROM tmp_partidas_vencidas);
  WHILE v_id IS NOT NULL DO
    CALL proc_concluir_partida(v_id, UTC_TIMESTAMP(3), v_minutos, v_concluida);
    SET v_total = v_total + v_concluida;
    DELETE FROM tmp_partidas_vencidas WHERE id_partida = v_id;
    SET v_id = (SELECT MIN(id_partida) FROM tmp_partidas_vencidas);
  END WHILE;

  DROP TEMPORARY TABLE tmp_partidas_vencidas;
  SELECT v_total AS partidas_realizadas;
END$$

DELIMITER ;

-- -----------------------------------------------------------------------------
-- Evento opcional (DESATIVADO). A recomendação é a API agendar as rotinas.
-- Para usar o agendador do MySQL: SET GLOBAL event_scheduler = ON; e então
-- remova os comentários abaixo.
-- -----------------------------------------------------------------------------
-- DELIMITER $$
-- CREATE EVENT evento_rotinas_horarias
--   ON SCHEDULE EVERY 1 HOUR
--   DO BEGIN
--     CALL proc_expirar_anuncios();
--     CALL proc_marcar_partidas_realizadas(3);
--   END$$
-- DELIMITER ;
