-- A equipe tira do ar, por comando, o texto do perfil denunciado.
--
-- 1. Denúncia de texto do perfil se decide como a da foto, com retirar ou manter, com a chave da denúncia urgente ligada. A regra é
--    a que a equipe escolhe pelo que viu.
-- 2. Na denúncia contra profissional que chegou sem dizer o conteúdo, a equipe anota que é o texto do perfil, e fica quem disse e
--    quando. A anotação não tira nada do ar e não avisa ninguém.
-- 3. Antes de decidir, a equipe vê o texto que está no ar, em pedaços numerados: a apresentação, o "onde já trabalhei", cada curso
--    e o texto de cada serviço. Ao retirar, escolhe os que descumprem a regra. Nos motivos com prazo em lei nada muda: sai tudo.
-- 4. Sai, fica guardado, deixa de poder ser reescrito e volta na devolução só o que foi escolhido.
-- 5. O e-mail de retirada a quem publicou diz o que saiu.
-- 6. Criança ou adolescente segue o roteiro próprio. Por este caminho ainda não se decide manter.
--
-- Volta: supabase/operacao/voltar-texto-do-perfil-se-decide.sql.

select set_config('lock_timeout', '2s', true);

alter table privado.denuncia_detalhe
  add column if not exists texto_dito_em timestamptz,
  add column if not exists texto_dito_por uuid;
comment on column privado.denuncia_detalhe.texto_dito_por is 'Quem da Equipe Frila anotou que a denúncia é sobre o texto do perfil. Com o quando.';

-- ── Os pedaços e o que sai ───────────────────────────────────────────────────

-- O texto do perfil em pedaços. A chave muda quando o texto do pedaço muda.
create function privado.pedacos_do_perfil(p_texto jsonb)
returns table (n integer, chave text, nome text, texto text) language sql stable security definer set search_path to '' as $$
  with t (ordem, chave, nome, texto) as (
    select case x.caminho[1] when 'apresentacao' then 1 when 'onde_trabalhei' then 2 else 3 end,
           case x.caminho[1] when 'cursos' then 'curso' else x.caminho[1] end || ':' || md5(x.texto),
           case x.caminho[1] when 'apresentacao' then 'Apresentação' when 'onde_trabalhei' then 'Onde já trabalhei' else 'Curso' end,
           x.texto
      from privado.trechos_do_texto(p_texto) x where x.caminho[1] <> 'servicos'
    union all
    select 4, 'servico:' || v.key || ':' || md5(coalesce(v.value ->> 'descricao_pacote', '') || chr(10) || coalesce(v.value ->> 'inclui', '')),
           'Serviço ' || coalesce((select f.nome from public.funcao f where f.id::text = v.key), ''),
           concat_ws(' | ', 'descrição: ' || (v.value ->> 'descricao_pacote'), 'o que inclui: ' || (v.value ->> 'inclui'))
      from jsonb_each(coalesce(p_texto -> 'servicos', '{}')) v
     where v.value ->> 'descricao_pacote' is not null or v.value ->> 'inclui' is not null)
  select (row_number() over (order by u.ordem, u.nome, u.texto))::integer, u.chave, u.nome, u.texto
    from (select distinct * from t) u
$$;

-- Se a denúncia é de texto do perfil e se decide pedaço por pedaço: fora dos motivos com prazo em lei, do caso separado e do que já
-- passou pelo automático.
create function privado.decide_por_pedaco(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d
                  where d.ocorrencia_id = p_ocorrencia and d.conteudo = 'texto_perfil' and d.automatico is null)
     and not privado.motivo_urgente(privado.motivo_do_caso(p_ocorrencia))
     and not privado.denuncia_separada(p_ocorrencia)
$$;

