-- =====================================================================================================================
-- Fichas — diagnóstico das DATAS e dos VALORES de resultado, para o Dashboard de Resultados (narcos-django)
-- =====================================================================================================================
-- Plano: navi-dados/PLANO_DASHBOARD_RESULTADOS.md (01/12/2026), seção 3.
-- Só leitura (SELECT e information_schema), no banco do Fichas. Rode um bloco de cada vez e cole a saída na conversa.
-- Nenhum bloco mostra CPF, CNPJ ou nome: só ids, datas, setores e valores.
-- Sem CTE e sem função de janela, como o estatisticas_gerais.sql.
--
-- As datas
--   abertura            ovr_ovrs.datahora (nas FMAs, a emissão da FMA); ovr_ovrs.create_date = cadastro
--   registro do TG      ovr_tgovr.create_date; e o evento "TG informado" (tipo com eventoespecial = 3), que o Fichas
--                       grava junto quando o TG é incluído na Ficha
--   registro resultado  ovr_resultados.create_date (não gera evento)
--   conclusão           não tem coluna: é o evento de fase 3 em ovr_eventos (encerramento com ou sem resultado,
--                       eventoespecial 8 e 9, ou outro tipo de fase 3). Reaberta e concluída de novo = 2 eventos.
--
-- Valores (a regra do Dashboard de Operações)
--   TG                    soma de ovr_tgovr.valor
--   multas e créditos     resultados que não são apreensão (1), perdimento (2) nem sanção (4): crédito (3), DARF (5),
--                         multa RFB (6), multa de outro órgão (7) e sem tipo
--   perdimento            resultado tipo 2, mostrado à parte (o bloco 6 confere se ele repete o valor do TG)
--
-- Janela: os blocos com "desde 2022" olham só os últimos anos; troque a data se quiser mais.
-- =====================================================================================================================

SET SESSION max_statement_time = 300;


-- 1. AS COLUNAS DE DATA — o create_date muda quando o registro é editado?
--    Se EXTRA trouxer "on update current_timestamp()", a data é a da ÚLTIMA ALTERAÇÃO, não a do registro
--    (é o caso do conhecimentosresumo.create_date no Mercante). Isso decide qual data do TG usar.
SELECT TABLE_NAME AS tabela, COLUMN_NAME AS coluna, COLUMN_TYPE AS tipo, IS_NULLABLE AS aceita_nulo,
       COLUMN_DEFAULT AS padrao, EXTRA AS extra
  FROM information_schema.COLUMNS
 WHERE TABLE_SCHEMA = DATABASE()
   AND TABLE_NAME IN ('ovr_ovrs', 'ovr_tgovr', 'ovr_itenstg', 'ovr_resultados', 'ovr_eventos')
   AND DATA_TYPE IN ('date', 'datetime', 'timestamp')
 ORDER BY TABLE_NAME, ORDINAL_POSITION;

-- 1b. Índices das tabelas da consulta do dashboard
SELECT TABLE_NAME AS tabela, INDEX_NAME AS indice, GROUP_CONCAT(COLUMN_NAME ORDER BY SEQ_IN_INDEX) AS colunas
  FROM information_schema.STATISTICS
 WHERE TABLE_SCHEMA = DATABASE()
   AND TABLE_NAME IN ('ovr_ovrs', 'ovr_tgovr', 'ovr_resultados', 'ovr_eventos')
 GROUP BY TABLE_NAME, INDEX_NAME
 ORDER BY 1, 2;

-- 1c. Tamanho aproximado e colação
SELECT TABLE_NAME AS tabela, TABLE_ROWS AS linhas_aprox, TABLE_COLLATION AS colacao
  FROM information_schema.TABLES
 WHERE TABLE_SCHEMA = DATABASE()
   AND TABLE_NAME IN ('ovr_ovrs', 'ovr_tgovr', 'ovr_itenstg', 'ovr_resultados', 'ovr_eventos', 'ovr_setores',
                      'ovr_tiposevento')
 ORDER BY 1;


