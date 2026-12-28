-- Guarda o texto do perfil denunciado quando há ordem de autoridade.
--
-- 1. A denúncia de texto do perfil anota um código de conferência de cada trecho, com um sal próprio. Por ele o banco confere se um
--    trecho é o mesmo que foi denunciado. Fica só no esquema privado e sai 6 meses depois da última decisão, na rotina diária seguinte, ou junto com o texto do perfil, quando a
--    conta denunciada é excluída. Contestação em análise, apuração de menor e ordem sobre a denúncia o seguram.
-- 2. Ao marcar a ordem sobre a denúncia, o texto denunciado é copiado para a guarda, uma cópia por ordem.
-- 3. A equipe copia à mão o texto do perfil, com justificativa e confirmação, na ordem sobre a denúncia ou sobre a conta.
--
-- Volta: supabase/operacao/voltar-texto-do-perfil-denunciado.sql.

select set_config('lock_timeout', '2s', true);

create table privado.impressao_do_perfil (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  sal           bytea not null,
  marcas        jsonb not null
);
comment on table privado.impressao_do_perfil is
  'Código de conferência de cada trecho do texto do perfil denunciado, para apurar a denúncia e atender pedido de autoridade. Dado sensível: a linha traz o sal junto. Nenhum comando nem relatório da equipe a mostra.';
alter table privado.impressao_do_perfil enable row level security;
revoke all on privado.impressao_do_perfil from public, anon, authenticated, service_role;

alter table privado.guarda_da_apuracao drop constraint guarda_da_apuracao_origem_check;
alter table privado.guarda_da_apuracao add constraint guarda_da_apuracao_origem_check
  check (origem in ('vaga', 'evento', 'chamada', 'ocorrencia', 'estabelecimento', 'convite', 'nome', 'email', 'foto', 'perfil'));

-- ── Os trechos ───────────────────────────────────────────────────────────────

-- O texto do perfil, na mesma forma em que o registro do conteúdo escondido o guarda.
create function privado.texto_do_perfil(p_profissional uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
           'apresentacao', p.apresentacao, 'onde_trabalhei', p.onde_trabalhei, 'cursos', to_jsonb(p.cursos),
           'servicos', (select jsonb_object_agg(s.funcao_id, jsonb_build_object('descricao_pacote', s.descricao_pacote, 'inclui', s.inclui))
                          from public.profissional_servico s
                         where s.profissional_id = p.id and (s.descricao_pacote is not null or s.inclui is not null))))
    from public.profissional p where p.id = p_profissional
$$;

-- Um por linha: o caminho dele no texto e o que está escrito.
create function privado.trechos_do_texto(p_texto jsonb)
returns table (caminho text[], texto text) language sql immutable set search_path to '' as $$
  select array[c], p_texto ->> c from unnest(array['apresentacao', 'onde_trabalhei']) c where p_texto ->> c is not null
  union all
  select array['cursos'], x
    from jsonb_array_elements_text(case when jsonb_typeof(p_texto -> 'cursos') = 'array' then p_texto -> 'cursos' else '[]' end) x
   where x is not null
  union all
  select array['servicos', s.key, c], s.value ->> c
    from jsonb_each(case when jsonb_typeof(p_texto -> 'servicos') = 'object' then p_texto -> 'servicos' else '{}' end) s,
         unnest(array['descricao_pacote', 'inclui']) c
   where s.value ->> c is not null
$$;

create function privado.marca_do_trecho(p_sal bytea, p_texto text)
returns text language sql immutable strict set search_path to '' as $$
  select encode(sha256(p_sal || convert_to(p_texto, 'UTF8')), 'hex')
$$;

-- ── O código, na denúncia ────────────────────────────────────────────────────

-- O código é anotado quando a denúncia é gravada. Se a equipe disser ou corrigir o perfil depois, o código que houver sai.
-- Uma falha aqui não desfaz a denúncia.
create function privado.anotar_impressao_do_perfil()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_prof uuid;
  v_sal  bytea;
