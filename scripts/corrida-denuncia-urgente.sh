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
# C. Denunciar × decidir (20261224300000): duas conexões, por SEGUNDOS, com os mesmos três conteúdos. Nenhuma cai em impasse, nenhuma
#    denúncia se encerra sem ter sido lida por quem decidiu, e cada uma tem um pedido de e-mail só.
# D. Decidir × decidir: duas pessoas da equipe decidem o contrário ao mesmo tempo, com o conteúdo escondido e com ele no ar. Vale uma.
# E. Separar × ocultar: uma pessoa separa a denúncia comum de um turno enquanto outra oculta o texto daquela vaga. Ocultar tira o texto e
#    não encerra denúncia nenhuma: o caso separado segue aberto e separado.
# F. 1ª denúncia × outra foto entrando no ar (20261224310000): duas conexões, por SEGUNDOS. Uma denuncia por motivo comum a foto da casa que
#    está no ar, a outra põe uma foto nova no lugar, pelas mesmas funções da Edge Function moderar-midia: confere a foto e, noutra
#    transação, publica. Enquanto a escondida espera a decisão, a nova não entra, e a equipe a devolve para a disputa seguir. Nenhuma cai
#    em impasse, a foto escondida não volta sozinha, e a casa nunca fica com duas.
# G. O limite do dia: a mesma conta denuncia dez fotos por motivo comum em duas conexões. Saem do ar cinco, nem mais nem menos.
# H. A mesma conta e a mesma foto em duas conexões, por SEGUNDOS: uma diz qual é a foto, a outra não. A fila da conta vem antes de gravar a
#    denúncia; depois, uma seguraria a foto e a outra a fila, e cairiam em impasse.
#
# K. Duas retiradas DIFERENTES da mesma foto, `termos` numa e `crianca` na outra, em duas sessões, nas duas ordens: a trava é da foto, e
#    não da retirada, e as duas nunca ficam juntas.
#
# Liga a chave no banco LOCAL e a deixa como estava no fim, com tudo o que criou apagado.
#
# Uso: ./scripts/corrida-denuncia-urgente.sh        PESSOAS=2 RODADAS=4 SEGUNDOS=5 ./scripts/corrida-denuncia-urgente.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

[ -n "${DB_CONTAINER:-}" ] || { echo "Diga o banco: DB_CONTAINER=<contêiner> $0" >&2; exit 2; }
DB=$DB_CONTAINER
. scripts/lib-banco-local.sh
docker_local || exit 1
travar_uso "$DB" || exit 1
RODADAS=${RODADAS:-10}
PESSOAS=${PESSOAS:-6}      # de 2 a 6
SEGUNDOS=${SEGUNDOS:-5}
psql() { docker exec -i -e PGOPTIONS="-c frila.problema_no_endereco=sim" "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

TMP=$(mktemp -d)
falha=0
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }

RUN=$(( (RANDOM % 90000) + 10000 ))   # marca desta execução: reexecutar não colide com a anterior
id() { printf 'de%06d-0000-4000-8000-%012d' "$RUN" "$1"; }
DONO=$(id 1) CASA=$(id 2) VAGA=$(id 3) FOTO=$(id 4) PERFIL=$(id 5)   # quem denuncia: id 11 a 16; o perfil é de 16
EQUIPE1=$(id 17) EQUIPE2=$(id 18) TURNO=$(id 6)
CONTEUDOS="'$FOTO', '$VAGA', '$PERFIL'"

# A chave como estava antes fica guardada fora do banco: se a execução anterior caiu sem devolvê-la, é a dela que vale.
guardada="$TRAVAS/$DB.chave_urgente"
if [ -f "$guardada" ]; then
  chave_antes=$(cat "$guardada")
  echo "▸ a execução anterior não devolveu a chave: o estado de antes ($chave_antes) é recuperado." >&2
else
  chave_antes=$(psql -c "select ligada from privado.denuncia_urgente_chave" </dev/null) || { echo "sem banco local em $DB" >&2; soltar_uso; exit 1; }
  printf '%s\n' "$chave_antes" >"$guardada"
fi

