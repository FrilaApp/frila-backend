#!/usr/bin/env bash
# Quem apaga texto de vaga contra quem marca o que o segura, com duas conexões (20261225405000 e 20261225415000).
#
# Para cada rotina e cada comando do par (a tabela PARES):
#   0. só a rotina: ela tem de apagar, senão o par não prova nada;
#   1. o comando já confirmado e depois a rotina: o que ele marca tem de continuar guardado;
#   2. o comando ainda sem confirmar e a rotina no meio: o resultado tem de ser o mesmo de 1.
# Depois, a rotina diária inteira (rotina_diaria), com a marca antes dela e com a marca entrando entre dois passos.
#
# Nenhuma ordem depende de pausa: cada lado só segue depois de visto, em pg_locks e pg_blocking_pids, esperando o outro ou
# terminado sem esperar.
#
# Só no banco LOCAL. Para os agendamentos, e apaga no fim o que criou.
#
# Uso: DB_CONTAINER=<contêiner> ./scripts/corrida-travas.sh [rotina…]
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

[ -n "${DB_CONTAINER:-}" ] || { echo "Diga o banco: DB_CONTAINER=<contêiner> $0" >&2; exit 2; }
DB=$DB_CONTAINER
. scripts/lib-banco-local.sh
banco_local || exit 2
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

RUN=$(( (RANDOM % 90000) + 10000 ))   # marca desta execução
EQUIPE=$(printf 'dd%06d-0000-4000-8000-%012d' "$RUN" 1)
TMP=$(mktemp -d)
falha=0

disparo() { docker exec -e PGPASSWORD=postgres "$DB" psql -U supabase_admin -d postgres -XqAt -c 'show cron.launch_active_jobs'; }
agendador_antes=$(disparo) || { echo "sem banco local em $DB" >&2; exit 1; }
case "$agendador_antes" in on | off) ;; *) echo "não sei se os agendamentos disparam ('$agendador_antes')" >&2; exit 1 ;; esac
# shellcheck disable=SC2329  # chamada pelo trap
religar() { [ "$agendador_antes" != on ] || DB_CONTAINER="$DB" ./scripts/agendador-local.sh ligar >/dev/null; }
trap religar EXIT
trap 'exit 130' INT TERM HUP
if ! DB_CONTAINER="$DB" ./scripts/agendador-local.sh parar >/dev/null || [ "$(disparo)" != off ]; then echo "não parei os agendamentos" >&2; exit 1; fi

# shellcheck disable=SC2329  # chamada pelo trap
limpar() {
  wait 2>/dev/null
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; sobraram dados da marca $RUN (supabase db reset limpa)" >&2
drop function if exists privado.corrida_travas_$RUN(text);
drop function if exists privado.corrida_ligadas_$RUN(boolean, boolean, boolean);
drop function if exists privado.corrida_rotina_$RUN(text);
drop trigger if exists corrida_pausa_$RUN on privado.conteudo_escondido;
drop function if exists privado.corrida_pausa_$RUN();
drop function if exists privado.corrida_espera_$RUN(integer);
drop table if exists privado.corrida_sinal_$RUN;
begin;
set local session_replication_role = 'replica';  -- sem as travas de registro, e sem as cascatas: cada filha sai à mão
create temp table contas on commit drop as select id from auth.users where email like 'corrida-travas-$RUN-%';
create temp table casas on commit drop as select id from public.estabelecimento where nome = 'Casa da corrida $RUN';
create temp table vagas on commit drop as select id from public.vaga where estabelecimento_id in (select id from casas);
create temp table casos on commit drop as select id from public.ocorrencia where estabelecimento_id in (select id from casas);
do \$\$
declare t record;
begin
  for t in select n.nspname, c.relname from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
            where a.attname = 'vaga_id' and c.relkind = 'r' and not a.attisdropped and n.nspname in ('public', 'privado') loop
    execute format('delete from %I.%I where vaga_id in (select id from vagas)', t.nspname, t.relname);
  end loop;
end \$\$;
delete from privado.conteudo_escondido where referencia in (select id from vagas);
delete from privado.codigo_do_caso where escondido_id::text like 'ee0$RUN-%';
delete from privado.codigo_de_reenvio where id::text ~ '^[0f]e0$RUN-';
delete from privado.codigo_de_texto where id::text ~ '^[0f]e0$RUN-';
delete from privado.conteudo_escondido where id::text like 'ee0$RUN-%';
delete from privado.revisao_de_codigo where feito_por = '$EQUIPE';
delete from privado.guarda_da_apuracao where origem_id in (select id from vagas);
delete from privado.equipe_registro where ocorrencia_id in (select id from casos);
delete from privado.ordem_de_autoridade where alvo_id in (select id from vagas union select id from contas);
delete from privado.auditoria_ciclo where entidade_id in (select id from vagas union select id from casos);
delete from public.vaga where id in (select id from vagas);
delete from public.ocorrencia where id in (select id from casos);
delete from public.membro_estabelecimento where estabelecimento_id in (select id from casas);
delete from public.estabelecimento where id in (select id from casas);
delete from privado.conta_equipe where usuario_id in (select id from contas);
delete from public.profissional where usuario_id in (select id from contas);
delete from public.usuario where id in (select id from contas);
delete from auth.users where id in (select id from contas);
commit;
SQL
}
trap 'limpar; religar; rm -rf "$TMP"' EXIT

# O preparo de um caso: conta, casa e vaga próprias, escondidas e vencidas conforme a rotina. Devolve, separados por espaço:
# vaga, dono, protocolo da vaga inteira, do texto escondido e da retirada (ou "-").
psql >/dev/null <<SQL || { echo "não montei o preparo" >&2; exit 1; }
-- A espera pelo sinal de quem comanda a corrida. O aviso de que chegou aqui é a trava consultiva.
create table privado.corrida_sinal_$RUN (k integer primary key);
create function privado.corrida_espera_$RUN(p integer) returns void language plpgsql as \$f\$
begin
  perform pg_advisory_xact_lock($RUN, p);
  while not exists (select 1 from privado.corrida_sinal_$RUN where k = p) loop
    perform pg_sleep(0.05);
  end loop;
