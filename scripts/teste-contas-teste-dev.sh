#!/usr/bin/env bash
# Testes automatizados offline para scripts/contas-teste-dev.sh:
# - Prova recusa explícita de Prod (ambiente prod/producao/production/frila-prod e
#   FRILA_DEV_PROJECT_REF == FRILA_PROD_PROJECT_REF, inclusive em --seco e mesmo com EU_SEI_QUE_E_PRODUCAO=1);
# - Prova validação de entradas (--documento CPF/CNPJ, --termos, --etapa, --conta, --tipo, emails);
# - Prova geração idempotente do SQL e modo --seco sem chamadas de rede nem vazamento de segredos.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# A rede fica bloqueada mesmo se uma regressão chegar à chamada curl.
pasta_offline=$(mktemp -d)
trap 'rm -r -- "$pasta_offline"' EXIT
export CONTAS_TESTE_DEV_ENV_FILE=/dev/null SUPABASE_API_URL=http://127.0.0.1:1
export CONTAS_TESTE_DEV_REDE="$pasta_offline/rede"
export PATH="$pasta_offline:$PATH"
unset FRILA_DEV_PROJECT_REF FRILA_PROD_PROJECT_REF SUPABASE_PROJECT_REF SUPABASE_ACCESS_TOKEN
cat > "$pasta_offline/curl" <<'SH'
#!/usr/bin/env bash
touch "$CONTAS_TESTE_DEV_REDE"
exit 1
SH
chmod +x "$pasta_offline/curl"

falhas=0
passou=0

rodar_espera_falha() {
  local nome="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "  ✗ $nome: deveria ter recusado e aceitou"
    falhas=$((falhas + 1))
  else
    echo "  ✓ $nome: recusado"
    passou=$((passou + 1))
  fi
}

rodar_espera_ok() {
  local nome="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "  ✓ $nome: aceito"
    passou=$((passou + 1))
  else
    echo "  ✗ $nome: deveria ter aceitado e recusou"
    falhas=$((falhas + 1))
  fi
}

echo "▸ Testes de recusa de Produção e validação — contas-teste-dev.sh"

# 1. Recusa explícita de Produção (sem exceção nem flag de override)
rodar_espera_falha "recusa ambiente prod" bash scripts/contas-teste-dev.sh prod --seco
rodar_espera_falha "recusa ambiente prod mesmo com EU_SEI_QUE_E_PRODUCAO=1" \
  env EU_SEI_QUE_E_PRODUCAO=1 bash scripts/contas-teste-dev.sh prod --seco
rodar_espera_falha "recusa ambiente producao" bash scripts/contas-teste-dev.sh producao --seco
rodar_espera_falha "recusa ambiente production" bash scripts/contas-teste-dev.sh production --seco
rodar_espera_falha "recusa ambiente frila-prod" bash scripts/contas-teste-dev.sh frila-prod --seco
rodar_espera_falha "recusa ambiente local" bash scripts/contas-teste-dev.sh local --seco
rodar_espera_falha "recusa quando FRILA_DEV_PROJECT_REF == FRILA_PROD_PROJECT_REF" \
  env FRILA_DEV_PROJECT_REF=ref-igual FRILA_PROD_PROJECT_REF=ref-igual bash scripts/contas-teste-dev.sh dev --seco
rodar_espera_falha "recusa quando SUPABASE_PROJECT_REF == FRILA_PROD_PROJECT_REF" \
  env SUPABASE_PROJECT_REF=ref-prod FRILA_DEV_PROJECT_REF=ref-dev FRILA_PROD_PROJECT_REF=ref-prod bash scripts/contas-teste-dev.sh dev --seco
rodar_espera_falha "recusa quando SUPABASE_PROJECT_REF != FRILA_DEV_PROJECT_REF" \
  env SUPABASE_PROJECT_REF=outro-ref FRILA_DEV_PROJECT_REF=ref-dev bash scripts/contas-teste-dev.sh dev --seco

# 2. Validação de entradas (--documento CPF/CNPJ, --termos, --etapa, --conta, --tipo, e-mails)
rodar_espera_falha "recusa CPF com dígito verificador inválido" bash scripts/contas-teste-dev.sh dev --documento 90000000176 --seco
rodar_espera_falha "recusa CPF repetido" bash scripts/contas-teste-dev.sh dev --documento 11111111111 --seco
rodar_espera_falha "recusa documento não numérico" bash scripts/contas-teste-dev.sh dev --documento 900.000.001-75 --seco
rodar_espera_falha "recusa CNPJ inválido" bash scripts/contas-teste-dev.sh dev --documento 11222333000180 --seco
rodar_espera_falha "recusa --termos inválido" bash scripts/contas-teste-dev.sh dev --termos invalido --seco
rodar_espera_falha "recusa --etapa inválida" bash scripts/contas-teste-dev.sh dev --etapa desconhecida --seco
rodar_espera_falha "recusa --conta inválida" bash scripts/contas-teste-dev.sh dev --conta outra --seco
rodar_espera_falha "recusa --tipo com --conta ambas" bash scripts/contas-teste-dev.sh dev --conta ambas --tipo contratante --seco
rodar_espera_falha "recusa e-mails iguais" bash scripts/contas-teste-dev.sh dev --email-contratante a@frila.example --email-profissional a@frila.example --seco
rodar_espera_falha "recusa e-mail com aspas" bash scripts/contas-teste-dev.sh dev --email-contratante "a'b@frila.example" --seco
rodar_espera_falha "recusa e-mail malformado sem aspas" bash scripts/contas-teste-dev.sh dev --email-contratante invalido-sem-arroba --seco
rodar_espera_falha "recusa --estabelecimento curto demais" bash scripts/contas-teste-dev.sh dev --estabelecimento "x" --seco

