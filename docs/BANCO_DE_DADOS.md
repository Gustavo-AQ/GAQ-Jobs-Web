# Banco de dados — GAQ Jobs Web

> Documentação técnica da estrutura versionada em `db/`, conferida nos scripts da branch `main` em novembro de 2026. **A definição SQL e as restrições efetivamente aplicadas no PostgreSQL prevalecem sobre este texto.**

## 1. Visão geral

- SGBD: **PostgreSQL 18**.
- Database: **`gaq`**; schema: **`empregos`**.
- O database pode coexistir com outras aplicações, pois os objetos deste projeto ficam no schema `empregos`.
- O site React não acessa SQL diretamente: usa a API FastAPI.
- O n8n/MCP consulta e atualiza vagas por funções PostgreSQL específicas, em vez de receber permissões irrestritas sobre as tabelas.

**Objetos de dados:** `empregos.vagas`, `empregos.vagas_status_hist`, `empregos.web_usuarios`, `empregos.web_sessoes` e `empregos.web_login_tentativas`.

**Objeto de documentação:** [Diagrama entidade-relacionamento](DIAGRAMA_ER.md).

## 2. Instalações e responsabilidade de cada Compose

| Arquivo | Database `gaq` | Schema/tabelas | Web/API | Uso |
|---|---|---|---|---|
| `compose.yaml` | Deve existir | Devem existir | Sim | Produção da Oracle, reaproveita o banco atual |
| `compose.managed.yaml` | Deve existir | Verifica e aplica migrações conhecidas | Sim | Nova instalação usando PostgreSQL existente |
| `compose.standalone.yaml` | Cria automaticamente | Verifica e aplica migrações conhecidas | Sim | Instalação independente com banco persistente |
| `compose.db-bootstrap.yml` | Deve existir | Cria/atualiza via SQL | Não | Bootstrap manual em PostgreSQL existente |
| `compose.db-local.yml` | Cria automaticamente | Cria na primeira inicialização do volume | Não | Laboratório isolado, não é o deploy de produção |

A criação do database `gaq` no modo laboratório vem de `POSTGRES_DB=gaq` da imagem oficial PostgreSQL. **Nenhum dos scripts `db/*.sql` contém `CREATE DATABASE`.**

Ordem de execução completa:

1. `db/000_jobs_whodb.sql` — verifica database `gaq`, cria schema `empregos`, tabelas principais, índices, trigger de auditoria, role do Grok e funções MCP de cadastro/consulta/status iniciais.
2. `db/010_dictionary_whodb.sql` — adiciona comentários sobre tabelas/colunas e a função `mcp_descrever_schema`.
3. `db/020_status_v2_whodb.sql` — amplia auditoria e regras de atualização; **substitui** a implementação inicial da função `mcp_atualizar_status`.
4. `db/030_comprovante_inscrito_whodb.sql` — permite preencher `comprovante_inscricao` vazio em candidatura que já está `INSCRITO` e recusa a troca quando o texto já existe. Substitui de novo `mcp_atualizar_status` e a regra publicada por `mcp_descrever_schema`.
5. `db/040_dedupe_salvar_vaga_whodb.sql` — corrige a deduplicação de `mcp_salvar_vaga`. Com `id_externo`, a identidade passa a ser `(fonte, id_externo)`. Sem `id_externo`, a mesma URL só atualiza se cargo e empresa normalizados coincidirem; senão a função devolve `CONFLITO_URL` e não grava. Exige a migração 030 já aplicada, porque republica `mcp_descrever_schema` na versão 2.2.
6. `db/001_auth_whodb.sql` — cria tabelas de autenticação, role da aplicação web e privilégios específicos.

Em um banco já utilizado com vagas, **não** execute novamente a cadeia completa de maneira indiscriminada; faça backup e avalie cada migração. Os scripts usam `IF NOT EXISTS` em várias tabelas, mas também recriam funções e triggers. Para instalar somente autenticação web numa instância com as tabelas de vagas corretas, execute apenas `001_auth_whodb.sql`.

Comandos e instruções de rede, credenciais e Coolify: [INSTALACAO.md](INSTALACAO.md).

**Novos Compose condicionais:** consulte [INSTALACAO_CONDICIONAL.md](INSTALACAO_CONDICIONAL.md). Eles criam, além das cinco tabelas de dados da aplicação, uma tabela técnica `empregos.schema_migrations` que registra versão, SHA-256, data e origem da migração; não se trata de uma tabela de negócio.

