-- O texto que a equipe retirou não é escrito de novo: a parte de texto do reenvio (20261225190000).
--
--   * O código nasce só dos campos que a equipe marca, ao retirar ou depois. Campo sem marca e campo curto não geram código.
--   * É calculado com uma chave do servidor e não guarda conta nenhuma. O texto não é guardado aqui, nem o recusado.
--   * Vale enquanto a retirada vale, ou enquanto o caso segue separado. Apagado o caso, sobra o código com o mês.
--   * Texto que outra conta ou casa usa, no ar ou escondido: o código vale só para quem publicou, lido pelo caso, e sai com ele.
--     Duas retiradas confirmadas e marcadas, de autores diferentes, o fazem valer para todos. O que é devolvido não fica impedido.
--   * A recusa é a mesma do filtro comum, no mesmo ponto e com o mesmo campo: nada na resposta nem no registro diz qual foi.
--   * Só o que se escreve agora é comparado: no perfil e nos serviços, o que já estava gravado passa. Publicar e republicar comparam.
--   * O motivo de cancelamento passa a recusar contato, link e chave Pix. Data, hora, CEP e valor continuam entrando. Recusar não
--     prende o turno.
--   * Desligada a chave, nada se calcula nem se compara.
--   * O tamanho mínimo de um texto para ganhar código não está aqui: é preenchido à mão em cada servidor, como o limite da foto.
--
-- Volta: supabase/operacao/voltar-reenvio-de-texto.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que se guarda ────────────────────────────────────────────────────────

create table privado.chave_do_texto (
  unica boolean primary key default true constraint chave_do_texto_unica check (unica),
  chave bytea not null
);
insert into privado.chave_do_texto (chave) values (extensions.gen_random_bytes(32));
comment on table privado.chave_do_texto is 'A chave com que o código de um texto é calculado. Sorteada em cada servidor, e nenhum papel lê.';

create table privado.codigo_de_texto (
  id           uuid primary key default gen_random_uuid(),
  codigo       text not null constraint codigo_de_texto_codigo check (codigo ~ '^[0-9a-f]{64}$'),
  escondido_id uuid references privado.conteudo_escondido (id) on delete set null,
  so_do_autor  boolean not null default false,
  criado_em    timestamptz not null default privado.agora(),
  revisto_em   timestamptz,
  constraint codigo_de_texto_do_autor_com_caso check (not so_do_autor or escondido_id is not null),
  constraint codigo_de_texto_um_por_caso unique (escondido_id, codigo)
);
create index codigo_de_texto_por_codigo on privado.codigo_de_texto (codigo);
comment on table privado.codigo_de_texto is
  'O código que impede escrever de novo um texto retirado. Dado pessoal: sem nome, conta, motivo nem o texto. Nenhum papel lê.';
comment on column privado.codigo_de_texto.so_do_autor is
  'Outra conta ou casa usa o texto: o código vale só para quem publicou, lido pelo caso, e sai com ele. Ajustado por privado.ajustar_alcance.';

create table privado.liberacao_de_texto (
  id           uuid primary key default gen_random_uuid(),
  escondido_id uuid references privado.conteudo_escondido (id) on delete set null,
  liberado_por uuid not null references public.usuario (id),
  liberado_em  timestamptz not null default privado.agora()
);
create index liberacao_de_texto_por_caso on privado.liberacao_de_texto (escondido_id);
comment on table privado.liberacao_de_texto is 'Quem da equipe liberou um texto na revisão, e quando. Sem o texto.';

alter table privado.conteudo_escondido add column texto_marcado_em timestamptz;
comment on column privado.conteudo_escondido.texto_marcado_em is 'Quando a equipe marcou os campos deste texto retirado. Nulo: ainda não olhou.';

alter table privado.reenvio_limite add column texto_minimo smallint constraint reenvio_limite_texto check (texto_minimo between 1 and 500);
comment on column privado.reenvio_limite.texto_minimo is 'O tamanho a partir do qual um texto ganha código. Preenchido à mão, como a distancia.';

alter table privado.chave_do_texto enable row level security;
alter table privado.codigo_de_texto enable row level security;
alter table privado.liberacao_de_texto enable row level security;
revoke all on privado.chave_do_texto, privado.codigo_de_texto, privado.liberacao_de_texto from public, anon, authenticated, service_role;

-- ── 2. A comparação ──────────────────────────────────────────────────────────

create function privado.codigo_do_texto(p_texto text)
returns text language sql stable security definer set search_path to '' as $$
  select case when privado.normalizar(p_texto) <> ''
              then encode(extensions.hmac(convert_to(privado.normalizar(p_texto), 'UTF8'), (select c.chave from privado.chave_do_texto c), 'sha256'), 'hex') end
$$;

