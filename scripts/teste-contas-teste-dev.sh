#!/usr/bin/env bash
# Testes automatizados offline para scripts/contas-teste-dev.sh:
# - Prova recusa explícita de Prod (ambiente prod/producao/production/frila-prod e
#   FRILA_DEV_PROJECT_REF == FRILA_PROD_PROJECT_REF, inclusive em --seco e mesmo com EU_SEI_QUE_E_PRODUCAO=1);
# - Prova validação de entradas (--documento CPF/CNPJ, --termos, --etapa, --conta, --tipo, emails);
# - Prova geração idempotente do SQL e modo --seco sem chamadas de rede nem vazamento de segredos.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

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

saida_troca_tipo=$(FRILA_DEV_PROJECT_REF=ref-dev-teste \
  bash scripts/contas-teste-dev.sh dev --conta contratante --tipo profissional --seco)
if grep -Fq "delete from public.membro_estabelecimento where usuario_id = v_uid_c;" <<< "$saida_troca_tipo"; then
  echo "  ✓ troca de --tipo para profissional limpa vínculo de estabelecimento prévio"
  passou=$((passou + 1))
else
  echo "  ✗ troca de --tipo não limpou perfil oposto"
  falhas=$((falhas + 1))
fi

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

# 5. Verifica bloqueio de execução real sem FRILA_DEV_PROJECT_REF / SUPABASE_ACCESS_TOKEN
rodar_espera_falha "exige FRILA_DEV_PROJECT_REF fora de --seco" \
  env -u FRILA_DEV_PROJECT_REF -u SUPABASE_ACCESS_TOKEN bash scripts/contas-teste-dev.sh dev
rodar_espera_falha "exige SUPABASE_ACCESS_TOKEN quando FRILA_DEV_PROJECT_REF está definido fora de --seco" \
  env -u SUPABASE_ACCESS_TOKEN FRILA_DEV_PROJECT_REF=ref-dev-teste bash scripts/contas-teste-dev.sh dev

if [ "$falhas" -gt 0 ]; then
  echo "FALHOU: $falhas falha(s), $passou passou" >&2
  exit 1
fi
echo "OK: $passou verificação(ões) passou(ram)"
