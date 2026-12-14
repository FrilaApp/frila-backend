#!/usr/bin/env bash
# Cria/reinicia de forma idempotente as 2 contas fictícias de teste SÓ NO DEV (Opção C):
#
#   - Contratante: dev-contratante@frila.example (com estabelecimento fictício)
#   - Profissional: dev-profissional@frila.example
#
# As contas entram sem e-mail real pela porta `entrar-demonstracao` (o operador com
# privilégios configura DEMONSTRACAO_EMAILS, DEMONSTRACAO_CODIGO e DEMONSTRACAO_ATIVA_ATE
# no frila-dev; nenhuma credencial/código fica neste repositório).
#
# NUNCA toca Produção: recusa `prod` explicitamente (sem flag de override) e recusa
# qualquer execução se FRILA_DEV_PROJECT_REF coincidir com FRILA_PROD_PROJECT_REF.
#
# Uso:
#   ./scripts/contas-teste-dev.sh dev [opções]
#   ./scripts/contas-teste-dev.sh dev --seco
#   ./scripts/contas-teste-dev.sh dev --conta contratante --documento 90000000175 --termos pendentes
#   ./scripts/contas-teste-dev.sh dev --conta contratante --etapa sem_estabelecimento
#   ./scripts/contas-teste-dev.sh dev --conta profissional --etapa sem_perfil_profissional
#
# Opções:
#   --conta <ambas|contratante|profissional>   (padrão: ambas)
#   --tipo <contratante|profissional>          (padrão: contratante/profissional conforme conta)
#   --documento <cpf-ou-cnpj>                  (11 ou 14 dígitos válidos; padrão: 90000000175, só DEV)
#   --estabelecimento <nome>                   (padrão: Estabelecimento Teste DEV)
#   --termos <aceitos|pendentes|AAAA-MM-DD>    (padrão: aceitos -> 2026-11-16; pendentes -> 2026-09-22)
#   --etapa <completo|sem_estabelecimento|sem_perfil_profissional|sem_conta> (padrão: completo)
#   --email-contratante <email>                (padrão: dev-contratante@frila.example)
#   --email-profissional <email>               (padrão: dev-profissional@frila.example)
#   --seco                                     (dry-run: não chama API nem exige SUPABASE_ACCESS_TOKEN)
#   -h, --ajuda                                (exibe esta ajuda)
#
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

falhou() { printf '  ✗ %s\n' "$1" >&2; exit 1; }
ok()     { printf '  ✓ %s\n' "$1"; }

# Valores padrão (somente DEV, domínios RFC 2606 e CPF fictício válido matematicamente)
AMBIENTE="dev"
CONTA="ambas"
TIPO=""
DOCUMENTO="90000000175"
ESTABELECIMENTO="Estabelecimento Teste DEV"
TERMOS="aceitos"
ETAPA="completo"
EMAIL_CONTRATANTE="dev-contratante@frila.example"
EMAIL_PROFISSIONAL="dev-profissional@frila.example"
SECO=""

mostrar_ajuda() {
  sed -n '2,31p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

validar_ambiente_dev() {
  local ambiente="${1:-}"
  case "$ambiente" in
    dev) ;;
    prod|producao|production|frila-prod)
      falhou "ambiente '$ambiente' RECUSADO: este script opera exclusivamente no frila-dev e nunca toca Produção" ;;
    *)
      falhou "ambiente inválido '$ambiente': apenas 'dev' é aceito" ;;
  esac

  if [ -n "${FRILA_PROD_PROJECT_REF:-}" ] && [ -n "${FRILA_DEV_PROJECT_REF:-}" ] \
     && [ "${FRILA_DEV_PROJECT_REF}" = "${FRILA_PROD_PROJECT_REF}" ]; then
    falhou "FRILA_DEV_PROJECT_REF coincide com FRILA_PROD_PROJECT_REF; execução recusada por segurança"
  fi
  if [ -n "${SUPABASE_PROJECT_REF:-}" ] && [ -n "${FRILA_PROD_PROJECT_REF:-}" ] \
     && [ "${SUPABASE_PROJECT_REF}" = "${FRILA_PROD_PROJECT_REF}" ]; then
    falhou "SUPABASE_PROJECT_REF coincide com FRILA_PROD_PROJECT_REF; execução recusada por segurança"
  fi
  if [ -n "${SUPABASE_PROJECT_REF:-}" ] && [ -n "${FRILA_DEV_PROJECT_REF:-}" ] \
     && [ "${SUPABASE_PROJECT_REF}" != "${FRILA_DEV_PROJECT_REF}" ]; then
    falhou "SUPABASE_PROJECT_REF difere de FRILA_DEV_PROJECT_REF; execução recusada por segurança"
  fi
}