-- Quem publicou o que foi retirado, lido pelo caso: a conta, a casa, ou as duas no motivo escrito por alguém da casa.
create function privado.autor_do_escondido(p_escondido uuid, out usuario uuid, out casa uuid)
language sql stable security definer set search_path to '' as $$
  select
    case e.conteudo
      when 'texto_perfil' then (select p.usuario_id from public.profissional p where p.id = e.referencia)
      when 'motivo_cancelamento' then (select o.autor_id from public.ocorrencia o where o.id = e.referencia)
    end,
    case e.conteudo
      when 'texto_vaga' then (select v.estabelecimento_id from public.vaga v where v.id = e.referencia)
      when 'recado_chamada' then (select c.estabelecimento_id from public.chamada c where c.id = e.referencia)
      when 'motivo_cancelamento' then (
        select v.estabelecimento_id from public.ocorrencia o
          join public.posicao p on p.id = o.posicao_id
          join public.vaga v on v.id = p.vaga_id
         where o.id = e.referencia
           and exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = v.estabelecimento_id and m.usuario_id = o.autor_id))
    end
    from privado.conteudo_escondido e where e.id = p_escondido
$$;

-- Perguntada no mesmo `if` do filtro comum. `p_casa`: a casa em nome de quem se escreve, quando há.
create function privado.texto_retirado(p_texto text, p_casa uuid default null)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_lido text;
  v_ja   text;
  v_codigo text;
begin
  if p_texto is null or not privado.reenvio_ligado() then
    return false;
  end if;
  -- Numa chamada do app, cada texto diferente é comparado uma vez: a escala repete o mesmo em muitas vagas.
  v_lido := md5(concat_ws('|', statement_timestamp()::text, (select auth.uid())::text, p_casa::text, p_texto));
  v_ja := coalesce(current_setting('frila.textos_comparados', true), '');
  if position(v_lido in v_ja) > 0 then
    return false;
  end if;
  v_codigo := privado.codigo_do_texto(p_texto);
  if exists (
    select 1 from privado.codigo_de_texto k
      left join privado.conteudo_escondido e on e.id = k.escondido_id
     where k.codigo = v_codigo
       and (k.escondido_id is null or e.devolvido_em is null and (e.decisao = 'retirar' or privado.conteudo_separado(e.id)))
       and (not k.so_do_autor or exists (select 1 from privado.autor_do_escondido(k.escondido_id) a
                                          where a.usuario = (select auth.uid()) or a.casa = p_casa))) then
    return true;
  end if;
  perform set_config('frila.textos_comparados', v_ja || v_lido, true);
  return false;
end $$;

-- ── 3. A marcação ─────────────────────────────────────────────────────────────

create function privado.campos_do_texto(p_conteudo text)
returns text[] language sql immutable set search_path to '' as $$
  select case p_conteudo
    when 'texto_perfil' then array['apresentacao', 'onde_trabalhei', 'cursos', 'descricao_pacote', 'inclui']
    when 'texto_vaga' then array['responsavel_local', 'traje', 'observacoes', 'evento_nome']
    when 'recado_chamada' then array['recado']
    when 'motivo_cancelamento' then array['motivo']
  end
$$;

-- O que foi retirado de um campo, do original que o banco já guarda.
create function privado.textos_retirados(p_escondido uuid, p_campo text)
returns setof text language sql stable security definer set search_path to '' as $$
  select x.t
    from privado.conteudo_escondido e
    cross join lateral (
      select e.original ->> p_campo as t where e.conteudo = 'texto_perfil' and p_campo in ('apresentacao', 'onde_trabalhei')
      union all
      select c from jsonb_array_elements_text(coalesce(e.original -> 'cursos', '[]')) c where e.conteudo = 'texto_perfil' and p_campo = 'cursos'
      union all
      select s.value ->> p_campo from jsonb_each(coalesce(e.original -> 'servicos', '{}')) s
       where e.conteudo = 'texto_perfil' and p_campo in ('descricao_pacote', 'inclui')
      union all
      select case p_campo when 'responsavel_local' then v.responsavel_local when 'traje' then v.traje else v.observacoes end
        from privado.texto_da_vaga_ocultado v
       where e.conteudo = 'texto_vaga' and v.vaga_id = e.referencia and p_campo in ('responsavel_local', 'traje', 'observacoes')
      union all
      select e.original ->> 'evento_nome' where e.conteudo = 'texto_vaga' and p_campo = 'evento_nome'
      union all
      select e.original ->> p_campo
       where e.conteudo = 'recado_chamada' and p_campo = 'recado' or e.conteudo = 'motivo_cancelamento' and p_campo = 'motivo'
    ) x
   where e.id = p_escondido and x.t is not null
$$;

-- ── O alcance ────────────────────────────────────────────────────────────────
-- Uma regra: o código barra todos só se nenhuma outra conta ou casa usa o texto, no ar ou escondido, ou quando duas retiradas
-- confirmadas e marcadas, de autores diferentes, têm o mesmo texto. Fora disso, barra só quem publicou.

create function privado.mesmo_autor(p_usuario uuid, p_casa uuid, p_outro_usuario uuid, p_outra_casa uuid)
returns boolean language sql immutable set search_path to '' as $$
  select coalesce(p_usuario = p_outro_usuario, false) or coalesce(p_casa = p_outra_casa, false)
$$;

