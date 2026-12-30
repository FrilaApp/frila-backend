-- Manter o texto de perfil denunciado, e dizer à equipe o que mudou desde a denúncia.
--
-- 1. A equipe mantém o texto. Quando ele não tinha saído do ar, quem publicou não recebe aviso.
-- 2. A quem denunciou, o e-mail segue o que a análise encontrou no perfil.
-- 3. Antes de decidir, a lista diz, pedaço por pedaço, se ele é o da denúncia.
--
-- Volta: supabase/operacao/voltar-texto-do-perfil-mantido.sql, antes da volta da 20261225431000.

select set_config('lock_timeout', '2s', true);

alter table privado.denuncia_detalhe
  add column if not exists texto_na_decisao text
    constraint denuncia_detalhe_texto_na_decisao check (texto_na_decisao in ('mesmo', 'mudou', 'talvez', 'sem_texto'));
comment on column privado.denuncia_detalhe.texto_na_decisao is
  'Na decisão de manter o texto do perfil: se o que foi analisado era o da denúncia.';

-- A versão do que a lista mostrou. A prévia e a gravação a devolvem.
create function privado.resumo_do_texto(p_ocorrencia uuid, p_registro uuid, p_texto jsonb)
returns text language sql immutable set search_path to '' as $$
  select encode(sha256(convert_to(concat_ws('|', p_ocorrencia, p_registro, p_texto::text), 'UTF8')), 'hex')
$$;

create function privado.versao_do_texto_do_perfil(p_ocorrencia uuid)
returns text language sql stable security definer set search_path to '' as $$
  select privado.resumo_do_texto(o.id, e.id, coalesce(e.original, privado.texto_do_perfil(p.id)))
    from public.ocorrencia o
    join public.profissional p on p.usuario_id = o.usuario_id
    left join privado.denuncia_detalhe k on k.ocorrencia_id = o.id
    left join privado.conteudo_escondido e on e.id = k.escondido_id and e.devolvido_em is null
   where o.id = p_ocorrencia
$$;