## 3. Tabela `empregos.vagas`

Registro central da oportunidade; chave primária `id BIGINT GENERATED ALWAYS AS IDENTITY`.

### Identificação, origem e deduplicação

| Coluna | Tipo | Finalidade |
|---|---|---|
| `id` | BIGINT | Identificador gerado automaticamente (PK) |
| `fonte` | TEXT, obrigatório | Origem: LinkedIn, Gupy, Nerdin etc.; 1–100 caracteres úteis |
| `id_externo` | TEXT | Identificador da vaga no portal |
| `url` | TEXT, obrigatório | URL original HTTP(S) |
| `url_canonica` | TEXT, obrigatório e UNIQUE | URL normalizada para evitar vagas duplicadas |
| `hash_texto` | TEXT | MD5 indicativo de possíveis republicações; não é chave única |
| `empresa` | TEXT, obrigatório | Empresa anunciante |
| `cargo` | TEXT, obrigatório | Título da vaga |

Regras, depois de `040_dedupe_salvar_vaga_whodb.sql`: `url_canonica` continua única. Existe índice único parcial em `(fonte, id_externo)` quando `id_externo` não é nulo.

Na entrada, o banco ainda tira o fragmento `#` do portal e as barras finais. O agente continua responsável por tirar parâmetros de rastreamento (`utm_*`, `gclid` e semelhantes). Portais de página única, como o Senior X, colocam a rota da vaga depois de `#`. Sem o tratamento abaixo, todas as vagas desse portal caíam na mesma `url_canonica` e a gravação seguinte substituía descrição, habilidades, lacunas, aderência e prazo da vaga errada.

- Com `id_externo`, a identidade é `(fonte, id_externo)`, comparado depois do `btrim`, do mesmo jeito que o índice único. Outro `id_externo` é sempre outra vaga, mesmo que a URL base seja a mesma. Se essa URL base já está ocupada, a linha nova grava `url_canonica` como `base#id=<id_externo>`. O sufixo é desambiguação interna, não a rota do portal. Se esse sufixo também já existir (outro `fonte` com o mesmo id), a função usa `base#id=<id_externo>&fonte=<fonte>`.
- Uma linha antiga, sem `id_externo`, da mesma fonte, na mesma URL e com o mesmo cargo normalizado, é adotada: a ação volta `ADOTADA` e o `id_externo` é preenchido. Cargo, empresa, status e `observacoes` não são trocados. Empresa diferente não impede essa adoção.
- Sem `id_externo`, a URL só atualiza a vaga existente se o cargo **e** a empresa normalizados coincidirem. Caso contrário a função devolve `ok=false`, `acao=CONFLITO_URL` e `erro=CONFLITO_URL`, e não grava nada: nem descrição, nem `ultima_verificacao`.
- A normalização usada na comparação é `empregos.fn_norm_texto`: corta espaços, ignora caixa e acentos comuns do português e junta espaços internos. Não remove pontuação. `Consultor(a) CO - Pleno` e `Consultor(a) CO - Pleno (AMS)` continuam cargos diferentes.
- No retorno, `campos_alterados` lista só o conteúdo que mudou nesta chamada (`id_externo`, `descricao`, `aderencia`, `score_prefiltro`, `habilidades_pedidas`, `o_que_falta`, `salario_min`, `salario_max`, `prazo`, `data_publicacao`). Num cadastro novo o array vem vazio. `anuncio_similar_ids` lista outras vagas da mesma URL base (no máximo 50): é outra requisição, não uma duplicata. `possivel_duplicata_id` continua sendo apenas outra vaga com o mesmo hash de texto.
- A atualização de uma vaga já identificada não mexe em cargo, empresa, URL, `url_canonica`, fonte, status, `observacoes` nem `comprovante_inscricao`.

A migração 040 não reescreve vagas que já estão no banco e não cria histórico de campos.

### Classificação, requisitos e remuneração