end \$f\$;
-- A rotina diária inteira, a mesma, com uma parada antes do passo p_portao.
do \$faz\$
declare
  v_def text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
  c_laco constant text := E'for i in 1 .. array_length(c_passos, 1) loop\\n';
begin
  if position(c_laco in v_def) = 0 then
    raise exception 'o laço da rotina diária mudou';
  end if;
  v_def := replace(v_def, 'FUNCTION privado.executar_retencao_diaria()', 'FUNCTION privado.corrida_rotina_$RUN(p_portao text)');
  v_def := replace(v_def, c_laco, c_laco || E'    if c_passos[i][1] = p_portao then perform privado.corrida_espera_$RUN(current_setting(''corrida.k'')::integer); end if;\\n');
  execute v_def;
end \$faz\$;
create function privado.corrida_travas_$RUN(p_caso text) returns text language plpgsql as \$f\$
declare
  v_dono uuid := gen_random_uuid(); v_casa uuid := gen_random_uuid(); v_vaga uuid := gen_random_uuid();
  v_eq   uuid := '$EQUIPE';
  v_fim  timestamptz := case when p_caso = 'excluir' then now() + interval '3 days' when p_caso = 'cinco_anos' then now() - interval '6 years'
                             else now() - interval '8 months' end;
  v_texto uuid; v_inteira uuid; v_retirada uuid; v_reg uuid; v_oc uuid;
begin
  insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
  values ('00000000-0000-0000-0000-000000000000', v_dono, 'authenticated', 'authenticated', 'corrida-travas-$RUN-' || v_dono || '@frila.test', now(), now(), false, false);
  insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
  values (v_dono, 'contratante', 'Pessoa Sintética', 'corrida-travas-$RUN-' || v_dono || '@frila.test', '1990-01-01', '2026-11-13', now());
  insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
  values (v_casa, 'Casa da corrida $RUN', '99' || lpad(trunc(random() * 1e12)::bigint::text, 12, '0'), 'food_service', 'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
  insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (v_dono, v_casa, 'administrador');
  insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
    inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
  values (v_vaga, v_casa, (select id from public.funcao order by nome limit 1), v_fim - interval '4 hours', v_fim, 'Local sintético',
    'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, false, false, false, 'Recebe sintético', 'Traje sintético', 'Observação sintética',
    'urgencia', 'publicada', gen_random_uuid(), v_dono, now() - interval '9 months');

  if p_caso = 'endereco' then
    -- Com turno, o endereço só sai porque a equipe o marcou.
    v_oc := gen_random_uuid();
    insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
    values ('00000000-0000-0000-0000-000000000000', v_oc, 'authenticated', 'authenticated', 'corrida-travas-$RUN-' || v_oc || '@frila.test', now(), now(), false, false);
    insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
    values (v_oc, 'profissional', 'Profissional Sintético', 'corrida-travas-$RUN-' || v_oc || '@frila.test', '1990-01-01', '2026-11-13', now());
    insert into public.profissional (id, usuario_id, ponto_base) values (gen_random_uuid(), v_oc, 'POINT(-47.8822 -15.7852)');
    delete from public.posicao where vaga_id = v_vaga;
    insert into public.posicao (vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
    select v_vaga, v_fim - interval '4 hours', v_fim, 'confirmada', p.id, now() - interval '9 months' from public.profissional p where p.usuario_id = v_oc;
    insert into public.turno (posicao_id, valor_acordado_centavos, verificacao)
    select p.id, 15000, 'pendente' from public.posicao p where p.vaga_id = v_vaga;
  end if;

  if p_caso not in ('excluir', 'endereco') then
    perform privado.operacao_moderar_texto(v_vaga, 'ocultar', 'Motivo sintético da corrida', v_eq);
    select ocorrencia_id into v_texto from privado.texto_da_vaga_ocultado where vaga_id = v_vaga;
  end if;
  perform privado.operacao_moderar_conteudo(v_vaga, 'ocultar', 'Motivo sintético da corrida', v_eq);
  select ocorrencia_id into v_inteira from privado.vaga_ocultada where vaga_id = v_vaga;

  -- A denúncia da vaga, com o registro da retirada do texto: decidida há 7 meses ('retiradas', já avisada) ou mantida, com a
  -- cópia do que não voltou.
  insert into public.ocorrencia (tipo, autor_id, estabelecimento_id, motivo, relato, resolvido_em)
  values ('denuncia', v_dono, v_casa, 'outro', 'Relato sintético da corrida', now()) returning id into v_retirada;
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por,
    regra_aplicada, devolvido_em, nao_voltou, aviso_de_apagamento_em)
  values ('texto_vaga', v_vaga, '{}', now() - interval '7 months', case when p_caso = 'retiradas' then 'retirar' else 'manter' end,
    'Motivo sintético da decisão', case when p_caso = 'retiradas' then now() - interval '7 months' else now() - interval '20 days' end, v_eq,
    case when p_caso = 'retiradas' then 'ofensa' end, case when p_caso <> 'retiradas' then now() end,
    case when p_caso <> 'retiradas' then jsonb_build_object('vagas', jsonb_build_array(jsonb_build_object('id', v_vaga, 'observacoes', 'Cópia sintética'))) end,
    case when p_caso = 'retiradas' then now() - interval '8 days' end)
  returning id into v_reg;
  insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id, conteudo, escondido_id) values (v_retirada, v_vaga, 'texto_vaga', v_reg);

  if p_caso in ('vaga', 'endereco', 'cinco_anos') then
    update privado.vaga_ocultada set oculta_em = now() - interval '7 months', aviso_de_apagamento_em = now() - interval '8 days',
           endereco_no_problema = (p_caso = 'endereco') where vaga_id = v_vaga;
  end if;
  if p_caso in ('texto', 'cinco_anos') then
    update privado.texto_da_vaga_ocultado set oculto_em = now() - interval '7 months', aviso_de_apagamento_em = now() - interval '8 days'
     where vaga_id = v_vaga;
  end if;
  if p_caso = 'conta' then
    update public.usuario set estado = 'anonimizada', email = null, telefone = null, anonimizado_em = now() - interval '20 days' where id = v_dono;
  end if;
  if p_caso = 'casa' then
    delete from public.membro_estabelecimento where estabelecimento_id = v_casa;
    update public.estabelecimento set sem_membros_em = now() - interval '20 days' where id = v_casa;
  end if;
  if p_caso = 'guarda' then
    insert into privado.guarda_da_apuracao (origem, origem_id, vaga_id, dados, nunca_antes_de)
    values ('vaga', v_vaga, v_vaga, '{"responsavel_local": "Recebe sintético"}', now() - interval '1 day');
  end if;
  return concat_ws(' ', v_vaga, v_dono, v_inteira, coalesce(v_texto::text, '-'), v_retirada);