-- 2. VOLUME E VALORES POR ANO DO REGISTRO — são os totais que o dashboard tem de bater
SELECT YEAR(tg.create_date) AS ano, COUNT(*) AS tgs, COUNT(DISTINCT tg.ovr_id) AS fichas,
       SUM(tg.valor) AS valor_tg,
       SUM(tg.valor IS NULL OR tg.valor = 0) AS tgs_sem_valor,
       SUM(o.id IS NULL) AS tgs_sem_ficha,
       SUM(tg.create_date IS NULL OR YEAR(tg.create_date) = 0) AS tgs_sem_data
  FROM ovr_tgovr tg
  LEFT JOIN ovr_ovrs o ON o.id = tg.ovr_id
 GROUP BY 1
 ORDER BY 1;

-- 2b. Resultados por ano do registro e tipo
SELECT YEAR(r.create_date) AS ano, r.tipo_resultado,
       CASE r.tipo_resultado WHEN 1 THEN 'Apreensão' WHEN 2 THEN 'Perdimento' WHEN 3 THEN 'Crédito'
                             WHEN 4 THEN 'Sanção' WHEN 5 THEN 'DARF' WHEN 6 THEN 'Multa RFB'
                             WHEN 7 THEN 'Multa de outro órgão' ELSE '(sem tipo)' END AS tipo,
       COUNT(*) AS resultados, COUNT(DISTINCT r.ovr_id) AS fichas, SUM(r.valor) AS valor,
       SUM(r.valor IS NULL OR r.valor = 0) AS sem_valor
  FROM ovr_resultados r
 GROUP BY 1, 2, 3
 ORDER BY 1, 2;


-- 3. A DATA DO TG — create_date do TG x o evento "TG informado" (eventoespecial = 3), por Ficha
--    "TG depois do evento" em muitas Fichas sugere que o create_date muda na edição (ver bloco 1).
--    "Sem evento de TG": TG que entrou por outro caminho (importação, assistente) sem gravar o evento.
SELECT CASE
         WHEN e.primeiro IS NULL THEN '1 sem evento de TG'
         WHEN TIMESTAMPDIFF(MINUTE, e.primeiro, t.primeiro) < -5 THEN '2 TG antes do evento (mais de 5 min)'
         WHEN TIMESTAMPDIFF(MINUTE, e.primeiro, t.primeiro) <= 5 THEN '3 mesmo momento (até 5 min)'
         WHEN TIMESTAMPDIFF(DAY, e.primeiro, t.primeiro) < 1 THEN '4 TG depois, no mesmo dia'
         WHEN TIMESTAMPDIFF(DAY, e.primeiro, t.primeiro) <= 30 THEN '5 TG depois, até 30 dias'
         ELSE '6 TG depois, mais de 30 dias' END AS faixa,
       COUNT(*) AS fichas, SUM(t.tgs) AS tgs, SUM(t.valor) AS valor_tg,
       SUM(t.tgs <> COALESCE(e.eventos, 0)) AS fichas_com_qtd_de_tg_diferente_da_de_eventos
  FROM (SELECT ovr_id, MIN(create_date) AS primeiro, COUNT(*) AS tgs, SUM(valor) AS valor
          FROM ovr_tgovr
         WHERE create_date >= '2022-01-01'
         GROUP BY ovr_id) t
  LEFT JOIN (SELECT ev.ovr_id, MIN(ev.create_date) AS primeiro, COUNT(*) AS eventos
               FROM ovr_eventos ev
               JOIN ovr_tiposevento te ON te.id = ev.tipoevento_id
              WHERE te.eventoespecial = 3 AND COALESCE(ev.excluido, 0) = 0
              GROUP BY ev.ovr_id) e ON e.ovr_id = t.ovr_id
 GROUP BY 1
 ORDER BY 1;


-- 4. A CONCLUSÃO
-- 4a. O ovr_eventos.fase bate com a fase do tipo de evento? (os blocos seguintes usam ovr_eventos.fase = 3)
SELECT ev.fase AS fase_no_evento, te.fase AS fase_no_tipo, te.eventoespecial, COUNT(*) AS eventos
  FROM ovr_eventos ev
  JOIN ovr_tiposevento te ON te.id = ev.tipoevento_id
 WHERE (ev.fase = 3 OR te.fase = 3) AND COALESCE(ev.excluido, 0) = 0
 GROUP BY 1, 2, 3
 ORDER BY 1, 2, 3;

