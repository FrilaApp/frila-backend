-- 20261225417000_aviso_sem_confirmacao.sql
--
-- O apagamento espera o alerta confirmado. Quando a confirmação não vem, o alerta que toca avisa a equipe pelo Slack, por
-- um caminho que não é o do e-mail, e depois de um tempo uma pessoa sem relação com o caso pode confirmar à mão. Nada se
-- apaga sozinho.
--
-- * O pedido é da função `tocar-alerta`, com um tipo próprio: sem menção, sem contar como caso urgente e com o estado numa
--   tabela própria, para uma falha dele não pesar no toque de urgência.
-- * Sem agendamento novo: o toque entra no `verificar_saude` e a limpeza do que já não espera, na rotina diária.
--
-- Publique a função tocar-alerta antes. Volta: supabase/operacao/voltar-aviso-sem-confirmacao.sql.
set local lock_timeout = '5s';

-- ── 1. O que espera a confirmação ────────────────────────────────────────────
-- O alvo é a vaga escondida, o texto escondido ou a retirada. A chave diz qual é a pendência: o alvo e as datas da decisão
-- que a abriu. Volta vazio quando o alvo não espera nada: já confirmado, já apagado ou a mais de 7 dias de vencer, que a
-- confirmação não alcança. Na retirada entra também o que não voltou na reanálise. Com p_sem_janela entra o que espera mas
-- ainda está longe de vencer, que a limpeza conserva.
create function privado.pendencia_de_aviso(p_tipo text, p_alvo uuid, p_sem_janela boolean default false)
returns table (chave text, vence_em timestamptz)
language sql stable security definer set search_path to '' as $$
  with item as (
    select concat_ws(':', p_tipo, o.vaga_id, extract(epoch from o.oculta_em),
                     extract(epoch from privado.vaga_confirmada_em(o.vaga_id))) as chave,
           privado.vaga_escondida_vence_em(o.vaga_id) as vence_em
      from privado.vaga_ocultada o
     where p_tipo = 'vaga' and o.vaga_id = p_alvo and o.apagado_em is null and privado.vaga_avisada_em(o.vaga_id) is null
    union all
    select concat_ws(':', p_tipo, t.vaga_id, extract(epoch from t.oculto_em),
                     extract(epoch from privado.vaga_confirmada_em(t.vaga_id))),
           privado.texto_escondido_vence_em(t.vaga_id)
      from privado.texto_da_vaga_ocultado t
     where p_tipo = 'texto' and t.vaga_id = p_alvo and t.apagado_em is null and privado.texto_avisado_em(t.vaga_id) is null
    union all
    select concat_ws(':', p_tipo, e.id, extract(epoch from e.decidido_em), extract(epoch from e.devolvido_em)),
           privado.vence_o_original(e.decisao, e.decidido_em)
      from privado.conteudo_escondido e
     where p_tipo = 'retirada' and e.id = p_alvo and e.decisao = 'retirar' and e.aviso_de_apagamento_em is null
       and (e.devolvido_em is null and e.apagado_em is null
              or e.devolvido_em is not null and (e.nao_voltou is not null or e.conteudo = 'nome' and e.original ? 'nome')))
  select i.chave, i.vence_em from item i where p_sem_janela or i.vence_em <= privado.agora() + interval '7 days'
$$;