limpar() {
  psql >/dev/null <<SQL && rm -f "$guardada" || echo "  aviso: a limpeza falhou; sobraram dados da marca $RUN" >&2
begin;
set local session_replication_role = 'replica';
create temp table denuncias on commit drop as select id from public.ocorrencia where estabelecimento_id = '$CASA' or usuario_id = '$(id 16)' or (tipo = 'denuncia' and usuario_id::text like 'de$(printf %06d "$RUN")-%');
create temp table fotos on commit drop as select id from privado.midia where dono_usuario_id::text like 'de$(printf %06d "$RUN")-%';
insert into denuncias select id from public.ocorrencia where tipo = 'suporte' and autor_id in ('$EQUIPE1', '$EQUIPE2');
delete from pgmq.q_email where message ->> 'escondido_id' in (select id::text from privado.conteudo_escondido where referencia in ($CONTEUDOS) or referencia in (select id from fotos));
delete from privado.guarda_menor where ocorrencia_id in (select id from denuncias);
delete from privado.denuncia_detalhe where ocorrencia_id in (select id from denuncias);
delete from privado.conta_equipe where usuario_id in ('$EQUIPE1', '$EQUIPE2');
delete from privado.conteudo_escondido where referencia in ($CONTEUDOS) or referencia in (select id from fotos);
delete from privado.texto_da_vaga_ocultado where vaga_id = '$VAGA';
delete from pgmq.q_email where message ->> 'ocorrencia_id' in (select id::text from denuncias);
create temp table avisos on commit drop as
  select unnest(array['denuncias_urgentes_em_volume', 'denuncias_de_foto_em_volume', 'denuncias_em_massa']) as codigo union all select x || left(id::text, 8) from denuncias, unnest(array['denuncia_urgente_', 'caso_separado_']) x;
delete from pgmq.q_email where message ->> 'codigo' in (select codigo from avisos);
delete from privado.alerta_emitido where codigo in (select codigo from avisos);
delete from pgmq.q_moderacao_midia where message ->> 'midia_id' in (select id::text from fotos);
delete from public.ocorrencia where id in (select id from denuncias);
delete from privado.marca_da_proxima_retirada where referencia in ($CONTEUDOS) or referencia in (select id from fotos);
delete from privado.retirada_ligada_a_denuncia where ocorrencia_id in (select id from denuncias);
delete from privado.retirada_de_foto_sensivel where midia_id = '$FOTO' or midia_id in (select id from fotos);
delete from privado.decisao_da_foto where midia_id = '$FOTO' or midia_id in (select id from fotos);
delete from privado.foto_conferida where midia_id in (select id from fotos);
delete from privado.foto_em_espera where midia_id in (select id from fotos);
delete from privado.midia where id in (select id from fotos);
delete from public.turno where id = '$TURNO';
delete from public.posicao where id = '$TURNO';
delete from public.vaga where id = '$VAGA';
delete from public.profissional_servico where profissional_id = '$PERFIL';
delete from public.profissional_funcao where profissional_id = '$PERFIL';
delete from public.profissional where usuario_id::text like 'de$(printf %06d "$RUN")-%';
delete from public.membro_estabelecimento where estabelecimento_id = '$CASA';
delete from public.estabelecimento where id = '$CASA';
delete from public.usuario where id::text like 'de$(printf %06d "$RUN")-%';
update privado.denuncia_urgente_chave set ligada = '${chave_antes:-f}';
commit;
SQL
  rm -rf "$TMP"
}
trap '{ exec 6>&- 7>&-; } 2>/dev/null; limpar; soltar_uso' EXIT
trap '' PIPE
. scripts/lib-corrida-sessoes.sh

# Duas pessoas, uma atrás da outra: a primeira ($1) fica com a transação aberta até a segunda ($2) aparecer parada nela. Nada
# se decide por relógio. Deixa em PAROU o que houve com a segunda, e em SAIDA_A e SAIDA_B o código de cada sessão.
em_fila() {
  sessao_abre a || exit 1
  sessao_abre b || exit 1
  sessao_manda a 'begin;'; sessao_manda a "$1;"; sessao_manda a "select 'fim';"
  sessao_ate a '^fim$' || { falhou "$nome, rodada $rodada: a primeira não passou: $(sessao_saida a)"; }
  sessao_manda b "$2;"; sessao_manda b "select 'fim';"
  sessao_parou_em b a '^fim$'
  sessao_manda a 'commit;'; sessao_fecha a; SAIDA_A=$SAIDA
  sessao_ate b '^fim$'; sessao_fecha b; SAIDA_B=$SAIDA
}

psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 1; }
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select ('de$(printf %06d "$RUN")-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta,
       'Pessoa Sintética', 'corrida-denuncia-$RUN-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 11, 12, 13, 14, 15, 16, 17, 18, 19] || array(select generate_series(21, 30))) n;
insert into privado.conta_equipe (usuario_id) values ('$EQUIPE1'), ('$EQUIPE2');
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
-- As dez pessoas da corrida do limite: a conta, o perfil e a foto têm o mesmo id.
insert into public.profissional (id, usuario_id, ponto_base)
select u.id, u.id, 'POINT(-47.8822 -15.7852)' from public.usuario u where u.id between '$(id 21)' and '$(id 30)';
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select u.id, u.id, 'profissional', 'foto_perfil', 'perfil/corrida-$RUN-' || u.id || '.jpg', 'image/jpeg', 1000, 'aprovada' from public.usuario u where u.id between '$(id 21)' and '$(id 30)';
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
# O que a equipe retirou não volta pela devolução. Para recomeçar, a corrida apaga a decisão antes: só o dono do banco consegue.
devolver_tudo() { psql -c "update privado.conteudo_escondido set decisao = 'manter' where referencia in ($CONTEUDOS) and devolvido_em is null and decisao = 'retirar'" -c "select privado.devolver_conteudo(id) from privado.conteudo_escondido where referencia in ($CONTEUDOS) and devolvido_em is null" </dev/null >/dev/null; }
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

# C. Quem decide lê as denúncias abertas daquele conteúdo e responde a todas. Chegou outra no meio: a recusa manda ler de novo, e ela
#    lê outra vez, agora com o conteúdo travado. A impressão se apaga depois de cada decisão, para a próxima denúncia esconder outra vez.
psql >/dev/null <<SQL || { echo "não montei a corrida C" >&2; exit 1; }
create function privado.corrida_decidir_$RUN() returns boolean language plpgsql set search_path = '' as \$\$
declare v_e privado.conteudo_escondido%rowtype; v_r jsonb; v_todas uuid[]; v_decisao text := (array['manter', 'retirar'])[1 + (random() < 0.3)::int];
begin
  for tentativa in 1..2 loop
    select e.* into v_e from privado.conteudo_escondido e join privado.denuncia_detalhe d on d.escondido_id = e.id join public.ocorrencia o on o.id = d.ocorrencia_id
     where e.referencia in ($CONTEUDOS) and e.devolvido_em is null and o.resolvido_em is null limit 1;
    if not found then return null; end if;
    if tentativa = 2 then perform privado.travar_conteudo(v_e.conteudo, v_e.referencia); end if;
    select array_agg(o.id) into v_todas from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id where d.escondido_id = v_e.id and o.resolvido_em is null;
    begin
      v_r := privado.operacao_decidir_denuncia(v_todas[1], v_decisao, 'O conteúdo segue as regras', '$EQUIPE1', v_todas, regra => case v_decisao when 'retirar' then 'ofensa' end);
      v_r := privado.operacao_decidir_denuncia(v_todas[1], v_decisao, 'O conteúdo segue as regras', '$EQUIPE1', v_todas, v_r ->> 'confirmacao', regra => case v_decisao when 'retirar' then 'ofensa' end);
      if not (v_r ->> 'confirmada')::boolean then continue; end if;
      if v_decisao = 'retirar' then
        update privado.conteudo_escondido set decisao = 'manter' where id = v_e.id;
        perform privado.devolver_conteudo(v_e.id);
      end if;
      update privado.conteudo_escondido set impressao = null, decisao = v_decisao where id = v_e.id;
      return true;
    exception when sqlstate 'PGRST' then
      if tentativa = 2 or sqlerrm::jsonb ->> 'code' <> 'outras_denuncias_abertas' then raise; end if;
    end;
  end loop;
end \$\$;
SQL
decisoes=""
for alvo in "'estabelecimento', '$CASA', conteudo => 'foto_perfil', midia_id => '$FOTO'" "'estabelecimento', '$CASA', conteudo => 'texto_vaga', vaga_id => '$VAGA'" \
            "'profissional', '$PERFIL', conteudo => 'texto_perfil'"; do
  nome="denunciar × decidir, $(sed "s/.*conteudo => '\([a-z_]*\)'.*/\1/" <<<"$alvo")"
  lado "$TMP/denunciar" authenticated "public.denunciar($alvo, motivo => 'violencia_mulher', relato => 'Relato sintético', chave => gen_random_uuid()) ? 'conteudo_oculto'" &
  lado "$TMP/decidir" postgres "privado.corrida_decidir_$RUN()" &
  wait
  read -r _ certas erradas erro < <(grep '^conta: ' "$TMP/denunciar" || echo "conta: 0 0 sem_resposta")
  read -r _ feitas presas erro_volta < <(grep '^conta: ' "$TMP/decidir" || echo "conta: 0 0 sem_resposta")
  [ "$certas" -gt 0 ] && [ "$feitas" -gt 0 ] || { falhou "$nome: a disputa não aconteceu ($certas denúncias, $feitas decisões)"; cat "$TMP/denunciar" "$TMP/decidir" >&2; }
  [ "$erradas" = 0 ] || falhou "$nome: $erradas denúncias caíram ${erro:-}"
  [ "$presas" = 0 ] || falhou "$nome: $presas decisões caíram ${erro_volta:-}"
  psql -c "set client_min_messages = error" -c "select privado.corrida_decidir_$RUN()" </dev/null >/dev/null || falhou "$nome: a última decisão caiu"
  [ "$(retrato)" = "$partida" ] || falhou "$nome: o conteúdo não voltou idêntico: $(retrato)"
  decisoes+="; ${nome##*, }: $certas denúncias × $feitas decisões"
done
psql -c "drop function privado.corrida_decidir_$RUN()" </dev/null >/dev/null
# Sem decisão, só a denúncia que repetiu um conteúdo já mantido pode ficar aberta. Encerrada, tem decisão. Um pedido de e-mail por denúncia.
sobras=$(psql -c "
  with d as (select o.id, o.resolvido_em, e.decisao, (select count(*) from pgmq.q_email q where q.message ->> 'tipo' = 'decisao_denuncia' and q.message ->> 'ocorrencia_id' = o.id::text) as emails
               from public.ocorrencia o join privado.denuncia_detalhe x on x.ocorrencia_id = o.id join privado.conteudo_escondido e on e.id = x.escondido_id
              where o.tipo = 'denuncia' and e.referencia in ($CONTEUDOS) and o.criada_em >= (select min(decidido_em) from privado.conteudo_escondido where referencia in ($CONTEUDOS)))
  select count(*) filter (where resolvido_em is null and decisao is distinct from 'manter') || ' ' || count(*) filter (where resolvido_em is not null and decisao is null) || ' '
         || count(*) filter (where decisao is not null and emails <> 1) from d" </dev/null)
[ "$sobras" = "0 0 0" ] || falhou "denunciar × decidir: abertas sem decisão, encerradas sem decisão e com e-mail a mais ou a menos: $sobras"

# D. Uma manda retirar, a outra manda manter. Uma vale, a outra é recusada, e o conteúdo fica como a que valeu mandou.
for rodada in $(seq 1 "$RODADAS"); do
  for partida_em in escondido devolvido nunca_escondido; do
    nome="decidir × decidir, rodada $rodada, $partida_em"
    psql -c "update privado.conteudo_escondido set impressao = null where referencia in ($CONTEUDOS)" </dev/null >/dev/null
    denuncia=$(psql <<SQL | grep '^id:' | cut -d: -f2
set client_min_messages = error;
select set_config('request.jwt.claims', '{"sub":"$(id 12)","role":"authenticated"}', false) is null;
set role authenticated;
select 'id:' || (public.denunciar('estabelecimento', '$CASA', 'violencia_mulher', 'Relato sintético', gen_random_uuid(), conteudo => 'texto_vaga', vaga_id => '$VAGA') ->> 'ocorrencia_id');
SQL
)
    [ "$partida_em" = escondido ] || devolver_tudo
    # Esconder falhou na denúncia: ela fica sem registro, e quem decide é quem esconde.
    [ "$partida_em" != nunca_escondido ] || psql -c "update privado.denuncia_detalhe set escondido_id = null where ocorrencia_id = '$denuncia'" </dev/null
    confirma() { psql -c "select privado.operacao_decidir_denuncia('$denuncia', '$1', '$2', '$3', regra => nullif('${4:-}', '')) ->> 'confirmacao'" </dev/null 2>/dev/null; }
    codigo_retirar=$(confirma retirar 'O texto não segue as regras' "$EQUIPE1" ofensa) codigo_manter=$(confirma manter 'O texto segue as regras' "$EQUIPE2")
    # As duas largam no mesmo instante: a subida de cada conexão leva mais do que uma decisão.
    largada=$(psql -c "select clock_timestamp() + interval '0.5 seconds'" </dev/null)
    psql -c "select pg_sleep_until('$largada')" -c "select 'valeu:retirar' from privado.operacao_decidir_denuncia('$denuncia', 'retirar', 'O texto não segue as regras', '$EQUIPE1', '{}', '$codigo_retirar', regra => 'ofensa') r where (r ->> 'confirmada')::boolean" </dev/null > "$TMP/retirar" 2>&1 &
    psql -c "select pg_sleep_until('$largada')" -c "select 'valeu:manter' from privado.operacao_decidir_denuncia('$denuncia', 'manter', 'O texto segue as regras', '$EQUIPE2', '{}', '$codigo_manter') r where (r ->> 'confirmada')::boolean" </dev/null > "$TMP/manter" 2>&1 &
    wait
    valeu=$(cat "$TMP/retirar" "$TMP/manter" | grep '^valeu:' | cut -d: -f2)
    recusas=$(cat "$TMP/retirar" "$TMP/manter" | grep -c '"code" : "denuncia_ja_decidida"')
    oculto=$(psql -c "select privado.texto_da_vaga_oculto('$VAGA')" </dev/null)
    case "$valeu $recusas $oculto" in
      "retirar 1 t" | "manter 1 f") ;;
      *) falhou "$nome: valeu '$valeu', $recusas recusa, texto oculto: $oculto"; cat "$TMP/retirar" "$TMP/manter" >&2 ;;
    esac
    devolver_tudo
  done