rodar_espera_falha "recusa domínio público no e-mail de contratante" \
  bash scripts/contas-teste-dev.sh dev --email-contratante operador@example.com --seco
rodar_espera_falha "recusa domínio público no e-mail de profissional" \
  bash scripts/contas-teste-dev.sh dev --email-profissional operador@example.com --seco
rodar_espera_falha "recusa e-mails que só diferem em caixa" \
  bash scripts/contas-teste-dev.sh dev --email-contratante a@frila.example --email-profissional A@FRILA.EXAMPLE --seco
rodar_espera_ok "aceita domínios reservados invalid e test" \
  bash scripts/contas-teste-dev.sh dev --email-contratante a@frila.invalid --email-profissional a@frila.test --seco
rodar_espera_falha "recusa LF na borda do nome" \
  bash scripts/contas-teste-dev.sh dev --estabelecimento $'Casa de teste\n' --seco
rodar_espera_falha "recusa CR na borda do nome" \
  bash scripts/contas-teste-dev.sh dev --estabelecimento $'\rCasa de teste' --seco
rodar_espera_falha "recusa LF ao final da data" \
  bash scripts/contas-teste-dev.sh dev --termos $'2026-11-16\n' --seco
for opcao in conta tipo documento estabelecimento termos etapa email-contratante email-profissional; do
  rodar_espera_falha "recusa --$opcao sem argumento" bash scripts/contas-teste-dev.sh dev "--$opcao"
done
rodar_espera_falha "recusa consumir --seco como argumento" bash scripts/contas-teste-dev.sh dev --conta --seco

# 3. Entradas válidas e modo --seco
rodar_espera_ok "aceita dev --seco padrão (CPF fictício 90000000175)" \
  env FRILA_DEV_PROJECT_REF=ref-dev-teste FRILA_PROD_PROJECT_REF=ref-prod-teste bash scripts/contas-teste-dev.sh dev --seco
rodar_espera_ok "aceita CNPJ válido (11222333000181)" \
  env FRILA_DEV_PROJECT_REF=ref-dev-teste bash scripts/contas-teste-dev.sh dev --conta contratante --documento 11222333000181 --seco
rodar_espera_ok "aceita --termos pendentes" \
  bash scripts/contas-teste-dev.sh dev --termos pendentes --seco
rodar_espera_ok "aceita --etapa sem_estabelecimento" \
  bash scripts/contas-teste-dev.sh dev --conta contratante --etapa sem_estabelecimento --seco
rodar_espera_ok "aceita --etapa sem_perfil_profissional" \
  bash scripts/contas-teste-dev.sh dev --conta profissional --etapa sem_perfil_profissional --seco
rodar_espera_ok "aceita --etapa sem_conta" \
  bash scripts/contas-teste-dev.sh dev --conta contratante --etapa sem_conta --seco

# 4. Verifica que SQL gerado em --seco contém as marcas esperadas e nenhum segredo
saida_seco=$(FRILA_DEV_PROJECT_REF=ref-dev-teste FRILA_PROD_PROJECT_REF=ref-prod-teste \
  bash scripts/contas-teste-dev.sh dev --conta contratante --termos pendentes --etapa sem_estabelecimento --seco)

if grep -Fq "projects/ref-dev-teste/database/query" <<< "$saida_seco" \
   && grep -Fq "delete from public.entrada_demonstracao" <<< "$saida_seco" \
   && ! grep -Fq "privado.entrada_demonstracao" <<< "$saida_seco" \
   && grep -Fq "'2026-09-22'" <<< "$saida_seco" \
   && grep -Fq "delete from public.membro_estabelecimento" <<< "$saida_seco" \
   && ! grep -Fq "ref-prod-teste" <<< "$saida_seco"; then
  echo "  ✓ saída --seco aponta somente para ref-dev-teste com public.entrada_demonstracao e SQL esperado"
  passou=$((passou + 1))
else
  echo "  ✗ saída --seco inesperada"
  falhas=$((falhas + 1))
fi

