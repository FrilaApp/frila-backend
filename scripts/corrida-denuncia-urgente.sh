#!/usr/bin/env bash
# Corridas da denúncia urgente (20261224261000, contrato 0.2.139). O pgTAP roda numa sessão só e não vê uma transação esperar pela
# outra.
#
# A. Denunciar × denunciar: PESSOAS conexões denunciam o mesmo conteúdo ao mesmo tempo. Em cada rodada, uma vez com a foto da casa
#    (com midia_id) e outra com o texto da vaga:
#   1. as seis respostas dizem que o conteúdo saiu do ar;
#   2. fica um registro só em privado.conteudo_escondido;
#   3. a devolução põe o conteúdo de volta.
# B. Denunciar × devolver: duas conexões, por SEGUNDOS, com a foto, o texto da vaga e os textos de um perfil. Uma só denuncia, a outra
#    só devolve. Nenhuma pode cair em impasse, toda denúncia diz que o conteúdo saiu do ar, e no fim ele volta idêntico.
#
# Liga a chave no banco LOCAL e a deixa como estava no fim, com tudo o que criou apagado.
#
# Uso: ./scripts/corrida-denuncia-urgente.sh        PESSOAS=2 RODADAS=4 SEGUNDOS=5 ./scripts/corrida-denuncia-urgente.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

DB=${DB_CONTAINER:-supabase_db_frila-backend}
RODADAS=${RODADAS:-10}
PESSOAS=${PESSOAS:-6}      # de 2 a 6
SEGUNDOS=${SEGUNDOS:-5}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

TMP=$(mktemp -d)
falha=0
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }

RUN=$(( (RANDOM % 90000) + 10000 ))   # marca desta execução: reexecutar não colide com a anterior
id() { printf 'de%06d-0000-4000-8000-%012d' "$RUN" "$1"; }
DONO=$(id 1) CASA=$(id 2) VAGA=$(id 3) FOTO=$(id 4) PERFIL=$(id 5)   # quem denuncia: id 11 a 16; o perfil é de 16
CONTEUDOS="'$FOTO', '$VAGA', '$PERFIL'"

chave_antes=$(psql -c "select ligada from privado.denuncia_urgente_chave" </dev/null) || { echo "sem banco local em $DB" >&2; exit 1; }

limpar() {
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; sobraram dados da marca $RUN" >&2
begin;
set local session_replication_role = 'replica';
create temp table denuncias on commit drop as select id from public.ocorrencia where estabelecimento_id = '$CASA' or usuario_id = '$(id 16)';
delete from privado.denuncia_detalhe where ocorrencia_id in (select id from denuncias);
delete from privado.conteudo_escondido where referencia in ($CONTEUDOS);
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
delete from public.profissional_servico where profissional_id = '$PERFIL';
delete from public.profissional_funcao where profissional_id = '$PERFIL';
delete from public.profissional where id = '$PERFIL';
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
insert into public.profissional (id, usuario_id, ponto_base, apresentacao, onde_trabalhei, cursos)
values ('$PERFIL', '$(id 16)', 'POINT(-47.8822 -15.7852)', 'Sobre mim sintético', 'Lugares sintéticos', array['Curso um', 'Curso dois']);
insert into public.profissional_funcao (profissional_id, funcao_id) select '$PERFIL', f.id from public.funcao f where f.nome = 'garçom';
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, descricao_pacote, inclui)
select '$PERFIL', f.id, 'pacote', 20000, 'Pacote sintético', 'Inclui sintético' from public.funcao f where f.nome = 'garçom';
update privado.denuncia_urgente_chave set ligada = true;
SQL