validar_email_simples() {
  local email="$1"
  python3 - "$email" <<'PY'
import re, sys
email = sys.argv[1].strip()
if not email or len(email) > 254 or any(c in email for c in ("'", '"', "\\", "\n", "\r", ";", " ")):
    sys.exit(1)
if not re.match(r"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$", email):
    sys.exit(1)
PY
}

validar_texto_sql_seguro() {
  local texto="$1"
  python3 - "$texto" <<'PY'
import sys
t = sys.argv[1].strip()
if len(t) < 2 or len(t) > 120 or "$$" in t or any(c in t for c in ("\x00", "\n", "\r")):
    sys.exit(1)
PY
}

validar_documento() {
  local doc="$1"
  python3 - "$doc" <<'PY'
import sys
doc = sys.argv[1].strip()
if not doc.isdigit() or len(doc) not in (11, 14):
    sys.exit(1)
if len(set(doc)) == 1:
    sys.exit(1)

def dv_mod11(base, pesos):
    soma = sum(int(d) * p for d, p in zip(base, pesos))
    resto = soma % 11
    return 0 if resto < 2 else 11 - resto

if len(doc) == 11:
    d1 = dv_mod11(doc[:9], range(10, 1, -1))
    d2 = dv_mod11(doc[:9] + str(d1), range(11, 1, -1))
    sys.exit(0 if doc[9:] == f"{d1}{d2}" else 1)
else:
    p1 = [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]
    p2 = [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]
    d1 = dv_mod11(doc[:12], p1)
    d2 = dv_mod11(doc[:12] + str(d1), p2)
    sys.exit(0 if doc[12:] == f"{d1}{d2}" else 1)
PY
}

resolver_termos_versao() {
  local termo="$1"
  case "$termo" in
    aceitos) printf '2026-11-16' ;;
    pendentes) printf '2026-09-22' ;;
    *)
      if python3 - "$termo" <<'PY'
import re, sys
sys.exit(0 if re.match(r"^\d{4}-\d{2}-\d{2}$", sys.argv[1]) else 1)
PY
      then
        printf '%s' "$termo"
      else
        return 1
      fi
      ;;
  esac
}

validar_opcoes() {
  validar_ambiente_dev "$AMBIENTE"

  case "$CONTA" in
    ambas|contratante|profissional) ;;
    *) falhou "--conta inválido: '$CONTA' (use ambas, contratante ou profissional)" ;;
  esac

  if [ -n "$TIPO" ]; then
    case "$TIPO" in
      contratante|profissional) ;;
      *) falhou "--tipo inválido: '$TIPO' (use contratante ou profissional)" ;;
    esac
    if [ "$CONTA" = "ambas" ]; then
      falhou "--tipo não pode ser usado com --conta ambas; escolha --conta contratante ou --conta profissional"
    fi
  fi

  validar_documento "$DOCUMENTO" || falhou "--documento inválido: '$DOCUMENTO' (informe CPF de 11 dígitos ou CNPJ de 14 dígitos válido, apenas dígitos)"
  validar_texto_sql_seguro "$ESTABELECIMENTO" || falhou '--estabelecimento inválido (2 a 120 caracteres, sem o delimitador SQL $$)'
  validar_email_simples "$EMAIL_CONTRATANTE" || falhou "--email-contratante inválido: '$EMAIL_CONTRATANTE'"
  validar_email_simples "$EMAIL_PROFISSIONAL" || falhou "--email-profissional inválido: '$EMAIL_PROFISSIONAL'"
  if [ "$EMAIL_CONTRATANTE" = "$EMAIL_PROFISSIONAL" ]; then
    falhou "--email-contratante e --email-profissional devem ser distintos"
  fi

  resolver_termos_versao "$TERMOS" >/dev/null || falhou "--termos inválido: '$TERMOS' (use aceitos, pendentes ou AAAA-MM-DD)"

  case "$ETAPA" in
    completo|sem_estabelecimento|sem_perfil_profissional|sem_conta) ;;
    *) falhou "--etapa inválida: '$ETAPA' (use completo, sem_estabelecimento, sem_perfil_profissional ou sem_conta)" ;;
  esac
}

