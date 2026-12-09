-- GAQ Jobs — Deduplicação de mcp_salvar_vaga (DEDUPE_V2)
-- Idempotente (CREATE OR REPLACE). Executar no database gaq, como administrador,
-- depois de db/030_comprovante_inscrito_whodb.sql.
-- Um único comando DO, para o Scratchpad do WhoDB.
--
-- Não apaga vagas, não corrige linhas já gravadas (inclusive a vaga 101) e
-- não cria tabela nem trigger de histórico de campos.
--
-- Identidade:
--   * Com id_externo, a chave é (fonte, id_externo). Outro id na mesma URL
--     vira linha nova. Se a url_canonica base já existe, a nova linha grava
--     base#id=<id_externo> para o UNIQUE continuar valendo.
--   * Linha legada sem id_externo, mesma fonte, mesma URL e mesmo cargo
--     normalizado é adotada: preenche id_externo (ação ADOTADA).
--   * Sem id_externo, a URL só atualiza se cargo e empresa normalizados
--     coincidirem. Senão ok=false, ação CONFLITO_URL, e nada é gravado.

DO $migracao$
BEGIN
  IF current_database() <> 'gaq' THEN
    RAISE EXCEPTION 'ABORTADO: banco esperado gaq; conectado em %', current_database();
  END IF;

  IF to_regprocedure('empregos.mcp_atualizar_status(jsonb)') IS NULL
     OR pg_catalog.strpos(
          pg_catalog.pg_get_functiondef('empregos.mcp_atualizar_status(jsonb)'::regprocedure),
          'COMPROVANTE_REGISTRADO'
        ) = 0
  THEN
    RAISE EXCEPTION 'ABORTADO: aplique db/030_comprovante_inscrito_whodb.sql antes de 040';
  END IF;

  EXECUTE $ddl$
  CREATE OR REPLACE FUNCTION empregos.fn_norm_texto(p_texto TEXT)
  RETURNS TEXT
  LANGUAGE sql
  IMMUTABLE
  PARALLEL SAFE
  SET search_path = pg_catalog
  AS $fn$
    SELECT NULLIF(
      pg_catalog.regexp_replace(
        pg_catalog.lower(
          pg_catalog.translate(
            pg_catalog.btrim(COALESCE(p_texto, '')),
            'ÁÀÂÃÄáàâãäÉÈÊËéèêëÍÌÎÏíìîïÓÒÔÕÖóòôõöÚÙÛÜúùûüÇçÑñ',
            'AAAAAaaaaaEEEEeeeeIIIIiiiiOOOOOoooooUUUUuuuuCcNn'
          )
        ),
        '[[:space:]]+',
        ' ',
        'g'
      ),
      ''
    );
  $fn$;
  $ddl$;

  EXECUTE $ddl$
  COMMENT ON FUNCTION empregos.fn_norm_texto(TEXT) IS
    'Normaliza texto para comparar cargo e empresa: corta espacos, ignora caixa e acentos comuns do portugues e junta espacos internos. Nao remove pontuacao.';
  $ddl$;

  EXECUTE $ddl$
  CREATE OR REPLACE FUNCTION empregos.fn_fragmento_seguro(p_texto TEXT)
  RETURNS TEXT
  LANGUAGE sql
  IMMUTABLE
  PARALLEL SAFE
  SET search_path = pg_catalog
  AS $fn$
    SELECT pg_catalog.regexp_replace(
      pg_catalog.replace(
        pg_catalog.replace(
          pg_catalog.replace(
            pg_catalog.replace(COALESCE(p_texto, ''), '%', '%25'),
            '#', '%23'),
          '&', '%26'),
        '=', '%3D'),
      '[[:space:]]',
      '%20',
      'g'
    );
  $fn$;
  $ddl$;

  EXECUTE $ddl$
  COMMENT ON FUNCTION empregos.fn_fragmento_seguro(TEXT) IS
    'Codifica um texto para o sufixo #id= da url_canonica, sem introduzir espaco nem outro #.';
  $ddl$;

  EXECUTE $ddl$
  CREATE OR REPLACE FUNCTION empregos.mcp_salvar_vaga(p JSONB)
  RETURNS JSONB
  LANGUAGE plpgsql
  VOLATILE
  SECURITY DEFINER
  SET search_path = pg_catalog, empregos
  AS $fn$
  DECLARE
    v_fonte      TEXT;
    v_url        TEXT;
    v_canonica   TEXT;
    v_canonica_gravar TEXT;
    v_id_externo TEXT;
    v_id_url     TEXT;
    v_fonte_url  TEXT;
    v_empresa    TEXT;
    v_cargo      TEXT;
    v_hash       TEXT;
    v_modelo     TEXT;
    v_nivel      TEXT;
    v_cidade     TEXT;
    v_uf         TEXT;
    v_pais       TEXT;
    v_contrato   TEXT;
    v_moeda      TEXT;
    v_como       TEXT;
    v_desc_in    TEXT;
    v_hab_in     TEXT;
    v_falta_in   TEXT;
    v_ader_in    SMALLINT;
    v_score_in   SMALLINT;
    v_smin_in    NUMERIC(12,2);
    v_smax_in    NUMERIC(12,2);
    v_prazo_in   DATE;
    v_pub_in     DATE;
    v_desc       TEXT;
    v_hab        TEXT;
    v_falta      TEXT;
    v_ader       SMALLINT;
    v_score      SMALLINT;
    v_smin       NUMERIC(12,2);
    v_smax       NUMERIC(12,2);
    v_prazo      DATE;
    v_pub        DATE;
    v_id         BIGINT;
    v_duplicada  BIGINT;
    v_acao       TEXT;
    v_row        empregos.vagas%ROWTYPE;
    v_campos     JSONB := '[]'::JSONB;
    v_similares  JSONB := '[]'::JSONB;
    v_conflito   BOOLEAN := FALSE;
    v_desambiguada BOOLEAN := FALSE;
    v_fonte_no_sufixo BOOLEAN := FALSE;
    v_tentativa  INTEGER;
  BEGIN
    -- DEDUPE_V2: id_externo com fonte e a identidade quando presente.
    -- Outro id_externo na mesma URL cria linha nova (url_canonica base#id=<id_externo>).
    -- Sem id_externo, URL so atualiza se cargo e empresa normalizados coincidirem.
    -- Se nao coincidirem, retorna CONFLITO_URL e nao grava.
    IF p IS NULL OR pg_catalog.jsonb_typeof(p) <> 'object' THEN
      RAISE EXCEPTION 'Esperado um objeto JSON com os dados da vaga';
    END IF;
    IF length(p::text) > 250000 THEN
      RAISE EXCEPTION 'JSON muito grande (limite: 250000 caracteres)';
    END IF;

    v_fonte      := NULLIF(pg_catalog.btrim(p->>'fonte'), '');
    v_url        := NULLIF(pg_catalog.btrim(p->>'url'), '');
    v_id_externo := NULLIF(pg_catalog.btrim(p->>'id_externo'), '');
    v_empresa    := NULLIF(pg_catalog.btrim(p->>'empresa'), '');
    v_cargo      := NULLIF(pg_catalog.btrim(p->>'cargo'), '');
    IF v_fonte IS NULL OR v_url IS NULL OR v_empresa IS NULL OR v_cargo IS NULL THEN
      RAISE EXCEPTION 'Campos obrigatorios: fonte, url, empresa, cargo';
    END IF;
    IF v_url !~* '^https?://[^[:space:]]+$' THEN
      RAISE EXCEPTION 'URL invalida: deve iniciar com http(s)';
    END IF;

    -- Fragmento do portal (rota depois de #) nao distingue vaga. O sufixo
    -- #id= gravado abaixo e nosso, e so entra depois desta limpeza.
    v_canonica := NULLIF(pg_catalog.btrim(p->>'url_canonica'), '');
    v_canonica := pg_catalog.regexp_replace(
      pg_catalog.split_part(COALESCE(v_canonica, v_url), '#', 1),
      '/+$',
      ''
    );
    IF v_canonica !~* '^https?://[^[:space:]]+$' THEN
      RAISE EXCEPTION 'url_canonica invalida';
    END IF;

    v_modelo := NULLIF(pg_catalog.upper(pg_catalog.btrim(p->>'modelo')), '');
    IF v_modelo IS NULL THEN
      v_modelo := 'NAO_INFORMADO';
    END IF;
    v_nivel := NULLIF(pg_catalog.btrim(p->>'nivel'), '');
    v_cidade := NULLIF(pg_catalog.btrim(p->>'cidade'), '');
    v_uf := NULLIF(pg_catalog.upper(pg_catalog.btrim(p->>'uf')), '');
    v_pais := COALESCE(NULLIF(pg_catalog.btrim(p->>'pais'), ''), 'Brasil');
    v_contrato := NULLIF(pg_catalog.btrim(p->>'tipo_contrato'), '');
    v_moeda := COALESCE(NULLIF(pg_catalog.upper(pg_catalog.btrim(p->>'moeda')), ''), 'BRL');
    v_como := NULLIF(pg_catalog.btrim(p->>'como_candidatar'), '');
    v_desc_in := NULLIF(pg_catalog.btrim(p->>'descricao'), '');
    v_hab_in := NULLIF(pg_catalog.btrim(p->>'habilidades_pedidas'), '');
    v_falta_in := NULLIF(pg_catalog.btrim(p->>'o_que_falta'), '');
    v_ader_in := NULLIF(pg_catalog.btrim(p->>'aderencia'), '')::SMALLINT;
    v_score_in := NULLIF(pg_catalog.btrim(p->>'score_prefiltro'), '')::SMALLINT;
    v_smin_in := NULLIF(pg_catalog.btrim(p->>'salario_min'), '')::NUMERIC(12,2);
    v_smax_in := NULLIF(pg_catalog.btrim(p->>'salario_max'), '')::NUMERIC(12,2);
    v_prazo_in := NULLIF(pg_catalog.btrim(p->>'prazo'), '')::DATE;
    v_pub_in := NULLIF(pg_catalog.btrim(p->>'data_publicacao'), '')::DATE;

    IF v_desc_in IS NOT NULL THEN
      v_hash := pg_catalog.md5(
        pg_catalog.lower(pg_catalog.regexp_replace(v_desc_in, '[[:space:]]+', ' ', 'g'))
        || '|' || pg_catalog.lower(v_empresa) || '|' || pg_catalog.lower(v_cargo)
      );
    END IF;

    IF v_id_externo IS NOT NULL THEN
      v_id_url := empregos.fn_fragmento_seguro(v_id_externo);
      v_fonte_url := empregos.fn_fragmento_seguro(v_fonte);

      SELECT * INTO v_row
      FROM empregos.vagas
      WHERE fonte = v_fonte AND id_externo = v_id_externo
      FOR UPDATE;
      IF FOUND THEN
        v_id := v_row.id;
        v_acao := 'REENCONTRADA';
      ELSE
        -- Legado: a URL base ainda nao tem id, e o cargo normalizado e o mesmo.
        SELECT * INTO v_row
        FROM empregos.vagas
        WHERE url_canonica = v_canonica
          AND id_externo IS NULL
          AND fonte = v_fonte
          AND empregos.fn_norm_texto(cargo) IS NOT DISTINCT FROM empregos.fn_norm_texto(v_cargo)
        FOR UPDATE;
        IF FOUND THEN
          v_id := v_row.id;
          v_acao := 'ADOTADA';
        END IF;
      END IF;
    ELSE
      SELECT * INTO v_row
      FROM empregos.vagas
      WHERE url_canonica = v_canonica
      FOR UPDATE;
      IF FOUND THEN
        IF empregos.fn_norm_texto(v_row.cargo) IS NOT DISTINCT FROM empregos.fn_norm_texto(v_cargo)
           AND empregos.fn_norm_texto(v_row.empresa) IS NOT DISTINCT FROM empregos.fn_norm_texto(v_empresa)
        THEN
          v_id := v_row.id;
          v_acao := 'REENCONTRADA';
        ELSE
          v_conflito := TRUE;
        END IF;
      END IF;
    END IF;

    IF v_id IS NULL AND NOT v_conflito THEN
      v_canonica_gravar := v_canonica;
      IF v_id_externo IS NOT NULL AND EXISTS (
           SELECT 1 FROM empregos.vagas WHERE url_canonica = v_canonica_gravar
         ) THEN
        v_canonica_gravar := v_canonica || '#id=' || v_id_url;
        v_desambiguada := TRUE;
        IF EXISTS (SELECT 1 FROM empregos.vagas WHERE url_canonica = v_canonica_gravar) THEN
          v_canonica_gravar := v_canonica || '#id=' || v_id_url || '&fonte=' || v_fonte_url;
          v_fonte_no_sufixo := TRUE;
        END IF;
      END IF;
      IF v_canonica_gravar !~* '^https?://[^[:space:]]+$' THEN
        RAISE EXCEPTION 'url_canonica invalida apos desambiguar';
      END IF;

      FOR v_tentativa IN 1..3 LOOP
        BEGIN
          INSERT INTO empregos.vagas (
            fonte, id_externo, url, url_canonica, hash_texto,
            empresa, cargo, nivel, modelo, cidade, uf, pais, tipo_contrato,
            salario_min, salario_max, moeda, aderencia, score_prefiltro,
            habilidades_pedidas, o_que_falta, como_candidatar, prazo,
            descricao, data_publicacao
          ) VALUES (
            v_fonte, v_id_externo, v_url, v_canonica_gravar, v_hash,
            v_empresa, v_cargo, v_nivel, v_modelo, v_cidade, v_uf, v_pais, v_contrato,
            v_smin_in, v_smax_in, v_moeda, v_ader_in, v_score_in,
            v_hab_in, v_falta_in, v_como, v_prazo_in,
            v_desc_in, v_pub_in
          )
          RETURNING id INTO v_id;
          v_acao := 'CADASTRADA';
          EXIT;
        EXCEPTION WHEN unique_violation THEN
          v_id := NULL;
          IF v_id_externo IS NOT NULL THEN
            SELECT id INTO v_id
            FROM empregos.vagas
            WHERE fonte = v_fonte AND id_externo = v_id_externo
            FOR UPDATE;
            IF FOUND THEN
              v_acao := 'REENCONTRADA';
              EXIT;
            END IF;
            IF NOT v_desambiguada THEN
              v_canonica_gravar := v_canonica || '#id=' || v_id_url;
              v_desambiguada := TRUE;
            ELSIF NOT v_fonte_no_sufixo THEN
              v_canonica_gravar := v_canonica || '#id=' || v_id_url || '&fonte=' || v_fonte_url;
              v_fonte_no_sufixo := TRUE;
            ELSE
              RAISE;
            END IF;
            IF v_canonica_gravar !~* '^https?://[^[:space:]]+$' THEN
              RAISE EXCEPTION 'url_canonica invalida apos desambiguar';
            END IF;
          ELSE
            SELECT * INTO v_row
            FROM empregos.vagas
            WHERE url_canonica = v_canonica
            FOR UPDATE;
            IF NOT FOUND THEN
              RAISE;
            END IF;
            IF empregos.fn_norm_texto(v_row.cargo) IS NOT DISTINCT FROM empregos.fn_norm_texto(v_cargo)
               AND empregos.fn_norm_texto(v_row.empresa) IS NOT DISTINCT FROM empregos.fn_norm_texto(v_empresa)
            THEN
              v_id := v_row.id;
              v_acao := 'REENCONTRADA';
            ELSE
              v_conflito := TRUE;
            END IF;
            EXIT;
          END IF;
        END;
      END LOOP;
    END IF;

    IF v_conflito THEN
      RETURN pg_catalog.jsonb_build_object(
        'ok', FALSE,
        'acao', 'CONFLITO_URL',
        'erro', 'CONFLITO_URL',
        'vaga_id', v_row.id,
        'url_canonica', v_row.url_canonica,
        'cargo_existente', v_row.cargo,
        'empresa_existente', v_row.empresa,
        'campos_alterados', '[]'::JSONB,
        'anuncio_similar_ids', pg_catalog.jsonb_build_array(v_row.id),
        'possivel_duplicata_id', NULL,
        'motivo', 'url_canonica ja pertence a outra vaga. Sem id_externo, so e permitido atualizar se cargo e empresa normalizados forem os mesmos. Nada foi gravado.'
      );
    END IF;

    IF v_id IS NULL OR v_acao IS NULL THEN
      RAISE EXCEPTION 'Nao foi possivel identificar o registro da vaga';
    END IF;

    IF v_acao = 'CADASTRADA' THEN
      v_campos := '[]'::JSONB;
    ELSE
      SELECT * INTO v_row FROM empregos.vagas WHERE id = v_id FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Nao foi possivel identificar o registro da vaga';
      END IF;

      v_campos := '[]'::JSONB;
      IF v_acao = 'ADOTADA' AND v_row.id_externo IS DISTINCT FROM v_id_externo THEN
        v_campos := v_campos || pg_catalog.jsonb_build_array('id_externo');
      END IF;
      v_desc := COALESCE(v_desc_in, v_row.descricao);
      v_hab := COALESCE(v_hab_in, v_row.habilidades_pedidas);
      v_falta := COALESCE(v_falta_in, v_row.o_que_falta);
      v_ader := COALESCE(v_ader_in, v_row.aderencia);
      v_score := COALESCE(v_score_in, v_row.score_prefiltro);
      v_smin := COALESCE(v_smin_in, v_row.salario_min);
      v_smax := COALESCE(v_smax_in, v_row.salario_max);
      v_prazo := COALESCE(v_prazo_in, v_row.prazo);
      v_pub := COALESCE(v_pub_in, v_row.data_publicacao);
      IF v_desc IS DISTINCT FROM v_row.descricao THEN
        v_campos := v_campos || pg_catalog.jsonb_build_array('descricao');
      END IF;
      IF v_ader IS DISTINCT FROM v_row.aderencia THEN
        v_campos := v_campos || pg_catalog.jsonb_build_array('aderencia');
      END IF;
      IF v_score IS DISTINCT FROM v_row.score_prefiltro THEN
        v_campos := v_campos || pg_catalog.jsonb_build_array('score_prefiltro');
      END IF;
      IF v_hab IS DISTINCT FROM v_row.habilidades_pedidas THEN
        v_campos := v_campos || pg_catalog.jsonb_build_array('habilidades_pedidas');
      END IF;
      IF v_falta IS DISTINCT FROM v_row.o_que_falta THEN
        v_campos := v_campos || pg_catalog.jsonb_build_array('o_que_falta');
      END IF;
      IF v_smin IS DISTINCT FROM v_row.salario_min THEN
        v_campos := v_campos || pg_catalog.jsonb_build_array('salario_min');
      END IF;
      IF v_smax IS DISTINCT FROM v_row.salario_max THEN
        v_campos := v_campos || pg_catalog.jsonb_build_array('salario_max');
      END IF;
      IF v_prazo IS DISTINCT FROM v_row.prazo THEN
        v_campos := v_campos || pg_catalog.jsonb_build_array('prazo');
      END IF;
      IF v_pub IS DISTINCT FROM v_row.data_publicacao THEN
        v_campos := v_campos || pg_catalog.jsonb_build_array('data_publicacao');
      END IF;

      UPDATE empregos.vagas AS v
      SET ultima_verificacao = pg_catalog.now(),
          atualizado_em = pg_catalog.now(),
          id_externo = CASE WHEN v_acao = 'ADOTADA' THEN v_id_externo ELSE v.id_externo END,
          descricao = v_desc,
          hash_texto = COALESCE(v_hash, v.hash_texto),
          aderencia = v_ader,
          score_prefiltro = v_score,
          habilidades_pedidas = v_hab,
          o_que_falta = v_falta,
          salario_min = v_smin,
          salario_max = v_smax,
          prazo = v_prazo,
          data_publicacao = v_pub
      WHERE v.id = v_id;
      -- Nao altera cargo, empresa, url, url_canonica, fonte,
      -- status_notificacao, status_candidatura, status_disponibilidade,
      -- data_envio, data_inscricao, observacoes nem comprovante_inscricao.
    END IF;

    SELECT COALESCE(pg_catalog.jsonb_agg(s.id ORDER BY s.id), '[]'::JSONB)
      INTO v_similares
    FROM (
      SELECT v.id
      FROM empregos.vagas v
      WHERE v.id <> v_id
        AND (
          v.url_canonica = v_canonica
          OR pg_catalog.starts_with(v.url_canonica, v_canonica || '#id=')
        )
      ORDER BY v.id
      LIMIT 50
    ) s;

    v_duplicada := NULL;
    IF v_hash IS NOT NULL THEN
      SELECT id INTO v_duplicada
      FROM empregos.vagas
      WHERE id <> v_id AND hash_texto = v_hash
      ORDER BY id
      LIMIT 1;
    END IF;

    RETURN (
      SELECT pg_catalog.jsonb_build_object(
        'ok', TRUE,
        'acao', v_acao,
        'vaga_id', v.id,
        'status_notificacao', v.status_notificacao,
        'status_candidatura', v.status_candidatura,
        'possivel_duplicata_id', v_duplicada,
        'anuncio_similar_ids', v_similares,
        'campos_alterados', v_campos,
        'url_canonica', v.url_canonica
      )
      FROM empregos.vagas v
      WHERE v.id = v_id
    );
  END;
  $fn$;
  $ddl$;

  EXECUTE $ddl$
  COMMENT ON FUNCTION empregos.mcp_salvar_vaga(JSONB) IS
    'Salva ou reencontra vaga. Com id_externo, a identidade e fonte+id_externo; URL repetida com outro id cria linha nova (url_canonica base#id=<id_externo>). Sem id_externo, so atualiza se cargo e empresa normalizados coincidirem; senao retorna ok=false e acao CONFLITO_URL, sem gravar. Linha legada sem id e adotada (acao ADOTADA) quando fonte, URL e cargo normalizado coincidem. Retorno inclui campos_alterados e anuncio_similar_ids.';
  $ddl$;

  EXECUTE $ddl$
  COMMENT ON COLUMN empregos.vagas.url_canonica IS
    'Endereco normalizado e UNIQUE. Na entrada, o servidor remove o fragmento # do portal e barras finais; o agente deve remover parametros de rastreamento (utm_*, gclid). Se id_externo vier preenchido e essa URL base ja for de outra vaga, a linha nova grava url_canonica como base#id=<id_externo>, para nao sobrescrever a vaga existente. Esse sufixo e desambiguacao interna, nao a rota do portal. Sem id_externo, a mesma URL so reencontra a vaga se cargo e empresa normalizados coincidirem; senao a funcao retorna CONFLITO_URL e nao grava. | Tipo: TEXT.';
  $ddl$;

  -- A regra lida pelo agente em descrever_banco fica junto da funcao.
  -- Preserva o texto de comprovante publicado pela migracao 030.
  EXECUTE $ddl$
  CREATE OR REPLACE FUNCTION empregos.mcp_descrever_schema()
  RETURNS JSONB
  LANGUAGE SQL
  STABLE
  SECURITY DEFINER
  SET search_path = pg_catalog, empregos
  AS $query$
  WITH tables AS (
     SELECT c.oid, c.relname
     FROM pg_catalog.pg_class c
     JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'empregos' AND c.relname IN ('vagas','vagas_status_hist') AND c.relkind IN ('r','p')
  )
  SELECT pg_catalog.jsonb_build_object(
   'projeto', 'GAQ Jobs',
   'banco', pg_catalog.current_database(),
   'schema', 'empregos',
   'versao_documentacao', '2.2',
   'orientacao', 'Use somente as funcoes MCP, nao SQL direto. Comentarios sao documentacao; restricoes reais sao aplicadas pelo esquema e pelas funcoes.',
   'tabelas', COALESCE((
     SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'nome', t.relname,
        'descricao', pg_catalog.obj_description(t.oid, 'pg_class'),
        'colunas', (SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
            'nome', a.attname,
            'tipo', pg_catalog.format_type(a.atttypid, a.atttypmod),
            'nao_nulo', a.attnotnull,
            'padrao', pg_catalog.pg_get_expr(d.adbin, d.adrelid),
            'descricao', pg_catalog.col_description(t.oid, a.attnum)
        ) ORDER BY a.attnum)
        FROM pg_catalog.pg_attribute a
        LEFT JOIN pg_catalog.pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
        WHERE a.attrelid = t.oid AND a.attnum > 0 AND NOT a.attisdropped)
     ) ORDER BY t.relname) FROM tables t
   ), '[]'::JSONB),
   'ferramentas', pg_catalog.jsonb_build_array(
     pg_catalog.jsonb_build_object('nome','salvar_vaga','obrigatorios', pg_catalog.jsonb_build_array('fonte','url','empresa','cargo'),'funcao','empregos.mcp_salvar_vaga(jsonb)','regra','Com id_externo, a identidade e fonte+id_externo: outro id_externo e sempre vaga nova, mesmo na mesma URL. Se a url_canonica base ja existe, a nova linha usa url_canonica base#id=<id_externo> (e &fonte= so se esse sufixo tambem existir). Linha legada sem id_externo, mesma fonte, mesma URL e mesmo cargo normalizado (fn_norm_texto: caixa, espacos e acentos) e adotada: acao ADOTADA e preenche id_externo, sem trocar cargo, empresa, status ou observacoes. Sem id_externo, a URL so atualiza se cargo E empresa normalizados coincidirem; caso contrario ok=false, acao CONFLITO_URL, nada e gravado. Retorno traz campos_alterados (so conteudo que mudou: id_externo, descricao, aderencia, score_prefiltro, habilidades_pedidas, o_que_falta, salario_min, salario_max, prazo, data_publicacao) e anuncio_similar_ids (outras vagas da mesma URL base, outra requisicao, no maximo 50). possivel_duplicata_id continua sendo apenas outra vaga com o mesmo hash de texto, e nao significa a mesma requisicao. Nunca envia status no cadastro.'),
     pg_catalog.jsonb_build_object('nome','consultar_vagas','funcao','empregos.mcp_consultar_vagas(jsonb)','filtros',pg_catalog.jsonb_build_array('id','termo','status','fonte','modelo','nivel','aderencia_min','apenas_nao_enviadas','limite','offset'),'regra','Limite 1..50; status NOVA/ENVIADA e notificacao, outros status sao candidatura.'),
     pg_catalog.jsonb_build_object('nome','atualizar_status_vaga','funcao','empregos.mcp_atualizar_status(jsonb)','status_permitidos', pg_catalog.jsonb_build_array('NOVA','ENVIADA','NAO_AVALIADA','INTERESSE','DESCARTADA','INSCRITO','EM_PROCESSO','ENTREVISTA','TESTE_TECNICO','OFERTA','REPROVADO','CONTRATADO','DESCONHECIDA','ATIVA','EXPIRADA'),'regra','Campos: NOTIFICACAO, CANDIDATURA, DISPONIBILIDADE. NOVA para ENVIADA automatica apos comunicar. CANDIDATURA exige origem PEDIDO_USUARIO ou EMAIL e evidencia. EMAIL exige gmail_message_id, email_remetente e email_assunto; essas provas sao declaradas pelo Grok, nao verificadas pelo banco. A mesma mensagem nao justifica outra vaga ou outro status, inclusive quando so registra comprovante. DISPONIBILIDADE permite VERIFICACAO_SITE com evidencia. Se CANDIDATURA ja esta INSCRITO e comprovante_inscricao esta vazio (NULL ou branco), a mesma chamada com comprovante_inscricao, origem PEDIDO_USUARIO ou EMAIL e evidencia preenche o comprovante, mantem o status e retorna acao COMPROVANTE_REGISTRADO. Se o comprovante ja tem conteudo, ele e imutavel pelo agente: ok=false e acao COMPROVANTE_JA_EXISTENTE, sem alterar o texto. Correcao de comprovante existente e manual, pelo usuario, direto no banco. Nao ha origem que autorize o MCP a substituir. A funcao nao altera observacoes.'),
     pg_catalog.jsonb_build_object('nome','descrever_banco','funcao','empregos.mcp_descrever_schema()','regra','Somente leitura de metadados das tabelas empregos.vagas e empregos.vagas_status_hist.')
   )
  );
  $query$;
  $ddl$;

  REVOKE ALL ON FUNCTION empregos.mcp_salvar_vaga(JSONB) FROM PUBLIC;
  GRANT EXECUTE ON FUNCTION empregos.mcp_salvar_vaga(JSONB) TO gaq_jobs_grok;
  REVOKE ALL ON FUNCTION empregos.mcp_descrever_schema() FROM PUBLIC;
  GRANT EXECUTE ON FUNCTION empregos.mcp_descrever_schema() TO gaq_jobs_grok;
END;
$migracao$;

-- Conferencia opcional, em outra execucao, sem manter dados de teste:
-- psql -v ON_ERROR_STOP=1 -d gaq -f db/040_dedupe_salvar_vaga_verificar.sql
