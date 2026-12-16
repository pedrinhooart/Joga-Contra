-- =============================================================================
-- Joga Contra — banco joga_contra_v2 — MySQL 8.4 LTS
-- 19_encerramento_avaliacoes.sql (16/12/2026): encerramento automático pela
-- duração da partida e avaliação por estrelas entre as equipes.
--
-- Encerramento (partida confirmada -> realizada, exibida como "Concluído"):
--   fim previsto = data_hora_inicio + duração (UTC: a virada de dia, mês ou
--   ano é feita pelo próprio cálculo de data). A duração vem da partida
--   (copiada do anúncio na confirmação); nas partidas anteriores a esta
--   versão, do anúncio; sem duração em nenhum dos dois (anúncios antigos),
--   vale o prazo informado pela API (HORAS_PARTIDA_REALIZADA).
--
--   partidas.duracao_minutos
--       cópia da duração combinada (gatilho de inserção), imutável.
--   partidas.nome_time_* / sigla_time_* / url_escudo_*
--       registro do histórico: nome e escudo dos times no encerramento.
--       Editar o time depois não muda o histórico. Gravados uma vez.
--   proc_concluir_partida(partida, agora, minutos_sem_duracao, OUT concluida)
--       encerra UMA partida: bloqueia a linha, confere que ainda está
--       confirmada e que o fim previsto passou, marca realizada (data_realizacao
--       = momento do encerramento), grava o histórico dos times e avisa os dois
--       capitães ("Partida concluída!"), uma vez por destinatário
--       (chave_evento partida_concluida:<id>). Cancelada ou já concluída: nada
--       muda (idempotente; chamadas simultâneas esperam o bloqueio).
--   proc_marcar_partidas_realizadas(horas_sem_duracao)
--       mesma regra, para todas as partidas vencidas (uso manual ou EVENT do
--       MySQL). A API usa proc_concluir_partida a cada minuto.
--
-- Avaliação (uma por time e partida, só de partida realizada, imutável):
--   avaliacoes.nota                  nota geral de 1 a 5 estrelas.
--   avaliacoes.id_usuario_avaliador  capitão que enviou.
--       Os dois são obrigatórios nas avaliações novas (gatilho). Nas antigas
--       ficam NULL; a nota delas é a média dos critérios (notas_avaliacao).
--   vis_notas_avaliacoes   nota efetiva de cada avaliação.
--   vis_estatisticas_times média e total recebidos, só com avaliações que têm
--                          nota (sem avaliação: média NULL, nunca nota automática).
--
-- Não altera nem apaga dados: colunas novas são NULL nas linhas existentes.
-- Para bancos criados antes desta versão; 01, 02 e 04 já trazem o resultado.
-- =============================================================================

USE joga_contra_v2;

ALTER TABLE partidas
  ADD COLUMN duracao_minutos SMALLINT UNSIGNED NULL
    COMMENT 'Duração combinada (cópia do anúncio). NULL nas partidas anteriores à versão 19.'
    AFTER data_hora_inicio,
  ADD COLUMN nome_time_anunciante VARCHAR(120) NULL COMMENT 'Histórico: nome no encerramento.' AFTER data_realizacao,
  ADD COLUMN sigla_time_anunciante VARCHAR(4) NULL AFTER nome_time_anunciante,
  ADD COLUMN url_escudo_anunciante VARCHAR(500) NULL AFTER sigla_time_anunciante,
  ADD COLUMN nome_time_adversario VARCHAR(120) NULL COMMENT 'Histórico: nome no encerramento.' AFTER url_escudo_anunciante,
  ADD COLUMN sigla_time_adversario VARCHAR(4) NULL AFTER nome_time_adversario,
  ADD COLUMN url_escudo_adversario VARCHAR(500) NULL AFTER sigla_time_adversario,
  ADD CONSTRAINT vr_partidas_duracao CHECK (duracao_minutos IS NULL OR duracao_minutos BETWEEN 15 AND 600);

