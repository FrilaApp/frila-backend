#!/usr/bin/env bash
# Corrida da limpeza de 5 anos (20261225409000 e 20261225415000). O pgTAP roda numa sessão só.
# Duas guardas, cada uma nas duas ordens, com quem chega primeiro segurando a transação até o outro parar nele ou terminar:
# 1. contestação, que trava o conteúdo. Com a equipe na frente, a rotina não espera, deixa o registro e o conta em
#    `decisoes_para_depois`; com a rotina na frente, a equipe espera e já não acha o registro.
# 2. ordem de autoridade, que não toca no conteúdo. Com a equipe na frente, a rotina espera, confere de novo e deixa o
#    registro; com a rotina na frente, a equipe espera e a ordem entra depois.
# Grava dado sintético no banco LOCAL e apaga no fim.
# A ordem fica no banco, encerrada: rode num banco que será recriado. A contagem da rotina é do banco inteiro: a base tem de
# estar sem outro registro vencido.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

[ -n "${DB_CONTAINER:-}" ] || { echo "Diga o banco: DB_CONTAINER=<contêiner> $0" >&2; exit 2; }
DB=$DB_CONTAINER
. scripts/lib-banco-local.sh
docker_local || exit 2
travar_uso "$DB" || exit 2
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

U=c0e1a059-0000-4000-8000-000000000001
P=c0e1a059-0000-4000-8000-000000000002
R=c0e1a059-0000-4000-8000-000000000003
O=c0e1a059-0000-4000-8000-000000000004
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}
TMP=$(mktemp -d)
limpar() {
  psql >/dev/null <<SQL
delete from privado.conteudo_escondido where id = '$R';
delete from privado.ordem_de_autoridade where criada_por = '$O';
delete from privado.conta_equipe where usuario_id = '$O';
delete from public.profissional where id = '$P';
delete from public.usuario where id in ('$U', '$O');
delete from auth.users where id in ('$U', '$O');
SQL
}
trap '{ exec 6>&- 7>&-; } 2>/dev/null; limpar; rm -rf "$TMP"; soltar_uso' EXIT
trap '' PIPE
. scripts/lib-corrida-sessoes.sh
limpar || exit 2

psql >/dev/null <<SQL || exit 1
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$U', 'authenticated', 'authenticated', 'prof@corrida1059.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values ('$U', 'profissional', 'Conta Sintética', 'prof@corrida1059.invalid', '+5561999005901', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values ('$P', '$U', 'POINT(-47.8822 -15.7852)');
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$O', 'authenticated', 'authenticated', 'equipe@corrida1059.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values ('$O', 'profissional', 'Conta Sintética', 'equipe@corrida1059.invalid', '+5561999005902', '1990-01-01', '2026-11-13', now());
insert into privado.conta_equipe (usuario_id) values ('$O');
SQL
registro() {
  psql >/dev/null <<SQL
delete from privado.conteudo_escondido where id = '$R';
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em)
values ('$R', 'texto_perfil', '$P', '{}', now() - interval '6 years', 'manter', 'Motivo sintético da decisão', now() - interval '6 years',
        '$U', now() - interval '6 years');
SQL
}
resta() { psql -c "select count(*) from privado.conteudo_escondido where id = '$R'" </dev/null; }
# O que cada lado faz dentro da transação dele. A rotina diz quantos apagou e quantos deixou para depois.
ROTINA="select 'apagou:' || privado.apagar_decisoes_vencidas(); select 'depois:' || current_setting('frila.decisoes_para_depois'); select 'fim';"
CONTESTACAO="select privado.travar_conteudo('texto_perfil', '$P'); insert into privado.contestacao_da_retirada (escondido_id, ate, marcada_em, marcada_por, motivo) values ('$R', now() + interval '30 days', now(), '$U', 'Contestação sintética'); select 'fim';"
ORDEM="select privado.operacao_marcar_ordem('conta', '$U', 'oficio sintetico da corrida', null, '$O', array['vaga']); select 'fim';"
encerrar_ordens() {
  psql -c "update privado.ordem_de_autoridade set encerrada_em = now(), encerrada_por = '$O' where criada_por = '$O' and encerrada_em is null" </dev/null >/dev/null
}
mostrar() { printf -- '    equipe: %s\n    rotina: %s\n' "$(sessao_saida "$1" | grep -v '^pid:' | tr '\n' ' ')" "$(sessao_saida "$2" | grep -v '^pid:' | tr '\n' ' ')"; }

