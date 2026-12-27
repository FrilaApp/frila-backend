-- O alerta que toca: quando ele fala e quando ele cala.
--
-- * Caso separado já comunicado só cala se o conteúdo não está mais no ar.
-- * "Sem indício" com a decisão do aviso em aberto continua tocando, mesmo com a denúncia encerrada, até ela ser registrada.
-- * Pedido ao Slack sem resposta até o toque seguinte conta como falha.
-- * A mensagem não diz o tipo do caso: uma linha igual para todos, com o prazo e o protocolo curto.
-- * O banco não posta no Slack: chama a função `tocar-alerta` com o segredo do agendador, como as outras chamadas, e manda
--   só quantos casos há e, de cada um, o prazo e o protocolo curto. A chave do robô é segredo da função; o banco não a vê.
--   O endereço vem de `toque_function_url` (ou de `edge_function_url`, trocando o /despachar); o canal e as menções, das
--   tabelas, lidos pela função. Sem endereço, segredo, canal ou destinatário, registra "bloqueado".
-- * O toque é o último passo do vigia e não espera trava de ninguém.
-- * Urgência e prazo usam o motivo do caso (privado.motivo_do_caso): no toque, no prazo de decisão, no alerta por e-mail e
--   nas horas da tela da equipe.
--
-- Volta do toque inteiro: supabase/operacao/voltar-alerta-que-toca.sql.

select set_config('lock_timeout', '2s', true);

-- O prazo de decisão: os três pontos que liam o motivo da linha.
do $troca$
declare
  t record;
  v_def text := pg_get_functiondef('privado.denuncia_decidir_ate(uuid,interval)'::regprocedure);
begin
  for t in select * from (values
    ('motivo_urgente(o.motivo)', 'motivo_urgente(privado.motivo_do_caso(o.id))'),
    ('case o.motivo when', 'case privado.motivo_do_caso(o.id) when'),
    ('denuncia_prazo_ate(o.motivo,', 'denuncia_prazo_ate(privado.motivo_do_caso(o.id),')
  ) v (antes, depois)
  loop
    if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
      raise exception 'denuncia_decidir_ate mudou: confira onde entra o motivo do caso';
    end if;
    v_def := replace(v_def, t.antes, t.depois);
  end loop;
  execute v_def;
end $troca$;

-- As horas do prazo na tela da equipe. O texto do motivo mostrado continua o da linha.
do $troca$
declare
  t record;
  v_def text := pg_get_functiondef('privado.equipe_dados_do_caso(uuid)'::regprocedure);
begin
  for t in select * from (values
    ('o.motivo = ''outro''', 'privado.motivo_do_caso(o.id) = ''outro'''),
    ('motivo_urgente(o.motivo)', 'motivo_urgente(privado.motivo_do_caso(o.id))'),
    ('case o.motivo when', 'case privado.motivo_do_caso(o.id) when')
  ) v (antes, depois)
  loop
    if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
      raise exception 'equipe_dados_do_caso mudou: confira onde entra o motivo do caso';
    end if;
    v_def := replace(v_def, t.antes, t.depois);
  end loop;
  execute v_def;
end $troca$;