-- Os textos que um conteúdo tem no ar.
create function privado.textos_no_ar(p_conteudo text, p_referencia uuid)
returns setof text language sql stable security definer set search_path to '' as $$
  select x.t from (
    select unnest(array[p.apresentacao, p.onde_trabalhei] || coalesce(p.cursos, '{}')) as t
      from public.profissional p where p_conteudo = 'texto_perfil' and p.id = p_referencia
    union all
    select unnest(array[s.descricao_pacote, s.inclui]) from public.profissional_servico s where p_conteudo = 'texto_perfil' and s.profissional_id = p_referencia
    union all
    select unnest(array[v.responsavel_local, v.traje, v.observacoes, e.nome])
      from public.vaga v left join public.evento e on e.id = v.evento_id where p_conteudo = 'texto_vaga' and v.id = p_referencia
    union all
    select c.recado from public.chamada c where p_conteudo = 'recado_chamada' and c.id = p_referencia
    union all
    select o.motivo from public.ocorrencia o where p_conteudo = 'motivo_cancelamento' and o.id = p_referencia
  ) x where x.t is not null
$$;

-- Todo uso de um texto: o que está no ar e o que está escondido sem ter voltado. O autor é identificado como em
-- autor_do_escondido: o motivo escrito pelo profissional não é da casa do turno.
create function privado.usos_do_texto(p_normalizado text)
returns table (usuario uuid, casa uuid, conteudo text, referencia uuid, escondido_id uuid) language sql stable security definer set search_path to '' as $$
  select p.usuario_id, null::uuid, 'texto_perfil', p.id, null::uuid from public.profissional p
   where p_normalizado in (privado.normalizar(p.apresentacao), privado.normalizar(p.onde_trabalhei))
      or exists (select 1 from unnest(p.cursos) c where privado.normalizar(c) = p_normalizado)
  union all
  select p.usuario_id, null, 'texto_perfil', p.id, null from public.profissional_servico s join public.profissional p on p.id = s.profissional_id
   where p_normalizado in (privado.normalizar(s.descricao_pacote), privado.normalizar(s.inclui))
  union all
  select null, v.estabelecimento_id, 'texto_vaga', v.id, null from public.vaga v left join public.evento e on e.id = v.evento_id
   where p_normalizado in (privado.normalizar(v.responsavel_local), privado.normalizar(v.traje), privado.normalizar(v.observacoes), privado.normalizar(e.nome))
  union all
  select null, c.estabelecimento_id, 'recado_chamada', c.id, null from public.chamada c where privado.normalizar(c.recado) = p_normalizado
  union all
  select o.autor_id,
         (select v.estabelecimento_id from public.posicao p join public.vaga v on v.id = p.vaga_id
           where p.id = o.posicao_id and exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = v.estabelecimento_id and m.usuario_id = o.autor_id)),
         'motivo_cancelamento', o.id, null
    from public.ocorrencia o where o.tipo = 'cancelamento' and privado.normalizar(o.motivo) = p_normalizado
  union all
  select a.usuario, a.casa, e.conteudo, e.referencia, e.id
    from privado.conteudo_escondido e
    cross join lateral privado.autor_do_escondido(e.id) a
   where e.devolvido_em is null and privado.campos_do_texto(e.conteudo) is not null
     and exists (select 1 from unnest(privado.campos_do_texto(e.conteudo)) f, privado.textos_retirados(e.id, f) t where privado.normalizar(t) = p_normalizado)
$$;

-- Os usos que a equipe ainda precisa olhar: de outra conta ou casa, e que não são uma retirada confirmada deste texto.
create function privado.outros_usos_do_texto(p_codigo text, p_normalizado text, p_usuario uuid, p_casa uuid)
returns table (conteudo text, referencia uuid) language sql stable security definer set search_path to '' as $$
  select distinct u.conteudo, u.referencia
    from privado.usos_do_texto(p_normalizado) u
   where not privado.mesmo_autor(u.usuario, u.casa, p_usuario, p_casa)
     and not exists (select 1 from privado.codigo_de_texto k join privado.conteudo_escondido e on e.id = k.escondido_id
                      where k.codigo = p_codigo and k.escondido_id = u.escondido_id and e.decisao = 'retirar')
$$;

-- Quem mexe nos códigos de um texto espera a vez, sempre na mesma ordem.
create function privado.travar_codigos(p_codigos text[])
returns void language plpgsql security definer set search_path to '' as $$
declare
  v text;
begin
  for v in select distinct c from unnest(p_codigos) c where c is not null order by 1 loop
    perform pg_advisory_xact_lock(hashtextextended('codigo de texto ' || v, 0));
  end loop;
end $$;

