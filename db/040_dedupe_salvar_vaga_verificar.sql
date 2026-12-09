-- Verificacao da deduplicacao de mcp_salvar_vaga (DEDUPE_V2).
-- Nao e migracao: nao entra no migrador nem no init do laboratorio.
-- Execute depois de db/040_dedupe_salvar_vaga_whodb.sql, no database gaq:
--   psql -v ON_ERROR_STOP=1 -d gaq -f db/040_dedupe_salvar_vaga_verificar.sql
-- A transacao termina com ROLLBACK. O bloco tambem apaga as vagas de teste
-- antes de sair, para o caso de o cliente confirmar a transacao.

BEGIN;

DO $verifica$
DECLARE
  v_base TEXT := 'https://example.invalid/seniorx';
  v_id_sap TEXT := '405b68d9-d20b-4973-a757-ba4ef57871ad';
  v_id_co TEXT := '42282aa1-d437-4a33-9164-31f6725c3af5';
  v_id_terceira TEXT := 'cccccccc-cccc-cccc-cccc-cccccccccccc';
  v_a BIGINT;
  v_b BIGINT;
  v_c BIGINT;
  v_legado BIGINT;
  v_fonte_antiga BIGINT;
  v_merge BIGINT;
  v_empresa BIGINT;
  v_h1 BIGINT;
  v_h2 BIGINT;
  v_grok BIGINT;
  v_sufixo_base BIGINT;
  v_sufixo_id BIGINT;
  v_n INTEGER;
  v_desc TEXT;
  v_hab TEXT;
  v_falta TEXT;
  v_ader SMALLINT;
  v_prazo DATE;
  v_obs TEXT;
  v_status TEXT;
  v_empresa_lida TEXT;
  v_cargo_lido TEXT;
  v_id_ext TEXT;
  v_url TEXT;
  v_canonica TEXT;
  v_visto TIMESTAMPTZ := TIMESTAMPTZ '2020-01-02 03:04:05+00';
  v_visto_lido TIMESTAMPTZ;
  r JSONB;
