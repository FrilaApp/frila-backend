-- Denúncia urgente: o conteúdo indicado sai do ar na transação da denúncia, e uma pessoa decide depois (contrato 0.2.139).
--
-- Vale para os motivos `conteudo_intimo` e `violencia_mulher` (Decreto 12.976/2026, arts. 7º e 12). Desenho: frila-docs,
-- arquitetura/desenho-denuncia-urgente.md.
--   * O que se esconde: foto de perfil, textos do perfil, texto da vaga, recado da chamada e motivo do cancelamento.
--   * Como: o texto sai da linha e vai para privado.conteudo_escondido, como 20260930171205 já faz com a vaga. Some de toda leitura
--     ao mesmo tempo, inclusive das que ainda não existem. A foto usa o estado `ocultada`, que nenhuma leitura abre.
--   * NASCE DESLIGADO (privado.denuncia_urgente_chave), e só liga com as condições de privado.denuncia_urgente_condicao cumpridas.
--     Desligado, a denúncia é aceita, nada se esconde, e a equipe recebe um aviso na hora, com o prazo da lei: 2 horas para conteúdo
--     íntimo, 6 para violência.
--   * Falha ao esconder não derruba a denúncia: ela fica gravada, com o aviso e o prazo curto.
--   * `denunciar` ganha quatro parâmetros opcionais. Quem não os manda recebe a mesma resposta de antes.
--
-- Volta: privado.mudar_denuncia_urgente(false, '<motivo>') basta para parar de esconder. privado.devolver_conteudo repõe cada conteúdo.

select set_config('lock_timeout', '2s', true);

-- ── 1. As tabelas ─────────────────────────────────────────────────────────────

create table privado.denuncia_urgente_chave (
  unica     boolean primary key default true constraint denuncia_urgente_chave_unica check (unica),
  ligada    boolean not null default false,
  mudada_em timestamptz,
  motivo    text
);
insert into privado.denuncia_urgente_chave default values;
comment on table privado.denuncia_urgente_chave is
  'Chave da denúncia urgente, em linha única. Ligada: o conteúdo denunciado por conteudo_intimo ou violencia_mulher sai do ar na hora. Só privado.mudar_denuncia_urgente a muda.';

-- O que o servidor precisa ter antes de a chave ligar (desenho, seção 8). Cada entrega marca a sua linha, na migração dela.
create table privado.denuncia_urgente_condicao (
  codigo      text primary key,
  o_que       text not null,
  cumprida_em timestamptz
);
insert into privado.denuncia_urgente_condicao (codigo, o_que, cumprida_em) values
  ('decisao',     'A equipe decide, e os dois lados recebem o motivo', null),
  ('nome',        'O nome denunciado sai do ar', null),
  ('reenvio',     'O conteúdo retirado não entra de novo', null),
  ('copias',      'As cópias do mesmo texto saem junto', null),
  ('guarda',      'O original tem prazo e acesso restrito, também com a conta excluída', null),
  ('crianca',     'O caso com criança ou adolescente segue separado', null),
  ('contestacao', 'Os dois lados acompanham e contestam', null),
  ('sem_conta',   'Quem não tem conta denuncia', null);
comment on table privado.denuncia_urgente_condicao is
  'Condições que o servidor confere antes de ligar a denúncia urgente. As que dependem de gente (quem abre a fila, a caixa de suporte, os textos públicos) estão no desenho, seção 8.';

