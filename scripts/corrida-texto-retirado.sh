#!/usr/bin/env bash
# Corridas do texto retirado (20261225200000 e 20261225210000), com duas conexões de verdade, só no banco local.
#   A. duas marcas do mesmo texto, de autores diferentes: as duas ficam gerais, e nunca as duas "só de quem publicou".
#   B. marca × liberação: libera-se o que foi conferido, e o código marcado no meio fica.
#   C. revisão anual apaga o lote × marca do mesmo texto: o código sem caso sai, e o marcado fica só para quem publicou.
#   D. duas revisões do mesmo lote ao mesmo tempo: uma vale, a outra é recusada, e o registro conta uma vez.
#   E. liberação por e-mail × separação do caso: separado primeiro, a liberação espera e recusa; liberado primeiro, o código já saiu.
#   F. separação do caso × reexibir a vaga: separado primeiro, reexibir espera e recusa; reexibida primeiro, as duas passam.
#   G. duas denúncias do mesmo conteúdo, cada uma numa vaga: separar uma espera também a vaga da outra.
# Uso: [DB_CONTAINER=…] [RODADAS=10] ./scripts/corrida-texto-retirado.sh
set -uo pipefail
DB=${DB_CONTAINER:-supabase_db_frila-backend}
RODADAS=${RODADAS:-10}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
um() { psql -c "$1" </dev/null; }
TMP=$(mktemp -d)
MARCA="corrida-texto-$(( (RANDOM % 90000) + 10000 ))"
falhas=0
falhou() { printf '  ✗ %s\n' "$1"; falhas=$((falhas + 1)); }
antes_limite=$(um "select coalesce((select distancia || ' ' || coalesce(texto_minimo::text, 'null') from privado.reenvio_limite), '')") || { echo "sem banco local em $DB" >&2; exit 2; }
antes_chave=$(um "select ligada from privado.denuncia_urgente_chave")

limpar() {
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; sobraram dados da marca $MARCA" >&2
begin;
set local session_replication_role = 'replica';
create temp table gente on commit drop as select id from public.usuario where email like '$MARCA-%';
create temp table casos on commit drop as select d.ocorrencia_id as o, d.escondido_id as e from privado.denuncia_detalhe d
  join public.ocorrencia o on o.id = d.ocorrencia_id where o.usuario_id in (select id from gente);
create temp table casas on commit drop as select m.estabelecimento_id as c from public.membro_estabelecimento m where m.usuario_id in (select id from gente);
create temp table vagas on commit drop as select id as v from public.vaga where estabelecimento_id in (select c from casas);
delete from privado.denuncia_detalhe where vaga_id in (select v from vagas);
delete from privado.vaga_ocultada where vaga_id in (select v from vagas);
delete from public.posicao where vaga_id in (select v from vagas);
delete from public.vaga where id in (select v from vagas);
delete from public.membro_estabelecimento where estabelecimento_id in (select c from casas);
delete from public.estabelecimento where id in (select c from casas);
delete from privado.liberacao_de_texto where liberado_por in (select id from gente);
delete from privado.revisao_de_codigo where feito_por in (select id from gente);
delete from privado.codigo_de_texto where id = any ('{$(paste -sd, "$TMP/codigos")}'::uuid[]);
delete from privado.codigo_de_texto where escondido_id in (select e from casos);
delete from privado.denuncia_detalhe where ocorrencia_id in (select o from casos);
delete from privado.conteudo_escondido where id in (select e from casos);
delete from public.ocorrencia where id in (select o from casos) or autor_id in (select id from gente);
delete from privado.conta_equipe where usuario_id in (select id from gente);
delete from public.notificacao where usuario_id in (select id from gente);
delete from public.profissional where usuario_id in (select id from gente);
delete from public.usuario where id in (select id from gente);
update privado.denuncia_urgente_chave set ligada = '$antes_chave';
delete from privado.reenvio_limite where '$antes_limite' = '';
update privado.reenvio_limite set texto_minimo = nullif(nullif(split_part('$antes_limite', ' ', 2), 'null'), '')::smallint where '$antes_limite' <> '';
commit;
SQL
  rm -rf "$TMP"
}
# As disputas da revisão anual apagam lotes inteiros de 2001. Havendo ali código que não é desta execução, nada começa.
outros=$(um "select count(*) from privado.codigo_de_texto where criado_em >= '2001-01-01 00:00-03' and criado_em < '2002-01-01 00:00-03'") || exit 2
if [ "$outros" != 0 ]; then
  echo "O ano de 2001 já tem código de texto neste banco ($outros), que não é desta execução. Nada foi feito." >&2
  rm -rf "$TMP"; exit 2
fi
: > "$TMP/codigos"
trap limpar EXIT