end \$f\$;
-- Duas vagas ligadas: A, de uma pessoa da casa, e B, que outra republicou a partir dela antes de o texto de A ser escondido.
-- A casa fica sem ninguém. p_limpa: A já não tem o que limpar. p_saiu: a conta de quem publicou B foi excluída. p_decisao:
-- há uma decisão de mais de 5 anos sobre o texto de A. A tem o id menor.
create function privado.corrida_ligadas_$RUN(p_limpa boolean, p_saiu boolean, p_decisao boolean) returns text language plpgsql as \$f\$
declare
  v_um uuid := gen_random_uuid(); v_dois uuid := gen_random_uuid(); v_casa uuid := gen_random_uuid();
  v_a  uuid := ('0' || substr(gen_random_uuid()::text, 2))::uuid;
  v_b  uuid := ('f' || substr(gen_random_uuid()::text, 2))::uuid;
  v_eq uuid := '$EQUIPE';
  v_fim timestamptz := now() - interval '8 months';
  u uuid;
begin
  foreach u in array array[v_um, v_dois] loop
    insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
    values ('00000000-0000-0000-0000-000000000000', u, 'authenticated', 'authenticated', 'corrida-travas-$RUN-' || u || '@frila.test', now(), now(), false, false);
    insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
    values (u, 'contratante', 'Pessoa Sintética', 'corrida-travas-$RUN-' || u || '@frila.test', '1990-01-01', '2026-11-13', now());
  end loop;
  insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
  values (v_casa, 'Casa da corrida $RUN', '99' || lpad(trunc(random() * 1e12)::bigint::text, 12, '0'), 'food_service', 'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
  insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (v_um, v_casa, 'administrador'), (v_dois, v_casa, 'administrador');
  insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
    inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em, vaga_origem_id)
  select x.id, v_casa, (select id from public.funcao order by nome limit 1), v_fim - interval '4 hours', v_fim, 'Local sintético',
    'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, false, false, false, 'Recebe sintético', 'Traje sintético', 'Observação sintética',
    'urgencia', 'publicada', gen_random_uuid(), x.quem, now() - interval '9 months', x.origem
    from (values (v_a, v_um, null::uuid), (v_b, v_dois, v_a)) x (id, quem, origem) order by x.origem nulls first;
  perform privado.operacao_moderar_texto(v_a, 'ocultar', 'Motivo sintético da corrida', v_eq);
  if p_limpa then
    update public.vaga set responsavel_local = '[removido por exclusão de conta]', traje = null, observacoes = null,
           local = '[removido por exclusão de conta]' where id = v_a;
  end if;
  if p_decisao then
    insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em)
    values ('texto_vaga', v_a, '{}', now() - interval '6 years', 'manter', 'Motivo sintético da decisão', now() - interval '6 years', v_eq, now() - interval '6 years');
  end if;
  delete from public.membro_estabelecimento where estabelecimento_id = v_casa;
  update public.estabelecimento set sem_membros_em = now() - interval '20 days' where id = v_casa;
  if p_saiu then
    update public.usuario set estado = 'anonimizada', email = null, telefone = null, anonimizado_em = now() - interval '20 days' where id = v_dois;
  end if;
  return concat_ws(' ', v_a, v_b, (select ocorrencia_id from privado.texto_da_vaga_ocultado where vaga_id = v_a));
end \$f\$;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$EQUIPE', 'authenticated', 'authenticated', 'corrida-travas-$RUN-equipe@frila.test', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values ('$EQUIPE', 'contratante', 'Pessoa da Equipe', 'corrida-travas-$RUN-equipe@frila.test', '1990-01-01', '2026-11-13', now());
insert into privado.conta_equipe (usuario_id) values ('$EQUIPE');
SQL

montar() { read -r VAGA DONO INTEIRA TEXTO RETIRADA <<<"$(psql -c "select privado.corrida_travas_$RUN('$1')" </dev/null)"; [ -n "${VAGA:-}" ]; }

