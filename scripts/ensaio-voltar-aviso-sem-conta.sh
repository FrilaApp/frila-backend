#!/usr/bin/env bash
# Ensaio da volta da 20261225360000 com um aviso sem conta já recebido (ocorrência sem autor), e do religar depois de uma volta feita
# antes do primeiro aviso. Tudo em transações DESFEITAS: o banco sai como entrou. Só dados sintéticos.
#
# Uso: ./scripts/ensaio-voltar-aviso-sem-conta.sh <container_do_banco> <banco>
# Exemplo (banco de apoio local): ./scripts/ensaio-voltar-aviso-sem-conta.sh supabase_db_frila-backend aviso
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

C="${1:?informe o container do Postgres}"
DB="${2:?informe o banco (com todas as migrações aplicadas)}"
VOLTA="supabase/operacao/voltar-aviso-sem-conta.sql"
RELIGAR="supabase/operacao/religar-aviso-sem-conta.sql"

# Um BEGIN ou COMMIT solto no roteiro sairia da transação do ensaio e gravaria no banco.
if grep -inE '^[[:space:]]*(begin|commit|rollback)([[:space:]]+(transaction|work))?[[:space:]]*;' "$VOLTA" "$RELIGAR"; then
  echo "✗ há comando de transação no roteiro. Nada foi rodado."
  exit 1
fi

{
  echo 'begin;'
  cat <<'SQL'
select 'aviso recebido: ' || (privado.notificar_conteudo(jsonb_build_object(
  'nome', 'Ensaio Da Volta', 'email', 'volta@ensaio.invalid', 'papel', 'vitima', 'motivo', 'conteudo_intimo', 'conteudo', 'nao_sei',
  'relato', 'Relato sintético do ensaio da volta', 'chave', gen_random_uuid())) ->> 'status');
create temp table antes as select count(*) as n from public.ocorrencia where autor_id is null;
SQL
  cat "$VOLTA"
  cat <<'SQL'
do $prova$
begin
  if (select count(*) from public.ocorrencia where autor_id is null) is distinct from (select n from antes) then
    raise exception 'a volta apagou aviso';
  end if;
  if has_function_privilege('service_role', 'privado.notificar_conteudo(jsonb,text)', 'execute') then
    raise exception 'a porta ficou aberta';
  end if;
  if (select a.attnotnull from pg_attribute a where a.attrelid = 'public.ocorrencia'::regclass and a.attname = 'autor_id') then
    raise exception 'a coluna voltou a ser obrigatória com aviso sem autor';
  end if;
  if not exists (select 1 from privado.moderacao_pendente() m join privado.aviso_sem_conta a on a.ocorrencia_id = m.ocorrencia_id
                  where a.email = 'volta@ensaio.invalid') then
    raise exception 'o aviso recebido saiu da fila';
  end if;
end $prova$;
select 'volta ensaiada: porta fechada, aviso guardado e na fila, coluna como estava';
SQL
  echo 'rollback;'
} | docker exec -i "$C" psql -X -q -At -U postgres -d "$DB" -v ON_ERROR_STOP=1 || exit 1

# A volta antes do primeiro aviso devolve a coluna a obrigatória: o religar tem de desfazer isso, e o aviso tem de entrar.
if [ "$(docker exec -i "$C" psql -X -q -At -U postgres -d "$DB" -c 'select count(*) from public.ocorrencia where autor_id is null')" != "0" ]; then
  echo "- religar não ensaiado: este banco já tem aviso sem conta"
  exit 0
fi
{
  echo 'begin;'
  cat "$VOLTA"
  cat <<'SQL'
do $prova$
begin
  if not (select a.attnotnull from pg_attribute a where a.attrelid = 'public.ocorrencia'::regclass and a.attname = 'autor_id') then
    raise exception 'sem aviso, a volta devia repor o NOT NULL';
  end if;
end $prova$;
SQL
  cat "$RELIGAR"
  cat "$RELIGAR"
  cat <<'SQL'
select 'aviso depois de religar: ' || (privado.notificar_conteudo(jsonb_build_object(
  'nome', 'Ensaio Do Religar', 'email', 'religar@ensaio.invalid', 'papel', 'vitima', 'motivo', 'conteudo_intimo', 'conteudo', 'nao_sei',
  'relato', 'Relato sintético do ensaio do religar', 'chave', gen_random_uuid())) ->> 'status');
do $prova$
begin
  if not has_function_privilege('service_role', 'privado.notificar_conteudo(jsonb,text)', 'execute') then
    raise exception 'a porta continuou fechada';
  end if;
  if not exists (select 1 from pg_constraint c where c.conname = 'ocorrencia_sem_autor_so_em_denuncia' and c.convalidated) then
    raise exception 'a regra da coluna não voltou';
  end if;
end $prova$;
-- E a volta de novo, agora com o aviso gravado.
SQL
  cat "$VOLTA"
  echo "select 'religar ensaiado: coluna e regra de volta, porta aberta, aviso gravado';"
  echo 'rollback;'
} | docker exec -i "$C" psql -X -q -At -U postgres -d "$DB" -v ON_ERROR_STOP=1