escapar_sql_literal() {
  printf '%s' "$1" | sed "s/'/''/g"
}

construir_sql() {
  local termos_versao
  termos_versao="$(resolver_termos_versao "$TERMOS")"
  local est_sql doc_sql email_c_sql email_p_sql
  est_sql="$(escapar_sql_literal "$ESTABELECIMENTO")"
  doc_sql="$(escapar_sql_literal "$DOCUMENTO")"
  email_c_sql="$(escapar_sql_literal "$EMAIL_CONTRATANTE")"
  email_p_sql="$(escapar_sql_literal "$EMAIL_PROFISSIONAL")"

  local incluir_c=false incluir_p=false
  case "$CONTA" in
    ambas) incluir_c=true; incluir_p=true ;;
    contratante) incluir_c=true ;;
    profissional) incluir_p=true ;;
  esac

  local perfil_c="${TIPO:-contratante}"
  local perfil_p="${TIPO:-profissional}"

  cat <<SQL
do \$\$
declare
  v_agora timestamptz := now();
  v_uid_c uuid := 'de010000-0000-4000-8000-000000000001'::uuid;
  v_uid_p uuid := 'de010000-0000-4000-8000-000000000002'::uuid;
  v_est_id uuid := 'de010000-0000-4000-8000-000000000010'::uuid;
  v_prof_id uuid;
  v_funcao_garcom uuid;
  v_existing uuid;
begin
SQL

  if [ "$incluir_c" = true ]; then
    cat <<SQL
  select id into v_existing from auth.users where lower(email) = lower('$email_c_sql') order by created_at asc limit 1;
  if v_existing is not null then v_uid_c := v_existing; end if;

  -- phone_change e phone_change_token são campos internos do GoTrue.
  -- Novos usuários os iniciam vazios, e o upsert não os altera.
  insert into auth.users (
    instance_id, id, aud, role, email, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    is_sso_user, is_anonymous,
    confirmation_token, recovery_token, email_change,
    email_change_token_new, email_change_token_current,
    phone_change, phone_change_token, reauthentication_token
  ) values (
    '00000000-0000-0000-0000-000000000000', v_uid_c, 'authenticated', 'authenticated',
    '$email_c_sql', v_agora, '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb, v_agora, v_agora, false, false,
    '', '', '', '', '', '', '', ''
  )
  on conflict (id) do update set
    email = excluded.email,
    email_confirmed_at = coalesce(auth.users.email_confirmed_at, v_agora),
    updated_at = v_agora;

  delete from public.entrada_demonstracao where lower(email) = lower('$email_c_sql');
SQL

    if [ "$ETAPA" = "sem_conta" ]; then
      cat <<SQL
  delete from public.membro_estabelecimento where usuario_id = v_uid_c;
  delete from public.profissional where usuario_id = v_uid_c;
  delete from public.usuario where id = v_uid_c;
SQL
    else
      # demonstracao=false é proposital e restrito às 2 contas sintéticas de DEV para que
      # privado.aceitou_termos não trate termos antigos como aceitos (--termos pendentes).
      cat <<SQL
  insert into public.usuario (
    id, perfil, nome, email, nascimento,
    termos_versao, termos_aceite_em, demonstracao, estado
  ) values (
    v_uid_c, '$perfil_c'::public.perfil_conta, 'Contratante Teste DEV',
    '$email_c_sql', '1985-01-01',
    '$termos_versao', v_agora, false, 'ativa'
  )
  on conflict (id) do update set
    perfil = excluded.perfil,
    email = excluded.email,
    termos_versao = excluded.termos_versao,
    termos_aceite_em = excluded.termos_aceite_em,
    demonstracao = false,
    estado = 'ativa';
