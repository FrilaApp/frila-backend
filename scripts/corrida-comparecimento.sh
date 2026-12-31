#!/usr/bin/env bash
# Corridas do comparecimento no perfil (20261225435000). O pgTAP roda numa sessão só e não vê uma transação esperar pela outra.
#
# A. Duas confirmações de presença da mesma pessoa, em duas casas, ao mesmo tempo.
# B. Uma confirmação enquanto o fechamento em lote lança uma falta da mesma pessoa.
# C. Uma confirmação enquanto uma denúncia grave suspende a falta de uma desistência.
# Em cada uma, o perfil tem de ficar igual ao histórico somado aos turnos vivos.
#
# Só num banco LOCAL que se joga fora: cria os dados e não os apaga.
#
# Uso: DB_CONTAINER=<contêiner> BANCO=<banco de prova> ./scripts/corrida-comparecimento.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

[ -n "${DB_CONTAINER:-}" ] && [ -n "${BANCO:-}" ] || { echo "Uso: DB_CONTAINER=<contêiner> BANCO=<banco de prova> $0" >&2; exit 2; }
[[ "$BANCO" =~ ^[a-z_][a-z0-9_]*$ && "$BANCO" != postgres ]] || { echo "BANCO tem de ser um banco de prova, nunca o postgres" >&2; exit 2; }
DB=$DB_CONTAINER
. scripts/lib-banco-local.sh
banco_local || exit 2

# Três prazos: de trava e de comando no servidor, e um por fora, no cliente.
PRAZOS='-c lock_timeout=10s -c statement_timeout=45s'
# sessao <agora> : uma conexão, com o relógio de teste dela. `exec`: em segundo plano, o processo é o do cliente.
sessao() { (exec docker exec -i -e PGOPTIONS="-c frila.agora=$1 $PRAZOS" "$DB" psql -U postgres -d "$BANCO" -X -q -t -A -v ON_ERROR_STOP=1); }
em_fundo() { exec docker exec -i -e PGOPTIONS="-c frila.agora=$1 $PRAZOS" "$DB" psql -U postgres -d "$BANCO" -X -q -t -A -v ON_ERROR_STOP=1; }
esperar() {  # esperar <pid aberto aqui> <segundos>
  local i
  for ((i = 0; i < $2 * 10; i++)); do
    kill -0 "$1" 2>/dev/null || { wait "$1"; return; }
    sleep 0.1
  done
  kill "$1" 2>/dev/null
  for ((i = 0; i < 20; i++)); do
    kill -0 "$1" 2>/dev/null || break
    sleep 0.1
  done
  kill -0 "$1" 2>/dev/null && kill -KILL "$1" 2>/dev/null
  wait "$1" 2>/dev/null
  return 124
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado "%s", veio "%s"\n' "$3" "$2" "$1" >&2; falha=1; fi
}

RUN=$(( (RANDOM % 9000) + 1000 ))   # marca desta execução
id() { printf 'ca%04d00-0000-4000-8000-%012d' "$RUN" "$1"; }
EQUIPE=$(id 1) CONTRATANTE=$(id 2)
P1=$(id 3) P2=$(id 4) P3=$(id 5)          # contas
R1=$(id 13) R2=$(id 14) R3=$(id 15)       # perfis
ANTES='2027-03-01T12:00:00+00'
DEPOIS='2027-03-02T19:00:00+00'
LOTE='2027-03-04T19:00:00+00'

# Cada linha: número, perfil, dia do turno, com chegada (s/n). Cada vaga tem a sua casa, sem ninguém na equipe.
TURNOS="(1, '$R1', 1, 's'), (2, '$R1', 1, 's'), (3, '$R1', 1, 'n'),
        (4, '$R2', 1, 's'), (5, '$R2', 3, 'n'),
        (6, '$R3', 1, 's'), (7, '$R3', 1, 'n')"

