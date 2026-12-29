-- 20261225417000_aviso_sem_confirmacao.sql
--
-- O apagamento espera o alerta confirmado. Quando a confirmação não vem, o alerta que toca avisa a equipe pelo Slack, por
-- um caminho que não é o do e-mail, e depois de um tempo uma pessoa sem relação com o caso pode confirmar à mão. Nada se
-- apaga sozinho.
--
-- * O pedido é da função `tocar-alerta`, com um tipo próprio: sem menção, sem contar como caso urgente e com o estado numa
--   tabela própria, para uma falha dele não pesar no toque de urgência.
-- * Sem agendamento novo: entra no `verificar_saude`, antes do toque.
--
-- Publique a função tocar-alerta antes. Volta: supabase/operacao/voltar-aviso-sem-confirmacao.sql.
set local lock_timeout = '5s';

-- ── 1. Desde quando o alerta é pedido ────────────────────────────────────────
alter table privado.alerta_emitido add column primeiro_em timestamptz;
comment on column privado.alerta_emitido.primeiro_em is
  'Primeiro pedido da sequência em curso: recomeça quando o alerta fica dias sem ser pedido.';

create function privado.marcar_primeiro_pedido()
returns trigger language plpgsql set search_path to '' as $$
begin
  if tg_op = 'UPDATE' and old.ultimo_em >= new.ultimo_em - interval '48 hours' then
    new.primeiro_em := coalesce(old.primeiro_em, old.ultimo_em);
  else
    new.primeiro_em := new.ultimo_em;
  end if;
  return new;
end $$;
create trigger alerta_primeiro_pedido before insert or update of ultimo_em on privado.alerta_emitido
  for each row execute function privado.marcar_primeiro_pedido();

-- ── 2. O que está esperando a confirmação ────────────────────────────────────
-- O que ainda é pedido (a rotina repete o pedido enquanto falta a confirmação), não tem a data do envio e está a até 7 dias
-- de vencer, que é o que a confirmação alcança. Na retirada entra também o que não voltou na reanálise.
create function privado.avisos_sem_confirmacao()
returns table (protocolo uuid, vaga_id uuid, escondido_id uuid, pedido_desde timestamptz, vence_em timestamptz)
language sql stable security definer set search_path to '' as $$
  with pedidos as (
    select right(a.codigo, 32) as chave, min(coalesce(a.primeiro_em, a.ultimo_em)) as desde
      from privado.alerta_emitido a
     where a.codigo ~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' and a.ultimo_em > privado.agora() - interval '48 hours'
     group by 1),
  espera as (
    select o.ocorrencia_id as protocolo, o.vaga_id, null::uuid as escondido_id, privado.vaga_escondida_vence_em(o.vaga_id) as vence_em
      from privado.vaga_ocultada o where o.apagado_em is null and privado.vaga_avisada_em(o.vaga_id) is null
    union all
    select t.ocorrencia_id, t.vaga_id, null, privado.texto_escondido_vence_em(t.vaga_id)
      from privado.texto_da_vaga_ocultado t where t.apagado_em is null and privado.texto_avisado_em(t.vaga_id) is null
    union all
    -- O protocolo do conteúdo retirado é o da primeira denúncia; sem denúncia, o da própria retirada.
    select coalesce((select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                      where d.escondido_id = e.id order by o.criada_em, o.id limit 1), e.id),
           null, e.id, privado.vence_o_original(e.decisao, e.decidido_em)
      from privado.conteudo_escondido e
     where e.decisao = 'retirar' and e.aviso_de_apagamento_em is null
       and (e.devolvido_em is null and e.apagado_em is null
              or e.devolvido_em is not null and (e.nao_voltou is not null or e.conteudo = 'nome' and e.original ? 'nome')))
  select e.protocolo, e.vaga_id, e.escondido_id, p.desde, e.vence_em
    from espera e join pedidos p on p.chave = replace(e.protocolo::text, '-', '')
   where e.vence_em <= privado.agora() + interval '7 days'
$$;

