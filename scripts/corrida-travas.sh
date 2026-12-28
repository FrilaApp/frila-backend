#!/usr/bin/env bash
# Quem apaga texto de vaga contra quem marca o que o segura, com duas conexões, um par de cada vez (20261225405000).
#
# Para cada rotina e cada comando:
#   0. só a rotina: ela tem de apagar, senão o par não prova nada;
#   1. o comando já confirmado e depois a rotina: diz se o comando segura aquela rotina;
#   2. onde segura, o comando ainda sem confirmar e a rotina no meio: o resultado tem de ser o mesmo de 1.
#
# Só no banco LOCAL. Para os agendamentos, e apaga no fim o que criou.
#
# Uso: ./scripts/corrida-travas.sh [rotina…]
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

DB=${DB_CONTAINER:-supabase_db_frila-backend}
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

COMANDOS="contestar_vaga contestar_texto contestar_retirada ordem_na_vaga ordem_na_conta ordem_direta desmarcar_endereco denuncia"
ROTINAS=${*:-retiradas copia vaga endereco texto cinco_anos conta casa excluir guarda}

for r in $ROTINAS; do
  echo "== $r"
  montar "$r" || { echo "  ✗ não montei" >&2; falha=1; continue; }
  if ! psql -c "$(rotina "$r")" </dev/null >/dev/null 2>"$TMP/e" || [ "$(preservado "$r")" != f ]; then
    printf '  ✗ sem comando, a rotina deveria apagar %s\n' "$(head -c 300 "$TMP/e")" >&2; falha=1; continue
  fi
  for c in $COMANDOS; do
    [ "$c" != desmarcar_endereco ] || [ "$r" = endereco ] || continue
    montar "$r" || { falha=1; continue; }
    sql=$(comando "$c"); [ -n "$sql" ] || continue
    if ! psql -c "$sql" </dev/null >/dev/null 2>"$TMP/e"; then printf '  - %s: não cabe neste caso (%s)\n' "$c" "$(grep -m1 -o 'ERROR:.\{0,90\}' "$TMP/e")"; continue; fi
    psql -c "$(rotina "$r")" </dev/null >/dev/null 2>"$TMP/e" || { printf '  ✗ %s: a rotina falhou depois do comando: %s\n' "$c" "$(head -c 300 "$TMP/e")" >&2; falha=1; continue; }
    if [ "$(preservado "$r")" = f ]; then printf '  - %s: não segura esta rotina\n' "$c"; continue; fi

    montar "$r" || { falha=1; continue; }
    sql=$(comando "$c")
    printf 'begin;\n%s;\nselect pg_sleep(1.5);\ncommit;\n' "$sql" | psql >/dev/null 2>"$TMP/c" & marcando=$!
    sleep 0.5
    psql -c "$(rotina "$r")" </dev/null >/dev/null 2>"$TMP/e"; saiu_rotina=$?
    wait "$marcando"; saiu_comando=$?
    if [ "$saiu_comando" != 0 ] || [ "$saiu_rotina" != 0 ]; then
      printf '  ✗ %s ao mesmo tempo: %s\n' "$c" "$(cat "$TMP/c" "$TMP/e" | grep -m1 -o 'ERROR:.\{0,120\}')" >&2; falha=1
    elif [ "$(preservado "$r")" = t ]; then printf '  ✓ %s: segura, também ao mesmo tempo\n' "$c"
    else printf '  ✗ %s: apagou o que o comando estava segurando\n' "$c" >&2; falha=1; fi
  done
done

exit "$falha"