-- 4b. Situação de hoje das Fichas com TG ou resultado (desde 2022) e quantas vezes foram concluídas
--     "2+ conclusões" = reaberta e concluída de novo. Valor em "em andamento" = resultado ainda não concluído.
SELECT CASE WHEN o.fase IN (0, 1, 2) THEN '1 em andamento' WHEN o.fase = 3 THEN '2 concluída'
            WHEN o.fase = 4 THEN '3 arquivada' ELSE '4 sem fase' END AS situacao,
       CASE WHEN c.conclusoes IS NULL THEN 'nunca concluída' WHEN c.conclusoes = 1 THEN '1 conclusão'
            ELSE '2+ conclusões' END AS historico,
       COUNT(*) AS fichas, SUM(f.valor_tg) AS valor_tg, SUM(f.valor_multas) AS valor_multas_creditos
  FROM (SELECT ovr_id, MIN(d) AS primeiro_fato, MAX(d) AS ultimo_fato, SUM(v_tg) AS valor_tg,
               SUM(v_multas) AS valor_multas
          FROM (SELECT ovr_id, create_date AS d, valor AS v_tg, 0 AS v_multas FROM ovr_tgovr
                UNION ALL
                SELECT ovr_id, create_date, 0,
                       CASE WHEN COALESCE(tipo_resultado, 0) NOT IN (1, 2, 4) THEN valor ELSE 0 END
                  FROM ovr_resultados) u
         GROUP BY ovr_id) f
  JOIN ovr_ovrs o ON o.id = f.ovr_id
  LEFT JOIN (SELECT ovr_id, COUNT(*) AS conclusoes
               FROM ovr_eventos
              WHERE fase = 3 AND COALESCE(excluido, 0) = 0 AND COALESCE(meramente_informativo, 0) = 0
              GROUP BY ovr_id) c ON c.ovr_id = f.ovr_id
 WHERE f.ultimo_fato >= '2022-01-01'
 GROUP BY 1, 2
 ORDER BY 1, 2;

-- 4c. Quanto tempo depois do ÚLTIMO TG/resultado a Ficha é concluída (primeira e última conclusão)
--     "antes do último fato" = o TG ou resultado foi registrado depois de concluir (Ficha reaberta para incluir).
SELECT qual, faixa, COUNT(*) AS fichas, SUM(valor_tg) AS valor_tg, SUM(valor_multas) AS valor_multas_creditos
  FROM (SELECT 'primeira conclusão' AS qual, f.valor_tg, f.valor_multas,
               CASE WHEN c.primeira IS NULL THEN '0 sem conclusão'
                    WHEN c.primeira < f.ultimo_fato THEN '1 antes do último fato'
                    WHEN TIMESTAMPDIFF(DAY, f.ultimo_fato, c.primeira) <= 7 THEN '2 até 7 dias'
                    WHEN TIMESTAMPDIFF(DAY, f.ultimo_fato, c.primeira) <= 30 THEN '3 até 30 dias'
                    WHEN TIMESTAMPDIFF(DAY, f.ultimo_fato, c.primeira) <= 90 THEN '4 até 90 dias'
                    WHEN TIMESTAMPDIFF(DAY, f.ultimo_fato, c.primeira) <= 365 THEN '5 até 1 ano'
                    ELSE '6 mais de 1 ano' END AS faixa
          FROM (SELECT ovr_id, MAX(d) AS ultimo_fato, SUM(v_tg) AS valor_tg, SUM(v_multas) AS valor_multas
                  FROM (SELECT ovr_id, create_date AS d, valor AS v_tg, 0 AS v_multas FROM ovr_tgovr
                        UNION ALL
                        SELECT ovr_id, create_date, 0,
                               CASE WHEN COALESCE(tipo_resultado, 0) NOT IN (1, 2, 4) THEN valor ELSE 0 END
                          FROM ovr_resultados) u
                 GROUP BY ovr_id) f
          LEFT JOIN (SELECT ovr_id, MIN(create_date) AS primeira, MAX(create_date) AS ultima
                       FROM ovr_eventos
                      WHERE fase = 3 AND COALESCE(excluido, 0) = 0 AND COALESCE(meramente_informativo, 0) = 0
                      GROUP BY ovr_id) c ON c.ovr_id = f.ovr_id
         WHERE f.ultimo_fato >= '2022-01-01'
        UNION ALL
        SELECT 'última conclusão', f.valor_tg, f.valor_multas,
               CASE WHEN c.ultima IS NULL THEN '0 sem conclusão'
                    WHEN c.ultima < f.ultimo_fato THEN '1 antes do último fato'
                    WHEN TIMESTAMPDIFF(DAY, f.ultimo_fato, c.ultima) <= 7 THEN '2 até 7 dias'
                    WHEN TIMESTAMPDIFF(DAY, f.ultimo_fato, c.ultima) <= 30 THEN '3 até 30 dias'
                    WHEN TIMESTAMPDIFF(DAY, f.ultimo_fato, c.ultima) <= 90 THEN '4 até 90 dias'
                    WHEN TIMESTAMPDIFF(DAY, f.ultimo_fato, c.ultima) <= 365 THEN '5 até 1 ano'
                    ELSE '6 mais de 1 ano' END
          FROM (SELECT ovr_id, MAX(d) AS ultimo_fato, SUM(v_tg) AS valor_tg, SUM(v_multas) AS valor_multas
                  FROM (SELECT ovr_id, create_date AS d, valor AS v_tg, 0 AS v_multas FROM ovr_tgovr
                        UNION ALL
                        SELECT ovr_id, create_date, 0,
                               CASE WHEN COALESCE(tipo_resultado, 0) NOT IN (1, 2, 4) THEN valor ELSE 0 END
                          FROM ovr_resultados) u
                 GROUP BY ovr_id) f
          LEFT JOIN (SELECT ovr_id, MIN(create_date) AS primeira, MAX(create_date) AS ultima
                       FROM ovr_eventos
                      WHERE fase = 3 AND COALESCE(excluido, 0) = 0 AND COALESCE(meramente_informativo, 0) = 0
                      GROUP BY ovr_id) c ON c.ovr_id = f.ovr_id
         WHERE f.ultimo_fato >= '2022-01-01') x
 GROUP BY 1, 2
 ORDER BY 1, 2;