sessao "$ANTES" >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 1; }
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated', x.id || '@corrida.invalid', now(), now(), false, false
  from unnest(array['$EQUIPE', '$CONTRATANTE', '$P1', '$P2', '$P3']::uuid[]) x (id);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select x.id, x.perfil::public.perfil_conta, 'Conta Sintética', x.id || '@corrida.invalid', '+556199$RUN' || lpad(x.n::text, 2, '0'),
       '1990-01-01', '2026-11-13', now()
  from (values (1, '$EQUIPE'::uuid, 'contratante'), (2, '$CONTRATANTE'::uuid, 'contratante'), (3, '$P1'::uuid, 'profissional'),
               (4, '$P2'::uuid, 'profissional'), (5, '$P3'::uuid, 'profissional')) x (n, id, perfil);
insert into privado.conta_equipe (usuario_id) values ('$EQUIPE');
insert into public.profissional (id, usuario_id, ponto_base)
select p.r::uuid, p.u::uuid, 'POINT(-47.8822 -15.7852)' from (values ('$R1', '$P1'), ('$R2', '$P2'), ('$R3', '$P3')) p (r, u);
-- Um turno já expurgado de cada um: o perfil soma o histórico.
insert into privado.profissional_reputacao_expurgada (profissional_id, turnos_realizados, presencas, faltas)
select r::uuid, 1, 1, 0 from unnest(array['$R1', '$R2', '$R3']) r;

create temp table t on commit drop as
  select x.n, x.perfil::uuid as perfil, x.dia, x.chegada,
         ('ca${RUN}01-0000-4000-8000-' || lpad(x.n::text, 12, '0'))::uuid as casa,
         ('ca${RUN}02-0000-4000-8000-' || lpad(x.n::text, 12, '0'))::uuid as vaga,
         ('ca${RUN}05-0000-4000-8000-' || lpad(x.n::text, 12, '0'))::uuid as posicao,
         ('ca${RUN}09-0000-4000-8000-' || lpad(x.n::text, 12, '0'))::uuid as turno,
         -- Uma hora para cada turno: a mesma pessoa não tem dois ao mesmo tempo.
         timestamptz '2027-03-01 08:00:00+00' + make_interval(days => x.dia - 1, hours => x.n) as inicio
    from (values $TURNOS) x (n, perfil, dia, chegada);
insert into public.estabelecimento (id, nome, tipo, endereco, ponto, regiao_administrativa, documento_liberado_em, documento_liberado_tipo, sem_membros_em)
select casa, 'Casa Sintética', 'food_service', 'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', now(), 'cnpj', now() from t;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, estado, chave_cliente, publicado_por, publicado_em)
select vaga, casa, (select id from public.funcao where nome = 'garçom'), inicio, inicio + interval '1 hour', 'Rua Sintética',
       'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe', 'urgencia', 'publicada', gen_random_uuid(),
       '$CONTRATANTE', privado.agora() from t;
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select posicao, vaga, 'confirmada', perfil, privado.agora() - interval '5 days', inicio, inicio + interval '1 hour' from t;
insert into public.turno (id, posicao_id, verificacao, valor_acordado_centavos, checkin_em, checkin_tipo)
select turno, posicao, 'pendente', 15000, case when chegada = 's' then inicio end,
       case when chegada = 's' then 'manual'::public.tipo_registro end from t;
-- O turno 7 é uma desistência em cima da hora: é a falta que uma denúncia grave, feita em até 24 h, suspende.
update public.posicao set estado = 'cancelada', falta = true where id = (select posicao from t where n = 7);
update public.turno set verificacao = 'nao_verificado' where id = (select turno from t where n = 7);
insert into public.ocorrencia (tipo, posicao_id, turno_id, usuario_id, autor_id, motivo, criada_em)
select 'cancelamento', posicao, turno, '$P3', '$P3', 'Desistência sintética', inicio - interval '1 hour' from t where n = 7;
commit;
SQL
# O fechamento da rotina: chegadas sem confirmação ficam não verificadas, e quem não chegou fica com falta.
sessao "$DEPOIS" >/dev/null <<<'select privado.fechar_turnos_passados();' || { echo "o fechamento falhou" >&2; exit 1; }