done

# E. Quem separa segura a transação aberta enquanto a outra pessoa oculta.
psql >/dev/null <<SQL || { echo "não montei a corrida E" >&2; exit 1; }
begin;
set local session_replication_role = 'replica';
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select '$TURNO', id, inicio_em, fim_em, 'confirmada', '$PERFIL', now() from public.vaga where id = '$VAGA';
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values ('$TURNO', '$TURNO', 15000, 'pendente');
commit;
SQL
for rodada in $(seq 1 "$RODADAS"); do
  denuncia=$(psql -c "insert into public.ocorrencia (tipo, autor_id, estabelecimento_id, turno_id, motivo, relato) values ('denuncia', '$(id 12)', '$CASA', '$TURNO', 'outro', 'Relato sintético') returning id" </dev/null)
  largada=$(psql -c "select clock_timestamp() + interval '0.5 seconds'" </dev/null)
  psql -c "begin" -c "select pg_sleep_until('$largada')" -c "select 'separada' from privado.operacao_separar_denuncia('$denuncia', 'Caso sintético da corrida', '$EQUIPE1')" \
       -c "select pg_sleep(1)" -c "commit" </dev/null > "$TMP/separar" 2>&1 &
  psql -c "select pg_sleep_until(timestamptz '$largada' + interval '0.5 seconds')" -c "select 'ocultou' from privado.operacao_moderar_texto('$VAGA', 'ocultar', 'Caso sintético da corrida', '$EQUIPE2')" </dev/null > "$TMP/ocultar" 2>&1 &
  wait
  fim=$(psql -c "select resolvido_em is null, privado.denuncia_separada(id) from public.ocorrencia where id = '$denuncia'" </dev/null)
  oculto=$(psql -c "select privado.texto_da_vaga_oculto('$VAGA')" </dev/null)
  if [ "$fim" != "t|t" ] || [ "$oculto" != t ] || ! grep -q '^ocultou$' "$TMP/ocultar"; then falhou "separar × ocultar, rodada $rodada: aberta|separada = $fim, texto oculto: $oculto"; cat "$TMP/separar" "$TMP/ocultar" >&2; fi
  # O caso separado só se libera depois de marcado; sem retirada ligada, a própria marca libera.
  psql -c "select privado.operacao_marcar_menor('$denuncia', 'nao_menor', 'Caso sintético da corrida', '$EQUIPE1')" -c "select privado.operacao_encerrar_denuncia('$denuncia', 'Caso sintético da corrida', '$EQUIPE1')" </dev/null >/dev/null
  psql -c "select privado.operacao_moderar_texto('$VAGA', 'reexibir', 'Caso sintético da corrida', '$EQUIPE2')" </dev/null >/dev/null 2>"$TMP/reexibir" \
    || { falhou "separar × ocultar, rodada $rodada: não reexibiu depois de liberado e encerrado"; cat "$TMP/reexibir" >&2; }