verificar_troca() {
  local conta="$1" perfil="$2" vinculo="$3" saida
  saida=$(bash scripts/contas-teste-dev.sh dev --conta "$conta" --tipo "$perfil" --seco) || return 1
  grep -Fq "perfil <> '$perfil'" <<< "$saida" \
    && grep -Fq 'contas_teste_dev_perfil_com_historico' <<< "$saida" \
    && grep -Fq 'delete from public.usuario where id = v_uid;' <<< "$saida" \
    && grep -Fq "insert into public.$vinculo (" <<< "$saida" \
    && grep -Fq 'anonimizado_em = null' <<< "$saida" \
    && ! grep -Fq 'perfil = excluded.perfil' <<< "$saida"
}
rodar_espera_ok "recria como profissional com função de garçom" \
  verificar_troca contratante profissional profissional_funcao
rodar_espera_ok "recria como contratante com vínculo de estabelecimento" \
  verificar_troca profissional contratante membro_estabelecimento

verificar_excecao_do_aceite() {
  local saida
  saida=$(bash scripts/contas-teste-dev.sh dev --conta contratante --etapa sem_conta --seco) || return 1
  grep -Fq 'c.conrelid <> all (array_remove(array[' <<< "$saida" \
    && grep -Fq "to_regclass('privado.termos_aceite')" <<< "$saida" \
    && grep -Fq '], null))' <<< "$saida"
}
rodar_espera_ok "exclui da guarda o aceite automático dos termos da conta sintética" verificar_excecao_do_aceite

# A saída das duas contas deve usar o cadastro sem telefone da 0.2.123 e do #718.
saida_ambas=$(bash scripts/contas-teste-dev.sh dev --seco)
verificar_sql_sem_telefone() {
  local saida="$1"
  [ "$(grep -Fc 'insert into public.usuario (' <<< "$saida")" -eq 2 ] \
    && ! grep -Eiq '(^|[^[:alnum:]_])telefone([^[:alnum:]_]|$)' <<< "$saida" \
    && grep -Fxq 'do $$' <<< "$saida" \
    && grep -Fxq 'end $$;' <<< "$saida"
}
rodar_espera_ok "gera os dois INSERTs sem telefone e delimita o bloco DO" verificar_sql_sem_telefone "$saida_ambas"
rodar_espera_falha 'recusa delimitador $$ no nome do estabelecimento' \
  bash scripts/contas-teste-dev.sh dev --estabelecimento 'Casa $$' --seco

# Verifica a causa do bloqueio e garante que nenhuma chamada chegou ao curl.
recusa_com_mensagem() {
  local mensagem="$1" saida
  shift
  if saida=$("$@" 2>&1); then return 1; fi
  grep -Fq "$mensagem" <<< "$saida"
}
rodar_espera_ok "exige FRILA_DEV_PROJECT_REF fora de --seco" \
  recusa_com_mensagem "falta FRILA_DEV_PROJECT_REF" bash scripts/contas-teste-dev.sh dev
rodar_espera_ok "exige FRILA_PROD_PROJECT_REF fora de --seco" \
  recusa_com_mensagem "falta FRILA_PROD_PROJECT_REF" \
  env FRILA_DEV_PROJECT_REF=ref-dev-teste bash scripts/contas-teste-dev.sh dev
rodar_espera_ok "exige SUPABASE_ACCESS_TOKEN com refs distintos" \
  recusa_com_mensagem "falta SUPABASE_ACCESS_TOKEN" \
  env FRILA_DEV_PROJECT_REF=ref-dev-teste FRILA_PROD_PROJECT_REF=ref-prod-teste bash scripts/contas-teste-dev.sh dev

mkdir "$pasta_offline/scripts"
cp scripts/contas-teste-dev.sh "$pasta_offline/scripts/"
cat > "$pasta_offline/.env" <<'SH'
FRILA_DEV_PROJECT_REF=ref-dev-do-arquivo
FRILA_PROD_PROJECT_REF=ref-prod-do-arquivo
SUPABASE_ACCESS_TOKEN=valor-sintetico
SH
script_copiado="$pasta_offline/scripts/contas-teste-dev.sh"
rodar_espera_ok "ignora .env mesmo quando ele define as credenciais ausentes" \
  recusa_com_mensagem "falta FRILA_DEV_PROJECT_REF" bash "$script_copiado" dev
verificar_env_selecionado() {
  local saida
  saida=$(CONTAS_TESTE_DEV_ENV_FILE=.env bash "$script_copiado" dev --seco) || return 1
  grep -Fq 'projects/ref-dev-do-arquivo/database/query' <<< "$saida"
}
rodar_espera_ok "lê o .env local quando selecionado" verificar_env_selecionado
rodar_espera_ok "nenhuma execução chegou ao curl" test ! -e "$CONTAS_TESTE_DEV_REDE"

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas falha(s), $passou passou" >&2
  exit 1
fi
echo "OK: $passou verificação(ões) passou(ram)"