begin
  begin
    if tg_op = 'UPDATE' then
      delete from privado.impressao_do_perfil i where i.ocorrencia_id = new.ocorrencia_id;
    elsif new.conteudo = 'texto_perfil' then
      select p.id into v_prof from public.ocorrencia o join public.profissional p on p.usuario_id = o.usuario_id
       where o.id = new.ocorrencia_id and o.tipo = 'denuncia';
      if found then
        v_sal := extensions.gen_random_bytes(16);
        insert into privado.impressao_do_perfil (ocorrencia_id, sal, marcas)
        select new.ocorrencia_id, v_sal,
               coalesce(jsonb_agg(jsonb_build_object('c', to_jsonb(t.caminho), 'm', privado.marca_do_trecho(v_sal, t.texto))), '[]')
          from privado.trechos_do_texto(privado.texto_do_perfil(v_prof)) t;
      end if;
    end if;
  exception when others then
    perform privado.registrar_falha_execucao('impressao_do_perfil', 'nao_anotada', jsonb_build_object('sqlstate', sqlstate));
  end;
  return null;
end $$;
create trigger denuncia_detalhe_anota_a_impressao
  after insert or update of conteudo on privado.denuncia_detalhe
  for each row execute function privado.anotar_impressao_do_perfil();

-- ── O prazo do código ────────────────────────────────────────────────────────

-- O que já venceu: 6 meses depois da última decisão, contados no calendário de São Paulo, confirmada ou não, ou a conta denunciada excluída e sem o texto do perfil.
-- Contestação em análise, apuração de menor e ordem sobre a denúncia seguram.
create function privado.impressoes_do_perfil_vencidas()
returns setof uuid language sql stable security definer set search_path to '' as $$
  select i.ocorrencia_id
    from privado.impressao_do_perfil i
    join public.ocorrencia o on o.id = i.ocorrencia_id
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    left join privado.conteudo_escondido e on e.id = d.escondido_id
    left join privado.guarda_menor g on g.ocorrencia_id = o.id
   where (o.resolvido_em is not null
            and ((greatest(o.resolvido_em, e.decidido_em) at time zone 'America/Sao_Paulo') + interval '6 months') at time zone 'America/Sao_Paulo' <= privado.agora()
          or exists (select 1 from public.usuario u join public.profissional p on p.usuario_id = u.id
                      where u.id = o.usuario_id and u.estado = 'anonimizada' and privado.texto_do_perfil(p.id) = '{}'))
     and not (e.id is not null and privado.contestacao_pendente(e.id))
     and not (d.separada_em is not null and case when g.marca is null then true
                                                 when g.marca = 'indicio' then g.validado_em is null
                                                 when g.marca = 'sem_indicio' then g.aviso_decisao is null
                                                 else false end)
     and not exists (select 1 from privado.ordem_de_autoridade m
                      where m.alvo = 'ocorrencia' and m.alvo_id = o.id and m.encerrada_em is null
                        and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date))
$$;

create function privado.limpar_impressoes_do_perfil()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_total integer;
begin
  perform privado.travar_ordens_para_apagar();
  delete from privado.impressao_do_perfil i where i.ocorrencia_id in (select privado.impressoes_do_perfil_vencidas());
  get diagnostics v_total = row_count;
  return v_total;
end $$;

-- ── A cópia, na ordem ────────────────────────────────────────────────────────

-- Copia, do perfil de agora, das cópias de outras ordens e do registro escondido, só os trechos que conferem com a marca da
-- denúncia. Devolve: nada (não há o que copiar), completa, parte (algum trecho não foi achado) ou sem_conferencia.
create function privado.guardar_perfil_na_ordem(p_ordem uuid)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_oc          uuid;
  v_prof        uuid;
  v_i           privado.impressao_do_perfil%rowtype;
  v_dados       jsonb;
  v_faltam      integer;
  v_no_registro boolean;