pessoa() { # cria uma conta de profissional e devolve a id
  um "with u as (insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
        values (gen_random_uuid(), 'profissional', 'Conta Sintética', '$MARCA-' || left(gen_random_uuid()::text, 8) || '@frila.test', '1990-01-01', '2026-11-13', now()) returning id),
      p as (insert into public.profissional (id, usuario_id, ponto_base) select id, id, 'POINT(-47.8822 -15.7852)' from u)
      select id from u"
}
EQUIPE=$(pessoa); DENUNCIA=$(pessoa)
um "insert into privado.conta_equipe (usuario_id) values ('$EQUIPE')" >/dev/null
um "update privado.denuncia_urgente_chave set ligada = true" >/dev/null
# Valor de teste, que não é o do servidor.
um "insert into privado.reenvio_limite (distancia, texto_minimo) values (11, 20) on conflict (unico) do update set texto_minimo = 20" >/dev/null

# Uma conta com o texto retirado, ainda sem marca. Devolve a retirada.
retirada() { # <texto>
  local dono
  dono=$(pessoa)
  psql <<SQL
update public.profissional set apresentacao = '$1' where id = '$dono';
insert into public.ocorrencia (tipo, autor_id, usuario_id, motivo) values ('denuncia', '$DENUNCIA', '$dono', 'violencia_mulher');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo) select id, 'texto_perfil' from public.ocorrencia where usuario_id = '$dono';
update privado.denuncia_detalhe d set escondido_id = privado.esconder_conteudo(d.ocorrencia_id) from public.ocorrencia o where o.id = d.ocorrencia_id and o.usuario_id = '$dono';
update privado.conteudo_escondido e set decisao = 'retirar', decisao_motivo = 'Caso sintético', decidido_em = now(), regra_aplicada = 'ofensa'
  from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id where d.escondido_id = e.id and o.usuario_id = '$dono';
update public.ocorrencia set resolvido_em = now(), resultado = 'Caso sintético' where usuario_id = '$dono';
select d.escondido_id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id where o.usuario_id = '$dono';
SQL
}
marcar() { echo "begin; select privado.operacao_marcar_texto('$1', array['apresentacao'], '$EQUIPE') is not null; select pg_sleep($2); commit;"; }
liberar() { echo "begin; select 'liberado=' || jsonb_array_length(privado.operacao_revisar_texto('$1', '$EQUIPE', true) -> 'codigos'); select pg_sleep($2); commit;"; }
apagar() { echo "begin; select 'apagados=' || (privado.operacao_apagar_codigos('texto', '$1', 'criado_por_erro', '$EQUIPE') ->> 'apagados'); select pg_sleep($2); commit;"; }
manter() { echo "begin; select privado.operacao_manter_codigos('texto', '$1', 'em_uso', '$EQUIPE'); select pg_sleep($2); commit;"; }
# Um código sem caso, num mês antigo que só a corrida usa. Devolve o lote.
codigo_sem_caso() { # <texto> <rodada>
  local id
  id=$(um "select gen_random_uuid()")
  echo "$id" >> "$TMP/codigos"
  um "insert into privado.codigo_de_texto (id, codigo, criado_em) values ('$id', privado.codigo_do_texto('$1'), make_timestamptz(2001, $2, 15, 12, 0, 0, 'America/Sao_Paulo'))
        returning to_char(criado_em at time zone 'America/Sao_Paulo', 'MM/YYYY')"
}
apagar_os_meus() { um "delete from privado.codigo_de_texto where id = any ('{$(paste -sd, "$TMP/codigos")}'::uuid[])" >/dev/null; }
separar() { echo "begin; select privado.operacao_separar_denuncia('$1', 'Justificativa sintética da corrida', '$EQUIPE', true) is not null; select pg_sleep($2); commit;"; }
codigos() { um "select count(*) || ' ' || count(*) filter (where so_do_autor) from privado.codigo_de_texto where codigo = privado.codigo_do_texto('$1')"; }
liberacoes() { um "select count(*) from privado.liberacao_de_texto where liberado_por = '$EQUIPE'"; }
disputa() { # <primeiro> <segundo>
  echo "$1" | psql > "$TMP/um" 2>&1 & sleep 0.2; echo "$2" | psql > "$TMP/dois" 2>&1 & wait
  if grep -q '^ERROR' "$TMP/um" "$TMP/dois"; then cat "$TMP/um" "$TMP/dois" >&2; return 1; fi
}

antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  t="Frase $MARCA marcada duas vezes $rodada"
  a=$(retirada "$t"); b=$(retirada "$t")
  disputa "$(marcar "$a" 0.5)" "$(marcar "$b" 0)" || { falhou "marca × marca, rodada $rodada: erro"; continue; }
  fim=$(codigos "$t"); [ "$fim" = "2 0" ] || falhou "marca × marca, rodada $rodada: $fim (queria 2 gerais)"
