#!/usr/bin/env bash
# Corridas da cópia à mão com a ordem sendo encerrada (20261225416000 e 20261225419000), com duas conexões de verdade, só no
# banco local. Uma sessão encerra a ordem e demora a confirmar; a outra pede a cópia do perfil, a leitura do texto escondido ou
# a cópia dele. A segunda espera e, confirmado o encerramento, recebe ordem inexistente, sem gravar nada.
# Uso: [DB_CONTAINER=…] ./scripts/corrida-copia-e-ordem-encerrando.sh
set -uo pipefail
DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
M="c0$(printf %06d $(( (RANDOM % 90000) + 10000 )))-0000-4000-8000-0000000000"
EQUIPE="${M}01" ALVO="${M}02" AUTOR="${M}03" PROF="${M}04" A="${M}05" B="${M}06" ESC="${M}07"
falha=0
# Nada fica para as outras provas.
limpar() {
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; rode supabase db reset" >&2
begin;
set local session_replication_role = 'replica';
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
delete from privado.conta_equipe where usuario_id = '$EQUIPE';
delete from public.usuario where id in ('$EQUIPE', '$ALVO', '$AUTOR');
delete from auth.users where id in ('$EQUIPE', '$ALVO', '$AUTOR');
commit;
SQL
}
trap limpar EXIT
psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 2; }
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', x::uuid, 'authenticated', 'authenticated', x || '@corrida.invalid', now(), now(), false, false
  from unnest(array['$EQUIPE', '$ALVO', '$AUTOR']) x;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select x::uuid, 'profissional', 'Conta Sintética', x || '@corrida.invalid', '1990-01-01', '2026-11-13', now() from unnest(array['$EQUIPE', '$ALVO', '$AUTOR']) x;
insert into privado.conta_equipe (usuario_id) values ('$EQUIPE');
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
  local ordem saida antes depois
  ordem=$(psql -c "select privado.operacao_marcar_ordem('ocorrencia', '$A', 'oficio sintetico', null, '$EQUIPE')" </dev/null) || { echo "  ✗ $1: não marcou" >&2; falha=1; return; }
  if [ "$1" = "a cópia do texto escondido" ]; then
    psql -c "select count(*) from privado.operacao_ver_escondido('$ordem', '$B', 'corrida sintetica', '$EQUIPE', '$ESC')" </dev/null >/dev/null
  fi
  antes=$(psql -c "select count(*) from privado.guarda_da_apuracao where '$ordem' = any (ordens)" </dev/null)
  psql -c "begin; select privado.operacao_encerrar_ordem('$ordem', '$EQUIPE'); select pg_sleep(3); commit" </dev/null >/dev/null &
  sleep 1
  saida=$(psql -c "${2//:ordem/$ordem}" </dev/null 2>&1) && { echo "  ✗ $1: passou com a ordem sendo encerrada" >&2; falha=1; }
  wait
  grep -qF nao_encontrado <<<"$saida" || { printf '  ✗ %s: resposta inesperada: %s\n' "$1" "$saida" >&2; falha=1; }
  depois=$(psql -c "select count(*) from privado.guarda_da_apuracao where '$ordem' = any (ordens)" </dev/null)
  [ "$antes" = "$depois" ] || { echo "  ✗ $1: gravou na guarda" >&2; falha=1; }
  [ "$falha" = 0 ] && echo "  ✓ $1: esperou o encerramento e recusou"
}
corre "a cópia do perfil" "select privado.operacao_copiar_perfil_na_ordem(':ordem', 'corrida sintetica', '$EQUIPE', null, 'perfil_de_hoje')"
corre "a leitura do texto escondido" "select count(*) from privado.operacao_ver_escondido(':ordem', '$B', 'corrida sintetica', '$EQUIPE', gen_random_uuid())"
corre "a cópia do texto escondido" "select privado.operacao_copiar_escondido_na_ordem(':ordem', '$B', '{1}', 'corrida sintetica', '$EQUIPE', 'texto_escondido', '$ESC')"
exit $falha