-- 4d. O RESUMO DA ESCOLHA DA DATA — por ano do registro, quanto do valor (TG + multas e créditos) cairia em OUTRO
--     TRIMESTRE se a data fosse a abertura, a primeira ou a última conclusão. Quanto menor, menos a escolha importa.
SELECT YEAR(x.d) AS ano_do_registro, COUNT(*) AS fatos, SUM(x.v) AS valor,
       SUM(CASE WHEN YEAR(o.datahora) * 10 + QUARTER(o.datahora) <> YEAR(x.d) * 10 + QUARTER(x.d)
                THEN x.v END) AS outro_trimestre_pela_abertura,
       SUM(CASE WHEN c.primeira IS NULL THEN x.v END) AS sem_conclusao,
       SUM(CASE WHEN YEAR(c.primeira) * 10 + QUARTER(c.primeira) <> YEAR(x.d) * 10 + QUARTER(x.d)
                THEN x.v END) AS outro_trimestre_pela_primeira_conclusao,
       SUM(CASE WHEN YEAR(c.ultima) * 10 + QUARTER(c.ultima) <> YEAR(x.d) * 10 + QUARTER(x.d)
                THEN x.v END) AS outro_trimestre_pela_ultima_conclusao,
       SUM(CASE WHEN YEAR(c.ultima) <> YEAR(x.d) THEN x.v END) AS outro_ano_pela_ultima_conclusao
  FROM (SELECT ovr_id, create_date AS d, valor AS v FROM ovr_tgovr
        UNION ALL
        SELECT ovr_id, create_date, valor FROM ovr_resultados WHERE COALESCE(tipo_resultado, 0) NOT IN (1, 2, 4)) x
  JOIN ovr_ovrs o ON o.id = x.ovr_id
  LEFT JOIN (SELECT ovr_id, MIN(create_date) AS primeira, MAX(create_date) AS ultima
               FROM ovr_eventos
              WHERE fase = 3 AND COALESCE(excluido, 0) = 0 AND COALESCE(meramente_informativo, 0) = 0
              GROUP BY ovr_id) c ON c.ovr_id = x.ovr_id
 WHERE x.d >= '2022-01-01'
 GROUP BY 1
 ORDER BY 1;