| Coluna | Tipo | Regra |
|---|---|---|
| `nivel` | TEXT | Senioridade ou nível informado |
| `modelo` | TEXT | `REMOTO`, `HIBRIDO`, `PRESENCIAL`, `NAO_INFORMADO` ou NULL |
| `cidade` | TEXT | Localidade, se conhecida |
| `uf` | TEXT | Se presente, exatamente dois caracteres |
| `pais` | TEXT | Padrão `Brasil` |
| `tipo_contrato` | TEXT | CLT, PJ, ESTAGIO etc.; texto livre |
| `salario_min` | NUMERIC(12,2) | Valor ≥ 0, se conhecido |
| `salario_max` | NUMERIC(12,2) | Valor ≥ 0 e ≥ `salario_min`, quando ambos informados |
| `moeda` | VARCHAR(3) | Três letras maiúsculas; padrão `BRL` |
| `aderencia` | SMALLINT | 0–100, pode ser NULL |
| `score_prefiltro` | SMALLINT | 0–100, pode ser NULL; diferente de aderência |
| `habilidades_pedidas` | TEXT | Requisitos e tecnologias |
| `o_que_falta` | TEXT | Lacunas da análise de compatibilidade |
| `como_candidatar` | TEXT | Instruções para candidatura |
| `prazo` | DATE | Prazo de inscrição, se divulgado |
| `descricao` | TEXT | Descrição da vaga |

O schema não possui coluna para a periodicidade do salário. Não assuma que valores sejam mensais sem essa informação na descrição.

### Status, observações e datas

| Coluna | Tipo | Regra |
|---|---|---|
| `status_notificacao` | TEXT, obrigatório | `NOVA`/`ENVIADA`; padrão `NOVA` |
| `status_candidatura` | TEXT, obrigatório | Ver seção 5; padrão `NAO_AVALIADA` |
| `status_disponibilidade` | TEXT, obrigatório | `DESCONHECIDA`/`ATIVA`/`EXPIRADA`; padrão `DESCONHECIDA` |
| `data_status` | TIMESTAMPTZ | Atualização operacional de candidatura |
| `observacoes` | TEXT | Notas pessoais editáveis pelo painel; não alteradas pela ferramenta de cadastro MCP |
| `data_envio` | TIMESTAMPTZ | Primeira notificação informada |
| `data_inscricao` | TIMESTAMPTZ | Data de inscrição registrada |
| `comprovante_inscricao` | TEXT | Comprovante da inscrição. O MCP preenche na ida para `INSCRITO` ou, se o campo estiver vazio, com a candidatura já `INSCRITO`. Texto já gravado não é substituído pelo agente |
| `data_publicacao` | DATE | Data divulgada no anúncio |
| `primeira_coleta` | TIMESTAMPTZ | Primeira coleta; padrão `now()` |
| `ultima_verificacao` | TIMESTAMPTZ | Última verificação/coleta |
| `atualizado_em` | TIMESTAMPTZ | Última atualização técnica |

Datas de coleta e publicação são conceitos diferentes: o filtro do painel utiliza `primeira_coleta`, convertida para `America/Sao_Paulo`.

## 4. Histórico e autenticação

### `empregos.vagas_status_hist`

| Campo | Tipo | Uso |
|---|---|---|
| `id` | BIGINT IDENTITY, PK | Evento |
| `vaga_id` | BIGINT, FK | Referência a `vagas.id` com `ON DELETE CASCADE` |
| `tipo` | TEXT | `NOTIFICACAO`, `CANDIDATURA` ou `DISPONIBILIDADE` (após v2) |
| `status_anterior` | TEXT | Valor antes da alteração |
| `status_novo` | TEXT | Novo valor |
| `alterado_em` | TIMESTAMPTZ | Horário da mudança |
| `alterado_por` | TEXT | Identificação do ator |
| `observacao` | TEXT | Justificativa/evidência registrada |

O trigger `trg_empregos_auditar_status`, associado à função `fn_auditar_status()`, cria o histórico em alterações de status, quando o valor muda. Usa as configurações de transação `empregos.actor` e `empregos.obs` para atribuição da ação. Alterar somente `observacoes` não gera um evento desse histórico de status.

### `empregos.web_usuarios`

- `id` BIGINT IDENTITY (PK), `email` TEXT obrigatório com índice único sobre `lower(email)`.
- `senha_hash` TEXT obrigatório (a API grava hash **Argon2id**, nunca senha em texto puro).
- `papel` TEXT: `ADMIN` ou `LEITURA`; padrão `LEITURA`.
- `ativo` BOOLEAN, padrão verdadeiro.
- `criado_em`, `atualizado_em` e `ultimo_login_em` TIMESTAMPTZ.

### `empregos.web_sessoes`