# A equipe na frente (sessão a); a rotina (sessão b) chega com a transação dela aberta.
equipe_na_frente() {  # equipe_na_frente <o que grava> <como a rotina fica: passou|parada> <deixados para depois> <o quê>
  echo "$4, a equipe na frente:"
  registro || exit 1
  sessao_abre a || exit 1; sessao_abre b || exit 1
  sessao_manda a 'begin;'; sessao_manda a "$1"
  sessao_ate a '^fim$' || { echo "a equipe não gravou: $(sessao_saida a)" >&2; exit 1; }
  sessao_manda b 'begin;'; sessao_manda b "$ROTINA"
  sessao_parou_em b a '^fim$'
  exigir "$PAROU" "$2" "a rotina $([ "$2" = parada ] && echo 'para na equipe' || echo 'termina sem esperar')"
  exigir "$(sessao_aberta a && echo aberta || echo fechada)" aberta "com a equipe ainda dentro da transação dela"
  sessao_manda a 'commit;'; sessao_fecha a; exigir "$SAIDA" 0 "a equipe grava"
  sessao_ate b '^fim$'; sessao_manda b 'commit;'; sessao_fecha b; exigir "$SAIDA" 0 "a rotina termina"
  exigir "$(sed -n 's/^apagou://p' "$TMP/b.out")" 0 "a rotina não apaga nada"
  exigir "$(sed -n 's/^depois://p' "$TMP/b.out")" "$3" "e deixa $3 para depois"
  exigir "$(resta)" 1 "o registro continua"
  mostrar a b
}
# A rotina na frente (sessão b); a equipe (sessão a) chega com a guarda.
rotina_na_frente() {  # rotina_na_frente <o que a equipe grava> <o que a equipe lê: gravou|sem_registro> <o quê>
  echo "$3, a rotina na frente:"
  registro || exit 1
  sessao_abre b || exit 1; sessao_abre a || exit 1
  sessao_manda b 'begin;'; sessao_manda b "$ROTINA"
  sessao_ate b '^fim$' || { echo "a rotina não terminou: $(sessao_saida b)" >&2; exit 1; }
  sessao_manda a 'begin;'; sessao_manda a "$1"
  sessao_parou_em a b '^fim$'
  exigir "$PAROU" parada "a equipe para na rotina"
  exigir "$(sessao_aberta b && echo aberta || echo fechada)" aberta "com a rotina ainda dentro da transação dela"
  sessao_manda b 'commit;'; sessao_fecha b; exigir "$SAIDA" 0 "a rotina termina"
  if [ "$2" = gravou ]; then
    sessao_ate a '^fim$'; sessao_manda a 'commit;'; sessao_fecha a; exigir "$SAIDA" 0 "a equipe grava depois"
  else
    sessao_fecha a
    exigir "$(grep -c 'violates foreign key constraint' "$TMP/a.out")" 1 "a equipe já não acha o registro"
    exigir "$([ "$SAIDA" != 0 ] && echo recusada || echo aceita)" recusada "e o comando dela é recusado"
  fi
  exigir "$(sed -n 's/^apagou://p' "$TMP/b.out")" 1 "a rotina apaga o registro"
  exigir "$(resta)" 0 "e ele já não está"
  mostrar a b
}

equipe_na_frente "$CONTESTACAO" passou 1 contestação
# A resposta é antiga: resposta recente pode segurar o registro por conta própria.
psql -c "update privado.contestacao_da_retirada set respondida_em = now() - interval '5 years 1 day', respondida_por = '$U' where escondido_id = '$R'" </dev/null >/dev/null
exigir "$(psql -c "select privado.apagar_decisoes_vencidas()" </dev/null)" 1 "respondida a contestação, sai"
exigir "$(resta)" 0 "e o registro já não está"
rotina_na_frente "$CONTESTACAO" sem_registro contestação

equipe_na_frente "$ORDEM" parada 0 "ordem de autoridade"
encerrar_ordens
exigir "$(psql -c "select privado.apagar_decisoes_vencidas()" </dev/null)" 1 "encerrada a ordem, sai"
rotina_na_frente "$ORDEM" gravou "ordem de autoridade"
encerrar_ordens

[ "$falha" = 0 ] && echo "corrida da limpeza: ok" || echo "corrida da limpeza: FALHOU" >&2
exit "$falha"