done
[ "$falha" = 0 ] && echo "✓ separar × ocultar: em $RODADAS disputas, o texto saiu e o caso separado seguiu aberto"

# F. As duas funções imitam cada lado numa transação. A que denuncia zera antes a conta do dia de quem denuncia: aqui se mede a trava, e não o
#    limite. Metade das vezes, sem dizer qual é a foto.
devolver_tudo
psql >/dev/null <<SQL || { echo "não montei a corrida F" >&2; exit 1; }
create function privado.corrida_denunciar_$RUN() returns boolean language plpgsql set search_path = '' as \$\$
declare v_foto uuid; v_id uuid;
begin
  update privado.denuncia_detalhe d set automatico = null from public.ocorrencia o where o.id = d.ocorrencia_id and o.autor_id = '$(id 11)' and d.automatico is not null;
  select m.id into v_foto from privado.midia m where m.estabelecimento_id = '$CASA' and m.estado = 'aprovada';
  if not found then return null; end if;
  v_id := (public.denunciar('estabelecimento', '$CASA', 'assedio', 'Relato sintético', gen_random_uuid(), conteudo => 'foto_perfil', midia_id => case when random() < 0.5 then v_foto end) ->> 'ocorrencia_id')::uuid;
  -- Escondida por esta denúncia, está fora do ar. Se não escondeu, foi porque a outra foto entrou antes.
  return case (select d.automatico from privado.denuncia_detalhe d where d.ocorrencia_id = v_id)
           when 'escondeu' then exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id join privado.midia m on m.id = e.referencia
                                         where d.ocorrencia_id = v_id and m.estado = 'ocultada')
           else (select m.estado from privado.midia m where m.id = v_foto) <> 'aprovada' end;
end \$\$;
create function privado.corrida_trocar_$RUN() returns boolean language plpgsql set search_path = '' as \$\$
declare v_nova uuid; v_r text;
begin
  select m.id into v_nova from privado.midia m join privado.foto_conferida f on f.midia_id = m.id
   where m.estabelecimento_id = '$CASA' and m.estado = 'em_analise' limit 1;
  if v_nova is null then
    v_nova := gen_random_uuid();
    insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
    values (v_nova, '$DONO', '$CASA', 'estabelecimento', 'foto_perfil', 'perfil/corrida-' || v_nova || '.jpg', 'image/jpeg', 1000, 'em_analise');
    v_r := privado.conferir_foto(v_nova, array[md5(v_nova::text) || md5(v_nova::text)], substr(md5(v_nova::text), 1, 16));
    if v_r <> 'segue' then raise exception 'a conferência respondeu %', v_r; end if;
    return null;
  end if;
  -- Sem mensagem de fila: o número não existe, e a função só a apaga.
  v_r := privado.concluir_foto(-1, v_nova, true);
  if v_r = 'publicada' then return true; end if;
  -- Com outra foto da casa à espera da decisão, a nova não entra: é a regra. A equipe devolve a que espera, e a disputa segue.
  if v_r = 'espera' and privado.foto_espera_decisao(v_nova) then
    perform privado.devolver_conteudo(e.id) from privado.conteudo_escondido e join privado.midia m on m.id = e.referencia
      where e.conteudo = 'foto_perfil' and e.devolvido_em is null and m.estabelecimento_id = '$CASA';
    return null;
  end if;
  return false;