- `id` BIGINT IDENTITY (PK).
- `usuario_id` BIGINT, FK para `web_usuarios.id` com `ON DELETE CASCADE`.
- `token_hash` CHAR(64), único; token puro fica somente no cookie de sessão.
- `criado_em`, `expira_em` e `revogada_em` TIMESTAMPTZ.
- Índice para consultas por `usuario_id` e expiração.

### `empregos.web_login_tentativas`

- `id` BIGINT IDENTITY (PK), `email` TEXT obrigatório e `criado_em` TIMESTAMPTZ.
- Registra tentativas de autenticação inválidas para limitar novas tentativas (8 em 15 minutos por e-mail, na implementação atual).
- **Não tem chave estrangeira** para `web_usuarios`: o e-mail pode não pertencer a uma conta existente.
- Os scripts não criam política periódica automática de exclusão dessas tentativas; trate retenção/limpeza como melhoria operacional futura.

## 5. Regras das três famílias de status (migração v2)

| Família | Valores |
|---|---|
| `NOTIFICACAO` | `NOVA`, `ENVIADA` |
| `CANDIDATURA` | `NAO_AVALIADA`, `INTERESSE`, `DESCARTADA`, `INSCRITO`, `EM_PROCESSO`, `ENTREVISTA`, `TESTE_TECNICO`, `OFERTA`, `REPROVADO`, `CONTRATADO` |
| `DISPONIBILIDADE` | `DESCONHECIDA`, `ATIVA`, `EXPIRADA` |

**As famílias são independentes:** uma vaga pode ter candidatura `EM_PROCESSO` e anúncio `EXPIRADA`, sem contradição.

Regras implementadas por `mcp_atualizar_status(jsonb)` depois de `030_comprovante_inscrito_whodb.sql` (a v2 continua valendo; a migração 030 só acrescenta o comprovante):

- Atualização de `NOTIFICACAO` de `NOVA` para `ENVIADA` pode ser registrada automaticamente **após a vaga ter sido informada ao usuário**.
- Mudanças protegidas exigem origem `PEDIDO_USUARIO` ou `EMAIL` e evidência com pelo menos 12 caracteres; mudanças de disponibilidade por `VERIFICACAO_SITE` exigem evidência da página consultada.
- Origem `EMAIL` exige `gmail_message_id`, `email_remetente` e `email_assunto`; não permite decidir `INTERESSE`, `DESCARTADA` ou `NAO_AVALIADA`, que dependem de pedido do usuário.
- A função impede reutilizar o mesmo Gmail ID para justificar outra vaga ou outro status. Mudança de status continua registrada em `vagas_status_hist`. O preenchimento de comprovante sem mudança de status grava o id em `empregos.vagas_email_uso`, fora do histórico exibido no painel. As roles `gaq_jobs_grok` e `gaq_jobs_web` não têm acesso direto a essa tabela.
- Para marcar `INSCRITO` quando o próprio bot realizou a inscrição (`bot_realizou_inscricao=true`), exige `comprovante_inscricao`. A data inicial de inscrição é preservada em chamadas posteriores.
- Uma atualização para o mesmo status retorna `SEM_ALTERACAO`, sem evento duplicado de alteração, exceto no caso do comprovante vazio descrito abaixo.
- Se `CANDIDATURA` já é `INSCRITO` e `comprovante_inscricao` está vazio (`NULL` ou texto só com espaços), a mesma chamada pode preenchê-lo sem mudar o status. Exige `comprovante_inscricao`, origem `PEDIDO_USUARIO` ou `EMAIL` e evidência com pelo menos 12 caracteres. `EMAIL` continua exigindo `gmail_message_id`, `email_remetente` e `email_assunto`. A ação de retorno é `COMPROVANTE_REGISTRADO`. O status, `data_inscricao`, `data_status` e `observacoes` permanecem. Essa gravação não gera linha em `vagas_status_hist`, porque nenhuma família de status mudou. Se a origem for `EMAIL`, o `gmail_message_id` fica em `empregos.vagas_email_uso` e não pode ser reutilizado em outra vaga ou em outro status.
- Se `comprovante_inscricao` já tem conteúdo e a chamada pede `INSCRITO` enviando outro texto, a função não grava nada e retorna `ok=false` com ação `COMPROVANTE_JA_EXISTENTE`. O mesmo vale quando o texto enviado é igual ao já gravado e o status não muda: a resposta é a recusa, em vez de `SEM_ALTERACAO`. Repetir o texto idêntico só não bloqueia a chamada quando o status realmente muda para `INSCRITO`; nesse caso o texto armazenado é mantido.
- Não existe origem, flag ou parâmetro que autorize o MCP a substituir um comprovante preenchido. O painel web não edita essa coluna: o administrador altera `status_candidatura` e `observacoes`, e a role `gaq_jobs_web` não tem `UPDATE` em `comprovante_inscricao`. A correção de um comprovante errado é manual, feita pelo usuário direto no banco (WhoDB ou SQL administrativo), com backup.
- A função não escreve na coluna `observacoes`. O parâmetro `observacao` do JSON, quando a chamada muda o status, continua indo apenas para o histórico.