-- A regra, aplicada aos códigos de um texto. Chamada com a trava do código.
create function privado.ajustar_alcance(p_codigo text, p_normalizado text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_k record;
begin
  if exists (
    with confirmadas as (
      select a.usuario, a.casa from privado.codigo_de_texto k
        join privado.conteudo_escondido e on e.id = k.escondido_id
        cross join lateral privado.autor_do_escondido(e.id) a
       where k.codigo = p_codigo and e.devolvido_em is null and e.decisao = 'retirar'
    )
    select 1 from confirmadas x, confirmadas y where not privado.mesmo_autor(x.usuario, x.casa, y.usuario, y.casa)
  ) then
    update privado.codigo_de_texto k set so_do_autor = false where k.codigo = p_codigo and k.so_do_autor;
    return;
  end if;
  for v_k in select k.id, a.usuario, a.casa from privado.codigo_de_texto k
               cross join lateral privado.autor_do_escondido(k.escondido_id) a
              where k.codigo = p_codigo and k.escondido_id is not null loop
    update privado.codigo_de_texto k
       set so_do_autor = exists (select 1 from privado.usos_do_texto(p_normalizado) u where not privado.mesmo_autor(u.usuario, u.casa, v_k.usuario, v_k.casa))
     where k.id = v_k.id;
  end loop;
end $$;

-- A retirada de um caso que já tinha código foi confirmada: a regra se aplica de novo.
create function privado.ajustar_codigos_do_caso(p_escondido uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_t record;
begin
  perform privado.travar_codigos(array(select k.codigo from privado.codigo_de_texto k where k.escondido_id = p_escondido));
  for v_t in select distinct privado.codigo_do_texto(t) as codigo, privado.normalizar(t) as norm
               from privado.conteudo_escondido e, unnest(privado.campos_do_texto(e.conteudo)) f, privado.textos_retirados(e.id, f) t
              where e.id = p_escondido loop
    if exists (select 1 from privado.codigo_de_texto k where k.codigo = v_t.codigo) then
      perform privado.ajustar_alcance(v_t.codigo, v_t.norm);
    end if;
  end loop;
end $$;

-- O conteúdo voltou: o que voltou não fica impedido pela retirada de outro. O código que já não tem caso sai, porque não há como
-- dizer de quem era; o de caso guardado passa a valer só para quem publicou, pela regra.
create function privado.ajustar_codigos_do_devolvido(p_conteudo text, p_referencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_t record;
begin
  perform privado.travar_codigos(array(select privado.codigo_do_texto(t) from privado.textos_no_ar(p_conteudo, p_referencia) t));
  for v_t in select distinct privado.codigo_do_texto(t) as codigo, privado.normalizar(t) as norm from privado.textos_no_ar(p_conteudo, p_referencia) t loop
    if exists (select 1 from privado.codigo_de_texto k where k.codigo = v_t.codigo) then
      delete from privado.codigo_de_texto k where k.codigo = v_t.codigo and k.escondido_id is null;
      perform privado.ajustar_alcance(v_t.codigo, v_t.norm);
    end if;
  end loop;
end $$;

create function privado.marcar_codigo_de_texto(p_escondido uuid, p_campos text[])
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_e        privado.conteudo_escondido%rowtype;
  v_validos  text[];
  v_campo    text;
  v_item     record;
  v_a        record;
  v_min      smallint;
  v_usos     jsonb;
  v_marcados text[] := '{}'::text[];
  v_curtos   text[] := '{}'::text[];
  v_vazios   text[] := '{}'::text[];
  v_outros   jsonb := '[]'::jsonb;
begin
  select * into v_e from privado.conteudo_escondido e where e.id = p_escondido for no key update;
  v_validos := privado.campos_do_texto(v_e.conteudo);
  if v_validos is null then
    perform public.erro(422, 'campo_invalido', 'retirada');
  end if;
  if coalesce(cardinality(p_campos), 0) > 0 and not p_campos <@ v_validos then
    perform public.erro(422, 'campo_invalido', 'campos');
  end if;
  if not privado.reenvio_ligado() then
    return jsonb_build_object('aviso', 'A chave está desligada: nada foi gravado. A retirada fica na lista para marcar depois.');
  end if;
  if v_e.devolvido_em is not null or not (v_e.decisao is not distinct from 'retirar' or privado.conteudo_separado(v_e.id)) then
    perform public.erro(409, 'sem_retirada', 'retirada');
  end if;
  select l.texto_minimo into v_min from privado.reenvio_limite l;
  select * into v_a from privado.autor_do_escondido(v_e.id);
  -- Primeiro as travas de todos os textos, depois a escrita: duas marcações do mesmo texto não se ignoram.
  perform privado.travar_codigos(array(select privado.codigo_do_texto(t) from unnest(p_campos) c, privado.textos_retirados(v_e.id, c) t));
  for v_campo in select distinct c from unnest(p_campos) c order by 1 loop
    if not exists (select 1 from privado.textos_retirados(v_e.id, v_campo)) then
      v_vazios := v_vazios || v_campo;
    end if;
    for v_item in select privado.normalizar(t) as norm, privado.codigo_do_texto(t) as codigo from privado.textos_retirados(v_e.id, v_campo) t loop
      if v_min is null or length(v_item.norm) < v_min then
        v_curtos := v_curtos || v_campo;
      else
        insert into privado.codigo_de_texto (codigo, escondido_id) values (v_item.codigo, v_e.id)
        on conflict (escondido_id, codigo) do nothing;
        perform privado.ajustar_alcance(v_item.codigo, v_item.norm);
        select coalesce(jsonb_agg(jsonb_build_object('conteudo', u.conteudo, 'referencia', u.referencia)), '[]')
          into v_usos from privado.outros_usos_do_texto(v_item.codigo, v_item.norm, v_a.usuario, v_a.casa) u;
        v_outros := v_outros || v_usos;
        v_marcados := v_marcados || v_campo;
      end if;
    end loop;
  end loop;
  update privado.conteudo_escondido e set texto_marcado_em = privado.agora() where e.id = v_e.id;
  if v_outros <> '[]' then
    perform privado.emitir_alerta('texto_retirado_em_outra_conta', 1);
  end if;
  return jsonb_strip_nulls(jsonb_build_object(
    'marcados', (select coalesce(jsonb_agg(distinct c), '[]') from unnest(v_marcados) c),
    'curtos', (select coalesce(jsonb_agg(distinct c), '[]') from unnest(v_curtos) c),
    'vazios', to_jsonb(v_vazios),
    'outros_usos', v_outros,
    'aviso', case
      when v_min is null then 'O tamanho mínimo não está preenchido neste servidor: nenhum código nasceu.'
      when cardinality(v_marcados) = 0 then 'Nenhum código nasceu: a retirada vale como antes.'
      when cardinality(v_curtos) > 0 then 'Campo curto não gera código.'
    end));
end $$;

-- Quem da equipe pode agir sobre uma retirada: sem relação com as denúncias dela, e sem ser quem publicou.
create function privado.exigir_equipe_do_texto(p_escondido uuid, p_operador uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_o uuid;
  v_a record;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  select * into v_a from privado.autor_do_escondido(p_escondido);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador)
     or v_a.usuario = p_operador
     or exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = v_a.casa and m.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  for v_o in select d.ocorrencia_id from privado.denuncia_detalhe d where d.escondido_id = p_escondido loop
    perform privado.exigir_equipe_sem_relacao(p_operador, v_o);
  end loop;
end $$;

create function privado.operacao_marcar_texto(retirada uuid, campos text[], operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_e privado.conteudo_escondido%rowtype;
begin
  select * into v_e from privado.conteudo_escondido e where e.id = operacao_marcar_texto.retirada;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'retirada');
  end if;
  perform privado.exigir_equipe_do_texto(v_e.id, operacao_marcar_texto.operador_id);
  perform privado.travar_conteudo(v_e.conteudo, v_e.referencia);
  return privado.marcar_codigo_de_texto(v_e.id, coalesce(operacao_marcar_texto.campos, '{}'));
end $$;
comment on function privado.operacao_marcar_texto(uuid, text[], uuid) is
  'A equipe diz quais campos de um texto retirado não podem ser escritos de novo. Lista vazia: olhou e não marcou nenhum.';

create function privado.textos_para_marcar()
returns table (retirada uuid, conteudo text, campos text[], retirada_em timestamptz)
language sql stable security definer set search_path to '' as $$
  select e.id, e.conteudo, c.campos, coalesce(e.decidido_em, e.escondido_em)
    from privado.conteudo_escondido e
    cross join lateral (select array_agg(f order by f) as campos from unnest(privado.campos_do_texto(e.conteudo)) f
                         where exists (select 1 from privado.textos_retirados(e.id, f))) c
   where e.texto_marcado_em is null and e.devolvido_em is null and c.campos is not null
     and (e.decisao = 'retirar' or privado.conteudo_separado(e.id))
   order by 4
$$;

-- A revisão pedida por e-mail: a pessoa manda o texto, e a equipe lê aqui com que retirada ele casa. Nada do texto é guardado.
create function privado.operacao_revisar_texto(texto text, operador_id uuid, liberar boolean default false)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_codigo text := privado.codigo_do_texto(operacao_revisar_texto.texto);
  v_ids    uuid[];
  v_casos  jsonb;
  v_k      record;
begin
  perform privado.operacao_exigir_operador(operacao_revisar_texto.operador_id, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = operacao_revisar_texto.operador_id) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if v_codigo is null then
    perform public.erro(422, 'campo_obrigatorio', 'texto');
  end if;
  -- O conjunto é travado antes de conferido: libera-se o que foi conferido, e o código marcado depois fica.
  perform privado.travar_codigos(array[v_codigo]);
  v_ids := array(select k.id from privado.codigo_de_texto k where k.codigo = v_codigo for update);
  for v_k in select distinct k.escondido_id from privado.codigo_de_texto k where k.id = any (v_ids) and k.escondido_id is not null loop
    perform privado.exigir_equipe_do_texto(v_k.escondido_id, operacao_revisar_texto.operador_id);
  end loop;
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('retirada', k.escondido_id, 'conteudo', e.conteudo, 'so_de_quem_publicou', k.so_do_autor,
           'criado_em', k.criado_em)) order by k.criado_em), '[]')
    into v_casos
    from privado.codigo_de_texto k left join privado.conteudo_escondido e on e.id = k.escondido_id
   where k.id = any (v_ids);
  if operacao_revisar_texto.liberar then
    insert into privado.liberacao_de_texto (escondido_id, liberado_por)
    select k.escondido_id, operacao_revisar_texto.operador_id from privado.codigo_de_texto k where k.id = any (v_ids);
    delete from privado.codigo_de_texto k where k.id = any (v_ids);
  end if;
  return jsonb_build_object('casou', v_casos <> '[]', 'codigos', v_casos, 'liberado', coalesce(operacao_revisar_texto.liberar, false) and v_casos <> '[]');