BEGIN
  IF current_database() <> 'gaq' THEN
    RAISE EXCEPTION 'ABORTADO: banco esperado gaq; conectado em %', current_database();
  END IF;
  IF pg_catalog.strpos(
       pg_catalog.pg_get_functiondef('empregos.mcp_salvar_vaga(jsonb)'::regprocedure),
       'DEDUPE_V2'
     ) = 0
     OR pg_catalog.strpos(
       pg_catalog.pg_get_functiondef('empregos.mcp_salvar_vaga(jsonb)'::regprocedure),
       'CONFLITO_URL'
     ) = 0
     OR pg_catalog.to_regprocedure('empregos.fn_norm_texto(text)') IS NULL
  THEN
    RAISE EXCEPTION 'FALHA: aplique db/040_dedupe_salvar_vaga_whodb.sql antes desta verificacao';
  END IF;
  IF empregos.fn_norm_texto('  São   Paulo ') IS DISTINCT FROM 'sao paulo' THEN
    RAISE EXCEPTION 'FALHA: fn_norm_texto nao juntou caixa, acento e espacos';
  END IF;
  IF empregos.fn_fragmento_seguro(v_id_co) IS DISTINCT FROM v_id_co
     OR empregos.fn_fragmento_seguro('A B') IS DISTINCT FROM 'A%20B'
  THEN
    RAISE EXCEPTION 'FALHA: fn_fragmento_seguro alterou id seguro ou nao codificou espaco';
  END IF;
  IF NOT pg_catalog.has_function_privilege(
       'gaq_jobs_grok', 'empregos.mcp_salvar_vaga(jsonb)', 'EXECUTE')
  THEN
    RAISE EXCEPTION 'FALHA: gaq_jobs_grok sem EXECUTE em mcp_salvar_vaga';
  END IF;

  DELETE FROM empregos.vagas
  WHERE url_canonica LIKE 'https://example.invalid/gaq-dedupe-%'
     OR url_canonica LIKE 'https://example.invalid/seniorx%'
     OR url LIKE 'https://example.invalid/gaq-dedupe-%'
     OR url LIKE 'https://example.invalid/seniorx%';

  -- Mesma URL de SPA (fragmento #) e id_externo diferente: vaga nova, sem
  -- sobrescrever a que ja estava na URL base. Reproduz o incidente NTT/Senior X.
  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'Senior X',
    'url', v_base || '#/job/' || v_id_sap,
    'empresa', 'NTT DATA Business Solutions',
    'cargo', 'SAP PP/PM/QM',
    'id_externo', v_id_sap,
    'descricao', 'Descricao SAP original',
    'habilidades_pedidas', 'PP, PM, QM',
    'o_que_falta', 'experiencia PP',
    'aderencia', 70,
    'prazo', '2026-06-01'
  ));
  IF (r->>'ok')::boolean IS DISTINCT FROM TRUE
     OR r->>'acao' IS DISTINCT FROM 'CADASTRADA'
     OR r->>'url_canonica' IS DISTINCT FROM v_base
     OR r->'campos_alterados' IS DISTINCT FROM '[]'::jsonb
     OR r->'anuncio_similar_ids' IS DISTINCT FROM '[]'::jsonb
     OR r->>'possivel_duplicata_id' IS NOT NULL
  THEN
    RAISE EXCEPTION 'FALHA: primeira vaga da URL livre deveria ser CADASTRADA na base: %', r;
  END IF;
  v_a := (r->>'vaga_id')::BIGINT;

  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'Senior X',
    'url', v_base || '#/job/' || v_id_co,
    'empresa', 'NTT DATA Business Solutions',
    'cargo', 'Consultor(a) CO - Pleno (AMS)',
    'id_externo', v_id_co,
    'descricao', 'Descricao CO que nao pode cair na vaga SAP',
    'habilidades_pedidas', 'CO, AMS',
    'o_que_falta', 'modulo CO',
    'aderencia', 40,
    'prazo', '2026-12-31'
  ));
  IF (r->>'ok')::boolean IS DISTINCT FROM TRUE
     OR r->>'acao' IS DISTINCT FROM 'CADASTRADA'
     OR r->>'url_canonica' IS DISTINCT FROM v_base || '#id=' || v_id_co
     OR NOT (r->'anuncio_similar_ids' @> pg_catalog.jsonb_build_array(v_a))
     OR r->>'possivel_duplicata_id' IS NOT NULL
  THEN
    RAISE EXCEPTION 'FALHA: outro id_externo na mesma URL deveria criar linha nova: %', r;
  END IF;
  v_b := (r->>'vaga_id')::BIGINT;
  IF v_b = v_a THEN
    RAISE EXCEPTION 'FALHA: a vaga CO reutilizou o id da vaga SAP';
  END IF;

  SELECT descricao, habilidades_pedidas, o_que_falta, aderencia, prazo, id_externo, url_canonica
    INTO v_desc, v_hab, v_falta, v_ader, v_prazo, v_id_ext, v_canonica
  FROM empregos.vagas WHERE id = v_a;
  IF v_desc IS DISTINCT FROM 'Descricao SAP original'
     OR v_hab IS DISTINCT FROM 'PP, PM, QM'
     OR v_falta IS DISTINCT FROM 'experiencia PP'
     OR v_ader IS DISTINCT FROM 70
     OR v_prazo IS DISTINCT FROM DATE '2026-06-01'
     OR v_id_ext IS DISTINCT FROM v_id_sap
     OR v_canonica IS DISTINCT FROM v_base
  THEN
    RAISE EXCEPTION 'FALHA: a vaga SAP foi alterada ao salvar a vaga CO';
  END IF;

  SELECT count(*) INTO v_n
  FROM empregos.vagas
  WHERE fonte = 'Senior X' AND id_externo IN (v_id_sap, v_id_co);
  IF v_n <> 2 THEN
    RAISE EXCEPTION 'FALHA: esperava 2 vagas Senior X distintas, veio %', v_n;
  END IF;

  -- Mesmo id_externo atualiza a mesma linha e lista os campos que mudaram.
  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'Senior X',
    'url', v_base || '#/job/' || v_id_co,
    'empresa', 'NTT DATA Business Solutions',
    'cargo', 'Consultor(a) CO - Pleno (AMS)',
    'id_externo', v_id_co,
    'descricao', 'Descricao CO revisada',
    'habilidades_pedidas', 'CO, AMS',
    'o_que_falta', 'modulo CO',
    'aderencia', 55,
    'prazo', '2026-12-31'
  ));
  IF (r->>'ok')::boolean IS DISTINCT FROM TRUE
     OR r->>'acao' IS DISTINCT FROM 'REENCONTRADA'
     OR (r->>'vaga_id')::BIGINT IS DISTINCT FROM v_b
     OR r->'campos_alterados' IS DISTINCT FROM '["descricao","aderencia"]'::jsonb
     OR r->>'url_canonica' IS DISTINCT FROM v_base || '#id=' || v_id_co
  THEN
    RAISE EXCEPTION 'FALHA: mesmo id_externo deveria atualizar e listar campos: %', r;
  END IF;
  SELECT descricao, aderencia INTO v_desc, v_ader FROM empregos.vagas WHERE id = v_a;
  IF v_desc IS DISTINCT FROM 'Descricao SAP original' OR v_ader IS DISTINCT FROM 70 THEN
    RAISE EXCEPTION 'FALHA: atualizar a vaga CO alterou a vaga SAP';
  END IF;

  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'Senior X',
    'url', 'https://example.invalid/outro-lugar/' || v_id_co,
    'empresa', 'NTT DATA Business Solutions',
    'cargo', 'Consultor(a) CO - Pleno (AMS)',
    'id_externo', v_id_co,
    'descricao', 'Descricao CO revisada',
    'aderencia', 55,
    'prazo', '2026-07-15'
  ));
  IF (r->>'ok')::boolean IS DISTINCT FROM TRUE
     OR r->>'acao' IS DISTINCT FROM 'REENCONTRADA'
     OR (r->>'vaga_id')::BIGINT IS DISTINCT FROM v_b
     OR r->'campos_alterados' IS DISTINCT FROM '["prazo"]'::jsonb
     OR r->>'url_canonica' IS DISTINCT FROM v_base || '#id=' || v_id_co
  THEN
    RAISE EXCEPTION 'FALHA: mesmo id_externo em outra URL nao pode trocar de linha nem de canonica: %', r;
  END IF;
  IF EXISTS (
    SELECT 1 FROM empregos.vagas
    WHERE url_canonica = 'https://example.invalid/outro-lugar/' || v_id_co
  ) THEN
    RAISE EXCEPTION 'FALHA: a URL nova do mesmo id_externo virou outra vaga';
  END IF;

  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'Senior X',
    'url', v_base || '#/job/' || v_id_co,
    'empresa', 'NTT DATA Business Solutions',
    'cargo', 'Consultor(a) CO - Pleno (AMS)',
    'id_externo', v_id_co,
    'descricao', 'Descricao CO revisada',
    'aderencia', 55,
    'prazo', '2026-07-15'
  ));
  IF r->>'acao' IS DISTINCT FROM 'REENCONTRADA'
     OR r->'campos_alterados' IS DISTINCT FROM '[]'::jsonb
  THEN
    RAISE EXCEPTION 'FALHA: reenvio identico deveria ter campos_alterados vazio: %', r;
  END IF;

  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'Senior X',
    'url', v_base || '#/job/' || v_id_terceira,
    'empresa', 'NTT DATA Business Solutions',
    'cargo', 'Analista FI',
    'id_externo', v_id_terceira,
    'descricao', 'Terceira requisicao'
  ));
  v_c := (r->>'vaga_id')::BIGINT;
  IF r->>'acao' IS DISTINCT FROM 'CADASTRADA'
     OR r->>'url_canonica' IS DISTINCT FROM v_base || '#id=' || v_id_terceira
     OR NOT (r->'anuncio_similar_ids' @> pg_catalog.jsonb_build_array(v_a))
     OR NOT (r->'anuncio_similar_ids' @> pg_catalog.jsonb_build_array(v_b))
     OR (r->>'vaga_id')::BIGINT IN (v_a, v_b)
  THEN
    RAISE EXCEPTION 'FALHA: terceira requisicao na mesma URL nao ficou separada: %', r;
  END IF;

  -- Legado sem id_externo e com o mesmo cargo normalizado e adotado.
  INSERT INTO empregos.vagas (
    fonte, url, url_canonica, empresa, cargo, descricao,
    habilidades_pedidas, status_candidatura, observacoes, ultima_verificacao
  ) VALUES (
    'PORTAL', 'https://example.invalid/gaq-dedupe-legado',
    'https://example.invalid/gaq-dedupe-legado', 'Exemplo', 'Analista Sênior',
    'texto legado', 'SAP', 'INTERESSE', 'nota pessoal', v_visto
  ) RETURNING id INTO v_legado;

  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'PORTAL',
    'url', 'https://example.invalid/gaq-dedupe-legado#/vaga/1',
    'empresa', 'Outra Empresa',
    'cargo', 'analista   senior',
    'id_externo', 'legado-001',
    'descricao', 'texto novo'
  ));
  IF (r->>'ok')::boolean IS DISTINCT FROM TRUE
     OR r->>'acao' IS DISTINCT FROM 'ADOTADA'
     OR (r->>'vaga_id')::BIGINT IS DISTINCT FROM v_legado
     OR r->'campos_alterados' IS DISTINCT FROM '["id_externo","descricao"]'::jsonb
     OR r->>'url_canonica' IS DISTINCT FROM 'https://example.invalid/gaq-dedupe-legado'
  THEN
    RAISE EXCEPTION 'FALHA: legado sem id deveria ser adotado: %', r;
  END IF;
  SELECT id_externo, descricao, habilidades_pedidas, empresa, cargo,
         status_candidatura, observacoes, url_canonica
    INTO v_id_ext, v_desc, v_hab, v_empresa_lida, v_cargo_lido, v_status, v_obs, v_canonica
  FROM empregos.vagas WHERE id = v_legado;
  IF v_id_ext IS DISTINCT FROM 'legado-001'
     OR v_desc IS DISTINCT FROM 'texto novo'
     OR v_hab IS DISTINCT FROM 'SAP'
     OR v_empresa_lida IS DISTINCT FROM 'Exemplo'
     OR v_cargo_lido IS DISTINCT FROM 'Analista Sênior'
     OR v_status IS DISTINCT FROM 'INTERESSE'
     OR v_obs IS DISTINCT FROM 'nota pessoal'
     OR v_canonica IS DISTINCT FROM 'https://example.invalid/gaq-dedupe-legado'
  THEN
    RAISE EXCEPTION 'FALHA: adocao alterou empresa, cargo, status, observacoes ou habilidades';
  END IF;
  SELECT count(*) INTO v_n
  FROM empregos.vagas
  WHERE url_canonica = 'https://example.invalid/gaq-dedupe-legado'
     OR url_canonica LIKE 'https://example.invalid/gaq-dedupe-legado#id=%';
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'FALHA: adocao criou outra linha, total %', v_n;
  END IF;

  -- Outra fonte nao herda o id: a linha antiga permanece sem id_externo.
  INSERT INTO empregos.vagas (
    fonte, url, url_canonica, empresa, cargo, descricao, ultima_verificacao
  ) VALUES (
    'OUTRA', 'https://example.invalid/gaq-dedupe-fonte',
    'https://example.invalid/gaq-dedupe-fonte', 'Exemplo', 'Analista Fiscal',
    'texto da outra fonte', v_visto
  ) RETURNING id INTO v_fonte_antiga;

  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'PORTAL',
    'url', 'https://example.invalid/gaq-dedupe-fonte',
    'empresa', 'Exemplo',
    'cargo', 'Analista Fiscal',
    'id_externo', 'fonte-1',
    'descricao', 'texto do portal'
  ));
  IF r->>'acao' IS DISTINCT FROM 'CADASTRADA'
     OR (r->>'vaga_id')::BIGINT = v_fonte_antiga
     OR r->>'url_canonica' IS DISTINCT FROM 'https://example.invalid/gaq-dedupe-fonte#id=fonte-1'
  THEN
    RAISE EXCEPTION 'FALHA: fonte diferente nao deveria adotar a linha legada: %', r;
  END IF;
  SELECT id_externo, descricao, ultima_verificacao
    INTO v_id_ext, v_desc, v_visto_lido
  FROM empregos.vagas WHERE id = v_fonte_antiga;
  IF v_id_ext IS NOT NULL
     OR v_desc IS DISTINCT FROM 'texto da outra fonte'
     OR v_visto_lido IS DISTINCT FROM v_visto
  THEN
    RAISE EXCEPTION 'FALHA: a linha da outra fonte foi alterada';
  END IF;

  -- Sem id_externo: casa URL quando cargo e empresa normalizados coincidem.
  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'PORTAL',
    'url', 'https://example.invalid/gaq-dedupe-merge/',
    'empresa', 'São Paulo Ltda',
    'cargo', 'Analista Fiscal',
    'descricao', 'um'
  ));
  v_merge := (r->>'vaga_id')::BIGINT;
  IF r->>'acao' IS DISTINCT FROM 'CADASTRADA'
     OR r->>'url_canonica' IS DISTINCT FROM 'https://example.invalid/gaq-dedupe-merge'
  THEN
    RAISE EXCEPTION 'FALHA: cadastro sem id na URL livre: %', r;
  END IF;
  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'PORTAL',
    'url', 'https://example.invalid/gaq-dedupe-merge',
    'empresa', 'sao paulo ltda',
    'cargo', 'analista   fiscal',
    'descricao', 'dois'
  ));
  IF r->>'acao' IS DISTINCT FROM 'REENCONTRADA'
     OR (r->>'vaga_id')::BIGINT IS DISTINCT FROM v_merge
     OR r->'campos_alterados' IS DISTINCT FROM '["descricao"]'::jsonb
  THEN
    RAISE EXCEPTION 'FALHA: sem id, cargo e empresa normalizados deveriam atualizar: %', r;
  END IF;

  UPDATE empregos.vagas
  SET observacoes = 'nao mexer', ultima_verificacao = v_visto
  WHERE id = v_merge;
  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'PORTAL',
    'url', 'https://example.invalid/gaq-dedupe-merge',
    'empresa', 'sao paulo ltda',
    'cargo', 'Outro Cargo',
    'descricao', 'nao pode gravar'
  ));
  IF (r->>'ok')::boolean IS DISTINCT FROM FALSE
     OR r->>'acao' IS DISTINCT FROM 'CONFLITO_URL'
     OR r->>'erro' IS DISTINCT FROM 'CONFLITO_URL'
     OR (r->>'vaga_id')::BIGINT IS DISTINCT FROM v_merge
     OR r->'campos_alterados' IS DISTINCT FROM '[]'::jsonb
     OR r->'anuncio_similar_ids' IS DISTINCT FROM pg_catalog.jsonb_build_array(v_merge)
  THEN
    RAISE EXCEPTION 'FALHA: cargo diferente sem id_externo deveria ser CONFLITO_URL: %', r;
  END IF;
  SELECT count(*) INTO v_n FROM empregos.vagas
  WHERE url_canonica = 'https://example.invalid/gaq-dedupe-merge'
     OR url_canonica LIKE 'https://example.invalid/gaq-dedupe-merge#id=%';
  SELECT descricao, observacoes, ultima_verificacao
    INTO v_desc, v_obs, v_visto_lido
  FROM empregos.vagas WHERE id = v_merge;
  IF v_n <> 1
     OR v_desc IS DISTINCT FROM 'dois'
     OR v_obs IS DISTINCT FROM 'nao mexer'
     OR v_visto_lido IS DISTINCT FROM v_visto
  THEN
    RAISE EXCEPTION 'FALHA: CONFLITO_URL gravou ou alterou a vaga existente';
  END IF;

  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'PORTAL',
    'url', 'https://example.invalid/gaq-dedupe-empresa',
    'empresa', 'Empresa A',
    'cargo', 'Analista Fiscal',
    'descricao', 'empresa A'
  ));
  v_empresa := (r->>'vaga_id')::BIGINT;
  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'PORTAL',
    'url', 'https://example.invalid/gaq-dedupe-empresa',
    'empresa', 'Empresa B',
    'cargo', 'Analista Fiscal',
    'descricao', 'empresa B'
  ));
  IF r->>'acao' IS DISTINCT FROM 'CONFLITO_URL'
     OR (r->>'vaga_id')::BIGINT IS DISTINCT FROM v_empresa
  THEN
    RAISE EXCEPTION 'FALHA: empresa diferente sem id_externo deveria ser CONFLITO_URL: %', r;
  END IF;
  SELECT descricao INTO v_desc FROM empregos.vagas WHERE id = v_empresa;
  IF v_desc IS DISTINCT FROM 'empresa A' THEN
    RAISE EXCEPTION 'FALHA: CONFLITO_URL de empresa alterou a descricao';
  END IF;

  -- Hash parecido nao e a mesma coisa que outra requisicao na mesma URL.
  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'PORTAL',
    'url', 'https://example.invalid/gaq-dedupe-hash-1',
    'empresa', 'Mesma',
    'cargo', 'Mesmo Cargo',
    'id_externo', 'hash-1',
    'descricao', 'texto igual'
  ));
  v_h1 := (r->>'vaga_id')::BIGINT;
  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'PORTAL',
    'url', 'https://example.invalid/gaq-dedupe-hash-2',
    'empresa', 'Mesma',
    'cargo', 'Mesmo Cargo',
    'id_externo', 'hash-2',
    'descricao', 'texto igual'
  ));
  v_h2 := (r->>'vaga_id')::BIGINT;
  IF (r->>'possivel_duplicata_id')::BIGINT IS DISTINCT FROM v_h1
     OR r->'anuncio_similar_ids' IS DISTINCT FROM '[]'::jsonb
     OR v_h2 = v_h1
  THEN
    RAISE EXCEPTION 'FALHA: hash igual em outra URL deveria ser possivel_duplicata, nao anuncio similar: %', r;
  END IF;

  BEGIN
    PERFORM empregos.mcp_salvar_vaga('{}'::jsonb);
    RAISE EXCEPTION 'FALHA: JSON sem campos obrigatorios deveria falhar';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%obrigatorios%' THEN
      RAISE;
    END IF;
  END;

  BEGIN
    PERFORM empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
      'fonte', 'PORTAL', 'url', 'nao-e-url', 'empresa', 'E', 'cargo', 'C'
    ));
    RAISE EXCEPTION 'FALHA: URL invalida deveria falhar';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%URL invalida%' THEN
      RAISE;
    END IF;
  END;

  -- base e #id= ja ocupados por outras fontes: o sufixo ganha &fonte=.
  INSERT INTO empregos.vagas (fonte, url, url_canonica, empresa, cargo, id_externo)
  VALUES (
    'OCUPA', 'https://example.invalid/gaq-dedupe-sufixo',
    'https://example.invalid/gaq-dedupe-sufixo', 'Exemplo', 'Cargo base', 'outro-id'
  ) RETURNING id INTO v_sufixo_base;
  INSERT INTO empregos.vagas (fonte, url, url_canonica, empresa, cargo, id_externo)
  VALUES (
    'OUTRA', 'https://example.invalid/gaq-dedupe-sufixo',
    'https://example.invalid/gaq-dedupe-sufixo#id=mesmo-id', 'Exemplo', 'Cargo id', 'mesmo-id'
  ) RETURNING id INTO v_sufixo_id;
  r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
    'fonte', 'PORTAL',
    'url', 'https://example.invalid/gaq-dedupe-sufixo#/job/1',
    'empresa', 'Exemplo',
    'cargo', 'Cargo portal',
    'id_externo', 'mesmo-id',
    'descricao', 'nao misturar'
  ));
  IF r->>'acao' IS DISTINCT FROM 'CADASTRADA'
     OR (r->>'vaga_id')::BIGINT IN (v_sufixo_base, v_sufixo_id)
     OR r->>'url_canonica' IS DISTINCT FROM
        'https://example.invalid/gaq-dedupe-sufixo#id=mesmo-id&fonte=PORTAL'
  THEN
    RAISE EXCEPTION 'FALHA: colisao de #id= deveria usar o sufixo de fonte: %', r;
  END IF;
  SELECT descricao INTO v_desc FROM empregos.vagas WHERE id = v_sufixo_id;
  IF v_desc IS NOT NULL THEN
    RAISE EXCEPTION 'FALHA: o sufixo de fonte alterou a vaga que ja tinha esse id';
  END IF;

  BEGIN
    SET LOCAL ROLE gaq_jobs_grok;
    r := empregos.mcp_salvar_vaga(pg_catalog.jsonb_build_object(
      'fonte', 'PORTAL',
      'url', 'https://example.invalid/gaq-dedupe-grok',
      'empresa', 'Exemplo',
      'cargo', 'Cargo grok',
      'id_externo', 'grok-1'
    ));
    RESET ROLE;
  EXCEPTION WHEN OTHERS THEN
    RESET ROLE;
    RAISE;
  END;
  IF r->>'acao' IS DISTINCT FROM 'CADASTRADA' THEN
    RAISE EXCEPTION 'FALHA: gaq_jobs_grok nao conseguiu salvar: %', r;
  END IF;
  v_grok := (r->>'vaga_id')::BIGINT;
  SELECT url INTO v_url FROM empregos.vagas WHERE id = v_grok;
  IF v_url IS DISTINCT FROM 'https://example.invalid/gaq-dedupe-grok' THEN
    RAISE EXCEPTION 'FALHA: a URL original da vaga do grok nao foi preservada';
  END IF;

  IF (empregos.mcp_descrever_schema() ->> 'versao_documentacao') IS DISTINCT FROM '2.2'
     OR pg_catalog.strpos(empregos.mcp_descrever_schema()::text, 'CONFLITO_URL') = 0
     OR pg_catalog.strpos(empregos.mcp_descrever_schema()::text, 'campos_alterados') = 0
     OR pg_catalog.strpos(empregos.mcp_descrever_schema()::text, 'anuncio_similar_ids') = 0
     OR pg_catalog.strpos(empregos.mcp_descrever_schema()::text, 'COMPROVANTE_REGISTRADO') = 0
     OR pg_catalog.strpos(empregos.mcp_descrever_schema()::text, 'COMPROVANTE_JA_EXISTENTE') = 0
  THEN
    RAISE EXCEPTION 'FALHA: descrever_schema nao esta na versao 2.2 com CONFLITO_URL e a regra de comprovante';
  END IF;
  IF pg_catalog.strpos(
       COALESCE(pg_catalog.col_description('empregos.vagas'::regclass, (
         SELECT a.attnum FROM pg_catalog.pg_attribute a
         WHERE a.attrelid = 'empregos.vagas'::regclass
           AND a.attname = 'url_canonica' AND NOT a.attisdropped
       )), ''),
       'CONFLITO_URL'
     ) = 0
  THEN
    RAISE EXCEPTION 'FALHA: comentario de url_canonica nao explica CONFLITO_URL';
  END IF;
  IF pg_catalog.to_regclass('empregos.vagas_campo_hist') IS NOT NULL THEN
    RAISE EXCEPTION 'FALHA: nao deveria existir historico de campos';
  END IF;

  DELETE FROM empregos.vagas
  WHERE url_canonica LIKE 'https://example.invalid/gaq-dedupe-%'
     OR url_canonica LIKE 'https://example.invalid/seniorx%'
     OR url LIKE 'https://example.invalid/gaq-dedupe-%'
     OR url LIKE 'https://example.invalid/seniorx%';
END;
$verifica$;

ROLLBACK;