**Limitação de confiança importante:** a função PostgreSQL valida os campos de evidência fornecidos pelo agente, mas **não autentica o conteúdo do Gmail**. A confirmação independente depende de um fluxo que consulte o provedor de e-mail.

O **painel web** tem outra autorização: um usuário autenticado `ADMIN` pode atualizar `status_candidatura` e `observacoes` via FastAPI; `LEITURA` não pode. A API não exige os mesmos campos de evidência do MCP.

## 6. Funções MCP

| Função | Operação | Observação |
|---|---|---|
| `empregos.mcp_salvar_vaga(jsonb)` | Insere, reencontra, adota legado ou recusa com `CONFLITO_URL` | Obrigatórios: `fonte`, `url`, `empresa`, `cargo`; JSON até 250.000 caracteres. Versão vigente após `040_dedupe_salvar_vaga_whodb.sql` |
| `empregos.mcp_consultar_vagas(jsonb)` | Consulta com filtros | Limite entre 1 e 50 registros por chamada, deslocamento até 10.000 |
| `empregos.mcp_atualizar_status(jsonb)` | Atualiza um status ou preenche comprovante vazio | Versão vigente após executar `030_comprovante_inscrito_whodb.sql` |
| `empregos.mcp_descrever_schema()` | Descreve metadados | Versão de documentação `2.2` depois da migração 040. Leitura de estrutura e comentários das tabelas de vagas |

O agente usa essas quatro funções por ferramentas PostgreSQL no workflow n8n. A função `mcp_descrever_schema()` expõe apenas as tabelas de **vagas e histórico**, não as tabelas privadas da autenticação.

Ações de `mcp_salvar_vaga` que o chamador precisa tratar:

| `ok` | `acao` | Efeito |
|---|---|---|
| `true` | `CADASTRADA` | Linha nova. Se a URL base já existia e veio `id_externo`, `url_canonica` no retorno traz o sufixo `#id=` |
| `true` | `REENCONTRADA` | Mesma vaga, atualizada. `campos_alterados` diz o que mudou; array vazio significa que o conteúdo enviado já era o gravado |
| `true` | `ADOTADA` | Linha antiga sem `id_externo` recebeu o id. `id_externo` aparece em `campos_alterados` |
| `false` | `CONFLITO_URL` | Nada foi gravado. `vaga_id` é a vaga que já ocupa a URL. É preciso reenviar com o `id_externo` certo, ou escolher outra vaga. Não repetir o mesmo JSON |

`anuncio_similar_ids` não autoriza fundir vagas. `possivel_duplicata_id` também não: os dois campos são informativos.

**Nota de manutenção:** os comentários de `010_dictionary_whodb.sql` descrevem o comportamento inicial. A migração `020_status_v2_whodb.sql` substitui a implementação de status, e `030_comprovante_inscrito_whodb.sql` substitui de novo a função e o texto da ferramenta `atualizar_status_vaga`. A migração `040_dedupe_salvar_vaga_whodb.sql` substitui `mcp_salvar_vaga` e republica `mcp_descrever_schema` na versão 2.2, mantendo o texto do comprovante. Em caso de divergência sobre status ou comprovante, prevalece o SQL da migração `030`. Sobre deduplicação e o texto de `salvar_vaga`, prevalece o SQL da migração `040`.

### Aplicar em um banco que já está em produção

O `compose.yaml` da Oracle não executa o migrador. Com backup feito e conectado ao database `gaq` como administrador (WhoDB ou `psql`), aplique as migrações que ainda faltam, nesta ordem:

```bash
psql -v ON_ERROR_STOP=1 -d gaq -f db/030_comprovante_inscrito_whodb.sql
psql -v ON_ERROR_STOP=1 -d gaq -f db/040_dedupe_salvar_vaga_whodb.sql
```

