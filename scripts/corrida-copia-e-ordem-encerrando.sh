#!/usr/bin/env bash
# Corridas da cópia à mão com a ordem sendo encerrada (20261225416000 e 20261225419000), com duas conexões de verdade, só no
# banco local. Uma sessão encerra a ordem e demora a confirmar; a outra pede a cópia do perfil, a leitura do texto escondido ou
# a cópia dele. A segunda espera e, confirmado o encerramento, recebe ordem inexistente, sem gravar nada.
# E a leitura da guarda parada entre a contagem e a entrega, enquanto outra pessoa copia o trecho de outra denúncia: quem tem
# relação com aquela denúncia não o recebe, e o registro diz o número do que foi entregue.
# Uso: [DB_CONTAINER=…] ./scripts/corrida-copia-e-ordem-encerrando.sh
set -uo pipefail
DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
M="c0$(printf %06d $(( (RANDOM % 90000) + 10000 )))-0000-4000-8000-0000000000"
EQUIPE="${M}01" ALVO="${M}02" AUTOR="${M}03" PROF="${M}04" A="${M}05" B="${M}06" ESC="${M}07" OUTRA="${M}08"
falha=0
# Nada fica para as outras provas.
limpar() {
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; rode supabase db reset" >&2
begin;
set local session_replication_role = 'replica';
drop trigger if exists corrida_pausa on privado.guarda_da_apuracao_leitura;
drop function if exists privado.corrida_pausa();
delete from privado.guarda_da_apuracao_leitura where operador_id in ('$EQUIPE', '$OUTRA');
delete from privado.equipe_passagem where ocorrencia_id = '$B';
delete from privado.equipe_caso where ocorrencia_id = '$B';
create temp table ordens on commit drop as select id from privado.ordem_de_autoridade where alvo_id = '$A';
delete from privado.guarda_da_apuracao where ordens && array(select id from ordens);
delete from privado.copia_manual_do_perfil where ordem_id in (select id from ordens);
delete from privado.leitura_do_escondido where ordem_id in (select id from ordens);
delete from privado.copia_do_perfil_incompleta where ordem_id in (select id from ordens);
delete from privado.ordem_de_autoridade where id in (select id from ordens);
delete from privado.denuncia_detalhe where ocorrencia_id in ('$A', '$B');
delete from public.ocorrencia where id in ('$A', '$B');
delete from privado.conteudo_escondido where id = '$ESC';
delete from public.profissional where id = '$PROF';
delete from privado.conta_equipe where usuario_id in ('$EQUIPE', '$OUTRA');
delete from public.usuario where id in ('$EQUIPE', '$ALVO', '$AUTOR', '$OUTRA');
delete from auth.users where id in ('$EQUIPE', '$ALVO', '$AUTOR', '$OUTRA');
commit;
SQL
}
trap limpar EXIT
psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 2; }
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', x::uuid, 'authenticated', 'authenticated', x || '@corrida.invalid', now(), now(), false, false
  from unnest(array['$EQUIPE', '$ALVO', '$AUTOR', '$OUTRA']) x;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select x::uuid, 'profissional', 'Conta Sintética', x || '@corrida.invalid', '1990-01-01', '2026-11-13', now() from unnest(array['$EQUIPE', '$ALVO', '$AUTOR', '$OUTRA']) x;
insert into privado.conta_equipe (usuario_id) values ('$EQUIPE'), ('$OUTRA');
insert into public.profissional (id, usuario_id, ponto_base, apresentacao) values ('$PROF', '$ALVO', 'POINT(-47.8822 -15.7852)', 'texto de hoje');
insert into privado.conteudo_escondido (id, conteudo, referencia, original) values ('$ESC', 'texto_perfil', '$PROF', '{"apresentacao": "texto escondido"}');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado) values ('$A', 'denuncia', '$AUTOR', '$ALVO', 'assedio', 'app', now(), 'Encerrada na corrida');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem) values ('$B', 'denuncia', '$AUTOR', '$ALVO', 'assedio', 'app');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo) values ('$A', 'texto_perfil');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id) values ('$B', 'texto_perfil', '$ESC');
delete from privado.impressao_do_perfil where ocorrencia_id = '$A';
SQL
# corre <nome> <comando SQL da segunda sessão, com :ordem>
corre() {
  local ordem saida antes depois um marca="corrida_$RANDOM$RANDOM" i
  ordem=$(psql -c "select privado.operacao_marcar_ordem('ocorrencia', '$A', 'oficio sintetico', null, '$EQUIPE')" </dev/null) || { echo "  ✗ $1: não marcou" >&2; falha=1; return; }
  if [ "$1" = "a cópia do texto escondido" ]; then
    psql -c "select count(*) from privado.operacao_ver_escondido('$ordem', '$B', 'corrida sintetica', '$EQUIPE', '$ESC')" </dev/null >/dev/null
  fi
  antes=$(psql -c "select count(*) from privado.guarda_da_apuracao where '$ordem' = any (ordens)" </dev/null)
  # A primeira sessão encerra, avisa pelo nome e só confirma quando for ela a bloquear a segunda.
  psql >/dev/null <<SQL &
begin;
select privado.operacao_encerrar_ordem('$ordem', '$EQUIPE');
set application_name = '${marca}_encerrou';
do \$e\$
begin
  for i in 1..400 loop
    perform pg_stat_clear_snapshot();
    if exists (select 1 from pg_stat_activity a where a.application_name = '${marca}_segunda' and pg_backend_pid() = any (pg_blocking_pids(a.pid))) then
      return;
    end if;
    perform pg_sleep(0.05);
  end loop;
  raise exception 'a segunda sessão não ficou bloqueada pela primeira';
end \$e\$;
commit;
SQL
  um=$!
  for i in $(seq 1 200); do
    [ "$(psql -c "select count(*) from pg_stat_activity where application_name = '${marca}_encerrou'" </dev/null)" = 1 ] && break
    sleep 0.05
  done
  saida=$(psql -c "set application_name = '${marca}_segunda'" -c "${2//:ordem/$ordem}" </dev/null 2>&1) && { echo "  ✗ $1: passou com a ordem sendo encerrada" >&2; falha=1; }
  wait "$um" || { echo "  ✗ $1: o encerramento falhou, ou não foi ele que segurou a segunda sessão" >&2; falha=1; }
  grep -qF nao_encontrado <<<"$saida" || { printf '  ✗ %s: resposta inesperada: %s\n' "$1" "$saida" >&2; falha=1; }
  depois=$(psql -c "select count(*) from privado.guarda_da_apuracao where '$ordem' = any (ordens)" </dev/null)
  [ "$antes" = "$depois" ] || { echo "  ✗ $1: gravou na guarda" >&2; falha=1; }
  [ "$falha" = 0 ] && echo "  ✓ $1: esperou o encerramento, que era quem a segurava, e recusou"
}
corre "a cópia do perfil" "select privado.operacao_copiar_perfil_na_ordem(':ordem', 'corrida sintetica', '$EQUIPE', null, 'perfil_de_hoje')"
corre "a leitura do texto escondido" "select count(*) from privado.operacao_ver_escondido(':ordem', '$B', 'corrida sintetica', '$EQUIPE', gen_random_uuid())"
corre "a cópia do texto escondido" "select privado.operacao_copiar_escondido_na_ordem(':ordem', '$B', '{1}', 'corrida sintetica', '$EQUIPE', 'texto_escondido', '$ESC')"