ALTER TABLE avaliacoes
  ADD COLUMN id_usuario_avaliador CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL
    COMMENT 'Capitão que avaliou. NULL só nas avaliações anteriores à versão 19.'
    AFTER id_time_avaliado,
  ADD COLUMN nota TINYINT UNSIGNED NULL
    COMMENT 'Nota geral, 1 a 5 estrelas. NULL só nas antigas (vale a média dos critérios).'
    AFTER id_usuario_avaliador,
  ADD CONSTRAINT ce_avaliacoes_usuario_avaliador FOREIGN KEY (id_usuario_avaliador) REFERENCES usuarios (id_usuario),
  ADD CONSTRAINT vr_avaliacoes_nota CHECK (nota IS NULL OR nota BETWEEN 1 AND 5);

DROP TRIGGER IF EXISTS gat_partidas_antes_inserir;
DROP TRIGGER IF EXISTS gat_partidas_antes_atualizar;
DROP TRIGGER IF EXISTS gat_avaliacoes_antes_inserir;
DROP PROCEDURE IF EXISTS proc_concluir_partida;
DROP PROCEDURE IF EXISTS proc_marcar_partidas_realizadas;

DELIMITER $$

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
END$$

CREATE TRIGGER gat_partidas_antes_atualizar
BEFORE UPDATE ON partidas FOR EACH ROW
BEGIN
  IF NEW.status <> OLD.status AND NOT (OLD.status = 'confirmada' AND NEW.status IN ('realizada', 'cancelada')) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Transição de status da partida não permitida.';
  END IF;
  -- Dados combinados são imutáveis.
  IF NOT (OLD.id_solicitacao <=> NEW.id_solicitacao) OR NOT (OLD.id_anuncio <=> NEW.id_anuncio)
     OR NOT (OLD.id_time_anunciante <=> NEW.id_time_anunciante)
     OR NOT (OLD.id_time_adversario <=> NEW.id_time_adversario)
     OR NOT (OLD.id_modalidade <=> NEW.id_modalidade)
     OR NOT (OLD.quantidade_jogadores <=> NEW.quantidade_jogadores)
     OR NOT (OLD.data_hora_inicio <=> NEW.data_hora_inicio)
     OR NOT (OLD.duracao_minutos <=> NEW.duracao_minutos)
     OR NOT (OLD.nome_local <=> NEW.nome_local) OR NOT (OLD.endereco <=> NEW.endereco)
     OR NOT (OLD.cidade <=> NEW.cidade) OR NOT (OLD.sigla_estado <=> NEW.sigla_estado)
     OR NOT (OLD.latitude <=> NEW.latitude) OR NOT (OLD.longitude <=> NEW.longitude)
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

-- Nota efetiva de cada avaliação: a geral (estrelas) ou, nas antigas, a média dos critérios.
CREATE OR REPLACE VIEW vis_notas_avaliacoes AS
SELECT a.id_avaliacao, a.id_partida, a.id_time_avaliador, a.id_time_avaliado, a.id_usuario_avaliador,
       COALESCE(a.nota, (SELECT AVG(n.nota) FROM notas_avaliacao n WHERE n.id_avaliacao = a.id_avaliacao)) AS nota,
       a.comentario, a.data_criacao
  FROM avaliacoes a;

CREATE OR REPLACE VIEW vis_estatisticas_times AS
SELECT t.id_time,
       COALESCE(pr.total_partidas_realizadas, 0) AS total_partidas_realizadas,
       av.media_avaliacao,
       COALESCE(av.total_avaliacoes, 0) AS total_avaliacoes
  FROM times t
  LEFT JOIN (
        SELECT x.id_time, COUNT(*) AS total_partidas_realizadas
          FROM (SELECT id_time_anunciante AS id_time FROM partidas WHERE status = 'realizada'
                UNION ALL
                SELECT id_time_adversario FROM partidas WHERE status = 'realizada') AS x
         GROUP BY x.id_time) AS pr ON pr.id_time = t.id_time
  LEFT JOIN (
        SELECT v.id_time_avaliado AS id_time,
               COUNT(*) AS total_avaliacoes,
               ROUND(AVG(v.nota), 1) AS media_avaliacao
          FROM vis_notas_avaliacoes v
         WHERE v.nota IS NOT NULL
         GROUP BY v.id_time_avaliado) AS av ON av.id_time = t.id_time;