end \$\$;
SQL
nome="1ª denúncia × foto nova"
lado "$TMP/denunciar" postgres "privado.corrida_denunciar_$RUN()" &
lado "$TMP/trocar" postgres "privado.corrida_trocar_$RUN()" &
wait
read -r _ certas erradas erro < <(grep '^conta: ' "$TMP/denunciar" || echo "conta: 0 0 sem_resposta")
read -r _ trocas presas erro_volta < <(grep '^conta: ' "$TMP/trocar" || echo "conta: 0 0 sem_resposta")
psql -c "drop function privado.corrida_denunciar_$RUN(), privado.corrida_trocar_$RUN()" </dev/null >/dev/null
[ "$certas" -gt 0 ] && [ "$trocas" -gt 0 ] || { falhou "$nome: a disputa não aconteceu ($certas denúncias, $trocas trocas)"; cat "$TMP/denunciar" "$TMP/trocar" >&2; }
[ "$erradas" = 0 ] || falhou "$nome: $erradas denúncias caíram ou deixaram a foto no ar ${erro:-}"
[ "$presas" = 0 ] || falhou "$nome: $presas trocas caíram ${erro_volta:-}"
sobras=$(psql -c "select (select count(*) from privado.conteudo_escondido e join privado.midia m on m.id = e.referencia where m.estabelecimento_id = '$CASA' and e.devolvido_em is null and m.estado = 'aprovada')
                      || ' ' || (select count(*) from privado.midia m where m.estabelecimento_id = '$CASA' and m.motivo_codigo = 'trocada' and m.estado <> 'removida')
                      || ' ' || (select count(*) from privado.midia m where m.estabelecimento_id = '$CASA' and m.estado = 'aprovada')" </dev/null)
case "$sobras" in "0 0 0" | "0 0 1") ;; *) falhou "$nome: escondidas no ar, trocadas que a denúncia ressuscitou, e fotos no ar: $sobras" ;; esac
[ "$falha" = 0 ] && echo "✓ $nome: $certas denúncias × $trocas trocas, sem impasse, e a escondida não volta sozinha"

# G. Cada conexão denuncia cinco fotos, uma por transação, e segura cada uma por um instante: sem a fila da conta, as duas contariam a menos.
for rodada in $(seq 1 "$RODADAS"); do
  largada=$(psql -c "select clock_timestamp() + interval '0.5 seconds'" </dev/null)
  for lote in 21 26; do
    { echo "select set_config('request.jwt.claims', '{\"sub\":\"$(id 19)\",\"role\":\"authenticated\"}', false) is null; select pg_sleep_until('$largada');"
      for n in $(seq "$lote" $((lote + 4))); do
        echo "begin; select public.denunciar('profissional', '$(id "$n")', 'outro', 'Relato sintético', gen_random_uuid(), midia_id => '$(id "$n")') is null; select pg_sleep(0.02); commit;"
      done; } | psql > "$TMP/$lote" 2>&1 &
  done
  wait
  fim=$(psql -c "select count(*) filter (where m.estado = 'ocultada') || ' ' || (select count(*) from public.ocorrencia o where o.tipo = 'denuncia' and o.autor_id = '$(id 19)') from privado.midia m where m.id between '$(id 21)' and '$(id 30)'" </dev/null)
  [ "$fim" = "5 $((rodada * 10))" ] || { falhou "limite do dia, rodada $rodada: fotos fora do ar e denúncias = $fim, esperava 5 $((rodada * 10))"; grep -h ERROR "$TMP/21" "$TMP/26" | sort | uniq -c >&2; }
  psql >/dev/null <<SQL
update privado.denuncia_detalhe d set automatico = null, escondido_id = null from public.ocorrencia o where o.id = d.ocorrencia_id and o.autor_id = '$(id 19)';
delete from pgmq.q_email where message ->> 'escondido_id' in (select id::text from privado.conteudo_escondido where referencia between '$(id 21)' and '$(id 30)');
delete from privado.conteudo_escondido where referencia between '$(id 21)' and '$(id 30)';
update privado.midia set estado = 'aprovada' where id between '$(id 21)' and '$(id 30)';
SQL
done
# H. Cada denúncia zera antes a conta do dia, para esconder ou entrar no registro de verdade, e segura a transação por um instante.
# I. Três denúncias de má-fé da mesma conta, e a equipe desfaz duas ao mesmo tempo. Uma diz que o efeito continua fora, e a outra, que voltou.
nome="mesma conta, mesma foto"
UMA=$(id 21)
psql >/dev/null <<SQL || { echo "não montei a corrida H" >&2; exit 1; }
create function privado.corrida_mesma_foto_$RUN(p_midia uuid) returns boolean language plpgsql set search_path = '' as \$\$
declare v_id uuid;
begin
  v_id := (public.denunciar('profissional', '$UMA', 'outro', 'Relato sintético', gen_random_uuid(), conteudo => 'foto_perfil', midia_id => p_midia) ->> 'ocorrencia_id')::uuid;
  perform pg_sleep(0.002);
  update privado.denuncia_detalhe d set automatico = null, escondido_id = null where d.ocorrencia_id = v_id;
  delete from pgmq.q_email q where q.message ->> 'escondido_id' in (select e.id::text from privado.conteudo_escondido e where e.referencia = '$UMA');
  delete from privado.conteudo_escondido e where e.referencia = '$UMA';
  update privado.midia m set estado = 'aprovada' where m.id = '$UMA';
  return true;