-- As ordens em vigor sobre as denúncias ligadas a um registro de texto do perfil.
create function privado.ordens_das_denuncias_do_texto(p_escondido uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select m.id from privado.ordem_de_autoridade m
   where m.alvo = 'ocorrencia' and m.encerrada_em is null
     and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
     and m.alvo_id in (select d.ocorrencia_id from privado.denuncia_detalhe d where d.escondido_id = p_escondido
                       union
                       select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = p_escondido)
$$;

-- Com ordem em vigor, o original é copiado antes de o texto voltar. Cópia já guardada não se troca.
create function privado.copiar_antes_de_devolver(p_escondido uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_ordem uuid;
begin
  lock table privado.ordem_de_autoridade in share mode;
  if not privado.ordem_sobre_o_registro(p_escondido)
     and not exists (select 1 from privado.ordens_das_denuncias_do_texto(p_escondido)) then
    return;
  end if;
  for v_ordem in select privado.ordens_das_denuncias_do_texto(p_escondido) loop
    perform privado.guardar_perfil_na_ordem(v_ordem);
  end loop;
  update privado.conteudo_escondido e
     set copia_sob_ordem = coalesce(e.copia_sob_ordem, jsonb_build_object('original', e.original, 'copiada_em', privado.agora()))
   where e.id = p_escondido and e.conteudo = 'texto_perfil' and e.original <> '{}';
end $$;

-- A comparação com o texto denunciado, por pedaço, e a linha de chave vazia quando falta um trecho dele. 
-- É o único lugar, fora os de antes, que lê o código de conferência.
create function privado.comparacao_com_a_denuncia(p_ocorrencia uuid, p_texto jsonb)
returns table (chave text, igual boolean) language sql stable security definer set search_path to '' as $$
  with i as (select * from privado.impressao_do_perfil x where x.ocorrencia_id = p_ocorrencia and x.marcas <> '[]'),
  antes as (select x -> 'c' as c, x ->> 'm' as m from i cross join lateral jsonb_array_elements(i.marcas) x),
  agora as (select t.caminho, t.texto, to_jsonb(t.caminho) as c, privado.marca_do_trecho(i.sal, t.texto) as m
              from i cross join lateral privado.trechos_do_texto(p_texto) t)
  select q.chave,
         not exists (select 1 from agora a
                      where case split_part(q.chave, ':', 1)
                              when 'curso' then a.caminho[1] = 'cursos' and 'curso:' || md5(a.texto) = q.chave
                              when 'servico' then a.caminho[1] = 'servicos' and a.caminho[2] = split_part(q.chave, ':', 2)
                              else a.caminho[1] = split_part(q.chave, ':', 1) end
                        and not exists (select 1 from antes b where b.c = a.c and b.m = a.m))
    from i cross join lateral privado.pedacos_do_perfil(p_texto) q
  union all
  select '', false from i
   where exists (select 1 from antes b where not exists (select 1 from agora a where a.c = b.c and a.m = b.m))
$$;

-- O que a análise encontrou, anotado em cada denúncia que a decisão responde.
create function privado.anotar_texto_na_decisao(p_ocorrencias uuid[], p_decisao text)
returns void language sql security definer set search_path to '' as $$
  update privado.denuncia_detalhe d
     set texto_na_decisao = case when x.texto = '{}' then 'sem_texto'
                                 else case (select bool_and(c.igual) from privado.comparacao_com_a_denuncia(d.ocorrencia_id, x.texto) c)
                                        when true then 'mesmo' when false then 'mudou' else 'talvez' end end
    from (select o.id, coalesce(e.original, privado.texto_do_perfil(p.id)) as texto
            from public.ocorrencia o
            join public.profissional p on p.usuario_id = o.usuario_id
            left join privado.denuncia_detalhe k on k.ocorrencia_id = o.id
            left join privado.conteudo_escondido e on e.id = k.escondido_id and e.devolvido_em is null
           where o.id = any (p_ocorrencias) and o.resolvido_em is null) x
   where d.ocorrencia_id = x.id and p_decisao = 'manter' and privado.decide_por_pedaco(d.ocorrencia_id)
$$;

create or replace function privado.conferir_decisao_do_texto(p_ocorrencia uuid, p_decisao text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_prof  uuid;
  v_outro uuid;
begin
  if not privado.decide_por_pedaco(p_ocorrencia) then
    return;
  end if;
  if exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia and d.parece_menor in ('sim', 'nao_sei'))
     and not exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = p_ocorrencia and g.marca is not null) then
    perform public.erro(409, 'caso_separado');
  end if;
  -- Ordens primeiro, depois o perfil e os serviços. Sob essas travas, decide-se o que a lista mostrou.
  lock table privado.ordem_de_autoridade in share mode;
  select p.id into v_prof from public.ocorrencia o join public.profissional p on p.usuario_id = o.usuario_id
   where o.id = p_ocorrencia for no key update of p;
  perform 1 from public.profissional_servico s where s.profissional_id = v_prof for update;
  -- A mesma conferência da lista: todas as denúncias ligadas ao registro que se decide, antes de qualquer outra resposta.
  perform privado.exigir_equipe_sem_relacao(current_setting('frila.operador_da_decisao', true)::uuid, x.id)
    from privado.denuncia_detalhe k
    join privado.conteudo_escondido r on r.id = k.escondido_id and r.devolvido_em is null
    cross join lateral (select d.ocorrencia_id as id from privado.denuncia_detalhe d where d.escondido_id = r.id
                        union
                        select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = r.id) x
   where k.ocorrencia_id = p_ocorrencia;
  if current_setting('frila.versao_do_texto', true) is distinct from privado.versao_do_texto_do_perfil(p_ocorrencia) then
    perform public.erro(409, 'texto_mudou', 'versao');
  end if;
  if p_decisao = 'manter' and not exists (select 1 from privado.denuncia_detalhe k join privado.conteudo_escondido r on r.id = k.escondido_id
                                           where k.ocorrencia_id = p_ocorrencia and r.devolvido_em is null) then
    select d.ocorrencia_id into v_outro from privado.conteudo_escondido e join privado.denuncia_detalhe d on d.escondido_id = e.id
     where e.conteudo = 'texto_perfil' and e.referencia = v_prof and e.decisao is null and e.devolvido_em is null
     order by e.escondido_em, d.ocorrencia_id limit 1;
    -- O número só vai a quem pode ver aquele caso.
    if found then
      if privado.equipe_impedida(v_outro, current_setting('frila.operador_da_decisao', true)::uuid) then
        perform public.erro(403, 'sem_permissao', 'operador_id');
      end if;
      perform public.erro(409, 'decida_antes', v_outro::text);
    end if;
  end if;
  -- Retirar pede os pedaços, também no texto que já está fora do ar e ainda espera a decisão.
  if p_decisao = 'retirar' and privado.pode_escolher_pedaco(p_ocorrencia) then
    if nullif(current_setting('frila.pedacos_do_perfil', true), '') is null then
      perform public.erro(422, 'campo_obrigatorio', 'pedacos');
    end if;
    perform set_config('frila.pedacos_de', p_ocorrencia::text, true);
  end if;
end $$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.devolver_conteudo(uuid)',
     $a$perform privado.repor_texto(v_e.referencia, v_e.original, v_e.apagado);$a$,
     $b$perform privado.copiar_antes_de_devolver(v_e.id);
      perform privado.repor_texto(v_e.referencia, v_e.original, v_e.apagado);$b$),
    ('privado.ordem_sobre_a_copia(uuid)',
     $a$select privado.ordem_sobre_o_registro(e.id)
$a$,
     $b$select privado.ordem_sobre_o_registro(e.id)
      or e.conteudo = 'texto_perfil' and exists (select 1 from privado.ordens_das_denuncias_do_texto(e.id))
$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$  perform privado.conferir_decisao_do_texto(v_id, v_decisao);
$a$,
     $b$  perform set_config('frila.operador_da_decisao', v_op::text, true);
  perform privado.conferir_decisao_do_texto(v_id, v_decisao);
  perform privado.anotar_texto_na_decisao(v_todas, v_decisao);
$b$),
    -- Sem texto no perfil, a denúncia se encerra e só quem denunciou recebe resposta.
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$  -- Com o conteúdo no ar, decidir é esconder primeiro: uma coisa só, com o mesmo registro.
$a$,
     $b$  if v_decisao = 'manter' and exists (select 1 from privado.denuncia_detalhe d
                                       where d.ocorrencia_id = v_id and d.texto_na_decisao = 'sem_texto' and d.escondido_id is null) then
    if cardinality(v_todas) > 1 then
      perform public.erro(422, 'campo_invalido', 'outras_ids');
    end if;
    if (privado.operacao_encerrar_denuncia(v_id, aplicar_decisao.motivo, v_op) ->> 'ja_estava_encerrada')::boolean then
      perform public.erro(409, 'denuncia_ja_decidida');
    end if;
    update privado.denuncia_detalhe d set email_decisao_em = null where d.ocorrencia_id = v_id;
    perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_denuncia', 'ocorrencia_id', v_id));
    return jsonb_build_object('ocorrencia_id', v_id, 'ja_estava_decidida', false, 'decisao', v_decisao, 'decidida_em', privado.agora(),
                              'denuncias_encerradas', to_jsonb(v_todas), 'conteudo_no_ar', false, 'emails', privado.emails_da_decisao(null, v_todas));
  end if;

  -- Com o conteúdo no ar, decidir é esconder primeiro: uma coisa só, com o mesmo registro.