done
[ "$falhas" = "$antes" ] && echo "✓ marca × marca: $RODADAS disputas, as duas ficam gerais"

antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  t="Frase $MARCA liberada e marcada $rodada"
  a=$(retirada "$t"); b=$(retirada "$t")
  um "select privado.operacao_marcar_texto('$a', array['apresentacao'], '$EQUIPE') is not null" >/dev/null
  antes_lib=$(liberacoes)
  if (( rodada % 2 )); then
    # Libera primeiro: confere um código, e o marcado no meio fica.
    disputa "$(liberar "$t" 0.5)" "$(marcar "$b" 0)" || { falhou "marca × liberação, rodada $rodada: erro"; continue; }
    # O que sobra vale só para quem publicou: a primeira retirada ficou sem código, e conta como um uso.
    fim="$(grep -o 'liberado=[0-9]*' "$TMP/um") $(codigos "$t") $(( $(liberacoes) - antes_lib ))"; quer="liberado=1 1 1 1"
  else
    # Marca primeiro: a liberação espera, confere os dois e leva os dois.
    disputa "$(marcar "$b" 0.5)" "$(liberar "$t" 0)" || { falhou "marca × liberação, rodada $rodada: erro"; continue; }
    fim="$(grep -o 'liberado=[0-9]*' "$TMP/dois") $(codigos "$t") $(( $(liberacoes) - antes_lib ))"; quer="liberado=2 0 0 2"
  fi
  [ "$fim" = "$quer" ] || falhou "marca × liberação, rodada $rodada: $fim (queria $quer)"
done
[ "$falhas" = "$antes" ] && echo "✓ marca × liberação: $RODADAS disputas, libera-se o conferido e o marcado no meio fica"

antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  t="Frase $MARCA revista e marcada $rodada"
  retirada "$t" >/dev/null; b=$(retirada "$t")  # a primeira, sem marca, é o outro uso
  lote=$(codigo_sem_caso "$t" $(( (rodada - 1) % 12 + 1 )))
  if (( rodada % 2 )); then
    disputa "$(apagar "$lote" 0.5)" "$(marcar "$b" 0)" || { falhou "revisão × marca, rodada $rodada: erro"; continue; }
  else
    disputa "$(marcar "$b" 0.5)" "$(apagar "$lote" 0)" || { falhou "revisão × marca, rodada $rodada: erro"; continue; }
  fi
  fim=$(codigos "$t"); [ "$fim" = "1 1" ] || falhou "revisão × marca, rodada $rodada: $fim (queria 1, só de quem publicou)"
done
[ "$falhas" = "$antes" ] && echo "✓ revisão × marca: $RODADAS disputas, sai o sem caso e fica o marcado"

antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  t="Frase $MARCA revista duas vezes $rodada"
  um "delete from privado.revisao_de_codigo where feito_por = '$EQUIPE'" >/dev/null
  [ ! -s "$TMP/codigos" ] || apagar_os_meus
  lote=$(codigo_sem_caso "$t" $(( (rodada - 1) % 12 + 1 )))
  if disputa "$(manter "$lote" 0.5)" "$(manter "$lote" 0)" 2>/dev/null; then falhou "duas revisões, rodada $rodada: as duas passaram"; continue; fi
  grep -q 'fora_da_revisao' "$TMP/dois" || falhou "duas revisões, rodada $rodada: a segunda não foi recusada como revista"
  fim=$(um "select count(*) || ' ' || coalesce(sum(quantidade), 0) from privado.revisao_de_codigo where feito_por = '$EQUIPE'")
  [ "$fim" = "1 1" ] || falhou "duas revisões, rodada $rodada: registro $fim (queria 1 ato de 1 código)"
done
[ "$falhas" = "$antes" ] && echo "✓ duas revisões do mesmo lote: $RODADAS disputas, uma vale e o registro conta uma vez"

antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  t="Frase $MARCA liberada e separada $rodada"
  a=$(retirada "$t")
  um "select privado.operacao_marcar_texto('$a', array['apresentacao'], '$EQUIPE') is not null" >/dev/null
  oc=$(um "select ocorrencia_id from privado.denuncia_detalhe where escondido_id = '$a' limit 1")
  if (( rodada % 2 )); then
    if disputa "$(separar "$oc" 0.5)" "$(liberar "$t" 0)" 2>/dev/null; then falhou "separação × liberação, rodada $rodada: liberou caso separado"; continue; fi
    grep -q 'caso_separado' "$TMP/dois" || falhou "separação × liberação, rodada $rodada: a recusa não foi a do caso separado"
    quer="1"
  else
    disputa "$(liberar "$t" 0.5)" "$(separar "$oc" 0)" || { falhou "liberação × separação, rodada $rodada: erro"; continue; }
    quer="0"
  fi
  fim=$(um "select count(*) from privado.codigo_de_texto where codigo = privado.codigo_do_texto('$t')")
  [ "$fim" = "$quer" ] || falhou "separação × liberação, rodada $rodada: $fim códigos (queria $quer)"
