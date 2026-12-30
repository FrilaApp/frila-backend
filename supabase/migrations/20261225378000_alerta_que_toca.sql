-- O alerta que toca: enquanto houver caso urgente sem dono, uma mensagem no Slack, a cada 10 minutos, com todos os casos.
--
-- O e-mail de alerta continua como está e por outro caminho: se o Slack falhar, ele sai igual.
--
-- * Toca: denúncia urgente (imagem íntima, violência contra a mulher) sem decisão, e caso separado. Não toca se ninguém
--   estiver na tabela de destinos ou se faltar o segredo `slack_toque_url` no cofre: fica registrado "bloqueado".
-- * Para: caso decidido, comunicado (só resta esperar a validação de fora), ou assumido. Com a peça ainda no ar, assumir cala só 30 minutos; fora do ar, a posse vence pela
--   mesma conta da área da equipe (de 30 minutos a 4 horas, conforme o prazo).
-- * O texto leva só o tipo, o prazo e o protocolo curto. Nada de nome, relato, motivo do caso separado nem link.
-- * Sem agendamento novo: entra no `verificar_saude`, que já roda a cada 5 minutos.
-- * A posse fica em tabela própria, para não depender da área da equipe; onde ela existe, a posse de lá também vale.
--
-- Volta: supabase/operacao/voltar-alerta-que-toca.sql. Desligar na hora: esvaziar privado.toque_destino.

select set_config('lock_timeout', '2s', true);

create table privado.toque_destino (
  membro      text primary key constraint toque_destino_membro check (membro ~ '^[UW][A-Z0-9]{6,20}$'),
  incluido_em timestamptz not null default now()
);
comment on table privado.toque_destino is 'Quem o alerta menciona no Slack (ID de membro). Vazia: não toca.';

create table privado.toque (
  unico     boolean primary key default true constraint toque_unico check (unico),
  tocado_em timestamptz,
  resultado text constraint toque_resultado check (resultado in ('enviado', 'bloqueado')),
  pedido    bigint,
  falhas    smallint not null default 0
);
comment on table privado.toque is 'O último toque: quando, se saiu, o pedido à espera de resposta e as falhas seguidas.';
insert into privado.toque (unico) values (true);

create table privado.toque_posse (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  com           uuid not null references public.usuario (id),
  assumido_em   timestamptz not null
);
comment on table privado.toque_posse is 'Quem disse "assumi" pelo comando. Vence sozinha, pela conta de privado.toque_casos().';

alter table privado.toque_destino enable row level security;
alter table privado.toque enable row level security;
alter table privado.toque_posse enable row level security;
revoke all on privado.toque_destino, privado.toque, privado.toque_posse from public, anon, authenticated, service_role;

-- Os casos que ainda pedem gente, com o instante até onde a posse (se houver) cala cada um.
create function privado.toque_casos()
returns table (ocorrencia_id uuid, tipo text, decidir_ate timestamptz, cala_ate timestamptz)
language plpgsql stable security definer set search_path to '' as $$
declare
  r       record;
  v_desde timestamptz;
  v_area  timestamptz;
begin
  for r in
    select o.id, privado.motivo_do_caso(o.id) as motivo, o.criada_em, privado.denuncia_decidir_ate(o.id) as ate, privado.denuncia_separada(o.id) as separado,
           coalesce(privado.aviso_no_ar(o.id),
                    d.conteudo is not null and d.conteudo <> 'nenhum' and not privado.denuncia_esconde(o.id)) as no_ar
      from public.ocorrencia o
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
     where o.tipo = 'denuncia' and o.resolvido_em is null
       -- Já comunicado: não há o que a equipe fazer agora, e o alerta só toca quando há.
       and not exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id and g.comunicado_em is not null)
       and (privado.denuncia_separada(o.id)
            -- O motivo do caso, e não o da linha: a exclusão da conta de quem denunciou apaga o da linha.
            or (privado.motivo_urgente(privado.motivo_do_caso(o.id))
                and not exists (select 1 from privado.conteudo_escondido e
                                 where e.id = d.escondido_id and (e.decisao is not null or e.devolvido_em is not null))))
     order by 4 nulls last, 1
  loop
    select p.assumido_em into v_desde from privado.toque_posse p where p.ocorrencia_id = r.id;
    -- A posse dada na tela da área, onde ela existe.
    if to_regclass('privado.equipe_caso') is not null then
      execute 'select c.parado_desde from privado.equipe_caso c where c.ocorrencia_id = $1 and c.com is not null'
         into v_area using r.id;
      v_desde := greatest(v_desde, v_area);
    end if;
    ocorrencia_id := r.id;
    tipo := case when r.separado then 'caso separado'
                 when r.motivo = 'conteudo_intimo' then 'imagem íntima'
                 else 'violência contra a mulher' end;
    decidir_ate := r.ate;
    cala_ate := case
      when v_desde is null then null
      when r.no_ar then v_desde + interval '30 minutes'
      else least(v_desde + interval '4 hours',
                 greatest(v_desde + interval '30 minutes', coalesce(r.ate, v_desde) - interval '4 hours'))
    end;
    return next;
  end loop;