# A leitura da guarda parada entre a contagem e a entrega. A pausa é um gatilho no registro da leitura, só para esta pessoa.
TRAVA=$(( 421000 + RANDOM ))
leitura_parada() {
  local ordem lido linhas entregues
  ordem=$(psql -c "select privado.operacao_marcar_ordem('ocorrencia', '$A', 'oficio sintetico', null, '$EQUIPE')" </dev/null) || { echo "  ✗ leitura da guarda: não marcou" >&2; falha=1; return; }
  psql >/dev/null <<SQL || { echo "  ✗ leitura da guarda: não montei" >&2; falha=1; return; }
select privado.operacao_copiar_perfil_na_ordem('$ordem', 'corrida sintetica', '$EQUIPE', null, 'perfil_de_hoje') ->> 'confirmacao' as codigo \gset
select privado.operacao_copiar_perfil_na_ordem('$ordem', 'corrida sintetica', '$EQUIPE', :'codigo', 'perfil_de_hoje');
insert into privado.equipe_caso (ocorrencia_id) values ('$B') on conflict do nothing;
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values ('$B', '$OUTRA', 'conheco') on conflict do nothing;
create or replace function privado.corrida_pausa() returns trigger language plpgsql as \$f\$
begin
  perform pg_advisory_xact_lock($TRAVA);
  return null;
end \$f\$;
create trigger corrida_pausa after insert on privado.guarda_da_apuracao_leitura for each row
  when (new.operador_id = '$OUTRA') execute function privado.corrida_pausa();
SQL
  psql >/dev/null <<SQL &
select pg_advisory_lock($TRAVA);
do \$e\$
begin
  for i in 1..200 loop
    exit when exists (select 1 from pg_locks where locktype = 'advisory' and not granted and objid = $TRAVA);
    perform pg_sleep(0.05);
  end loop;
  if not exists (select 1 from pg_locks where locktype = 'advisory' and not granted and objid = $TRAVA) then
    raise exception 'a leitura não chegou à pausa';
  end if;
end \$e\$;
select count(*) from privado.operacao_ver_escondido('$ordem', '$B', 'corrida sintetica', '$EQUIPE', '$ESC');
select privado.operacao_copiar_escondido_na_ordem('$ordem', '$B', '{1}', 'corrida sintetica', '$EQUIPE', 'texto_escondido', '$ESC');
-- A pausa só se solta com a peça da outra denúncia já gravada.
do \$p\$
begin
  if not exists (select 1 from privado.guarda_da_apuracao g where '$ordem' = any (g.ordens) and g.origem = 'perfil' and g.dados ->> 'apresentacao' = 'texto escondido') then
    raise exception 'a cópia concorrente não criou a peça';
  end if;
end \$p\$;
select pg_advisory_unlock($TRAVA);
SQL
  local outra=$!
  sleep 1
  lido=$(psql -c "select dados::text from privado.operacao_ler_guarda('$ordem', 'corrida sintetica', '$OUTRA')" </dev/null 2>&1) || true
  wait "$outra" || { echo "  ✗ leitura da guarda: a sessão da cópia falhou" >&2; falha=1; }
  entregues=$(grep -c profissional_id <<<"$lido" || true)
  linhas=$(psql -c "select linhas from privado.guarda_da_apuracao_leitura where operador_id = '$OUTRA' order by id desc limit 1" </dev/null)
  if grep -qF "texto escondido" <<<"$lido"; then echo "  ✗ leitura da guarda: entregou o trecho da outra denúncia a quem tem relação com ela" >&2; falha=1
  elif [ "$entregues" != 1 ] || [ "$linhas" != 1 ]; then printf '  ✗ leitura da guarda: entregou %s e anotou %s (esperava 1 e 1): %s\n' "$entregues" "$linhas" "$lido" >&2; falha=1
  else echo "  ✓ a leitura da guarda parada no meio: entregou e anotou só o que conferiu"; fi
}
leitura_parada
exit $falha
