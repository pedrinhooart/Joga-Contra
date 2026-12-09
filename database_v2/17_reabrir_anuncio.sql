-- =============================================================================
-- Joga Contra — banco joga_contra_v2 — MySQL 8.4 LTS
-- 17_reabrir_anuncio.sql (09/12/2026): partida cancelada reabre o anúncio.
--
-- Conceitos (cada um com o seu status, sem misturar):
--   anúncio      ativo | pausado | encerrado | expirado (+ data_exclusao)
--                'encerrado' = não aceita desafios porque teve partida confirmada.
--   solicitação  pendente | confirmada | recusada | cancelada | encerrada
--                'confirmada' = o desafio foi aceito (fato histórico: continua
--                confirmada mesmo que a partida seja cancelada depois).
--   partida      confirmada | realizada | cancelada
--
-- Regra nova: cancelar uma partida confirmada ANTES do início reabre o anúncio
-- (volta a 'ativo' e aceita desafios de outros times), se ele não foi excluído
-- e não há outra partida ativa dele. Não reabre se o horário já passou ou se
-- o capitão do anúncio, ao cancelar, decidir não reabrir. As solicitações
-- encerradas no aceite continuam encerradas (histórico; não "ressuscitam").
--
--   partidas.chave_ativa + un_partidas_anuncio_ativa
--       substitui un_partidas_anuncio: um anúncio pode ter várias partidas na
--       vida (as canceladas ficam no histórico), mas no máximo UMA ativa
--       (confirmada ou realizada). É a barreira final contra concorrência.
--   un_solicitacoes_confronto_confirmada (removido)
--       exigia uma única solicitação confirmada por anúncio para sempre. A
--       garantia "uma partida ativa por anúncio" passa para o índice acima (a
--       partida nasce na mesma transação em que a solicitação é confirmada).
--   gat_anuncios_partidas_antes_atualizar
--       permite encerrado -> ativo só sem partida ativa, sem exclusão e com o
--       início ainda no futuro; 'encerrado' exige partida ativa.
--   proc_cancelar_partida(partida, usuário, motivo, reabrir_anuncio)
--       bloqueia anúncio -> partida (mesma ordem do aceite), cancela, reabre o
--       anúncio quando permitido e avisa os dois capitães (o aviso diz se o
--       anúncio foi reaberto). Devolve anuncio_reaberto.
--   proc_excluir_anuncio
--       anúncio encerrado sem partida ativa (cancelada e não reaberta) pode
--       ser excluído; com partida ativa, continua proibido.
--
-- Não altera nem apaga dados. Anúncios de partidas canceladas antes desta
-- versão continuam como estão (não são reabertos automaticamente).
-- Para bancos criados antes desta versão; 01 e 02 já trazem o resultado.
-- =============================================================================

SET NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci;
SET time_zone = '+00:00';

-- 1) Uma partida ATIVA por anúncio (cria o índice novo antes de remover o
--    antigo: a FK de id_anuncio continua sempre com índice).
ALTER TABLE partidas
  ADD COLUMN chave_ativa TINYINT UNSIGNED
    GENERATED ALWAYS AS (IF(status IN ('confirmada', 'realizada'), 1, NULL)) VIRTUAL,
  ADD CONSTRAINT un_partidas_anuncio_ativa UNIQUE (id_anuncio, chave_ativa);
ALTER TABLE partidas DROP INDEX un_partidas_anuncio;

-- 2) Várias solicitações confirmadas na vida do anúncio (uma por partida).
ALTER TABLE solicitacoes_confronto DROP INDEX un_solicitacoes_confronto_confirmada;

DELIMITER $$

DROP TRIGGER IF EXISTS gat_anuncios_partidas_antes_atualizar$$
CREATE TRIGGER gat_anuncios_partidas_antes_atualizar
BEFORE UPDATE ON anuncios_partidas FOR EACH ROW
BEGIN
  DECLARE v_partida_ativa BOOLEAN DEFAULT FALSE;

  IF NEW.id_time <> OLD.id_time THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'O time dono do anúncio não pode ser alterado.';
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

  -- Conteúdo congelado enquanto encerrado/expirado.
  IF OLD.status IN ('encerrado', 'expirado') AND (
       NOT (OLD.data_hora_inicio <=> NEW.data_hora_inicio) OR NOT (OLD.nome_local <=> NEW.nome_local)
       OR NOT (OLD.endereco <=> NEW.endereco) OR NOT (OLD.cidade <=> NEW.cidade)
       OR NOT (OLD.sigla_estado <=> NEW.sigla_estado) OR NOT (OLD.id_modalidade <=> NEW.id_modalidade)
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

DROP PROCEDURE IF EXISTS proc_cancelar_partida$$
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

DROP PROCEDURE IF EXISTS proc_excluir_anuncio$$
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

DELIMITER ;