-- O protocolo do conteúdo retirado é o da primeira denúncia; sem denúncia, o da própria retirada.
create function privado.protocolo_da_retirada(p_escondido uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select coalesce((select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                    where d.escondido_id = p_escondido order by o.criada_em, o.id limit 1), p_escondido)
$$;

create function privado.pendencias_do_protocolo(p_protocolo uuid)
returns table (tipo text, alvo uuid, chave text, vence_em timestamptz)
language sql stable security definer set search_path to '' as $$
  select x.tipo, x.alvo, p.chave, p.vence_em
    from (select 'vaga' as tipo, o.vaga_id as alvo from privado.vaga_ocultada o where o.ocorrencia_id = p_protocolo
          union all
          select 'texto', t.vaga_id from privado.texto_da_vaga_ocultado t where t.ocorrencia_id = p_protocolo
          union all
          select 'retirada', c.id
            from (select p_protocolo as id
                  union
                  select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = p_protocolo) c
           where privado.protocolo_da_retirada(c.id) = p_protocolo) x
   cross join lateral privado.pendencia_de_aviso(x.tipo, x.alvo) p
$$;

create function privado.pendencias_de_aviso()
returns table (protocolo uuid, tipo text, alvo uuid, chave text, vence_em timestamptz)
language sql stable security definer set search_path to '' as $$
  -- O protocolo da retirada só se procura para o que passou no filtro.
  select case when x.tipo = 'retirada' then privado.protocolo_da_retirada(x.alvo) else x.chamado end, x.tipo, x.alvo,
         p.chave, p.vence_em
    from (select o.ocorrencia_id as chamado, 'vaga' as tipo, o.vaga_id as alvo
            from privado.vaga_ocultada o where o.apagado_em is null
          union all
          select t.ocorrencia_id, 'texto', t.vaga_id from privado.texto_da_vaga_ocultado t where t.apagado_em is null
          union all
          select null, 'retirada', e.id
            from privado.conteudo_escondido e where e.decisao = 'retirar' and e.aviso_de_apagamento_em is null) x
   cross join lateral privado.pendencia_de_aviso(x.tipo, x.alvo) p
$$;

-- ── 2. Desde quando se pede ──────────────────────────────────────────────────
-- O primeiro pedido de cada pendência fica gravado e não recomeça: nem quando a rotina passa dias sem repetir, nem quando o
-- código muda por causa de um turno. Mudando a decisão, é outra pendência.
create table privado.aviso_pedido (
  pendencia text primary key,
  desde     timestamptz not null
);
comment on table privado.aviso_pedido is
  'Desde quando o alerta de apagamento é pedido, por item e decisão. Só identificadores e datas. A linha sai pela rotina diária quando o caso deixa de estar pendente.';
alter table privado.aviso_pedido enable row level security;

create function privado.guardar_primeiro_pedido()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.aviso_pedido (pendencia, desde)
  select p.chave, new.ultimo_em from privado.pendencias_do_protocolo(right(new.codigo, 32)::uuid) p
  on conflict (pendencia) do nothing;
  return null;
end $$;
create trigger alerta_primeiro_pedido after insert or update of ultimo_em on privado.alerta_emitido
  for each row when (new.codigo ~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$')
  execute function privado.guardar_primeiro_pedido();

-- A linha sai quando o caso já não está pendente: confirmado, apagado, devolvido ou com decisão nova. O que só ficou longe de
-- vencer continua pendente, e a conta dele fica.
create function privado.limpar_avisos_pedidos(p_limite integer)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_n integer;
begin
  delete from privado.aviso_pedido k
   where k.pendencia in (
     select x.pendencia from privado.aviso_pedido x
      where not exists (select 1 from privado.pendencia_de_aviso(split_part(x.pendencia, ':', 1),
                                                                 split_part(x.pendencia, ':', 2)::uuid, true) p
                         where p.chave = x.pendencia)
      limit p_limite);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- A rotina diária ganha o passo, depois do que apaga os registros escondidos. Trecho conferido.
do $passo$
declare
  c_antes constant text := $a$['decisoes_escondidas_vencidas',     'privado.apagar_decisoes_vencidas(500)'],$a$;
  v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'aviso_sem_confirmacao: trecho esperado não encontrado uma vez na rotina diária';
  end if;
  execute replace(v_def, c_antes, c_antes || E'\n    [''avisos_pedidos_encerrados'',        ''privado.limpar_avisos_pedidos(500)''],');
end $passo$;

-- O que já foi pedido e ainda espera.
create function privado.avisos_sem_confirmacao()
returns table (protocolo uuid, vaga_id uuid, escondido_id uuid, pedido_desde timestamptz, vence_em timestamptz)
language sql stable security definer set search_path to '' as $$
  select p.protocolo, case when p.tipo <> 'retirada' then p.alvo end, case when p.tipo = 'retirada' then p.alvo end,
         k.desde, p.vence_em
    from privado.pendencias_de_aviso() p join privado.aviso_pedido k on k.pendencia = p.chave
$$;

-- ── 3. Quem pode ver e confirmar ─────────────────────────────────────────────
-- A regra de relação é a de quem decide o caso: a das denúncias (a do protocolo, as sobre o mesmo conteúdo e as sobre a
-- vaga) e a de quem publicou. O protocolo do que a equipe escondeu é um chamado em nome de quem escondeu, que não é parte.
-- Quem passou o caso por conhecer alguém não o vê, seja o protocolo de denúncia ou não.
create function privado.exigir_sem_relacao_com_o_aviso(p_operador uuid, p_protocolo uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  r record;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if exists (select 1 from privado.equipe_passagem x
              where x.ocorrencia_id = p_protocolo and x.usuario_id = p_operador and x.por_que = 'conheco') then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(p_operador, o.id)
     from public.ocorrencia o where o.id = p_protocolo and o.tipo = 'denuncia';
  for r in select p.tipo, p.alvo from privado.pendencias_do_protocolo(p_protocolo) p loop
    if r.tipo = 'retirada' then
      perform privado.exigir_sem_relacao_com_o_conteudo(p_operador, p_protocolo, r.alvo);
    else
      perform privado.exigir_equipe_sem_relacao(p_operador, c.id)
         from public.ocorrencia c
        where c.tipo = 'denuncia' and exists (select 1 from privado.vagas_da_denuncia(c.id) x (id) where x.id = r.alvo);
      if exists (select 1 from public.vaga v
                  where v.id = r.alvo
                    and (v.publicado_por = p_operador
                         or exists (select 1 from public.membro_estabelecimento m
                                     where m.estabelecimento_id = v.estabelecimento_id and m.usuario_id = p_operador))) then
        perform public.erro(403, 'sem_permissao', 'operador_id');
      end if;
    end if;
  end loop;
end $$;

create function privado.sem_relacao_com_o_aviso(p_operador uuid, p_protocolo uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  perform privado.exigir_sem_relacao_com_o_aviso(p_operador, p_protocolo);
  return true;
exception when sqlstate 'PGRST' then
  return false;
end $$;

-- O que segura hoje o apagamento do que espera neste protocolo, para quem vai confirmar.
create function privado.o_que_segura_o_aviso(p_protocolo uuid)
returns text language plpgsql volatile security definer set search_path to '' as $$
declare
  r             record;
  v_ordem       boolean := false;
  v_contestacao boolean := false;
  v_outra       boolean := false;
  v_o           boolean;
  v_c           boolean;
  v_presa       boolean;
begin
  for r in select p.tipo, p.alvo from privado.pendencias_do_protocolo(p_protocolo) p loop
    if r.tipo = 'retirada' then
      v_o := privado.ordem_sobre_o_registro(r.alvo);
      v_c := privado.contestacao_pendente(r.alvo) or privado.retirada_com_vaga_contestada(r.alvo);
      v_presa := privado.retirada_ainda_presa(r.alvo)
        or exists (select 1 from privado.conteudo_escondido e where e.id = r.alvo and e.devolvido_em is not null)
           and privado.nao_voltou_segurado(r.alvo);
    else
      v_o := exists (select 1 from unnest(privado.vagas_derivadas(array[r.alvo])) d (id)
                      where cardinality(privado.ordens_que_prendem('vaga', d.id)) > 0);
      v_c := cardinality(privado.contestacoes_abertas_da_vaga(r.alvo)) > 0
             or r.tipo = 'texto' and cardinality(privado.contestacoes_abertas_do_texto(r.alvo)) > 0;
      v_presa := case when r.tipo = 'vaga' then privado.vaga_escondida_presa(r.alvo) else privado.texto_escondido_preso(r.alvo) end;
    end if;
    v_ordem := v_ordem or coalesce(v_o, false);
    v_contestacao := v_contestacao or coalesce(v_c, false);
    v_outra := v_outra or coalesce(v_presa, false) and not coalesce(v_o, false) and not coalesce(v_c, false);
  end loop;
  return coalesce(nullif(concat_ws(', ', case when v_ordem then 'ordem de autoridade' end,
                                         case when v_contestacao then 'contestação aberta' end,
                                         case when v_outra then 'caso em aberto, apuração ou outra guarda' end), ''), 'nada');
end $$;

-- ── 4. A lista e a confirmação à mão ─────────────────────────────────────────
-- A lista de ações cresce a partir da que está em vigor: outras migrações já puseram as delas. A volta conserva a ação
-- quando há registro com ela, e aí a reaplicação não a acrescenta de novo.
do $acao$
declare
  c_um constant text := '''abrir''::text';
  v_def text := (select pg_get_constraintdef(c.oid) from pg_constraint c
                  where c.conrelid = 'privado.equipe_registro'::regclass and c.conname = 'equipe_registro_acao');
begin
  if position('''confirmar_aviso_a_mao''' in v_def) > 0 then
    return;
  end if;
  if length(v_def) - length(replace(v_def, c_um, '')) <> length(c_um) then
    raise exception 'equipe_registro_acao mudou: confira a lista de ações';
  end if;
  alter table privado.equipe_registro drop constraint equipe_registro_acao;
  execute 'alter table privado.equipe_registro add constraint equipe_registro_acao '
    || replace(v_def, c_um, '''confirmar_aviso_a_mao''::text, ' || c_um);
end $acao$;

-- Só protocolo, datas e o que segura: nem o texto, nem de quem é. Com o protocolo, só o caso dele é lido.
create function privado.operacao_listar_avisos_sem_confirmacao(p_operador uuid, p_protocolo uuid default null)
returns table (protocolo uuid, pedido_desde timestamptz, vence_em timestamptz, confirmar_a_partir_de timestamptz, segura_hoje text)
language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  return query
    select x.protocolo, x.desde, x.vence, x.recente + interval '7 days', privado.o_que_segura_o_aviso(x.protocolo)
      from (select p.protocolo, min(k.desde) as desde, min(p.vence_em) as vence,
                   max(coalesce(k.desde, privado.agora())) as recente
              from (select t.protocolo, t.chave, t.vence_em from privado.pendencias_de_aviso() t where p_protocolo is null
                    union all
                    select p_protocolo, u.chave, u.vence_em from privado.pendencias_do_protocolo(p_protocolo) u
                     where p_protocolo is not null) p
              left join privado.aviso_pedido k on k.pendencia = p.chave
             group by p.protocolo) x
     where x.desde <= privado.agora() - interval '24 hours' and privado.sem_relacao_com_o_aviso(p_operador, x.protocolo)
     order by x.vence nulls last, x.protocolo;
end $$;

-- "Vi, pode apagar": atesta o aviso, como o envio confirmado, e os dias de espera contam daqui. O que segura o caso
-- continua segurando.
create function privado.operacao_confirmar_aviso_a_mao(p_protocolo text, p_motivo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_texto   text := lower(btrim(coalesce(p_protocolo, '')));
  v_motivo  text := btrim(coalesce(p_motivo, ''));
  v_oc      uuid;
  v_tipos   text[];
  v_alvos   uuid[];
  v_pedidos integer;
  v_cedo    boolean;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  -- O protocolo inteiro, tirado da lista: o começo, que o Slack mostra, pode ser o de mais de um caso.
  if v_texto !~ '^([0-9a-f]{32}|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})$' then
    perform public.erro(422, 'campo_invalido', 'protocolo');
  end if;
  v_oc := v_texto::uuid;

  -- As linhas ficam presas na ordem em que a confirmação do e-mail as escreve. O que se lê a seguir já é com elas presas.
  perform 1 from privado.vaga_ocultada o where o.ocorrencia_id = v_oc order by o.vaga_id for no key update;
  perform 1 from privado.texto_da_vaga_ocultado t where t.ocorrencia_id = v_oc order by t.vaga_id for no key update;
  perform 1 from privado.conteudo_escondido e
   where e.id = v_oc or e.id in (select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = v_oc)
   order by e.id for no key update;

  perform privado.exigir_sem_relacao_com_o_aviso(p_operador, v_oc);
  select coalesce(array_agg(p.tipo order by p.tipo, p.alvo), '{}'), coalesce(array_agg(p.alvo order by p.tipo, p.alvo), '{}'),
         count(k.desde)::integer, coalesce(bool_or(k.desde is null or k.desde > privado.agora() - interval '7 days'), false)
    into v_tipos, v_alvos, v_pedidos, v_cedo
    from privado.pendencias_do_protocolo(v_oc) p left join privado.aviso_pedido k on k.pendencia = p.chave;
  if v_pedidos = 0 then
    if exists (select 1 from privado.vaga_ocultada o where o.ocorrencia_id = v_oc and privado.vaga_avisada_em(o.vaga_id) is not null)
       or exists (select 1 from privado.texto_da_vaga_ocultado t
                   where t.ocorrencia_id = v_oc and privado.texto_avisado_em(t.vaga_id) is not null)
       or exists (select 1 from privado.conteudo_escondido e
                   where e.aviso_de_apagamento_em is not null and e.decisao = 'retirar'
                     and (e.id = v_oc or e.id in (select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = v_oc))
                     and privado.protocolo_da_retirada(e.id) = v_oc) then
      perform public.erro(409, 'ja_confirmado');
    end if;
    perform public.erro(422, 'campo_invalido', 'protocolo');
  end if;
  if length(v_motivo) not between 10 and 500 then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  -- Antes da data da lista, o que se faz é consertar o envio.
  if v_cedo then
    perform public.erro(409, 'ainda_no_prazo');
  end if;

  perform privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || replace(v_oc::text, '-', ''));
  -- Só se registra o que esta chamada gravou: cada alvo, que esperava sob a trava, tem de sair com a data.
  if exists (select 1 from unnest(v_tipos, v_alvos) x (tipo, alvo)
              where not case x.tipo
                          when 'vaga' then privado.vaga_avisada_em(x.alvo) is not null
                          when 'texto' then privado.texto_avisado_em(x.alvo) is not null
                          else exists (select 1 from privado.conteudo_escondido e
                                        where e.id = x.alvo and e.aviso_de_apagamento_em is not null)
                        end) then
    perform public.erro(409, 'aviso_nao_gravado');
  end if;
  perform privado.equipe_registrar(v_oc, p_operador, 'confirmar_aviso_a_mao', v_motivo);
  return jsonb_build_object('protocolo', v_oc, 'confirmado_em', privado.agora());
end $$;

-- ── 5. O toque ───────────────────────────────────────────────────────────────
create table privado.toque_de_aviso (
  unico      boolean primary key default true constraint toque_de_aviso_unico check (unico),
  tentado_em timestamptz,
  enviado_em timestamptz,
  pedido     bigint
);
comment on table privado.toque_de_aviso is
  'O aviso de apagamento sem confirmação no Slack: a última tentativa, o último envio aceito e o pedido à espera de resposta.';
insert into privado.toque_de_aviso (unico) values (true);
alter table privado.toque_de_aviso enable row level security;

-- Por que o aviso não saiu, numa lista fechada: é o motivo do registro, e o que separa uma falha da outra no mesmo dia. Nada
-- do que vem de fora entra como texto: o que não é conhecido vira nao_saiu.
create function privado.causa_do_aviso(p_status integer, p_corpo text)
returns text language sql immutable set search_path to '' as $$
  select case
           when p_status is null then 'sem_resposta'
           when p_status not between 200 and 299 then 'funcao_' || p_status
           when x.j ->> 'resultado' = 'bloqueado' then 'bloqueado'
           when x.j ->> 'codigo' ~ '^http_[1-5][0-9]{2}$' then x.j ->> 'codigo'
           when x.j ->> 'codigo' = any (array['sem_resposta', 'resposta_invalida', 'banco', 'recusado', 'channel_not_found',
                  'not_in_channel', 'is_archived', 'invalid_auth', 'not_authed', 'token_revoked', 'token_expired', 'account_inactive',
                  'missing_scope', 'restricted_action', 'ratelimited', 'msg_too_long', 'internal_error', 'fatal_error',
                  'service_unavailable']) then x.j ->> 'codigo'
           else 'nao_saiu'
         end
    from (select case when p_corpo is json object then p_corpo::jsonb end as j) x
$$;

-- Enquanto o mesmo motivo durar, um registro por dia: cada falha registrada vira um e-mail à equipe.
create function privado.registrar_aviso_que_nao_saiu(p_codigo text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if not exists (select 1 from privado.falha_execucao f
                  where f.origem = 'aviso_sem_confirmacao' and f.codigo = p_codigo
                    and f.criada_em > privado.agora() - interval '23 hours 55 minutes') then
    perform privado.registrar_falha_execucao('aviso_sem_confirmacao', p_codigo);
  end if;
end $$;

create function privado.tocar_avisos_sem_confirmacao()
returns integer language plpgsql security definer set search_path to '' set lock_timeout to '2s' as $$
declare
  v_agora    timestamptz := privado.agora();
  v_est      privado.toque_de_aviso%rowtype;
  v_res      text;
  v_causa    text;
  v_veio     boolean;
  v_canal    text;
  v_endereco text;
  v_segredo  text;
  v_falta    text;
  v_casos    jsonb;
  v_total    integer;
begin
  select * into v_est from privado.toque_de_aviso t where t.unico for update skip locked;
  if not found then
    return 0;
  end if;

  if v_est.pedido is not null then
    select case when r.status_code between 200 and 299 and r.content is json object then r.content::jsonb ->> 'resultado' end,
           privado.causa_do_aviso(r.status_code, r.content)
      into v_res, v_causa from net._http_response r where r.id = v_est.pedido;
    v_veio := found;
    if not v_veio and v_est.tentado_em > v_agora - interval '9 minutes' then
      return 0;
    end if;
    if v_res = 'enviado' then
      v_est.enviado_em := v_est.tentado_em;
    elsif v_veio then
      -- Este é o caminho reserva: o que não sai fica registrado, com a causa. "bloqueado" é a função sem chave ou
      -- configuração. Sem resposta nenhuma da função não se sabe se saiu, e só se tenta de novo.
      perform privado.registrar_aviso_que_nao_saiu(v_causa);
    end if;
    update privado.toque_de_aviso t set pedido = null, enviado_em = v_est.enviado_em where t.unico;
  end if;

  -- Um aviso e, enquanto durar, um lembrete por dia. O que não saiu se tenta de novo depois de uma hora. As folgas são do
  -- agendador, que não dispara no segundo exato.
  if v_est.enviado_em > v_agora - interval '23 hours 55 minutes' or v_est.tentado_em > v_agora - interval '55 minutes' then
    return 0;
  end if;

  select count(*)::integer,
         jsonb_agg(jsonb_build_object('prazo', to_char(c.vence_em at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'),
                                      'protocolo', left(replace(c.protocolo::text, '-', ''), 8)) order by c.n)
           filter (where c.n <= 15)
    into v_total, v_casos
    from (select x.*, row_number() over (order by x.vence_em nulls last, x.protocolo) as n
            from (select a.protocolo, min(a.vence_em) as vence_em, min(a.pedido_desde) as desde
                    from privado.avisos_sem_confirmacao() a group by a.protocolo) x
           where x.desde <= v_agora - interval '24 hours') c;
  if v_total = 0 then
    return 0;
  end if;

  select t.canal into v_canal from privado.toque t where t.unico;
  v_endereco := coalesce(
    (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'toque_function_url' limit 1),
    nullif(current_setting('frila.toque_function_url', true), ''),
    (select replace(s.decrypted_secret, '/despachar', '/tocar-alerta') from vault.decrypted_secrets s
      where s.name = 'edge_function_url' and s.decrypted_secret like '%/despachar' limit 1));
  v_segredo := coalesce(
    (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'agendador_secret' limit 1),
    nullif(current_setting('frila.agendador_secret', true), ''));
  v_falta := case when v_canal is null then 'sem_canal'
                  when not exists (select 1 from privado.toque_destino) then 'sem_destinatario'
                  when v_endereco is null then 'sem_endereco'
                  when v_segredo is null then 'sem_chave' end;
  if v_falta is not null then
    update privado.toque_de_aviso t set tentado_em = v_agora where t.unico;
    perform privado.registrar_aviso_que_nao_saiu(v_falta);
    return 0;
  end if;

  update privado.toque_de_aviso t
     set tentado_em = v_agora,
         pedido = net.http_post(
           url => v_endereco,
           body => jsonb_build_object('tipo', 'aviso_sem_confirmacao', 'quantos', v_total, 'casos', v_casos),
           headers => jsonb_build_object('Content-Type', 'application/json', 'x-agendador-secret', v_segredo),
           timeout_milliseconds => 10000)
   where t.unico;
  return 1;
end $$;

revoke all on privado.aviso_pedido, privado.toque_de_aviso from public, anon, authenticated, service_role;
revoke all on function privado.pendencia_de_aviso(text, uuid, boolean), privado.protocolo_da_retirada(uuid),
  privado.limpar_avisos_pedidos(integer), privado.registrar_aviso_que_nao_saiu(text), privado.causa_do_aviso(integer, text),
  privado.pendencias_do_protocolo(uuid), privado.pendencias_de_aviso(), privado.guardar_primeiro_pedido(),
  privado.avisos_sem_confirmacao(), privado.exigir_sem_relacao_com_o_aviso(uuid, uuid),
  privado.sem_relacao_com_o_aviso(uuid, uuid), privado.o_que_segura_o_aviso(uuid),
  privado.operacao_listar_avisos_sem_confirmacao(uuid, uuid), privado.operacao_confirmar_aviso_a_mao(text, text, uuid),
  privado.tocar_avisos_sem_confirmacao() from public, anon, authenticated;
grant execute on function privado.operacao_listar_avisos_sem_confirmacao(uuid, uuid),
  privado.operacao_confirmar_aviso_a_mao(text, text, uuid) to service_role;

-- No vigia, antes do toque, que continua o último passo.
do $troca$
declare
  c_bloco constant text := E'\n  begin\n    perform privado.tocar();\n  exception when others then\n    perform privado.registrar_falha_execucao(''alerta_que_toca'', ''erro'');\n  end;';
  c_novo  constant text := E'\n  begin\n    perform privado.tocar_avisos_sem_confirmacao();\n  exception when others then\n    perform privado.registrar_falha_execucao(''aviso_sem_confirmacao'', ''erro'');\n  end;';
  v_def   text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_bloco, '')) <> length(c_bloco) then
    raise exception 'verificar_saude mudou: confira onde entra o aviso sem confirmação';
  end if;
  execute replace(v_def, c_bloco, c_novo || c_bloco);
end $troca$;