SQL

      if [ "$ETAPA" = "sem_estabelecimento" ]; then
        cat <<SQL
  delete from public.membro_estabelecimento where usuario_id = v_uid_c;
  delete from public.profissional where usuario_id = v_uid_c;
SQL
      elif [ "$perfil_c" = "contratante" ]; then
        cat <<SQL
  -- Limpa perfil profissional prévio caso a conta tenha trocado de --tipo.
  delete from public.profissional where usuario_id = v_uid_c;

  insert into public.estabelecimento (
    id, nome, documento, tipo, endereco, regiao_administrativa, ponto
  ) values (
    v_est_id, '$est_sql', '$doc_sql', 'food_service',
    'CLS 405, Asa Sul, Brasília', 'Plano Piloto',
    'POINT(-47.8880 -15.8020)'::extensions.geography
  )
  on conflict (id) do update set
    nome = excluded.nome,
    documento = excluded.documento;

  insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
  values (v_uid_c, v_est_id, 'administrador')
  on conflict (usuario_id, estabelecimento_id) do update set papel = 'administrador';
SQL
      else
        cat <<SQL
  -- Limpa vínculo de estabelecimento prévio caso a conta tenha trocado de --tipo.
  delete from public.membro_estabelecimento where usuario_id = v_uid_c;

  insert into public.profissional (usuario_id, ponto_base)
  values (v_uid_c, 'POINT(-47.8825 -15.7940)'::extensions.geography)
  on conflict (usuario_id) do nothing;
SQL
      fi
    fi
  fi

  if [ "$incluir_p" = true ]; then
    cat <<SQL
  select id into v_existing from auth.users where lower(email) = lower('$email_p_sql') order by created_at asc limit 1;
  if v_existing is not null then v_uid_p := v_existing; end if;

  -- phone_change e phone_change_token são campos internos do GoTrue.
  -- Novos usuários os iniciam vazios, e o upsert não os altera.
  insert into auth.users (
    instance_id, id, aud, role, email, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    is_sso_user, is_anonymous,
    confirmation_token, recovery_token, email_change,
    email_change_token_new, email_change_token_current,
    phone_change, phone_change_token, reauthentication_token
  ) values (
    '00000000-0000-0000-0000-000000000000', v_uid_p, 'authenticated', 'authenticated',
    '$email_p_sql', v_agora, '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb, v_agora, v_agora, false, false,
    '', '', '', '', '', '', '', ''
  )
  on conflict (id) do update set
    email = excluded.email,
    email_confirmed_at = coalesce(auth.users.email_confirmed_at, v_agora),
    updated_at = v_agora;

  delete from public.entrada_demonstracao where lower(email) = lower('$email_p_sql');
SQL

    if [ "$ETAPA" = "sem_conta" ]; then
      cat <<SQL
  delete from public.membro_estabelecimento where usuario_id = v_uid_p;
  delete from public.profissional where usuario_id = v_uid_p;
  delete from public.usuario where id = v_uid_p;
SQL
    else
      # demonstracao=false é proposital e restrito às 2 contas sintéticas de DEV para que
      # privado.aceitou_termos não trate termos antigos como aceitos (--termos pendentes).
      cat <<SQL
  insert into public.usuario (
    id, perfil, nome, email, nascimento,
    termos_versao, termos_aceite_em, demonstracao, estado
  ) values (
    v_uid_p, '$perfil_p'::public.perfil_conta, 'Profissional Teste DEV',
    '$email_p_sql', '1995-01-01',
    '$termos_versao', v_agora, false, 'ativa'
  )
  on conflict (id) do update set
    perfil = excluded.perfil,
    email = excluded.email,
    termos_versao = excluded.termos_versao,
    termos_aceite_em = excluded.termos_aceite_em,
    demonstracao = false,
    estado = 'ativa';
SQL

      if [ "$ETAPA" = "sem_perfil_profissional" ]; then
        cat <<SQL
  delete from public.profissional where usuario_id = v_uid_p;
  delete from public.membro_estabelecimento where usuario_id = v_uid_p;