end $$;

create function privado.tocar()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora  timestamptz := privado.agora();
  v_est    privado.toque%rowtype;
  v_status integer;
  v_url    text;
  v_quem   text;
  v_linhas text;
  v_total  integer;
begin
  select * into v_est from privado.toque t where t.unico for update;

  -- A resposta do pedido anterior. Sem resposta ainda, espera a próxima rodada.
  if v_est.pedido is not null then
    select coalesce(r.status_code, 0) into v_status from net._http_response r where r.id = v_est.pedido;
    if found then
      v_est.falhas := case when v_status between 200 and 299 then 0 else least(v_est.falhas + 1, 1000) end;
      update privado.toque t set pedido = null, falhas = v_est.falhas where t.unico;
      if v_est.falhas >= 3 then
        perform privado.emitir_alerta('toque_falhou', v_est.falhas::numeric);
      end if;
    end if;
  end if;

  -- A cada 10 minutos. A folga é do agendador, que não dispara no segundo exato.
  if v_est.tocado_em is not null and v_est.tocado_em > v_agora - interval '9 minutes' then
    return 0;
  end if;

  select count(*),
         string_agg('• ' || c.tipo || ' · decidir até ' || coalesce(to_char(c.decidir_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'), 'sem prazo')
                    || ' · protocolo ' || left(replace(c.ocorrencia_id::text, '-', ''), 8), E'\n' order by c.n)
           filter (where c.n <= 15)
    into v_total, v_linhas
    from (select k.*, row_number() over (order by k.decidir_ate nulls last, k.ocorrencia_id) as n
            from privado.toque_casos() k where k.cala_ate is null or k.cala_ate <= v_agora) c;
  if v_total = 0 then
    return 0;
  end if;

  select string_agg('<@' || d.membro || '>', ' ' order by d.membro) into v_quem from privado.toque_destino d;
  select s.decrypted_secret into v_url from vault.decrypted_secrets s where s.name = 'slack_toque_url' limit 1;
  if v_quem is null or v_url is null then
    update privado.toque t set tocado_em = v_agora, resultado = 'bloqueado' where t.unico;
    return 0;
  end if;

  update privado.toque t
     set tocado_em = v_agora,
         resultado = 'enviado',
         pedido = net.http_post(
           url => v_url,
           body => jsonb_build_object('text', v_quem || E'\nURGENTE sem dono (' || v_total || E')\n' || v_linhas
                     || case when v_total > 15 then E'\n• e mais ' || (v_total - 15) else '' end),
           headers => jsonb_build_object('Content-Type', 'application/json'),
           timeout_milliseconds => 5000)
   where t.unico;
  return 1;
end $$;

-- "Assumi". O protocolo é o curto do alerta, ou o inteiro.
create function privado.operacao_assumir_toque(p_protocolo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_prefixo text := lower(replace(coalesce(p_protocolo, ''), '-', ''));
  v_oc      uuid;
  v_alvo    uuid;
  v_quantos integer;
begin
  if v_prefixo !~ '^[0-9a-f]{8,32}$' then
    perform public.erro(422, 'campo_invalido', 'protocolo');
  end if;
  select count(*), (array_agg(o.id))[1], (array_agg(o.usuario_id))[1] into v_quantos, v_oc, v_alvo
    from public.ocorrencia o
   where o.tipo = 'denuncia' and o.resolvido_em is null and replace(o.id::text, '-', '') like v_prefixo || '%';
  if v_quantos <> 1 then
    perform public.erro(422, 'campo_invalido', 'protocolo');
  end if;
  perform privado.operacao_exigir_operador(p_operador, v_alvo);
  perform privado.exigir_equipe_sem_relacao(p_operador, v_oc);

  insert into privado.toque_posse (ocorrencia_id, com, assumido_em) values (v_oc, p_operador, privado.agora())
  on conflict (ocorrencia_id) do update set com = excluded.com, assumido_em = excluded.assumido_em;

  return (select jsonb_build_object('protocolo', left(replace(v_oc::text, '-', ''), 8), 'cala_ate', c.cala_ate)
            from privado.toque_casos() c where c.ocorrencia_id = v_oc);
end $$;

revoke execute on function privado.toque_casos() from public, anon, authenticated;
revoke execute on function privado.tocar() from public, anon, authenticated;
revoke execute on function privado.operacao_assumir_toque(text, uuid) from public, anon, authenticated;
grant execute on function privado.operacao_assumir_toque(text, uuid) to service_role;

-- O vigia chama o toque. Uma falha dele não para o resto, e aparece como falha de execução.
do $troca$
declare
  c_vez constant text := 'v_alertas := v_alertas + privado.vigiar_avisos_sem_conta();';
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_vez, '')) <> length(c_vez) then
    raise exception 'verificar_saude mudou: confira onde entra o toque';
  end if;
  execute replace(v_def, c_vez, c_vez
    || E'\n  begin\n    perform privado.tocar();\n  exception when others then\n    perform privado.registrar_falha_execucao(''alerta_que_toca'', ''erro'');\n  end;');
end $troca$;
