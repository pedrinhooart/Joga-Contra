-- =============================================================================
-- Joga Contra — banco joga_contra_v2 — MySQL 8.4 LTS
-- 18_push_latencia.sql: medição do tempo de envio das notificações push.
--
-- Só para bancos criados antes desta versão (01 já traz a coluna).
-- Não altera nem apaga dados: acrescenta uma coluna opcional (NULL nas linhas
-- existentes) em envios_push.
--
-- Tempos de cada envio (todos em UTC):
--   data_criacao              evento registrado (mesma transação do evento)
--   data_inicio_processamento a fila pegou o envio pela primeira vez
--   data_conclusao            o provedor (Firebase) aceitou, ou o envio foi
--                             encerrado sem push (ignorado/falhou)
-- =============================================================================

USE joga_contra_v2;

ALTER TABLE envios_push
  ADD COLUMN data_inicio_processamento DATETIME(3) NULL
    COMMENT 'Primeira vez que a fila pegou o envio (mede a espera na fila).'
    AFTER data_criacao;