-- Se a equipe escolhe os pedaços nesta denúncia: com o texto no ar, ou já fora dele e ainda sem decisão, sem outra denúncia
-- ligada a ele com prazo em lei.
create function privado.pode_escolher_pedaco(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.decide_por_pedaco(p_ocorrencia) and exists (
    select 1 from privado.denuncia_detalhe d
      left join privado.conteudo_escondido e on e.id = d.escondido_id
     where d.ocorrencia_id = p_ocorrencia
       and (d.escondido_id is null
              and exists (select 1 from public.ocorrencia o join public.profissional p on p.usuario_id = o.usuario_id
                           where o.id = d.ocorrencia_id and privado.texto_do_perfil(p.id) <> '{}')
            or e.decisao is null and e.devolvido_em is null and not e.original ?| array['por_pedaco', 'ja_escondido']
               and not exists (select 1 from privado.denuncia_detalhe x
                                where x.escondido_id = e.id and privado.motivo_urgente(privado.motivo_do_caso(x.ocorrencia_id)))))
$$;

-- O ponto único da escolha: recebe o texto inteiro do perfil e devolve o que sai do ar, na mesma forma.
create function privado.o_que_sai_do_perfil(p_ocorrencia uuid, p_texto jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_pedidos text[] := string_to_array(nullif(current_setting('frila.pedacos_do_perfil', true), ''), ',');
  v_saem    jsonb := '{}'::jsonb;
  v_cursos  jsonb;
  v_servico jsonb;
begin
  -- A escolha só vale dentro da decisão que a conferiu. Esconder por outro caminho leva o texto inteiro.
  if p_texto is null or current_setting('frila.pedacos_de', true) is distinct from p_ocorrencia::text then
    return p_texto;
  end if;
  -- Cada pedido tem de existir como está no ar agora.
  if exists (select 1 from unnest(v_pedidos) x where x not in (select q.chave from privado.pedacos_do_perfil(p_texto) q)) then
    perform public.erro(422, 'campo_invalido', 'pedacos');
  end if;
  select coalesce(jsonb_object_agg(k, p_texto -> k), '{}') into v_saem
    from unnest(array['apresentacao', 'onde_trabalhei']) k
   where k || ':' || md5(p_texto ->> k) = any (v_pedidos);
  select jsonb_agg(c.x order by c.n) into v_cursos
    from jsonb_array_elements_text(case when jsonb_typeof(p_texto -> 'cursos') = 'array' then p_texto -> 'cursos' else '[]' end)
         with ordinality c (x, n)
   where 'curso:' || md5(c.x) = any (v_pedidos);
  if v_cursos is not null then
    v_saem := v_saem || jsonb_build_object('cursos', v_cursos);
  end if;
  select jsonb_object_agg(v.key, v.value) into v_servico
    from jsonb_each(coalesce(p_texto -> 'servicos', '{}')) v
   where 'servico:' || v.key || ':' || md5(coalesce(v.value ->> 'descricao_pacote', '') || chr(10) || coalesce(v.value ->> 'inclui', '')) = any (v_pedidos);
  if v_servico is not null then
    v_saem := v_saem || jsonb_build_object('servicos', v_servico);
  end if;
  -- Fica anotado quando nem todos os pedaços saem.
  if (select count(distinct x) from unnest(v_pedidos) x) < (select count(distinct q.chave) from privado.pedacos_do_perfil(p_texto) q) then
    v_saem := v_saem || '{"parte": true}';
  end if;
  return v_saem || '{"por_pedaco": true}';
end $$;

-- Se o texto do mesmo perfil não pode voltar por causa da idade: um registro dele classificado, ou uma denúncia ligada a um texto
-- dele, ou aberta sobre ele, com indício marcado, ou separada ou com a idade indicada sem a análise que descarta. A guarda do
-- conteúdo classificado (20261225422000) entra aqui.
-- Se duas cópias guardam algum pedaço com o mesmo texto.
create function privado.mesmo_texto(p_uma jsonb, p_outra jsonb)
returns boolean language sql immutable set search_path to '' as $$
  select coalesce(p_uma ->> 'apresentacao' = p_outra ->> 'apresentacao', false)
      or coalesce(p_uma ->> 'onde_trabalhei' = p_outra ->> 'onde_trabalhei', false)
      or exists (select 1 from jsonb_array_elements_text(coalesce(p_uma -> 'cursos', '[]')) c where coalesce(p_outra -> 'cursos' ? c, false))
      or exists (select 1 from jsonb_each(coalesce(p_uma -> 'servicos', '{}')) v
                  where v.value ->> 'descricao_pacote' = p_outra -> 'servicos' -> v.key ->> 'descricao_pacote'
                     or v.value ->> 'inclui' = p_outra -> 'servicos' -> v.key ->> 'inclui')
$$;

create function privado.suspeita_de_menor_no_texto(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  with alvo as (select c.id, c.referencia as prof, c.original from privado.conteudo_escondido c where c.id = p_escondido and c.conteudo = 'texto_perfil'),
  -- As retiradas em vigor deste perfil que tratam do mesmo texto.
  mesmas as (
    select e.* from alvo a join privado.conteudo_escondido e on e.conteudo = 'texto_perfil' and e.referencia = a.prof and e.devolvido_em is null
     where e.id = a.id or privado.mesmo_texto(e.original, a.original)),
  casos as (
    select d.ocorrencia_id as id from mesmas e join privado.denuncia_detalhe d on d.escondido_id = e.id
    union
    select l.ocorrencia_id from mesmas e join privado.retirada_ligada_a_denuncia l on l.retirada = e.id
    union
    select o.id from alvo a join public.profissional p on p.id = a.prof
      join public.ocorrencia o on o.usuario_id = p.usuario_id and o.tipo = 'denuncia' and o.resolvido_em is null
      join privado.denuncia_detalhe d on d.ocorrencia_id = o.id and d.conteudo = 'texto_perfil')
  -- O classificado, pela conferência da guarda do classificado (20261225422000).
  select exists (select 1 from mesmas e where privado.classificado_como_crianca('texto_perfil', e.id))
      or exists (select 1 from casos c join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
                   left join privado.guarda_menor g on g.ocorrencia_id = c.id
                  where g.marca in ('indicio', 'repetido')
                     or coalesce(g.marca, '') not in ('nao_menor', 'sem_indicio')
                        and (d.separada_em is not null or d.parece_menor in ('sim', 'nao_sei')))
$$;

-- Antes de devolver qualquer coisa do que já saiu: manter, ou retirar só uma parte.
create function privado.conferir_o_que_volta(p_ocorrencia uuid, p_decisao text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_e       privado.conteudo_escondido%rowtype;
  v_pedidos text[] := string_to_array(nullif(current_setting('frila.pedacos_do_perfil', true), ''), ',');
begin
  -- Aqui só se anota, antes de a decisão mexer em qualquer coisa. A recusa vem depois das outras que já valem.
  perform set_config('frila.volta_travada', '', true);
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = p_ocorrencia and e.conteudo = 'texto_perfil' and e.decisao is null and e.devolvido_em is null;
  if not found then
    return;
  end if;
  if p_decisao = 'manter'
     or p_decisao = 'retirar' and privado.pode_escolher_pedaco(p_ocorrencia)
        and exists (select 1 from privado.pedacos_do_perfil(v_e.original) q where q.chave <> all (coalesce(v_pedidos, '{}'))) then
    if privado.suspeita_de_menor_no_texto(v_e.id) then
      perform set_config('frila.volta_travada', p_ocorrencia::text, true);
    end if;
  end if;
end $$;

-- O que a pessoa apagou sai da cópia: os campos pelo nome, e os cursos um a um.
create function privado.sem_o_apagado(p_original jsonb, p_apagado text[])
returns jsonb language sql immutable set search_path to '' as $$
  select case
           when not p_original ? 'cursos' or x.c is not distinct from p_original -> 'cursos' then p_original - p_apagado
           when x.c is null then p_original - p_apagado - 'cursos'
           else jsonb_set(p_original, '{cursos}', x.c) - p_apagado
         end
    from (select (select jsonb_agg(c.x order by c.n) from jsonb_array_elements_text(coalesce(p_original -> 'cursos', '[]'))
                    with ordinality c (x, n) where not ('curso:' || c.x) = any (p_apagado)) as c) x
$$;

-- O único lugar que grava texto de volta no perfil. Só preenche o que está vazio; os cursos se somam aos que a pessoa tem, até o limite;
-- o serviço volta inteiro ou não volta.
create function privado.repor_texto(p_profissional uuid, p_texto jsonb, p_apagado text[])
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_texto jsonb := privado.sem_o_apagado(p_texto, p_apagado);
begin
  update public.profissional p
     set apresentacao   = coalesce(nullif(p.apresentacao, ''), v_texto ->> 'apresentacao'),
         onde_trabalhei = coalesce(nullif(p.onde_trabalhei, ''), v_texto ->> 'onde_trabalhei'),
         cursos         = nullif((coalesce(p.cursos, '{}') || array(
                            select c.x from jsonb_array_elements_text(coalesce(v_texto -> 'cursos', '[]')) with ordinality c (x, n)
                             where c.x <> all (coalesce(p.cursos, '{}')) order by c.n))[1:5], '{}')
   where p.id = p_profissional;
  if exists (select 1 from jsonb_array_elements_text(coalesce(v_texto -> 'cursos', '[]')) c (x)
              where not exists (select 1 from public.profissional p where p.id = p_profissional and c.x = any (p.cursos))) then
    raise warning 'ATENÇÃO: algum curso não coube no limite do perfil e não voltou. Avise a pessoa.';
  end if;
  update public.profissional_servico s
     set descricao_pacote = v_texto -> 'servicos' -> s.funcao_id::text ->> 'descricao_pacote',
         inclui           = v_texto -> 'servicos' -> s.funcao_id::text ->> 'inclui'
   where s.profissional_id = p_profissional and coalesce(v_texto -> 'servicos' ? s.funcao_id::text, false)
     and coalesce(s.descricao_pacote, '') = '' and coalesce(s.inclui, '') = '' and not ('servico:' || s.funcao_id::text) = any (p_apagado);
end $$;

-- Devolve os textos do perfil que esperavam análise e já não esperam. Com alguma suspeita ainda aberta, o texto continua guardado.
create function privado.liberar_texto_do_perfil(p_profissional uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid;
begin
  for v_id in
    select e.id from privado.conteudo_escondido e
     where e.conteudo = 'texto_perfil' and e.referencia = p_profissional and e.decisao is null and e.devolvido_em is null
       and not exists (select 1 from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                        where d.escondido_id = e.id and o.resolvido_em is null and privado.denuncia_se_decide(o.id))
     order by e.escondido_em desc, e.id
  loop
    if privado.suspeita_de_menor_no_texto(v_id) then
      raise warning 'ATENÇÃO: a marca foi gravada, e o texto continua guardado porque há outra análise aberta sobre ele. Ele volta quando a última for marcada.';
    elsif not privado.conteudo_com_caso_separado('texto_perfil', p_profissional) then
      perform privado.devolver_e_guardar(v_id);
      -- O prazo conta da devolução.
      update privado.conteudo_escondido c
         set nao_voltou = jsonb_build_object('antes', jsonb_build_object('ate', privado.agora() + privado.prazo_do_original(),
                                                                       'texto', c.nao_voltou - 'antes' - 'passou_em'))
       where c.id = v_id and c.decisao is null and c.nao_voltou - 'antes' - 'passou_em' <> '{}';
    end if;
  end loop;
end $$;

-- A função que a pessoa tirou leva o serviço: conta como ação dela sobre o texto do serviço.
create function privado.marcar_funcao_tirada()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.marcar_texto_apagado(old.profissional_id, array['servico:' || old.funcao_id::text]);
  return old;
end $$;
create trigger profissional_funcao_marca_texto before delete on public.profissional_funcao
  for each row execute function privado.marcar_funcao_tirada();

-- No texto que já estava fora do ar: o que não foi escolhido volta ao perfil, e o registro fica só com o que sai.
create function privado.ficar_com_os_pedacos(p_ocorrencia uuid, p_escondido uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_e     privado.conteudo_escondido%rowtype;
  v_sai   jsonb;
  v_fica  jsonb;
  v_antes jsonb;
  v_sobra jsonb;
  v_ordem uuid;
begin
  select * into v_e from privado.conteudo_escondido e where e.id = p_escondido;
  if current_setting('frila.pedacos_de', true) is distinct from p_ocorrencia::text
     or v_e.conteudo <> 'texto_perfil' or v_e.original ? 'por_pedaco' then
    return;
  end if;
  v_sai := privado.o_que_sai_do_perfil(p_ocorrencia, v_e.original);
  if not v_sai ?| array['apresentacao', 'onde_trabalhei', 'cursos', 'servicos'] then
    perform public.erro(422, 'campo_invalido', 'pedacos');
  end if;

  -- Com ordem de autoridade, o original inteiro vai para a guarda antes de o registro diminuir. Ordem nova espera.
  lock table privado.ordem_de_autoridade in share mode;
  if privado.ordem_sobre_o_registro(p_escondido) then
    for v_ordem in select m.id from privado.ordem_de_autoridade m join privado.denuncia_detalhe d on d.ocorrencia_id = m.alvo_id
                    where m.alvo = 'ocorrencia' and d.escondido_id = p_escondido and m.encerrada_em is null loop
      perform privado.guardar_perfil_na_ordem(v_ordem);
    end loop;
    update privado.conteudo_escondido e
       set copia_sob_ordem = coalesce(e.copia_sob_ordem, jsonb_build_object('original', e.original, 'copiada_em', privado.agora()))
     where e.id = p_escondido;
  end if;

  -- O que volta: o original sem o que sai e sem o que a pessoa apagou. O que ela trocou fica como está, e o serviço conta inteiro.
  v_fica := privado.sem_o_apagado(v_e.original - array(select k from unnest(array['apresentacao', 'onde_trabalhei']) k where v_sai ? k), v_e.apagado);
  if v_fica ? 'cursos' then
    v_fica := jsonb_set(v_fica, '{cursos}', coalesce((select jsonb_agg(c.x order by c.n) from jsonb_array_elements_text(v_fica -> 'cursos') with ordinality c (x, n)
                                                       where not coalesce(v_sai -> 'cursos' ? c.x, false)), '[]'));
  end if;
  v_fica := case when v_fica ? 'servicos' then jsonb_set(v_fica, '{servicos}',
              (v_fica -> 'servicos') - array(select jsonb_object_keys(coalesce(v_sai -> 'servicos', '{}')))) else v_fica end;
  v_antes := privado.texto_do_perfil(v_e.referencia);
  perform privado.repor_texto(v_e.referencia, v_fica, v_e.apagado);
  -- Só se diz que voltou quando algo foi de fato reposto.
  if privado.texto_do_perfil(v_e.referencia) is distinct from v_antes then
    v_sai := v_sai || '{"voltou_o_resto": true}';
  end if;
  -- O que não foi escolhido e não voltou fica no que não voltou, com o prazo contado desta decisão.
  v_sobra := privado.o_que_nao_voltou_do_perfil(v_e.referencia, privado.sem_o_apagado(v_e.original, v_e.apagado), v_sai);
  update privado.conteudo_escondido e
     set original = v_sai,
         nao_voltou = case when v_sobra <> '{}' then coalesce(e.nao_voltou, '{}') || jsonb_build_object('antes',
                        jsonb_build_object('ate', privado.agora() + privado.prazo_do_original(), 'texto', v_sobra)) else e.nao_voltou end
   where e.id = p_escondido;
end $$;

-- O que não foi escolhido e não está no perfil.
create function privado.o_que_nao_voltou_do_perfil(p_profissional uuid, p_original jsonb, p_sai jsonb)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'apresentacao', case when not p_sai ? 'apresentacao' and p.apresentacao is distinct from p_original ->> 'apresentacao' then p_original -> 'apresentacao' end,
    'onde_trabalhei', case when not p_sai ? 'onde_trabalhei' and p.onde_trabalhei is distinct from p_original ->> 'onde_trabalhei' then p_original -> 'onde_trabalhei' end,
    'cursos', (select jsonb_agg(c.x order by c.n)
                 from jsonb_array_elements_text(coalesce(p_original -> 'cursos', '[]')) with ordinality c (x, n)
                where not coalesce(p_sai -> 'cursos' ? c.x, false) and c.x <> all (coalesce(p.cursos, '{}'))),
    'servicos', (select jsonb_object_agg(v.key, v.value)
                   from jsonb_each(coalesce(p_original -> 'servicos', '{}')) v
                  where not coalesce(p_sai -> 'servicos' ? v.key, false)
                    and not exists (select 1 from public.profissional_servico s
                                     where s.profissional_id = p.id and s.funcao_id::text = v.key
                                       and s.descricao_pacote is not distinct from v.value ->> 'descricao_pacote'
                                       and s.inclui is not distinct from v.value ->> 'inclui'))))
    from public.profissional p where p.id = p_profissional
$$;

-- O que a pessoa trocou, limpou ou refez enquanto o texto dela estava retirado não volta. Roda antes de a gravação acontecer. Só conta o
-- que difere do que o perfil mostra agora; nulo, texto vazio e lista vazia são o mesmo vazio.
create function privado.marcar_texto_refeito(p_profissional uuid, p_pedido jsonb)
returns void language sql security definer set search_path to '' as $$
  select privado.marcar_texto_apagado(p_profissional, x.campos)
    from (select array_agg(k) as campos
            from jsonb_each(p_pedido) c (k, v)
            join public.profissional p on p.id = p_profissional
           where k in ('apresentacao', 'onde_trabalhei')
             and nullif(nullif(nullif(v, 'null'), '""'), '[]')
                 is distinct from nullif(nullif(nullif(coalesce(to_jsonb(p) -> k, 'null'), 'null'), '""'), '[]')
          union all
          -- Dos cursos, só o que a tela mostrava e a pessoa tirou.
          select array_agg('curso:' || c)
            from public.profissional p cross join unnest(p.cursos) c
           where p.id = p_profissional and p_pedido ? 'cursos'
             and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(p_pedido -> 'cursos') = 'array'
                                                                          then p_pedido -> 'cursos' else '[]' end) q where q = c)) x
   where x.campos is not null
$$;

create function privado.marcar_servicos_refeitos(p_profissional uuid, p_servicos jsonb)
returns void language sql security definer set search_path to '' as $$
  with pedido as (select x.value as item from jsonb_array_elements(case when jsonb_typeof(p_servicos) = 'array' then p_servicos else '[]' end) x
                   where jsonb_typeof(x.value) = 'object')
  select privado.marcar_texto_apagado(p_profissional, array_agg('servico:' || s.funcao_id::text))
    from public.profissional_servico s
    left join pedido q on lower(q.item ->> 'funcao_id') = s.funcao_id::text
   where s.profissional_id = p_profissional
     and (q.item is null
          or exists (select 1 from unnest(array['descricao_pacote', 'inclui']) k
                      where coalesce(q.item ->> k, '') is distinct from coalesce(to_jsonb(s) ->> k, '')))
  having count(*) > 0
$$;

-- Se duas retiradas tratam de algum pedaço em comum. A de texto inteiro cruza com qualquer uma.
create function privado.retiradas_se_cruzam(p_uma jsonb, p_outra jsonb)
returns boolean language sql immutable set search_path to '' as $$
  select not coalesce(p_uma ? 'por_pedaco' and p_outra ? 'por_pedaco', false)
      or p_uma ? 'apresentacao' and p_outra ? 'apresentacao'
      or p_uma ? 'onde_trabalhei' and p_outra ? 'onde_trabalhei'
      or exists (select 1 from jsonb_array_elements_text(coalesce(p_uma -> 'cursos', '[]')) c where coalesce(p_outra -> 'cursos' ? c, false))
      or exists (select 1 from jsonb_object_keys(coalesce(p_uma -> 'servicos', '{}')) k where coalesce(p_outra -> 'servicos' ? k, false))
$$;

-- O que saiu, para o e-mail a quem publicou.
create function privado.o_que_saiu_do_perfil(p_original jsonb)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'apresentacao', p_original ? 'apresentacao',
    'onde_trabalhei', p_original ? 'onde_trabalhei',
    'cursos', coalesce(jsonb_array_length(p_original -> 'cursos'), 0),
    'voltou_o_resto', p_original ? 'voltou_o_resto',
    'servicos', coalesce((select jsonb_agg(f.nome order by f.nome) from jsonb_object_keys(coalesce(p_original -> 'servicos', '{}')) k
                            join public.funcao f on f.id::text = k), '[]'))
$$;

-- O que se confere antes de decidir uma denúncia de texto do perfil.
create function privado.conferir_decisao_do_texto(p_ocorrencia uuid, p_decisao text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if not privado.decide_por_pedaco(p_ocorrencia) then
    return;
  end if;
  if exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia and d.parece_menor in ('sim', 'nao_sei'))
     and not exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = p_ocorrencia and g.marca is not null) then
    perform public.erro(409, 'caso_separado');
  end if;
  if p_decisao <> 'retirar' then
    perform public.erro(422, 'campo_invalido', 'decisao');
  end if;
  -- Retirar pede os pedaços, também no texto que já está fora do ar e ainda espera a decisão.
  if privado.pode_escolher_pedaco(p_ocorrencia) then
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
    ('privado.escondido_vence_em(uuid)',
     $a$  select case
           when e.nao_voltou is not null or e.decisao = 'retirar' and e.devolvido_em is null
             then privado.vence_o_original(e.decisao::text, e.decidido_em)
         end
    from$a$,
     $b$  select coalesce((e.nao_voltou -> 'antes' ->> 'ate')::timestamptz, case
           when e.nao_voltou is not null or e.decisao = 'retirar' and e.devolvido_em is null
             then privado.vence_o_original(e.decisao::text, e.decidido_em)
         end)
    from$b$),
    ('privado.trechos_do_texto(jsonb)',
     $a$where s.value ->> c is not null$a$,
     $b$where s.value ->> c is not null
  union all
  -- O que sobrou de uma escolha ou de uma liberação, guardado com prazo próprio.
  select t.caminho, t.texto from (select p_texto -> 'antes' -> 'texto' as x where p_texto ? 'antes') a
   cross join lateral privado.trechos_do_texto(a.x) t$b$),
    -- A conferência da idade vale em todo caminho que repõe texto do perfil, e a gravação passa pelo ponto único.
    ('privado.devolver_conteudo(uuid)',
     $a$      update public.profissional p
         set apresentacao   = coalesce(p.apresentacao, v_e.original ->> 'apresentacao'),
             onde_trabalhei = coalesce(p.onde_trabalhei, v_e.original ->> 'onde_trabalhei'),
             cursos         = coalesce(p.cursos, (select array_agg(c.x order by c.n)
                                                    from jsonb_array_elements_text(v_e.original -> 'cursos') with ordinality c (x, n)))
       where p.id = v_e.referencia;
      update public.profissional_servico s
         set descricao_pacote = coalesce(s.descricao_pacote, v_e.original -> 'servicos' -> s.funcao_id::text ->> 'descricao_pacote'),
             inclui           = coalesce(s.inclui, v_e.original -> 'servicos' -> s.funcao_id::text ->> 'inclui')
       where s.profissional_id = v_e.referencia and v_e.original -> 'servicos' ? s.funcao_id::text;
$a$,
     $b$      if current_setting('frila.recem_escondido', true) is distinct from v_e.id::text and privado.suspeita_de_menor_no_texto(v_e.id) then
        perform public.erro(409, 'marque_antes', 'pedacos');
      end if;
      perform privado.repor_texto(v_e.referencia, v_e.original, v_e.apagado);
$b$),
    ('privado.devolver_conteudo(uuid)',
     $a$v_e.original := v_e.original - v_e.apagado;$a$,
     $b$v_e.original := privado.sem_o_apagado(v_e.original, v_e.apagado);$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$      v_e.original := v_e.original - v_e.apagado;$a$,
     $b$      v_e.original := privado.sem_o_apagado(v_e.original, v_e.apagado);$b$),
    -- Marca o registro criado nesta operação.
    ('privado.esconder_conteudo(uuid)',
     $a$returning id into v_id;$a$,
     $b$returning id into v_id;
    perform set_config('frila.recem_escondido', v_id::text, true);$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$    v_alvo := privado.esconder_conteudo(v_id);
$a$,
     $b$    perform set_config('frila.recem_escondido', '', true);
    v_alvo := privado.esconder_conteudo(v_id);
    if v_decisao <> 'manter' then
      perform set_config('frila.recem_escondido', '', true);
    end if;
$b$),
    -- Liberar um caso com outro ainda em análise no mesmo texto: a marca vale, o texto espera, e a última marcação devolve os que esperavam.
    ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)',
     $a$      perform privado.devolver_conteudo(v_e.id);$a$,
     $b$      if v_e.conteudo <> 'texto_perfil' then
        perform privado.devolver_conteudo(v_e.id);
      else
        perform privado.liberar_texto_do_perfil(v_e.referencia);
      end if;$b$),
    ('privado.devolver_e_guardar(uuid)',
     $a$set nao_voltou = v_fica where c.id = p_id;$a$,
     $b$set nao_voltou = jsonb_strip_nulls(jsonb_build_object('antes', c.nao_voltou -> 'antes')) || v_fica where c.id = p_id;$b$),
    ('privado.esconder_conteudo(uuid)',
     $a$      from public.profissional p
     where p.usuario_id = v_o.usuario_id;
    if v_original is not null then
      update public.profissional p set apresentacao = null, onde_trabalhei = null, cursos = null where p.id = v_ref;
      update public.profissional_servico s set descricao_pacote = null, inclui = null
       where s.profissional_id = v_ref and (s.descricao_pacote is not null or s.inclui is not null);
    end if;$a$,
     $b$      from public.profissional p
     where p.usuario_id = v_o.usuario_id;
    v_original := nullif(privado.o_que_sai_do_perfil(p_ocorrencia, v_original), '{}');
    if v_original is not null then
      update public.profissional p
         set apresentacao = case when v_original ? 'apresentacao' then null else p.apresentacao end,
             onde_trabalhei = case when v_original ? 'onde_trabalhei' then null else p.onde_trabalhei end,
             cursos = case when not v_original ? 'cursos' then p.cursos
                      else nullif(array(select u.c from unnest(p.cursos) with ordinality u (c, n) where not (v_original -> 'cursos') ? u.c order by u.n), '{}') end
       where p.id = v_ref;
      update public.profissional_servico s
         set descricao_pacote = case when coalesce(v_original -> 'servicos' -> s.funcao_id::text ? 'descricao_pacote', false) then null else s.descricao_pacote end,
             inclui = case when coalesce(v_original -> 'servicos' -> s.funcao_id::text ? 'inclui', false) then null else s.inclui end
       where s.profissional_id = v_ref and coalesce(v_original -> 'servicos' ? s.funcao_id::text, false);
    end if;$b$),
    ('privado.denuncia_se_decide(uuid)',
     $a$or d.automatico is not null
$a$,
     $b$or d.automatico is not null
         or (d.conteudo = 'texto_perfil' and (select c.ligada from privado.denuncia_urgente_chave c where c.unica))
$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$     or (v_decisao = 'fora_do_frila' and not privado.motivo_urgente(privado.motivo_do_caso(v_id))) then
    perform public.erro(422, 'campo_invalido', 'ocorrencia_id');
  end if;
$a$,
     $b$     or (v_decisao = 'fora_do_frila' and not privado.motivo_urgente(privado.motivo_do_caso(v_id))) then
    perform public.erro(422, 'campo_invalido', 'ocorrencia_id');
  end if;
  perform privado.conferir_decisao_do_texto(v_id, v_decisao);
  perform privado.conferir_o_que_volta(v_id, v_decisao);
$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$  v_motivo := privado.conferir_motivo_da_decisao(aplicar_decisao.motivo, v_todas);
$a$,
     $b$  v_motivo := privado.conferir_motivo_da_decisao(aplicar_decisao.motivo, v_todas);
  if current_setting('frila.volta_travada', true) is not distinct from v_id::text then
    perform public.erro(409, 'marque_antes', 'pedacos');
  end if;
  if v_decisao = 'retirar' and v_e.decisao is null then
    perform privado.ficar_com_os_pedacos(v_id, v_e.id);
    select * into v_e from privado.conteudo_escondido e where e.id = v_e.id;
  end if;
$b$),
    ('privado.conteudo_no_ar(privado.conteudo_escondido)',
     $a$or to_jsonb(p.cursos) = p_antes.original -> 'cursos'
$a$,
     $b$or to_jsonb(p.cursos) = p_antes.original -> 'cursos'
              or (p_antes.original ? 'por_pedaco'
                  and p.cursos && array(select jsonb_array_elements_text(coalesce(p_antes.original -> 'cursos', '[]'))))
$b$),
    -- Retirada por pedaço: cada curso é um pedaço, para conferir o que voltou.
    ('privado.pecas_do_registro(uuid)',
     $a$('cursos', e.original ->> 'cursos')) k (campo, valor)
     where e.conteudo = 'texto_perfil'