$b$),
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$    if v_d.fora_do_frila_em is not null then
      return jsonb_build_object('modelo', 'denuncia_fora', 'para', v_email, 'protocolo', p_id);
    end if;
$a$,
     $b$    if v_d.texto_na_decisao = 'sem_texto' and v_d.escondido_id is null then
      return jsonb_build_object('modelo', 'denuncia_sem_texto', 'para', v_email, 'protocolo', p_id);
    end if;
    if v_d.fora_do_frila_em is not null then
      return jsonb_build_object('modelo', 'denuncia_fora', 'para', v_email, 'protocolo', p_id);
    end if;
$b$),
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$when v_e.decisao = 'retirar' then 'denuncia_retirado' when v_e.voltou then$a$,
     $b$when v_e.decisao = 'retirar' then 'denuncia_retirado'
                                       when v_d.texto_na_decisao in ('mudou', 'talvez') then 'denuncia_texto_' || v_d.texto_na_decisao
                                       when v_e.voltou then$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

-- A lista passa a dizer o que mudou desde a denúncia.
create or replace function privado.operacao_ver_texto_do_perfil(ocorrencia_id uuid, operador_id uuid)
returns table (n integer, chave text, linha text) language plpgsql security definer set search_path to '' as $$
declare
  v_id       uuid := ocorrencia_id;
  v_texto    jsonb;
  v_lido     jsonb;
  v_registro uuid;
  v_escolhe  boolean;
  v_total    integer;