rotina() {  # o SQL da rotina do caso
  case "$1" in
    retiradas | copia) echo "select privado.apagar_conteudo_retirado_vencido()" ;;
    vaga | endereco) echo "select privado.apagar_vaga_escondida_vencida()" ;;
    texto) echo "select privado.apagar_texto_escondido_vencido()" ;;
    cinco_anos) echo "select privado.expurgar_vagas_antigas(5, 500)" ;;
    conta) echo "select privado.limpar_contas_anonimizadas(15)" ;;
    casa) echo "select privado.limpar_vagas_de_casa_sem_ninguem(15)" ;;
    excluir) echo "select privado.excluir_conta('$DONO')" ;;
    guarda) echo "select privado.limpar_guarda_da_apuracao()" ;;
  esac
}
preservado() {  # t: o que a rotina apagaria continua guardado
  local q
  case "$1" in
    retiradas) q="select responsavel_local = 'Recebe sintético' from privado.texto_da_vaga_ocultado where vaga_id = '$VAGA'" ;;
    copia) q="select nao_voltou is not null from privado.conteudo_escondido where referencia = '$VAGA'" ;;
    vaga) q="select apagado_em is null from privado.vaga_ocultada where vaga_id = '$VAGA'" ;;
    endereco) q="select local = 'Local sintético' from public.vaga where id = '$VAGA'" ;;
    texto) q="select responsavel_local = 'Recebe sintético' from privado.texto_da_vaga_ocultado where vaga_id = '$VAGA'" ;;
    cinco_anos) q="select local <> 'Expurgado (LGPD)' from public.vaga where id = '$VAGA'" ;;
    conta | casa) q="select local = 'Local sintético' from public.vaga where id = '$VAGA'" ;;
    # Na exclusão da conta o texto sai da vaga na hora; o que segura é a cópia na guarda.
    excluir) q="select exists (select 1 from privado.guarda_da_apuracao where origem = 'vaga' and origem_id = '$VAGA')" ;;
    guarda) q="select exists (select 1 from privado.guarda_da_apuracao where origem = 'vaga' and origem_id = '$VAGA')" ;;
  esac
  [ "$(psql -c "$q" </dev/null)" = t ] && echo t || echo f
}
comando() {  # o SQL do comando do caso, ou vazio quando não há como fazê-lo ali
  case "$1" in
    contestar_vaga) echo "select privado.operacao_marcar_contestacao('$INTEIRA', 'em_analise', 'Contestação sintética da corrida', '$EQUIPE')" ;;
    contestar_texto) [ "$TEXTO" = - ] || echo "select privado.operacao_marcar_contestacao('$TEXTO', 'em_analise', 'Contestação sintética da corrida', '$EQUIPE')" ;;
    contestar_retirada) echo "select privado.operacao_marcar_contestacao('$RETIRADA', 'em_analise', 'Contestação sintética da corrida', '$EQUIPE')" ;;
    ordem_na_vaga) echo "select privado.operacao_marcar_ordem('vaga', '$VAGA', 'oficio sintetico $RUN', null, '$EQUIPE', array['vaga'])" ;;
    ordem_na_conta) echo "select privado.operacao_marcar_ordem('conta', '$DONO', 'oficio sintetico $RUN', null, '$EQUIPE', array['vaga'])" ;;
    desmarcar_endereco) echo "select privado.operacao_marcar_endereco_da_vaga('$VAGA', 'O endereço foi conferido', '$EQUIPE', false)" ;;
    # A ordem gravada sem passar pelas vagas: quem a vê é a trava da tabela.
    ordem_direta) echo "insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
      values ('vaga', '$VAGA', 'oficio sintetico $RUN', array['vaga'], '$EQUIPE')" ;;
    denuncia) echo "with o as (insert into public.ocorrencia (tipo, autor_id, estabelecimento_id, motivo, relato)
        select 'denuncia', '$EQUIPE', estabelecimento_id, 'outro', 'Relato sintético da corrida' from public.vaga where id = '$VAGA' returning id)
      insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id) select id, '$VAGA' from o" ;;
  esac
}

# Os pares de cada rotina.
TODOS="contestar_vaga contestar_texto contestar_retirada ordem_na_vaga ordem_na_conta ordem_direta denuncia"
pares() {
  case "$1" in
    endereco) echo "contestar_vaga contestar_retirada ordem_na_vaga ordem_na_conta ordem_direta desmarcar_endereco denuncia" ;;
    excluir) echo "contestar_vaga ordem_na_vaga ordem_na_conta ordem_direta denuncia" ;;
    guarda) echo "contestar_vaga ordem_na_vaga ordem_na_conta ordem_direta" ;;
    *) echo "$TODOS" ;;
  esac
}

K=0
um() { psql -c "$1" </dev/null; }
# Sessão com nome, em segundo plano: $1 nome, $2 o que roda, $3 onde escreve.
sessao() { printf "set application_name = '%s_%s';\nset statement_timeout = '600s';\n%s\n" "$1" "$RUN" "$2" | psql >"$3" 2>&1; }
# Espera até a sessão $1 estar parada no sinal $K (trava consultiva concedida) ou já ter terminado ($2 é o processo).
parada() {
  local fim=$((SECONDS + 300))
  while [ "$SECONDS" -lt "$fim" ]; do
    [ "$(um "select exists (select 1 from pg_locks l join pg_stat_activity a on a.pid = l.pid
                 where l.locktype = 'advisory' and l.classid = $RUN and l.objid = $K and l.granted and a.application_name = '${1}_$RUN')")" = t ] && return 0
    kill -0 "$2" 2>/dev/null || return 1
    sleep 0.05
  done
  return 1
}
# Diz como a sessão $1 (processo $3) atravessou a que está parada ($2): 'esperou' por ela ou 'passou' sem esperar.
sobreposicao() {
  local fim=$((SECONDS + 300))
  while [ "$SECONDS" -lt "$fim" ]; do
    [ "$(um "select exists (select 1 from pg_stat_activity a join pg_stat_activity b on b.pid = any (pg_blocking_pids(a.pid))
                 where a.application_name = '${1}_$RUN' and b.application_name = '${2}_$RUN')")" = t ] && { echo esperou; return; }
    kill -0 "$3" 2>/dev/null || { echo passou; return; }
    sleep 0.05
  done
  echo travado
}
sinal() { um "insert into privado.corrida_sinal_$RUN values ($K)" >/dev/null; }
erro_de() { cat "$@" 2>/dev/null | grep -m1 -o 'ERROR:.\{0,140\}'; }

ROTINAS=${*:-retiradas copia vaga endereco texto cinco_anos conta casa excluir guarda rotina_diaria}

for r in $ROTINAS; do
  [ "$r" != rotina_diaria ] || continue
  echo "== $r"
  montar "$r" || { echo "  ✗ não montei" >&2; falha=1; continue; }
  if ! um "$(rotina "$r")" >/dev/null 2>"$TMP/e" || [ "$(preservado "$r")" != f ]; then
    printf '  ✗ sem comando, a rotina deveria apagar %s\n' "$(head -c 300 "$TMP/e")" >&2; falha=1; continue
  fi
  for c in $(pares "$r"); do
    montar "$r" || { falha=1; continue; }
    sql=$(comando "$c")
    [ -n "$sql" ] || { echo "  ✗ $c: sem o que marcar neste caso" >&2; falha=1; continue; }
    um "$sql" >/dev/null 2>"$TMP/e" || { printf '  ✗ %s: o comando falhou: %s\n' "$c" "$(erro_de "$TMP/e")" >&2; falha=1; continue; }
    um "$(rotina "$r")" >/dev/null 2>"$TMP/e" || { printf '  ✗ %s: a rotina falhou depois do comando: %s\n' "$c" "$(head -c 300 "$TMP/e")" >&2; falha=1; continue; }
    [ "$(preservado "$r")" = t ] || { printf '  ✗ %s: o que o comando marca não ficou guardado\n' "$c" >&2; falha=1; continue; }

    montar "$r" || { falha=1; continue; }
    sql=$(comando "$c"); K=$((K + 1))
    sessao marca "begin;