end $$;

-- ── 4. O código acompanha o caso ──────────────────────────────────────────────

create function privado.acompanhar_codigo_de_texto()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if tg_op = 'DELETE' then
    if old.decisao = 'retirar' and old.devolvido_em is null then
      -- Da retirada fica o código geral, só com o mês. O que valia só para quem publicou sai com o caso.
      delete from privado.codigo_de_texto k where k.escondido_id = old.id and k.so_do_autor;
      update privado.codigo_de_texto k set criado_em = date_trunc('month', k.criado_em, 'America/Sao_Paulo'), escondido_id = null
       where k.escondido_id = old.id;
    else
      delete from privado.codigo_de_texto k where k.escondido_id = old.id;
    end if;
    return old;
  end if;
  if new.devolvido_em is not null or old.decisao = 'retirar' and new.decisao is distinct from 'retirar' then
    delete from privado.codigo_de_texto k where k.escondido_id = new.id;
  end if;
  -- A regra do alcance se aplica de novo quando outro uso é decidido: devolvido, ou retirado depois de já ter código.
  if new.devolvido_em is not null and old.devolvido_em is null then
    perform privado.ajustar_codigos_do_devolvido(new.conteudo, new.referencia);
  elsif new.decisao = 'retirar' and old.decisao is distinct from 'retirar' then
    perform privado.ajustar_codigos_do_caso(new.id);
  end if;
  return null;