# Tudo o que os leitores veriam dos três conteúdos.
retrato() {
  psql -c "select (select estado from privado.midia where id = '$FOTO'), (select row(responsavel_local, traje, observacoes) from public.vaga where id = '$VAGA'),
                  (select row(apresentacao, onde_trabalhei, cursos) from public.profissional where id = '$PERFIL'),
                  (select row(descricao_pacote, inclui) from public.profissional_servico where profissional_id = '$PERFIL')" </dev/null
}
devolver_tudo() { psql -c "select privado.devolver_conteudo(id) from privado.conteudo_escondido where referencia in ($CONTEUDOS) and devolvido_em is null" </dev/null >/dev/null; }
partida=$(retrato)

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
    registros=$(psql -c "select count(*) from privado.conteudo_escondido where referencia in ($CONTEUDOS) and devolvido_em is null" </dev/null)
    [ "$registros" = 1 ] || falhou "$nome: $registros registros abertos, esperava 1"
    devolver_tudo
    [ "$(retrato)" = "$partida" ] || { falhou "$nome: a devolução não pôs o conteúdo no ar"; exit 1; }
  done
done

# B. Cada lado repete o seu gesto, uma transação por vez, e conta o que deu certo e o que caiu.
# lado <arquivo> <papel do banco> <sql que devolve verdadeiro quando deu certo>
lado() {
  psql > "$1" 2>&1 <<SQL
set client_min_messages = error;
select set_config('request.jwt.claims', '{"sub":"$(id 11)","role":"authenticated"}', false) is null;
set role $2;
do \$\$
declare v_fim timestamptz := clock_timestamp() + interval '$SEGUNDOS seconds'; v_certo boolean; v_certas int := 0; v_erradas int := 0; v_erro text := '';
begin
  while clock_timestamp() < v_fim loop
    begin
      v_certo := ($3);
    exception when others then
      v_certo := false; v_erro := sqlstate;
    end;
    commit;
    if v_certo then v_certas := v_certas + 1; elsif v_certo = false then v_erradas := v_erradas + 1; end if;
  end loop;
  perform set_config('corrida.conta', v_certas || ' ' || v_erradas || ' ' || v_erro, false);
end \$\$;
select 'conta: ' || current_setting('corrida.conta');
SQL
}
disputa=""
for alvo in "'estabelecimento', '$CASA', conteudo => 'foto_perfil', midia_id => '$FOTO'" "'estabelecimento', '$CASA', conteudo => 'texto_vaga', vaga_id => '$VAGA'" \
            "'profissional', '$PERFIL', conteudo => 'texto_perfil'"; do
  nome="denunciar × devolver, $(sed "s/.*conteudo => '\([a-z_]*\)'.*/\1/" <<<"$alvo")"
  lado "$TMP/denunciar" authenticated "public.denunciar($alvo, motivo => 'violencia_mulher', relato => 'Relato sintético', chave => gen_random_uuid()) ->> 'conteudo_oculto' = 'true'" &
  # Nulo quando não há nada a devolver: não conta.
  lado "$TMP/devolver" postgres "select privado.devolver_conteudo(e.id) from privado.conteudo_escondido e where e.referencia in ($CONTEUDOS) and e.devolvido_em is null limit 1" &
  wait
  read -r _ certas erradas erro < <(grep '^conta: ' "$TMP/denunciar" || echo "conta: 0 0 sem_resposta")
  read -r _ voltas presas erro_volta < <(grep '^conta: ' "$TMP/devolver" || echo "conta: 0 0 sem_resposta")
  [ "$certas" -gt 0 ] && [ "$voltas" -gt 0 ] || { falhou "$nome: a disputa não aconteceu ($certas denúncias, $voltas devoluções)"; cat "$TMP/denunciar" "$TMP/devolver" >&2; }
  [ "$erradas" = 0 ] || falhou "$nome: $erradas de $((certas + erradas)) denúncias não tiraram o conteúdo do ar ${erro:-}"
  [ "$presas" = 0 ] || falhou "$nome: $presas de $((voltas + presas)) devoluções caíram ${erro_volta:-}"
  devolver_tudo
  [ "$(retrato)" = "$partida" ] || falhou "$nome: o conteúdo não voltou idêntico: $(retrato)"
  disputa+="; ${nome##*, }: $certas denúncias × $voltas devoluções"
done

[ "$falha" = 0 ] && echo "✓ denunciar × devolver, sem impasse e sem perda${disputa}"
[ "$falha" = 0 ] && echo "✓ denúncia urgente: $total denúncias em $PESSOAS conexões, todas tiraram o conteúdo do ar, um registro por conteúdo"
exit "$falha"