$sql;
select privado.corrida_espera_$RUN($K);
commit;" "$TMP/c" & marcando=$!
    parada marca "$marcando" || { printf '  ✗ %s: a marca não chegou a ficar em aberto: %s\n' "$c" "$(erro_de "$TMP/c")" >&2; falha=1; sinal; wait "$marcando"; continue; }
    sessao rotina "$(rotina "$r");" "$TMP/e" & rodando=$!
    como=$(sobreposicao rotina marca "$rodando")
    sinal
    wait "$rodando"; saiu_rotina=$?
    wait "$marcando"; saiu_comando=$?
    if [ "$como" = travado ] || [ "$saiu_comando" != 0 ] || [ "$saiu_rotina" != 0 ]; then
      printf '  ✗ %s ao mesmo tempo (%s): %s\n' "$c" "$como" "$(erro_de "$TMP/c" "$TMP/e")" >&2; falha=1
    elif [ "$(preservado "$r")" = t ]; then printf '  ✓ %s: segura, também ao mesmo tempo (a rotina %s)\n' "$c" "$como"
    else printf '  ✗ %s: apagou o que o comando estava segurando\n' "$c" >&2; falha=1; fi
  done
done

# ── A rotina diária inteira ──────────────────────────────────────────────────
# Cada caso tem a sua vaga; a rotina passa por todas numa transação só. Sem retirada por denúncia vencida e sem guarda
# vencida: são elas que já fariam as ordens serem travadas no começo, e o que se prova aqui são as condições das vagas.
montar_o_dia() {
  local caso
  for caso in conta casa vaga texto cinco_anos; do
    montar "$caso" || return 1
    printf -v "V_$caso" '%s' "$VAGA"; printf -v "I_$caso" '%s' "$INTEIRA"; printf -v "T_$caso" '%s' "$TEXTO"
  done
  # A ordem que já existe, para a marcação judicial: segura a vaga da casa.
  um "select privado.operacao_marcar_ordem('vaga', '$V_casa', 'oficio sintetico $RUN', null, '$EQUIPE', array['vaga'])" >/dev/null || return 1
  ORDEM=$(um "select id from privado.ordem_de_autoridade where alvo_id = '$V_casa' order by criada_em desc limit 1")
}
# Os casos ligados: conta e casa limpam uma vaga cada; conta, ou casa, prende B e a decisão antiga pede A.
montar_ligadas() {
  local como
  case "$1" in
    ligadas) como="false, true, false" ;;
    ligadas_conta) como="true, true, true" ;;
    ligadas_casa) como="true, false, true" ;;
  esac
  read -r V_a V_b T_a <<<"$(um "select privado.corrida_ligadas_$RUN($como)")"
  [ -n "${T_a:-}" ]
}
# Duas retiradas vencidas de texto ou de foto, cada uma com um código do mesmo mês: a mais antiga (fim 1) com o de id maior,
# a seguinte (fim 2) com o de id menor. Deixa armado o gatilho que para a rotina depois de apagar a primeira.
montar_revisao() {
  local d1 d2 baixo alto conteudo codigos
  d1=$(printf 'ee%06d-0000-4000-8000-%012d' "$RUN" 1); d2=$(printf 'ee%06d-0000-4000-8000-%012d' "$RUN" 2)
  baixo=$(printf '0e%06d-0000-4000-8000-%012d' "$RUN" 1); alto=$(printf 'fe%06d-0000-4000-8000-%012d' "$RUN" 1)
  if [ "$1" = texto ]; then
    conteudo=texto_perfil
    codigos="insert into privado.codigo_de_texto (id, codigo, escondido_id, criado_em)
      values ('$alto', repeat('a', 64), '$d1', '2001-03-15 12:00+00'), ('$baixo', repeat('b', 64), '$d2', '2001-03-15 12:00+00');"
  else
    conteudo=foto_perfil
    codigos="insert into privado.codigo_de_reenvio (id, exato, criado_em)
      values ('$alto', repeat('c', 64), '2001-03-15 12:00+00'), ('$baixo', repeat('d', 64), '2001-03-15 12:00+00');
      insert into privado.codigo_do_caso (escondido_id, codigo_id) values ('$d1', '$alto'), ('$d2', '$baixo');"
  fi
  psql >/dev/null <<SQL
delete from privado.codigo_do_caso where escondido_id::text like 'ee0$RUN-%';
delete from privado.codigo_de_reenvio where id::text ~ '^[0f]e0$RUN-';
delete from privado.codigo_de_texto where id::text ~ '^[0f]e0$RUN-';
set session_replication_role = 'replica';
delete from privado.conteudo_escondido where id::text like 'ee0$RUN-%';
reset session_replication_role;
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
  decidido_em, decidido_por)
select x.id::uuid, '$conteudo', x.id::uuid, '{}', now() - interval '21 years', 'retirar', 'ofensa', 'Motivo sintético da decisão',
       now() - x.idade, '$EQUIPE'
  from (values ('$d1', interval '20 years'), ('$d2', interval '19 years')) x (id, idade);
$codigos
create or replace function privado.corrida_pausa_$RUN() returns trigger language plpgsql as \$f\$
begin
  perform privado.corrida_espera_$RUN(current_setting('corrida.k')::integer);
  return null;
end \$f\$;
create trigger corrida_pausa_$RUN after delete on privado.conteudo_escondido for each row
  when (old.id = '$d1' and current_setting('corrida.k', true) <> '') execute function privado.corrida_pausa_$RUN();