end $$;
create trigger conteudo_escondido_solta_codigo_de_texto before delete on privado.conteudo_escondido
  for each row execute function privado.acompanhar_codigo_de_texto();
create trigger conteudo_escondido_decide_codigo_de_texto after update of decisao, devolvido_em on privado.conteudo_escondido
  for each row when ((old.decisao, old.devolvido_em) is distinct from (new.decisao, new.devolvido_em))
  execute function privado.acompanhar_codigo_de_texto();

-- ── 5. A condição, o aviso de revisão e a parte de texto ──────────────────────

-- As duas partes e os dois limites. Sem um deles, a condição deixa de estar cumprida.
create or replace function privado.cumprir_condicao_do_reenvio()
returns void language plpgsql security definer set search_path to '' as $$
begin
  if (select count(*) from privado.reenvio_confirmacao) = 2 and exists (select 1 from privado.reenvio_limite l where l.texto_minimo is not null) then
    update privado.denuncia_urgente_condicao c set cumprida_em = privado.agora() where c.codigo = 'reenvio' and c.cumprida_em is null;
  else
    update privado.denuncia_urgente_condicao c set cumprida_em = null where c.codigo = 'reenvio' and c.cumprida_em is not null;
  end if;
end $$;
drop trigger reenvio_limite_com_valor on privado.reenvio_limite;
create trigger reenvio_limite_com_valor after insert or update on privado.reenvio_limite
  for each statement execute function privado.reenvio_ganhou_limite();

create or replace function privado.vigiar_reenvio()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora  timestamptz := privado.agora();
  v_avisos int := 0;
  v_n      int;
begin
  -- Passado o teto, o conteúdo sem código não segura mais ninguém: uma pessoa confere.
  if privado.reenvio_ligado() then
    select count(*) into v_n from privado.conteudo_escondido e
     where e.conteudo = 'foto_perfil' and e.devolvido_em is null and (e.decisao = 'retirar' or privado.conteudo_separado(e.id))
       and (e.codigo_falhou or (e.codigo_em is null and e.escondido_em <= v_agora - privado.teto_do_codigo()));
    if v_n > 0 and privado.emitir_alerta('reenvio_sem_codigo', v_n) then
      v_avisos := v_avisos + 1;
    end if;
  end if;
  -- Passadas 72 horas, o arquivo não pode mais existir, tenha a rotina pedido o apagamento ou não.
  select count(*) into v_n from privado.midia m
   where m.motivo_codigo = 'conteudo_retirado' and m.estado in ('recusada', 'expurgada') and not m.guardada_pelo_caso
     and m.recusada_em <= v_agora - interval '72 hours' and not privado.foto_presa_a_caso(m.id)
     and (m.estado = 'recusada' or exists (select 1 from storage.objects o where o.bucket_id = 'midia-perfil'
                                              and o.name in (m.storage_path, replace(m.storage_path, '.jpg', '_thumb.jpg'))));
  if v_n > 0 and privado.emitir_alerta('foto_barrada_sem_apagar', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  -- Antes de fazer um ano, e o aviso uma vez por dia até alguém rever.
  select (select count(*) from privado.codigo_de_reenvio c where coalesce(c.revisto_em, c.criado_em) <= v_agora - interval '11 months')
       + (select count(*) from privado.codigo_de_texto k where coalesce(k.revisto_em, k.criado_em) <= v_agora - interval '11 months')
    into v_n;
  if v_n > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'codigos_de_reenvio_para_rever' and a.ultimo_em > v_agora - interval '24 hours')
     and privado.emitir_alerta('codigos_de_reenvio_para_rever', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  return v_avisos;
end $$;

-- ── 6. O filtro comum passa a comparar ────────────────────────────────────────

-- O motivo de cancelamento diz quando, onde e quanto. Data, hora, CEP e valor saem antes do filtro de contato, cada um só na forma
-- que tem de verdade, para um telefone não passar por eles. A chave Pix aleatória não se mascara.
create function privado.motivo_sem_contato(p_motivo text)
returns boolean language sql immutable security definer set search_path to '' as $$
  select privado.texto_sem_contato_ou_pix(
    regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(p_motivo,
      '\y(0?[1-9]|[12]\d|3[01])/(0?[1-9]|1[0-2])/((19|20)\d{2}|\d{2})\y', ' ', 'g'),
      '\y(0?[1-9]|[12]\d|3[01])[-.](0?[1-9]|1[0-2])[-.](19|20)\d{2}\y', ' ', 'g'),
      '\y(19|20)\d{2}[-/.](0?[1-9]|1[0-2])[-/.](0?[1-9]|[12]\d|3[01])\y', ' ', 'g'),
      '(CEP\s*:?\s*\d{5}-?\d{3}|\y\d{5}-\d{3})\y', ' ', 'gi'),
      'R\$\s*(\d{1,3}(\.\d{3})+|\d{1,4})(,\d{1,2})?(?!\d)', ' ', 'gi'),
      '\y(\d{1,3}(\.\d{3})+|\d{1,4})(,\d{1,2})?\s*reais\y', ' ', 'gi'),
      '\y([01]?\d|2[0-3])(:[0-5]\d|h([0-5]\d)?)\y', ' ', 'gi'))