-- 5. A ABERTURA — do primeiro TG/resultado para trás, até a abertura da Ficha, por tipo de Ficha
SELECT o.tipooperacao,
       CASE WHEN o.datahora IS NULL OR YEAR(o.datahora) = 0 THEN '0 sem abertura'
            WHEN o.datahora > f.primeiro_fato THEN '1 abertura depois do resultado'
            WHEN TIMESTAMPDIFF(DAY, o.datahora, f.primeiro_fato) <= 30 THEN '2 até 30 dias'
            WHEN TIMESTAMPDIFF(DAY, o.datahora, f.primeiro_fato) <= 90 THEN '3 até 90 dias'
            WHEN TIMESTAMPDIFF(DAY, o.datahora, f.primeiro_fato) <= 365 THEN '4 até 1 ano'
            ELSE '5 mais de 1 ano' END AS faixa,
       COUNT(*) AS fichas
  FROM (SELECT ovr_id, MIN(d) AS primeiro_fato
          FROM (SELECT ovr_id, create_date AS d FROM ovr_tgovr
                UNION ALL
                SELECT ovr_id, create_date FROM ovr_resultados) u
         GROUP BY ovr_id) f
  JOIN ovr_ovrs o ON o.id = f.ovr_id
 WHERE f.primeiro_fato >= '2022-01-01'
 GROUP BY 1, 2
 ORDER BY 1, 2;


-- 6. DUPLA CONTAGEM
-- 6a. O perdimento repete o valor do TG? (se sim, somar os dois conta a mesma mercadoria duas vezes)
SELECT CASE WHEN p.valor IS NULL THEN '1 TG sem perdimento'
            WHEN t.valor IS NULL OR t.valor = 0 THEN '2 perdimento com TG sem valor'
            WHEN ABS(p.valor - t.valor) <= 0.01 * t.valor THEN '3 perdimento = TG (até 1%)'
            WHEN p.valor < t.valor THEN '4 perdimento menor que o TG'
            ELSE '5 perdimento maior que o TG' END AS comparacao,
       COUNT(*) AS fichas, SUM(t.valor) AS valor_tg, SUM(p.valor) AS valor_perdimento
  FROM (SELECT ovr_id, SUM(valor) AS valor FROM ovr_tgovr WHERE create_date >= '2022-01-01' GROUP BY ovr_id) t
  LEFT JOIN (SELECT ovr_id, SUM(valor) AS valor FROM ovr_resultados WHERE tipo_resultado = 2 GROUP BY ovr_id) p
         ON p.ovr_id = t.ovr_id
 GROUP BY 1
UNION ALL
SELECT '6 perdimento sem TG', COUNT(*), NULL, SUM(p.valor)
  FROM (SELECT ovr_id, SUM(valor) AS valor FROM ovr_resultados
         WHERE tipo_resultado = 2 AND create_date >= '2022-01-01' GROUP BY ovr_id) p
  LEFT JOIN (SELECT DISTINCT ovr_id FROM ovr_tgovr) t ON t.ovr_id = p.ovr_id
 WHERE t.ovr_id IS NULL
 ORDER BY 1;

-- 6b. O valor do TG bate com a soma dos itens? (valor do item como unitário: valor x qtde; e como total: valor)
SELECT CASE WHEN i.tg_id IS NULL THEN '1 TG sem itens'
            WHEN tg.valor IS NULL OR tg.valor = 0 THEN '2 TG sem valor, com itens'
            WHEN ABS(i.valor_x_qtde - tg.valor) <= 0.01 * tg.valor THEN '3 igual a valor x qtde (até 1%)'
            WHEN ABS(i.soma_valor - tg.valor) <= 0.01 * tg.valor THEN '4 igual à soma de valor (até 1%)'
            ELSE '5 diferente das duas' END AS comparacao,
       COUNT(*) AS tgs, SUM(tg.valor) AS valor_tg, SUM(i.valor_x_qtde) AS itens_valor_x_qtde,
       SUM(i.soma_valor) AS itens_soma_valor
  FROM ovr_tgovr tg
  LEFT JOIN (SELECT tg_id, SUM(valor * qtde) AS valor_x_qtde, SUM(valor) AS soma_valor
               FROM ovr_itenstg GROUP BY tg_id) i ON i.tg_id = tg.id
 WHERE tg.create_date >= '2022-01-01'
 GROUP BY 1
 ORDER BY 1;