-- O conteúdo ainda está à vista? A mesma conta que o aviso sem conta já faz, para qualquer denúncia.
create function privado.toque_no_ar(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(privado.aviso_no_ar(p_ocorrencia), (
    select case
             when coalesce(d.conteudo, 'nenhum') = 'nenhum' or privado.denuncia_esconde(o.id) then false
             -- Peça que não se confere daqui: segue como à vista.
             when (o.usuario_id is null and o.estabelecimento_id is null)
                  or d.conteudo not in ('foto_perfil', 'texto_perfil', 'texto_vaga')
                  or (d.conteudo = 'texto_perfil' and o.usuario_id is null)
                  or (d.conteudo = 'texto_vaga' and d.vaga_id is null) then true
             when d.conteudo = 'texto_vaga' then exists (
               select 1 from public.vaga v
                where v.estabelecimento_id = o.estabelecimento_id and (v.id = d.vaga_id or v.estado = 'publicada')
                  and not privado.texto_da_vaga_oculto(v.id))
             else exists (select 1 from privado.peca_agora(d.conteudo, o.usuario_id, o.estabelecimento_id, null, null) p where p.no_ar)
           end
      from public.ocorrencia o
      join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
     where o.id = p_ocorrencia), false)
$$;
revoke execute on function privado.toque_no_ar(uuid) from public, anon, authenticated;

create or replace function privado.toque_casos()
returns table (ocorrencia_id uuid, tipo text, decidir_ate timestamptz, cala_ate timestamptz)
language plpgsql stable security definer set search_path to '' as $$
declare
  r       record;
  v_desde timestamptz;
  v_area  timestamptz;
begin
  for r in
    select x.id, x.motivo, x.separado, x.no_ar,
           -- A decisão do aviso tem 24 horas a contar da marca, e não o prazo da denúncia.
           case when x.aviso_pendente then x.marcado_em + interval '24 hours' else privado.denuncia_decidir_ate(x.id) end as ate
      from (
        select o.id, privado.motivo_do_caso(o.id) as motivo, privado.denuncia_separada(o.id) as separado,
               privado.toque_no_ar(o.id) as no_ar, d.escondido_id, g.marcado_em, g.comunicado_em,
               coalesce(g.marca = 'sem_indicio' and g.aviso_decisao is null, false) as aviso_pendente
          from public.ocorrencia o
          left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
          left join privado.guarda_menor g on g.ocorrencia_id = o.id
         where o.tipo = 'denuncia'
           and (o.resolvido_em is null or (g.marca = 'sem_indicio' and g.aviso_decisao is null))
      ) x
     where x.aviso_pendente
        -- Comunicado e fora do ar: só se espera a validação, e o alerta só toca quando há o que fazer.
        or ((x.comunicado_em is null or x.no_ar)
            and (x.separado
                 or (privado.motivo_urgente(x.motivo)
                     and not exists (select 1 from privado.conteudo_escondido e
                                      where e.id = x.escondido_id and (e.decisao is not null or e.devolvido_em is not null)))))
     order by 5 nulls last, 1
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

alter table privado.toque add column canal text constraint toque_canal check (canal ~ '^[CG][A-Z0-9]{8,}$');
comment on column privado.toque.canal is 'Canal do Slack onde o alerta é postado. Vazio: não toca. Não é segredo.';

create or replace function privado.tocar()
returns integer language plpgsql security definer set search_path to '' set lock_timeout to '2s' as $$
declare
  v_agora    timestamptz := privado.agora();
  v_est      privado.toque%rowtype;
  v_res      text;
  v_veio     boolean;
  v_endereco text;
  v_segredo  text;
  v_casos    jsonb;
  v_total    integer;
begin
  -- Outra rodada com o toque na mão: deixa com ela, sem esperar.
  select * into v_est from privado.toque t where t.unico for update skip locked;
  if not found then
    return 0;
  end if;

  -- A resposta do pedido anterior. Sem ela até o toque seguinte, conta como falha.
  if v_est.pedido is not null then
    select case when r.status_code between 200 and 299 and r.content is json object then r.content::jsonb ->> 'resultado' end
      into v_res from net._http_response r where r.id = v_est.pedido;
    v_veio := found;
    if v_veio or v_est.tocado_em <= v_agora - interval '9 minutes' then
      -- "bloqueado" é a função dizendo que falta a chave ou a configuração: não é falha do envio.
      if v_res = 'bloqueado' then
        update privado.toque t set pedido = null, resultado = 'bloqueado' where t.unico;
      else
        v_est.falhas := case when v_res = 'enviado' then 0 else least(v_est.falhas + 1, 1000) end;
        update privado.toque t set pedido = null, falhas = v_est.falhas where t.unico;
        if v_est.falhas >= 3 then
          perform privado.emitir_alerta('toque_falhou', v_est.falhas::numeric);
        end if;
      end if;
    end if;
  end if;

  -- A cada 10 minutos. A folga é do agendador, que não dispara no segundo exato.
  if v_est.tocado_em is not null and v_est.tocado_em > v_agora - interval '9 minutes' then
    return 0;
  end if;

  -- De cada caso vão só o prazo e o protocolo curto: o tipo aparece ao abrir o caso.
  select count(*)::integer,
         jsonb_agg(jsonb_build_object('prazo', to_char(c.decidir_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'),
                                      'protocolo', left(replace(c.ocorrencia_id::text, '-', ''), 8)) order by c.n)
           filter (where c.n <= 15)
    into v_total, v_casos
    from (select k.*, row_number() over (order by k.decidir_ate nulls last, k.ocorrencia_id) as n
            from privado.toque_casos() k where k.cala_ate is null or k.cala_ate <= v_agora) c;
  if v_total = 0 then
    return 0;
  end if;

  if v_est.canal is not null and exists (select 1 from privado.toque_destino) then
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
    update privado.toque t set tocado_em = v_agora, resultado = 'bloqueado' where t.unico;
    return 0;
  end if;

  update privado.toque t
     set tocado_em = v_agora,
         resultado = 'enviado',
         pedido = net.http_post(
           url => v_endereco,
           body => jsonb_build_object('quantos', v_total, 'casos', v_casos),
           headers => jsonb_build_object('Content-Type', 'application/json', 'x-agendador-secret', v_segredo),
           timeout_milliseconds => 10000)
   where t.unico;
  return 1;
end $$;

-- "Assumi" vale para o que está no alerta, também o caso encerrado que ainda espera a decisão do aviso.
create or replace function privado.operacao_assumir_toque(p_protocolo text, p_operador uuid)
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
  select count(*), (array_agg(c.ocorrencia_id))[1] into v_quantos, v_oc
    from privado.toque_casos() c
   where replace(c.ocorrencia_id::text, '-', '') like v_prefixo || '%';
  if v_quantos <> 1 then
    perform public.erro(422, 'campo_invalido', 'protocolo');
  end if;
  select o.usuario_id into v_alvo from public.ocorrencia o where o.id = v_oc;
  perform privado.operacao_exigir_operador(p_operador, v_alvo);
  perform privado.exigir_equipe_sem_relacao(p_operador, v_oc);

  insert into privado.toque_posse (ocorrencia_id, com, assumido_em) values (v_oc, p_operador, privado.agora())
  on conflict (ocorrencia_id) do update set com = excluded.com, assumido_em = excluded.assumido_em;

  return (select jsonb_build_object('protocolo', left(replace(v_oc::text, '-', ''), 8), 'cala_ate', c.cala_ate)
            from privado.toque_casos() c where c.ocorrencia_id = v_oc);
end $$;

-- No vigia: o alerta por e-mail passa a usar o motivo do caso, e o toque vai para o fim, depois de todos os outros.
do $troca$
declare
  c_motivo constant text := E'and o.autor_id is not null\n     and privado.motivo_urgente(o.motivo)';
  c_bloco  constant text := E'\n  begin\n    perform privado.tocar();\n  exception when others then\n    perform privado.registrar_falha_execucao(''alerta_que_toca'', ''erro'');\n  end;';
  c_fim    constant text := E'\n  return v_alertas;';
  v_def    text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_motivo, '')) <> length(c_motivo)
     or length(v_def) - length(replace(v_def, c_bloco, '')) <> length(c_bloco)
     or length(v_def) - length(replace(v_def, c_fim, '')) <> length(c_fim) then
    raise exception 'verificar_saude mudou: confira o motivo e o lugar do toque';
  end if;
  v_def := replace(v_def, c_motivo, E'and o.autor_id is not null\n     and privado.motivo_urgente(privado.motivo_do_caso(o.id))');
  v_def := replace(v_def, c_bloco, '');
  execute replace(v_def, c_fim, c_bloco || c_fim);
end $troca$;
