-- As cópias do texto denunciado somem junto, na mesma transação da denúncia.
--
-- Ao esconder o texto de uma vaga, saem também: o endereço escrito nela (`local`, que passa a ser a frase; o ponto, a região e
-- o horário ficam), o mesmo texto nas vagas do mesmo evento e nas ligadas por origem (chamada direta convertida e
-- republicação), em toda a cadeia, e o nome e o endereço do evento. Ao esconder o motivo de um cancelamento, saem as cópias
-- dele nos outros turnos dessas vagas. Devolver repõe cada uma; retirar deixa todas fora. Antes de retirar, o comando diz
-- quantas outras vagas da casa têm o mesmo texto.
-- Denunciar uma cópia é denunciar o mesmo conteúdo: a denúncia entra no mesmo registro. O arquivo de "Exportar meus dados"
-- traz o endereço como era enquanto não há decisão, como já faz com os outros textos.
-- As cópias do motivo de cancelamento e o que a equipe vê antes de retirar vêm na 20261225374000.
--
-- Volta: supabase/operacao/voltar-copias-do-texto.sql (desfaz as duas).

select set_config('lock_timeout', '2s', true);

alter table privado.texto_da_vaga_ocultado add column if not exists local text;
comment on column privado.texto_da_vaga_ocultado.local is
  'O endereço escrito na vaga, quando o esconder automático o tirou. Nulo: ficou na vaga.';

-- ── 1. Quais vagas são cópia ──────────────────────────────────────────────────

