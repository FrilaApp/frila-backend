-- Reenvio: a foto ou o texto que a equipe retirou não entra de novo, por qualquer conta, e a foto nova espera a decisão sobre a anterior.
--
-- Desenho: frila-docs, arquitetura/desenho-denuncia-urgente.md, seções 6 e 7 (Back 5). Pareceres J11 e J13. Cumpre a condição `reenvio`.
--   * O conteúdo escondido ganha um código. Ele só vale depois de a equipe retirar, ou enquanto o caso segue separado. Decisão desfeita ou
--     conteúdo devolvido: o código sai.
--   * Foto: o SHA-256 do arquivo e 64 marcas de claro e escuro, que a Edge Function moderar-midia tira na mesma leitura que já faz de cada foto.
--     Sem serviço novo: a imagem não vai a lugar nenhum. O mesmo arquivo ou uma cópia recomprimida é recusado.
--   * Texto: o SHA-256 do texto sem maiúscula, acento e pontuação. Só de texto com 5 palavras ou mais, e nunca do traje sozinho nem do nome
--     de quem recebe: senão, um "roupa preta" retirado barraria todo mundo.
--   * O código não tem nome, conta, motivo nem protocolo, e não traz a imagem nem o texto. Uma pessoa o revê uma vez por ano.
--   * Barrado por engano: na foto, pedir nova análise leva a uma pessoa da equipe; no texto, a recusa diz para escrever ao suporte.
--   * Enquanto a equipe não decide, a foto nova do mesmo dono fica em análise. Decidido, ela segue sozinha.
--   * Com a chave da denúncia urgente desligada, nada se guarda, nada se recusa e nada espera.
--
-- Volta: privado.mudar_denuncia_urgente(false, '<motivo>'). As fotos que esperavam seguem na hora.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que se guarda ────────────────────────────────────────────────────────

create table privado.codigo_de_reenvio (
  id           uuid primary key default gen_random_uuid(),
  tipo         text not null constraint codigo_de_reenvio_tipo check (tipo in ('foto', 'texto')),
  exato        text not null constraint codigo_de_reenvio_exato check (exato ~ '^[0-9a-f]{64}$'),
  marca        bit(64),
  escondido_id uuid references privado.conteudo_escondido (id) on delete set null,
  criado_em    timestamptz not null default privado.agora(),
  revisto_em   timestamptz,
  constraint codigo_de_reenvio_marca check (marca is null or tipo = 'foto')
);
create index codigo_de_reenvio_por_exato on privado.codigo_de_reenvio (exato);
create index codigo_de_reenvio_por_escondido on privado.codigo_de_reenvio (escondido_id) where escondido_id is not null;
comment on table privado.codigo_de_reenvio is
  'O código que impede o reenvio de conteúdo retirado. Dado pessoal: sem nome, conta, motivo nem protocolo, e nenhum papel lê. Uma pessoa o revê uma vez por ano (privado.operacao_rever_codigos).';
comment on column privado.codigo_de_reenvio.exato is 'SHA-256 do arquivo da foto, ou do texto normalizado. Não permite refazer nenhum dos dois.';
comment on column privado.codigo_de_reenvio.marca is 'Só na foto: 64 marcas de claro e escuro, para reconhecer a cópia recomprimida ou redimensionada. Nula quando a foto quase não tem contraste e a marca não distinguiria nada.';
comment on column privado.codigo_de_reenvio.escondido_id is 'O registro que o criou, só para tirar o código se a decisão se desfizer. Apagado o registro, o código fica sozinho e continua valendo.';

create table privado.foto_barrada (
  midia_id     uuid primary key references privado.midia (id) on delete cascade,
  codigo_id    uuid references privado.codigo_de_reenvio (id) on delete set null,
  barrada_em   timestamptz not null default privado.agora(),
  pedida_em    timestamptz,
  revista_em   timestamptz,
  revista_por  uuid references public.usuario (id) on delete set null,
  liberada     boolean,
  constraint foto_barrada_revista check ((liberada is null) = (revista_em is null))
);
comment on table privado.foto_barrada is
  'Foto recusada por ser igual ou muito parecida com uma retirada. pedida_em: o dono pediu nova análise, e uma pessoa da equipe confere. Sai junto com a foto. Nenhum papel lê.';

