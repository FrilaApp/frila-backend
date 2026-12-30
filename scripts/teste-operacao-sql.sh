#!/usr/bin/env bash
# Teste automatizado das ferramentas SQL da operação (supabase/operacao/*.sql)
#
# Brief B-004 (b):
#   - supabase/operacao/consultar-ocorrencias.sql
#   - supabase/operacao/fechar-chamado-sem-email.sql
#   - supabase/operacao/moderar-conteudo.sql
#   - supabase/operacao/reativar-conta.sql
#   - supabase/operacao/suspender-conta.sql
#   - scripts/moderar.sh: ocultar, reexibir, ocultar-texto, reexibir-texto, retiradas e classificar
#   - supabase/operacao/equipe-frila.md: o SQL da lista da equipe, das revisões de foto e dos filtros da fila, e a tabela das regras
#   - supabase/operacao/contas-de-teste/*.sql e a página semanal (em scripts/teste-contas-de-teste.sh)
#
# Cria fixtures controladas e isoladas, executa cada ferramenta via psql com as
# variáveis requeridas e valida os efeitos no banco. Ao final, limpa todas as fixtures.
#
# Uso:
#   ./scripts/teste-operacao-sql.sh          # Execução padrão dos testes
#   ./scripts/teste-operacao-sql.sh --mutar  # Prova de mutação (verifica que o teste pega alterações)

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

DIR_OPERACAO="${DIR_OPERACAO:-supabase/operacao}"
DB=${DB_CONTAINER:-supabase_db_frila-backend}

psql_cmd() {
  docker exec -i "$DB" psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 "$@"
}

psql_file() {
  local sql_file="$1"
  shift
  docker exec -i "$DB" psql -U postgres -d postgres -X -v ON_ERROR_STOP=1 "$@" -f - < "$sql_file"
}

uuid_gen() {
  python3 -c 'import uuid; print(uuid.uuid4())'
}

validar_inteiro() {
  local nome="$1" val="$2"
  [[ "$val" =~ ^[0-9]+$ ]] || { echo "✗ $nome: esperado inteiro, obteve '$val'" >&2; exit 1; }
}

# ── Modo de mutação ───────────────────────────────────────────────────────────
rodar_mutacao() {
  local descricao="$1"
  local tmp_dir="$2"
  local arquivo_rel="$3"
  local original="$4"
  local mutante="$5"
  local erro_esperado="$6"

  echo "▸ Testando mutação: $descricao"
  # Restaura cópia original limpa antes de aplicar a mutação na pasta temporária
  cp "supabase/operacao/$arquivo_rel" "$tmp_dir/operacao/$arquivo_rel"
  sed -i.tmp "s|$original|$mutante|g" "$tmp_dir/operacao/$arquivo_rel"
  rm -f "$tmp_dir/operacao/$arquivo_rel.tmp"

  local saida_mut codigo_mut
  set +e
  saida_mut=$(DIR_OPERACAO="$tmp_dir/operacao" "$0" --sem-mutar 2>&1)
  codigo_mut=$?
  set -e

  # Restaura a cópia para não contaminar o próximo teste de mutação
  cp "supabase/operacao/$arquivo_rel" "$tmp_dir/operacao/$arquivo_rel"

  if [ "$codigo_mut" -eq 0 ]; then
    echo "  ✗ Mutante sobreviveu! O teste deveria ter falhado." >&2
    exit 1
  fi

  if printf '%s\n' "$saida_mut" | grep -qF "$erro_esperado"; then
    echo "  ✓ Mutante morto com sucesso! Falha capturada esperada:"
    printf '%s\n' "$saida_mut" | grep -F "$erro_esperado" | sed 's/^/      /'
  else
    echo "  ✗ Teste falhou por motivo inesperado (esperava \"$erro_esperado\"):" >&2
    printf '%s\n' "$saida_mut" | sed 's/^/      /' >&2
    exit 1
  fi
}