$$;

drop function privado.exigir_texto_aceitavel(jsonb);
-- Os três motivos saem do mesmo ponto: a recusa não distingue qual foi.
create function privado.exigir_texto_aceitavel(campos jsonb, p_casa uuid default null, p_antigos text[] default '{}')
returns void language plpgsql security definer set search_path to '' as $$
declare
  k text;
  v text;
begin
  for k in select jsonb_object_keys(campos) loop
    v := campos->>k;
    if not privado.texto_aceitavel(v) or privado.contem_contato_ou_link(v)
       or (k = 'evento.nome' or regexp_replace(k, '^.*\.', '') in ('responsavel_local', 'traje', 'observacoes', 'descricao_pacote', 'inclui', 'recado'))
          and v <> all (p_antigos) and privado.texto_retirado(v, p_casa) then
      perform public.erro(422, 'campo_invalido', k);
    end if;
  end loop;
end $$;
comment on function privado.exigir_texto_aceitavel(jsonb, uuid, text[]) is
  'Recusa com 422 campo_invalido o primeiro campo cujo texto contenha termo bloqueado (diretriz 1.2), dados de contato/links (RN10, decisão J5) ou que não possa ser escrito de novo. A chave do jsonb é o nome que vai em details.';
revoke all on function privado.exigir_texto_aceitavel(jsonb, uuid, text[]) from public, anon, authenticated;
grant execute on function privado.exigir_texto_aceitavel(jsonb, uuid, text[]) to service_role;

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select * from (values
      ('privado.validar_nova_vaga(text, integer, uuid, boolean, uuid, timestamptz, timestamptz, text, jsonb, bigint, integer, boolean, boolean, boolean, text, public.modo_preenchimento, uuid, text, boolean, text, integer, text)'::regprocedure,
$a$    v_pre || 'regiao_administrativa', v_regiao));$a$,
$b$    v_pre || 'regiao_administrativa', v_regiao), p_estabelecimento_id);$b$),
      ('public.publicar_escala(uuid, jsonb, jsonb, uuid)'::regprocedure,
$a$jsonb_build_object('evento.nome', v_nome));$a$,
$b$jsonb_build_object('evento.nome', v_nome), publicar_escala.estabelecimento_id);$b$),
      ('public.chamar_profissional(uuid, uuid, uuid, uuid, uuid, timestamptz, timestamptz, text, text, jsonb, bigint, boolean, boolean, boolean, text, text, boolean, integer)'::regprocedure,
$a$'responsavel_local', btrim(chamar_profissional.responsavel_local)));$a$,
$b$'responsavel_local', btrim(chamar_profissional.responsavel_local)), v_estab);$b$),
      ('public.chamar_profissional(uuid, uuid, uuid, uuid, uuid, timestamptz, timestamptz, text, text, jsonb, bigint, boolean, boolean, boolean, text, text, boolean, integer)'::regprocedure,
$a$jsonb_build_object('recado', v_recado));$a$,
$b$jsonb_build_object('recado', v_recado), v_estab);$b$),
      -- Os serviços são apagados e gravados de novo: o que já estava lá passa.
      ('public.definir_servicos(jsonb)'::regprocedure,
$a$v_vistos uuid[] := '{}'::uuid[];$a$,
$b$v_vistos uuid[] := '{}'::uuid[]; v_antigos text[];$b$),
      ('public.definir_servicos(jsonb)'::regprocedure,
$a$ delete from public.profissional_servico where profissional_id = v_prof.id;$a$,
$b$ select coalesce(array_agg(t.x), '{}') into v_antigos from public.profissional_servico s
   cross join lateral (values (s.descricao_pacote), (s.inclui)) t (x) where s.profissional_id = v_prof.id and t.x is not null;
 delete from public.profissional_servico where profissional_id = v_prof.id;$b$),
      ('public.definir_servicos(jsonb)'::regprocedure,
$a$'inclui',v_item->>'inclui'));$a$,
$b$'inclui',v_item->>'inclui'), null, v_antigos);$b$),
      ('public.atualizar_apresentacao_profissional(jsonb)'::regprocedure,
$a$not (privado.texto_aceitavel(v_txt) and privado.texto_sem_contato_ou_pix(v_txt)) then$a$,
$b$not (privado.texto_aceitavel(v_txt) and privado.texto_sem_contato_ou_pix(v_txt)
       and not (v_txt is distinct from to_jsonb(v_prof) ->> v_campo and privado.texto_retirado(v_txt))) then$b$),
      ('public.atualizar_apresentacao_profissional(jsonb)'::regprocedure,
$a$where not (privado.texto_aceitavel(c) and privado.texto_sem_contato_ou_pix(c))) then$a$,
$b$where not (privado.texto_aceitavel(c) and privado.texto_sem_contato_ou_pix(c)
        and not (c <> all (coalesce(v_prof.cursos, '{}')) and privado.texto_retirado(c)))) then$b$),
      -- Depois do reenvio do mesmo cancelamento, que continua respondendo: recusar o motivo nunca prende o turno.
      ('public.cancelar_posicao(uuid, text)'::regprocedure,
$a$  return privado.cancelar_uma_posicao(cancelar_posicao.posicao_id, v_uid, v_motivo, true);$a$,
$b$  if not privado.motivo_sem_contato(v_motivo) or privado.texto_retirado(v_motivo, case when not v_eh_prof then v_estab end) then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  return privado.cancelar_uma_posicao(cancelar_posicao.posicao_id, v_uid, v_motivo, true);$b$),
      ('public.cancelar_vaga(uuid, text)'::regprocedure,
$a$  perform 1 from public.vaga g where g.id = cancelar_vaga.vaga_id for no key update;$a$,
$b$  if not privado.motivo_sem_contato(v_motivo) or privado.texto_retirado(v_motivo, v.estabelecimento_id) then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  perform 1 from public.vaga g where g.id = cancelar_vaga.vaga_id for no key update;$b$)
    ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