SQL
}
marca_do_dia() {
  case "$1" in
    ligadas*) echo "select privado.operacao_marcar_contestacao('$T_a', 'em_analise', 'Contestação sintética da corrida', '$EQUIPE')" ;;
    ordem_conta) echo "select privado.operacao_marcar_ordem('vaga', '$V_conta', 'oficio sintetico $RUN', null, '$EQUIPE', array['vaga'])" ;;
    ordem_texto) echo "select privado.operacao_marcar_ordem('vaga', '$V_texto', 'oficio sintetico $RUN', null, '$EQUIPE', array['vaga'])" ;;
    ordem_cinco_anos) echo "select privado.operacao_marcar_ordem('vaga', '$V_cinco_anos', 'oficio sintetico $RUN', null, '$EQUIPE', array['vaga'])" ;;
    judicial) echo "select privado.operacao_marcar_ordem_judicial('$ORDEM', '$EQUIPE')" ;;
    contestar_vaga) echo "select privado.operacao_marcar_contestacao('$I_vaga', 'em_analise', 'Contestação sintética da corrida', '$EQUIPE')" ;;
    contestar_texto) echo "select privado.operacao_marcar_contestacao('$T_texto', 'em_analise', 'Contestação sintética da corrida', '$EQUIPE')" ;;
    contestar_conta) echo "select privado.operacao_marcar_contestacao('$I_conta', 'em_analise', 'Contestação sintética da corrida', '$EQUIPE')" ;;
  esac
}
# t: o que a marca trata continua guardado.
guardado_do_dia() {
  case "$1" in
    ligadas*) VAGA=$V_a; preservado texto ;;
    ordem_conta | contestar_conta) VAGA=$V_conta; preservado conta ;;
    ordem_texto | contestar_texto) VAGA=$V_texto; preservado texto ;;
    ordem_cinco_anos) VAGA=$V_cinco_anos; preservado cinco_anos ;;
    judicial) VAGA=$V_casa; preservado casa ;;
    contestar_vaga) VAGA=$V_vaga; preservado vaga ;;
  esac
}
# portão | marca | o que se vê | a marca entrou? | o que ela trata ficou guardado?
# 'antes': a marca está em aberto quando a rotina começa. Os outros nomes são o passo diante do qual a rotina parou quando a
# marca entrou.
DIA="
antes|ordem_conta|esperou|entra|t
antes|ordem_texto|esperou|entra|t
antes|ordem_cinco_anos|esperou|entra|t
antes|judicial|esperou|entra|t
antes|contestar_vaga|passou|entra|t
antes|contestar_texto|passou|entra|t
antes|contestar_conta|esperou|entra|t
contas_anonimizadas_limpas|ordem_conta|esperou|entra|f
vagas_de_casa_sem_ninguem|judicial|esperou|entra|t
foto_e_perfil_rico_de_contas_excluidas|ordem_conta|esperou|entra|f
foto_e_perfil_rico_de_contas_excluidas|ordem_texto|esperou|entra|f
foto_e_perfil_rico_de_contas_excluidas|judicial|esperou|entra|t
foto_e_perfil_rico_de_contas_excluidas|contestar_vaga|passou|entra|t
foto_e_perfil_rico_de_contas_excluidas|contestar_texto|passou|entra|t
expurgo_turnos_antigos|ordem_texto|esperou|entra|f
expurgo_turnos_antigos|ordem_cinco_anos|esperou|entra|f
expurgo_turnos_antigos|judicial|esperou|entra|t
expurgo_turnos_antigos|contestar_vaga|esperou|recusa|f
vagas_de_casa_sem_ninguem|ligadas|esperou|entra|t
antes|ligadas|esperou|entra|t
decisoes_escondidas_vencidas|ligadas_conta|esperou|entra|t
antes|ligadas_conta|esperou|entra|t
decisoes_escondidas_vencidas|ligadas_casa|esperou|entra|t
antes|ligadas_casa|passou|entra|t
"
case " $ROTINAS " in *" rotina_diaria "*)
  echo "== rotina_diaria"
  while IFS='|' read -r portao marca como_esperado entrada guardado <&3; do
    [ -n "$portao" ] || continue
    case "$marca" in
      ligadas*) montar_ligadas "$marca" ;;
      *) montar_o_dia ;;
    esac || { echo "  ✗ não montei o dia" >&2; falha=1; continue; }
    sql=$(marca_do_dia "$marca"); K=$((K + 1)); : >"$TMP/c"; : >"$TMP/e"
    if [ "$portao" = antes ]; then
      sessao marca "begin;
$sql;
select privado.corrida_espera_$RUN($K);
commit;" "$TMP/c" & marcando=$!
      parada marca "$marcando" || { echo "  ✗ antes $marca: a marca não ficou em aberto: $(erro_de "$TMP/c")" >&2; falha=1; sinal; wait "$marcando"; continue; }
      sessao rotina "select privado.executar_retencao_diaria() -> 'falhas';" "$TMP/e" & rodando=$!
      como=$(sobreposicao rotina marca "$rodando")
    else
      sessao rotina "begin;