-- 7. SETORES
-- 7a. A árvore (tabela pequena; o dashboard a lê inteira)
SELECT id, nome, pai_id, cod_unidade FROM ovr_setores ORDER BY id;

-- 7b. Fichas com TG/resultado (desde 2022) por setor da Ficha: sem setor ou com setor que não existe na árvore
SELECT COALESCE(o.setor_id, '(sem setor)') AS setor_id,
       CASE WHEN o.setor_id IS NULL THEN '' WHEN s.id IS NULL THEN '(não existe em ovr_setores)' ELSE s.nome END AS setor,
       COUNT(*) AS fichas, SUM(f.valor_tg) AS valor_tg, SUM(f.valor_multas) AS valor_multas_creditos
  FROM (SELECT ovr_id, MAX(d) AS ultimo_fato, SUM(v_tg) AS valor_tg, SUM(v_multas) AS valor_multas
          FROM (SELECT ovr_id, create_date AS d, valor AS v_tg, 0 AS v_multas FROM ovr_tgovr
                UNION ALL
                SELECT ovr_id, create_date, 0,
                       CASE WHEN COALESCE(tipo_resultado, 0) NOT IN (1, 2, 4) THEN valor ELSE 0 END
                  FROM ovr_resultados) u
         GROUP BY ovr_id) f
  JOIN ovr_ovrs o ON o.id = f.ovr_id
  LEFT JOIN ovr_setores s ON s.id = o.setor_id
 WHERE f.ultimo_fato >= '2022-01-01'
 GROUP BY 1, 2
 ORDER BY 3 DESC;

-- 7c. Fichas que mudaram de setor DEPOIS do primeiro TG/resultado (evento eventoespecial = 6)
--     Se forem poucas, o dashboard pode usar o setor de hoje da Ficha sem distorcer.
SELECT COUNT(*) AS fichas_com_resultado,
       SUM(m.ultima_mudanca > f.primeiro_fato) AS mudaram_de_setor_depois,
       SUM(CASE WHEN m.ultima_mudanca > f.primeiro_fato THEN f.valor END) AS valor_dessas
  FROM (SELECT ovr_id, MIN(d) AS primeiro_fato, SUM(v) AS valor
          FROM (SELECT ovr_id, create_date AS d, valor AS v FROM ovr_tgovr
                UNION ALL
                SELECT ovr_id, create_date,
                       CASE WHEN COALESCE(tipo_resultado, 0) NOT IN (1, 2, 4) THEN valor ELSE 0 END
                  FROM ovr_resultados) u
         GROUP BY ovr_id) f
  LEFT JOIN (SELECT ev.ovr_id, MAX(ev.create_date) AS ultima_mudanca
               FROM ovr_eventos ev
               JOIN ovr_tiposevento te ON te.id = ev.tipoevento_id
              WHERE te.eventoespecial = 6 AND COALESCE(ev.excluido, 0) = 0
              GROUP BY ev.ovr_id) m ON m.ovr_id = f.ovr_id
 WHERE f.primeiro_fato >= '2022-01-01';


-- 8. TIPOS DE FICHA x ANO DO REGISTRO — TG e multas/créditos (6 e 8 são operações de outros países e órgãos)
SELECT YEAR(x.d) AS ano, o.tipooperacao,
       CASE o.tipooperacao WHEN 0 THEN 'Mercadoria Abandonada (FMA)' WHEN 1 THEN 'Repressão - importação'
                           WHEN 2 THEN 'Repressão - exportação' WHEN 3 THEN 'Pesquisa e seleção - importação'
                           WHEN 4 THEN 'Pesquisa e seleção - exportação' WHEN 5 THEN 'Demanda externa'
                           WHEN 6 THEN 'Operação de outros países' WHEN 7 THEN 'Vigilância'
                           WHEN 8 THEN 'Operação de outros órgãos' ELSE '(não informado)' END AS tipo,
       COUNT(DISTINCT x.ovr_id) AS fichas, SUM(x.v_tg) AS valor_tg, SUM(x.v_multas) AS valor_multas_creditos
  FROM (SELECT ovr_id, create_date AS d, valor AS v_tg, 0 AS v_multas FROM ovr_tgovr
        UNION ALL
        SELECT ovr_id, create_date, 0, valor FROM ovr_resultados WHERE COALESCE(tipo_resultado, 0) NOT IN (1, 2, 4)) x
  JOIN ovr_ovrs o ON o.id = x.ovr_id
 WHERE x.d >= '2022-01-01'
 GROUP BY 1, 2, 3
 ORDER BY 1, 2;