begin
  select o.id, p.id into v_oc, v_prof
    from privado.ordem_de_autoridade m
    join public.ocorrencia o on o.id = m.alvo_id and o.tipo = 'denuncia'
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id and d.conteudo = 'texto_perfil'
    left join public.profissional p on p.usuario_id = o.usuario_id
   where m.id = p_ordem and m.alvo = 'ocorrencia'
     and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date);
  if not found then
    return null;
  end if;
  -- O registro escondido da própria denúncia já fica preso pela ordem.
  v_no_registro := exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
                            where d.ocorrencia_id = v_oc and e.conteudo = 'texto_perfil' and e.devolvido_em is null
                              and privado.texto_da_peca(e.original) is not null);
  select * into v_i from privado.impressao_do_perfil i where i.ocorrencia_id = v_oc;
  if v_prof is null or v_i.ocorrencia_id is null or v_i.marcas = '[]' then
    return case when v_no_registro then 'completa' else 'sem_conferencia' end;
  end if;

  with marcas as (
    select array(select jsonb_array_elements_text(y.x -> 'c')) as caminho, y.x ->> 'm' as marca, y.n
      from jsonb_array_elements(v_i.marcas) with ordinality y (x, n)),
  fontes (texto) as materialized (
    select privado.texto_do_perfil(v_prof)
    union all
    select g.dados from privado.guarda_da_apuracao g where g.origem = 'perfil' and g.dados ->> 'profissional_id' = v_prof::text
    union all
    select x.texto from privado.conteudo_escondido e cross join lateral (values (e.original), (e.nao_voltou)) x (texto)
     where e.conteudo = 'texto_perfil' and e.referencia = v_prof),
  achadas as (
    select m.caminho, m.n,
           (select t.texto from fontes f cross join lateral privado.trechos_do_texto(f.texto) t
             where t.caminho = m.caminho and privado.marca_do_trecho(v_i.sal, t.texto) = m.marca limit 1) as texto
      from marcas m)
  select jsonb_strip_nulls(jsonb_build_object(
           'apresentacao', (select a.texto from achadas a where a.caminho = array['apresentacao']),
           'onde_trabalhei', (select a.texto from achadas a where a.caminho = array['onde_trabalhei']),
           'cursos', (select jsonb_agg(a.texto order by a.n) from achadas a where a.caminho = array['cursos'] and a.texto is not null),
           'servicos', (select jsonb_object_agg(s.funcao, s.campos)
                          from (select a.caminho[2] as funcao, jsonb_object_agg(a.caminho[3], a.texto) as campos
                                  from achadas a where a.caminho[1] = 'servicos' and a.texto is not null group by 1) s))),
         (select count(*) from achadas a where a.texto is null)
    into v_dados, v_faltam;

  if v_dados <> '{}' then
    perform privado.guardar_peca('perfil', p_ordem, null, v_dados || jsonb_build_object('profissional_id', v_prof), privado.agora());
  end if;
  return case when v_faltam = 0 then 'completa' else 'parte' end;
end $$;

-- O aviso da marcação, que o resumo da ordem repete para a equipe.
create table privado.copia_do_perfil_incompleta (
  ordem_id  uuid primary key references privado.ordem_de_autoridade (id) on delete cascade,
  situacao  text not null check (situacao in ('parte', 'sem_conferencia'))
);
alter table privado.copia_do_perfil_incompleta enable row level security;
revoke all on privado.copia_do_perfil_incompleta from public, anon, authenticated, service_role;