begin
  perform set_config('frila.versao_lida', '', false);
  -- O texto no ar ou, se já saiu e ainda espera a decisão, o que saiu. Tudo sai desta leitura: nada é relido depois.
  select coalesce(e.original, privado.texto_do_perfil(p.id), '{}'), e.id, privado.pode_escolher_pedaco(o.id)
    into v_texto, v_registro, v_escolhe
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    join public.profissional p on p.usuario_id = o.usuario_id
    left join privado.conteudo_escondido e on e.id = d.escondido_id and e.devolvido_em is null
   where o.id = v_id and o.tipo = 'denuncia' and o.resolvido_em is null and privado.decide_por_pedaco(o.id)
     and not (coalesce(d.parece_menor, 'nao') in ('sim', 'nao_sei')
              and not exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id and g.marca is not null));
  if not found then
    return;
  end if;
  perform privado.exigir_equipe_sem_relacao(operador_id, v_id);
  -- A relação se confere também com todas as denúncias ligadas ao registro mostrado.
  perform privado.exigir_equipe_sem_relacao(operador_id, x.id)
    from (select d.ocorrencia_id as id from privado.denuncia_detalhe d where d.escondido_id = v_registro
          union
          select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = v_registro) x;
  -- A versão é o resumo do que a lista mostra. Há linhas sempre que há texto.
  perform set_config('frila.versao_lida', privado.resumo_do_texto(v_id, v_registro, v_texto), false);
  if v_texto = '{}' then
    return;
  end if;

  return query
    select q.n, case when v_escolhe then q.chave else '' end,
           q.n || '. ' || q.nome || ': ' || privado.texto_visivel(q.texto) || ' | ' ||
           case c.igual when true then 'igual ao da denúncia' when false then 'mudou desde a denúncia' else 'não dá para saber se mudou' end
      from privado.pedacos_do_perfil(v_texto) q
      left join privado.comparacao_com_a_denuncia(v_id, v_texto) c on c.chave = q.chave
     order by q.n;
  get diagnostics v_total = row_count;
  v_lido := v_texto;
  if v_total = 0 then
    v_total := 1;
    -- Sem pedaço: o conteúdo inteiro, sem as anotações do registro; sem nada escrito, a frase.
    v_texto := v_texto - array['ja_escondido', 'por_pedaco', 'parte', 'voltou_o_resto', 'passou_em'];
    return query select v_total, ''::text,
      case when jsonb_path_exists(v_texto, 'strict $.** ? (@.type() == "string")') then privado.texto_visivel(v_texto::text)
           else '(o perfil está sem texto)' end;
  end if;

  if exists (select 1 from privado.comparacao_com_a_denuncia(v_id, v_lido) c where c.chave = '') then
    v_total := v_total + 1;
    return query select v_total, ''::text, 'Há trecho da denúncia que não está mais no perfil como estava.'::text;
  end if;
  if not v_escolhe then
    return query select v_total + 1, ''::text, 'Nesta denúncia não se escolhe pedaço.'::text;
  end if;
end $$;

revoke all on function privado.resumo_do_texto(uuid, uuid, jsonb), privado.versao_do_texto_do_perfil(uuid), privado.ordens_das_denuncias_do_texto(uuid), privado.copiar_antes_de_devolver(uuid),
  privado.comparacao_com_a_denuncia(uuid, jsonb), privado.anotar_texto_na_decisao(uuid[], text)
  from public, anon, authenticated, service_role;