create table privado.conteudo_escondido (
  id           uuid primary key default gen_random_uuid(),
  conteudo     text not null constraint conteudo_escondido_tipo check (conteudo in
                 ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento')),
  referencia   uuid not null,
  original     jsonb not null,
  escondido_em timestamptz not null default privado.agora(),
  devolvido_em timestamptz
);
create index conteudo_escondido_aberto on privado.conteudo_escondido (conteudo, referencia) where devolvido_em is null;
comment on table privado.conteudo_escondido is
  'O que saiu do ar por denúncia urgente, com o original para a devolução. referencia é a mídia, o profissional, a vaga, a chamada ou a ocorrência do cancelamento. Pode ter dado pessoal: nenhum papel lê a tabela.';

create table privado.denuncia_detalhe (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  conteudo      text constraint denuncia_detalhe_conteudo check (conteudo in
                  ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento', 'nome', 'nenhum')),
  vaga_id       uuid references public.vaga (id) on delete set null,
  papel         text constraint denuncia_detalhe_papel check (papel in ('vitima', 'representante', 'outra_pessoa')),
  representacao text constraint denuncia_detalhe_representacao check (representacao in
                  ('advogado', 'autoridade', 'responsavel_legal', 'pessoa_autorizada')),
  escondido_id  uuid references privado.conteudo_escondido (id) on delete set null,
  constraint denuncia_detalhe_representante check ((papel is not distinct from 'representante') = (representacao is not null))
);
create index denuncia_detalhe_por_vaga on privado.denuncia_detalhe (vaga_id) where vaga_id is not null;
create index denuncia_detalhe_por_escondido on privado.denuncia_detalhe (escondido_id) where escondido_id is not null;
comment on table privado.denuncia_detalhe is
  'O que a denúncia diz além do motivo: qual conteúdo, qual vaga, quem avisa e o que saiu do ar por causa dela. O denunciado nunca lê: papel diz se quem denuncia é a pessoa exposta.';

alter table privado.denuncia_urgente_chave enable row level security;
alter table privado.denuncia_urgente_condicao enable row level security;
alter table privado.conteudo_escondido enable row level security;
alter table privado.denuncia_detalhe enable row level security;
revoke all on privado.denuncia_urgente_chave, privado.denuncia_urgente_condicao, privado.conteudo_escondido, privado.denuncia_detalhe
  from public, anon, authenticated, service_role;

create function privado.falta_para_ligar_denuncia_urgente()
returns text[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(c.codigo order by c.codigo), '{}') from privado.denuncia_urgente_condicao c where c.cumprida_em is null
$$;

create function privado.mudar_denuncia_urgente(p_ligar boolean, p_motivo text)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_falta text[] := privado.falta_para_ligar_denuncia_urgente();
begin
  if p_ligar is null or p_motivo is null or length(btrim(p_motivo)) not between 5 and 200 then
    raise exception 'motivo_obrigatorio' using errcode = '22023', hint = 'De 5 a 200 letras, sem dado pessoal.';
  end if;
  if p_ligar and cardinality(v_falta) > 0 then
    raise exception 'condicoes_em_falta' using errcode = '55000', detail = array_to_string(v_falta, ', '),
      hint = 'Desenho da denúncia urgente, seção 8. Desligar é sempre possível.';
  end if;
  update privado.denuncia_urgente_chave
     set ligada = p_ligar, mudada_em = privado.agora(), motivo = btrim(p_motivo)
   where unica;
  return p_ligar;
end $$;
comment on function privado.mudar_denuncia_urgente(boolean, text) is
  'Liga ou desliga o esconder na hora da denúncia urgente. Não liga enquanto faltar condição em privado.denuncia_urgente_condicao; desliga sempre. Desligar não devolve o que já saiu do ar. Só o service_role executa.';

create function privado.motivo_urgente(p_motivo text)
returns boolean language sql immutable set search_path to '' as $$
  select coalesce(p_motivo in ('conteudo_intimo', 'violencia_mulher'), false)
$$;

-- ── 2. Esconder ───────────────────────────────────────────────────────────────
-- Devolve o registro do que saiu do ar, ou nulo quando não há o que esconder. A linha do conteúdo é travada antes de ler: duas
-- denúncias juntas do mesmo conteúdo geram um registro só. A trava é `no key`: a denúncia que acabou de entrar já segura a foto, a
-- vaga e a chamada pela chave estrangeira, e uma trava mais forte poria duas denúncias a esperar uma pela outra. Escondido antes e sem
-- nada novo à vista, vale o registro que já existe.

create function privado.esconder_conteudo(p_ocorrencia uuid)
returns uuid language plpgsql security definer set search_path to '' as $$
declare
  c_vaga     constant text := '[removido pela moderação]';
  c_evento   constant text := 'Evento em análise';
  c_motivo   constant text := 'Texto em análise';
  v_o        public.ocorrencia%rowtype;
  v_d        privado.denuncia_detalhe%rowtype;
  v_ref      uuid;
  v_original jsonb;
  v_evento   jsonb;
  v_id       uuid;
  v_vaga     public.vaga%rowtype;
  v_retencao text;
begin
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia;

  if v_d.conteudo = 'foto_perfil' then
    select m.id into v_ref
      from privado.midia m
     where m.tipo = 'foto_perfil' and m.estado in ('aprovada', 'ocultada')
       and (m.id = v_o.midia_id
            or (v_o.midia_id is null
                and (m.estabelecimento_id = v_o.estabelecimento_id
                     or (m.estabelecimento_id is null and m.dono_usuario_id = v_o.usuario_id))))
     order by (m.estado = 'aprovada') desc, m.atualizado_em desc
     limit 1
       for no key update;
    update privado.midia m set estado = 'ocultada', atualizado_em = privado.agora()
     where m.id = v_ref and m.estado = 'aprovada';
    if found then
      v_original := '{}';
    end if;

  elsif v_d.conteudo = 'texto_perfil' then
    -- Trava antes de ler: o texto e os serviços têm de sair do mesmo instante, depois de quem estava na frente terminar.
    perform 1 from public.profissional p where p.usuario_id = v_o.usuario_id for no key update;
    select p.id,
           nullif(jsonb_strip_nulls(jsonb_build_object(
             'apresentacao', p.apresentacao, 'onde_trabalhei', p.onde_trabalhei, 'cursos', to_jsonb(p.cursos),
             'servicos', (select jsonb_object_agg(s.funcao_id, jsonb_build_object('descricao_pacote', s.descricao_pacote, 'inclui', s.inclui))
                            from public.profissional_servico s
                           where s.profissional_id = p.id and (s.descricao_pacote is not null or s.inclui is not null)))), '{}')
      into v_ref, v_original
      from public.profissional p
     where p.usuario_id = v_o.usuario_id;
    if v_original is not null then
      update public.profissional p set apresentacao = null, onde_trabalhei = null, cursos = null where p.id = v_ref;
      update public.profissional_servico s set descricao_pacote = null, inclui = null
       where s.profissional_id = v_ref and (s.descricao_pacote is not null or s.inclui is not null);
    end if;

  elsif v_d.conteudo = 'texto_vaga' then
    v_ref := v_d.vaga_id;
    select * into v_vaga from public.vaga v where v.id = v_ref for no key update;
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

  elsif v_d.conteudo = 'recado_chamada' then
    select c.id, case when c.recado is not null then jsonb_build_object('recado', c.recado) end into v_ref, v_original
      from public.chamada c where c.id = v_o.chamada_id for no key update;
    if v_original is not null then
      update public.chamada c set recado = null where c.id = v_ref;
    end if;

  elsif v_d.conteudo = 'motivo_cancelamento' then
    -- Só o que a pessoa ou a casa denunciada escreveu, e nunca o código interno que o servidor grava no lugar.
    select c.id, case when c.motivo <> c_motivo then jsonb_build_object('motivo', c.motivo) end into v_ref, v_original
      from public.ocorrencia c
      join public.turno t on t.posicao_id = c.posicao_id
     where t.id = v_o.turno_id and c.tipo = 'cancelamento'
       and c.motivo not in ('reabertura_por_atraso', 'no_show_sem_checkin', 'exclusão de conta', 'suspensão de conta', 'vaga_cancelada')
       and (c.autor_id = v_o.usuario_id
            or exists (select 1 from public.membro_estabelecimento m
                        where m.estabelecimento_id = v_o.estabelecimento_id and m.usuario_id = c.autor_id))
     order by c.criada_em desc
     limit 1
       for no key update of c;
    if v_original is not null then
      -- A ocorrência é imutável (RNF13); a passagem é a mesma da retenção, só para esta linha.
      v_retencao := coalesce(current_setting('privado.retencao', true), '');
      perform set_config('privado.retencao', 'on', true);
      update public.ocorrencia c set motivo = c_motivo where c.id = v_ref;
      perform set_config('privado.retencao', v_retencao, true);
    end if;
  end if;

  if v_original is null then
    select e.id into v_id
      from privado.conteudo_escondido e
     where e.conteudo = v_d.conteudo and e.referencia = v_ref and e.devolvido_em is null
     order by e.escondido_em desc
     limit 1;
    -- Já fora do ar por outra regra. A foto que duas denúncias comuns ocultaram volta pela decisão desta. O texto que a equipe
    -- ocultou à mão é decisão dela: registra, sem nada a devolver.
    if v_id is null and v_d.conteudo = 'foto_perfil' and v_ref is not null then
      v_original := '{}';
    elsif v_id is null and v_d.conteudo = 'texto_vaga' and privado.texto_da_vaga_oculto(v_ref) then
      v_original := jsonb_build_object('ja_escondido', true);
    end if;
  end if;
  if v_original is not null then
    insert into privado.conteudo_escondido (conteudo, referencia, original)
    values (v_d.conteudo, v_ref, v_original)
    returning id into v_id;
  end if;
  return v_id;
end $$;
comment on function privado.esconder_conteudo(uuid) is
  'Tira do ar o conteúdo que a denúncia indica e guarda o original em privado.conteudo_escondido. Nulo: não há o que esconder. Não confere a chave nem o motivo: quem chama é denunciar.';

-- ── 3. Devolver ───────────────────────────────────────────────────────────────
-- Repõe só o que continua vazio: o que o dono escreveu depois não se perde, e o texto da vaga que a exclusão ou a limpeza apagou não
-- volta. Devolvido, o original sai da guarda. Conta excluída não recebe nada de volta; o texto da vaga é da casa, e volta mesmo que
-- quem publicou tenha saído.
-- A ordem das travas é a de esconder: primeiro o conteúdo, depois o registro. Assim denunciar e devolver ao mesmo tempo esperam um pelo
-- outro, sem impasse.

create function privado.devolver_conteudo(p_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_e        privado.conteudo_escondido%rowtype;
  v_m        privado.midia%rowtype;
  v_dono     uuid;
  v_ativo    boolean := true;
  v_retencao text;
begin
  select * into v_e from privado.conteudo_escondido e where e.id = p_id;
  if not found then
    return false;
  end if;
  case v_e.conteudo
    when 'foto_perfil'         then perform 1 from privado.midia m where m.id = v_e.referencia for no key update;
    when 'texto_perfil'        then perform 1 from public.profissional p where p.id = v_e.referencia for no key update;
    when 'texto_vaga'          then perform 1 from public.vaga v where v.id = v_e.referencia for no key update;
    when 'recado_chamada'      then perform 1 from public.chamada c where c.id = v_e.referencia for no key update;
    when 'motivo_cancelamento' then perform 1 from public.ocorrencia o where o.id = v_e.referencia for no key update;
  end case;
  select * into v_e from privado.conteudo_escondido e where e.id = p_id for no key update;
  if not found or v_e.devolvido_em is not null then
    return false;
  end if;

  select case v_e.conteudo
           when 'foto_perfil'         then (select m.dono_usuario_id from privado.midia m where m.id = v_e.referencia)
           when 'texto_perfil'        then (select p.usuario_id from public.profissional p where p.id = v_e.referencia)
           when 'recado_chamada'      then (select c.criada_por from public.chamada c where c.id = v_e.referencia)
           when 'motivo_cancelamento' then (select o.autor_id from public.ocorrencia o where o.id = v_e.referencia)
         end into v_dono;
  v_ativo := v_e.conteudo = 'texto_vaga'
             or exists (select 1 from public.usuario u where u.id = v_dono and u.estado <> 'anonimizada');

  if v_ativo and not (v_e.original ? 'ja_escondido') then
    if v_e.conteudo = 'foto_perfil' then
      select * into v_m from privado.midia m where m.id = v_e.referencia;
      if v_m.estado = 'ocultada' then
        if exists (select 1 from privado.midia o
                    where o.tipo = 'foto_perfil' and o.estado = 'aprovada' and o.dono_tipo = v_m.dono_tipo
                      and coalesce(o.estabelecimento_id, o.dono_usuario_id) = coalesce(v_m.estabelecimento_id, v_m.dono_usuario_id)) then
          -- A pessoa já tem outra foto no ar: a antiga sai como em qualquer troca.
          update privado.midia m set estado = 'removida', atualizado_em = privado.agora() where m.id = v_m.id;
          perform pgmq.send('expurgo_midia', jsonb_build_object(
            'verificacao_id', v_m.id::text, 'bucket', 'midia-perfil',
            'caminhos', jsonb_build_array(v_m.storage_path, replace(v_m.storage_path, '.jpg', '_thumb.jpg')),
            'origem', 'foto_perfil'));
        else
          update privado.midia m set estado = 'aprovada', atualizado_em = privado.agora() where m.id = v_m.id;
        end if;
      end if;

    elsif v_e.conteudo = 'texto_perfil' then
      update public.profissional p
         set apresentacao   = coalesce(p.apresentacao, v_e.original ->> 'apresentacao'),
             onde_trabalhei = coalesce(p.onde_trabalhei, v_e.original ->> 'onde_trabalhei'),
             cursos         = coalesce(p.cursos, (select array_agg(c.x order by c.n)
                                                    from jsonb_array_elements_text(v_e.original -> 'cursos') with ordinality c (x, n)))
       where p.id = v_e.referencia;
      update public.profissional_servico s
         set descricao_pacote = coalesce(s.descricao_pacote, v_e.original -> 'servicos' -> s.funcao_id::text ->> 'descricao_pacote'),
             inclui           = coalesce(s.inclui, v_e.original -> 'servicos' -> s.funcao_id::text ->> 'inclui')
       where s.profissional_id = v_e.referencia and v_e.original -> 'servicos' ? s.funcao_id::text;

    elsif v_e.conteudo = 'texto_vaga' then
      if v_e.original ? 'texto' then
        with guardado as (delete from privado.texto_da_vaga_ocultado t where t.vaga_id = v_e.referencia returning t.*)
        update public.vaga v
           set responsavel_local = g.responsavel_local, traje = g.traje, observacoes = g.observacoes
          from guardado g where v.id = g.vaga_id and v.responsavel_local = '[removido pela moderação]';
      end if;
      update public.evento e set nome = v_e.original ->> 'evento_nome'
       where e.id = (v_e.original ->> 'evento_id')::uuid and e.nome = 'Evento em análise';

    elsif v_e.conteudo = 'recado_chamada' then
      update public.chamada c set recado = coalesce(c.recado, v_e.original ->> 'recado') where c.id = v_e.referencia;

    elsif v_e.conteudo = 'motivo_cancelamento' then
      v_retencao := coalesce(current_setting('privado.retencao', true), '');
      perform set_config('privado.retencao', 'on', true);
      update public.ocorrencia o set motivo = v_e.original ->> 'motivo' where o.id = v_e.referencia and o.motivo = 'Texto em análise';
      perform set_config('privado.retencao', v_retencao, true);
    end if;
  end if;

  update privado.conteudo_escondido e set devolvido_em = privado.agora(), original = '{}' where e.id = v_e.id;
  return true;
end $$;
comment on function privado.devolver_conteudo(uuid) is
  'Põe de volta no ar um conteúdo de privado.conteudo_escondido e apaga o original da guarda. Falso: não existe ou já foi devolvido. Não encerra a denúncia nem avisa ninguém. Só o service_role executa.';

-- ── 4. O prazo e a resposta ───────────────────────────────────────────────────

-- Se o que a denúncia indica está fora do ar agora. Devolvido com a denúncia ainda aberta, volta a valer o prazo curto.
create function privado.denuncia_esconde(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d
                   join privado.conteudo_escondido e on e.id = d.escondido_id
                  where d.ocorrencia_id = p_ocorrencia and e.devolvido_em is null)
$$;

create function privado.denuncia_decidir_ate(p_ocorrencia uuid, p_prazo interval default interval '24 hours')
returns timestamptz language sql stable security definer set search_path to '' as $$
  select case
           when privado.motivo_urgente(o.motivo) and d.conteudo is distinct from 'nenhum' and not privado.denuncia_esconde(o.id)
             then least(o.criada_em + case o.motivo when 'conteudo_intimo' then interval '2 hours' else interval '6 hours' end,
                        o.criada_em + p_prazo)
           else privado.denuncia_prazo_ate(o.motivo, o.midia_id, o.criada_em, p_prazo)
         end
    from public.ocorrencia o
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.id = p_ocorrencia
$$;
comment on function privado.denuncia_decidir_ate(uuid, interval) is
  'Último instante para decidir a denúncia. Motivo urgente com o conteúdo ainda no ar: 2 horas (conteudo_intimo) ou 6 (violencia_mulher). Escondido, ou sem conteúdo do Frila: a regra de privado.denuncia_prazo_ate. Fonte única da fila, do alerta e do Protocolo.';

create function privado.protocolo_da_denuncia(p_ocorrencia uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
           'ocorrencia_id', o.id,
           'tipo', 'denuncia',
           'criada_em', o.criada_em,
           'prazo_resposta_ate', case when privado.motivo_urgente(o.motivo) then (x.ate at time zone 'America/Sao_Paulo')::date
                                      else privado.prazo_de_resposta(o.criada_em) end)
         || case when privado.motivo_urgente(o.motivo)
                 then jsonb_build_object('conteudo_oculto', privado.denuncia_esconde(o.id), 'decidir_ate', x.ate)
                 else '{}'::jsonb end
    from public.ocorrencia o
   cross join lateral (select privado.denuncia_decidir_ate(o.id) as ate) x
   where o.id = p_ocorrencia
$$;

-- ── 5. denunciar ──────────────────────────────────────────────────────────────

drop function public.denunciar(text, uuid, text, text, uuid, uuid, uuid, uuid);
create function public.denunciar(
  alvo_tipo     text,
  alvo_id       uuid,
  motivo        text,
  relato        text,
  chave         uuid,
  turno_id      uuid default null,
  midia_id      uuid default null,
  chamada_id    uuid default null,
  conteudo      text default null,
  vaga_id       uuid default null,
  papel         text default null,
  representacao text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid       uuid := (select auth.uid());
  v_tipo      text := denunciar.alvo_tipo;
  v_alvo      uuid := denunciar.alvo_id;
  v_motivo    text := btrim(denunciar.motivo);
  v_relato    text := btrim(denunciar.relato);
  v_chave     uuid := denunciar.chave;
  v_turno     uuid := denunciar.turno_id;
  v_midia     uuid := denunciar.midia_id;
  v_chamada   uuid := denunciar.chamada_id;
  v_conteudo  text := denunciar.conteudo;
  v_vaga      uuid := denunciar.vaga_id;
  v_papel     text := denunciar.papel;
  v_represent text := denunciar.representacao;
  v_urgente   boolean;
  v_escondido uuid;
  v_hoje      bigint;
  v_usuario   uuid;
  v_estab     uuid;
  v_t_prof    uuid;
  v_t_estab   uuid;
  v_c_prof    uuid;
  v_c_estab   uuid;
  v_id        uuid;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_conta_ativa();

  if v_chave is null then
    perform public.erro(422, 'campo_obrigatorio', 'chave');
  end if;

  select o.id into v_id from public.ocorrencia o
   where o.autor_id = v_uid and o.chave_cliente = v_chave and o.tipo = 'denuncia';
  if found then
    return privado.protocolo_da_denuncia(v_id);
  end if;

  if v_tipo is null then
    perform public.erro(422, 'campo_obrigatorio', 'alvo_tipo');
  end if;
  if v_alvo is null then
    perform public.erro(422, 'campo_obrigatorio', 'alvo_id');
  end if;
  if v_motivo is null or v_motivo = '' then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if v_relato is null or v_relato = '' then
    perform public.erro(422, 'campo_obrigatorio', 'relato');
  end if;
  if v_tipo not in ('profissional', 'estabelecimento') then
    perform public.erro(422, 'campo_invalido', 'alvo_tipo');
  end if;
  if not (v_motivo = any (enum_range(null::public.motivo_denuncia)::text[])) then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  if char_length(v_relato) < 10 then
    perform public.erro(422, 'campo_invalido', 'relato');
  end if;

  -- O que se denuncia e quem avisa (0.2.139). Obrigatórios só nos motivos com prazo em lei.
  v_urgente := privado.motivo_urgente(v_motivo);
  if v_urgente and v_conteudo is null then
    perform public.erro(422, 'campo_obrigatorio', 'conteudo');
  end if;
  if v_conteudo not in ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento', 'nome', 'nenhum')
     or (v_conteudo = 'texto_perfil' and v_tipo <> 'profissional')
     or (v_conteudo in ('texto_vaga', 'recado_chamada') and v_tipo <> 'estabelecimento') then
    perform public.erro(422, 'campo_invalido', 'conteudo');
  end if;
  if v_conteudo = 'texto_vaga' and v_vaga is null then
    perform public.erro(422, 'campo_obrigatorio', 'vaga_id');
  end if;
  if v_conteudo = 'recado_chamada' and v_chamada is null then
    perform public.erro(422, 'campo_obrigatorio', 'chamada_id');
  end if;
  if v_conteudo = 'motivo_cancelamento' and v_turno is null then
    perform public.erro(422, 'campo_obrigatorio', 'turno_id');
  end if;
  if v_motivo = 'conteudo_intimo' and v_papel is null then
    perform public.erro(422, 'campo_obrigatorio', 'papel');
  end if;
  if v_papel not in ('vitima', 'representante', 'outra_pessoa') then
    perform public.erro(422, 'campo_invalido', 'papel');
  end if;
  if v_papel = 'representante' and v_represent is null then
    perform public.erro(422, 'campo_obrigatorio', 'representacao');
  end if;
  if v_represent is not null
     and (v_papel is distinct from 'representante'
          or v_represent not in ('advogado', 'autoridade', 'responsavel_legal', 'pessoa_autorizada')) then
    perform public.erro(422, 'campo_invalido', 'representacao');
  end if;

  if v_tipo = 'estabelecimento' then
    select e.id into v_estab from public.estabelecimento e where e.id = v_alvo;
    if v_estab is null then
      perform public.erro(404, 'nao_encontrado');
    end if;
    if exists (select 1 from public.membro_estabelecimento m
                where m.estabelecimento_id = v_estab and m.usuario_id = v_uid) then
      perform public.erro(422, 'campo_invalido', 'alvo_id');
    end if;
  else
    select p.usuario_id into v_usuario from public.profissional p where p.id = v_alvo;
    if v_usuario is null then
      perform public.erro(404, 'nao_encontrado');
    end if;
    if v_usuario = v_uid then
      perform public.erro(422, 'campo_invalido', 'alvo_id');
    end if;
  end if;

  -- A vaga é da casa denunciada. Vaga de outra casa e vaga que não existe recebem a mesma recusa.
  if v_vaga is not null
     and not exists (select 1 from public.vaga v where v.id = v_vaga and v.estabelecimento_id = v_estab) then
    perform public.erro(422, 'campo_invalido', 'vaga_id');
  end if;

  -- Validação de mídia quando informada (contrato 0.2.54)
  if v_midia is not null then
    if v_tipo = 'estabelecimento' then
      if not exists (
        select 1 from privado.midia m
         where m.id = v_midia
           and m.estabelecimento_id = v_estab
           and m.tipo = 'foto_perfil'
      ) then
        perform public.erro(422, 'campo_invalido', 'midia_id');
      end if;
    else
      if not exists (
        select 1 from privado.midia m
         where m.id = v_midia
           and m.dono_usuario_id = v_usuario
           and m.estabelecimento_id is null
           and m.tipo = 'foto_perfil'
      ) then
        perform public.erro(422, 'campo_invalido', 'midia_id');
      end if;
    end if;
  end if;

  -- Validação de chamada quando informada (contrato 0.2.71, CD-S13)
  if v_chamada is not null then
    select c.profissional_id, c.estabelecimento_id into v_c_prof, v_c_estab
      from public.chamada c
     where c.id = v_chamada;

    if not found
       or not (
         (v_tipo = 'estabelecimento'
            and v_c_estab = v_estab
            and exists (select 1 from public.profissional p
                         where p.id = v_c_prof and p.usuario_id = v_uid))
         or
         (v_tipo = 'profissional'
            and v_c_prof = v_alvo
            and exists (select 1 from public.membro_estabelecimento m
                         where m.estabelecimento_id = v_c_estab and m.usuario_id = v_uid))
       ) then
      perform public.erro(422, 'campo_invalido', 'chamada_id');
    end if;
  end if;

  if v_turno is not null then
    select p.profissional_id, v.estabelecimento_id into v_t_prof, v_t_estab
      from public.turno t
      join public.posicao p on p.id = t.posicao_id
      join public.vaga v    on v.id = p.vaga_id
     where t.id = v_turno;

    if not found
       or not (
         (v_estab is not null
            and v_t_estab = v_estab
            and exists (select 1 from public.profissional p
                         where p.id = v_t_prof and p.usuario_id = v_uid))
         or
         (v_usuario is not null
            and exists (select 1 from public.profissional p
                         where p.id = v_t_prof and p.usuario_id = v_usuario)
            and exists (select 1 from public.membro_estabelecimento m
                         where m.estabelecimento_id = v_t_estab and m.usuario_id = v_uid))
       ) then
      perform public.erro(404, 'nao_encontrado');
    end if;
  end if;

  insert into public.ocorrencia (
    tipo, turno_id, usuario_id, estabelecimento_id, autor_id,
    motivo, relato, chave_cliente, criada_em, midia_id, chamada_id
  ) values (
    'denuncia', v_turno, v_usuario, v_estab, v_uid,
    v_motivo::public.motivo_denuncia, v_relato, v_chave, privado.agora(), v_midia, v_chamada
  )
  on conflict (autor_id, chave_cliente) do nothing
  returning id into v_id;

  if v_id is null then
    select o.id into v_id from public.ocorrencia o
     where o.autor_id = v_uid and o.chave_cliente = v_chave and o.tipo = 'denuncia';
    return privado.protocolo_da_denuncia(v_id);
  end if;

  if v_conteudo is not null or v_vaga is not null or v_papel is not null then
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, papel, representacao)
    values (v_id, v_conteudo, v_vaga, v_papel, v_represent);
  end if;
  perform pgmq.send('email', jsonb_build_object('tipo', 'denuncia', 'ocorrencia_id', v_id));

  if v_urgente and v_conteudo <> 'nenhum' then
    if (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
      -- Falhar aqui desfaz só o esconder: a denúncia fica, e o aviso abaixo sai com o prazo curto.
      begin
        v_escondido := privado.esconder_conteudo(v_id);
        update privado.denuncia_detalhe d set escondido_id = v_escondido where d.ocorrencia_id = v_id;
      exception when others then
        v_escondido := null;
        raise warning 'denuncia urgente: o conteúdo não foi escondido (%)', sqlstate;
      end;
    end if;
    -- Um código por denúncia: o teto de um aviso por hora por código não pode calar a segunda.
    if v_escondido is null then
      perform privado.emitir_alerta('denuncia_urgente_' || left(replace(v_id::text, '-', ''), 8), 1);
    end if;
  end if;

  -- O volume por conta vira aviso à equipe.
  if v_urgente then
    select count(*) into v_hoje from public.ocorrencia o
     where o.autor_id = v_uid and o.tipo = 'denuncia' and privado.motivo_urgente(o.motivo)
       and o.criada_em >= date_trunc('day', privado.agora() at time zone 'America/Sao_Paulo') at time zone 'America/Sao_Paulo';
    if v_hoje > 5 then
      perform privado.emitir_alerta('denuncias_urgentes_em_volume', v_hoje);
    end if;
  end if;

  return privado.protocolo_da_denuncia(v_id);
end $$;

comment on function public.denunciar(text, uuid, text, text, uuid, uuid, uuid, uuid, text, uuid, text, text) is
  'Registra denúncia contra a outra parte (RF26, RN13, RN15, UC17), opcionalmente ligada a turno, foto, chamada ou vaga, e enfileira o e-mail à Equipe Frila só com o id (RN15). Nos motivos conteudo_intimo e violencia_mulher, com a chave ligada, esconde na hora o conteúdo indicado (0.2.139). Idempotente pela chave do app. Devolve o Protocolo.';
revoke execute on function public.denunciar(text, uuid, text, text, uuid, uuid, uuid, uuid, text, uuid, text, text) from public, anon;
grant  execute on function public.denunciar(text, uuid, text, text, uuid, uuid, uuid, uuid, text, uuid, text, text) to authenticated, service_role;

revoke execute on function privado.mudar_denuncia_urgente(boolean, text), privado.motivo_urgente(text), privado.esconder_conteudo(uuid),
  privado.devolver_conteudo(uuid), privado.denuncia_esconde(uuid), privado.denuncia_decidir_ate(uuid, interval), privado.protocolo_da_denuncia(uuid),
  privado.falta_para_ligar_denuncia_urgente()
  from public, anon, authenticated;
grant execute on function privado.mudar_denuncia_urgente(boolean, text), privado.devolver_conteudo(uuid), privado.denuncia_decidir_ate(uuid, interval)
  to service_role;

-- ── 6. A fila, o alerta e a falta suspensa ────────────────────────────────────

create or replace function privado.moderacao_pendente(p_prazo interval default interval '24 hours')
returns table (
  ocorrencia_id uuid,
  criada_em     timestamptz,
  tratar_ate    timestamptz,
  vencida       boolean,
  motivo        text
)
language sql
stable
security definer
set search_path = ''
as $$
  select o.id,
         o.criada_em,
         p.ate,
         privado.agora() > p.ate,
         o.motivo
    from public.ocorrencia o
   cross join lateral (select privado.denuncia_decidir_ate(o.id, p_prazo) as ate) p
   where o.tipo = 'denuncia'
     and o.resolvido_em is null
   order by o.criada_em
$$;
comment on function privado.moderacao_pendente(interval) is
  'Denúncias ainda não tratadas, com o prazo de privado.denuncia_decidir_ate (2, 6 ou 24 horas, ou 5 dias úteis para motivo outro sem foto) e a marca do que já venceu, pelo mesmo critério do alerta moderacao_vencida. Sem o relato: a Equipe o lê abrindo a ocorrência. Restrito a service_role.';

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select *
      from (values
        -- O e-mail da denúncia urgente leva o prazo dela e se o conteúdo já saiu do ar.
        ('privado.dados_do_email(uuid)'::regprocedure, E'  v_prazo  date;\n', E'  v_prazo  date;\n  v_decidir timestamptz;\n'),
        ('privado.dados_do_email(uuid)'::regprocedure,
         'v_prazo := coalesce(v_o.email_prazo_ate, privado.prazo_de_resposta(v_o.criada_em));',
$b$if v_o.tipo = 'denuncia' and privado.motivo_urgente(v_o.motivo) then
    v_decidir := privado.denuncia_decidir_ate(v_o.id);
    v_prazo   := (v_decidir at time zone 'America/Sao_Paulo')::date;
  else
    v_prazo := coalesce(v_o.email_prazo_ate, privado.prazo_de_resposta(v_o.criada_em));
  end if;$b$),
        ('privado.dados_do_email(uuid)'::regprocedure, E'    ''tentativas'',         v_o.email_tentativas\n  );',
$b$    'tentativas',         v_o.email_tentativas
  ) || case when v_decidir is null then '{}'::jsonb
            else jsonb_build_object('decidir_ate', v_decidir, 'conteudo_oculto', privado.denuncia_esconde(v_o.id)) end;$b$),
        ('privado.verificar_saude()'::regprocedure,
         'and v_agora > privado.denuncia_prazo_ate(motivo, midia_id, criada_em);',
         'and v_agora > privado.denuncia_decidir_ate(id);'),
        ('privado.verificar_saude()'::regprocedure,
$a$  -- 8. Contestações de suspensão abertas$a$,
$b$  -- 7b. Denúncia urgente aberta com o conteúdo ainda no ar: repete a cada hora até alguém agir, sem esperar vencer.
  select count(*) into v_moderacoes_vencidas
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.tipo = 'denuncia'
     and o.resolvido_em is null
     and privado.motivo_urgente(o.motivo)
     and d.conteudo <> 'nenhum'
     and not privado.denuncia_esconde(o.id);
  if v_moderacoes_vencidas > 0 then
    if privado.emitir_alerta('denuncia_urgente_aberta', v_moderacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 8. Contestações de suspensão abertas$b$),
        ('privado.denuncia_que_suspende_falta(uuid)'::regprocedure,
         $a$d.motivo in ('assedio', 'discriminacao', 'risco_seguranca')$a$,
         $b$d.motivo in ('assedio', 'discriminacao', 'risco_seguranca', 'conteudo_intimo', 'violencia_mulher')$b$)
      ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if (length(v_antes) - length(replace(v_antes, v_alvo.trecho, ''))) <> length(v_alvo.trecho) then
      raise exception '%: o trecho da denúncia não está como esperado', v_alvo.funcao;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;