-- 9. OS MAIORES VALORES — conferir se há digitação errada (um valor fora da escala domina o total)
(SELECT 'TG' AS fato, tg.id, tg.ovr_id AS ficha, tg.create_date AS registro, tg.valor, NULL AS tipo_resultado
   FROM ovr_tgovr tg ORDER BY tg.valor DESC LIMIT 15)
UNION ALL
(SELECT 'Resultado', r.id, r.ovr_id, r.create_date, r.valor, r.tipo_resultado
   FROM ovr_resultados r ORDER BY r.valor DESC LIMIT 15);

-- 9b. Quantos passam de cada degrau
SELECT 'TG' AS fato, SUM(valor >= 1000000) AS de_1_mi, SUM(valor >= 10000000) AS de_10_mi,
       SUM(valor >= 100000000) AS de_100_mi
  FROM ovr_tgovr
UNION ALL
SELECT 'Resultado', SUM(valor >= 1000000), SUM(valor >= 10000000), SUM(valor >= 100000000)
  FROM ovr_resultados;


-- 10. A CONSULTA ÚNICA DO DASHBOARD (protótipo) — quantas linhas e quanto tempo
-- 10a. Linhas que a tela carregaria: janela de 3 anos + 1 de margem (desde 2023) e o histórico inteiro
SELECT 'desde 2023' AS janela,
       (SELECT COUNT(*) FROM ovr_tgovr WHERE create_date >= '2023-01-01')
       + (SELECT COUNT(*) FROM ovr_resultados WHERE create_date >= '2023-01-01') AS linhas
UNION ALL
SELECT 'tudo', (SELECT COUNT(*) FROM ovr_tgovr) + (SELECT COUNT(*) FROM ovr_resultados);

-- 10b. A consulta, embrulhada num COUNT para não despejar as linhas. Rode primeiro com EXPLAIN na frente do SELECT
--      de dentro (as duas partes do UNION) e depois assim, anotando o tempo que o cliente mostra.
SELECT COUNT(*) AS linhas, SUM(valor) AS valor, SUM(primeira_conclusao IS NOT NULL) AS com_conclusao
  FROM (SELECT 'T' AS fato, tg.id AS fato_id, tg.ovr_id AS ficha, o.setor_id, o.tipooperacao, o.fase,
               NULL AS tipo_resultado, tg.valor, tg.create_date AS registro, o.datahora AS abertura,
               (SELECT MIN(ev.create_date) FROM ovr_eventos ev
                 WHERE ev.ovr_id = tg.ovr_id AND ev.fase = 3 AND COALESCE(ev.excluido, 0) = 0
                   AND COALESCE(ev.meramente_informativo, 0) = 0) AS primeira_conclusao
          FROM ovr_tgovr tg
          JOIN ovr_ovrs o ON o.id = tg.ovr_id
         WHERE tg.create_date >= '2023-01-01'
        UNION ALL
        SELECT 'R', r.id, r.ovr_id, o.setor_id, o.tipooperacao, o.fase,
               r.tipo_resultado, r.valor, r.create_date, o.datahora,
               (SELECT MIN(ev.create_date) FROM ovr_eventos ev
                 WHERE ev.ovr_id = r.ovr_id AND ev.fase = 3 AND COALESCE(ev.excluido, 0) = 0
                   AND COALESCE(ev.meramente_informativo, 0) = 0)
          FROM ovr_resultados r
          JOIN ovr_ovrs o ON o.id = r.ovr_id
         WHERE r.create_date >= '2023-01-01') q;