alter table privado.conteudo_escondido add column codigo_em timestamptz;
comment on column privado.conteudo_escondido.codigo_em is 'Quando o código de reenvio ficou pronto, ou se viu que não há de que tirá-lo. Nulo: a caminho, ou a chave estava desligada.';

alter table privado.codigo_de_reenvio enable row level security;
alter table privado.foto_barrada enable row level security;
revoke all on privado.codigo_de_reenvio, privado.foto_barrada from public, anon, authenticated, service_role;

-- ── 2. As perguntas ───────────────────────────────────────────────────────────

create function privado.reenvio_ligado()
returns boolean language sql stable security definer set search_path to '' as $$
  select c.ligada from privado.denuncia_urgente_chave c where c.unica
$$;

-- Vale o que a equipe retirou e o caso separado. O código cujo registro já saiu veio de uma retirada.
create function privado.codigo_vale(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select p_escondido is null
         or exists (select 1 from privado.conteudo_escondido e
                     where e.id = p_escondido and e.devolvido_em is null and (e.decisao = 'retirar' or privado.conteudo_separado(e.id)))
$$;

create function privado.codigo_do_texto(p_texto text)
returns text language sql immutable set search_path to '' as $$
  select case when cardinality(string_to_array(n.t, ' ')) >= 5 then encode(sha256(convert_to(n.t, 'UTF8')), 'hex') end
    from (select privado.normalizar(p_texto) as t) n
$$;
comment on function privado.codigo_do_texto(text) is 'O código de um texto, sem maiúscula, acento nem pontuação. Nulo com menos de 5 palavras: curto demais para dizer que é o mesmo texto.';

create function privado.texto_retirado(p_texto text)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.reenvio_ligado()
         and exists (select 1 from privado.codigo_de_reenvio c
                      where c.tipo = 'texto' and c.exato = privado.codigo_do_texto(p_texto) and privado.codigo_vale(c.escondido_id))
$$;

-- A foto nova de quem tem outra à espera da decisão, ou retirada e ainda sem código, não entra no ar.
create function privado.foto_espera_decisao(p_midia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.reenvio_ligado()
         and exists (select 1
                       from privado.midia n
                       join privado.midia x on x.dono_tipo = n.dono_tipo and x.id <> n.id
                        and coalesce(x.estabelecimento_id, x.dono_usuario_id) = coalesce(n.estabelecimento_id, n.dono_usuario_id)
                       join privado.conteudo_escondido e on e.conteudo = 'foto_perfil' and e.referencia = x.id and e.devolvido_em is null
                      where n.id = p_midia and (e.decisao is null or (e.decisao = 'retirar' and e.codigo_em is null)))
$$;

-- ── 3. O código nasce com o esconder ──────────────────────────────────────────

create function privado.tirar_codigo(p_escondido uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_e     privado.conteudo_escondido%rowtype;
  v_vaga  privado.texto_da_vaga_ocultado%rowtype;
begin
  select * into v_e from privado.conteudo_escondido e where e.id = p_escondido;
  if v_e.id is null or v_e.devolvido_em is not null or v_e.codigo_em is not null then
    return;
  end if;
  -- A foto está no Storage: quem a lê é a Edge Function.
  if v_e.conteudo = 'foto_perfil' then
    perform pgmq.send('moderacao_midia', jsonb_build_object('midia_id', v_e.referencia, 'marcar', true));
    return;
  end if;

  if v_e.conteudo = 'texto_vaga' then
    select * into v_vaga from privado.texto_da_vaga_ocultado t where t.vaga_id = v_e.referencia;
  end if;
  insert into privado.codigo_de_reenvio (tipo, exato, escondido_id)
  select distinct 'texto', privado.codigo_do_texto(x.t), v_e.id
    from (values (v_e.original ->> 'apresentacao'), (v_e.original ->> 'onde_trabalhei'), (v_e.original ->> 'evento_nome'), (v_e.original ->> 'recado'), (v_e.original ->> 'motivo'),
                 ((select string_agg(c.x, ' ' order by c.n) from jsonb_array_elements_text(v_e.original -> 'cursos') with ordinality c (x, n))),
                 (v_vaga.observacoes), (concat_ws(' ', v_vaga.traje, v_vaga.observacoes))
          union all
          select s.v ->> k from jsonb_each(v_e.original -> 'servicos') s (f, v), unnest(array['descricao_pacote', 'inclui']) k) x (t)
   where privado.codigo_do_texto(x.t) is not null;
  update privado.conteudo_escondido e set codigo_em = privado.agora() where e.id = v_e.id;
end $$;
comment on function privado.tirar_codigo(uuid) is
  'Tira o código de reenvio de um conteúdo escondido: o texto na hora, a foto por um pedido à Edge Function moderar-midia. Repetir não muda nada.';

-- A Edge Function devolve o que leu. Sem arquivo para ler, `p_exato` vem nulo, e o registro deixa de esperar.
create function privado.guardar_codigo_da_foto(p_midia uuid, p_exato text, p_marca text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  -- O conteúdo primeiro, o registro depois.
  perform privado.travar_conteudo('foto_perfil', p_midia);
  with aberto as (
    update privado.conteudo_escondido e set codigo_em = privado.agora()
     where e.conteudo = 'foto_perfil' and e.referencia = p_midia and e.devolvido_em is null and e.codigo_em is null and privado.reenvio_ligado()
    returning e.id
  )
  insert into privado.codigo_de_reenvio (tipo, exato, marca, escondido_id)
  select 'foto', p_exato, ('x' || p_marca)::bit(64), a.id from aberto a where p_exato is not null;
end $$;
comment on function privado.guardar_codigo_da_foto(uuid, text, text) is
  'Guarda o código da foto escondida: o SHA-256 do arquivo e, se houver, as 64 marcas em hexadecimal. Só o service_role executa.';

create function privado.confirmar_codigo_das_fotos()
returns void language sql security definer set search_path to '' as $$
  update privado.denuncia_urgente_condicao c set cumprida_em = privado.agora() where c.codigo = 'reenvio' and c.cumprida_em is null
$$;
comment on function privado.confirmar_codigo_das_fotos() is
  'Cumpre a condição `reenvio` da denúncia urgente. A Edge Function moderar-midia desta versão a chama ao rodar. Voltou a publicar uma versão anterior dela? Desligue a chave antes.';

-- ── 4. A foto que chega ───────────────────────────────────────────────────────

-- 4 marcas de diferença em 64: cabe a cópia recomprimida ou redimensionada, e fotos diferentes ficam muito acima disso.
create function privado.foto_ja_retirada(p_midia uuid, p_exatos text[], p_marca text)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_codigo privado.codigo_de_reenvio%rowtype;
begin
  if not privado.reenvio_ligado() or exists (select 1 from privado.foto_barrada b where b.midia_id = p_midia and b.liberada) then
    return false;
  end if;
  select c.* into v_codigo
    from privado.codigo_de_reenvio c
   where c.tipo = 'foto' and privado.codigo_vale(c.escondido_id)
     and (c.exato = any (p_exatos) or bit_count(c.marca # ('x' || p_marca)::bit(64)) <= 4)
   order by (c.exato = any (p_exatos)) desc, privado.conteudo_separado(c.escondido_id) desc, c.criado_em
   limit 1;
  if not found then
    return false;
  end if;
  insert into privado.foto_barrada as b (midia_id, codigo_id) values (p_midia, v_codigo.id)
  on conflict on constraint foto_barrada_pkey do update set codigo_id = excluded.codigo_id;
  -- O caso com roteiro próprio voltou a aparecer: a equipe sabe na hora.
  perform privado.avisar_caso_separado(d.ocorrencia_id)
     from privado.denuncia_detalhe d where d.escondido_id = v_codigo.escondido_id and d.separada_em is not null order by d.separada_em limit 1;
  return true;
end $$;
comment on function privado.foto_ja_retirada(uuid, text[], text) is
  'Se a foto que chegou é igual ou muito parecida com uma retirada, e anota em privado.foto_barrada. Falso com a chave desligada e na foto que uma pessoa da equipe já liberou. Só o service_role executa.';

-- Fica em_analise, com o veredito guardado. Decidido o caso, soltar_fotos_que_esperam a devolve à fila.
create function privado.segurar_foto_nova()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  return case when privado.foto_espera_decisao(new.id) then null else new end;
end $$;
create trigger midia_segura_foto_nova before update of estado on privado.midia
  for each row when (old.estado = 'em_analise' and new.estado = 'aprovada') execute function privado.segurar_foto_nova();

-- Devolve à fila as fotos em análise que ninguém mais segura. Sem p_midia, todas; com ela, só as do mesmo dono.
create function privado.soltar_fotos_que_esperam(p_midia uuid default null)
returns void language sql security definer set search_path to '' as $$
  select pgmq.send('moderacao_midia', jsonb_build_object('midia_id', n.id, 'reanalise', n.nova_analise_pedida_em is not null))
    from privado.midia n
    left join privado.midia x on x.id = p_midia
   where n.estado = 'em_analise' and n.tipo = 'foto_perfil'
     and (p_midia is null or (n.dono_tipo = x.dono_tipo and n.id <> x.id and coalesce(n.estabelecimento_id, n.dono_usuario_id) = coalesce(x.estabelecimento_id, x.dono_usuario_id)))
     and not privado.foto_espera_decisao(n.id)
     and not (privado.reenvio_ligado() and exists (select 1 from privado.foto_barrada b where b.midia_id = n.id and b.pedida_em is not null and b.liberada is null))
     and not exists (select 1 from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = n.id::text)
$$;

-- ── 5. O texto que chega ──────────────────────────────────────────────────────

-- O mesmo 422 de sempre, no mesmo campo. A dica diz o que fazer, e não diz por que o texto está na lista.
create function privado.recusar_texto_retirado(p_campo text)
returns void language plpgsql set search_path to '' as $$
begin
  raise sqlstate 'PGRST' using
    message = json_build_object('code', 'campo_invalido', 'message', 'campo_invalido', 'details', p_campo,
                                'hint', 'Este texto não pode ser publicado. Se você acha que é um engano, escreva para suporte@frilabr.com, e uma pessoa da equipe confere.')::text,
    detail  = json_build_object('status', 422, 'headers', json_build_object())::text;
end $$;

-- Na tabela, para alcançar todo caminho que publica, inclusive os que ainda não existem. Cada argumento é um campo; `a+b` são dois juntos.
create function privado.conferir_texto_retirado()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_novo  jsonb := to_jsonb(new);
  v_velho jsonb := case when tg_op = 'UPDATE' then to_jsonb(old) else '{}'::jsonb end;
  v_arg   text;
  v_texto text;
begin
  if not privado.reenvio_ligado() then
    return new;
  end if;
  foreach v_arg in array tg_argv loop
    select string_agg(case jsonb_typeof(v_novo -> k) when 'array' then (select string_agg(x, ' ') from jsonb_array_elements_text(v_novo -> k) x) else v_novo ->> k end, ' ' order by n)
      into v_texto
      from unnest(string_to_array(v_arg, '+')) with ordinality c (k, n)
    having bool_or(v_novo -> k is distinct from v_velho -> k);
    if privado.texto_retirado(v_texto) then
      perform privado.recusar_texto_retirado(split_part(v_arg, '+', -1));
    end if;
  end loop;
  return new;
end $$;
create trigger vaga_texto_retirado before insert or update of traje, observacoes on public.vaga
  for each row execute function privado.conferir_texto_retirado('observacoes', 'traje+observacoes');
create trigger evento_texto_retirado before insert or update of nome on public.evento
  for each row execute function privado.conferir_texto_retirado('nome');
create trigger chamada_texto_retirado before insert or update of recado on public.chamada
  for each row execute function privado.conferir_texto_retirado('recado');
create trigger profissional_texto_retirado before insert or update of apresentacao, onde_trabalhei, cursos on public.profissional
  for each row execute function privado.conferir_texto_retirado('apresentacao', 'onde_trabalhei', 'cursos');
create trigger servico_texto_retirado before insert or update of descricao_pacote, inclui on public.profissional_servico
  for each row execute function privado.conferir_texto_retirado('descricao_pacote', 'inclui');
create trigger cancelamento_texto_retirado before insert on public.ocorrencia
  for each row when (new.tipo = 'cancelamento') execute function privado.conferir_texto_retirado('motivo');

-- ── 6. A decisão muda, o código muda ──────────────────────────────────────────

create function privado.acompanhar_escondido()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if tg_op = 'INSERT' then
    if privado.reenvio_ligado() then
      perform privado.tirar_codigo(new.id);
    end if;
    return null;
  end if;
  if (new.devolvido_em is not null and old.devolvido_em is null) or (old.decisao = 'retirar' and new.decisao is distinct from 'retirar') then
    delete from privado.codigo_de_reenvio c where c.escondido_id = new.id;
  end if;
  if new.conteudo = 'foto_perfil' then
    perform privado.soltar_fotos_que_esperam(new.referencia);
  end if;
  return null;
end $$;
create trigger conteudo_escondido_ganha_codigo after insert on privado.conteudo_escondido
  for each row execute function privado.acompanhar_escondido();
create trigger conteudo_escondido_acompanha_decisao after update of decisao, devolvido_em, codigo_em on privado.conteudo_escondido
  for each row when ((old.decisao, old.devolvido_em, old.codigo_em) is distinct from (new.decisao, new.devolvido_em, new.codigo_em))
  execute function privado.acompanhar_escondido();

-- ── 7. As pessoas da equipe ───────────────────────────────────────────────────

create function privado.exigir_equipe(p_operador uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
end $$;

create function privado.exigir_motivo_da_equipe(p_motivo text)
returns text language plpgsql set search_path to '' as $$
declare
  v_motivo text := btrim(p_motivo);
begin
  if v_motivo is null or v_motivo = '' then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  return v_motivo;
end $$;

create function privado.operacao_rever_foto_barrada(midia_id uuid, liberar boolean, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := operacao_rever_foto_barrada.midia_id;
  v_op     uuid := operacao_rever_foto_barrada.operador_id;
  v_libera boolean := operacao_rever_foto_barrada.liberar;
  v_motivo text := privado.exigir_motivo_da_equipe(operacao_rever_foto_barrada.motivo);
  v_agora  timestamptz := privado.agora();
  v_m      privado.midia%rowtype;
  v_b      privado.foto_barrada%rowtype;
begin
  if v_libera is null then
    perform public.erro(422, 'campo_obrigatorio', 'liberar');
  end if;
  perform privado.exigir_equipe(v_op);
  select * into v_m from privado.midia m where m.id = v_id for no key update;
  select * into v_b from privado.foto_barrada b where b.midia_id = v_id for no key update;
  if v_b.midia_id is null then
    perform public.erro(404, 'nao_encontrado', 'midia_id');
  end if;
  if v_m.dono_usuario_id = v_op or exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = v_m.estabelecimento_id and x.usuario_id = v_op) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if v_b.liberada is not null then
    return jsonb_build_object('midia_id', v_id, 'liberada', v_b.liberada, 'mudou', false);
  end if;
  if v_b.pedida_em is null or v_m.estado <> 'em_analise' then
    perform public.erro(409, 'sem_revisao_pedida', 'midia_id');
  end if;

  update privado.foto_barrada b set liberada = v_libera, revista_em = v_agora, revista_por = v_op where b.midia_id = v_id;
  if v_libera then
    -- Segue pela análise de sempre, como qualquer nova análise pedida.
    perform pgmq.send('moderacao_midia', jsonb_build_object('midia_id', v_id, 'reanalise', true));
  else
    update privado.midia m set estado = 'recusada', motivo_recusa = 'foto_inadequada', motivo_codigo = 'conteudo_retirado', atualizado_em = v_agora where m.id = v_id;
  end if;
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', v_op, case when v_libera then 'Foto barrada e liberada, mídia ' else 'Foto barrada e recusada, mídia ' end || v_id || ': ' || v_motivo, v_agora, v_agora, 'Registro interno da Equipe Frila.');
  return jsonb_build_object('midia_id', v_id, 'liberada', v_libera, 'mudou', true);
end $$;
comment on function privado.operacao_rever_foto_barrada(uuid, boolean, text, uuid) is
  'Uma pessoa da equipe confere a foto barrada por parecer com uma retirada, depois que o dono pediu nova análise. Liberar: a foto segue pela análise automática de sempre, e o código continua valendo para as outras. Recusar: é a última palavra nesta foto. Exige motivo, e que quem confere não seja o dono. Repetir não muda nada.';

create function privado.operacao_rever_codigos(codigos uuid[], manter boolean, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_op     uuid := operacao_rever_codigos.operador_id;
  v_manter boolean := operacao_rever_codigos.manter;
  v_motivo text := privado.exigir_motivo_da_equipe(operacao_rever_codigos.motivo);
  v_agora  timestamptz := privado.agora();
  v_total  int;
begin
  if v_manter is null then
    perform public.erro(422, 'campo_obrigatorio', 'manter');
  end if;
  perform privado.exigir_equipe(v_op);
  if v_manter then
    update privado.codigo_de_reenvio c set revisto_em = v_agora where c.id = any (operacao_rever_codigos.codigos);
  else
    delete from privado.codigo_de_reenvio c where c.id = any (operacao_rever_codigos.codigos);
  end if;
  get diagnostics v_total = row_count;
  if v_total = 0 then
    perform public.erro(404, 'nao_encontrado', 'codigos');
  end if;
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', v_op, case when v_manter then 'Códigos de reenvio mantidos (' else 'Códigos de reenvio apagados (' end || v_total || '): ' || v_motivo, v_agora, v_agora, 'Registro interno da Equipe Frila.');
  return jsonb_build_object('mantidos', case when v_manter then v_total else 0 end, 'apagados', case when v_manter then 0 else v_total end);
end $$;
comment on function privado.operacao_rever_codigos(uuid[], boolean, text, uuid) is
  'A revisão anual do código que impede o reenvio, e a saída do código criado por engano. manter: continua necessário por mais um ano. Falso: apaga, e aquele conteúdo volta a poder entrar.';

create function privado.vigiar_reenvio()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora  timestamptz := privado.agora();
  v_avisos int := 0;
  v_n      int;
begin
  -- Retirada há mais de uma hora e sem código: a mesma foto entraria de novo.
  select count(*) into v_n from privado.conteudo_escondido e
   where e.decisao = 'retirar' and e.devolvido_em is null and e.codigo_em is null and e.decidido_em < v_agora - interval '1 hour';
  if privado.reenvio_ligado() and v_n > 0 and privado.emitir_alerta('reenvio_sem_codigo', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  select count(*) into v_n from privado.foto_barrada b join privado.midia m on m.id = b.midia_id where b.pedida_em is not null and b.liberada is null and m.estado = 'em_analise';
  if v_n > 0 and privado.emitir_alerta('fotos_para_rever', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  -- Uma vez por ano, e o aviso uma vez por dia até alguém rever.
  select count(*) into v_n from privado.codigo_de_reenvio c where coalesce(c.revisto_em, c.criado_em) <= v_agora - interval '1 year';
  if v_n > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'codigos_de_reenvio_para_rever' and a.ultimo_em > v_agora - interval '24 hours')
     and privado.emitir_alerta('codigos_de_reenvio_para_rever', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  return v_avisos;
end $$;

-- ── 8. As funções que mudam numa linha ────────────────────────────────────────

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select *
      from (values
        -- Ligar tira o código do que já está escondido. Desligar solta as fotos que esperavam.
        ('privado.mudar_denuncia_urgente(boolean,text)'::regprocedure, E'  return p_ligar;\n',
$b$  if p_ligar then
    perform privado.tirar_codigo(e.id) from privado.conteudo_escondido e where e.devolvido_em is null and e.codigo_em is null;
  else
    perform privado.soltar_fotos_que_esperam();
  end if;
  return p_ligar;
$b$),
        -- A foto barrada por reenvio vai a uma pessoa, e não de novo à mesma comparação.
        ('public.pedir_nova_analise_midia(uuid)'::regprocedure, E'  perform pgmq.send(''moderacao_midia'', jsonb_build_object(''midia_id'', v_m.id, ''reanalise'', true));\n',
$b$  if privado.reenvio_ligado() then
    update privado.foto_barrada b set pedida_em = privado.agora() where b.midia_id = v_m.id and b.liberada is null;
    if found then
      perform privado.emitir_alerta('fotos_para_rever', 1);
      return privado.midia_em_json(v_m);
    end if;
  end if;
  perform pgmq.send('moderacao_midia', jsonb_build_object('midia_id', v_m.id, 'reanalise', true));
$b$),
        -- O caminho do campo é o de quem chama. Relato não é publicado, e fica de fora.
        ('privado.exigir_texto_aceitavel(jsonb)'::regprocedure, E'    if privado.contem_contato_ou_link(v) then\n',
$b$    if k !~ '(relato|traje|responsavel_local)$' and privado.texto_retirado(v) then
      perform privado.recusar_texto_retirado(k);
    end if;
    if privado.contem_contato_ou_link(v) then
$b$),
        -- O arquivo da foto escondida só se apaga depois de lido.
        ('privado.validar_expurgo_midia_perfil(uuid,text,jsonb)'::regprocedure, E'  if p_caminhos is not null and jsonb_typeof(p_caminhos) = ''array''',
$b$  if privado.reenvio_ligado()
     and exists (select 1 from privado.conteudo_escondido e where e.conteudo = 'foto_perfil' and e.referencia = p_id and e.devolvido_em is null and e.codigo_em is null) then
    return false;
  end if;

  if p_caminhos is not null and jsonb_typeof(p_caminhos) = 'array'$b$),
        ('privado.verificar_saude()'::regprocedure, E'  v_alertas := v_alertas + privado.avisar_decisao_perto_do_prazo();\n',
         E'  v_alertas := v_alertas + privado.avisar_decisao_perto_do_prazo();\n  v_alertas := v_alertas + privado.vigiar_reenvio();\n')
      ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if (length(v_antes) - length(replace(v_antes, v_alvo.trecho, ''))) <> length(v_alvo.trecho) then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

-- ── 9. Quem executa ───────────────────────────────────────────────────────────

revoke execute on function privado.reenvio_ligado(), privado.codigo_vale(uuid), privado.codigo_do_texto(text), privado.texto_retirado(text), privado.foto_espera_decisao(uuid),
  privado.tirar_codigo(uuid), privado.guardar_codigo_da_foto(uuid, text, text), privado.confirmar_codigo_das_fotos(), privado.foto_ja_retirada(uuid, text[], text),
  privado.segurar_foto_nova(), privado.soltar_fotos_que_esperam(uuid), privado.recusar_texto_retirado(text), privado.conferir_texto_retirado(), privado.acompanhar_escondido(),
  privado.exigir_equipe(uuid), privado.exigir_motivo_da_equipe(text), privado.operacao_rever_foto_barrada(uuid, boolean, text, uuid),
  privado.operacao_rever_codigos(uuid[], boolean, text, uuid), privado.vigiar_reenvio()
  from public, anon, authenticated;
grant execute on function privado.guardar_codigo_da_foto(uuid, text, text), privado.confirmar_codigo_das_fotos(), privado.foto_ja_retirada(uuid, text[], text),
  privado.operacao_rever_foto_barrada(uuid, boolean, text, uuid), privado.operacao_rever_codigos(uuid[], boolean, text, uuid)
  to service_role;