end \$\$;
SQL
lado "$TMP/com" postgres "privado.corrida_mesma_foto_$RUN('$UMA')" &
lado "$TMP/sem" postgres "privado.corrida_mesma_foto_$RUN(null)" &
wait
psql -c "drop function privado.corrida_mesma_foto_$RUN(uuid)" </dev/null >/dev/null
read -r _ certas erradas erro < <(grep '^conta: ' "$TMP/com" || echo "conta: 0 0 sem_resposta")
read -r _ outras presas erro_volta < <(grep '^conta: ' "$TMP/sem" || echo "conta: 0 0 sem_resposta")
[ "$certas" -gt 0 ] && [ "$outras" -gt 0 ] || { falhou "$nome: a disputa não aconteceu ($certas e $outras denúncias)"; cat "$TMP/com" "$TMP/sem" >&2; }
[ "$erradas" = 0 ] && [ "$presas" = 0 ] || falhou "$nome: $((erradas + presas)) de $((certas + erradas + outras + presas)) denúncias caíram ${erro:-} ${erro_volta:-}"
[ "$falha" = 0 ] && echo "✓ $nome: $certas denúncias que dizem qual é a foto × $outras que não dizem, sem impasse"

# I. Cada conexão desfaz uma e segura a transação por um instante: sem a fila da conta, as duas ainda contariam duas, e ninguém diria que voltou.
nome="duas má-fés desfeitas"
for rodada in $(seq 1 "$RODADAS"); do
  tres=$(psql -c "with t as (select o.id from public.ocorrencia o where o.tipo = 'denuncia' and o.autor_id = '$(id 19)' order by o.id limit 3)
                  update privado.denuncia_detalhe d set ma_fe_em = privado.agora(), ma_fe_motivo = 'Motivo sintético', ma_fe_avisada = 'reconhecida', ma_fe_desfeita = null, ma_fe_desfeita_ate = null
                    from t where t.id = d.ocorrencia_id returning d.ocorrencia_id" </dev/null | tr '\n' ' ')
  read -r uma duas _ <<<"$tres"
  largada=$(psql -c "select clock_timestamp() + interval '0.3 seconds'" </dev/null)
  for par in "$uma $EQUIPE1" "$duas $EQUIPE2"; do
    read -r qual quem <<<"$par"
    echo "select pg_sleep_until('$largada'); begin; select privado.aplicar_ma_fe('$qual', 'Contestação aceita, caso sintético', '$quem', false) is null; select pg_sleep(0.05); commit;" | psql > "$TMP/$quem" 2>&1 &
  done
  wait
  fim=$(psql -c "select string_agg(d.ma_fe_desfeita, ' ' order by d.ma_fe_desfeita) from privado.denuncia_detalhe d where d.ocorrencia_id in ('$uma', '$duas')" </dev/null)
  [ "$fim" = "continua voltou" ] || { falhou "$nome, rodada $rodada: $fim, esperava continua voltou"; grep -h ERROR "$TMP/$EQUIPE1" "$TMP/$EQUIPE2" >&2; }
done
[ "$falha" = 0 ] && echo "✓ $nome: em $RODADAS disputas, uma continua sem o efeito e a outra diz que voltou"

[ "$falha" = 0 ] && echo "✓ limite do dia: em $RODADAS disputas da mesma conta, cinco fotos fora do ar em cada uma"

[ "$falha" = 0 ] && echo "✓ denunciar × devolver, sem impasse e sem perda${disputa}"
[ "$falha" = 0 ] && echo "✓ denunciar × decidir, sem impasse e sem denúncia esquecida${decisoes}"
[ "$falha" = 0 ] && echo "✓ decidir × decidir: em $((RODADAS * 3)) disputas, uma decisão valeu e a outra foi recusada"
[ "$falha" = 0 ] && echo "✓ denúncia urgente: $total denúncias em $PESSOAS conexões, todas tiraram o conteúdo do ar, um registro por conteúdo"
# J. Liberar × classificar, e liberar × liberar (20261224321000): duas pessoas da equipe sobre o mesmo caso separado, com a foto
#    já retirada. A primeira libera e segura a transação; a segunda classifica a foto, ou libera com outra regra, e para nela.
#    As duas liberações correm nas duas ordens. Fica uma classificação só, a de quem liberou primeiro, e a outra lê a recusa.
#    Liberar um caso separado pede a marca antes: aqui é "não é menor", e por isso nenhuma liberação é com `crianca`.
# Com retirada ligada, a marca fica e quem libera diz a regra.
marcar() { psql -c "select privado.operacao_marcar_menor('$1', 'nao_menor', 'Caso sintético da corrida', '$EQUIPE1')" </dev/null >/dev/null; }
nome="liberar × classificar"
for rodada in $(seq 1 "$RODADAS"); do
  foto=$(psql -c "insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado) values (gen_random_uuid(), '$(id 19)', 'profissional', 'foto_perfil', 'perfil/corrida-$RUN-j$rodada.jpg', 'image/jpeg', 1000, 'aprovada') returning id" </dev/null)
  psql -c "update privado.midia set estado = 'ocultada' where id = '$foto'" -c "update privado.midia set estado = 'recusada' where id = '$foto'" </dev/null >/dev/null
  denuncia=$(psql -c "insert into public.ocorrencia (tipo, autor_id, usuario_id, midia_id, motivo, relato) values ('denuncia', '$(id 12)', '$(id 19)', '$foto', 'outro', 'Relato sintético') returning id" </dev/null)
  psql -c "insert into privado.denuncia_detalhe (ocorrencia_id, separada_em) values ('$denuncia', now())" </dev/null >/dev/null
  marcar "$denuncia" || falhou "$nome, rodada $rodada: a marca não entrou"
  liberar() { printf "select 'liberou' from privado.operacao_liberar_com_regra('%s', 'Caso sintético da corrida', '%s', '%s')" "$denuncia" "$1" "$2"; }
  retirada=$(psql -c "select retirada_id from privado.decisao_da_foto where midia_id = '$foto' and situacao = 'retirado'" </dev/null)
  case $((rodada % 3)) in
    1) primeira=$(liberar "$EQUIPE1" termos) fica=termos recusa='"code" : "so_por_correcao"'
       segunda="select privado.operacao_classificar_retirada('$retirada', 'ofensa', '$EQUIPE2')" ;;
    2) primeira=$(liberar "$EQUIPE1" ofensa) segunda=$(liberar "$EQUIPE2" termos) fica=ofensa recusa='"code" : "caso_nao_separado"' ;;
    0) primeira=$(liberar "$EQUIPE2" termos) segunda=$(liberar "$EQUIPE1" ofensa) fica=termos recusa='"code" : "caso_nao_separado"' ;;
  esac
  em_fila "$primeira" "$segunda"
  fim=$(psql -c "select classificacao from privado.decisao_da_foto where midia_id = '$foto' and situacao = 'retirado'" </dev/null)
  if [ "$PAROU" != parada ] || [ "$SAIDA_A" != 0 ] || [ "$SAIDA_B" = 0 ] || [ "$fim" != "$fica" ] || ! sessao_disse b "$recusa"; then
    falhou "$nome, rodada $rodada: segunda $PAROU, saídas $SAIDA_A/$SAIDA_B, ficou $fim, esperava $fica e $recusa"
    sessao_saida a >&2; sessao_saida b >&2
  fi