executar_mutacoes() {
  echo "═══════════════════════════════════════════════════════════════════"
  echo "▸ Prova de mutação: quebrando filtros/lógicas intencionalmente"
  echo "═══════════════════════════════════════════════════════════════════"

  local tmp_dir
  tmp_dir=$(mktemp -d)
  trap 'rm -rf "$tmp_dir"' EXIT INT TERM

  mkdir -p "$tmp_dir/operacao"
  cp -r supabase/operacao/* "$tmp_dir/operacao/"

  # Mutação 1: fechar-chamado-sem-email.sql alterando filtro de tipo
  rodar_mutacao \
    "fechar-chamado-sem-email.sql (tipo alterado de suporte para denuncia)" \
    "$tmp_dir" \
    "fechar-chamado-sem-email.sql" \
    "and tipo = 'suporte'" \
    "and tipo = 'denuncia'" \
    "nenhum chamado de suporte aberto"

  # Mutação 2: consultar-ocorrencias.sql alterando filtro de resolvidas
  rodar_mutacao \
    "consultar-ocorrencias.sql (filtra apenas ocorrências resolvidas)" \
    "$tmp_dir" \
    "consultar-ocorrencias.sql" \
    "where o.resolvido_em is null" \
    "where o.resolvido_em is not null" \
    "consultar-ocorrencias.sql: protocolo de teste não encontrado na listagem"

  # Mutação 3: suspender-conta.sql removendo chamada de suspensão
  rodar_mutacao \
    "suspender-conta.sql (ignora chamada de suspensão)" \
    "$tmp_dir" \
    "suspender-conta.sql" \
    "select privado.suspender(:'usuario_id'::uuid, :'motivo', :'operador_id'::uuid);" \
    "select null;" \
    "suspender-conta.sql: estado da conta não foi alterado para suspensa"

  # Mutação 3B: consultar-ocorrencias.sql sem a coluna chamada_id (CD-S13)
  rodar_mutacao \
    "consultar-ocorrencias.sql (tira o.chamada_id da listagem)" \
    "$tmp_dir" \
    "consultar-ocorrencias.sql" \
    "o.chamada_id," \
    "" \
    "consultar-ocorrencias.sql: chamada_id da denúncia de teste não aparece na listagem"

  # Mutação 4: moderar-conteudo.sql ignorando ação de ocultar
  rodar_mutacao \
    "moderar-conteudo.sql (ignora chamada de moderação)" \
    "$tmp_dir" \
    "moderar-conteudo.sql" \
    "select privado.operacao_moderar_conteudo(:'vaga_id'::uuid, :'acao', :'motivo', :'operador_id'::uuid);" \
    "select null;" \
    "moderar-conteudo.sql: vaga não foi ocultada"

  rm -rf "$tmp_dir"
  trap - EXIT INT TERM
  echo ""
  echo "✓ Todas as mutações foram capturadas pelos testes e os mutantes morreram."
  exit 0
}

if [ "${1:-}" = "--mutar" ]; then
  executar_mutacoes
fi

# ── Verificação do banco ──────────────────────────────────────────────────────
if ! psql_cmd -tAc 'select 1' >/dev/null 2>&1; then
  echo "✗ Não alcancei o banco no contêiner '$DB'. Suba com 'supabase start'." >&2
  exit 1
fi

CONFIGUROU_AGENDADOR=0
VALOR_PREVIO_AGENDADOR=""
CRIOU_FIXTURES=0
PASTA_DO_BANCO=""
POS_MARCA_DE_TESTE=0

OPERADOR_ID=""
ALVO_ID=""
PUB_ID=""
ESTAB_ID=""
VAGA_ID=""
PROF_ID=""
CHAMADA_ID=""
OC_SUPORTE_1=""
OC_SUPORTE_2=""
OC_DENUNCIA=""
com_falta=""
chave_antes=""

limpar() {
  local code=$?
  local erro_limpeza=0

  psql_cmd -c "drop trigger if exists fx_aviso_de_teste on public.usuario; drop function if exists public.fx_aviso_de_teste()" >/dev/null 2>&1 || erro_limpeza=1
  [ -z "$PASTA_DO_BANCO" ] || rm -rf "$PASTA_DO_BANCO"
  [ -z "${com_falta:-}" ] || psql_cmd -c "delete from pgmq.q_email where message ->> 'tipo' = 'ma_fe' and message ->> 'ocorrencia_id' = '$com_falta'" >/dev/null || erro_limpeza=1
  # A chave que um passo ligou volta ao que era, também quando ele não chega ao fim.
  [ -z "${chave_antes:-}" ] || psql_cmd -c "update privado.denuncia_urgente_chave set ligada = '$chave_antes' where unica" >/dev/null || erro_limpeza=1
  if [ "$POS_MARCA_DE_TESTE" -eq 1 ] && ! psql_cmd -c "delete from privado.ambiente" >/dev/null; then
    echo "✗ Falha ao tirar a marca de teste do banco: delete from privado.ambiente;" >&2
    erro_limpeza=1
  fi

  if [ "$CRIOU_FIXTURES" -eq 1 ]; then
    if ! psql_cmd -c "
      begin;
      set local privado.retencao = 'on';
      -- Os ids se recolhem antes de apagar as ocorrências: a guarda, a pendência e as propostas são achadas por eles.
      create temp table contas on commit drop as
        select id from public.usuario where email like '%-$RAND_SFX@frila.test'
           or id in ('$OPERADOR_ID', '$ALVO_ID', '$PUB_ID', '$SUSP_ID');
      create temp table casos on commit drop as
        select id from public.ocorrencia
         where autor_id in (select id from contas) or usuario_id in (select id from contas)
            or estabelecimento_id = '$ESTAB_ID' or id in ('$OC_SUPORTE_1', '$OC_SUPORTE_2', '$OC_DENUNCIA');
      -- O texto de perfil retirado não sai com o perfil: entra pela conta do teste, também quando o roteiro cai no meio.
      create temp table retiradas on commit drop as
        select id from privado.conteudo_escondido where referencia in ('$PROF_ID', '$VAGA_ID', '$CHAMADA_ID', '$ESTAB_ID')
           or conteudo = 'texto_perfil'
              and referencia in (select id from public.profissional where usuario_id in (select id from contas));
      create temp table alvos on commit drop as select id from casos union select id from retiradas;
      delete from privado.proposta_de_correcao where alvo in (select id from alvos) or proposto_por in (select id from contas);
      delete from privado.guarda_do_classificado where alvo in (select id from alvos);
      delete from privado.pendencia_do_classificado where alvo in (select id from alvos) or ocorrencia_id in (select id from casos);
      -- O registro da área da equipe não se apaga: é histórico, como a auditoria.
      select pgmq.delete('email', msg_id) from pgmq.q_email
       where message ->> 'escondido_id' in (select id::text from retiradas) or message ->> 'ocorrencia_id' in (select id::text from casos);
      delete from privado.texto_da_vaga_ocultado where vaga_id = '$VAGA_ID';
      delete from privado.vaga_ocultada where vaga_id = '$VAGA_ID';
      delete from public.ocorrencia where id in (select id from casos);
      delete from privado.conteudo_escondido where id in (select id from retiradas);
      -- O que os blocos já apagaram no caminho pode ter deixado pendência sem ocorrência.
      delete from privado.pendencia_do_classificado d where not exists (select 1 from public.ocorrencia o where o.id = d.ocorrencia_id);
      delete from public.chamada where id = '$CHAMADA_ID';
      delete from public.despacho where vaga_id = '$VAGA_ID';
      delete from public.turno where posicao_id in (select id from public.posicao where vaga_id = '$VAGA_ID');
      delete from public.posicao where vaga_id = '$VAGA_ID';
      delete from public.vaga where id = '$VAGA_ID';
      delete from public.membro_estabelecimento where estabelecimento_id = '$ESTAB_ID';
      delete from public.estabelecimento where id = '$ESTAB_ID';
      delete from public.membro_estabelecimento where estabelecimento_id in ('$CASA_VAZIA_ID', '$CASA_TROCADA_ID', '$CASA_ANTIGA_ID');
      delete from public.estabelecimento where id in ('$CASA_VAZIA_ID', '$CASA_TROCADA_ID', '$CASA_ANTIGA_ID');
      delete from privado.documento_de_teste where documento = '99999999999902';
      delete from privado.recusa_de_cadastro where usuario_id = '$DONO_TROCA_ID';
      delete from public.usuario where id = '$DONO_ANTES_ID';
      delete from public.ocorrencia where usuario_id = '$DONO_TROCA_ID' or autor_id = '$DONO_TROCA_ID';
      delete from public.notificacao where usuario_id = '$DONO_TROCA_ID';
      delete from public.usuario where id = '$DONO_TROCA_ID';
      delete from public.notificacao where usuario_id in ('$OPERADOR_ID', '$ALVO_ID', '$PUB_ID', '$SUSP_ID');
      delete from privado.equipe_passagem where usuario_id in (select id from contas);
      delete from privado.copia_manual_do_perfil where operador_id = '$OPERADOR_ID';
      delete from privado.leitura_do_escondido where operador_id = '$OPERADOR_ID';
      delete from privado.guarda_da_apuracao where ordens && array(select id from privado.ordem_de_autoridade where criada_por = '$OPERADOR_ID');
      delete from privado.ordem_de_autoridade where criada_por = '$OPERADOR_ID';
      delete from privado.conta_equipe where usuario_id in (select id from contas);
      delete from privado.revisao_de_foto where usuario_id = '$ALVO_ID' or estabelecimento_id = '$ESTAB_ID';
      delete from public.profissional where id = '$PROF_ID';
      delete from public.profissional where usuario_id = '$SUSP_ID';
      delete from public.usuario where id in (select id from contas);
      commit;
    " >/dev/null; then
      echo "✗ Falha ao limpar fixtures de teste no banco." >&2
      erro_limpeza=1
    fi
  fi

  # Se configurou o agendador_secret, restaura o valor prévio ou faz reset
  if [ "$CONFIGUROU_AGENDADOR" -eq 1 ]; then
    if [ -n "$VALOR_PREVIO_AGENDADOR" ]; then
      if ! docker exec -e PGPASSWORD=postgres -i "$DB" \
        psql -U supabase_admin -d postgres -X -q \
        -c "alter database postgres set frila.agendador_secret = '$VALOR_PREVIO_AGENDADOR';" >/dev/null; then
        echo "✗ Falha ao restaurar frila.agendador_secret prévio." >&2
        erro_limpeza=1
      fi
    else
      if ! docker exec -e PGPASSWORD=postgres -i "$DB" \
        psql -U supabase_admin -d postgres -X -q \
        -c "alter database postgres reset frila.agendador_secret;" >/dev/null; then
        echo "✗ Falha ao resetar frila.agendador_secret no banco." >&2
        erro_limpeza=1
      fi
    fi
  fi

  if [ "$code" -ne 0 ]; then
    exit "$code"
  elif [ "$erro_limpeza" -ne 0 ]; then
    exit 1
  fi
}

# Trap ativo ANTES de qualquer alteração ou configuração
trap limpar EXIT INT TERM

# Salva valor prévio se houver e assegura agendador_secret se ausente
VALOR_PREVIO_AGENDADOR=$(psql_cmd -tAc "select nullif(current_setting('frila.agendador_secret', true), '');" 2>/dev/null || true)

if [ -z "$VALOR_PREVIO_AGENDADOR" ] && [ "$(psql_cmd -tAc "select not exists (select 1 from vault.decrypted_secrets where name = 'agendador_secret');")" = "t" ]; then
  docker exec -e PGPASSWORD=postgres -i "$DB" \
    psql -U supabase_admin -d postgres -X -q -v ON_ERROR_STOP=1 \
    -c "alter database postgres set frila.agendador_secret = 'segredo-teste-operacao';"
  CONFIGUROU_AGENDADOR=1
fi

# ── Geração de IDs e fixtures ─────────────────────────────────────────────────
OPERADOR_ID=$(uuid_gen)
ALVO_ID=$(uuid_gen)
PUB_ID=$(uuid_gen)
ESTAB_ID=$(uuid_gen)
VAGA_ID=$(uuid_gen)
CHAVE_VAGA=$(uuid_gen)
PROF_ID=$(uuid_gen)
CHAMADA_ID=$(uuid_gen)
CHAVE_CHAMADA=$(uuid_gen)
OC_SUPORTE_1=$(uuid_gen)
OC_SUPORTE_2=$(uuid_gen)
OC_DENUNCIA=$(uuid_gen)
SUSP_ID=$(uuid_gen)

PROTO_SUPORTE_2=$(printf '%s' "$OC_SUPORTE_2" | tr -d '-' | cut -c 1-8 | tr '[:lower:]' '[:upper:]')
PROTO_DENUNCIA=$(printf '%s' "$OC_DENUNCIA" | tr -d '-' | cut -c 1-8 | tr '[:lower:]' '[:upper:]')

# O CNPJ reservado de noves, que não passa na validação e por isso não é de ninguém: o insert direto só confere o formato.
DOC=99999999999900
# Os estabelecimentos e a conta do bloco do documento sem ninguém (teste 6g).
CASA_VAZIA_ID=$(uuid_gen)
CASA_TROCADA_ID=$(uuid_gen)
CASA_ANTIGA_ID=$(uuid_gen)
DONO_TROCA_ID=$(uuid_gen)
DONO_ANTES_ID=$(uuid_gen)

RAND_SFX=$(python3 -c 'import secrets; print(secrets.token_hex(4))')

# Criação das fixtures no banco. A marca sobe antes: o que nascer pela metade também sai.
CRIOU_FIXTURES=1
psql_cmd -c "
  -- 1. Usuários
  insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em, estado)
  values
    ('$OPERADOR_ID', 'contratante', 'Operador Teste Operacao', '+5561999990091', 'op-$RAND_SFX@frila.test', '1990-01-01', '2026-09-22', now(), 'ativa'),
    ('$ALVO_ID', 'profissional', 'Alvo Teste Operacao', '+5561999990092', 'alvo-$RAND_SFX@frila.test', '1995-05-10', '2026-09-22', now(), 'ativa'),
    ('$PUB_ID', 'contratante', 'Publicador Teste Operacao', '+5561999990093', 'pub-$RAND_SFX@frila.test', '1985-08-20', '2026-09-22', now(), 'ativa');

  insert into privado.conta_equipe (usuario_id) values ('$OPERADOR_ID');

  -- 2. Estabelecimento e membro
  insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
  values ('$ESTAB_ID', 'Estabelecimento Teste Operacao', '$DOC', 'food_service', 'SCS Quadra 1 Bloco B',
          'POINT(-47.8825 -15.7942)'::extensions.geography, 'Plano Piloto');

  insert into public.membro_estabelecimento (estabelecimento_id, usuario_id, papel)
  values ('$ESTAB_ID', '$PUB_ID', 'administrador');

  -- 3. Vaga publicada
  insert into public.vaga (
    id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
    valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
    responsavel_local, modo, estado, chave_cliente, publicado_por
  ) values (
    '$VAGA_ID', '$ESTAB_ID', (select id from public.funcao limit 1),
    now() + interval '2 days', now() + interval '2 days 6 hours',
    'Local Teste Operacao', 'POINT(-47.8825 -15.7942)'::extensions.geography,
    15000, 1, true, false, false, 'Gerente Teste', 'urgencia', 'publicada',
    '$CHAVE_VAGA', '$PUB_ID'
  );

  -- 4. Profissional (o alvo) e a chamada direta em que ele denuncia a casa (CD-S13)
  insert into public.profissional (id, usuario_id, ponto_base)
  values ('$PROF_ID', '$ALVO_ID', 'POINT(-47.8825 -15.7942)'::extensions.geography);

  insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
  values ('$CHAMADA_ID', '$VAGA_ID', '$PROF_ID', '$ESTAB_ID', '$PUB_ID', now() + interval '1 day', '$CHAVE_CHAMADA');

  -- 5. Ocorrências iniciais
  insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, criada_em)
  values
    ('$OC_SUPORTE_1', 'suporte', '$ALVO_ID', '$ALVO_ID', 'Chamado teste sem email 1', 'app', now()),
    ('$OC_SUPORTE_2', 'suporte', '$ALVO_ID', '$ALVO_ID', 'Chamado teste sem email 2', 'app', now());

  insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, origem, criada_em, chamada_id)
  values
    ('$OC_DENUNCIA', 'denuncia', '$ALVO_ID', '$ESTAB_ID', 'outro', 'Relato teste denuncia operacao', 'app', now(), '$CHAMADA_ID');
" >/dev/null


echo "▸ Executando testes das ferramentas SQL da operação..."

# ── Teste 1: consultar-ocorrencias.sql ────────────────────────────────────────
saida_consulta=$(psql_file "$DIR_OPERACAO/consultar-ocorrencias.sql")
if ! printf '%s\n' "$saida_consulta" | grep -qF "$PROTO_DENUNCIA"; then
  echo "✗ consultar-ocorrencias.sql: protocolo de teste não encontrado na listagem" >&2
  printf '%s\n' "$saida_consulta" >&2
  exit 1
fi
if ! printf '%s\n' "$saida_consulta" | grep -qF "Relato teste denuncia operacao"; then
  echo "✗ consultar-ocorrencias.sql: relato da ocorrência de teste não encontrado na listagem" >&2
  exit 1
fi
if ! printf '%s\n' "$saida_consulta" | grep -qF "$CHAMADA_ID"; then
  echo "✗ consultar-ocorrencias.sql: chamada_id da denúncia de teste não aparece na listagem" >&2
  exit 1
fi
echo "  ✓ consultar-ocorrencias.sql: listou ocorrência aberta com protocolo $PROTO_DENUNCIA e a chamada dela"

# ── Teste 2: fechar-chamado-sem-email.sql ─────────────────────────────────────
# Caso 2A: Fechar por ID com resultado default ('sem_email_recebido')
psql_file "$DIR_OPERACAO/fechar-chamado-sem-email.sql" \
  -v ocorrencia_id="$OC_SUPORTE_1" >/dev/null

res_1=$(psql_cmd -tAc "select resolvido_em is not null and resultado = 'sem_email_recebido' from public.ocorrencia where id = '$OC_SUPORTE_1';")
if [ "$res_1" != "t" ]; then
  echo "✗ fechar-chamado-sem-email.sql (por ID): chamado não foi marcado como resolvido com 'sem_email_recebido'" >&2
  exit 1
fi
echo "  ✓ fechar-chamado-sem-email.sql: fechou chamado por ocorrencia_id com resultado default"

# Caso 2B: Fechar por protocolo_curto com resultado customizado
psql_file "$DIR_OPERACAO/fechar-chamado-sem-email.sql" \
  -v protocolo_curto="$PROTO_SUPORTE_2" \
  -v resultado="atendido_direto" >/dev/null

res_2=$(psql_cmd -tAc "select resolvido_em is not null and resultado = 'atendido_direto' from public.ocorrencia where id = '$OC_SUPORTE_2';")
if [ "$res_2" != "t" ]; then
  echo "✗ fechar-chamado-sem-email.sql (por protocolo_curto): chamado não foi marcado como resolvido com 'atendido_direto'" >&2
  exit 1
fi
echo "  ✓ fechar-chamado-sem-email.sql: fechou chamado por protocolo_curto com resultado customizado"

# ── Teste 3: suspender-conta.sql ──────────────────────────────────────────────
previa_susp=$(psql_file "$DIR_OPERACAO/suspender-conta.sql" \
  -v usuario_id="$ALVO_ID" \
  -v motivo="Violação confirmada das regras operacionais" \
  -v operador_id="$OPERADOR_ID")
if [ "$(psql_cmd -tAc "select estado from public.usuario where id = '$ALVO_ID';")" != "ativa" ] || ! grep -qF "Violação confirmada das regras operacionais" <<<"$previa_susp"; then
  echo "✗ suspender-conta.sql: sem confirmar, tinha de mostrar o motivo e não mudar a conta" >&2
  exit 1
fi
psql_file "$DIR_OPERACAO/suspender-conta.sql" \
  -v usuario_id="$ALVO_ID" \
  -v motivo="Violação confirmada das regras operacionais" \
  -v operador_id="$OPERADOR_ID" -v confirmo="sim" >/dev/null

estado_susp=$(psql_cmd -tAc "select estado from public.usuario where id = '$ALVO_ID';")
if [ "$estado_susp" != "suspensa" ]; then
  echo "✗ suspender-conta.sql: estado da conta não foi alterado para suspensa (veio '$estado_susp')" >&2
  exit 1
fi

oc_susp=$(psql_cmd -tAc "select count(*) from public.ocorrencia where usuario_id = '$ALVO_ID' and tipo = 'suspensao' and autor_id = '$OPERADOR_ID';")
validar_inteiro "oc_susp" "$oc_susp"
if [ "$oc_susp" -lt 1 ]; then
  echo "✗ suspender-conta.sql: ocorrência de suspensão não foi registrada no banco" >&2
  exit 1
fi
echo "  ✓ suspender-conta.sql: suspendeu conta e gravou ocorrência de suspensao"

# ── Teste 4: reativar-conta.sql ───────────────────────────────────────────────
psql_file "$DIR_OPERACAO/reativar-conta.sql" \
  -v usuario_id="$ALVO_ID" \
  -v justificativa="Contestação acolhida após envio de comprovação" \
  -v operador_id="$OPERADOR_ID" >/dev/null

estado_reativ=$(psql_cmd -tAc "select estado from public.usuario where id = '$ALVO_ID';")
if [ "$estado_reativ" != "ativa" ]; then
  echo "✗ reativar-conta.sql: estado da conta não foi alterado para ativa (veio '$estado_reativ')" >&2
  exit 1
fi

oc_reativ=$(psql_cmd -tAc "select count(*) from public.ocorrencia where usuario_id = '$ALVO_ID' and tipo = 'suporte' and autor_id = '$OPERADOR_ID' and motivo like 'Reativação de conta:%';")
validar_inteiro "oc_reativ" "$oc_reativ"
if [ "$oc_reativ" -lt 1 ]; then
  echo "✗ reativar-conta.sql: ocorrência de reativação não foi registrada no banco" >&2
  exit 1
fi
echo "  ✓ reativar-conta.sql: reativou conta e gravou ocorrência de suporte"

# ── Teste 5: moderar-conteudo.sql ─────────────────────────────────────────────
# 5A: Ocultar vaga
psql_file "$DIR_OPERACAO/moderar-conteudo.sql" \
  -v vaga_id="$VAGA_ID" \
  -v acao="ocultar" \
  -v motivo="Termo ofensivo denunciado" \
  -v operador_id="$OPERADOR_ID" >/dev/null

vaga_oculta=$(psql_cmd -tAc "select privado.vaga_oculta('$VAGA_ID'::uuid);")
if [ "$vaga_oculta" != "t" ]; then
  echo "✗ moderar-conteudo.sql: vaga não foi ocultada (privado.vaga_oculta retornou '$vaga_oculta')" >&2
  exit 1
fi

oc_ocultar=$(psql_cmd -tAc "select count(*) from public.ocorrencia where estabelecimento_id = '$ESTAB_ID' and autor_id = '$OPERADOR_ID' and motivo like 'Moderação Diretriz 1.2:%';")
validar_inteiro "oc_ocultar" "$oc_ocultar"
if [ "$oc_ocultar" -lt 1 ]; then
  echo "✗ moderar-conteudo.sql: ocorrência de ocultação não foi registrada" >&2
  exit 1
fi
echo "  ✓ moderar-conteudo.sql: ocultou vaga denunciada e gravou ocorrência"

# 5B: Reexibir vaga
psql_file "$DIR_OPERACAO/moderar-conteudo.sql" \
  -v vaga_id="$VAGA_ID" \
  -v acao="reexibir" \
  -v motivo="Denúncia improcedente após análise minuciosa" \
  -v operador_id="$OPERADOR_ID" >/dev/null

vaga_reexibida=$(psql_cmd -tAc "select privado.vaga_oculta('$VAGA_ID'::uuid);")
if [ "$vaga_reexibida" != "f" ]; then
  echo "✗ moderar-conteudo.sql: vaga continua oculta após reexibir (privado.vaga_oculta retornou '$vaga_reexibida')" >&2
  exit 1
fi

oc_reexibir=$(psql_cmd -tAc "select count(*) from public.ocorrencia where estabelecimento_id = '$ESTAB_ID' and autor_id = '$OPERADOR_ID' and motivo like 'Moderação Reexibir:%';")
validar_inteiro "oc_reexibir" "$oc_reexibir"
if [ "$oc_reexibir" -lt 1 ]; then
  echo "✗ moderar-conteudo.sql: ocorrência de reexibição não foi registrada" >&2
  exit 1
fi
echo "  ✓ moderar-conteudo.sql: reexibiu vaga e gravou ocorrência"

echo "✓ Todos os 5 scripts de supabase/operacao/ foram testados com sucesso."

# As contas de teste usam arquivos .sql que leem outros arquivos, e o psql delas roda na máquina.
# Na mutação deste teste (--sem-mutar) não entram: ela mede só as ferramentas de cima.
if [ "${1:-}" != "--sem-mutar" ]; then
  falhou() { echo "✗ $1" >&2; printf '%s\n' "${2:-}" | sed 's/^/      /' >&2; exit 1; }

  # Toda chamada do moderar.sh passa por aqui. Se sai com sucesso, a saída de erro só tem as linhas "▸" e os avisos do banco;
  # em qualquer caso, nenhuma mensagem do shell. O que sobrar é cobrado no fim.
  VIGIA=$(mktemp)
  DO_SHELL='command not found|moderar\.sh: line [0-9]+|unbound variable|syntax error near'
  ESPERADO='^(▸ |(psql:[^ ]+ )?(WARNING|NOTICE):  |DETAIL:  |CONTEXT:  |$)'
  vigiar() {
    local erro codigo=0
    erro=$(mktemp)
    "$@" 2>"$erro" || codigo=$?
    if [ "$codigo" = 0 ]; then grep -vE "$ESPERADO" "$erro" >>"$VIGIA" || true
    else grep -E "$DO_SHELL" "$erro" >>"$VIGIA" || true; fi
    cat "$erro" >&2
    rm -f "$erro"
    return "$codigo"
  }
  # Sem aspas no delimitador, o shell expande o que está dentro do heredoc: até uma crase num comentário do SQL vira comando.
  if grep -qE '<<-?[A-Za-z_]' scripts/moderar.sh; then falhou "moderar.sh tem heredoc sem aspas" "$(grep -nE '<<-?[A-Za-z_]' scripts/moderar.sh)"; fi

  # ── Teste 6: os comandos de vaga do moderar.sh ──────────────────────────────
  # O motivo é texto livre de quem opera: vai com apóstrofo, aspas e espaço em dobro, e tem de chegar igual à ocorrência.
  MOTIVO_LIVRE="Anúncio d'um \"bico\"  com espaço em dobro"
  motivo_gravado() {
    psql_cmd -X -tA -v estab="$ESTAB_ID" -v operador="$OPERADOR_ID" -v motivo="$MOTIVO_LIVRE" <<'SQL'
select count(*) from public.ocorrencia
 where estabelecimento_id = :'estab' and autor_id = :'operador' and right(motivo, length(:'motivo')) = :'motivo';
SQL
  }
  moderar_vaga() {
    local comando="$1" conferencia="$2" esperado="$3" antes saida obtido
    antes=$(motivo_gravado)
    if ! saida=$(vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local "$comando" "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" 2>&1); then
      echo "✗ moderar.sh $comando: o comando falhou" >&2
      printf '%s\n' "$saida" | sed 's/^/      /' >&2
      exit 1
    fi
    obtido=$(psql_cmd -tAc "$conferencia")
    [ "$obtido" = "$esperado" ] || { echo "✗ moderar.sh $comando: esperava '$esperado', obteve '$obtido'" >&2; exit 1; }
    [ "$(motivo_gravado)" -eq "$((antes + 1))" ] || { echo "✗ moderar.sh $comando: o motivo não foi gravado como veio" >&2; exit 1; }
    case "$comando" in
      ocultar) grep -qF "envie o Modelo C1" <<<"$saida" ;;
      ocultar-texto) grep -qF "envie o Modelo C2" <<<"$saida" ;;
      reexibir) grep -qF "A vaga deixou de estar oculta. Ela volta a ser oferecida" <<<"$saida" ;;
    esac || { echo "✗ moderar.sh $comando: a resposta não é a esperada" >&2; printf '%s\n' "$saida" >&2; exit 1; }
    grep -qF "Próximo passo:" <<<"$saida" && ! grep -qF '"vaga_id"' <<<"$saida" || { echo "✗ moderar.sh $comando: respondeu sem a frase e o próximo passo" >&2; printf '%s\n' "$saida" >&2; exit 1; }
    echo "  ✓ moderar.sh $comando: fez o que diz e gravou o motivo como veio"
  }
  moderar_vaga ocultar        "select privado.vaga_oculta('$VAGA_ID'::uuid)"          t
  moderar_vaga reexibir       "select privado.vaga_oculta('$VAGA_ID'::uuid)"          f
  moderar_vaga ocultar-texto  "select privado.texto_da_vaga_oculto('$VAGA_ID'::uuid)" t
  moderar_vaga reexibir-texto "select privado.texto_da_vaga_oculto('$VAGA_ID'::uuid)" f

  # ── Teste 6b: quem roda o moderar.sh diz em qual banco ──────────────────────
  # O serviço do psql aponta para este mesmo banco, por TCP: para o script, é um servidor. Endereços e senhas daqui são falsos.
  PASTA_DO_BANCO=$(mktemp -d "${TMPDIR:-/tmp}/frila-teste-banco.XXXXXX")
  porta=$(docker port "$DB" 5432/tcp | head -1 | sed 's/.*://')
  cat > "$PASTA_DO_BANCO/pg_service.conf" <<EOF
[ensaio_local]
host=127.0.0.1
port=$porta
dbname=postgres
user=postgres

[aqui]
host=127.0.0.1
port=$porta
dbname=postgres
user=postgres

[ensaio_sem_host]
dbname=postgres
user=postgres

[sem_resposta]
host=127.0.0.1
port=1
dbname=postgres
user=postgres
password=senha-de-exemplo

[sem_nome]
host=db.exemplo.invalid
dbname=postgres
user=postgres
password=senha-de-exemplo
EOF
  # O terminal de mentira: responde à confirmação e devolve o que saiu.
  cat > "$PASTA_DO_BANCO/terminal.py" <<'PYTHON'
import os, pty, sys
respostas, comando = sys.argv[1].split(','), sys.argv[2:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(comando[0], comando)
saida, respondidas = b'', 0
while True:
    try:
        parte = os.read(fd, 4096)
    except OSError:
        break
    if not parte:
        break
    saida += parte
    if respondidas < len(respostas) and saida.count(b', digite ') > respondidas:
        os.write(fd, (respostas[respondidas] + '\n').encode())
        respondidas += 1
sys.stdout.write(saida.decode('utf-8', 'replace'))
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PYTHON
  ensaio() { env PGSERVICEFILE="$PASTA_DO_BANCO/pg_service.conf" PGPASSWORD=postgres MODERAR_ENSAIO_NESTE_COMPUTADOR=1 "$@"; }
  no_servico() { vigiar ensaio ./scripts/moderar.sh "$@" </dev/null; }
  no_terminal() {
    local resposta="$1" tela codigo=0; shift
    tela=$(ensaio python3 -I "$PASTA_DO_BANCO/terminal.py" "$resposta" ./scripts/moderar.sh "$@") || codigo=$?
    grep -E "$DO_SHELL" <<<"$tela" >>"$VIGIA" || true
    printf '%s\n' "$tela"
    return "$codigo"
  }
  recusa() { # recusa <nome> <trecho esperado> <comando…>
    local nome="$1" trecho="$2" saida; shift 2
    if saida=$("$@" 2>&1); then falhou "$nome: saiu como sucesso" "$saida"; fi
    grep -qF "$trecho" <<<"$saida" || falhou "$nome: não explicou (esperava '$trecho')" "$saida"
    ! grep -qE 'senha-de-exemplo|exemplo\.invalid|127\.0\.0\.1' <<<"$saida" || falhou "$nome: imprimiu endereço ou senha" "$saida"
  }
  oculta() { psql_cmd -tAc "select privado.vaga_oculta('$VAGA_ID'::uuid)"; }
  moderar_local() { vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local "$@" </dev/null; }

  recusa "moderar.sh sem banco" "Diga em qual banco" ./scripts/moderar.sh
  # Comando fora das listas do moderar.sh só mostra a ajuda: chegar à recusa do banco prova que ele é reconhecido.
  recusa "moderar.sh assumir com protocolo inválido" "não é um protocolo" moderar_local assumir zzz "$OPERADOR_ID"
  recusa "moderar.sh pendentes sem banco" "Faltou dizer o banco" ./scripts/moderar.sh pendentes
  recusa "moderar.sh com endereço no lugar do banco" "não vão na linha de comando" \
    ./scripts/moderar.sh "postgresql://postgres:senha-de-exemplo@db.exemplo.invalid:5432/postgres" pendentes
  recusa "moderar.sh local parado" "supabase start" env DB_CONTAINER=nao-existe-este-conteiner ./scripts/moderar.sh local pendentes
  for servico in sem_resposta sem_nome nao_existe; do
    recusa "moderar.sh pelo serviço $servico" "Não consegui ler o banco pelo serviço" no_servico "$servico" pendentes
    # A saída vai para uma variável: num cano com pipefail, a recusa do script faria a condição passar sempre.
    saida=$(no_servico "$servico" pendentes 2>&1 || true)
    ! grep -qF "supabase start" <<<"$saida" || falhou "moderar.sh pelo serviço $servico: mandou subir o banco local" "$saida"
  done
  # A ligação que cai depois da primeira consulta: o psql de mentira responde à marca e falha como o de verdade, com o endereço.
  mkdir "$PASTA_DO_BANCO/falso"
  cat > "$PASTA_DO_BANCO/falso/psql" <<'EOF'
#!/bin/sh
conferencia=nao anterior=
for a in "$@"; do
  if [ "$anterior" = -f ] && [ "$a" != - ] && grep -q inet_server_addr "$a"; then conferencia=sim; fi
  anterior=$a
done
echo "$conferencia" >> "$0.ligacoes"
case "$(cat)" in *privado.ambiente*) echo f; exit 0 ;; esac
echo 'psql: error: connection to server at "db.exemplo.invalid" (127.0.0.1), port 5432 failed: Connection refused' >&2
exit 2
EOF
  chmod +x "$PASTA_DO_BANCO/falso/psql"
  recusa "moderar.sh com a ligação caindo no meio" "o endereço não é mostrado" env PATH="$PASTA_DO_BANCO/falso:$PATH" ./scripts/moderar.sh ensaio_local pendentes
  [ "$(tr '\n' ' ' < "$PASTA_DO_BANCO/falso/psql.ligacoes")" = "sim sim " ] \
    || falhou "moderar.sh: houve ligação por serviço sem a conferência de que não é este computador" "$(cat "$PASTA_DO_BANCO/falso/psql.ligacoes")"

  recusa "moderar.sh por serviço que aponta para este computador" "liga a este computador" no_servico aqui pendentes
  recusa "moderar.sh pelo ensaio sem a variável" "liga a este computador" \
    env PGSERVICEFILE="$PASTA_DO_BANCO/pg_service.conf" PGPASSWORD=postgres ./scripts/moderar.sh ensaio_local pendentes
  # Com o PGHOST e o PGPORT do terminal apontando para o banco daqui, o serviço sem host não pode herdá-los.
  recusa "moderar.sh por serviço sem host" "ensaio_sem_host" env PGHOST=127.0.0.1 PGPORT="$porta" \
    PGSERVICEFILE="$PASTA_DO_BANCO/pg_service.conf" PGPASSWORD=postgres MODERAR_ENSAIO_NESTE_COMPUTADOR=1 ./scripts/moderar.sh ensaio_sem_host pendentes
  echo "  ✓ moderar.sh: sem banco recusa, e recusa nenhuma imprime endereço ou senha"

  saida=$(moderar_local codigos-para-rever 2>"$PASTA_DO_BANCO/erro") || falhou "moderar.sh local codigos-para-rever falhou" "$saida"
  [ "$saida" = "nenhuma pendência no banco local" ] && grep -qF "Banco local" "$PASTA_DO_BANCO/erro" \
    || falhou "moderar.sh: a lista vazia do local não disse que é a do local" "$saida"
  saida=$(no_servico ensaio_local codigos-para-rever 2>"$PASTA_DO_BANCO/erro") || falhou "moderar.sh: leitura pelo serviço pediu confirmação ou falhou" "$saida"
  [ "$saida" = "nenhuma pendência no servidor ensaio_local" ] && grep -qF "Sem marca de teste: trate como servidor real." "$PASTA_DO_BANCO/erro" \
    || falhou "moderar.sh: pelo serviço, faltou dizer o banco" "$saida $(cat "$PASTA_DO_BANCO/erro")"
  echo "  ✓ moderar.sh: diz em qual banco está, e a lista vazia também"

  recusa "moderar.sh: mudar no servidor sem terminal" "pede a confirmação num terminal" \
    no_servico ensaio_local ocultar "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE"
  [ "$(oculta)" = f ] || falhou "moderar.sh: sem terminal, ocultou mesmo assim"
  if saida=$(no_terminal REAL ensaio_local ocultar "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE"); then
    falhou "moderar.sh: aceitou outra palavra no lugar do nome do serviço" "$saida"
  fi
  grep -qF "Isto muda dados no servidor ensaio_local. Para confirmar, digite ensaio_local:" <<<"$saida" && [ "$(oculta)" = f ] \
    || falhou "moderar.sh: a confirmação não disse onde, ou mudou sem ela" "$saida"
  saida=$(no_terminal ensaio_local ensaio_local ocultar "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE") \
    || falhou "moderar.sh: com o nome do serviço digitado, não fez" "$saida"
  [ "$(oculta)" = t ] || falhou "moderar.sh: confirmado, e a vaga não ficou oculta" "$saida"
  saida=$(moderar_local reexibir "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" 2>&1) || falhou "moderar.sh: no local, mudar pediu confirmação" "$saida"
  echo "  ✓ moderar.sh: fora do local, mudar pede o nome do serviço digitado num terminal"

  if [ "$(psql_cmd -tAc 'select count(*) from privado.ambiente')" = 0 ]; then
    psql_cmd -c "insert into privado.ambiente (id, eh_teste) values (true, true)" >/dev/null
    POS_MARCA_DE_TESTE=1
    saida=$(no_servico ensaio_local codigos-para-rever 2>&1) || falhou "moderar.sh: leitura no banco marcado falhou" "$saida"
    grep -qF "Servidor de teste (serviço ensaio_local)." <<<"$saida" && grep -qF "nenhuma pendência no servidor de teste ensaio_local" <<<"$saida" \
      || falhou "moderar.sh: não leu a marca de teste do banco" "$saida"
    recusa "moderar.sh: mudar no servidor de teste sem terminal" "pede a confirmação num terminal" \
      no_servico ensaio_local ocultar "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE"
    psql_cmd -c "delete from privado.ambiente" >/dev/null
    POS_MARCA_DE_TESTE=0
    echo "  ✓ moderar.sh: a marca de teste vem do banco, e o teste também pede o nome"
  fi

  # ── Teste 6c: recusa não sai como sucesso, e o dia a dia passa pelo moderar.sh ──
  for sql in anular-falta confirmar-presenca conta-do-documento encerrar-denuncia fechar-chamado-sem-email moderar-conteudo reativar-conta \
             retirar-documento-da-conta suspender-conta desfazer-troca-de-documento marcar-suspensao-na-casa; do
    # Sem ON_ERROR_STOP na linha, de propósito: é o próprio arquivo que tem de sair com erro.
    if saida=$(docker exec -i "$DB" psql -U postgres -d postgres -X -q < "supabase/operacao/$sql.sql" 2>&1); then
      falhou "$sql.sql sem variável saiu como sucesso" "$saida"
    fi
    grep -qE 'ERROR: +(variável|Falta|informe) ' <<<"$saida" || falhou "$sql.sql sem variável: a recusa não disse o que falta" "$saida"
  done
  echo "  ✓ os .sql de operação: variável faltando sai com erro"

  # ── Voltas da confirmação de presença: cada ensaio numa transação desfeita no fim ──
  VOLTA_435=supabase/operacao/voltar-confirmar-presenca.sql
  VOLTA_429=supabase/operacao/voltar-vaga-guardada-sem-casa.sql
  VOLTA_436=supabase/operacao/voltar-prazo-da-resposta.sql
  ensaia_volta() { { echo 'begin;'; cat; echo 'rollback;'; } | psql_cmd -tA 2>&1; }
  if saida=$(ensaia_volta < "$VOLTA_429"); then
    falhou "volta da 429 antes da volta da confirmação de presença: rodou" "$saida"
  fi
  grep -qF 'rode antes supabase/operacao/voltar-confirmar-presenca.sql' <<<"$saida" \
    || falhou "volta da 429 antes da volta da confirmação de presença: recusou por outro motivo" "$saida"
  O_QUE_FICOU="select concat_ws('|', 'ficou', to_regclass('privado.presenca_confirmada_pela_equipe') is not null,
       to_regprocedure('privado.operacao_confirmar_presenca(uuid,text,uuid)') is null,
       (select string_agg(privado.ato_da_equipe(o.motivo, o.resultado), ',') from public.ocorrencia o where o.motivo = 'Confirmação de presença pela Equipe Frila: ensaio'),
       (select prosrc ~ 'quem_confirmou_o_checkin' from pg_proc where oid = 'privado.turno_em_json(uuid,uuid)'::regprocedure),
       (select prosrc ~ 'for no key update' from pg_proc where oid = 'privado.recalcular_comparecimento(uuid)'::regprocedure));"
  MIGRACAO_435=supabase/migrations/20261225435000_confirmar_presenca.sql
  saida=$({
    echo "with o as (insert into public.ocorrencia (tipo, usuario_id, autor_id, motivo, criada_em, resolvido_em, resultado)
      values ('suporte', '$ALVO_ID', '$OPERADOR_ID', 'Confirmação de presença pela Equipe Frila: ensaio', now(), now(), 'Presença confirmada pela Equipe Frila.') returning id)
      insert into privado.presenca_confirmada_pela_equipe select id, gen_random_uuid(), now(), '$OPERADOR_ID', now(), 'ensaio' from o;"
    cat "$VOLTA_435"; echo "$O_QUE_FICOU"; cat "$MIGRACAO_435"; echo "$O_QUE_FICOU"
    cat "$VOLTA_435"; cat "$VOLTA_436"; cat "$VOLTA_429"; echo "$O_QUE_FICOU"
  } | ensaia_volta) || falhou "volta, ida reaplicada e volta da confirmação de presença, com confirmação gravada" "$saida"
  [ "$(grep -cxF 'ficou|t|t|presenca_confirmada|t|t' <<<"$saida")" = 2 ] || falhou "uma das voltas tirou o que a confirmação gravada precisa" "$saida"
  grep -qxF 'ficou|t|f|presenca_confirmada|t|t' <<<"$saida" || falhou "a ida reaplicada depois da volta não trouxe o comando" "$saida"
  # Sem nenhuma gravada, desfaz tudo, e a volta da 429 roda em seguida.
  saida=$({
    echo "set local privado.retencao = 'on';
      delete from public.ocorrencia o where o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'presenca_confirmada';"
    cat "$VOLTA_435"; echo "$O_QUE_FICOU"; cat "$VOLTA_436"; cat "$VOLTA_429"
  } | ensaia_volta) || falhou "volta da confirmação de presença e, depois, a da 429" "$saida"
  grep -qxF 'ficou|f|t|f|f' <<<"$saida" || falhou "a volta sem confirmação gravada deixou sobra" "$saida"
  if saida=$({ cat "$VOLTA_435"; cat "$VOLTA_429"; } | ensaia_volta); then
    falhou "volta da 429 antes da volta do prazo da resposta: rodou" "$saida"
  fi
  grep -qF 'rode antes supabase/operacao/voltar-prazo-da-resposta.sql' <<<"$saida" \
    || falhou "volta da 429 antes da volta do prazo da resposta: recusou por outro motivo" "$saida"
  # A anotação antiga sem vaga escondida: a ida a liga às vagas que quem publicou tinha na casa, e a volta guarda a ligação.
  MIGRACAO_436=supabase/migrations/20261225436000_prazo_da_resposta_sobre_a_vaga.sql
  DA_ANTIGA="from public.ocorrencia o join privado.ocorrencia_de_resposta x on x.ocorrencia_id = o.id where o.motivo = 'Moderação Endereço fora do problema: ensaio'"
  saida=$({
    echo "set local privado.retencao = 'on';
      delete from privado.vaga_ocultada x using public.vaga v where v.id = x.vaga_id and v.estabelecimento_id = '$ESTAB_ID';
      insert into public.ocorrencia (tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado)
      select 'suporte', v.publicado_por, v.estabelecimento_id, '$OPERADOR_ID', 'Moderação Endereço fora do problema: ensaio', now(), now(),
             'Endereço conferido pela Equipe Frila na vaga escondida.' from public.vaga v where v.id = '$VAGA_ID';
      set local privado.retencao = 'off';"
    cat "$MIGRACAO_436"; echo "select concat_ws('|', 'antiga', count(*) > 0) $DA_ANTIGA;"
    cat "$VOLTA_436"
    echo "select concat_ws('|', 'ficou436', count(*) > 0, min(p.classe), to_regprocedure('privado.apagar_respostas_sobre_a_vaga_vencidas()') is null)
            from public.ocorrencia o join privado.ocorrencia_de_resposta x on x.ocorrencia_id = o.id
            cross join lateral privado.prazo_da_ocorrencia(o.id) p where o.motivo = 'Moderação Endereço fora do problema: ensaio';"
  } | ensaia_volta) || falhou "prazo da resposta: ida de novo sobre uma anotação antiga, e a volta dela" "$saida"
  grep -qxF 'antiga|t' <<<"$saida" || falhou "a anotação antiga sem vaga escondida ficou sem vaga ligada" "$saida"
  grep -qxF 'ficou436|t|resposta_sobre_a_vaga|t' <<<"$saida" || falhou "a volta do prazo da resposta tirou o que a anotação gravada precisa" "$saida"
  echo "  ✓ voltas: a da 429 espera a da confirmação de presença, e o que já foi confirmado continua valendo"
  # A volta da guarda de acesso tira o passo da rotina e a função, e a ida põe os dois de novo.
  VOLTA_437=supabase/operacao/voltar-guarda-de-acesso-sai-em-5-anos.sql
  MIGRACAO_437=supabase/migrations/20261225437000_guarda_de_acesso_sai_em_5_anos.sql
  DA_GUARDA="select concat_ws('|', 'ficou437', to_regprocedure('privado.apagar_guardas_de_acesso_vencidas(integer)') is null,
       (select prosrc !~ 'guardas_de_acesso_vencidas' from pg_proc where oid = 'privado.executar_retencao_diaria()'::regprocedure));"
  saida=$({ cat "$VOLTA_437"; echo "$DA_GUARDA"; cat "$MIGRACAO_437"; echo "$DA_GUARDA"; } | ensaia_volta) \
    || falhou "volta da guarda de acesso e a ida de novo" "$saida"
  grep -qxF 'ficou437|t|t' <<<"$saida" || falhou "a volta da guarda de acesso deixou o passo ou a função" "$saida"
  grep -qxF 'ficou437|f|f' <<<"$saida" || falhou "a ida depois da volta não repôs o passo e a função" "$saida"
  echo "  ✓ volta da guarda de acesso: sai e volta a entrar"

  psql_cmd -c "insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
    values ('$SUSP_ID', 'profissional', 'Conta sintética a suspender', 'susp-$RAND_SFX@frila.test', '1990-01-01', '2026-09-22', now())" >/dev/null
  estado() { psql_cmd -tAc "select estado from public.usuario where id = '$SUSP_ID'"; }
  MOTIVO_DA_CONTA="Falta de respeito no turno, contra a seção 8 dos Termos de Uso."
  recusa "moderar.sh suspender no servidor sem terminal" "pede a confirmação num terminal" \
    no_servico ensaio_local suspender "$SUSP_ID" "$OPERADOR_ID" "$MOTIVO_DA_CONTA"
  if saida=$(no_terminal ensaio_local,nao ensaio_local suspender "$SUSP_ID" "$OPERADOR_ID" "$MOTIVO_DA_CONTA"); then
    falhou "moderar.sh suspender sem CONFIRMO saiu como sucesso" "$saida"
  fi
  grep -qF "$MOTIVO_DA_CONTA" <<<"$saida" && [ "$(estado)" = ativa ] || falhou "moderar.sh suspender: faltou mostrar o texto, ou mudou sem CONFIRMO" "$saida"
  for trecho in 'turnos futuros cancelados: 0' 'vagas que saem: 0' 'candidaturas retiradas: 0' 'NÃO recebe e-mail sozinha: o Modelo A é enviado à mão'; do
    grep -qF "$trecho" <<<"$saida" || falhou "moderar.sh suspender: a prévia não disse '$trecho'" "$saida"
  done
  ! grep -qE 'o_banco_vai_recusar|psql|confirmo=' <<<"$saida" || falhou "moderar.sh suspender: a tela ainda traz coluna do banco ou instrução de psql" "$saida"
  # O que o banco recusa sai em português, sem pedir o CONFIRMO.
  if saida=$(moderar_local suspender "$SUSP_ID" "$OPERADOR_ID" "Suspensa depois de denúncia." 2>&1); then falhou "moderar.sh suspender com motivo que cita denúncia saiu como sucesso" "$saida"; fi
  grep -qF "o motivo cita denúncia" <<<"$saida" && ! grep -qF "digite CONFIRMO" <<<"$saida" && [ "$(estado)" = ativa ] \
    || falhou "moderar.sh suspender: a recusa do motivo não veio em português antes do CONFIRMO" "$saida"
  saida=$(no_terminal ensaio_local,CONFIRMO ensaio_local suspender "$SUSP_ID" "$OPERADOR_ID" "$MOTIVO_DA_CONTA") \
    || falhou "moderar.sh suspender falhou" "$saida"
  [ "$(estado)" = suspensa ] || falhou "moderar.sh suspender: confirmado, e a conta não ficou suspensa" "$saida"
  grep -qF "Conta suspensa. Turnos cancelados: 0." <<<"$saida" && grep -qF "envie o Modelo A" <<<"$saida" && ! grep -qF '"estado_atual"' <<<"$saida" \
    || falhou "moderar.sh suspender: faltou a frase do que aconteceu e o próximo passo" "$saida"
  saida=$(moderar_local suspender "$SUSP_ID" "$OPERADOR_ID" "$MOTIVO_DA_CONTA" 2>&1) && grep -qF "já está suspensa" <<<"$saida" && ! grep -qF "digite CONFIRMO" <<<"$saida" \
    || falhou "moderar.sh suspender de conta suspensa não disse que já está" "$saida"
  recusa "moderar.sh reativar no servidor sem terminal" "pede a confirmação num terminal" \
    no_servico ensaio_local reativar "$SUSP_ID" "$OPERADOR_ID" "Contestação aceita."
  saida=$(no_terminal ensaio_local ensaio_local reativar "$SUSP_ID" "$OPERADOR_ID" "Contestação aceita.") || falhou "moderar.sh reativar falhou" "$saida"
  [ "$(estado)" = ativa ] || falhou "moderar.sh reativar: a conta não voltou" "$saida"
  grep -qF "Conta reativada." <<<"$saida" && grep -qF "Modelo B" <<<"$saida" && ! grep -qF '"estado_atual"' <<<"$saida" \
    || falhou "moderar.sh reativar: faltou a frase e o próximo passo" "$saida"
  echo "  ✓ moderar.sh suspender e reativar: confirmação no servidor, e sem terminal recusam"

  um=$(uuid_gen) outro=$(uuid_gen)
  psql_cmd -c "insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem) values
    ('$um', 'suporte', '$ALVO_ID', '$ALVO_ID', 'outro', 'app'), ('$outro', 'suporte', '$ALVO_ID', '$ALVO_ID', 'outro', 'app')" >/dev/null
  resultado() { psql_cmd -tAc "select coalesce(resultado, '-') from public.ocorrencia where id = '$1'"; }
  moderar_local fechar-chamado "$um" "Orientado por e-mail, d'uma vez." >/dev/null 2>&1 || falhou "moderar.sh fechar-chamado pelo id falhou"
  moderar_local fechar-chamado "$(printf '%s' "$outro" | tr -d '-' | cut -c 1-8)" >/dev/null 2>&1 || falhou "moderar.sh fechar-chamado pelo protocolo falhou"
  [ "$(resultado "$um")" = "Orientado por e-mail, d'uma vez." ] && [ "$(resultado "$outro")" = sem_email_recebido ] \
    || falhou "moderar.sh fechar-chamado não gravou o resultado" "$(resultado "$um") | $(resultado "$outro")"
  echo "  ✓ moderar.sh fechar-chamado: pelo id e pelo protocolo curto"

  # Dois chamados abertos com os mesmos 8 caracteres, e um protocolo que não é de ninguém.
  gemeo=$(uuid_gen)
  outro_gemeo="${gemeo:0:8}$(uuid_gen | cut -c 9-)"
  psql_cmd -c "insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem) values
    ('$gemeo', 'suporte', '$ALVO_ID', '$ALVO_ID', 'outro', 'app'), ('$outro_gemeo', 'suporte', '$ALVO_ID', '$ALVO_ID', 'outro', 'app')" >/dev/null
  recusa "fechar-chamado com o protocolo de dois" "Use o ocorrencia_id inteiro" moderar_local fechar-chamado "${gemeo:0:8}"
  [ "$(resultado "$gemeo")$(resultado "$outro_gemeo")" = "--" ] || falhou "moderar.sh fechar-chamado: recusou o protocolo de dois, e mudou"
  moderar_local fechar-chamado "$gemeo" >/dev/null 2>&1 || falhou "moderar.sh fechar-chamado pelo id inteiro de um dos dois falhou"
  [ "$(resultado "$gemeo") $(resultado "$outro_gemeo")" = "sem_email_recebido -" ] || falhou "moderar.sh fechar-chamado pelo id mexeu no outro"
  for chave in 00000000 "$(uuid_gen)" "$gemeo"; do
    recusa "fechar-chamado sem chamado aberto ($chave)" "nenhum chamado de suporte aberto" moderar_local fechar-chamado "$chave"
  done
  echo "  ✓ moderar.sh fechar-chamado: protocolo de dois e chamado que não há saem com erro, sem mudar nada"

  # ── Teste 6d: o alvo de cada caso, na leitura e antes da confirmação ────────
  # Quem denuncia é a conta suspensa e reativada acima: o nome dela e o relato não podem aparecer na lista.
  pela_vaga=$(uuid_gen) pelo_turno=$(uuid_gen) so_casa=$(uuid_gen) de_conta=$(uuid_gen) pos=$(uuid_gen) prof_turno=$(uuid_gen) prof_chamada=$(uuid_gen)
  psql_cmd -c "
    insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
      select '$pos', v.id, 'confirmada', '$PROF_ID', now(), v.inicio_em, v.fim_em from public.vaga v where v.id = '$VAGA_ID';
    insert into public.turno (id, posicao_id, valor_acordado_centavos) values ('$pelo_turno', '$pos', 15000);
    insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, usuario_id, turno_id, motivo, relato) values
      ('$pela_vaga', 'denuncia', '$SUSP_ID', '$ESTAB_ID', null, null, 'golpe', 'relato sintetico que nao sai na lista'),
      ('$pelo_turno', 'denuncia', '$SUSP_ID', '$ESTAB_ID', null, '$pelo_turno', 'assedio', 'relato sintetico que nao sai na lista'),
      ('$so_casa', 'denuncia', '$SUSP_ID', '$ESTAB_ID', null, null, 'discriminacao', 'relato sintetico que nao sai na lista'),
      ('$de_conta', 'denuncia', '$SUSP_ID', null, '$ALVO_ID', null, 'risco_seguranca', 'relato sintetico que nao sai na lista');
    insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id) values ('$pela_vaga', '$VAGA_ID');
    insert into public.ocorrencia (id, tipo, autor_id, usuario_id, turno_id, chamada_id, motivo, relato) values
      ('$prof_turno', 'denuncia', '$PUB_ID', '$ALVO_ID', '$pelo_turno', null, 'assedio', 'relato sintetico que nao sai na lista'),
      ('$prof_chamada', 'denuncia', '$PUB_ID', '$ALVO_ID', null, '$CHAMADA_ID', 'outro', 'relato sintetico que nao sai na lista');
  " >/dev/null
  saida=$(moderar_local pendentes 2>&1) || falhou "moderar.sh pendentes falhou" "$saida"
  # Uma linha por caso: a saída larga vem em um campo por linha, e aqui ela volta a se juntar pelo protocolo.
  caso() {
    python3 -I -c 'import re,sys
texto, ident = sys.stdin.read(), sys.argv[1]
for parte in re.split(r"(?m)^.*RECORD.*$", texto):
    if re.search(r"protocolo\s*\|\s*" + ident, parte): print(parte); break
else:
    print("\n".join(l for l in texto.splitlines() if l.split("|")[1:2] and ident in l.split("|")[1]))' "$1" <<<"$saida"; }
  esperado_da_vaga="$VAGA_ID · $(psql_cmd -tAc "select f.nome from public.vaga v join public.funcao f on f.id = v.funcao_id where v.id = '$VAGA_ID'") · "
  for id in "$pela_vaga" "$pelo_turno" "$OC_DENUNCIA"; do
    grep -qF "$esperado_da_vaga" <<<"$(caso "$id")" && grep -qF "casa Estabelecimento Teste Operacao" <<<"$(caso "$id")" \
      || falhou "moderar.sh pendentes: o caso não mostrou a vaga (pela denúncia, pelo turno ou pela chamada)" "$(caso "$id")"
  done
  grep -qF "não ligada a uma vaga · casa Estabelecimento Teste Operacao, 1 vaga(s) publicada(s) ou futura(s): ./scripts/moderar.sh local vagas $ESTAB_ID" <<<"$(caso "$so_casa")" \
    || falhou "moderar.sh pendentes: a denúncia só da casa não disse onde procurar" "$(caso "$so_casa")"
  grep -qF "$ALVO_ID · Alvo Teste Operacao" <<<"$(caso "$de_conta")" && grep -qF "não ligada a uma vaga" <<<"$(caso "$de_conta")" \
    || falhou "moderar.sh pendentes: a denúncia de pessoa não mostrou a conta" "$(caso "$de_conta")"
  # Contra um profissional, a casa da vaga é quem denunciou: nem casa, nem vaga, nem função, nem dia.
  for par in "$prof_turno:de um turno" "$prof_chamada:de uma chamada"; do
    linha=$(caso "${par%%:*}")
    grep -qF "| ${par#*:} " <<<"$linha" && ! grep -qE "Estabelecimento Teste|$VAGA_ID" <<<"$linha" \
      || falhou "moderar.sh pendentes: a denúncia contra o profissional mostrou a casa ou a vaga de quem denunciou" "$linha"
  done
  ! grep -qE 'Conta sintética a suspender|relato sintetico|Relato teste' <<<"$saida" || falhou "moderar.sh pendentes: mostrou quem denunciou ou o relato" "$saida"
  saida=$(psql_file "$DIR_OPERACAO/consultar-ocorrencias.sql")
  grep -qF "$VAGA_ID" <<<"$saida" && grep -qF "vagas $ESTAB_ID" <<<"$saida" || falhou "consultar-ocorrencias.sql não disse a vaga nem onde procurar" "$saida"
  saida=$(moderar_local vagas "$ESTAB_ID" 2>&1) || falhou "moderar.sh vagas falhou" "$saida"
  grep -qF "$VAGA_ID" <<<"$saida" || falhou "moderar.sh vagas não listou a vaga da casa" "$saida"
  echo "  ✓ moderar.sh: a leitura diz o alvo de cada caso, sem quem denunciou nem o relato"

  # As duas telas com os mesmos casos vivos. A casa desta vaga denunciou um profissional, pelo turno e pela chamada: em `pendentes`
  # eles não dizem a casa; se a tela de ocultar os listasse ao lado da vaga, o protocolo ligaria uma coisa à outra.
  for comando in ocultar ocultar-texto; do
    saida=$(moderar_local "$comando" "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" 2>&1) || falhou "moderar.sh $comando com os casos vivos falhou" "$saida"
    for id in "$pela_vaga" "$pelo_turno" "$OC_DENUNCIA"; do
      grep -qF "$id" <<<"$saida" || falhou "moderar.sh $comando: não listou uma denúncia contra a casa desta vaga" "$saida"
    done
    for id in "$prof_turno" "$prof_chamada" "$de_conta"; do
      ! grep -qF "$id" <<<"$saida" || falhou "moderar.sh $comando: listou uma denúncia contra profissional, que liga a casa a quem denunciou" "$saida"
    done
  done
  moderar_local reexibir "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh reexibir depois das duas telas falhou"
  moderar_local reexibir-texto "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh reexibir-texto depois das duas telas falhou"
  echo "  ✓ moderar.sh ocultar: lista só as denúncias contra a casa"

  nada=$(uuid_gen)
  for comando in ocultar reexibir ocultar-texto reexibir-texto; do
    recusa "moderar.sh $comando de vaga que não há" "não há vaga com esse id" no_servico ensaio_local "$comando" "$nada" "$OPERADOR_ID" "motivo"
  done
  for comando in suspender reativar; do
    recusa "moderar.sh $comando de conta que não há" "não há conta com esse id" no_servico ensaio_local "$comando" "$nada" "$OPERADOR_ID" "motivo"
  done
  for comando in foto-ver foto-aprovar foto-recusar; do
    recusa "moderar.sh $comando de foto que não há" "não há foto com esse id" moderar_local "$comando" "$nada" "$OPERADOR_ID"
  done
  recusa "moderar.sh foto-pedido de conta que não há" "não há conta com esse id" moderar_local foto-pedido "$nada" "2027-01-10 10:00" "$OPERADOR_ID"
  recusa "moderar.sh foto-pedido de casa que não há" "não há casa com esse id" moderar_local foto-pedido "$ALVO_ID" "2027-01-10 10:00" "$OPERADOR_ID" "$nada"
  recusa "moderar.sh foto-respondida de pedido que não há" "não há pedido com esse id" moderar_local foto-respondida "$nada" "2027-01-10 10:00" "$OPERADOR_ID"
  recusa "moderar.sh vagas de casa que não há" "não há casa com esse id" moderar_local vagas "$nada"
  # Os comandos que montam o nome da função: chegam à função certa, que recusa o lote que não há.
  recusa "moderar.sh manter-codigos de lote que não há" '"details" : "lote"' moderar_local manter-codigos "$OPERADOR_ID" foto 01/2026 em_uso
  confirmado_local() { echo CONFIRMO | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local "$@"; }
  recusa "moderar.sh apagar-codigos de lote que não há" '"details" : "lote"' confirmado_local apagar-codigos "$OPERADOR_ID" foto 01/2026 funcao_encerrada

  saida=$(no_terminal nao ensaio_local ocultar "$VAGA_ID" "$OPERADOR_ID" "motivo") && falhou "moderar.sh ocultar sem o nome saiu como sucesso" "$saida"
  antes=${saida%%Isto muda dados*}
  [ "$antes" != "$saida" ] && grep -qF "▸ Vaga de " <<<"$antes" && grep -qF "casa Estabelecimento Teste Operacao" <<<"$antes" \
    || falhou "moderar.sh ocultar: a vaga não aparece antes da pergunta" "$saida"
  saida=$(no_terminal nao ensaio_local suspender "$SUSP_ID" "$OPERADOR_ID" "motivo") && falhou "moderar.sh suspender sem o nome saiu como sucesso" "$saida"
  grep -qF "▸ Conta de Conta sintética a suspender · susp-$RAND_SFX@frila.test · profissional · ativa" <<<"${saida%%Isto muda dados*}" \
    || falhou "moderar.sh suspender: nome, e-mail e estado não aparecem antes da pergunta" "$saida"
  psql_cmd -c "insert into privado.revisao_de_foto (id, usuario_id, origem, pedida_em) values ('$nada', '$ALVO_ID', 'suporte', now())" >/dev/null
  saida=$(moderar_local foto-respondida "$nada" "2027-01-10 10:00" "$OPERADOR_ID" 2>&1 || true)
  grep -qF "▸ Pedido de foto de Alvo Teste Operacao · alvo-$RAND_SFX@frila.test" <<<"$saida" || falhou "moderar.sh foto-respondida: não disse de quem é o pedido" "$saida"
  psql_cmd -c "set privado.retencao = 'on'; delete from privado.revisao_de_foto where id = '$nada'; delete from public.ocorrencia where id in ('$pela_vaga', '$pelo_turno', '$so_casa', '$de_conta', '$prof_turno', '$prof_chamada'); delete from public.turno where posicao_id = '$pos'; delete from public.posicao where id = '$pos';" >/dev/null
  echo "  ✓ moderar.sh: antes de perguntar mostra o alvo, e id que não existe é recusado ali"

  # Os números da prévia são os desta conta: quem publicou é a única pessoa da casa, que tem uma vaga futura. Nada fica gravado.
  saida=$(vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local suspender "$PUB_ID" "$OPERADOR_ID" "Falta de respeito no turno." </dev/null 2>&1) && falhou "moderar.sh suspender sem CONFIRMO saiu como sucesso" "$saida"
  grep -qF "vagas que saem: 1" <<<"$saida" && grep -qF "casa Estabelecimento Teste Operacao" <<<"$saida" \
    || falhou "moderar.sh suspender: a prévia não contou a vaga da casa" "$saida"
  [ "$(psql_cmd -tAc "select u.estado || ' ' || v.estado from public.usuario u, public.vaga v where u.id = '$PUB_ID' and v.id = '$VAGA_ID'")" = "ativa publicada" ] \
    && [ "$(psql_cmd -tAc "select count(*) from public.ocorrencia where usuario_id = '$PUB_ID' and tipo = 'suspensao'")" = 0 ] \
    || falhou "moderar.sh suspender: a prévia deixou rastro no banco" "$saida"
  echo "  ✓ moderar.sh suspender: a prévia conta o que sai, e não grava nada"

  # Um aviso do banco no meio não pode tomar o lugar da resposta.
  psql_cmd -c "create function public.fx_aviso_de_teste() returns trigger language plpgsql as \$\$ begin raise warning 'aviso sintetico'; return null; end \$\$;
    create trigger fx_aviso_de_teste after update on public.usuario for each row execute function public.fx_aviso_de_teste();" >/dev/null
  saida=$(vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local suspender "$PUB_ID" "$OPERADOR_ID" "Falta de respeito no turno." </dev/null 2>&1 || true)
  psql_cmd -c "drop trigger fx_aviso_de_teste on public.usuario; drop function public.fx_aviso_de_teste()" >/dev/null
  grep -qF "aviso sintetico" <<<"$saida" && grep -qF "vagas que saem: 1" <<<"$saida" && grep -qF "turnos futuros cancelados: 0" <<<"$saida" \
    || falhou "moderar.sh suspender: com um aviso do banco, a prévia perdeu os números" "$saida"
  echo "  ✓ moderar.sh: aviso do banco não toma o lugar da resposta"

  # ── Teste 6e: o que se mostrou é o que se faz ───────────────────────────────
  # A resposta só sai depois que o banco mudou por fora, como se outra pessoa agisse no meio.
  mkfifo "$PASTA_DO_BANCO/entrada"
  esperar_na_tela() { # <quantas perguntas>
    for _ in $(seq 1 150); do
      [ "$(grep -o 'digite CONFIRMO' "$PASTA_DO_BANCO/tela" | wc -l)" -ge "$1" ] && return 0
      sleep 0.2
    done
    falhou "moderar.sh suspender: a pergunta não saiu" "$(cat "$PASTA_DO_BANCO/tela")"
  }
  no_meio() { # <sql entre a prévia e o CONFIRMO> <segunda resposta, ou vazio> <usuario>
    local sql="$1" segunda="$2" conta="$3" pid codigo=0
    : > "$PASTA_DO_BANCO/tela"
    DB_CONTAINER="$DB" ./scripts/moderar.sh local suspender "$conta" "$OPERADOR_ID" "Falta de respeito no turno." \
      < "$PASTA_DO_BANCO/entrada" > "$PASTA_DO_BANCO/tela" 2>&1 &
    pid=$!
    exec 7> "$PASTA_DO_BANCO/entrada"
    esperar_na_tela 1
    psql_cmd -c "$sql" >/dev/null
    echo CONFIRMO >&7
    if [ -n "$segunda" ]; then esperar_na_tela 2; echo "$segunda" >&7; fi
    exec 7>&-
    wait "$pid" || codigo=$?
    saida=$(cat "$PASTA_DO_BANCO/tela")
    grep -E "$DO_SHELL" "$PASTA_DO_BANCO/tela" >>"$VIGIA" || true
    return "$codigo"
  }
  confirmado() { # <posicao> <turno> <profissional>: um turno confirmado na vaga da casa
    printf "insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
      select '%s', v.id, 'confirmada', '%s', now(), v.inicio_em, v.fim_em from public.vaga v where v.id = '%s';
      insert into public.turno (id, posicao_id, valor_acordado_centavos) values ('%s', '%s', 15000);" "$1" "$3" "$VAGA_ID" "$2" "$1"
  }
  pos=$(uuid_gen) turno=$(uuid_gen)
  no_meio "$(confirmado "$pos" "$turno" "$PROF_ID")" nao "$PUB_ID" && falhou "moderar.sh suspender: com um turno novo no meio, saiu como sucesso" "$saida"
  grep -qF "turnos futuros cancelados: 0" <<<"$saida" && grep -qF "A conta mudou desde a prévia: nada foi feito" <<<"$saida" \
    && grep -qF "turnos futuros cancelados: 1" <<<"$saida" && ! grep -qF "Conta suspensa." <<<"$saida" \
    || falhou "moderar.sh suspender: o turno confirmado no meio não desfez nem refez a prévia" "$saida"
  [ "$(psql_cmd -tAc "select u.estado || ' ' || p.estado || ' ' || v.estado from public.usuario u, public.posicao p, public.vaga v where u.id = '$PUB_ID' and p.id = '$pos' and v.id = '$VAGA_ID'")" = "ativa confirmada publicada" ] \
    || falhou "moderar.sh suspender: fez alguma coisa depois de a conta ter mudado" "$saida"
  psql_cmd -c "delete from public.turno where id = '$turno'; delete from public.posicao where id = '$pos';" >/dev/null

  no_meio "update public.usuario set estado = 'suspensa' where id = '$SUSP_ID'" "" "$SUSP_ID" && falhou "moderar.sh suspender de conta suspensa no meio saiu como sucesso" "$saida"
  grep -qF "A conta já foi suspensa por outra pessoa: nada mudou." <<<"$saida" && ! grep -qF "Modelo A por e-mail" <<<"$saida" \
    || falhou "moderar.sh suspender: suspensa por outra pessoa, e a tela não disse ou mandou o Modelo A" "$saida"
  psql_cmd -c "update public.usuario set estado = 'ativa' where id = '$SUSP_ID'" >/dev/null

  # Confirmando a prévia nova, faz o que ela diz.
  pos=$(uuid_gen) turno=$(uuid_gen) prof_susp=$(uuid_gen)
  psql_cmd -c "insert into public.profissional (id, usuario_id, ponto_base) values ('$prof_susp', '$SUSP_ID', 'POINT(-47.8825 -15.7942)'::extensions.geography)" >/dev/null
  no_meio "$(confirmado "$pos" "$turno" "$prof_susp")" CONFIRMO "$SUSP_ID" || falhou "moderar.sh suspender: confirmada a prévia nova, não fez" "$saida"
  grep -qF "Conta suspensa. Turnos cancelados: 1." <<<"$saida" && [ "$(estado)" = suspensa ] \
    || falhou "moderar.sh suspender: a suspensão confirmada não fez o que mostrou" "$saida"
  moderar_local reativar "$SUSP_ID" "$OPERADOR_ID" "Contestação aceita." >/dev/null 2>&1 || falhou "moderar.sh reativar depois do ensaio falhou"
  echo "  ✓ moderar.sh suspender: faz o que mostrou, ou nada"

  # A casa só é avisada quando o manual deixa.
  caso_proprio() { # <nome> <motivo> <separada_em: now() ou null>
    local nome="$1" id comando
    id=$(uuid_gen)
    psql_cmd -c "insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato) values ('$id', 'denuncia', '$SUSP_ID', '$ESTAB_ID', '$2', 'relato sintetico que nao sai na lista');
      insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id, separada_em) values ('$id', '$VAGA_ID', $3);" >/dev/null
    for comando in ocultar ocultar-texto; do
      saida=$(moderar_local "$comando" "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" 2>&1) || falhou "moderar.sh $comando com $nome falhou" "$saida"
      grep -qF "Continuam abertas" <<<"$saida" && grep -qF "caso com caminho próprio" <<<"$saida" && ! grep -qF "$id" <<<"$saida" \
        || falhou "moderar.sh $comando com $nome: o caso de caminho próprio tem de aparecer aberto, e sem protocolo" "$saida"
      grep -qF "NÃO avise a casa: siga o caminho próprio deste caso" <<<"$saida" && ! grep -qE 'Modelo C|Conta sintética|relato sintetico' <<<"$saida" \
        || falhou "moderar.sh $comando com $nome: sugeriu avisar a casa, ou disse de quem veio" "$saida"
    done
    # Com caso separado ligado à vaga nada dela volta ao ar. Desfeita a separação, volta.
    if [ "$3" != null ]; then
      for comando in reexibir reexibir-texto; do
        saida=$(moderar_local "$comando" "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" 2>&1) && falhou "moderar.sh $comando com $nome saiu como sucesso" "$saida"
        grep -qF "ligada a este conteúdo: ele não volta ao ar" <<<"$saida" && ! grep -qF "$id" <<<"$saida" \
          || falhou "moderar.sh $comando com $nome: a recusa não disse por quê, ou disse o protocolo" "$saida"
      done
      psql_cmd -c "update privado.denuncia_detalhe set separada_em = null where ocorrencia_id = '$id'" >/dev/null
    fi
    moderar_local reexibir "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh reexibir depois de $nome falhou"
    moderar_local reexibir-texto "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh reexibir-texto depois de $nome falhou"
    psql_cmd -c "set privado.retencao = 'on'; delete from public.ocorrencia where id = '$id'" >/dev/null
  }
  caso_proprio "caso separado" golpe "now()"
  caso_proprio "violência contra a mulher" violencia_mulher null
  echo "  ✓ moderar.sh ocultar: com caso que tem caminho próprio, manda não avisar a casa"

  # ── Teste 6f: ocultar não encerra; o que a equipe lê depois ─────────────────
  # O alvo desistiu de um turno e denunciou a casa em seguida: a falta fica suspensa enquanto a denúncia estiver aberta.
  pos=$(uuid_gen) turno=$(uuid_gen) com_falta=$(uuid_gen)
  psql_cmd -c "
    insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em, falta)
      select '$pos', v.id, 'cancelada', '$PROF_ID', now(), v.inicio_em, v.fim_em, true from public.vaga v where v.id = '$VAGA_ID';
    insert into public.turno (id, posicao_id, valor_acordado_centavos) values ('$turno', '$pos', 15000);
    insert into public.ocorrencia (tipo, autor_id, posicao_id, motivo, criada_em) values ('cancelamento', '$ALVO_ID', '$pos', 'Motivo sintetico', now());
    insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, turno_id, motivo, relato)
      values ('$com_falta', 'denuncia', '$ALVO_ID', '$ESTAB_ID', '$turno', 'assedio', 'relato sintetico que nao sai na lista');
  " >/dev/null
  estado_da_denuncia() { psql_cmd -tAc "select (resolvido_em is null and resultado is null)::text from public.ocorrencia where id = '$com_falta'"; }
  for comando in ocultar ocultar-texto; do
    saida=$(moderar_local "$comando" "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" 2>&1) || falhou "moderar.sh $comando com denúncia aberta falhou" "$saida"
    grep -qF "Continuam abertas. Decida cada uma: encerrar <protocolo> <operador> <justificativa>" <<<"$saida" \
      && grep -qE "^  $com_falta · assedio · tratar até [0-9]{2}/[0-9]{2} [0-9]{2}:[0-9]{2}" <<<"$saida" \
      || falhou "moderar.sh $comando: não listou a denúncia aberta com protocolo, motivo e prazo" "$saida"
    ! grep -qE 'Alvo Teste|alvo-|relato sintetico|voltaram a contar|voltar a contar' <<<"$saida" \
      || falhou "moderar.sh $comando: disse quem denunciou, ou anunciou falta que volta" "$saida"
    [ "$(estado_da_denuncia)" = true ] || falhou "moderar.sh $comando encerrou a denúncia" "$saida"
  done
  # A recusa da má-fé diz por quê. A denúncia precisa estar encerrada, e a chave das urgentes ligada.
  ligada=$(psql_cmd -tAc "select ligada::text from privado.denuncia_urgente_chave where unica")
  aviso="encerrar a denúncia $com_falta faz voltar a contar uma falta"
  # O passo da CI que roda este teste não tem deno. Aqui basta que o script entregue à prévia um JSON inteiro.
  mkdir "$PASTA_DO_BANCO/sem_deno"
  cat > "$PASTA_DO_BANCO/sem_deno/deno" <<'STUB'
#!/bin/sh
case "$*" in *' regras') exit 0 ;; esac
exec python3 -I -c 'import json,sys; print(json.dumps(json.load(sys.stdin), ensure_ascii=False))'
STUB
  chmod +x "$PASTA_DO_BANCO/sem_deno/deno"
  com_previa_de_teste() { PATH="$PASTA_DO_BANCO/sem_deno:$PATH" moderar_local "$@"; }
  # Os outros três comandos que encerram avisam antes também, e nenhum diz a posição, que é de quem denunciou. A lista de
  # protocolos avisa o que segura falta, mesmo que não seja o primeiro.
  for comando in retirar manter fora; do
    saida=$(com_previa_de_teste "$comando" "$OC_DENUNCIA,$com_falta" "$OPERADOR_ID" "Motivo sintetico da decisao" 2>&1 || true)
    grep -qF "$aviso" <<<"$saida" && ! grep -qF "$pos" <<<"$saida" && ! grep -qF "a denúncia $OC_DENUNCIA faz voltar" <<<"$saida" \
      && [ "$(estado_da_denuncia)" = true ] || falhou "moderar.sh $comando: não avisou da falta antes, disse a posição, ou encerrou sem CONFIRMO" "$saida"
  done
  # Antes da pergunta: quem não digita o nome do serviço já leu o aviso, e nada muda.
  saida=$(no_terminal nao ensaio_local encerrar "$com_falta" "$OPERADOR_ID" "Analisada, caso sintetico") && falhou "moderar.sh encerrar sem o nome saiu como sucesso" "$saida"
  antes=${saida%%Isto muda dados*}
  [ "$antes" != "$saida" ] && grep -qF "$aviso" <<<"$antes" && [ "$(estado_da_denuncia)" = true ] \
    || falhou "moderar.sh encerrar: o aviso da falta não saiu antes da pergunta" "$saida"
  saida=$(moderar_local encerrar "$com_falta" "$OPERADOR_ID" "Analisada, caso sintetico" 2>&1) || falhou "moderar.sh encerrar falhou" "$saida"
  grep -qF "$aviso" <<<"$saida" && ! grep -qF "$pos" <<<"$saida" && [ "$(estado_da_denuncia)" = false ] \
    || falhou "moderar.sh encerrar: não avisou da falta, disse a posição, ou não encerrou" "$saida"
  # ── A quem falta responder ─────────────────────────────────────────────────
  grep -qF "FALTA RESPONDER a quem denunciou ($com_falta): até " <<<"$saida" || falhou "moderar.sh encerrar: não lembrou de responder a quem denunciou" "$saida"
  saida=$(moderar_local a-responder 2>&1) || falhou "moderar.sh a-responder falhou" "$saida"
  grep -qF "$com_falta" <<<"$saida" && grep -qF "alvo-$RAND_SFX@frila.test" <<<"$saida" && grep -qF "analise_ate" <<<"$saida" && grep -qF "responder_ate" <<<"$saida" \
    && ! grep -qF "relato sintetico" <<<"$saida" || falhou "moderar.sh a-responder: não listou a denúncia com os dois prazos e o e-mail, ou mostrou o relato" "$saida"
  recusa "moderar.sh respondida F3 de caso encerrado" "responda com F1 ou F2, e não com F3" moderar_local respondida "$com_falta" "$OPERADOR_ID" F3
  recusa "moderar.sh respondida com modelo que não há" "o modelo é F1, F2, F3" moderar_local respondida "$com_falta" "$OPERADOR_ID" F9
  recusa "moderar.sh respondida com o automático sem haver um" "não há e-mail automático pendente" moderar_local respondida "$com_falta" "$OPERADOR_ID" automatico_a_mao
  # O automático que não saiu: fora do Frila decidido, sem envio e sem pedido na fila. A lista marca e mostra o texto dele.
  sem_envio=$(uuid_gen)
  psql_cmd -c "insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, resolvido_em) values ('$sem_envio', 'denuncia', '$ALVO_ID', '$ESTAB_ID', 'violencia_mulher', 'relato sintetico que nao sai na lista', now());
    insert into privado.denuncia_detalhe (ocorrencia_id, fora_do_frila_em) values ('$sem_envio', now());" >/dev/null
  saida=$(com_previa_de_teste a-responder 2>&1) || falhou "moderar.sh a-responder com automático que não saiu falhou" "$saida"
  grep -qF "o e-mail automático não saiu" <<<"$saida" && grep -qF "Protocolo $sem_envio: o e-mail automático não saiu" <<<"$saida" && grep -qF '"denuncia_fora"' <<<"$saida" \
    && ! grep -qF "Protocolo $com_falta:" <<<"$saida" || falhou "moderar.sh a-responder: não marcou o automático que não saiu, ou não mostrou o texto dele" "$saida"
  recusa "moderar.sh respondida F2 com o automático sem sair" "registre automatico_a_mao" moderar_local respondida "$sem_envio" "$OPERADOR_ID" F2
  saida=$(moderar_local respondida "$sem_envio" "$OPERADOR_ID" automatico_a_mao 2>&1) || falhou "moderar.sh respondida automatico_a_mao falhou" "$saida"
  grep -qF "Resposta registrada (automatico_a_mao)." <<<"$saida" || falhou "moderar.sh respondida: não registrou o automático mandado à mão" "$saida"
  psql_cmd -c "set privado.retencao = 'on'; delete from public.ocorrencia where id = '$sem_envio'" >/dev/null
  recusa "moderar.sh respondida sem resposta de conta ativa" "responda com F1 ou F2." moderar_local respondida "$com_falta" "$OPERADOR_ID" sem_resposta_conta_excluida
  # Quem anula ou encerra pelos roteiros SQL também é lembrado.
  for par in "anular-falta:posicao_id=$pos:motivo=Falta anulada no ensaio:ocorrencia_origem_id=$com_falta" "encerrar-denuncia:ocorrencia_id=$com_falta:justificativa=Analisada no ensaio"; do
    IFS=: read -ra partes <<<"$par"
    vars=(); for v in "${partes[@]:1}"; do vars+=(-v "$v"); done
    saida=$(psql_file "$DIR_OPERACAO/${partes[0]}.sql" "${vars[@]}" -v operador_id="$OPERADOR_ID" 2>&1) || falhou "${partes[0]}.sql falhou" "$saida"
    grep -qF "FALTA RESPONDER a quem denunciou ($com_falta), até " <<<"$saida" || falhou "${partes[0]}.sql: não lembrou de responder a quem denunciou" "$saida"
  done
  saida=$(moderar_local respondida "$com_falta" "$OPERADOR_ID" F1 2>&1) || falhou "moderar.sh respondida falhou" "$saida"
  grep -qF "Resposta registrada (F1)." <<<"$saida" || falhou "moderar.sh respondida: não disse o que gravou" "$saida"
  saida=$(moderar_local respondida "$com_falta" "$OPERADOR_ID" F2 2>&1) || falhou "moderar.sh respondida de novo falhou" "$saida"
  grep -qF "Já estava registrada (F1): nada mudou." <<<"$saida" || falhou "moderar.sh respondida de novo: não disse que já estava" "$saida"
  saida=$(moderar_local a-responder 2>&1) || falhou "moderar.sh a-responder depois falhou" "$saida"
  ! grep -qF "$com_falta" <<<"$saida" || falhou "moderar.sh a-responder: a respondida continua na lista" "$saida"
  saida=$(moderar_local encerrar "$com_falta" "$OPERADOR_ID" "Analisada, caso sintetico" 2>&1) || falhou "moderar.sh encerrar de novo falhou" "$saida"
  ! grep -qF "FALTA RESPONDER" <<<"$saida" || falhou "moderar.sh encerrar: lembrou de responder o que já foi respondido" "$saida"
  ! grep -qF "voltar a contar" <<<"$saida" || falhou "moderar.sh encerrar de denúncia já encerrada avisou de falta" "$saida"
  psql_cmd -c "update privado.denuncia_urgente_chave set ligada = true where unica" >/dev/null
  saida=$(moderar_local ma-fe "$com_falta" "$OPERADOR_ID" "O relato descreve um fato que nao aconteceu" 2>&1) && falhou "moderar.sh ma-fe com a vaga oculta saiu como sucesso" "$saida"
  grep -qF "o texto ou a vaga dessa denúncia está fora do ar" <<<"$saida" || falhou "moderar.sh ma-fe: a recusa não disse por quê" "$saida"
  moderar_local reexibir "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh reexibir antes da má-fé falhou"
  moderar_local reexibir-texto "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh reexibir-texto antes da má-fé falhou"
  # Reexibida, o primeiro passo mostra o texto que vai à pessoa; sem CONFIRMO, nada é gravado.
  saida=$(com_previa_de_teste ma-fe "$com_falta" "$OPERADOR_ID" "O relato descreve um fato que nao aconteceu" 2>&1) && falhou "moderar.sh ma-fe sem CONFIRMO saiu como sucesso" "$saida"
  grep -qF "O relato descreve um fato que nao aconteceu" <<<"$saida" && grep -qF "digite CONFIRMO" <<<"$saida" \
    && [ "$(psql_cmd -tAc "select count(*) from privado.denuncia_detalhe where ocorrencia_id = '$com_falta' and ma_fe_em is not null")" = 0 ] \
    || falhou "moderar.sh ma-fe: reexibida a vaga, não mostrou o texto para confirmar, ou gravou sem CONFIRMO" "$saida"
  # Repetida sem mudança, mostra a resposta e sai 0; o arquivo que o ambiente chame de `erros` fica onde está.
  saida=$(echo CONFIRMO | PATH="$PASTA_DO_BANCO/sem_deno:$PATH" vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local ma-fe "$com_falta" "$OPERADOR_ID" "O relato descreve um fato que nao aconteceu" 2>&1) \
    || falhou "moderar.sh ma-fe confirmada" "$saida"
  : > "$PASTA_DO_BANCO/arquivo_alheio"
  saida=$(echo | erros="$PASTA_DO_BANCO/arquivo_alheio" PATH="$PASTA_DO_BANCO/sem_deno:$PATH" vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local ma-fe "$com_falta" "$OPERADOR_ID" "O relato descreve um fato que nao aconteceu" 2>&1) \
    || falhou "moderar.sh ma-fe repetida: saiu com erro" "$saida"
  [ -e "$PASTA_DO_BANCO/arquivo_alheio" ] || falhou "moderar.sh ma-fe repetida: apagou arquivo alheio" "$saida"
  psql_cmd -c "delete from pgmq.q_email where message ->> 'tipo' = 'ma_fe' and message ->> 'ocorrencia_id' = '$com_falta'" >/dev/null
  psql_cmd -c "update privado.denuncia_urgente_chave set ligada = $ligada where unica;
    set privado.retencao = 'on';
    delete from public.ocorrencia where id = '$com_falta' or posicao_id = '$pos' or motivo like 'Encerramento da denúncia $com_falta%';
    delete from privado.anulacao_falta where posicao_id = '$pos';
    delete from public.turno where id = '$turno'; delete from public.posicao where id = '$pos';" >/dev/null
  echo "  ✓ moderar.sh a-responder e respondida: a lista, o registro e o lembrete"
  echo "  ✓ moderar.sh: ocultar não encerra e lista as abertas; encerrar avisa da falta; má-fé recusada com a vaga oculta"

  for estado_da_vaga in cancelada preenchida; do
    moderar_local ocultar "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh ocultar antes de reexibir $estado_da_vaga falhou"
    psql_cmd -c "update public.vaga set estado = '$estado_da_vaga' where id = '$VAGA_ID'" >/dev/null
    saida=$(moderar_local reexibir "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" 2>&1) || falhou "moderar.sh reexibir de vaga $estado_da_vaga falhou" "$saida"
    grep -qF "A vaga deixou de estar oculta." <<<"$saida" && ! grep -qF "oferecida" <<<"$saida" \
      || falhou "moderar.sh reexibir de vaga $estado_da_vaga: prometeu que volta a ser oferecida" "$saida"
    psql_cmd -c "update public.vaga set estado = 'publicada' where id = '$VAGA_ID'" >/dev/null
  done
  echo "  ✓ moderar.sh reexibir: só promete a oferta na vaga publicada e futura"

  # A mesma resposta nos comandos de vaga.
  moderar_local ocultar-texto "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh ocultar-texto antes da recusa falhou"
  oc_equipe=$(psql_cmd -tAc "select ocorrencia_id from privado.texto_da_vaga_ocultado where vaga_id = '$VAGA_ID'")
  psql_cmd -c "update privado.regra_da_decisao set regra = 'crianca' where ocorrencia_id = '$oc_equipe'" >/dev/null
  recusa "reexibir-texto de retirada guardada" "Este conteúdo não volta por este comando" moderar_local reexibir-texto "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE"
  moderar_local ocultar "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh ocultar antes da volta da vaga falhou"
  moderar_local reexibir "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh reexibir com outra retirada guardada falhou"
  [ "$(psql_cmd -tAc "select privado.texto_da_vaga_oculto('$VAGA_ID'::uuid)")" = t ] \
    || falhou "moderar.sh reexibir: o texto guardado voltou junto com a vaga"
  moderar_local ocultar "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh ocultar antes da recusa falhou"
  oc_equipe_vaga=$(psql_cmd -tAc "select ocorrencia_id from privado.vaga_ocultada where vaga_id = '$VAGA_ID'")
  psql_cmd -c "update privado.regra_da_decisao set regra = 'crianca' where ocorrencia_id = '$oc_equipe_vaga'" >/dev/null
  recusa "reexibir de vaga com retirada guardada" "Este conteúdo não volta por este comando" moderar_local reexibir "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE"
  psql_cmd -c "begin; set local frila.troca_de_classificacao = 'correcao';
    update privado.regra_da_decisao set regra = 'pendente' where ocorrencia_id in ('$oc_equipe', '$oc_equipe_vaga');
    delete from privado.guarda_do_classificado where alvo in ('$oc_equipe', '$oc_equipe_vaga'); commit" >/dev/null
  moderar_local reexibir "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh reexibir depois da recusa falhou"
  moderar_local reexibir-texto "$VAGA_ID" "$OPERADOR_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 || falhou "moderar.sh reexibir-texto depois da recusa falhou"
  echo "  ✓ moderar.sh: reexibir e reexibir-texto respondem como o devolver"

  # ── Teste 6g: o documento de estabelecimento sem ninguém ────────────────────
  # Um antigo, sem ninguém e sem a marca de saída; e uma troca de verdade: o único membro sai de outro, e outra conta cadastra
  # o mesmo número.
  psql_cmd -c "
    insert into privado.documento_de_teste (documento) values ('99999999999902') on conflict do nothing;
    insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
      ('$CASA_VAZIA_ID', 'Casa sem ninguém do teste', '99999999999901', 'food_service', 'Endereço inventado', 'POINT(-47.88 -15.79)'::extensions.geography, 'Plano Piloto'),
      ('$CASA_ANTIGA_ID', 'Casa antiga do teste', '99999999999902', 'food_service', 'Endereço inventado', 'POINT(-47.88 -15.79)'::extensions.geography, 'Plano Piloto');
    insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em) values
      ('$DONO_TROCA_ID', 'contratante', 'Dono da troca do teste', 'troca-$RAND_SFX@frila.test', '1990-01-01', '2026-09-22', now()),
      ('$DONO_ANTES_ID', 'contratante', 'Dono anterior do teste', 'antes-$RAND_SFX@frila.test', '1990-01-01', '2026-09-22', now());
    insert into public.membro_estabelecimento (estabelecimento_id, usuario_id, papel) values ('$CASA_ANTIGA_ID', '$DONO_ANTES_ID', 'administrador');
    delete from public.membro_estabelecimento where estabelecimento_id = '$CASA_ANTIGA_ID'" >/dev/null
  CASA_TROCADA_ID=$(psql_cmd -tA <<SQL
begin;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"$DONO_TROCA_ID","role":"authenticated"}', true) \g /dev/null
select public.cadastrar_estabelecimento('Casa trocada do teste', '99999999999902', 'food_service', 'Endereço inventado',
  '{"latitude":-15.79,"longitude":-47.88}') ->> 'id';
commit;
SQL
)
  [[ "$CASA_TROCADA_ID" =~ ^[0-9a-f-]{36}$ ]] || falhou "o cadastro da troca não devolveu o estabelecimento novo" "$CASA_TROCADA_ID"
  justificativa="Conferencia sintetica do teste de operacao"
  saida=$(moderar_local casas-sem-ninguem 2>&1) || falhou "moderar.sh casas-sem-ninguem falhou" "$saida"
  linha=$(grep -F "$CASA_VAZIA_ID" <<<"$saida" || true)
  grep -qF "falta conferir" <<<"$linha" || falhou "moderar.sh casas-sem-ninguem: não mostrou o que falta conferir" "$saida"
  ! grep -qE '999999999' <<<"$saida" && ! grep -qF "$CASA_TROCADA_ID" <<<"$saida" \
    || falhou "moderar.sh casas-sem-ninguem: trouxe o documento, ou um estabelecimento com equipe" "$saida"
  if saida=$(moderar_local conferir-casa "$CASA_TROCADA_ID" "$OPERADOR_ID" "$justificativa" 2>&1); then falhou "moderar.sh conferir-casa com equipe saiu como sucesso" "$saida"; fi
  grep -qF "tem gente na equipe" <<<"$saida" || falhou "moderar.sh conferir-casa: a recusa não veio em português" "$saida"
  if saida=$(moderar_local conferir-casa "$CASA_VAZIA_ID" "$OPERADOR_ID" curta 2>&1); then falhou "moderar.sh conferir-casa sem justificativa saiu como sucesso" "$saida"; fi
  grep -qF "10 letras ou mais" <<<"$saida" || falhou "moderar.sh conferir-casa: faltou dizer o que a justificativa precisa" "$saida"
  saida=$(moderar_local conferir-casa "$CASA_VAZIA_ID" "$OPERADOR_ID" "$justificativa" 2>&1) || falhou "moderar.sh conferir-casa falhou" "$saida"
  grep -qF "Conferido: o documento passa para o próximo cadastro" <<<"$saida" || falhou "moderar.sh conferir-casa: não disse o que aconteceu" "$saida"
  # A conta do dono da troca suspensa: primeiro se desfaz a troca, depois a mesma conta serve para marcar o antigo.
  if saida=$(psql_file supabase/operacao/desfazer-troca-de-documento.sql -v casa_id="$CASA_TROCADA_ID" -v justificativa="$justificativa" -v operador_id="$OPERADOR_ID" 2>&1); then
    falhou "desfazer-troca-de-documento com a equipe ativa saiu como sucesso" "$saida"
  fi
  grep -qF "equipe_sem_suspensao" <<<"$saida" || falhou "desfazer-troca-de-documento: recusou por outro motivo" "$saida"
  psql_cmd -c "select privado.operacao_suspender_conta('$DONO_TROCA_ID', 'Motivo sintético do teste', '$OPERADOR_ID')" >/dev/null
  saida=$(psql_file supabase/operacao/desfazer-troca-de-documento.sql -v casa_id="$CASA_TROCADA_ID" -v justificativa="$justificativa" -v operador_id="$OPERADOR_ID" 2>&1) \
    || falhou "desfazer-troca-de-documento falhou" "$saida"
  [ "$(psql_cmd -tAc "select (documento is null)::text || ' ' || (select count(*) from public.membro_estabelecimento where estabelecimento_id = e.id) from public.estabelecimento e where id = '$CASA_TROCADA_ID'")" = "true 0" ] \
    || falhou "desfazer-troca-de-documento: o número ou a equipe ficaram" "$saida"
  saida=$(psql_file supabase/operacao/marcar-suspensao-na-casa.sql -v casa_id="$CASA_VAZIA_ID" -v usuario_id="$DONO_TROCA_ID" -v justificativa="$justificativa" -v operador_id="$OPERADOR_ID" 2>&1) \
    || falhou "marcar-suspensao-na-casa falhou" "$saida"
  grep -qF '"situacao": "travada"' <<<"$saida" || falhou "marcar-suspensao-na-casa: o estabelecimento não ficou travado" "$saida"
  saida=$(moderar_local casas-sem-ninguem 2>&1) || falhou "moderar.sh casas-sem-ninguem depois da marca falhou" "$saida"
  linha=$(grep -F "$CASA_VAZIA_ID" <<<"$saida" || true)
  grep -qF "travada" <<<"$linha" || falhou "moderar.sh casas-sem-ninguem: não mostrou a trava" "$saida"
  echo "  ✓ documento sem ninguém: lista sem o número, conferência, troca desfeita e suspensão marcada"

  # ── Teste 6h: o protocolo curto, o do e-mail e do alerta, nos comandos de denúncia ──
  psql_cmd -c "insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, origem) values
    ('bbbbbbbb-0000-4000-8000-000000000001', 'denuncia', '$ALVO_ID', '$ESTAB_ID', 'outro', 'relato sintetico', 'app'),
    ('bbbbbbbb-0000-4000-8000-000000000002', 'denuncia', '$ALVO_ID', '$ESTAB_ID', 'outro', 'relato sintetico', 'app'),
    ('cccccccc-0000-4000-8000-000000000001', 'denuncia', '$ALVO_ID', '$ESTAB_ID', 'outro', 'relato sintetico', 'app')" >/dev/null
  das_curtas() { psql_cmd -tAc "select count(*) from public.ocorrencia where id::text ~ '^(bbbbbbbb|cccccccc)-' and resolvido_em is null"; }
  local_por_que="motivo sintetico de teste"
  recusa "protocolo curto de ninguém" "nenhuma denúncia" moderar_local encerrar ffffffff "$OPERADOR_ID" "$local_por_que"
  recusa "protocolo curto de duas" "mais de uma" moderar_local encerrar bbbbbbbb "$OPERADOR_ID" "$local_por_que"
  recusa "protocolo com 7 letras" "não é um protocolo" moderar_local encerrar ccccccc "$OPERADOR_ID" "$local_por_que"
  recusa "segundo protocolo ambíguo" "mais de uma" moderar_local encerrar-repetido cccccccc "$OPERADOR_ID" bbbbbbbb "$local_por_que"
  recusa "ambíguo no meio da lista" "mais de uma" moderar_local manter cccccccc,bbbbbbbb "$OPERADOR_ID" "$local_por_que"
  [ "$(das_curtas)" = 3 ] || falhou "protocolo curto: uma recusa gravou" "abertas: $(das_curtas)"
  saida=$(moderar_local encerrar CCCCCCCC "$OPERADOR_ID" "$local_por_que" 2>&1) || falhou "encerrar pelo protocolo curto" "$saida"
  grep -qF "cccccccc-0000-4000-8000-000000000001" <<<"$saida" || falhou "protocolo curto: não mostrou o inteiro" "$saida"
  [ "$(das_curtas)" = 2 ] || falhou "protocolo curto: não encerrou só o caso dele" "abertas: $(das_curtas)"
  psql_cmd -c "begin; set local privado.retencao = 'on'; delete from public.ocorrencia where id::text ~ '^(bbbbbbbb|cccccccc)-'; commit" >/dev/null
  echo "  ✓ moderar.sh: o protocolo curto vale como o inteiro, e o que serve a duas ou a nenhuma não grava nada"
  # Soltar a separação com a decisão pendente: o marca diz o comando, e a ordem digitada no manter não importa.
  local_texto=$(uuid_gen)
  comum='dddddddd-0000-4000-8000-000000000001' intima='eeeeeeee-0000-4000-8000-000000000001'
  psql_cmd -c "insert into privado.conteudo_escondido (id, conteudo, referencia, original) values ('$local_texto', 'texto_perfil', '$PROF_ID', '{\"apresentacao\": \"texto sintetico\"}');
    insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato, origem) values
      ('$comum', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'relato sintetico', 'app'),
      ('$intima', 'denuncia', '$PUB_ID', '$ALVO_ID', 'conteudo_intimo', 'relato sintetico', 'app');
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, separada_em) values
      ('$comum', 'texto_perfil', '$local_texto', now()), ('$intima', 'texto_perfil', '$local_texto', now())
    on conflict (ocorrencia_id) do update set conteudo = excluded.conteudo, escondido_id = excluded.escondido_id, separada_em = excluded.separada_em" >/dev/null
  # A marca nao-menor pede CONFIRMO sempre, também a que ainda não solta.
  recusa "marca nao-menor do primeiro sem CONFIRMO" "DESFAZER A SEPARAÇÃO" moderar_local marca dddddddd "$OPERADOR_ID" nao-menor "$local_por_que"
  [ "$(psql_cmd -tAc "select count(*) from privado.guarda_menor where ocorrencia_id = '$comum'")" = 0 ] || falhou "marca nao-menor sem CONFIRMO: gravou a marca" ""
  saida=$(echo CONFIRMO | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local marca dddddddd "$OPERADOR_ID" nao-menor "$local_por_que" 2>&1) || falhou "marca nao-menor do primeiro" "$saida"
  ! grep -qF "A separação acabou" <<<"$saida" || falhou "marca nao-menor: disse que soltou antes da hora" "$saida"
  recusa "marca nao-menor sem CONFIRMO" "DESFAZER A SEPARAÇÃO" moderar_local marca eeeeeeee "$OPERADOR_ID" nao-menor "$local_por_que"
  [ "$(psql_cmd -tAc "select count(*) from privado.denuncia_detalhe where ocorrencia_id in ('$comum', '$intima') and separada_em is not null")" = 2 ] \
    || falhou "marca nao-menor sem CONFIRMO: soltou mesmo assim" ""
  saida=$(echo CONFIRMO | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local marca eeeeeeee "$OPERADOR_ID" nao-menor "$local_por_que" 2>&1) || falhou "marca nao-menor do segundo" "$saida"
  grep -qF "A separação acabou" <<<"$saida" && grep -qF "manter (ou retirar) $intima,$comum " <<<"$saida" \
    || falhou "marca nao-menor: não disse o próximo comando, com o que se decide na frente" "$saida"
  # O manter pergunta se o motivo cita alguém antes da prévia: responde que não, e não digita CONFIRMO.
  saida=$(printf 'n\n' | PATH="$PASTA_DO_BANCO/sem_deno:$PATH" vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local manter "dddddddd,eeeeeeee" "$OPERADOR_ID" "Motivo sintetico da decisao" 2>&1 || true)
  grep -qF "Começando por $intima" <<<"$saida" && ! grep -qF "campo_invalido" <<<"$saida" && grep -qF "denuncias_encerradas" <<<"$saida" \
    || falhou "moderar.sh manter na ordem trocada: não reordenou" "$saida"
  psql_cmd -c "begin; set local privado.retencao = 'on'; delete from public.ocorrencia where id in ('$comum', '$intima'); delete from privado.conteudo_escondido where id = '$local_texto'; select pgmq.delete('email', msg_id) from pgmq.q_email where message->>'escondido_id' = '$local_texto'; commit" >/dev/null
  echo "  ✓ moderar.sh: solta a separação e diz o próximo comando, e o manter aceita qualquer ordem"

  # A proposta à espera só é mostrada a quem pode confirmá-la, e a confirmação vale só para a que foi mostrada.
  prop_quem=$(uuid_gen) prop_parte=$(uuid_gen) prop_item=$(uuid_gen) prop_caso=$(uuid_gen)
  psql_cmd -c "insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em, estado) values
      ('$prop_quem', 'contratante', 'Proponente Sintetica', '+5561999990191', 'prop-$RAND_SFX@frila.test', '1990-01-01', '2026-09-22', now(), 'ativa'),
      ('$prop_parte', 'contratante', 'Parte Sintetica', '+5561999990192', 'parte-$RAND_SFX@frila.test', '1990-01-01', '2026-09-22', now(), 'ativa');
    insert into privado.conta_equipe (usuario_id) values ('$prop_quem'), ('$prop_parte'), ('$OPERADOR_ID') on conflict do nothing;
    insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
      decidido_em, decidido_por, classificacao, classificada_por, email_decisao_em)
    values ('$prop_item', 'texto_perfil', '$PROF_ID', '{\"apresentacao\": \"texto sintetico\"}', now(), 'retirar', 'ofensa',
      'Motivo sintetico da decisao', now(), '$prop_quem', 'crianca', '$prop_quem', now());
    insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado)
      values ('$prop_caso', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'app', now(), 'Encerrada no teste');
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em, separada_em)
      values ('$prop_caso', 'texto_perfil', '$prop_item', now(), now());
    insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values ('$prop_caso', '$prop_parte', 'conheco');
    insert into privado.proposta_de_correcao (alvo, para, motivo, proposto_por, proposto_em) values
      ('$prop_item', 'contato', 'motivo reservado da proposta', '$prop_quem', privado.agora()),
      ('$prop_caso', 'indicio', 'motivo reservado da marca', '$prop_quem', privado.agora())" >/dev/null
  sem_a_proposta() {  # sem_a_proposta <nome> <comando…>: recusa, sem nome nem motivo de quem propôs
    local nome=$1; shift
    if saida=$(printf 'CONFIRMO\n' | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local "$@" 2>&1); then falhou "$nome: saiu como sucesso" "$saida"; fi
    ! grep -qE 'motivo reservado|Proponente Sintetica|Há uma proposta' <<<"$saida" && ! grep -qF "$prop_quem" <<<"$saida" \
      || falhou "$nome: a recusa mostrou a proposta" "$saida"
    grep -qF "não pode fazer isto" <<<"$saida" || falhou "$nome: não explicou a recusa" "$saida"
  }
  sem_a_proposta "correção por quem tem relação" corrigir-classificacao "$prop_item" "$prop_parte" contato "Motivo sintetico do teste"
  sem_a_proposta "correção por quem não é da equipe" corrigir-classificacao "$prop_item" "$PUB_ID" contato "Motivo sintetico do teste"
  sem_a_proposta "marca por quem tem relação" marca "$prop_caso" "$prop_parte" indicio "Motivo sintetico do teste"
  # Quem pode confirmar lê, e sem CONFIRMO nada muda.
  saida=$(printf 'nao\n' | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local corrigir-classificacao "$prop_item" "$OPERADOR_ID" contato "Motivo sintetico do teste" 2>&1) \
    && falhou "correção sem CONFIRMO: saiu como sucesso" "$saida"
  grep -qF "Proponente Sintetica" <<<"$saida" && grep -qF "motivo reservado da proposta" <<<"$saida" || falhou "correção: não mostrou a proposta" "$saida"
  [ "$(psql_cmd -tAc "select classificacao from privado.conteudo_escondido where id = '$prop_item'")" = crianca ] || falhou "correção sem CONFIRMO: gravou" ""
  # A proposta muda enquanto o terminal espera: a confirmação não vale, e a nova é mostrada.
  prop_tubo=$(mktemp -u) prop_saida=$(mktemp)
  mkfifo "$prop_tubo"
  trap '' PIPE  # o terminal que já saiu não derruba o roteiro: quem julga é a conferência da saída
  vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local corrigir-classificacao "$prop_item" "$OPERADOR_ID" contato "Motivo sintetico do teste" \
    <"$prop_tubo" >"$prop_saida" 2>&1 & prop_pid=$!
  exec 9>"$prop_tubo"
  for _ in $(seq 1 100); do grep -qF "digite CONFIRMO" "$prop_saida" && break; sleep 0.1; done
  psql_cmd -c "update privado.proposta_de_correcao set motivo = 'outro motivo trocado' where alvo = '$prop_item'" >/dev/null
  echo CONFIRMO >&9 || true
  for _ in $(seq 1 100); do grep -qF "outro motivo trocado" "$prop_saida" && break; sleep 0.1; done
  echo nao >&9 || true
  exec 9>&-
  trap - PIPE
  wait "$prop_pid" && falhou "proposta trocada: saiu como sucesso" "$(cat "$prop_saida")"
  grep -qF "A proposta mudou enquanto o terminal esperava" "$prop_saida" && grep -qF "outro motivo trocado" "$prop_saida" \
    || falhou "proposta trocada: não mostrou de novo" "$(cat "$prop_saida")"
  [ "$(psql_cmd -tAc "select classificacao from privado.conteudo_escondido where id = '$prop_item'")" = crianca ] || falhou "proposta trocada: gravou" ""
  saida=$(echo CONFIRMO | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local corrigir-classificacao "$prop_item" "$OPERADOR_ID" contato "Motivo sintetico do teste" 2>&1) \
    || falhou "correção com CONFIRMO" "$saida"
  [ "$(psql_cmd -tAc "select classificacao from privado.conteudo_escondido where id = '$prop_item'")" = contato ] || falhou "correção com CONFIRMO: não gravou" "$saida"
  rm -f "$prop_tubo" "$prop_saida"
  # Quem conhece alguém de um caso vizinho, e não deste, marca "há indício" neste.
  prop_vizinho=$(uuid_gen) prop_baixado=$(uuid_gen)
  psql_cmd -c "insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado)
      select x.id::uuid, 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'app', now(), 'Encerrada no teste' from (values ('$prop_vizinho'), ('$prop_baixado')) x (id);
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em, separada_em)
      select x.id::uuid, 'texto_perfil', '$prop_item', now(), now() from (values ('$prop_vizinho'), ('$prop_baixado')) x (id);
    insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, historico)
      values ('$prop_baixado', 'nao_menor', '$prop_quem', privado.agora(), 'Marca sintetica do teste', '[{\"marca\": \"indicio\"}]')" >/dev/null
  saida=$(vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local marca "$prop_vizinho" "$prop_parte" indicio "Motivo sintetico do teste" </dev/null 2>&1) \
    || falhou "marca indício por quem só conhece o caso vizinho" "$saida"
  [ "$(psql_cmd -tAc "select marca from privado.guarda_menor where ocorrencia_id = '$prop_vizinho'")" = indicio ] || falhou "marca indício: não gravou" "$saida"
  # A comunicação sobre caso com o indício baixado avisa e pede CONFIRMO.
  hoje_brt=$(TZ=America/Sao_Paulo date +%F)
  comunicado_de() { printf '%s\n' "$1" | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local comunicado "$prop_baixado" "$2" "$hoje_brt" "canal sintetico" 2>&1; }
  saida=$(comunicado_de nao "$OPERADOR_ID") && falhou "comunicado sem CONFIRMO: saiu como sucesso" "$saida"
  grep -qF "O indício deste caso foi baixado" <<<"$saida" || falhou "comunicado: não avisou a baixa" "$saida"
  [ "$(psql_cmd -tAc "select marca || (comunicado_em is null)::text from privado.guarda_menor where ocorrencia_id = '$prop_baixado'")" = nao_menortrue ] \
    || falhou "comunicado sem CONFIRMO: gravou" "$saida"
  psql_cmd -c "insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values ('$prop_baixado', '$prop_parte', 'conheco')" >/dev/null
  saida=$(comunicado_de CONFIRMO "$prop_parte") && falhou "comunicado por quem tem relação: saiu como sucesso" "$saida"
  ! grep -qF "foi baixado" <<<"$saida" || falhou "comunicado por quem tem relação: mostrou a baixa" "$saida"
  saida=$(comunicado_de CONFIRMO "$OPERADOR_ID") || falhou "comunicado com CONFIRMO" "$saida"
  [ "$(psql_cmd -tAc "select marca || (comunicado_em is not null)::text from privado.guarda_menor where ocorrencia_id = '$prop_baixado'")" = indiciotrue ] \
    || falhou "comunicado com CONFIRMO: não gravou" "$saida"
  psql_cmd -c "begin; set local privado.retencao = 'on';
    delete from privado.proposta_de_correcao where alvo in ('$prop_item', '$prop_caso');
    delete from public.ocorrencia where id in ('$prop_caso', '$prop_vizinho', '$prop_baixado') or autor_id in ('$prop_quem', '$prop_parte')
      or (autor_id = '$OPERADOR_ID' and (motivo like '%$prop_item%' or motivo like '%$prop_vizinho%' or motivo like '%$prop_baixado%'));
    delete from privado.conteudo_escondido where id = '$prop_item';
    delete from privado.guarda_do_classificado where alvo = '$prop_item';
    delete from privado.pendencia_do_classificado where alvo = '$prop_item';
    delete from privado.conta_equipe where usuario_id in ('$prop_quem', '$prop_parte');
    delete from public.usuario where id in ('$prop_quem', '$prop_parte');
    select pgmq.delete('email', msg_id) from pgmq.q_email where message->>'escondido_id' = '$prop_item';
    commit" >/dev/null
  echo "  ✓ moderar.sh: a proposta só aparece para quem pode confirmar, e a confirmação vale só para a que foi mostrada"

  # ── Ordem de autoridade: marcar, listar e encerrar ──────────────────────────
  oc_ordem=$(uuid_gen) esc_ordem=$(uuid_gen)
  psql_cmd -c "insert into privado.conta_equipe (usuario_id) values ('$OPERADOR_ID') on conflict do nothing;
    insert into privado.conteudo_escondido (id, conteudo, referencia, original) values ('$esc_ordem', 'texto_perfil', '$PROF_ID', '{\"apresentacao\": \"texto sintetico\"}');
    insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado) values ('$oc_ordem', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'app', now(), 'Encerrada no teste');
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id) values ('$oc_ordem', 'texto_perfil', '$esc_ordem')" >/dev/null
  saida=$(moderar_local ordem-marcar denuncia "${oc_ordem:0:8}" "$OPERADOR_ID" sem-data "oficio sintetico" 2>&1) || falhou "moderar.sh ordem-marcar" "$saida"
  ordem=$(psql_cmd -tAc "select id from privado.ordem_de_autoridade where alvo_id = '$oc_ordem' and encerrada_em is null")
  [ -n "$ordem" ] && grep -qF "Ordem marcada: $ordem" <<<"$saida" && grep -qF "registros (texto do perfil: 1)" <<<"$saida" \
    || falhou "moderar.sh ordem-marcar: não mostrou o que fica guardado" "$saida"
  grep -qF "denúncia sobre texto de perfil. Chame o Jurídico e o Maestro agora." <<<"$saida" || falhou "moderar.sh ordem-marcar: não chamou a equipe" "$saida"
  saida=$(moderar_local ordens "$OPERADOR_ID" 2>&1) || falhou "moderar.sh ordens" "$saida"
  grep -qF "$ordem" <<<"$saida" || falhou "moderar.sh ordens: não listou" "$saida"
  recusa "ordem-encerrar sem CONFIRMO" "Nada foi feito" moderar_local ordem-encerrar "$ordem" "$OPERADOR_ID"
  [ "$(psql_cmd -tAc "select count(*) from privado.ordem_de_autoridade where id = '$ordem' and encerrada_em is null")" = 1 ] \
    || falhou "ordem-encerrar sem CONFIRMO: encerrou" ""
  saida=$(echo CONFIRMO | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local ordem-encerrar "$ordem" "$OPERADOR_ID" 2>&1) || falhou "moderar.sh ordem-encerrar" "$saida"
  grep -qF "registros (texto do perfil: 1)" <<<"$saida" && grep -qF "Ordem encerrada." <<<"$saida" || falhou "moderar.sh ordem-encerrar: resposta" "$saida"
  recusa "ordem-marcar com alvo errado" "Diga conta" moderar_local ordem-marcar outra x "$OPERADOR_ID" sem-data "oficio sintetico"
  # A cópia à mão do texto do perfil: mostra o tamanho, e só copia com CONFIRMO.
  antes_do_texto=$(psql_cmd -tAc "select coalesce(apresentacao, '') from public.profissional where usuario_id = '$ALVO_ID'")
  psql_cmd -c "update public.profissional set apresentacao = 'texto de hoje' where usuario_id = '$ALVO_ID'" >/dev/null
  saida=$(moderar_local ordem-marcar conta "$ALVO_ID" "$OPERADOR_ID" sem-data "oficio sintetico" perfil 2>&1) || falhou "moderar.sh ordem-marcar conta" "$saida"
  recusa "ordem-marcar conta sem peças" "diga as peças" moderar_local ordem-marcar conta "$ALVO_ID" "$OPERADOR_ID" sem-data "oficio sintetico"
  ordem=$(psql_cmd -tAc "select id from privado.ordem_de_autoridade where alvo = 'conta' and alvo_id = '$ALVO_ID' and encerrada_em is null")
  copiados() { psql_cmd -tAc "select count(*) from privado.copia_manual_do_perfil where ordem_id = '$ordem'"; }
  if saida=$(echo "O oficio pede o perfil de hoje" | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local ordem-copiar-perfil "$ordem" "$OPERADOR_ID" perfil_de_hoje 2>&1); then falhou "ordem-copiar-perfil sem CONFIRMO: saiu como sucesso" "$saida"; fi
  grep -qF "Nada foi feito" <<<"$saida" || falhou "ordem-copiar-perfil sem CONFIRMO: resposta" "$saida"
  recusa "ordem-copiar-perfil com motivo na linha" "pedido na tela" moderar_local ordem-copiar-perfil "$ordem" "$OPERADOR_ID" perfil_de_hoje "O oficio pede o perfil de hoje"
  [ "$(copiados)" = 0 ] || falhou "ordem-copiar-perfil sem CONFIRMO: copiou" ""
  saida=$(printf 'O oficio pede o perfil de hoje\nCONFIRMO\n' | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local ordem-copiar-perfil "$ordem" "$OPERADOR_ID" perfil_de_hoje 2>&1) \
    || falhou "moderar.sh ordem-copiar-perfil" "$saida"
  grep -qF "13 caracteres" <<<"$saida" && ! grep -qF "texto de hoje" <<<"$saida" && [ "$(copiados)" = 1 ] \
    || falhou "moderar.sh ordem-copiar-perfil: resposta" "$saida"
  psql_cmd -c "begin; set local privado.retencao = 'on'; delete from privado.copia_manual_do_perfil where ordem_id = '$ordem';
    delete from privado.guarda_da_apuracao where '$ordem' = any (ordens); delete from privado.ordem_de_autoridade where id = '$ordem';
    update public.profissional set apresentacao = nullif('$antes_do_texto', '') where usuario_id = '$ALVO_ID'; commit" >/dev/null
  echo "  ✓ moderar.sh: copia o texto do perfil à mão só com CONFIRMO, sem mostrar o texto"

  # Ordem sobre a conta: a leitura do que foi retirado, só num terminal, e a ordem judicial.
  esc_r=$(uuid_gen)
  psql_cmd -c "insert into privado.conteudo_escondido (id, conteudo, referencia, original, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
    values ('$esc_r', 'texto_perfil', '$PROF_ID', '{\"apresentacao\": \"texto retirado sintetico\"}', 'retirar', 'Motivo sintetico', now(), '$OPERADOR_ID', 'ofensa')" >/dev/null
  saida=$(moderar_local ordem-marcar conta "$ALVO_ID" "$OPERADOR_ID" sem-data "oficio sintetico" perfil 2>&1) || falhou "moderar.sh ordem-marcar conta perfil" "$saida"
  ordem=$(psql_cmd -tAc "select id from privado.ordem_de_autoridade where alvo = 'conta' and alvo_id = '$ALVO_ID' and encerrada_em is null")
  recusa "ordem-ler-retiradas fora de um terminal" "rode num terminal" moderar_local ordem-ler-retiradas "$ordem" "$OPERADOR_ID"
  saida=$(no_terminal "ensaio_local,O oficio pede o texto retirado" ensaio_local ordem-ler-retiradas "$ordem" "$OPERADOR_ID") || falhou "moderar.sh ordem-ler-retiradas" "$saida"
  grep -qF "texto retirado sintetico" <<<"$saida" && grep -qF "Esta lista pode não mostrar tudo." <<<"$saida" || falhou "moderar.sh ordem-ler-retiradas: resposta" "$saida"
  recusa "ordem-judicial sem CONFIRMO" "só se há ordem de juiz" moderar_local ordem-judicial "$ordem" "$OPERADOR_ID"
  [ "$(psql_cmd -tAc "select judicial from privado.ordem_de_autoridade where id = '$ordem'")" = f ] || falhou "ordem-judicial sem CONFIRMO: anotou" ""
  saida=$(echo CONFIRMO | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local ordem-judicial "$ordem" "$OPERADOR_ID" 2>&1) || falhou "moderar.sh ordem-judicial" "$saida"
  [ "$(psql_cmd -tAc "select judicial from privado.ordem_de_autoridade where id = '$ordem'")" = t ] || falhou "moderar.sh ordem-judicial: não anotou" "$saida"
  psql_cmd -c "begin; set local session_replication_role = 'replica'; delete from privado.leitura_do_escondido where ordem_id = '$ordem';
    delete from privado.guarda_da_apuracao where '$ordem' = any (ordens); delete from privado.ordem_de_autoridade where id = '$ordem';
    delete from privado.conteudo_escondido where id = '$esc_r'; commit" >/dev/null
  echo "  ✓ moderar.sh: lê o texto retirado só num terminal, e anota a ordem judicial"

  # O texto escondido por outra denúncia: só num terminal, e o resumo diz a data.
  oc_a=$(uuid_gen) oc_b=$(uuid_gen) esc_b=$(uuid_gen)
  psql_cmd -c "insert into privado.conteudo_escondido (id, conteudo, referencia, original) values ('$esc_b', 'texto_perfil', '$PROF_ID', '{\"apresentacao\": \"texto escondido sintetico\"}');
    insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado) values ('$oc_a', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'app', now(), 'Encerrada no teste');
    insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem) values ('$oc_b', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'app');
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo) values ('$oc_a', 'texto_perfil');
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id) values ('$oc_b', 'texto_perfil', '$esc_b');
    delete from privado.impressao_do_perfil where ocorrencia_id = '$oc_a'" >/dev/null
  saida=$(moderar_local ordem-marcar denuncia "$oc_a" "$OPERADOR_ID" sem-data "oficio sintetico" 2>&1) || falhou "moderar.sh ordem-marcar com outra denúncia" "$saida"
  grep -qF "há texto deste perfil escondido por outra denúncia: protocolo $oc_b, ainda sem decisão e sem data para ser apagado. Pode não ser o mesmo texto: confira hoje. Chame o Jurídico e o Maestro agora." <<<"$saida" \
    || falhou "moderar.sh ordem-marcar: aviso sem data" "$saida"
  ordem=$(psql_cmd -tAc "select id from privado.ordem_de_autoridade where alvo_id = '$oc_a' and encerrada_em is null")
  # A segunda pessoa confere pelo resumo: mostra o aviso, não traz texto nem dado pessoal, não muda nada e recusa quem tem relação.
  # O perfil pode ter outras denúncias (as deste bloco e as que o teste já criou): cada conferência diz o protocolo.
  oc_c=$(uuid_gen) esc_c=$(uuid_gen)
  psql_cmd -c "insert into privado.conteudo_escondido (id, conteudo, referencia, original) values ('$esc_c', 'texto_perfil', '$PROF_ID', '{\"apresentacao\": \"outro texto escondido sintetico\"}');
    insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem) values ('$oc_c', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'app');
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id) values ('$oc_c', 'texto_perfil', '$esc_c')" >/dev/null
  avisa_de() { grep -qF "escondido por outra denúncia: protocolo $1," <<<"$saida"; }
  passa_o_caso() { psql_cmd -c "insert into privado.equipe_caso (ocorrencia_id) values ('$1'); insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values ('$1', '$OPERADOR_ID', 'conheco')" >/dev/null; }
  volta_o_caso() { psql_cmd -c "delete from privado.equipe_passagem where ocorrencia_id = '$1'; delete from privado.equipe_caso where ocorrencia_id = '$1'" >/dev/null; }
  retrato() {
    psql_cmd -tAc "select md5(concat_ws('|', (select string_agg(m::text || m.xmin::text, ',' order by m.id) from privado.ordem_de_autoridade m),
      (select string_agg(e::text || e.xmin::text, ',' order by e.id) from privado.conteudo_escondido e),
      (select count(*) from privado.guarda_da_apuracao), (select count(*) from privado.guarda_da_apuracao_leitura),
      (select count(*) from privado.leitura_do_escondido), (select count(*) from privado.equipe_registro), (select count(*) from pgmq.q_email)))"
  }
  antes_do_resumo=$(retrato)
  saida=$(moderar_local ordem-resumo "$ordem" "$OPERADOR_ID" 2>&1) || falhou "moderar.sh ordem-resumo" "$saida"
  grep -qF "há texto deste perfil escondido por outra denúncia: protocolo $oc_b, ainda sem decisão e sem data para ser apagado." <<<"$saida" && avisa_de "$oc_c" \
    || falhou "moderar.sh ordem-resumo: sem o aviso da outra denúncia" "$saida"
  grep -qF "Sobre a denúncia, oficio sintetico" <<<"$saida" && grep -qF "Guardado só por esta ordem:" <<<"$saida" && grep -qF "Ordem em vigor." <<<"$saida" \
    || falhou "moderar.sh ordem-resumo: faltou a ordem ou o que ela guarda" "$saida"
  ! grep -qF -e "texto escondido sintetico" -e "@" -e "$ALVO_ID" -e "$PUB_ID" <<<"$saida" || falhou "moderar.sh ordem-resumo: mostrou texto ou dado de pessoa" "$saida"
  [ "$(retrato)" = "$antes_do_resumo" ] || falhou "moderar.sh ordem-resumo: mudou o banco" "$saida"
  recusa "ordem-resumo de quem não é da equipe" "não pode fazer isto" moderar_local ordem-resumo "$ordem" "$PUB_ID"
  passa_o_caso "$oc_a"
  recusa "ordem-resumo com relação com o caso" "não há registro com esse id" moderar_local ordem-resumo "$ordem" "$OPERADOR_ID"
  volta_o_caso "$oc_a"
  # Relação só com uma das outras denúncias: some o aviso dela, e o das demais fica.
  for par in "$oc_b $oc_c" "$oc_c $oc_b"; do
    read -r conhecida outra <<<"$par"
    passa_o_caso "$conhecida"
    saida=$(moderar_local ordem-resumo "$ordem" "$OPERADOR_ID" 2>&1) || falhou "moderar.sh ordem-resumo com relação só com outra denúncia" "$saida"
    ! grep -qF "$conhecida" <<<"$saida" || falhou "moderar.sh ordem-resumo: mostrou a denúncia de quem tem relação com ela" "$saida"
    avisa_de "$outra" || falhou "moderar.sh ordem-resumo: a relação com uma denúncia escondeu o aviso de outra" "$saida"
    volta_o_caso "$conhecida"
  done
  psql_cmd -c "begin; set local privado.retencao = 'on'; delete from public.ocorrencia where id = '$oc_c'; delete from privado.conteudo_escondido where id = '$esc_c'; commit" >/dev/null
  psql_cmd -c "update privado.conteudo_escondido set decisao = 'manter', decisao_motivo = 'Motivo sintetico', decidido_em = '2027-01-10 12:00+00', decidido_por = '$OPERADOR_ID',
    devolvido_em = now(), nao_voltou = original where id = '$esc_b'" >/dev/null
  saida=$(moderar_local ordem-encerrar "$ordem" "$OPERADOR_ID" 2>&1 || true)
  grep -qF "protocolo $oc_b, pode ser apagado a partir de 25/01/2027. Pode não ser o mesmo texto: confira hoje." <<<"$saida" || falhou "moderar.sh: aviso com data" "$saida"
  # Só a cópia da devolução, pedida por uma ordem sobre a outra denúncia: a frase própria, e o registro volta como estava.
  psql_cmd -c "update privado.conteudo_escondido set copia_sob_ordem = jsonb_build_object('original', original), original = '{}', nao_voltou = null where id = '$esc_b';
    select privado.operacao_marcar_ordem('ocorrencia', '$oc_b', 'oficio sintetico b', null, '$OPERADOR_ID')" >/dev/null
  saida=$(moderar_local ordem-encerrar "$ordem" "$OPERADOR_ID" 2>&1 || true)
  grep -qF "há cópia de um texto deste perfil que outra denúncia tinha escondido: protocolo $oc_b. Ela só fica guardada enquanto outra ordem a pedir e pode ser apagada assim que essa ordem terminar. Pode não ser o mesmo texto: confira hoje. Chame o Jurídico e o Maestro agora." <<<"$saida" \
    || falhou "moderar.sh: aviso da cópia da devolução" "$saida"
  psql_cmd -c "begin; set local session_replication_role = 'replica'; delete from privado.copia_do_perfil_incompleta where ordem_id in (select id from privado.ordem_de_autoridade where alvo_id = '$oc_b');
    delete from privado.guarda_da_apuracao where ordens && array(select id from privado.ordem_de_autoridade where alvo_id = '$oc_b');
    delete from privado.ordem_de_autoridade where alvo_id = '$oc_b';
    update privado.conteudo_escondido set original = copia_sob_ordem -> 'original', nao_voltou = copia_sob_ordem -> 'original', copia_sob_ordem = null where id = '$esc_b'; commit" >/dev/null
  recusa "ordem-copiar-escondido fora de um terminal" "rode num terminal" moderar_local ordem-copiar-escondido "$ordem" "$oc_b" "$OPERADOR_ID" texto_escondido
  recusa "ordem-copiar-escondido com motivo na linha" "pedido na tela" moderar_local ordem-copiar-escondido "$ordem" "$oc_b" "$OPERADOR_ID" texto_escondido "O oficio pede o texto escondido"
  lidas() { psql_cmd -tAc "select count(*) from privado.leitura_do_escondido where ordem_id = '$ordem'"; }
  [ "$(lidas)" = 0 ] || falhou "ordem-copiar-escondido fora de um terminal: leu" ""
  saida=$(no_terminal "ensaio_local,O oficio pede o texto escondido,1,CONFIRMO" ensaio_local ordem-copiar-escondido "$ordem" "$oc_b" "$OPERADOR_ID" texto_escondido) \
    || falhou "moderar.sh ordem-copiar-escondido" "$saida"
  grep -qF "texto escondido sintetico" <<<"$saida" && grep -qF "Copiado para a guarda: 1 trecho(s)" <<<"$saida" && [ "$(lidas)" = 1 ] \
    || falhou "moderar.sh ordem-copiar-escondido: resposta" "$saida"
  # Com a cópia da outra denúncia na guarda, a volta recusa, e quem tem relação com ela segue sem ler.
  if saida=$(psql_cmd -1 < supabase/operacao/voltar-texto-escondido-por-outra-denuncia.sql 2>&1); then falhou "voltar o texto escondido com cópia na guarda: saiu como sucesso" "$saida"; fi
  grep -qF "há cópia na guarda que veio de outra denúncia" <<<"$saida" || falhou "voltar o texto escondido: não explicou" "$saida"
  psql_cmd -c "insert into privado.equipe_caso (ocorrencia_id) values ('$oc_b'); insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values ('$oc_b', '$OPERADOR_ID', 'conheco')" >/dev/null
  if saida=$(psql_cmd -c "select count(*) from privado.operacao_ler_guarda('$ordem', 'Oficio sintetico', '$OPERADOR_ID')" 2>&1); then falhou "depois da volta recusada, quem tem relação com a outra denúncia leu a cópia" ""; fi
  grep -qF "sem_permissao" <<<"$saida" || falhou "ler a guarda depois da volta recusada: resposta" "$saida"
  psql_cmd -c "delete from privado.equipe_passagem where ocorrencia_id = '$oc_b'; delete from privado.equipe_caso where ocorrencia_id = '$oc_b'" >/dev/null
  psql_cmd -c "select privado.operacao_encerrar_ordem('$ordem', '$OPERADOR_ID')" >/dev/null
  saida=$(moderar_local ordem-resumo "$ordem" "$OPERADOR_ID" 2>&1) || falhou "moderar.sh ordem-resumo de ordem encerrada" "$saida"
  grep -qF "Ordem encerrada: ela já não segura nada." <<<"$saida" || falhou "moderar.sh ordem-resumo: não disse que a ordem está encerrada" "$saida"
  echo "  ✓ moderar.sh: o resumo para a segunda pessoa avisa, não mostra texto, não muda nada e recusa quem tem relação"
  psql_cmd -c "begin; set local privado.retencao = 'on'; delete from privado.copia_manual_do_perfil where ordem_id = '$ordem'; delete from privado.leitura_do_escondido where ordem_id = '$ordem';
    delete from privado.guarda_da_apuracao where '$ordem' = any (ordens); delete from privado.ordem_de_autoridade where id = '$ordem';
    delete from public.ocorrencia where id in ('$oc_a', '$oc_b'); delete from privado.conteudo_escondido where id = '$esc_b'; commit" >/dev/null
  echo "  ✓ moderar.sh: diz a data do texto escondido por outra denúncia, só o mostra num terminal, e a volta recusa com a cópia na guarda"
  psql_cmd -c "begin; set local privado.retencao = 'on'; delete from privado.ordem_de_autoridade where alvo_id = '$oc_ordem'; delete from public.ocorrencia where id = '$oc_ordem'; delete from privado.conteudo_escondido where id = '$esc_ordem'; commit" >/dev/null
  echo "  ✓ moderar.sh: marca a ordem na denúncia, mostra o que fica guardado e só encerra com CONFIRMO"

  # ── Devolver: a contestação de quem publicou procede ────────────────────────
  oc_dev=$(uuid_gen) esc_dev=$(uuid_gen)
  psql_cmd -c "insert into privado.conta_equipe (usuario_id) values ('$OPERADOR_ID') on conflict do nothing;
    update public.profissional set apresentacao = null where id = '$PROF_ID';
    insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado) values ('$oc_dev', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'app', now(), 'Encerrada no teste');
    insert into privado.conteudo_escondido (id, conteudo, referencia, original, decisao, regra_aplicada, decisao_motivo, decidido_em, decidido_por)
      values ('$esc_dev', 'texto_perfil', '$PROF_ID', '{\"apresentacao\": \"texto sintetico devolvido\"}', 'retirar', 'ofensa', 'Motivo sintetico da decisao', now(), '$PUB_ID');
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em) values ('$oc_dev', 'texto_perfil', '$esc_dev', now())" >/dev/null
  saida=$(moderar_local contestacao "${oc_dev:0:8}" "$OPERADOR_ID" "contestacao sintetica recebida" 2>&1) || falhou "moderar.sh contestacao antes de devolver" "$saida"
  saida=$(moderar_local contestacoes "$OPERADOR_ID" 2>&1) || falhou "moderar.sh contestacoes" "$saida"
  grep -qF "$oc_dev" <<<"$saida" || falhou "moderar.sh contestacoes: não listou" "$saida"
  saida=$(moderar_local contestacao-chegada "${oc_dev:0:8}" "$OPERADOR_ID" "2026-01-05 10:00" 2>&1) || falhou "moderar.sh contestacao-chegada" "$saida"
  grep -qF '"vence_em"' <<<"$saida" || falhou "moderar.sh contestacao-chegada: não disse o prazo" "$saida"
  saida=$(moderar_local contestacoes "$OPERADOR_ID" 2>&1) || falhou "moderar.sh contestacoes depois da chegada" "$saida"
  grep -qF "ATRASADA" <<<"$saida" || falhou "moderar.sh contestacoes: o prazo não conta da chegada" "$saida"
  # Um aviso do banco que não recusa: tem de aparecer na prévia e na gravação.
  psql_cmd -c "create function privado.aviso_sintetico_do_teste() returns trigger language plpgsql as \$f\$ begin raise warning 'aviso sintetico do teste'; return null; end \$f\$;
    create trigger aviso_sintetico_do_teste after update on privado.conteudo_escondido for each statement execute function privado.aviso_sintetico_do_teste()" >/dev/null
  recusa "devolver sem CONFIRMO" "Nada foi feito" com_previa_de_teste devolver "${oc_dev:0:8}" "$OPERADOR_ID" "As regras permitem este conteudo"
  [ "$(psql_cmd -tAc "select decisao from privado.conteudo_escondido where id = '$esc_dev'")" = retirar ] || falhou "devolver sem CONFIRMO: gravou" ""
  saida=$(echo | PATH="$PASTA_DO_BANCO/sem_deno:$PATH" vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local devolver "${oc_dev:0:8}" "$OPERADOR_ID" "As regras permitem este conteudo" 2>&1) || true
  avisos_na_previa=$(grep -cF 'aviso sintetico do teste' <<<"$saida" || true)
  [ "$avisos_na_previa" -gt 0 ] || falhou "moderar.sh devolver: o aviso do banco não saiu na prévia" "$saida"
  # O arquivo temporário dos avisos sai também quando se desiste e quando a prévia não é montada.
  mkdir "$PASTA_DO_BANCO/temporarios" "$PASTA_DO_BANCO/mktemp_vigiado" "$PASTA_DO_BANCO/deno_que_falha"
  printf '#!/bin/sh\n: > "%s/mktemp_usado"\nexec /usr/bin/mktemp "%s/temporarios/tmp.XXXXXX"\n' "$PASTA_DO_BANCO" "$PASTA_DO_BANCO" > "$PASTA_DO_BANCO/mktemp_vigiado/mktemp"
  printf '#!/bin/sh\nexit 1\n' > "$PASTA_DO_BANCO/deno_que_falha/deno"
  chmod +x "$PASTA_DO_BANCO/mktemp_vigiado/mktemp" "$PASTA_DO_BANCO/deno_que_falha/deno"
  for caso in sem_deno deno_que_falha; do
    rm -f "$PASTA_DO_BANCO/mktemp_usado" "$PASTA_DO_BANCO"/temporarios/*
    saida=$(echo | vigiar env PATH="$PASTA_DO_BANCO/mktemp_vigiado:$PASTA_DO_BANCO/$caso:$PATH" DB_CONTAINER="$DB" ./scripts/moderar.sh local devolver "${oc_dev:0:8}" "$OPERADOR_ID" "As regras permitem este conteudo" 2>&1) && falhou "moderar.sh devolver ($caso): saiu como se tivesse gravado" "$saida"
    [ -f "$PASTA_DO_BANCO/mktemp_usado" ] || falhou "moderar.sh devolver ($caso): não chegou a criar o temporário" "$saida"
    [ -z "$(ls -A "$PASTA_DO_BANCO/temporarios")" ] || falhou "moderar.sh devolver ($caso): o temporário ficou no disco" "$saida"
  done
  saida=$(echo CONFIRMO | PATH="$PASTA_DO_BANCO/sem_deno:$PATH" vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local devolver "${oc_dev:0:8}" "$OPERADOR_ID" "As regras permitem este conteudo" 2>&1) || falhou "moderar.sh devolver" "$saida"
  psql_cmd -c "drop trigger aviso_sintetico_do_teste on privado.conteudo_escondido; drop function privado.aviso_sintetico_do_teste()" >/dev/null
  # Confirmando, saem os da prévia e mais os da gravação.
  [ "$(grep -cF 'aviso sintetico do teste' <<<"$saida" || true)" -gt "$avisos_na_previa" ] || falhou "moderar.sh devolver: o aviso do banco não saiu na gravação" "$saida"
  grep -qF '"modelo": "devolvida_publicou"' <<<"$saida" || falhou "moderar.sh devolver: não mostrou o e-mail de quem publicou" "$saida"
  [ "$(psql_cmd -tAc "select apresentacao from public.profissional where id = '$PROF_ID'")" = "texto sintetico devolvido" ] || falhou "moderar.sh devolver: não voltou" "$saida"
  psql_cmd -c "begin; set local privado.retencao = 'on';
    select pgmq.delete('email', q.msg_id) from pgmq.q_email q join privado.aviso_da_reanalise_desfeita a on a.id::text = q.message ->> 'aviso_id' where a.escondido_id = '$esc_dev';
    delete from privado.denuncia_detalhe where ocorrencia_id = '$oc_dev'; delete from public.ocorrencia where id = '$oc_dev';
    delete from privado.conteudo_escondido where id = '$esc_dev'; update public.profissional set apresentacao = null where id = '$PROF_ID'; commit" >/dev/null
  echo "  ✓ moderar.sh: mostra o prazo, devolve só com CONFIRMO e o conteúdo volta"

  # ── Texto do perfil: anotar e retirar só o pedaço escolhido ──
  chave_antes=$(psql_cmd -tAc "select ligada from privado.denuncia_urgente_chave where unica")
  oc_texto=$(uuid_gen)
  psql_cmd -c "update privado.denuncia_urgente_chave set ligada = true where unica;
    update public.profissional set apresentacao = 'Apresentacao sintetica do pedaco', onde_trabalhei = 'Casa sintetica do pedaco', cursos = null where usuario_id = '$ALVO_ID';
    update public.profissional_servico set descricao_pacote = null, inclui = null where profissional_id = (select id from public.profissional where usuario_id = '$ALVO_ID');
    insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato, origem) values ('$oc_texto', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'relato sintetico', 'app')" >/dev/null
  texto_dito() { psql_cmd -tAc "select coalesce((select conteudo from privado.denuncia_detalhe where ocorrencia_id = '$oc_texto'), '-')"; }
  saida=$(echo | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local texto-do-perfil "$oc_texto" "$OPERADOR_ID" 2>&1) && falhou "texto-do-perfil sem CONFIRMO: passou" "$saida"
  [ "$(texto_dito)" = - ] || falhou "texto-do-perfil sem CONFIRMO: gravou" "$saida"
  grep -qF "1. Apresentação: Apresentacao sintetica do pedaco" <<<"$saida" || falhou "texto-do-perfil: não mostrou o texto" "$saida"
  saida=$(echo CONFIRMO | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local texto-do-perfil "$oc_texto" "$OPERADOR_ID" 2>&1) || falhou "moderar.sh texto-do-perfil" "$saida"
  [ "$(texto_dito)" = texto_perfil ] || falhou "moderar.sh texto-do-perfil: não anotou" "$saida"
  saida=$(printf '9\n' | PATH="$PASTA_DO_BANCO/sem_deno:$PATH" vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local retirar "$oc_texto" "$OPERADOR_ID" "As regras permitem outro texto" 2>&1) \
    && falhou "retirar com número fora da lista: passou" "$saida"
  grep -qF "escolha números da lista" <<<"$saida" || falhou "retirar com número fora da lista: resposta" "$saida"
  saida=$(printf '1,1\n' | PATH="$PASTA_DO_BANCO/sem_deno:$PATH" vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local retirar "$oc_texto" "$OPERADOR_ID" "As regras permitem outro texto" 2>&1) \
    && falhou "retirar com número repetido: passou" "$saida"
  grep -qF "sem repetir" <<<"$saida" || falhou "retirar com número repetido: resposta" "$saida"
  # Sem deno neste passo, a lista de regras também vem do substituto: uma regra basta.
  mkdir "$PASTA_DO_BANCO/regras_de_teste"
  cat > "$PASTA_DO_BANCO/regras_de_teste/deno" <<'STUB'
#!/bin/sh
case "$*" in *' regras') echo 'ofensa Frase sintetica da regra'; exit 0 ;; esac
exec python3 -I -c 'import json,sys; print(json.dumps(json.load(sys.stdin), ensure_ascii=False))'
STUB
  chmod +x "$PASTA_DO_BANCO/regras_de_teste/deno"
  # Quem tem relação com o caso vê a frase da recusa nos três comandos, sai com erro e não deixa temporário; o mesmo numa escolha inválida.
  mkdir "$PASTA_DO_BANCO/tmp_previa" "$PASTA_DO_BANCO/mktemp_previa"
  printf '#!/bin/sh\n: > "%s/mktemp_previa/usado"\nexec /usr/bin/mktemp "%s/tmp_previa/tmp.XXXXXX"\n' "$PASTA_DO_BANCO" "$PASTA_DO_BANCO" > "$PASTA_DO_BANCO/mktemp_previa/mktemp"
  chmod +x "$PASTA_DO_BANCO/mktemp_previa/mktemp"
  decidir_vigiado() {  # decidir_vigiado <comando> <entrada>
    rm -f "$PASTA_DO_BANCO/mktemp_previa/usado"
    printf "$2" | PATH="$PASTA_DO_BANCO/mktemp_previa:$PASTA_DO_BANCO/regras_de_teste:$PATH" vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local "$1" "$oc_texto" "$OPERADOR_ID" "As regras permitem outro texto" 2>&1
  }
  saida=$(decidir_vigiado retirar '9\n') && falhou "retirar com escolha inválida e temporário: passou" "$saida"
  [ -f "$PASTA_DO_BANCO/mktemp_previa/usado" ] && [ -z "$(ls -A "$PASTA_DO_BANCO/tmp_previa")" ] || falhou "retirar com escolha inválida: o temporário" "$saida"
  # Ctrl+C na pergunta: sai com o código da interrupção e não deixa temporário. O sinal vai só ao grupo aberto aqui.
  cat > "$PASTA_DO_BANCO/interrompe.py" <<'PY'
import os, select, signal, subprocess, sys, time
p = subprocess.Popen(sys.argv[2:], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                     start_new_session=True, preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL))
lido, fim = b'', time.time() + 120
while b'Quais peda' not in lido and select.select([p.stdout], [], [], max(0, fim - time.time()))[0]:
    parte = os.read(p.stdout.fileno(), 4096)
    if not parte:
        break
    lido += parte
havia = len(os.listdir(sys.argv[1]))
if p.poll() is None:
    os.killpg(p.pid, signal.SIGINT)
try:
    p.wait(timeout=30)
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL)
print(lido.decode(errors='replace'), 'temporarios antes:', havia, 'saida:', p.returncode)
sys.exit(0 if b'Quais peda' in lido and havia == 1 and p.returncode == 130 else 1)
PY
  saida=$(PATH="$PASTA_DO_BANCO/mktemp_previa:$PASTA_DO_BANCO/regras_de_teste:$PATH" DB_CONTAINER="$DB" python3 -I "$PASTA_DO_BANCO/interrompe.py" "$PASTA_DO_BANCO/tmp_previa" \
      ./scripts/moderar.sh local retirar "$oc_texto" "$OPERADOR_ID" "As regras permitem outro texto" 2>&1) || falhou "retirar interrompido na pergunta" "$saida"
  [ -z "$(ls -A "$PASTA_DO_BANCO/tmp_previa")" ] || falhou "retirar interrompido: o temporário ficou" "$saida"
  psql_cmd -c "insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values ('$oc_texto', '$OPERADOR_ID', 'conheco')" >/dev/null
  for comando in manter retirar fora; do
    saida=$(decidir_vigiado "$comando" 's\n') && falhou "moderar.sh $comando com relação: passou" "$saida"
    grep -qF "O banco recusou" <<<"$saida" && ! grep -qF "command not found" <<<"$saida" || falhou "moderar.sh $comando com relação: a frase da recusa" "$saida"
    [ -z "$(ls -A "$PASTA_DO_BANCO/tmp_previa")" ] || falhou "moderar.sh $comando com relação: o temporário ficou" "$saida"
  done
  psql_cmd -c "delete from privado.equipe_passagem where ocorrencia_id = '$oc_texto' and usuario_id = '$OPERADOR_ID'" >/dev/null
  saida=$(printf '1\n1\n\n\nCONFIRMO\n' | PATH="$PASTA_DO_BANCO/regras_de_teste:$PATH" vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local retirar "$oc_texto" "$OPERADOR_ID" "As regras nao permitem este texto" 2>&1) \
    || falhou "moderar.sh retirar por pedaço" "$saida"
  grep -qF '"apresentacao": true' <<<"$saida" || falhou "moderar.sh retirar por pedaço: e-mail" "$saida"
  [ "$(psql_cmd -tAc "select concat_ws('|', apresentacao is null, onde_trabalhei) from public.profissional where usuario_id = '$ALVO_ID'")" = 't|Casa sintetica do pedaco' ] \
    || falhou "moderar.sh retirar por pedaço: saiu outra coisa" "$saida"
  psql_cmd -c "delete from pgmq.q_email where message->>'ocorrencia_id' = '$oc_texto'
      or message->>'escondido_id' = (select escondido_id::text from privado.denuncia_detalhe where ocorrencia_id = '$oc_texto');
    update privado.denuncia_urgente_chave set ligada = '$chave_antes' where unica" >/dev/null
  echo "  ✓ moderar.sh texto-do-perfil e retirar: só o pedaço escolhido sai"

  # ── A mesma resposta nos outros comandos que devolvem ──
  oc_nome=$(uuid_gen) esc_nome=$(uuid_gen) oc_rea=$(uuid_gen) esc_rea=$(uuid_gen)
  psql_cmd -c "insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado)
      values ('$oc_nome', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'app', now(), 'Encerrada no teste'),
             ('$oc_rea', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'app', now(), 'Encerrada no teste');
    insert into privado.conteudo_escondido (id, conteudo, referencia, original, decisao, regra_aplicada, decisao_motivo, decidido_em, decidido_por, classificacao, classificada_por, reanalise_em)
      values ('$esc_nome', 'nome', '$ALVO_ID', jsonb_build_object('nome', 'Nome Sintetico', 'ocorrencia_id', '$oc_nome'), 'retirar', 'ofensa', 'Motivo sintetico da decisao', now(), '$PUB_ID', 'crianca', '$PUB_ID', null),
             ('$esc_rea', 'texto_perfil', '$PROF_ID', '{\"apresentacao\": \"texto sintetico\"}', 'retirar', 'ofensa', 'Motivo sintetico da decisao', now(), '$PUB_ID', 'crianca', '$PUB_ID', now());
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em)
      values ('$oc_nome', 'nome', null, now()), ('$oc_rea', 'texto_perfil', '$esc_rea', now())" >/dev/null
  recusa "nome-devolver de conteudo que nao volta" "Este conteúdo não volta por este comando" moderar_local nome-devolver "$oc_nome" "$OPERADOR_ID" "motivo sintetico"
  recusa "reanalise-desfeita de conteudo que nao volta" "Este conteúdo não volta por este comando" moderar_local reanalise-desfeita "${oc_rea:0:8}" "$OPERADOR_ID" "motivo sintetico"
  psql_cmd -c "begin; set local privado.retencao = 'on';
    delete from privado.denuncia_detalhe where ocorrencia_id in ('$oc_nome', '$oc_rea'); delete from public.ocorrencia where id in ('$oc_nome', '$oc_rea');
    delete from privado.conteudo_escondido where id in ('$esc_nome', '$esc_rea'); delete from privado.guarda_do_classificado where alvo in ('$esc_nome', '$esc_rea'); commit" >/dev/null
  echo "  ✓ moderar.sh: nome-devolver e reanalise-desfeita respondem como o devolver"

  # ── Teste 6i: validar um caso separado apaga, e pede o começo do protocolo ──
  caso_sep=$(uuid_gen)
  psql_cmd -c "insert into privado.conta_equipe (usuario_id) values ('$OPERADOR_ID') on conflict do nothing;
    insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem) values ('$caso_sep', 'denuncia', '$PUB_ID', '$ALVO_ID', 'assedio', 'app');
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, parece_menor, separada_em) values ('$caso_sep', 'texto_perfil', 'sim', now());" >/dev/null
  psql_cmd -c "select privado.operacao_marcar_menor('$caso_sep', 'indicio', 'Olhado pela equipe do teste', '$OPERADOR_ID');
    select privado.operacao_registrar_comunicacao('$caso_sep', (now() at time zone 'America/Sao_Paulo')::date, 'Canal do teste', '$OPERADOR_ID');" >/dev/null
  hoje=$(psql_cmd -tAc "select (now() at time zone 'America/Sao_Paulo')::date")
  validadas() { psql_cmd -tAc "select count(*) from privado.guarda_menor where ocorrencia_id = '$caso_sep' and validado_em is not null"; }
  saida=$(echo CONFIRMO | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local validado "$caso_sep" "$OPERADOR_ID" "$hoje" 2>&1) \
    && falhou "moderar.sh validado aceitou CONFIRMO no lugar do protocolo" "$saida"
  grep -qF "Protocolo $caso_sep: texto do perfil (é texto). Comunicado em " <<<"$saida" && grep -qF "por: Canal do teste" <<<"$saida" \
    || falhou "moderar.sh validado: a prévia não mostrou o caso" "$saida"
  ! grep -qE "Alvo Teste Operacao|Publicador Teste Operacao" <<<"$saida" || falhou "moderar.sh validado: a prévia traz nome de pessoa" "$saida"
  [ "$(validadas)" = 0 ] || falhou "moderar.sh validado: gravou sem a confirmação" "$saida"
  saida=$(echo "${caso_sep:0:8}" | vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local validado "$caso_sep" "$OPERADOR_ID" "$hoje" 2>&1) \
    || falhou "moderar.sh validado: não aceitou o começo do protocolo" "$saida"
  [ "$(validadas)" = 1 ] || falhou "moderar.sh validado: não registrou a validação" "$saida"
  echo "  ✓ moderar.sh validado: mostra o caso, sem nome, e só grava com o começo do protocolo"

  # ── Teste 7: a equipe segue o manual ────────────────────────────────────────
  MANUAL=supabase/operacao/equipe-frila.md

  saida=$(vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local retiradas 2>&1) || falhou "moderar.sh retiradas: o comando falhou" "$saida"
  grep -qF "$MOTIVO_LIVRE" <<<"$saida" && grep -qF "texto da vaga" <<<"$saida" && grep -qF "vaga inteira" <<<"$saida" \
    || falhou "moderar.sh retiradas: falta o motivo ou do que se trata" "$saida"
  ! grep -qF "Relato teste denuncia operacao" <<<"$saida" || falhou "moderar.sh retiradas: mostrou o relato de quem denunciou" "$saida"
  echo "  ✓ moderar.sh retiradas: diz do que se trata e o motivo, sem o relato"

  retirada=$(psql_cmd -tAc "select retirada from privado.retiradas_para_a_equipe() where referencia = '$VAGA_ID' order by desde limit 1")
  saida=$(vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local classificar "$retirada" "$OPERADOR_ID" ofensa 2>&1) || falhou "moderar.sh classificar: o comando falhou" "$saida"
  grep -qF "Retirada $retirada" <<<"$saida" && grep -qF "classificação ofensa; entra no arquivo" <<<"$saida" \
    || falhou "moderar.sh classificar: não respondeu o que gravou" "$saida"
  echo "  ✓ moderar.sh classificar: responde o que gravou"

  # O bloco de SQL do manual que tem o trecho pedido, com os '<campos>' trocados, na ordem, pelos valores.
  do_manual() {
    python3 -I - "$MANUAL" "$@" <<'PYTHON'
import re, sys
texto, trecho, valores = open(sys.argv[1], encoding='utf-8').read(), sys.argv[2], sys.argv[3:]
blocos = [b for b in re.findall(r'^```sql\n(.*?)^```$', texto, re.M | re.S) if trecho in b]
if len(blocos) != 1:
    sys.exit(f'esperava um bloco de SQL com {trecho!r} no manual, achei {len(blocos)}')
valores = iter(valores)
print(re.sub(r"'<[^'>]*>'", lambda _: "'" + next(valores) + "'", blocos[0]))
PYTHON
  }
  roda_do_manual() { do_manual "$@" | psql_cmd -tA; }
  fora_da_lista() {
    local saida
    if saida=$(vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local ocultar "$VAGA_ID" "$ALVO_ID" "$MOTIVO_LIVRE" 2>&1); then
      falhou "moderar.sh ocultar: quem está fora da lista conseguiu" "$saida"
    fi
    grep -qF sem_permissao <<<"$saida" || falhou "moderar.sh ocultar: a recusa de fora da lista não é sem_permissao" "$saida"
  }

  fora_da_lista
  saida=$(roda_do_manual "from public.usuario where email" "alvo-$RAND_SFX@frila.test")
  grep -qF "$ALVO_ID|ativa" <<<"$saida" || falhou "manual: a consulta do id de operador não achou a conta" "$saida"
  saida=$(roda_do_manual "insert into privado.conta_equipe" "$ALVO_ID" "$ALVO_ID")
  grep -qF "$ALVO_ID" <<<"$saida" || falhou "manual: o SQL de entrar na lista não confirmou a entrada" "$saida"
  # A conta denunciou a chamada dessa vaga: na lista ou não, ela não age ali.
  fora_da_lista
  vaga_livre=$(uuid_gen)
  psql_cmd -c "insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes,
      inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, estado, chave_cliente, publicado_por)
    select '$vaga_livre', estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes,
      inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, estado, gen_random_uuid(), publicado_por
      from public.vaga where id = '$VAGA_ID'" >/dev/null
  vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local ocultar "$vaga_livre" "$ALVO_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 \
    || falhou "manual: depois de entrar na lista, a conta continuou sem agir"
  vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local reexibir "$vaga_livre" "$ALVO_ID" "$MOTIVO_LIVRE" >/dev/null 2>&1 \
    || falhou "moderar.sh reexibir pela conta que entrou na lista"
  psql_cmd -c "begin; set local privado.retencao = 'on'; delete from public.vaga where id = '$vaga_livre'; commit" >/dev/null
  saida=$(roda_do_manual "delete from privado.conta_equipe" "$ALVO_ID")
  grep -qF "$ALVO_ID" <<<"$saida" || falhou "manual: o SQL de sair da lista não disse quem saiu" "$saida"
  fora_da_lista
  echo "  ✓ manual: achar o id de operador, entrar na lista e sair dela fazem o que dizem"

  psql_cmd -c "insert into privado.revisao_de_foto (usuario_id, origem, pedida_em, registrada_em, registrada_por, respondida_em, vale_ate)
    values ('$ALVO_ID', 'suporte_sem_arquivo', '2027-01-10 14:00+00', '2027-01-10 15:00+00', '$OPERADOR_ID', '2027-01-11 02:30+00', '2027-01-18 02:30+00')" >/dev/null
  saida=$(roda_do_manual "foto_reenviada" "$ALVO_ID")
  [ "$saida" = "10/01/2027 12:00|10/01/2027 23:30|17/01/2027 23:30||||" ] \
    || falhou "manual: a consulta do reenvio não saiu no horário de Brasília" "$saida"
  echo "  ✓ manual: a consulta do reenvio sai no horário de Brasília"

  saida=$(vigiar env DB_CONTAINER="$DB" ./scripts/moderar.sh local marcar-suporte "$OC_SUPORTE_1" "$OPERADOR_ID" pedido_de_dados 2>&1) \
    || falhou "moderar.sh marcar-suporte falhou" "$saida"
  grep -qE "$OC_SUPORTE_1 +\| +pedido_de_dados +\| +[0-9]{2}/[0-9]{2}/[0-9]{4}" <<<"$saida" \
    || falhou "manual: marcar o suporte não mostrou o que gravou" "$saida"
  echo "  ✓ manual: marcar o suporte mostra o que gravou"

  # Do protocolo curto ao id inteiro, também quando dois casos têm os mesmos 8 caracteres.
  saida=$(roda_do_manual "upper('<protocolo curto>')" "$PROTO_DENUNCIA")
  grep -qF "$OC_DENUNCIA|denuncia|" <<<"$saida" || falhou "manual: o protocolo curto não levou ao id inteiro" "$saida"
  irmao="${OC_DENUNCIA%-*}-$(uuid_gen | cut -c25-36)"
  psql_cmd -c "insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem) values ('$irmao', 'suporte', '$ALVO_ID', '$ALVO_ID', 'outro', 'app')" >/dev/null
  saida=$(roda_do_manual "upper('<protocolo curto>')" "$PROTO_DENUNCIA")
  [ "$(wc -l <<<"$saida" | tr -d ' ')" = 2 ] || falhou "manual: dois casos com os mesmos 8 caracteres não apareceram os dois" "$saida"
  saida=$(do_manual "o.origem = 'app'" | psql_cmd -tA)
  grep -qF "$irmao|$PROTO_DENUNCIA|" <<<"$saida" && ! grep -qF "$OC_SUPORTE_1" <<<"$saida" && ! grep -qF "$OC_DENUNCIA" <<<"$saida" \
    || falhou "manual: a fila de suporte do app não trouxe só o suporte aberto" "$saida"
  echo "  ✓ manual: os filtros da fila rodam e o protocolo curto leva ao id inteiro"

  # Duas revisões sem pessoa na mesma casa: a lista interna mostra as duas, e a entrega leva uma só, a do id comprovado.
  um=$(uuid_gen) outro=$(uuid_gen) aberto=$(uuid_gen)
  psql_cmd -c "insert into privado.revisao_de_foto (id, estabelecimento_id, origem, pedida_em, decisao, motivo, decidida_em, publicada_em) values
    ('$um',    '$ESTAB_ID', 'nova_analise', '2027-01-04 12:10+00', 'recusada', 'foto_inadequada', '2027-01-05 12:00+00', null),
    ('$outro', '$ESTAB_ID', 'nova_analise', '2027-01-04 21:45+00', 'aprovada', 'sem_problema',    '2027-01-05 12:00+00', '2027-01-06 02:30+00'),
    ('$aberto','$ESTAB_ID', 'nova_analise', '2027-01-07 12:00+00', null, null, null, null)" >/dev/null
  saida=$(roda_do_manual "as pode_entregar" "$ESTAB_ID")
  [ "$saida" = "$um|04/01/2027 09:10|nova análise no app|sim
$outro|04/01/2027 18:45|nova análise no app|sim
$aberto|07/01/2027 09:00|nova análise no app|não" ] || falhou "manual: a lista interna dos pedidos sem pessoa não veio com id, data e hora" "$saida"
  saida=$(roda_do_manual "r.id = '<uuid do pedido comprovado>'" "$um")
  [ "$saida" = "04/01/2027|05/01/2027|nova análise no app|estabelecimento|recusada||foto inadequada para o perfil" ] \
    || falhou "manual: a entrega não trouxe só o pedido comprovado" "$saida"
  # A saída vai para uma variável antes: consulta que falha derruba o teste, e não passa por vazia.
  saida=$(roda_do_manual "r.id = '<uuid do pedido comprovado>'" "$aberto")
  [ -z "$saida" ] || falhou "manual: a entrega levou pedido não concluído" "$saida"
  com_pessoa=$(psql_cmd -tAc "select id from privado.revisao_de_foto where usuario_id = '$ALVO_ID' limit 1")
  psql_cmd -c "update privado.revisao_de_foto set decisao = 'recusada', motivo = 'foto_inadequada', decidida_em = '2027-01-12 12:00+00' where id = '$com_pessoa'" >/dev/null
  saida=$(roda_do_manual "r.id = '<uuid do pedido comprovado>'" "$com_pessoa")
  [ -z "$saida" ] || falhou "manual: a entrega pelo id levou o registro que é de uma pessoa" "$saida"
  saida=$(roda_do_manual "where r.usuario_id = '<uuid de quem pediu>'" "$ALVO_ID")
  grep -qF "pedido ao suporte|perfil profissional|recusada" <<<"$saida" || falhou "manual: a consulta do pedido com pessoa não rodou" "$saida"
  # O terceiro motivo tem texto próprio para a foto do estabelecimento, nas duas consultas que se entregam.
  psql_cmd -c "update privado.revisao_de_foto set motivo = 'nao_e_pessoa_ou_servico' where id in ('$um', '$com_pessoa')" >/dev/null
  saida=$(roda_do_manual "r.id = '<uuid do pedido comprovado>'" "$um")
  grep -qF "|a foto não mostra o estabelecimento, o logotipo nem o serviço dele" <<<"$saida" || falhou "manual: a entrega não usou o motivo da casa" "$saida"
  saida=$(roda_do_manual "where r.usuario_id = '<uuid de quem pediu>'" "$ALVO_ID")
  grep -qF "|a foto não mostra uma pessoa nem um serviço" <<<"$saida" || falhou "manual: o motivo da foto de perfil mudou" "$saida"
  echo "  ✓ manual: de duas revisões sem pessoa na mesma casa, só a comprovada se entrega"

  # Quem já saiu da casa: a vaga que a conta publicou nela serve de prova.
  saida=$(roda_do_manual "as vaga_publicada_em" "$ESTAB_ID" "$PUB_ID")
  grep -qE "^[0-9]{2}/[0-9]{2}/[0-9]{4} [0-9]{2}:[0-9]{2}$" <<<"$saida" || falhou "manual: a consulta da vaga publicada pela conta não rodou" "$saida"
  saida=$(roda_do_manual "as vaga_publicada_em" "$ESTAB_ID" "$ALVO_ID")
  [ -z "$saida" ] || falhou "manual: a consulta achou vaga de quem não publicou" "$saida"

  # Quando responder a quem escreveu depois: a consulta pelo pedido_id não diz de quem é o pedido.
  psql_cmd -c "update privado.revisao_de_foto set nota = 'não dá para ver bem a imagem' where id = '$um'" >/dev/null
  [ "$(roda_do_manual "r.id = '<pedido_id>'" "$um")" = "recusada|nao_e_pessoa_ou_servico|não dá para ver bem a imagem||" ] || falhou "manual: a consulta do pedido recusado"
  [ "$(roda_do_manual "r.id = '<pedido_id>'" "$outro")" = "aprovada|sem_problema||05/01/2027 23:30|" ] || falhou "manual: a consulta do pedido aprovado e publicado"
  [ "$(roda_do_manual "r.id = '<pedido_id>'" "$aberto")" = "||||" ] || falhou "manual: a consulta do pedido em análise"
  psql_cmd -c "update privado.revisao_de_foto set encerrada_em = '2027-01-08 15:00+00' where id = '$aberto'" >/dev/null
  [ "$(roda_do_manual "r.id = '<pedido_id>'" "$aberto")" = "||||08/01/2027 12:00" ] || falhou "manual: a consulta do pedido encerrado sem decisão"
  saida=$(roda_do_manual "from public.membro_estabelecimento where" "$ESTAB_ID" "$PUB_ID")
  grep -qF "administrador|" <<<"$saida" || falhou "manual: a consulta da equipe da casa não achou quem está nela" "$saida"
  saida=$(roda_do_manual "from public.membro_estabelecimento where" "$ESTAB_ID" "$ALVO_ID")
  [ -z "$saida" ] || falhou "manual: a consulta da equipe achou quem não é da casa" "$saida"
  echo "  ✓ manual: a equipe sabe quando responder a quem escreveu depois, e se a pessoa está na casa"

  regras=$(awk -F'`' '/^\| `regra` \| As Regras/ {dentro=1; getline; next} dentro && !/^\|/ {exit} dentro {print $2}' "$MANUAL" | tr '\n' ' ')
  [ "$regras" = "conteudo_intimo ofensa discriminacao violencia contato golpe dado_de_terceiro termos " ] \
    || falhou "manual: a tabela das regras está quebrada" "$regras"
  echo "  ✓ manual: a tabela das regras está inteira"

  [ ! -s "$VIGIA" ] || falhou "moderar.sh escreveu na saída de erro o que não se esperava" "$(sort "$VIGIA" | uniq -c)"
  rm -f "$VIGIA"
  echo "  ✓ moderar.sh: nada inesperado na saída de erro"

  DB_CONTAINER="$DB" ./scripts/teste-contas-de-teste.sh

  # A suíte pgTAP roda de novo depois deste script (linha de base da mutação): e-mail esquecido na fila a deixa vermelha
  # quase uma hora depois, longe de quem o deixou. Alerta não conta; o resto, sim.
  sobra=$(psql_cmd -tAc "select coalesce(string_agg(coalesce(message->>'tipo', '?'), ' '), '') from pgmq.q_email where coalesce(message->>'tipo', '') <> 'alerta'")
  [ -z "$sobra" ] || falhou "o script deixou e-mail na fila" "$sobra"
  echo "  ✓ o script não deixa e-mail na fila"
  # O mesmo com o pedido de expurgo de arquivo, que a suíte conta por inteiro.
  sobra=$(psql_cmd -tAc "select count(*) from pgmq.q_expurgo_midia")
  [ "$sobra" = 0 ] || falhou "há pedido de expurgo de arquivo esquecido na fila" "$sobra"
  echo "  ✓ a fila de expurgo de arquivos está vazia"
fi