set local corrida.k = '$K';
select privado.corrida_rotina_$RUN('$portao') -> 'falhas';
commit;" "$TMP/e" & rodando=$!
      parada rotina "$rodando" || { echo "  ✗ $portao $marca: a rotina não parou no portão: $(erro_de "$TMP/e")" >&2; falha=1; sinal; wait "$rodando"; continue; }
      sessao marca "$sql;" "$TMP/c" & marcando=$!
      como=$(sobreposicao marca rotina "$marcando")
    fi
    sinal
    wait "$rodando"; saiu_rotina=$?
    wait "$marcando"; saiu_marca=$?
    falhas=$(grep -E '^\[' "$TMP/e" | tail -1)
    entrou=entra
    if [ "$saiu_marca" != 0 ]; then
      if grep -q 'conteudo_apagado' "$TMP/c"; then entrou=recusa; else entrou="erro: $(erro_de "$TMP/c")"; fi
    fi
    ficou=$(guardado_do_dia "$marca")
    if [ "$saiu_rotina" = 0 ] && [ "$falhas" = '[]' ] && [ "$como" = "$como_esperado" ] && [ "$entrou" = "$entrada" ] && [ "$ficou" = "$guardado" ]; then
      printf '  ✓ %s, %s: %s, a marca %s, guardado=%s, rotina sem falha\n' "$portao" "$marca" "$como" "$entrou" "$ficou"
    else
      printf '  ✗ %s, %s: %s (esperado %s), %s (esperado %s), guardado=%s (esperado %s), falhas=%s %s\n' "$portao" "$marca" \
        "$como" "$como_esperado" "$entrou" "$entrada" "$ficou" "$guardado" "${falhas:-?}" "$(erro_de "$TMP/e")" >&2
      falha=1
    fi
  done 3<<<"$DIA"

  # A contestação já segura A e insiste em B enquanto a rotina passa pelas decisões sobre A, com a conferência de impasse
  # quase imediata (só nesta sessão, que pede o papel que pode mudá-la): nenhuma tentativa pode ser a escolhida para cair.
  if montar_ligadas ligadas_conta && um "insert into privado.conteudo_escondido
       (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em)
       select 'texto_vaga', '$V_a', '{}', now() - interval '6 years', 'manter', 'Motivo sintético da decisão', now() - interval '6 years',
              '$EQUIPE', now() - interval '6 years' from generate_series(1, 39)" >/dev/null; then
    K=$((K + 1)); fim_k=$((K + 1))
    sessao rotina "begin;
set local corrida.k = '$K';
select privado.corrida_rotina_$RUN('decisoes_escondidas_vencidas') -> 'falhas';
commit;" "$TMP/e" & rodando=$!
    if parada rotina "$rodando"; then
      docker exec -i -e PGPASSWORD=postgres "$DB" psql -U supabase_admin -d postgres -X -q -v ON_ERROR_STOP=1 >"$TMP/c" 2>&1 <<SQL & marcando=$!
set application_name = 'marca_$RUN';
set deadlock_timeout = '1ms';
do \$d\$
declare
  v_caiu integer := 0;
  v_esperou integer := 0;
  v_fim timestamptz := clock_timestamp() + interval '300 seconds';
begin
  perform 1 from public.vaga where id = '$V_a' for no key update;
  while clock_timestamp() < v_fim and not exists (select 1 from privado.corrida_sinal_$RUN where k = $fim_k) loop
    begin
      perform set_config('lock_timeout', '3ms', true);
      perform privado.operacao_marcar_contestacao('$T_a', 'em_analise', 'Contestação sintética da corrida', '$EQUIPE');
      raise exception using errcode = 'P0999';
    exception
      when deadlock_detected then v_caiu := v_caiu + 1;
      when lock_not_available then v_esperou := v_esperou + 1;
      when sqlstate 'P0999' then null;
    end;
  end loop;
  raise notice 'esperas=% quedas=%', v_esperou, v_caiu;
end \$d\$;
SQL
      sleep 1; sinal; wait "$rodando"; saiu_rotina=$?; K=$fim_k; sinal; wait "$marcando"
      contas=$(grep -o 'esperas=[0-9]* quedas=[0-9]*' "$TMP/c")
      falhas=$(grep -E '^\[' "$TMP/e" | tail -1)
      if [ "$saiu_rotina" = 0 ] && [ "$falhas" = '[]' ] && [ "${contas##*=}" = 0 ] && [[ $contas != esperas=0\ * ]]; then
        echo "  ✓ a contestação insistente nunca é a escolhida para cair ($contas)"
      else
        echo "  ✗ contestação insistente: ${contas:-sem contagem} falhas=${falhas:-?} $(erro_de "$TMP/e" "$TMP/c")" >&2; falha=1
      fi
    else
      echo "  ✗ a rotina não parou no portão: $(erro_de "$TMP/e")" >&2; falha=1; sinal; wait "$rodando"
    fi
  else
    echo "  ✗ não montei o caso insistente" >&2; falha=1
  fi

  # A revisão anual prende os códigos do lote do id menor ao maior; a rotina solta primeiro o maior (a decisão mais antiga).
  # Um gatilho só desta corrida para a rotina entre as duas, e o comando da equipe entra nesse meio: nenhum dos dois cai.
  for tipo in texto foto; do
    um "select privado.apagar_decisoes_vencidas(5000)" >/dev/null
    if ! montar_revisao "$tipo"; then echo "  ✗ não montei a revisão de $tipo" >&2; falha=1; continue; fi
    K=$((K + 1)); : >"$TMP/c"; : >"$TMP/e"
    sessao rotina "begin;
set local corrida.k = '$K';
select 'para depois=' || current_setting('frila.decisoes_para_depois')
  from (select privado.apagar_decisoes_vencidas(500)) x;
commit;" "$TMP/e" & rodando=$!
    if parada rotina "$rodando"; then
      sessao marca "select privado.operacao_manter_codigos('$tipo', '03/2001', 'em_uso', '$EQUIPE');" "$TMP/c" & marcando=$!
      como=$(sobreposicao marca rotina "$marcando")
      sinal; wait "$rodando"; saiu_rotina=$?; wait "$marcando"; saiu_marca=$?
      sobrou=$(um "select string_agg(right(id::text, 1), '' order by id) from privado.conteudo_escondido where id::text like 'ee0$RUN-%'")
      if [ "$como" = esperou ] && [ "$saiu_rotina" = 0 ] && [ "$saiu_marca" = 0 ] && [ "$sobrou" = 2 ]; then
        echo "  ✓ revisão do lote de $tipo no meio da rotina: ninguém cai, e a decisão seguinte fica para depois"
      else
        echo "  ✗ revisão do lote de $tipo: $como, rotina=$saiu_rotina comando=$saiu_marca sobrou=$sobrou $(erro_de "$TMP/e") $(erro_de "$TMP/c")" >&2; falha=1
      fi
    else
      echo "  ✗ a rotina não parou depois da primeira decisão: $(erro_de "$TMP/e")" >&2; falha=1; sinal; wait "$rodando"
    fi
    um "drop trigger corrida_pausa_$RUN on privado.conteudo_escondido" >/dev/null
  done

  # Registro ocupado: o que já se tinha preso do conteúdo se solta na hora, não no fim da rotina.
  um "select privado.apagar_decisoes_vencidas(5000)" >/dev/null
  if montar conta && um "insert into privado.conteudo_escondido
       (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em)
       values ('texto_vaga', '$VAGA', '{}', now() - interval '6 years', 'manter', 'Motivo sintético da decisão',
               now() - interval '6 years', '$EQUIPE', now() - interval '6 years')" >/dev/null; then
    K=$((K + 1))
    sessao marca "begin;