done
[ "$falha" = 0 ] && echo "✓ $nome: em $RODADAS disputas, a segunda parou na primeira, valeu a de quem liberou, e a outra foi recusada"

# K. Retiradas diferentes da mesma foto, nas duas ordens: a primeira segura a transação até a segunda parar nela. A `crianca` é
#    gravada na segunda retirada, cuja denúncia já foi liberada, e o `termos` na primeira.
nome="termos × crianca em retiradas diferentes"
antes_k=$falha
for rodada in $(seq 1 "$RODADAS"); do
  foto=$(psql -c "insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado) values (gen_random_uuid(), '$(id 19)', 'profissional', 'foto_perfil', 'perfil/corrida-$RUN-k$rodada.jpg', 'image/jpeg', 1000, 'aprovada') returning id" </dev/null)
  # Duas retiradas da mesma foto, com a volta no meio; a denúncia é da segunda, e já foi liberada.
  for estado in ocultada recusada aprovada ocultada recusada; do psql -c "update privado.midia set estado = '$estado' where id = '$foto'" </dev/null >/dev/null; done
  primeira=$(psql -c "select retirada_id from privado.decisao_da_foto where midia_id = '$foto' and situacao = 'retirado' order by id limit 1" </dev/null)
  segunda=$(psql -c "select retirada_id from privado.decisao_da_foto where midia_id = '$foto' and situacao = 'retirado' order by id desc limit 1" </dev/null)
  denuncia=$(psql -c "insert into public.ocorrencia (tipo, autor_id, usuario_id, midia_id, motivo, relato) values ('denuncia', '$(id 12)', '$(id 19)', '$foto', 'outro', 'Relato sintético') returning id" </dev/null)
  psql -c "insert into privado.denuncia_detalhe (ocorrencia_id, separada_em) values ('$denuncia', now())" </dev/null >/dev/null
  psql -c "update privado.denuncia_detalhe set separada_em = null, vista_em = now() where ocorrencia_id = '$denuncia'" </dev/null >/dev/null
  crianca="select 'gravou' from privado.operacao_classificar_retirada('$segunda', 'crianca', '$EQUIPE1')"
  classificar="select 'classificou' from privado.operacao_classificar_retirada('$primeira', 'termos', '$EQUIPE2')"
  if (( rodada % 2 )); then em_fila "$crianca" "$classificar"; else em_fila "$classificar" "$crianca"; fi
  fim=$(psql -c "select string_agg(classificacao, ',' order by id) from privado.decisao_da_foto where midia_id = '$foto' and situacao = 'retirado'" </dev/null)
  # Quem chega depois espera: ou lê que há crianca e é recusado, ou grava crianca e devolve o termos a pendente.
  if (( rodada % 2 )); then
    [ "$SAIDA_B" != 0 ] && sessao_disse b '"code" : "foto_com_crianca"'; esperado=$?
  else
    [ "$SAIDA_B" = 0 ] && sessao_disse b '^gravou$'; esperado=$?
  fi
  if [ "$PAROU" != parada ] || [ "$SAIDA_A" != 0 ] || [ "$fim" != "pendente,crianca" ] || [ "$esperado" != 0 ]; then
    falhou "$nome, rodada $rodada: segunda $PAROU, saídas $SAIDA_A/$SAIDA_B, ficou $fim"
    sessao_saida a >&2; sessao_saida b >&2
  fi
done
[ "$falha" = "$antes_k" ] && echo "✓ $nome: em $RODADAS disputas, nas duas ordens, a segunda parou na primeira e as duas não ficaram juntas"
exit "$falha"