SQL
      elif [ "$perfil_p" = "profissional" ]; then
        cat <<SQL
  -- Limpa vínculo de estabelecimento prévio caso a conta tenha trocado de --tipo.
  delete from public.membro_estabelecimento where usuario_id = v_uid_p;

  insert into public.profissional (usuario_id, ponto_base)
  values (v_uid_p, 'POINT(-47.8825 -15.7940)'::extensions.geography)
  on conflict (usuario_id) do nothing;

  select id into v_prof_id from public.profissional where usuario_id = v_uid_p;
  select id into v_funcao_garcom from public.funcao where nome = 'garçom';
  if v_prof_id is not null and v_funcao_garcom is not null then
    insert into public.profissional_funcao (profissional_id, funcao_id)
    values (v_prof_id, v_funcao_garcom)
    on conflict do nothing;
  end if;
SQL
      else
        cat <<SQL
  -- Limpa perfil profissional prévio caso a conta tenha trocado de --tipo.
  delete from public.profissional where usuario_id = v_uid_p;
SQL
      fi
    fi
  fi

  printf 'end $$;\n'
}

formatar_erro_api() {
  local status="$1"
  if [ -n "$status" ] && [ "$status" != "000" ]; then
    printf 'falha ao aplicar contas de teste no frila-dev (HTTP %s); consulte o painel/log do Supabase\n' "$status"
  else
    printf 'falha ao aplicar contas de teste no frila-dev (falha de conexao); consulte o painel/log do Supabase\n'
  fi
}

executar_query_dev() {
  local query="$1"
  local ref="${FRILA_DEV_PROJECT_REF:-<project-ref-dev>}"
  local api_url="${SUPABASE_API_URL:-https://api.supabase.com/v1}"

  validar_ambiente_dev "$AMBIENTE"
  echo "▸ Contas de teste só-DEV no frila-dev ($ref)"
  echo "  conta=$CONTA etapa=$ETAPA termos=$TERMOS documento=$DOCUMENTO"

  if [ -n "$SECO" ]; then
    echo "  [seco] POST $api_url/projects/$ref/database/query"
    printf '%s\n' "$query"
    return 0
  fi

  [ -n "${FRILA_DEV_PROJECT_REF:-}" ] || falhou "falta FRILA_DEV_PROJECT_REF no ambiente/.env"
  [ -n "${SUPABASE_ACCESS_TOKEN:-}" ] || falhou "falta SUPABASE_ACCESS_TOKEN no ambiente/.env"

  local payload resp status
  payload=$(python3 -c 'import json,sys; print(json.dumps({"query": sys.stdin.read()}))' <<< "$query")
  resp=$( ( set +x
    curl -sS -w "\n%{http_code}" -X POST \
      -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" \
      -H 'Content-Type: application/json' \
      -d "$payload" \
      "$api_url/projects/$ref/database/query" 2>/dev/null || printf '\n000'
  ) )
  status=$(printf '%s\n' "$resp" | tail -n1)
  if [ "$status" != "200" ] && [ "$status" != "201" ]; then
    falhou "$(formatar_erro_api "$status")"
  fi
  ok "contas de teste DEV atualizadas no frila-dev (porta entrar-demonstracao)"
}

main() {
  # shellcheck disable=SC1091
  [ -f .env ] && { set -a; source .env; set +a; }

  if [ $# -gt 0 ] && [[ "$1" != -* ]]; then
    AMBIENTE="$1"
    shift
  fi

  while [ $# -gt 0 ]; do
    case "$1" in
      --conta) CONTA="${2:-}"; shift 2 ;;
      --tipo) TIPO="${2:-}"; shift 2 ;;
      --documento) DOCUMENTO="${2:-}"; shift 2 ;;
      --estabelecimento) ESTABELECIMENTO="${2:-}"; shift 2 ;;
      --termos) TERMOS="${2:-}"; shift 2 ;;
      --etapa) ETAPA="${2:-}"; shift 2 ;;
      --email-contratante) EMAIL_CONTRATANTE="${2:-}"; shift 2 ;;
      --email-profissional) EMAIL_PROFISSIONAL="${2:-}"; shift 2 ;;
      --seco) SECO=1; shift ;;
      -h|--ajuda) mostrar_ajuda; exit 0 ;;
      *) echo "opção desconhecida: $1" >&2; exit 2 ;;
    esac
  done

  validar_opcoes
  local sql
  sql="$(construir_sql)"
  executar_query_dev "$sql"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