-- A ordem vale mesmo quando a cópia falha.
create function privado.copiar_perfil_e_avisar(p_ordem uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_r text;
begin
  begin
    v_r := privado.guardar_perfil_na_ordem(p_ordem);
  exception when others then
    v_r := 'parte';
    perform privado.registrar_falha_execucao('impressao_do_perfil', 'copia_nao_gravada', jsonb_build_object('sqlstate', sqlstate));
  end;
  if v_r in ('parte', 'sem_conferencia') then
    insert into privado.copia_do_perfil_incompleta (ordem_id, situacao) values (p_ordem, v_r);
  end if;
end $$;

-- ── A cópia à mão ────────────────────────────────────────────────────────────

-- A volta mantém o registro: reaplicar não o recria.
create table if not exists privado.copia_manual_do_perfil (
  id          bigint generated always as identity primary key,
  ordem_id    uuid not null references privado.ordem_de_autoridade (id),
  operador_id uuid not null references public.usuario (id),
  motivo      text not null,
  trechos     integer not null,
  caracteres  integer not null,
  copiada_em  timestamptz not null default privado.agora()
);
comment on table privado.copia_manual_do_perfil is
  'Quem da Equipe Frila copiou à mão o texto de um perfil para a guarda, em qual ordem, quando e por quê, com o tamanho em número.';
alter table privado.copia_manual_do_perfil enable row level security;
revoke all on privado.copia_manual_do_perfil from public, anon, authenticated, service_role;

-- Copia o texto que o perfil tem agora. Sem a confirmação, só diz quanto seria copiado, em número. O texto se lê pela guarda.
create function privado.operacao_copiar_perfil_na_ordem(p_ordem uuid, p_motivo text, p_operador uuid, p_confirmacao text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_o      privado.ordem_de_autoridade%rowtype;
  v_motivo text := btrim(p_motivo);
  v_conta  uuid;
  v_prof   uuid;
  v_texto  jsonb;
  v_n      integer;
  v_c      integer;
  v_codigo text;
  v_versao text;
  v_r      jsonb;
begin
  -- A ordem das travas: primeiro a tabela das ordens.
  lock table privado.ordem_de_autoridade in row exclusive mode;
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  select * into v_o from privado.ordem_de_autoridade m where m.id = p_ordem for share;
  -- Quem tem relação recebe a resposta de ordem inexistente.
  if not found or privado.relacao_com_a_ordem(p_ordem, p_operador)
     or v_o.encerrada_em is not null or v_o.vale_ate < (privado.agora() at time zone 'America/Sao_Paulo')::date then
    perform public.erro(404, 'nao_encontrado', 'ordem_id');
  end if;
  if v_o.alvo = 'conta' then
    v_conta := v_o.alvo_id;
    -- Na ordem sobre a conta, vale a relação com qualquer denúncia contra ela.
    if v_conta = p_operador
       or exists (select 1 from public.ocorrencia o where o.tipo = 'denuncia' and o.usuario_id = v_conta
                    and privado.equipe_impedida(o.id, p_operador)) then
      perform public.erro(404, 'nao_encontrado', 'ordem_id');
    end if;
  elsif v_o.alvo = 'ocorrencia' then
    select o.usuario_id into v_conta from public.ocorrencia o
      join privado.denuncia_detalhe d on d.ocorrencia_id = o.id and d.conteudo = 'texto_perfil'
     where o.id = v_o.alvo_id and o.tipo = 'denuncia';
  end if;
  select p.id into v_prof from public.profissional p where p.usuario_id = v_conta;
  if v_prof is null then
    perform public.erro(422, 'campo_invalido', 'ordem_id');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  -- O texto e a última gravação dele, numa consulta só: a confirmação é do que foi visto.
  select privado.texto_do_perfil(p.id),
         concat_ws('|', p.xmin::text, (select string_agg(s.funcao_id || ':' || s.xmin::text, ',' order by s.funcao_id)
                                         from public.profissional_servico s where s.profissional_id = p.id))
    into v_texto, v_versao
    from public.profissional p where p.id = v_prof;
  select count(*), coalesce(sum(length(t.texto)), 0) into v_n, v_c from privado.trechos_do_texto(v_texto) t;
  if v_n = 0 then
    perform public.erro(409, 'nada_a_copiar');
  end if;
  -- O código prende a confirmação ao que foi visto: a ordem, o motivo, os números e a última gravação do perfil e dos serviços.
  v_codigo := left(md5(concat_ws('|', p_ordem, v_motivo, v_n, v_c, v_versao)), 8);
  v_r := jsonb_build_object('ordem', p_ordem, 'trechos', v_n, 'caracteres', v_c);
  if p_confirmacao is distinct from v_codigo then
    return v_r || jsonb_build_object('confirmada', false, 'confirmacao', v_codigo);
  end if;
  insert into privado.guarda_da_apuracao (origem, origem_id, dados, ordens, nunca_antes_de)
  values ('perfil', gen_random_uuid(), v_texto || jsonb_build_object('profissional_id', v_prof), array[p_ordem], privado.agora());
  insert into privado.copia_manual_do_perfil (ordem_id, operador_id, motivo, trechos, caracteres)
  values (p_ordem, p_operador, v_motivo, v_n, v_c);
  return v_r || jsonb_build_object('confirmada', true);
end $$;

-- ── As guardas e o comando ───────────────────────────────────────────────────

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.ordens_na_denuncia(text,uuid)',
     $a$when 'foto' then privado.foto_denunciada(o.id) = p_id$a$,
     $b$when 'foto' then privado.foto_denunciada(o.id) = p_id
           -- A cópia do texto do perfil tem a chave da ordem.
           when 'perfil' then m.id = p_id and d.conteudo = 'texto_perfil'$b$),
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     'return v_id;',
     E'perform privado.copiar_perfil_e_avisar(v_id);\n  return v_id;'),
    -- O resumo repete o aviso dado na marcação.
    ('privado.operacao_resumo_da_ordem(uuid,uuid)',
     $a$'texto_de_perfil', v_o.alvo$a$,
     $b$'copia_do_perfil', (select i.situacao from privado.copia_do_perfil_incompleta i where i.ordem_id = v_o.id),
      'texto_de_perfil', v_o.alvo$b$),
    -- Sem registro próprio, o que a ordem guarda da denúncia é a cópia dela.
    ('privado.denuncia_da_versao(uuid,uuid)',
     $a$when 'nome' then privado.mesma_versao_do_nome(e.referencia, o.criada_em, e.escondido_em)$a$,
     $b$when 'nome' then privado.mesma_versao_do_nome(e.referencia, o.criada_em, e.escondido_em)
                     when 'texto_perfil' then privado.texto_da_peca(e.original) is null and privado.texto_da_peca(e.nao_voltou) is null$b$),
    -- O prazo do código entra na rotina diária, e a trava das ordens vem antes dele.
    ('privado.executar_retencao_diaria()',
     $a$['guarda_da_apuracao_vencida',$a$,
     $b$['impressoes_do_perfil_vencidas', 'privado.limpar_impressoes_do_perfil()'],
    ['guarda_da_apuracao_vencida',$b$),
    ('privado.travar_ordens_para_apagar()',
     $a$     -- A decisão de 5 anos vencida também, mesmo sem original.$a$,
     $b$     or exists (select 1 from privado.impressao_do_perfil i join public.ocorrencia o on o.id = i.ocorrencia_id
                 join public.usuario u on u.id = o.usuario_id
                 where ((o.resolvido_em at time zone 'America/Sao_Paulo') + interval '6 months') at time zone 'America/Sao_Paulo' <= privado.agora() or u.estado = 'anonimizada')
     -- A decisão de 5 anos vencida também, mesmo sem original.$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

revoke all on function privado.texto_do_perfil(uuid), privado.trechos_do_texto(jsonb), privado.marca_do_trecho(bytea, text),
  privado.anotar_impressao_do_perfil(), privado.impressoes_do_perfil_vencidas(), privado.limpar_impressoes_do_perfil(),
  privado.guardar_perfil_na_ordem(uuid), privado.copiar_perfil_e_avisar(uuid), privado.operacao_copiar_perfil_na_ordem(uuid, text, uuid, text)
  from public, anon, authenticated;
