#!/usr/bin/env bash
# Corrida da denúncia urgente (20261224261000, contrato 0.2.139): seis pessoas denunciam o mesmo conteúdo ao mesmo tempo, em seis
# conexões. O pgTAP roda numa sessão só e não vê uma transação esperar pela outra.
#
# Em cada rodada, uma vez com a foto da casa (com midia_id) e outra com o texto da vaga:
#   1. as seis respostas dizem que o conteúdo saiu do ar;
#   2. fica um registro só em privado.conteudo_escondido;
#   3. a devolução põe o conteúdo de volta.
#
# Liga a chave no banco LOCAL e a deixa como estava no fim, com tudo o que criou apagado.
#
# Uso: ./scripts/corrida-denuncia-urgente.sh        RODADAS=4 ./scripts/corrida-denuncia-urgente.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

DB=${DB_CONTAINER:-supabase_db_frila-backend}
RODADAS=${RODADAS:-10}
PESSOAS=6
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

TMP=$(mktemp -d)
falha=0
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }

RUN=$(( (RANDOM % 90000) + 10000 ))   # marca desta execução: reexecutar não colide com a anterior
id() { printf 'de%06d-0000-4000-8000-%012d' "$RUN" "$1"; }
DONO=$(id 1) CASA=$(id 2) VAGA=$(id 3) FOTO=$(id 4)   # quem denuncia: id 11 a 16

chave_antes=$(psql -c "select ligada from privado.denuncia_urgente_chave" </dev/null) || { echo "sem banco local em $DB" >&2; exit 1; }

limpar() {
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; sobraram dados da marca $RUN" >&2
begin;
set local session_replication_role = 'replica';
create temp table denuncias on commit drop as select id from public.ocorrencia where estabelecimento_id = '$CASA';
delete from privado.denuncia_detalhe where ocorrencia_id in (select id from denuncias);
delete from privado.conteudo_escondido where referencia in ('$FOTO', '$VAGA');
delete from privado.texto_da_vaga_ocultado where vaga_id = '$VAGA';
delete from pgmq.q_email where message ->> 'ocorrencia_id' in (select id::text from denuncias);
create temp table avisos on commit drop as
  select 'denuncias_urgentes_em_volume' as codigo union all select 'denuncia_urgente_' || left(id::text, 8) from denuncias;
delete from pgmq.q_email where message ->> 'codigo' in (select codigo from avisos);
delete from privado.alerta_emitido where codigo in (select codigo from avisos);
delete from pgmq.q_moderacao_midia where message ->> 'midia_id' = '$FOTO';
delete from public.ocorrencia where id in (select id from denuncias);
delete from privado.midia where id = '$FOTO';
delete from public.vaga where id = '$VAGA';
delete from public.membro_estabelecimento where estabelecimento_id = '$CASA';
delete from public.estabelecimento where id = '$CASA';
delete from public.usuario where id::text like 'de$(printf %06d "$RUN")-%';
update privado.denuncia_urgente_chave set ligada = '${chave_antes:-f}';
commit;
SQL
  rm -rf "$TMP"
}
trap limpar EXIT

psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 1; }
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select ('de$(printf %06d "$RUN")-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta,
       'Pessoa Sintética', 'corrida-denuncia-$RUN-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 11, 12, 13, 14, 15, 16]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values ('$CASA', 'Casa da corrida', '979000000$RUN', 'food_service', 'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values ('$DONO', '$CASA', 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select '$VAGA', '$CASA', f.id, now() + interval '2 days', now() + interval '2 days 5 hours', 'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1,
       false, false, false, 'Recebe Sintético', 'Traje sintético', 'Observação sintética', 'urgencia', gen_random_uuid(), '$DONO', now(), 'cancelada'
  from public.funcao f where f.nome = 'garçom';
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values ('$FOTO', '$DONO', '$CASA', 'estabelecimento', 'foto_perfil', 'perfil/corrida-$RUN.jpg', 'image/jpeg', 1000, 'aprovada');
update privado.denuncia_urgente_chave set ligada = true;
SQL

no_ar() { psql -c "select (select estado = 'aprovada' from privado.midia where id = '$FOTO') and (select responsavel_local = 'Recebe Sintético' from public.vaga where id = '$VAGA')" </dev/null; }

total=0
for rodada in $(seq 1 "$RODADAS"); do
  for alvo in "conteudo => 'foto_perfil', midia_id => '$FOTO'" "conteudo => 'texto_vaga', vaga_id => '$VAGA'"; do
    nome="rodada $rodada, $(cut -d"'" -f2 <<<"$alvo")"
    for n in $(seq 1 $PESSOAS); do
      psql > "$TMP/$n" 2>&1 <<SQL &
select set_config('request.jwt.claims', '{"sub":"$(id $((10 + n)))","role":"authenticated"}', false) is null;
set role authenticated;
select 'oculto:' || (public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => '$CASA', motivo => 'violencia_mulher', relato => 'Relato sintético',
                                      chave => gen_random_uuid(), $alvo) ->> 'conteudo_oculto');
SQL
    done
    wait
    certas=$(cat "$TMP"/* | grep -c '^oculto:true$')
    total=$((total + PESSOAS))
    [ "$certas" = "$PESSOAS" ] || { falhou "$nome: $certas de $PESSOAS disseram que saiu do ar"; grep -hE 'WARNING|ERROR' "$TMP"/* | sort | uniq -c >&2; }
    registros=$(psql -c "select count(*) from privado.conteudo_escondido where referencia in ('$FOTO', '$VAGA') and devolvido_em is null" </dev/null)
    [ "$registros" = 1 ] || falhou "$nome: $registros registros abertos, esperava 1"
    psql -c "select privado.devolver_conteudo(id) from privado.conteudo_escondido where referencia in ('$FOTO', '$VAGA') and devolvido_em is null" </dev/null >/dev/null
    [ "$(no_ar)" = t ] || { falhou "$nome: a devolução não pôs o conteúdo no ar"; exit 1; }
  done
done

[ "$falha" = 0 ] && echo "✓ denúncia urgente: $total denúncias em $PESSOAS conexões, todas tiraram o conteúdo do ar, um registro por conteúdo"
exit "$falha"