No WhoDB, cole o conteúdo de cada arquivo numa execução separada. Os dois scripts são idempotentes (`CREATE OR REPLACE`) e não apagam vagas. O `040` não corrige a vaga 101 nem nenhuma outra linha já gravada: a próxima coleta é que passa a criar a vaga nova em vez de sobrescrever. A conferência abre uma transação, exercita a regra e termina com `ROLLBACK`:

```bash
psql -v ON_ERROR_STOP=1 -d gaq -f db/030_comprovante_inscrito_verificar.sql
psql -v ON_ERROR_STOP=1 -d gaq -f db/040_dedupe_salvar_vaga_verificar.sql
```

Instalações que usam `compose.managed.yaml` ou `compose.standalone.yaml` recebem os arquivos na próxima execução explícita do serviço `migrate`. Reimportar o workflow `n8n/GAQ_Jobs_MCP_importar.json` atualiza o texto de ajuda de `salvar_vaga`; a regra efetiva está no PostgreSQL e em `descrever_banco` depois da migração 040. O chamador que receber `CONFLITO_URL` não deve tratar a resposta como vaga salva.

## 7. Usuários e privilégios

- `gaq_jobs_grok`: role de login com `USAGE` no schema e `EXECUTE` nas funções MCP. O fluxo n8n não deve conectar como `postgres`.
- `gaq_jobs_web`: role de login da API; `SELECT` nas tabelas de vagas e histórico; `UPDATE` somente em colunas específicas da candidatura e observações; DML nas três tabelas de autenticação.
- `postgres` ou administrador equivalente: usa privilégios elevados **apenas** para migrações e gestão de roles; não deve ser credencial da aplicação.
- Usuários da aplicação (`ADMIN` e `LEITURA`) não são roles PostgreSQL individuais, mas registros em `web_usuarios`.

No bootstrap, as roles são criadas **sem senhas explícitas**. Defina senhas fortes e diferentes fora do Git:

```sql
ALTER ROLE gaq_jobs_grok WITH PASSWORD 'SENHA_GROK';
ALTER ROLE gaq_jobs_web WITH PASSWORD 'SENHA_WEB';
```

Depois crie a primeira conta ADMIN pelo terminal interativo do container da API:

```bash
python -m app.create_admin --email endereco@exemplo.com
```

## 8. Índices e integridade

- `vagas`: PK `id`, UNIQUE `url_canonica`, UNIQUE parcial `(fonte,id_externo)`, índices de coleta, status, aderência e hash não nulo.
- `vagas_status_hist`: índice `(vaga_id,alterado_em DESC)` e FK com exclusão em cascata.
- `web_usuarios`: unicidade case-insensitive de e-mail (`lower(email)`).
- `web_sessoes`: unicidade de `token_hash` e índice de usuário/expiração.
- `web_login_tentativas`: índice por e-mail e data.

Exclusão em cascata significa que apagar uma vaga remove seu histórico, e apagar um usuário web remove suas sessões. **Não exclua dados para “limpar testes” sem avaliar essas dependências.**

## 9. Consultas úteis (somente leitura)

```sql
SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'empregos'
ORDER BY table_name;

SELECT id, empresa, cargo, status_candidatura
FROM empregos.vagas
ORDER BY primeira_coleta DESC
LIMIT 10;

SELECT vaga_id, tipo, status_anterior, status_novo, alterado_em
FROM empregos.vagas_status_hist
ORDER BY alterado_em DESC
LIMIT 20;

SELECT empregos.mcp_descrever_schema();
```

Nunca coloque senhas, `DATABASE_URL`, tokens MCP ou hashes de sessão nos arquivos versionados.

## 10. Referências internas

- [Instalação e Compose](INSTALACAO.md)
- [Diagrama ER](DIAGRAMA_ER.md)
- [Manual do painel](USO.md)
- [Integração n8n/MCP](N8N_MCP.md)
- [SQL de criação](../db/000_jobs_whodb.sql)
- [Migração v2](../db/020_status_v2_whodb.sql)
- [Comprovante em vaga já INSCRITO](../db/030_comprovante_inscrito_whodb.sql)
- [Deduplicação de salvar vaga](../db/040_dedupe_salvar_vaga_whodb.sql)
- [SQL de autenticação](../db/001_auth_whodb.sql)
