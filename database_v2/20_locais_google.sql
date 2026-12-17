-- =============================================================================
-- Joga Contra — banco joga_contra_v2 — MySQL 8.4 LTS
-- 20_locais_google.sql (16/12/2026): local da partida escolhido no Google
-- Places. Não existe mais local digitado à mão.
--
-- Regra: anúncio novo só com um estabelecimento selecionado nos resultados do
-- Google Places (Place ID e coordenadas obrigatórios, gatilho de inserção).
-- Os anúncios e as partidas anteriores a esta versão (local digitado, sem
-- Place ID) continuam válidos e legíveis; trocar o local deles passa a exigir
-- um estabelecimento do Google.
--
--   anuncios_partidas / partidas
--     google_place_id    Place ID do estabelecimento. Os termos do Google
--                        permitem guardar o Place ID sem prazo.
--     cep                CEP (00000-000), quando o Google informa.
--     data_local_google  quando nome, endereço e coordenadas vieram do Place
--                        Details. Existe junto com o Place ID (os dois ou nenhum).
--     latitude/longitude seguem DECIMAL(9,6) com as faixas validadas. Os termos
--                        permitem guardar coordenadas do Places por até 30 dias:
--                        a API apaga (NULL) as coordenadas cujo data_local_google
--                        passou desse prazo (GOOGLE_PLACES_DIAS_COORDENADAS). O
--                        Place ID fica e "Abrir no Google Maps" continua
--                        funcionando. Linhas antigas (sem Place ID) não mudam.
--
--   gat_anuncios_partidas_antes_inserir    exige Place ID e coordenadas.
--   gat_anuncios_partidas_antes_atualizar  trocar o local exige Place ID e um
--       data_local_google novo; o Place ID não pode ser removido; apagar só as
--       coordenadas (retenção) é sempre permitido, sem mudar mais nada.
--   gat_partidas_antes_inserir   copia Place ID, CEP e data_local_google do anúncio.
--   gat_partidas_antes_atualizar o local continua imutável; as coordenadas só
--       podem ser apagadas (retenção).
--   vis_anuncios_disponiveis     traz cep e google_place_id.
--
-- Não altera nem apaga dados: as colunas novas são NULL nas linhas existentes.
-- Para bancos criados antes desta versão; 01, 02 e 04 já trazem o resultado.
-- =============================================================================

USE joga_contra_v2;

ALTER TABLE anuncios_partidas
  ADD COLUMN cep CHAR(9) CHARACTER SET ascii COLLATE ascii_bin NULL
    COMMENT 'CEP do estabelecimento (00000-000), quando o Google informa.'
    AFTER endereco,
  ADD COLUMN google_place_id VARCHAR(255) CHARACTER SET ascii COLLATE ascii_bin NULL
    COMMENT 'Place ID do Google. Obrigatório nos anúncios novos (gatilho); NULL nos anteriores à versão 20.'
    AFTER longitude,
  ADD COLUMN data_local_google DATETIME(3) NULL
    COMMENT 'UTC. Quando nome, endereço e coordenadas vieram do Google Places.'
    AFTER google_place_id,
  ADD CONSTRAINT vr_anuncios_partidas_google_place_id
    CHECK (google_place_id IS NULL OR REGEXP_LIKE(google_place_id, '^[A-Za-z0-9_-]{10,255}$', 'c')),
  ADD CONSTRAINT vr_anuncios_partidas_cep CHECK (cep IS NULL OR REGEXP_LIKE(cep, '^[0-9]{5}-[0-9]{3}$', 'c')),
  ADD CONSTRAINT vr_anuncios_partidas_local_google CHECK ((google_place_id IS NULL) = (data_local_google IS NULL)),
  ADD INDEX ind_anuncios_partidas_google_place (google_place_id);