-- A vaga, as do mesmo evento e as ligadas por origem, nos dois sentidos e em toda a cadeia.
create function privado.vagas_da_mesma_origem(p_vaga uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  with recursive ligada (id) as (
    select p_vaga
    union
    select x.id
      from ligada l
      join public.vaga o on o.id = l.id
     cross join lateral (
        select v.id from public.vaga v where v.evento_id = o.evento_id
        union all select v.id from public.vaga v where v.vaga_origem_id = o.id
        union all select v.id from public.vaga v where v.republicada_de = o.id
        union all select o.vaga_origem_id
        union all select o.republicada_de) x (id)
     where x.id is not null
  )
  select id from ligada
$$;

-- O texto da vaga como foi escrito, esteja ele no ar ou guardado.
create function privado.texto_escrito_na_vaga(p_vaga uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_array(
           case when g.vaga_id is null then v.responsavel_local else g.responsavel_local end,
           case when g.vaga_id is null then v.traje else g.traje end,
           case when g.vaga_id is null then v.observacoes else g.observacoes end,
           coalesce(g.local, v.local))
    from public.vaga v
    left join privado.texto_da_vaga_ocultado g on g.vaga_id = v.id
   where v.id = p_vaga
$$;

create function privado.vagas_do_mesmo_texto(p_vaga uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select x.id from privado.vagas_da_mesma_origem(p_vaga) x (id)
   where privado.texto_escrito_na_vaga(x.id) = privado.texto_escrito_na_vaga(p_vaga)
$$;

-- A função das vagas ligadas a uma denúncia passa a usar a mesma regra de cópia.
create or replace function privado.vagas_da_denuncia(p_oc uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  with direta (vaga) as (
    select x.vaga
      from public.ocorrencia o
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
      left join privado.conteudo_escondido e on e.id = d.escondido_id
      left join lateral privado.conteudo_da_denuncia(o.id) c on true
     cross join lateral (values
        (d.vaga_id),
        ((select p.vaga_id from public.turno t join public.posicao p on p.id = t.posicao_id where t.id = o.turno_id)),
        ((select ch.vaga_id from public.chamada ch where ch.id = o.chamada_id)),
        (case when c.conteudo = 'texto_vaga' then c.referencia end),
        (case when e.conteudo = 'texto_vaga' then e.referencia end),
        ((select ch.vaga_id from public.chamada ch where c.conteudo = 'recado_chamada' and ch.id = c.referencia))
      ) x (vaga)
     where o.id = p_oc and o.tipo = 'denuncia'
    union
    select case r.conteudo
             when 'texto_vaga' then r.referencia
             when 'recado_chamada' then (select ch.vaga_id from public.chamada ch where ch.id = r.referencia)
             else privado.vaga_da_retirada(l.retirada)
           end
      from privado.retirada_ligada_a_denuncia l
      left join privado.conteudo_escondido r on r.id = l.retirada
     where l.ocorrencia_id = p_oc
  )
  select vaga from direta where vaga is not null
  union
  select m.id from direta d cross join lateral privado.vagas_do_mesmo_texto(d.vaga) m (id) where d.vaga is not null
$$;

-- ── 2. Esconder e devolver ────────────────────────────────────────────────────

-- Tira do ar o texto, o endereço escrito e o nome do evento da vaga e das cópias. Devolve o que guardar no registro, ou nulo
-- quando não havia mais nada a tirar ou quando o que saiu se somou a um registro que já existia.
create function privado.esconder_texto_das_vagas(p_ocorrencia uuid, p_vaga uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  c_texto  constant text := 'Texto não disponível';
  c_evento constant text := 'Nome do evento não disponível';
  v_vagas   uuid[];
  v_v       public.vaga%rowtype;
  v_ev      record;
  v_copias  jsonb := '[]'::jsonb;
  v_locais  jsonb := '[]'::jsonb;
  v_eventos jsonb := '[]'::jsonb;
  v_novo    jsonb;
  v_antigo  privado.conteudo_escondido%rowtype;
  v_texto   boolean := false;
begin
  -- As travas em ordem de id, e a lista relida depois delas.
  v_vagas := array(select privado.vagas_do_mesmo_texto(p_vaga));
  perform 1 from public.vaga v where v.id = any (v_vagas) order by v.id for no key update;
  v_vagas := array(select privado.vagas_do_mesmo_texto(p_vaga));

  for v_v in select * from public.vaga v where v.id = any (v_vagas) order by v.id loop
    insert into privado.texto_da_vaga_ocultado (vaga_id, ocorrencia_id, oculto_em, responsavel_local, traje, observacoes, local)
    values (v_v.id, p_ocorrencia, privado.agora(), v_v.responsavel_local, v_v.traje, v_v.observacoes, v_v.local)
    on conflict (vaga_id) do nothing;
    if found then
      update public.vaga v set responsavel_local = c_texto, traje = null, observacoes = null, local = c_texto where v.id = v_v.id;
      if v_v.id = p_vaga then v_texto := true; else v_copias := v_copias || to_jsonb(v_v.id); end if;
    else
      -- O texto já estava escondido à mão, que não tira o endereço escrito.
      update privado.texto_da_vaga_ocultado t set local = v_v.local where t.vaga_id = v_v.id and t.local is null and v_v.local <> c_texto;
      if found then
        update public.vaga v set local = c_texto where v.id = v_v.id;
        v_locais := v_locais || to_jsonb(v_v.id);
      end if;
    end if;
  end loop;

  for v_ev in select e.id, e.nome, e.local from public.evento e
               where e.id in (select v.evento_id from public.vaga v where v.id = any (v_vagas)) order by e.id for no key update loop
    if v_ev.nome <> c_evento or v_ev.local <> c_texto then
      v_eventos := v_eventos || jsonb_build_object('id', v_ev.id, 'nome', v_ev.nome, 'local', v_ev.local);
      update public.evento e set nome = c_evento, local = c_texto where e.id = v_ev.id;
    end if;
  end loop;

  select jsonb_strip_nulls(jsonb_build_object(
           'texto', case when v_texto then true end,
           'copias', nullif(v_copias, '[]'),
           'locais', nullif(v_locais, '[]'),
           'eventos', nullif(v_eventos, '[]'),
           'evento_id', (select x ->> 'id' from jsonb_array_elements(v_eventos) x
                          where (x ->> 'id')::uuid = (select v.evento_id from public.vaga v where v.id = p_vaga)),
           'evento_nome', (select x ->> 'nome' from jsonb_array_elements(v_eventos) x
                            where (x ->> 'id')::uuid = (select v.evento_id from public.vaga v where v.id = p_vaga))))
    into v_novo;
  if v_novo = '{}' then
    return null;
  end if;
  -- O que a equipe ocultou à mão é decisão dela: saindo agora só o endereço, o registro fica como o dela.
  if v_novo ? 'locais' and not v_novo ?| array['texto', 'copias', 'eventos'] then
    v_novo := v_novo || '{"ja_escondido": true}';
  end if;

  select * into v_antigo from privado.conteudo_escondido e
   where e.conteudo = 'texto_vaga' and e.devolvido_em is null
     and (e.referencia = p_vaga or coalesce(e.original -> 'copias', '[]') ? p_vaga::text)
   order by e.escondido_em desc limit 1;
  if found then
    update privado.conteudo_escondido e
       set original = e.original || (v_novo - array['copias', 'locais', 'eventos', 'ja_escondido'])
           || jsonb_strip_nulls(jsonb_build_object(
                'copias', nullif(coalesce(e.original -> 'copias', '[]') || v_copias, '[]'),
                'locais', nullif(coalesce(e.original -> 'locais', '[]') || v_locais, '[]'),
                'eventos', nullif(coalesce(e.original -> 'eventos', '[]') || v_eventos, '[]')))
     where e.id = v_antigo.id;
    return null;
  end if;
  return v_novo;
end $$;

create function privado.devolver_texto_das_vagas(p_id uuid, p_vaga uuid, p_original jsonb)
returns void language plpgsql security definer set search_path to '' as $$
declare
  c_texto constant text := 'Texto não disponível';
  v_vagas   uuid[];
  v_ev      jsonb;
  v_retidos jsonb := '[]'::jsonb;
begin
  v_vagas := array(select p_vaga where p_original ? 'texto'
                   union select x::uuid from jsonb_array_elements_text(coalesce(p_original -> 'copias', '[]')) x);
  perform 1 from public.vaga v
    where v.id = any (v_vagas || array(select x::uuid from jsonb_array_elements_text(coalesce(p_original -> 'locais', '[]')) x))
    order by v.id for no key update;

  -- Só repõe o que continua com a frase: o que a pessoa escreveu depois, ou a retenção apagou, fica.
  with guardado as (delete from privado.texto_da_vaga_ocultado t where t.vaga_id = any (v_vagas) returning t.*)
  update public.vaga v
     set responsavel_local = case when v.responsavel_local = c_texto then g.responsavel_local else v.responsavel_local end,
         traje             = case when v.responsavel_local = c_texto then g.traje else v.traje end,
         observacoes       = case when v.responsavel_local = c_texto then g.observacoes else v.observacoes end,
         local             = case when v.local = c_texto and g.local is not null then g.local else v.local end
    from guardado g where v.id = g.vaga_id;

  -- Onde só o endereço saiu, o texto segue como a equipe deixou.
  update public.vaga v set local = g.local
    from privado.texto_da_vaga_ocultado g
   where g.vaga_id = v.id and g.local is not null and v.local = c_texto and coalesce(p_original -> 'locais', '[]') ? v.id::text;
  update privado.texto_da_vaga_ocultado g set local = null where coalesce(p_original -> 'locais', '[]') ? g.vaga_id::text;

  for v_ev in
    select x from jsonb_array_elements(coalesce(p_original -> 'eventos', '[]')) x
    union all
    -- Registro anterior a esta migração: só o nome.
    select jsonb_build_object('id', p_original ->> 'evento_id', 'nome', p_original ->> 'evento_nome')
     where not p_original ? 'eventos' and p_original ? 'evento_id'
  loop
    -- Havendo caso separado em qualquer vaga do evento, o nome dele não volta; fica guardado no registro.
    if exists (select 1 from public.vaga v where v.evento_id = (v_ev ->> 'id')::uuid and privado.vaga_com_caso_separado(v.id)) then
      v_retidos := v_retidos || v_ev;
      continue;
    end if;
    update public.evento e
       set nome  = case when e.nome = 'Nome do evento não disponível' then v_ev ->> 'nome' else e.nome end,
           local = case when e.local = c_texto and v_ev ? 'local' then v_ev ->> 'local' else e.local end
     where e.id = (v_ev ->> 'id')::uuid;
  end loop;
  if v_retidos <> '[]' then
    update privado.conteudo_escondido e set original = e.original || jsonb_build_object('eventos_retidos', v_retidos) where e.id = p_id;
  end if;
end $$;

-- ── 3. O arquivo de "Exportar meus dados" ─────────────────────────────────────

-- Até haver decisão, o endereço sai como era nos turnos e nas candidaturas.
create function privado.enderecos_do_arquivo(p_arquivo jsonb)
returns jsonb language sql stable security definer set search_path to '' as $$
  with guardado as (
    select g.vaga_id, g.local from privado.texto_da_vaga_ocultado g
     where g.local is not null
       and exists (select 1 from privado.conteudo_escondido e
                    where e.conteudo = 'texto_vaga' and e.devolvido_em is null and e.decisao is null
                      and (e.referencia = g.vaga_id or coalesce(e.original -> 'copias', '[]') ? g.vaga_id::text))
  )
  select p_arquivo || jsonb_object_agg(k.chave, (
           select coalesce(jsonb_agg(case when x.o #>> '{vaga,local}' = 'Texto não disponível' and g.local is not null
                                          then jsonb_set(x.o, '{vaga,local}', to_jsonb(g.local)) else x.o end order by x.n), '[]')
             from jsonb_array_elements(p_arquivo -> k.chave) with ordinality x (o, n)
             left join guardado g on g.vaga_id = (x.o #>> '{vaga,id}')::uuid))
    from (values ('turnos'), ('candidaturas')) k (chave)
$$;

revoke execute on function privado.enderecos_do_arquivo(jsonb), privado.vagas_da_mesma_origem(uuid), privado.texto_escrito_na_vaga(uuid), privado.vagas_do_mesmo_texto(uuid),
  privado.esconder_texto_das_vagas(uuid, uuid), privado.devolver_texto_das_vagas(uuid, uuid, jsonb) from public, anon, authenticated, service_role;

-- ── 4. Os pontos das funções em vigor. Cada um tem de estar uma vez só. ──────
do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.esconder_conteudo(uuid)',
$a$    select * into v_vaga from public.vaga v where v.id = v_ref for no key update;
    v_identidade := privado.identidade_da_peca(v_d.conteudo, v_o.usuario_id, v_o.estabelecimento_id, v_d.vaga_id, v_o.midia_id);
    insert into privado.texto_da_vaga_ocultado (vaga_id, ocorrencia_id, oculto_em, responsavel_local, traje, observacoes)
    values (v_ref, p_ocorrencia, privado.agora(), v_vaga.responsavel_local, v_vaga.traje, v_vaga.observacoes)
    on conflict (vaga_id) do nothing;
    if found then
      update public.vaga v set responsavel_local = c_vaga, traje = null, observacoes = null where v.id = v_ref;
      v_original := jsonb_build_object('texto', true);
    end if;
    if v_vaga.evento_id is not null then
      select jsonb_build_object('evento_id', e.id, 'evento_nome', e.nome) into v_evento
        from public.evento e where e.id = v_vaga.evento_id and e.nome <> c_evento for no key update;
      if found then
        update public.evento e set nome = c_evento where e.id = v_vaga.evento_id;
        v_original := coalesce(v_original, '{}') || v_evento;
      end if;
    end if;
$a$,
$b$    -- Todas as cópias presas em ordem de id, e só então a identidade do que vai sair.
    perform 1 from public.vaga v where v.id in (select privado.vagas_do_mesmo_texto(v_ref)) order by v.id for no key update;
    v_identidade := privado.identidade_da_peca(v_d.conteudo, v_o.usuario_id, v_o.estabelecimento_id, v_d.vaga_id, v_o.midia_id);
    v_original := privado.esconder_texto_das_vagas(p_ocorrencia, v_ref);
$b$),
    -- A denúncia de uma cópia entra no registro que já guarda o mesmo conteúdo.
    ('privado.esconder_conteudo(uuid)',
$a$     where e.conteudo = v_d.conteudo and e.referencia = v_ref and e.devolvido_em is null
$a$,
$b$     where e.conteudo = v_d.conteudo and e.devolvido_em is null
       and (e.referencia = v_ref or coalesce(e.original -> 'copias', '[]') ? v_ref::text)
$b$),
    ('privado.esconder_conteudo(uuid)',
$a$  c_vaga     constant text := 'Texto não disponível';
  c_evento   constant text := 'Nome do evento não disponível';
  c_motivo   constant$a$,
$b$  c_motivo   constant$b$),
    ('privado.esconder_conteudo(uuid)',
$a$  v_evento   jsonb;
  v_id       uuid;
  v_identidade text;
  v_vaga     public.vaga%rowtype;
$a$,
$b$  v_id       uuid;
  v_identidade text;
$b$),
    ('privado.textos_do_arquivo(uuid,jsonb)',
$a$  return v_arquivo || jsonb_build_object('ocorrencias', ($a$,
$b$  v_arquivo := privado.enderecos_do_arquivo(v_arquivo);
  return v_arquivo || jsonb_build_object('ocorrencias', ($b$),
    -- Reexibir à mão repõe também o endereço que a denúncia tirou.
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
$a$           observacoes       = v_guardado.observacoes
     where g.id = v_vaga_id;$a$,
$b$           observacoes       = v_guardado.observacoes,
           local             = case when g.local = 'Texto não disponível' and v_guardado.local is not null then v_guardado.local else g.local end
     where g.id = v_vaga_id;$b$),
    ('privado.devolver_conteudo(uuid)',
$a$      if v_e.original ? 'texto' then
        with guardado as (delete from privado.texto_da_vaga_ocultado t where t.vaga_id = v_e.referencia returning t.*)
        update public.vaga v
           set responsavel_local = g.responsavel_local, traje = g.traje, observacoes = g.observacoes
          from guardado g where v.id = g.vaga_id and v.responsavel_local = 'Texto não disponível';
      end if;
      update public.evento e set nome = v_e.original ->> 'evento_nome'
       where e.id = (v_e.original ->> 'evento_id')::uuid and e.nome = 'Nome do evento não disponível';
$a$,
$b$      perform privado.devolver_texto_das_vagas(v_e.id, v_e.referencia, v_e.original);
$b$),
    ('privado.devolver_conteudo(uuid)',
$a$set devolvido_em = privado.agora(), original = '{}' where e.id = v_e.id;$a$,
$b$set devolvido_em = privado.agora(),
    original = case when e.original ? 'eventos_retidos' then jsonb_build_object('eventos_retidos', e.original -> 'eventos_retidos') else '{}' end
  where e.id = v_e.id;$b$),
    -- A marca do conteúdo é o texto: as cópias que existirem não a mudam.
    ('privado.impressao_do_escondido(uuid)',
$a$e.original - 'ja_oculta',$a$,
$b$e.original - array['ja_oculta', 'copias', 'locais', 'eventos'],$b$),
    -- A cópia que o automático escondeu também não volta pelo comando enquanto a denúncia não se resolve.
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
$a$where e.conteudo = 'texto_vaga' and e.referencia = v_vaga_id and e.devolvido_em is null and e.original ? 'texto') then$a$,
$b$where e.conteudo = 'texto_vaga' and e.devolvido_em is null
                  and (e.referencia = v_vaga_id and e.original ? 'texto' or coalesce(e.original -> 'copias', '[]') ? v_vaga_id::text)) then$b$),
    -- A cópia fora do ar é o mesmo conteúdo do registro que a guarda, também para o aviso de quem não tem conta.
    ('privado.peca_agora(text,uuid,uuid,uuid,uuid)',
$a$                    where e.conteudo = 'texto_vaga' and e.referencia = p_vaga and e.devolvido_em is null and e.identidade is not null
$a$,
$b$                    where e.conteudo = 'texto_vaga' and (e.referencia = p_vaga or coalesce(e.original -> 'copias', '[]') ? p_vaga::text)
                      and e.devolvido_em is null and e.identidade is not null
$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