select 1 from privado.conteudo_escondido where referencia = '$VAGA' for update;
select privado.corrida_espera_$RUN($K);
commit;" "$TMP/c" & marcando=$!
    if parada marca "$marcando"; then
      K=$((K + 1))
      sessao rotina "begin;
select privado.apagar_decisoes_vencidas(500);
select privado.corrida_espera_$RUN($K);
commit;" "$TMP/e" & rodando=$!
      livre=""; parada rotina "$rodando" && livre=$(um "select count(*) from (select id from public.vaga where id = '$VAGA' for no key update skip locked) x")
      sinal; wait "$rodando"; K=$((K - 1)); sinal; wait "$marcando"; K=$((K + 1))
      if [ "$livre" = 1 ]; then
        echo "  ✓ registro ocupado: o conteúdo dele não fica preso"
      else
        echo "  ✗ registro ocupado: o conteúdo ficou preso $(erro_de "$TMP/e" "$TMP/c")" >&2; falha=1
      fi
    else
      echo "  ✗ não prendi o registro: $(erro_de "$TMP/c")" >&2; falha=1; sinal; wait "$marcando"
    fi
  else
    echo "  ✗ não montei o registro ocupado" >&2; falha=1
  fi

  # Uma trava que a lista não prevê (a tabela inteira): o teto curto a alcança, e a rotina não fica esperando.
  um "select privado.apagar_decisoes_vencidas(5000)" >/dev/null
  if montar_revisao texto; then
    um "drop trigger corrida_pausa_$RUN on privado.conteudo_escondido" >/dev/null
    K=$((K + 1))
    sessao marca "begin;
lock table privado.liberacao_de_texto in access exclusive mode;
select privado.corrida_espera_$RUN($K);
commit;" "$TMP/c" & marcando=$!
    if parada marca "$marcando" && um "set statement_timeout = '20s'; select privado.apagar_decisoes_vencidas(500)" >/dev/null 2>"$TMP/e" \
       && [ "$(um "select count(*) from privado.conteudo_escondido where id::text like 'ee0$RUN-%'")" = 2 ]; then
      echo "  ✓ trava fora da lista: a rotina não espera, e as decisões ficam para depois"
    else
      echo "  ✗ trava fora da lista: a rotina esperou $(erro_de "$TMP/e" "$TMP/c")" >&2; falha=1
    fi
    sinal; wait "$marcando"
  else
    echo "  ✗ não montei a trava fora da lista" >&2; falha=1
  fi

  # A rotina devolve quantas decisões ficaram para depois: uma com o registro ocupado, nenhuma quando ele está livre.
  um "select privado.apagar_decisoes_vencidas(5000)" >/dev/null
  d=$(printf 'ee%06d-0000-4000-8000-%012d' "$RUN" 3)
  if um "insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo,
         decidido_em, decidido_por, devolvido_em)
       values ('$d', 'texto_perfil', '$d', '{}', now() - interval '6 years', 'manter', 'Motivo sintético da decisão',
               now() - interval '6 years', '$EQUIPE', now() - interval '6 years')" >/dev/null; then
    K=$((K + 1)); ocupado=""
    sessao marca "begin;
select 1 from privado.conteudo_escondido where id = '$d' for update;
select privado.corrida_espera_$RUN($K);
commit;" "$TMP/c" & marcando=$!
    parada marca "$marcando" && ocupado=$(um "select privado.executar_retencao_diaria() ->> 'decisoes_para_depois'" 2>"$TMP/e")
    sinal; wait "$marcando"
    livre=$(um "select privado.executar_retencao_diaria() ->> 'decisoes_para_depois'" 2>>"$TMP/e")
    if [ "$ocupado" = 1 ] && [ "$livre" = 0 ]; then
      echo "  ✓ a rotina devolve 1 decisão para depois com o registro ocupado, e 0 com ele livre"
    else
      echo "  ✗ contagem das decisões: ocupado=${ocupado:-?} livre=${livre:-?} $(erro_de "$TMP/e" "$TMP/c")" >&2; falha=1
    fi
  else
    echo "  ✗ não montei a contagem das decisões" >&2; falha=1
  fi

  # O item ocupado não segura o lote: com A presa e o limite de um, a decisão seguinte é tratada.
  um "select privado.apagar_decisoes_vencidas(5000)" >/dev/null
  if montar_ligadas ligadas_conta && montar conta && um "insert into privado.conteudo_escondido
       (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em)
       values ('texto_vaga', '$VAGA', '{}', now() - interval '5 years 6 months', 'manter', 'Motivo sintético da decisão',
               now() - interval '5 years 6 months', '$EQUIPE', now() - interval '5 years 6 months')" >/dev/null; then
    K=$((K + 1))
    sessao marca "begin;
select 1 from public.vaga where id = '$V_a' for no key update;
select privado.corrida_espera_$RUN($K);
commit;" "$TMP/c" & marcando=$!
    if parada marca "$marcando" && um "select privado.apagar_decisoes_vencidas(1)" >/dev/null 2>"$TMP/e" \
       && [ "$(um "select bool_or(decisao_motivo = 'Expurgado (LGPD)') from privado.conteudo_escondido where referencia = '$VAGA'")" = t ]; then
      echo "  ✓ o item ocupado fica para depois, e o seguinte é tratado"
    else
      echo "  ✗ o item ocupado segurou o lote $(erro_de "$TMP/e" "$TMP/c")" >&2; falha=1
    fi
    sinal; wait "$marcando"
  else
    echo "  ✗ não montei o lote" >&2; falha=1
  fi
;; esac

exit "$falha"