pos() { printf 'ca%s05-0000-4000-8000-%012d' "$RUN" "$1"; }
confirma() { printf "select privado.operacao_confirmar_presenca('%s', 'Corrida sintética do roteiro', '%s');" "$(pos "$1")" "$EQUIPE"; }

# corrida <agora> <primeira> <segunda>: a primeira age e segura o commit 2 s; a segunda chega no meio.
corrida() {
  em_fundo "$1" >/dev/null 2>"$TMP/1.err" <<<"begin; $2 select pg_sleep(2); commit;" &
  local um=$! dois antes depois
  sleep 0.7
  antes=$(python3 -c 'import time; print(time.time())')
  em_fundo "$1" >/dev/null 2>"$TMP/2.err" <<<"$3" &
  dois=$!
  esperar "$dois" 60 || { echo "  ✗ a segunda sessão falhou ou passou do prazo: $(head -3 "$TMP/2.err")" >&2; falha=1; }
  depois=$(python3 -c 'import time; print(time.time())')
  esperar "$um" 60 || { echo "  ✗ a primeira sessão falhou ou passou do prazo: $(head -3 "$TMP/1.err")" >&2; falha=1; }
  ESPEROU=$(python3 -c "print('sim' if $depois - $antes >= 1 else 'nao')")
}

# O que o perfil diz, e o que ele teria de dizer: o histórico somado aos turnos vivos.
perfil() {
  sessao "$2" <<<"select turnos_realizados || ' ' || coalesce(taxa_comparecimento::text, '-') from public.profissional where id = '$1';"
}
fonte() {
  sessao "$2" <<SQL
with v as (select count(*) n from public.turno t join public.posicao p on p.id = t.posicao_id
            where p.profissional_id = '$1' and t.verificacao = 'verificado' and (p.estado <> 'confirmada' or p.fim_em <= privado.agora())),
     f as (select count(*) n from public.posicao p where p.profissional_id = '$1' and p.falta and not privado.falta_suspensa(p.id)),
     h as (select coalesce(sum(presencas), 0) v, coalesce(sum(faltas), 0) f from privado.profissional_reputacao_expurgada where profissional_id = '$1')
select (v.n + h.v) || ' ' || coalesce(round((v.n + h.v)::numeric / nullif(v.n + h.v + f.n + h.f, 0), 3)::text, '-') from v, f, h;
SQL
}
confere() {  # confere <perfil> <agora> <esperado> <cenário>
  exigir "$ESPEROU" sim "$4: a segunda sessão esperou a primeira"
  exigir "$(fonte "$1" "$2")" "$3" "$4: o histórico somado aos turnos vivos"
  exigir "$(perfil "$1" "$2")" "$3" "$4: o perfil"
}

echo "▸ A. duas confirmações da mesma pessoa"
corrida "$DEPOIS" "$(confirma 1)" "$(confirma 2)"
confere "$R1" "$DEPOIS" "3 0.750" A

echo "▸ B. confirmação e fechamento em lote"
corrida "$LOTE" "$(confirma 4)" "select privado.fechar_turnos_passados();"
confere "$R2" "$LOTE" "2 0.667" B

echo "▸ C. confirmação e denúncia da própria falta"
corrida "$DEPOIS" "$(confirma 6)" "insert into public.ocorrencia (tipo, autor_id, turno_id, motivo, relato, origem, criada_em)
  values ('denuncia', '$P3', 'ca${RUN}09-0000-4000-8000-000000000007', 'assedio', 'Relato sintético', 'app', '2027-03-01T15:00:00+00');"
confere "$R3" "$DEPOIS" "2 1.000" C

exit "$falha"