-- A decisão recebe os campos marcados: a marcação acontece na mesma transação e aparece na conferência antes de confirmar.
do $decidir$
declare
  v_antes text := pg_get_functiondef('privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text)'::regprocedure);
  v_texto text := coalesce(obj_description('privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text)'::regprocedure, 'pg_proc'), '');
  v_alvo  record;
begin
  for v_alvo in
    select * from (values
      (1, $a$regra text DEFAULT NULL::text)$a$, $b$regra text DEFAULT NULL::text, campos text[] DEFAULT NULL::text[])$b$),
      (2, $a$    v_codigo := left(md5((v_r - 'decidida_em')::text), 8);$a$,
          $b$    if v_r ->> 'decisao' = 'retirar' then
      v_r := v_r || coalesce((
        select jsonb_build_object('codigo_de_texto', case
                 when coalesce(cardinality(operacao_decidir_denuncia.campos), 0) > 0 then privado.marcar_codigo_de_texto(e.id, operacao_decidir_denuncia.campos)
                 else jsonb_build_object('aviso', 'Nenhum campo marcado: a retirada vale como antes, e nenhum código nasce.', 'campos', to_jsonb(privado.campos_do_texto(e.conteudo)))
               end)
          from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
         where d.ocorrencia_id = operacao_decidir_denuncia.ocorrencia_id and privado.campos_do_texto(e.conteudo) is not null), '{}');
    end if;
    v_codigo := left(md5((v_r - 'decidida_em')::text), 8);$b$)
    ) t (ordem, trecho, novo) order by ordem
  loop
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception 'operacao_decidir_denuncia: o trecho não está como esperado: %', v_alvo.trecho;
    end if;
    v_antes := replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
  drop function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text);
  execute v_antes;
  execute format('comment on function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text, text[]) is %L',
    v_texto || ' campos, ao retirar um texto: os que não podem ser escritos de novo.');
end $decidir$;
revoke all on function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text, text[]) from public, anon, authenticated;
grant execute on function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text, text[]) to service_role;

revoke all on function privado.codigo_do_texto(text), privado.autor_do_escondido(uuid), privado.texto_retirado(text, uuid), privado.campos_do_texto(text),
  privado.textos_retirados(uuid, text), privado.outros_usos_do_texto(text, text, uuid, uuid), privado.marcar_codigo_de_texto(uuid, text[]),
  privado.mesmo_autor(uuid, uuid, uuid, uuid), privado.textos_no_ar(text, uuid), privado.usos_do_texto(text), privado.travar_codigos(text[]),
  privado.ajustar_alcance(text, text), privado.ajustar_codigos_do_caso(uuid), privado.ajustar_codigos_do_devolvido(text, uuid),
  privado.exigir_equipe_do_texto(uuid, uuid), privado.operacao_marcar_texto(uuid, text[], uuid), privado.textos_para_marcar(), privado.motivo_sem_contato(text),
  privado.operacao_revisar_texto(text, uuid, boolean), privado.acompanhar_codigo_de_texto()
  from public, anon, authenticated, service_role;

select privado.confirmar_reenvio('texto');