done
[ "$falhas" = "$antes" ] && echo "✓ liberação × separação: $RODADAS disputas, caso separado não é liberado"
antes=$falhas
# O dono da casa é uma conta de contratante.
DONO=$(um "insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
             values (gen_random_uuid(), 'contratante', 'Conta Sintética', '$MARCA-dono@frila.test', '1990-01-01', '2026-11-13', now()) returning id")
CASA=$(um "select gen_random_uuid()")
um "insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
      values ('$CASA', 'Casa Sintética', '99999999999907', 'food_service', 'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
    insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values ('$DONO', '$CASA', 'administrador')" >/dev/null
# Uma vaga fora do ar e uma denúncia contra a casa sobre ela. Deixa em `vaga` e `oc`.
vaga_oculta_denunciada() {
  vaga=$(um "select gen_random_uuid()"); oc=$(um "select gen_random_uuid()")
  um "insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes, inclui_refeicao,
        inclui_transporte, exige_material_proprio, responsavel_local, modo, estado, chave_cliente, publicado_por)
      values ('$vaga', '$CASA', (select id from public.funcao order by nome limit 1), now() + interval '2 days', now() + interval '2 days 5 hours',
        'Local sintético', 'POINT(-47.8822 -15.7942)', 15000, 1, false, false, false, 'Gerente sintético', 'urgencia', 'publicada', gen_random_uuid(), '$DONO');
    select privado.operacao_moderar_conteudo('$vaga', 'ocultar', 'Justificativa sintética da corrida', '$EQUIPE');
    insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato) values ('$oc', 'denuncia', '$DENUNCIA', '$CASA', 'outro', 'Relato sintético');
    insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id) values ('$oc', '$vaga')" >/dev/null
}
reexibir() { echo "begin; set local frila.agendador_secret = 'segredo-da-corrida'; select privado.operacao_moderar_conteudo('$1', 'reexibir', 'Justificativa sintética da corrida', '$EQUIPE') is not null; select pg_sleep($2); commit;"; }
oculta() { um "select privado.vaga_oculta('$1')"; }
for rodada in $(seq 1 "$RODADAS"); do
  vaga_oculta_denunciada
  if (( rodada % 2 )); then
    if disputa "$(separar "$oc" 0.5)" "$(reexibir "$vaga" 0)" 2>/dev/null; then falhou "separação × reexibir, rodada $rodada: a vaga voltou"; continue; fi
    grep -q 'conteudo_em_denuncia' "$TMP/dois" || falhou "separação × reexibir, rodada $rodada: a recusa não foi a esperada: $(head -2 "$TMP/dois")"
    quer="t"
  else
    disputa "$(reexibir "$vaga" 0.5)" "$(separar "$oc" 0)" || { falhou "reexibir × separação, rodada $rodada: erro"; continue; }
    quer="f"
  fi
  fim=$(oculta "$vaga"); [ "$fim" = "$quer" ] || falhou "separação × reexibir, rodada $rodada: oculta=$fim (queria $quer)"
done
[ "$falhas" = "$antes" ] && echo "✓ separação × reexibir: $RODADAS disputas, com caso separado a vaga não volta"

antes=$falhas
vaga_oculta_denunciada; vaga_a=$vaga; oc_a=$oc
vaga_oculta_denunciada; vaga_b=$vaga; oc_b=$oc
um "with e as (insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em) values ('foto_perfil', gen_random_uuid(), '{}', now()) returning id)
    update privado.denuncia_detalhe d set escondido_id = e.id from e where d.ocorrencia_id in ('$oc_a', '$oc_b')" >/dev/null
echo "begin; select 1 from public.vaga where id = '$vaga_b' for update; select pg_sleep(3); commit;" | psql > "$TMP/um" 2>&1 &
sleep 0.5
if echo "begin; set local lock_timeout = '1s'; select privado.operacao_separar_denuncia('$oc_a', 'Justificativa sintética da corrida', '$EQUIPE', true); commit;" | psql > "$TMP/dois" 2>&1; then
  falhou "conteúdo dividido: separou sem esperar a vaga da outra denúncia ($vaga_a)"
else
  grep -q 'lock timeout' "$TMP/dois" || falhou "conteúdo dividido: erro inesperado: $(head -2 "$TMP/dois")"
fi
wait
[ "$falhas" = "$antes" ] && echo "✓ conteúdo dividido: separar uma denúncia espera também a vaga da outra"
exit $((falhas > 0))