$a$,
     $b$('cursos', case when not e.original ? 'por_pedaco' then e.original ->> 'cursos' end)) k (campo, valor)
     where e.conteudo = 'texto_perfil'
    union all
    select 'perfil', e.referencia, null, 'curso', c.x
      from e cross join lateral jsonb_array_elements_text(coalesce(e.original -> 'cursos', '[]')) c (x)
     where e.conteudo = 'texto_perfil' and e.original ? 'por_pedaco'
$b$),
    ('privado.peca_no_ar(jsonb)',
     $a$when 'onde_trabalhei' then f.onde_trabalhei
$a$,
     $b$when 'onde_trabalhei' then f.onde_trabalhei
                                                         when 'curso' then case when p ->> 'valor' = any (f.cursos) then p ->> 'valor' end
$b$),
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$then jsonb_build_object('motivo', v_e.decisao_motivo) else '{}'::jsonb end$a$,
     $b$then jsonb_build_object('motivo', v_e.decisao_motivo) else '{}'::jsonb end
         || case when v_modelo = 'retirado' and v_e.original ? 'por_pedaco'
                 then jsonb_build_object('pedacos', privado.o_que_saiu_do_perfil(v_e.original)) else '{}'::jsonb end$b$),
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$'para', v_email, 'protocolo', p_id, 'motivo', v_e.decisao_motivo);$a$,
     $b$'para', v_email, 'protocolo', p_id, 'motivo', v_e.decisao_motivo)
           || case when v_e.decisao = 'retirar' and v_e.original ? 'parte' then jsonb_build_object('parte', true) else '{}'::jsonb end;$b$),
    -- Retiradas de pedaços diferentes não barram a devolução uma da outra.
    ('privado.devolver_retirado(uuid,text,uuid,text)',
     $a$                and x.decisao = 'retirar' and x.devolvido_em is null) then$a$,
     $b$                and x.decisao = 'retirar' and x.devolvido_em is null and privado.retiradas_se_cruzam(v_e.original, x.original)) then$b$),
    -- Na retirada por pedaço, o que não voltou é curso a curso.
    ('privado.devolver_e_guardar(uuid)',
     $a$'cursos',         case when e.original -> 'cursos' is distinct from to_jsonb(p.cursos) then e.original -> 'cursos' end,$a$,
     $b$'cursos',         (select jsonb_agg(c.x order by c.n) from jsonb_array_elements_text(coalesce(e.original -> 'cursos', '[]'))
                                   with ordinality c (x, n) where c.x <> all (coalesce(p.cursos, '{}')) and not ('curso:' || c.x) = any (e.apagado)),$b$),
    ('public.atualizar_apresentacao_profissional(jsonb)',
     $a$perform privado.marcar_texto_apagado(v_prof.id, campos.vazios)
    from (select array_agg(k) as vazios from jsonb_each(v_c) c (k, v)
           where k in ('apresentacao', 'onde_trabalhei', 'cursos') and v in ('null', '""', '[]')) campos
   where campos.vazios is not null and not exists (select 1 from jsonb_each(v_c) c (k, v) where k in ('apresentacao', 'onde_trabalhei', 'cursos') and v not in ('null', '""', '[]'));
 return privado.perfil_com_servicos$a$,
     $b$return privado.perfil_com_servicos$b$),
    ('public.atualizar_apresentacao_profissional(jsonb)',
     $a$ begin
  update public.profissional p set$a$,
     $b$ perform privado.marcar_texto_refeito(v_prof.id, v_c);
 begin
  update public.profissional p set$b$),
    ('public.definir_servicos(jsonb)',
     $a$delete from public.profissional_servico where profissional_id = v_prof.id;$a$,
     $b$perform privado.marcar_servicos_refeitos(v_prof.id, servicos);
 delete from public.profissional_servico where profissional_id = v_prof.id;$b$),
    -- A cópia guardada sob ordem nunca é trocada por outra menor.
    ('privado.devolver_retirado(uuid,text,uuid,text)',
     $a$       set copia_sob_ordem = jsonb_strip_nulls(jsonb_build_object('original', c.original, 'copiada_em', v_agora,
             'vagas', (select jsonb_agg(to_jsonb(t)) from privado.texto_da_vaga_ocultado t
                        where c.conteudo = 'texto_vaga' and t.vaga_id in (select privado.vagas_do_registro(c.id))),
             'enderecos', (select jsonb_agg(to_jsonb(a)) from privado.endereco_da_vaga_ocultado a
                            where c.conteudo = 'texto_vaga' and a.vaga_id in (select privado.vagas_do_registro(c.id)))))
     where c.id = v_e.id;$a$,
     $b$       set copia_sob_ordem = coalesce(c.copia_sob_ordem, jsonb_strip_nulls(jsonb_build_object('original', c.original, 'copiada_em', v_agora,
             'vagas', (select jsonb_agg(to_jsonb(t)) from privado.texto_da_vaga_ocultado t
                        where c.conteudo = 'texto_vaga' and t.vaga_id in (select privado.vagas_do_registro(c.id))),
             'enderecos', (select jsonb_agg(to_jsonb(a)) from privado.endereco_da_vaga_ocultado a
                            where c.conteudo = 'texto_vaga' and a.vaga_id in (select privado.vagas_do_registro(c.id))))))
     where c.id = v_e.id;$b$),
    -- A sobra sai nos 15 dias, se nada segura o registro.
    ('privado.apagar_conteudo_retirado_vencido()',
     $a$  return v_n;$a$,
     $b$  update privado.conteudo_escondido c set nao_voltou = nullif(c.nao_voltou - 'antes', '{}')
   where c.nao_voltou ? 'antes' and (c.nao_voltou -> 'antes' ->> 'ate')::timestamptz <= privado.agora() and not privado.retirada_ainda_presa(c.id)
     and not privado.ordem_sobre_o_registro(c.id);
  return v_n;$b$),
    ('privado.travar_ordens_para_apagar()',
     $a$     -- A decisão de 5 anos vencida também, mesmo sem original.$a$,
     $b$     or exists (select 1 from privado.conteudo_escondido c where c.nao_voltou ? 'antes')
     -- A decisão de 5 anos vencida também, mesmo sem original.$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

-- ── A anotação ───────────────────────────────────────────────────────────────

create function privado.operacao_dizer_que_e_o_texto(ocorrencia_id uuid, operador_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid := ocorrencia_id;
  v_op uuid := operador_id;
  v_o  public.ocorrencia%rowtype;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if not (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    perform public.erro(409, 'denuncia_urgente_desligada');
  end if;
  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  if v_o.resolvido_em is not null then
    perform public.erro(409, 'denuncia_ja_decidida');
  end if;
  if privado.denuncia_separada(v_id)
     or exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_id and d.parece_menor in ('sim', 'nao_sei')) then
    perform public.erro(409, 'caso_separado');
  end if;
  -- Só denúncia contra um profissional, sem foto e sem conteúdo já dito.
  if v_o.estabelecimento_id is not null or v_o.midia_id is not null
     or not exists (select 1 from public.profissional p where p.usuario_id = v_o.usuario_id)
     or exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_id and (d.conteudo is not null or d.escondido_id is not null)) then
    perform public.erro(422, 'campo_invalido', 'ocorrencia_id');
  end if;
  -- A linha nasce antes, sem conteúdo: o código de conferência é o do momento da denúncia.
  insert into privado.denuncia_detalhe (ocorrencia_id) values (v_id) on conflict on constraint denuncia_detalhe_pkey do nothing;
  update privado.denuncia_detalhe d set conteudo = 'texto_perfil', texto_dito_em = privado.agora(), texto_dito_por = v_op
   where d.ocorrencia_id = v_id;
end $$;

-- ── O que a equipe vê antes de decidir ───────────────────────────────────────

-- Só para denúncia de texto do perfil em que se escolhem pedaços; nas outras, nada.
create function privado.operacao_ver_texto_do_perfil(ocorrencia_id uuid, operador_id uuid)
returns table (n integer, chave text, linha text) language plpgsql security definer set search_path to '' as $$
declare
  v_id    uuid := ocorrencia_id;
  v_texto jsonb;
begin
  -- O texto no ar ou, se já saiu e ainda espera a decisão, o que saiu.
  select coalesce(e.original, privado.texto_do_perfil(p.id)) into v_texto
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    join public.profissional p on p.usuario_id = o.usuario_id
    left join privado.conteudo_escondido e on e.id = d.escondido_id
   where o.id = v_id and o.tipo = 'denuncia' and o.resolvido_em is null and privado.pode_escolher_pedaco(o.id)
     and not (coalesce(d.parece_menor, 'nao') in ('sim', 'nao_sei')
              and not exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id and g.marca is not null));
  if not found then
    return;
  end if;
  perform privado.exigir_equipe_sem_relacao(operador_id, v_id);
  return query select q.n, q.chave, q.n || '. ' || q.nome || ': ' || privado.texto_visivel(q.texto)
                 from privado.pedacos_do_perfil(v_texto) q order by q.n;
end $$;

revoke all on function privado.pedacos_do_perfil(jsonb), privado.decide_por_pedaco(uuid), privado.pode_escolher_pedaco(uuid), privado.ficar_com_os_pedacos(uuid, uuid),
  privado.o_que_sai_do_perfil(uuid, jsonb), privado.o_que_saiu_do_perfil(jsonb), privado.suspeita_de_menor_no_texto(uuid), privado.mesmo_texto(jsonb, jsonb),
  privado.sem_o_apagado(jsonb, text[]), privado.repor_texto(uuid, jsonb, text[]), privado.marcar_funcao_tirada(), privado.liberar_texto_do_perfil(uuid),
  privado.conferir_o_que_volta(uuid, text), privado.retiradas_se_cruzam(jsonb, jsonb), privado.o_que_nao_voltou_do_perfil(uuid, jsonb, jsonb),
  privado.marcar_texto_refeito(uuid, jsonb), privado.marcar_servicos_refeitos(uuid, jsonb), privado.conferir_decisao_do_texto(uuid, text), privado.operacao_dizer_que_e_o_texto(uuid, uuid),
  privado.operacao_ver_texto_do_perfil(uuid, uuid) from public, anon, authenticated, service_role;