-- A regra de relação é a de quem decide o caso: a das denúncias (a do protocolo, as sobre o mesmo conteúdo e as sobre a
-- vaga) e a de quem publicou. O protocolo do que a equipe escondeu é um chamado em nome de quem escondeu, que não é parte.
create function privado.exigir_sem_relacao_com_o_aviso(p_operador uuid, p_protocolo uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  r record;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  perform privado.exigir_equipe_sem_relacao(p_operador, o.id)
     from public.ocorrencia o where o.id = p_protocolo and o.tipo = 'denuncia';
  for r in select a.vaga_id, a.escondido_id from privado.avisos_sem_confirmacao() a where a.protocolo = p_protocolo loop
    if r.escondido_id is not null then
      perform privado.exigir_sem_relacao_com_o_conteudo(p_operador, p_protocolo, r.escondido_id);
    end if;
    if r.vaga_id is not null then
      perform privado.exigir_equipe_sem_relacao(p_operador, c.id)
         from public.ocorrencia c
        where c.tipo = 'denuncia' and exists (select 1 from privado.vagas_da_denuncia(c.id) x (id) where x.id = r.vaga_id);
      if exists (select 1 from public.vaga v
                  where v.id = r.vaga_id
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

-- ── 3. A lista e a confirmação à mão ─────────────────────────────────────────
-- A lista de ações cresce a partir da que está em vigor: outras migrações já puseram as delas.
do $acao$
declare
  c_um constant text := '''abrir''::text';
  v_def text := (select pg_get_constraintdef(c.oid) from pg_constraint c
                  where c.conrelid = 'privado.equipe_registro'::regclass and c.conname = 'equipe_registro_acao');
begin
  if length(v_def) - length(replace(v_def, c_um, '')) <> length(c_um) then
    raise exception 'equipe_registro_acao mudou: confira a lista de ações';
  end if;
  alter table privado.equipe_registro drop constraint equipe_registro_acao;
  execute 'alter table privado.equipe_registro add constraint equipe_registro_acao '
    || replace(v_def, c_um, '''confirmar_aviso_a_mao''::text, ' || c_um);
end $acao$;

-- Só protocolo e datas: nem o texto, nem de quem é.
create function privado.operacao_listar_avisos_sem_confirmacao(p_operador uuid)
returns table (protocolo uuid, pedido_desde timestamptz, vence_em timestamptz, confirmar_a_partir_de timestamptz)
language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  return query
    select x.protocolo, x.desde, x.vence, x.desde + interval '7 days'
      from (select a.protocolo, min(a.pedido_desde) as desde, min(a.vence_em) as vence
              from privado.avisos_sem_confirmacao() a group by a.protocolo) x
     where x.desde <= privado.agora() - interval '24 hours' and privado.sem_relacao_com_o_aviso(p_operador, x.protocolo)
     order by x.vence nulls last, x.protocolo;
end $$;

-- "Vi, pode apagar": vale como o envio confirmado, e os dias de espera contam daqui.
create function privado.operacao_confirmar_aviso_a_mao(p_protocolo text, p_motivo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_prefixo text := lower(replace(coalesce(p_protocolo, ''), '-', ''));
  v_motivo  text := btrim(coalesce(p_motivo, ''));
  v_oc      uuid;
  v_quantos integer;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if v_prefixo !~ '^[0-9a-f]{8,32}$' then
    perform public.erro(422, 'campo_invalido', 'protocolo');
  end if;
  select count(distinct a.protocolo)::integer, (array_agg(a.protocolo))[1] into v_quantos, v_oc
    from privado.avisos_sem_confirmacao() a
   where replace(a.protocolo::text, '-', '') like v_prefixo || '%';
  if v_quantos <> 1 then
    perform public.erro(422, 'campo_invalido', 'protocolo');
  end if;
  perform privado.exigir_sem_relacao_com_o_aviso(p_operador, v_oc);
  if length(v_motivo) not between 10 and 500 then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  -- Antes da data da lista, o que se faz é consertar o envio.
  if exists (select 1 from privado.avisos_sem_confirmacao() a
              where a.protocolo = v_oc and a.pedido_desde > privado.agora() - interval '7 days') then
    perform public.erro(409, 'ainda_no_prazo');
  end if;

  perform privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || replace(v_oc::text, '-', ''));
  if exists (select 1 from privado.avisos_sem_confirmacao() a where a.protocolo = v_oc) then
    perform public.erro(409, 'aviso_nao_gravado');
  end if;
  perform privado.equipe_registrar(v_oc, p_operador, 'confirmar_aviso_a_mao', v_motivo);
  return jsonb_build_object('protocolo', left(replace(v_oc::text, '-', ''), 8), 'confirmado_em', privado.agora());
end $$;

-- ── 4. O toque ───────────────────────────────────────────────────────────────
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

create function privado.tocar_avisos_sem_confirmacao()
returns integer language plpgsql security definer set search_path to '' set lock_timeout to '2s' as $$
declare
  v_agora    timestamptz := privado.agora();
  v_est      privado.toque_de_aviso%rowtype;
  v_res      text;
  v_veio     boolean;
  v_canal    text;
  v_endereco text;
  v_segredo  text;
  v_casos    jsonb;
  v_total    integer;
begin
  select * into v_est from privado.toque_de_aviso t where t.unico for update skip locked;
  if not found then
    return 0;
  end if;

  if v_est.pedido is not null then
    select case when r.status_code between 200 and 299 and r.content is json object then r.content::jsonb ->> 'resultado' end
      into v_res from net._http_response r where r.id = v_est.pedido;
    v_veio := found;
    if not v_veio and v_est.tentado_em > v_agora - interval '9 minutes' then
      return 0;
    end if;
    if v_res = 'enviado' then
      v_est.enviado_em := v_est.tentado_em;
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
  if v_canal is not null and exists (select 1 from privado.toque_destino) then
    v_endereco := coalesce(
      (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'toque_function_url' limit 1),
      nullif(current_setting('frila.toque_function_url', true), ''),
      (select replace(s.decrypted_secret, '/despachar', '/tocar-alerta') from vault.decrypted_secrets s
        where s.name = 'edge_function_url' and s.decrypted_secret like '%/despachar' limit 1));
    v_segredo := coalesce(
      (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'agendador_secret' limit 1),
      nullif(current_setting('frila.agendador_secret', true), ''));
  end if;
  if v_endereco is null or v_segredo is null then
    update privado.toque_de_aviso t set tentado_em = v_agora where t.unico;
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

revoke all on privado.toque_de_aviso from public, anon, authenticated, service_role;
revoke all on function privado.marcar_primeiro_pedido(), privado.avisos_sem_confirmacao(),
  privado.exigir_sem_relacao_com_o_aviso(uuid, uuid), privado.sem_relacao_com_o_aviso(uuid, uuid),
  privado.operacao_listar_avisos_sem_confirmacao(uuid), privado.operacao_confirmar_aviso_a_mao(text, text, uuid),
  privado.tocar_avisos_sem_confirmacao() from public, anon, authenticated;
grant execute on function privado.operacao_listar_avisos_sem_confirmacao(uuid),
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