ALTER TABLE partidas
  ADD COLUMN cep CHAR(9) CHARACTER SET ascii COLLATE ascii_bin NULL
    COMMENT 'CEP do estabelecimento (cópia do anúncio).'
    AFTER endereco,
  ADD COLUMN google_place_id VARCHAR(255) CHARACTER SET ascii COLLATE ascii_bin NULL
    COMMENT 'Place ID do Google (cópia do anúncio). NULL nas partidas anteriores à versão 20.'
    AFTER longitude,
  ADD COLUMN data_local_google DATETIME(3) NULL
    COMMENT 'UTC. Quando nome, endereço e coordenadas vieram do Google Places (cópia do anúncio).'
    AFTER google_place_id,
  ADD CONSTRAINT vr_partidas_google_place_id
    CHECK (google_place_id IS NULL OR REGEXP_LIKE(google_place_id, '^[A-Za-z0-9_-]{10,255}$', 'c')),
  ADD CONSTRAINT vr_partidas_cep CHECK (cep IS NULL OR REGEXP_LIKE(cep, '^[0-9]{5}-[0-9]{3}$', 'c')),
  ADD CONSTRAINT vr_partidas_local_google CHECK ((google_place_id IS NULL) = (data_local_google IS NULL));

DROP TRIGGER IF EXISTS gat_anuncios_partidas_antes_inserir;
DROP TRIGGER IF EXISTS gat_anuncios_partidas_antes_atualizar;
DROP TRIGGER IF EXISTS gat_partidas_antes_inserir;
DROP TRIGGER IF EXISTS gat_partidas_antes_atualizar;

DELIMITER $$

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

DELIMITER ;

-- Anúncios abertos a solicitações (busca, início, mapa).
-- A API ainda filtra por texto, classificações, data, local e exclui o próprio time.
CREATE OR REPLACE VIEW vis_anuncios_disponiveis AS
SELECT a.id_anuncio, a.id_time, t.nome AS nome_time, t.sigla AS sigla_time, t.url_escudo,
       t.cidade AS cidade_time, t.sigla_estado AS sigla_estado_time, u.nome AS nome_capitao,
       a.id_modalidade, m.codigo AS codigo_modalidade, m.nome AS nome_modalidade, m.ordem AS ordem_modalidade,
       a.id_categoria_etaria, c.codigo AS codigo_categoria_etaria, c.nome AS nome_categoria_etaria,
       c.ordem AS ordem_categoria_etaria,
       a.id_nivel_tecnico, n.codigo AS codigo_nivel_tecnico, n.nome AS nome_nivel_tecnico,
       n.ordem AS ordem_nivel_tecnico,
       a.id_mando_campo, mc.codigo AS codigo_mando_campo, mc.nome AS nome_mando_campo,
       mc.ordem AS ordem_mando_campo,
       a.quantidade_jogadores, a.data_hora_inicio, a.duracao_minutos, a.cidade, a.sigla_estado, a.bairro, a.nome_local,
       a.endereco, a.cep, a.latitude, a.longitude, a.google_place_id, a.valor_aluguel_por_time, a.descricao, a.status,
       (SELECT COUNT(*) FROM solicitacoes_confronto s
         WHERE s.id_anuncio = a.id_anuncio AND s.status = 'pendente') AS total_solicitacoes,
       a.data_criacao, a.data_atualizacao
  FROM anuncios_partidas a
  JOIN times t ON t.id_time = a.id_time
  JOIN usuarios u ON u.id_usuario = t.id_capitao
  JOIN modalidades m ON m.id_modalidade = a.id_modalidade
  LEFT JOIN categorias_etarias c ON c.id_categoria_etaria = a.id_categoria_etaria
  JOIN niveis_tecnicos n ON n.id_nivel_tecnico = a.id_nivel_tecnico
  LEFT JOIN mandos_campo mc ON mc.id_mando_campo = a.id_mando_campo
 WHERE a.status = 'ativo'
   AND a.data_exclusao IS NULL
   AND a.data_hora_inicio > UTC_TIMESTAMP(3)
   AND t.data_arquivamento IS NULL;
