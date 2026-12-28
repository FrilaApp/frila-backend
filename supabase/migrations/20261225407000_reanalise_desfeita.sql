-- 20261225407000_reanalise_desfeita.sql
--
-- A equipe volta atrás na decisão da reanálise, quando quem publicou a contestou e tinha razão. A decisão volta a ser manter:
-- a classificação e a regra saem, o bloqueio de republicar cai pelos gatilhos, o arquivo dos dados deixa de mostrar a retirada e o
-- guardado passa a 15 dias contados desta decisão. O que valia antes fica no registro. Nada volta à tela.
--
--   * Julga uma pessoa da equipe sem relação com nenhuma denúncia do mesmo conteúdo nem com quem o publicou. Se ela já decidiu
--     antes no caso, ou se o original já não existe, o comando pede uma justificativa.
--   * Outro registro do mesmo conteúdo separado, de criança ou com apuração de menor (validada ou não): recusa.
--   * Ordem de autoridade: desfazer recusa quando ela está em outro registro, e a prévia avisa quando está no próprio. Aceitar
--     a contestação não recusa por ordem: só guarda por mais tempo e barra o reenvio.
--   * Recebem e-mail quem publicou e quem ouviu o resultado "houve violação" desta vez. Conta excluída não recebe. Nome vai à mão.
--   * A prévia não devolve endereço de ninguém.
--
-- A decisão que aceita a contestação (20261225401000) passa a conferir as mesmas coisas: relação, motivo, outro registro e endereço.
--
-- Publique a função enviar-email antes de usar o comando. Volta: supabase/operacao/voltar-reanalise-desfeita.sql.

alter table privado.conteudo_escondido add column if not exists reanalises_desfeitas jsonb not null default '[]';
comment on column privado.conteudo_escondido.reanalises_desfeitas is
  'Cada decisão de reanálise desfeita: o que valia (regra, motivo, quem, quando) e quem desfez, quando e por quê.';

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro add constraint equipe_registro_acao
  check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto', 'contestacao', 'contestacao_respondida', 'ver_original', 'contestacao_aceita',
                  'reanalise_desfeita'));

-- Um e-mail da decisão desfeita: marca e reserva próprias, para um envio não marcar o outro.
create table privado.aviso_da_reanalise_desfeita (
  id             uuid primary key default gen_random_uuid(),
  escondido_id   uuid not null references privado.conteudo_escondido (id) on delete cascade,
  lado           text not null constraint aviso_desfeita_lado check (lado in ('publicou', 'denunciou')),
  ocorrencia_id  uuid references public.ocorrencia (id) on delete cascade,
  -- A decisão a que o aviso se refere: mudou, ele não sai.
  decidido_em    timestamptz not null,
  outro_bloqueio boolean not null,
  criado_em      timestamptz not null default privado.agora(),
  reservado_ate  timestamptz,
  enviado_em     timestamptz,
  constraint aviso_desfeita_de_quem check ((lado = 'denunciou') = (ocorrencia_id is not null))
);
create index aviso_desfeita_do_registro on privado.aviso_da_reanalise_desfeita (escondido_id);
alter table privado.aviso_da_reanalise_desfeita enable row level security;
revoke all on privado.aviso_da_reanalise_desfeita from public, anon, authenticated, service_role;

-- ── O mesmo conteúdo ─────────────────────────────────────────────────────────

-- Toda denúncia sobre o mesmo conteúdo: ligada a um registro dele, ou que aponta para ele sem o ter tirado do ar.
create function privado.denuncias_do_mesmo_conteudo(p_escondido uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select o.id
    from privado.conteudo_escondido e
    join public.ocorrencia o on o.tipo = 'denuncia'
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    left join privado.conteudo_escondido r on r.id = d.escondido_id
   where e.id = p_escondido
     and (r.conteudo = e.conteudo and r.referencia = e.referencia
       or e.conteudo = 'foto_perfil' and o.midia_id = e.referencia
       or e.conteudo = 'texto_vaga' and d.conteudo = 'texto_vaga' and d.vaga_id = e.referencia
       or e.conteudo = 'recado_chamada' and d.conteudo = 'recado_chamada' and o.chamada_id = e.referencia
       or e.conteudo = 'motivo_cancelamento' and d.conteudo = 'motivo_cancelamento'
          and o.turno_id in (select u.id from public.ocorrencia c join public.turno u on u.posicao_id = c.posicao_id where c.id = e.referencia)
       or e.conteudo = 'texto_perfil' and d.conteudo = 'texto_perfil'
          and o.usuario_id = (select p.usuario_id from public.profissional p where p.id = e.referencia)
       or e.conteudo = 'nome' and d.conteudo = 'nome' and coalesce(o.usuario_id, o.estabelecimento_id) = e.referencia)
  union
  -- Sobre nome, o registro guarda o protocolo.
  select o.id
    from privado.conteudo_escondido e
    join privado.conteudo_escondido r on r.conteudo = e.conteudo and r.referencia = e.referencia
    join public.ocorrencia o on o.tipo = 'denuncia' and o.id::text = r.original ->> 'ocorrencia_id'
   where e.id = p_escondido
$$;

create function privado.denuncias_abertas_do_conteudo(p_escondido uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(o.id order by o.id), '[]'::jsonb)
    from privado.denuncias_do_mesmo_conteudo(p_escondido) x (id) join public.ocorrencia o on o.id = x.id
   where o.resolvido_em is null
$$;

-- Quem publicou, ou é da casa de que o conteúdo é.
create function privado.e_de_quem_publicou(p_escondido uuid, p_usuario uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  with peca (autor, casa) as (
    select m.dono_usuario_id, m.estabelecimento_id from privado.conteudo_escondido e join privado.midia m on m.id = e.referencia
     where e.id = p_escondido and e.conteudo = 'foto_perfil'
    union all
    select p.usuario_id, null from privado.conteudo_escondido e join public.profissional p on p.id = e.referencia
     where e.id = p_escondido and e.conteudo = 'texto_perfil'
    union all
    select v.publicado_por, v.estabelecimento_id from privado.conteudo_escondido e join public.vaga v on v.id = e.referencia
     where e.id = p_escondido and e.conteudo = 'texto_vaga'
    union all
    select c.criada_por, c.estabelecimento_id from privado.conteudo_escondido e join public.chamada c on c.id = e.referencia
     where e.id = p_escondido and e.conteudo = 'recado_chamada'
    union all
    select o.autor_id, case when r.usuario_id is distinct from o.autor_id then v.estabelecimento_id end
      from privado.conteudo_escondido e
      join public.ocorrencia o on o.id = e.referencia
      join public.posicao p on p.id = o.posicao_id
      join public.vaga v on v.id = p.vaga_id
      left join public.profissional r on r.id = p.profissional_id
     where e.id = p_escondido and e.conteudo = 'motivo_cancelamento'
    union all
    -- Sobre nome, a referência é a conta ou a casa.
    select e.referencia, e.referencia from privado.conteudo_escondido e where e.id = p_escondido and e.conteudo = 'nome'
  )
  select exists (select 1 from peca p
                  where p.autor = p_usuario
                     or exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = p.casa and m.usuario_id = p_usuario))
$$;

-- Ordem de autoridade sobre o que o registro guarda. No texto do perfil e no nome, qualquer ordem aberta sobre a conta ou a casa.
create function privado.ordem_sobre_o_registro(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select case e.conteudo
           when 'foto_perfil' then cardinality(privado.ordens_que_prendem('foto', e.referencia)) > 0
           when 'texto_vaga' then exists (select 1 from unnest(privado.vagas_derivadas(array(select privado.vagas_do_registro(e.id)))) v (id)
                                           where cardinality(privado.ordens_que_prendem('vaga', v.id)) > 0)
           when 'recado_chamada' then cardinality(privado.ordens_que_prendem('chamada', e.referencia)) > 0
           when 'motivo_cancelamento' then cardinality(privado.ordens_que_prendem('ocorrencia', e.referencia)) > 0
           else exists (select 1 from privado.ordem_de_autoridade m
                         where m.encerrada_em is null and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
                           and (e.conteudo = 'texto_perfil' and m.alvo = 'conta'
                                  and m.alvo_id = (select p.usuario_id from public.profissional p where p.id = e.referencia)
                             or e.conteudo = 'nome' and m.alvo in ('conta', 'estabelecimento') and m.alvo_id = e.referencia))
         end
    from privado.conteudo_escondido e where e.id = p_escondido
$$;

-- Relação conferida em todas as denúncias do mesmo conteúdo, e não só na do protocolo digitado.
create function privado.exigir_sem_relacao_com_o_conteudo(p_operador uuid, p_ocorrencia uuid, p_escondido uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.exigir_equipe_sem_relacao(p_operador, p_ocorrencia);
  perform privado.exigir_equipe_sem_relacao(p_operador, x.id) from privado.denuncias_do_mesmo_conteudo(p_escondido) x (id);
  if privado.e_de_quem_publicou(p_escondido, p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
end $$;

-- O que outro registro, ou outra denúncia do mesmo conteúdo, impede. O validado pela autoridade tem a apuração de menor, e
-- cai na primeira recusa.
create function privado.recusar_pelo_mesmo_conteudo(p_escondido uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_outros uuid[] := array(select r.id from privado.conteudo_escondido e
                             join privado.conteudo_escondido r on r.conteudo = e.conteudo and r.referencia = e.referencia and r.id <> e.id
                            where e.id = p_escondido);
begin
  if exists (select 1 from privado.conteudo_escondido r where r.id = any (v_outros) and r.classificacao = 'crianca')
     or exists (select 1 from privado.denuncias_do_mesmo_conteudo(p_escondido) x (id)
                 where privado.denuncia_separada(x.id)
                    or exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = x.id and g.marca in ('indicio', 'sem_indicio'))) then
    perform public.erro(409, 'caso_separado');
  end if;
end $$;

-- ── Quem julga ───────────────────────────────────────────────────────────────

-- Se a pessoa já decidiu antes no caso: a primeira decisão encerra as denúncias, e o encerramento diz quem foi.
create function privado.ja_decidiu_no_caso(p_escondido uuid, p_operador uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.conteudo_escondido e
                  where e.id = p_escondido
                    and (e.decidido_por = p_operador
                         or exists (select 1 from jsonb_array_elements(e.reanalises_desfeitas) x
                                     where p_operador::text in (x ->> 'decidido_por', x ->> 'desfeita_por'))))
      or exists (select 1
                   from (select d.ocorrencia_id as id from privado.denuncia_detalhe d where d.escondido_id = p_escondido
                         union
                         select (e.original ->> 'ocorrencia_id')::uuid from privado.conteudo_escondido e
                          where e.id = p_escondido and e.original ? 'ocorrencia_id') c
                   join public.ocorrencia s on s.tipo = 'suporte' and s.autor_id = p_operador
                    and starts_with(s.motivo, 'Encerramento da denúncia ' || c.id || ': '))
$$;

-- Quem tem relação com o caso é recusado. Devolve se quem julga já decidiu nele: aí o comando avisa e pede justificativa.
create function privado.exigir_quem_julga_a_reanalise(p_operador uuid, p_ocorrencia uuid, p_escondido uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  perform privado.exigir_sem_relacao_com_o_conteudo(p_operador, p_ocorrencia, p_escondido);
  return privado.ja_decidiu_no_caso(p_escondido, p_operador);
end $$;

-- ── O guardado ───────────────────────────────────────────────────────────────

-- Segue a regra das decisões "manter", contada desta, com as mesmas guardas. Devolve a partir de quando sai.
create function privado.original_apos_desfazer(p_escondido uuid)
returns timestamptz language plpgsql security definer set search_path to '' as $$
begin
  if privado.conteudo_ja_apagado(p_escondido) then
    return null;
  end if;
  return (select privado.vence_o_original(e.decisao, e.decidido_em) from privado.conteudo_escondido e where e.id = p_escondido);
end $$;

-- ── Os e-mails ───────────────────────────────────────────────────────────────

-- O que um aviso manda. Nulo: já saiu, a decisão mudou, o caso é separado ou não há para onde mandar (conta excluída).
create function privado.dados_do_aviso_desfeito(p_aviso uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  v_a     privado.aviso_da_reanalise_desfeita%rowtype;
  v_e     privado.conteudo_escondido%rowtype;
  v_email text;
begin
  select * into v_a from privado.aviso_da_reanalise_desfeita a where a.id = p_aviso;
  if not found or v_a.enviado_em is not null then
    return null;
  end if;
  select * into v_e from privado.conteudo_escondido e where e.id = v_a.escondido_id;
  if v_e.decisao is distinct from 'manter' or v_e.decidido_em is distinct from v_a.decidido_em or privado.conteudo_separado(v_e.id) then
    return null;
  end if;
  if v_a.lado = 'publicou' then
    -- quem_publicou não devolve conta excluída nem sem endereço.
    select u.email::text into v_email from public.usuario u where u.id = privado.quem_publicou(v_e.conteudo, v_e.referencia);
    if v_email is null then
      return null;
    end if;
    return jsonb_build_object('modelo', 'desfeita_publicou', 'para', v_email, 'conteudo', v_e.conteudo, 'motivo', v_e.decisao_motivo,
      'outro_bloqueio', v_a.outro_bloqueio,
      'inicio_em', (select v.inicio_em from public.vaga v where v_e.conteudo = 'texto_vaga' and v.id = v_e.referencia));
  end if;
  if privado.denuncia_separada(v_a.ocorrencia_id) then
    return null;
  end if;
  select u.email::text into v_email from public.ocorrencia o join public.usuario u on u.id = o.autor_id
   where o.id = v_a.ocorrencia_id and u.estado <> 'anonimizada';
  if v_email is null then
    select s.email into v_email from privado.aviso_sem_conta s where s.ocorrencia_id = v_a.ocorrencia_id;
  end if;
  if v_email is null then
    return null;
  end if;
  return jsonb_build_object('modelo', 'desfeita_denunciou', 'para', v_email, 'protocolo', v_a.ocorrencia_id, 'motivo', v_e.decisao_motivo,
    'outro_bloqueio', v_a.outro_bloqueio);
end $$;

-- Como o da reanálise: enquanto a reserva vale, outra leitura espera.
create function privado.reservar_aviso_desfeito(p_aviso uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_dados     jsonb;
  v_reservado timestamptz;
begin
  select a.reservado_ate into v_reservado from privado.aviso_da_reanalise_desfeita a where a.id = p_aviso for no key update;
  v_dados := privado.dados_do_aviso_desfeito(p_aviso);
  if v_dados is null then
    return null;
  end if;
  if v_reservado > privado.agora() then
    return jsonb_build_object('aguardar', true);
  end if;
  update privado.aviso_da_reanalise_desfeita a set reservado_ate = privado.agora() + interval '50 seconds' where a.id = p_aviso;
  return v_dados;
end $$;

-- Cria e enfileira os e-mails, e devolve o que cada um vai dizer. Sobre nome, a equipe manda à mão.
create function privado.avisar_reanalise_desfeita(p_escondido uuid, p_outro_bloqueio boolean, p_reanalise_em timestamptz)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_e     privado.conteudo_escondido%rowtype;
  v_id    uuid;
  v_dados jsonb;
  v_r     jsonb := '[]'::jsonb;
  r       record;
begin
  select * into v_e from privado.conteudo_escondido e where e.id = p_escondido;
  if v_e.conteudo = 'nome' then
    return v_r;
  end if;
  for r in
    select 'publicou'::text as lado, null::uuid as ocorrencia_id
    union all
    -- Só quem ouviu "houve violação" desta vez: quem contestou, e quem teve a decisão depois da última reanálise.
    select 'denunciou', d.ocorrencia_id from privado.denuncia_detalhe d
     where d.escondido_id = p_escondido
       and (exists (select 1 from privado.equipe_registro g where g.ocorrencia_id = d.ocorrencia_id and g.acao = 'contestacao_aceita'
                        and g.em >= p_reanalise_em)
            or d.email_decisao_em >= p_reanalise_em)
    order by 1 desc, 2
  loop
    insert into privado.aviso_da_reanalise_desfeita (escondido_id, lado, ocorrencia_id, decidido_em, outro_bloqueio)
    values (p_escondido, r.lado, r.ocorrencia_id, v_e.decidido_em, p_outro_bloqueio)
    returning id into v_id;
    v_dados := privado.dados_do_aviso_desfeito(v_id);
    if v_dados is null then
      delete from privado.aviso_da_reanalise_desfeita a where a.id = v_id;
    else
      -- O endereço fica no envio: a prévia não mostra o de ninguém.
      v_r := v_r || jsonb_build_array((v_dados - 'para') || jsonb_build_object('lado', case r.lado when 'publicou' then 'quem_publicou' else 'quem_denunciou' end));
      perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_desfeita', 'aviso_id', v_id));
    end if;
  end loop;
  return v_r;
end $$;

-- ── O comando ────────────────────────────────────────────────────────────────

create function privado.desfazer_reanalise(p_ocorrencia uuid, p_motivo text, p_operador uuid, p_justificativa text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_motivo  text;
  v_e       privado.conteudo_escondido%rowtype;
  v_agora   timestamptz := privado.agora();
  v_mesma   boolean;
  v_tem     boolean;
  v_codigos text[];
  v_exato   text;
  v_marca   bit(64);
  v_barrado boolean;
  v_outros  jsonb;
  v_emails  jsonb;
begin
  -- A linha fica presa: dois ao mesmo tempo, o segundo lê o que o primeiro gravou.
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = p_ocorrencia for no key update of e;
  if not found then
    select e.* into v_e from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = p_ocorrencia::text
     order by e.escondido_em desc limit 1 for no key update;
  end if;
  v_mesma := privado.exigir_quem_julga_a_reanalise(p_operador, p_ocorrencia, v_e.id);
  -- O motivo vai por e-mail: confere-se contra todas as denúncias do mesmo conteúdo.
  v_motivo := privado.conferir_motivo_da_decisao(p_motivo, array(select p_ocorrencia union select privado.denuncias_do_mesmo_conteudo(v_e.id)));
  if v_e.id is null or v_e.reanalise_em is null or v_e.decisao is distinct from 'retirar' then
    perform public.erro(409, 'sem_reanalise_para_desfazer');
  end if;
  if privado.conteudo_separado(v_e.id) or v_e.classificacao = 'crianca'
     or exists (select 1 from privado.denuncia_detalhe d join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and g.marca in ('indicio', 'sem_indicio')) then
    perform public.erro(409, 'caso_separado');
  end if;
  if privado.conteudo_validado(v_e.id) or privado.original_validado(v_e.id) then
    perform public.erro(409, 'conteudo_validado');
  end if;
  perform privado.recusar_pelo_mesmo_conteudo(v_e.id);
  -- Desfazer solta o bloqueio: ordem de autoridade em outro registro do mesmo conteúdo recusa.
  if exists (select 1 from privado.conteudo_escondido x where x.conteudo = v_e.conteudo and x.referencia = v_e.referencia
                and x.id <> v_e.id and privado.ordem_sobre_o_registro(x.id)) then
    perform public.erro(409, 'ordem_de_autoridade');
  end if;
  -- Sem o original não há como marcar a contestação: aí ela não é pedida.
  v_tem := not privado.conteudo_ja_apagado(v_e.id);
  if v_tem and not privado.contestacao_pendente(v_e.id) then
    perform public.erro(409, 'sem_contestacao_aberta');
  end if;
  -- O e-mail da reanálise está saindo agora: depois dele, para os dois avisos não se cruzarem.
  if v_e.email_reanalise_em is null and v_e.email_reanalise_reservado_ate > v_agora then
    perform public.erro(409, 'aguarde_o_envio');
  end if;
  v_codigos := array(select t.codigo from privado.codigo_de_texto t where t.escondido_id = v_e.id);
  select c.exato, c.marca into v_exato, v_marca
    from privado.codigo_do_caso k join privado.codigo_de_reenvio c on c.id = k.codigo_id where k.escondido_id = v_e.id;

  -- A classificação gravada só se troca como correção.
  perform set_config('frila.troca_de_classificacao', 'correcao', true);
  update privado.conteudo_escondido c
     set reanalises_desfeitas = c.reanalises_desfeitas || jsonb_strip_nulls(jsonb_build_object(
           'regra', c.regra_aplicada, 'motivo', c.decisao_motivo, 'decidido_em', c.decidido_em, 'decidido_por', c.decidido_por,
           'classificacao', c.classificacao, 'classificada_por', c.classificada_por, 'reanalise_em', c.reanalise_em,
           'email_reanalise_em', c.email_reanalise_em, 'desfeita_em', v_agora, 'desfeita_por', p_operador, 'porque', v_motivo,
           'justificativa_da_mesma_pessoa', case when v_mesma then nullif(btrim(p_justificativa), '') end,
           'justificativa_sem_contestacao', case when not v_tem then nullif(btrim(p_justificativa), '') end)),
         decisao = 'manter', regra_aplicada = null, decisao_motivo = v_motivo, decidido_em = v_agora, decidido_por = p_operador,
         classificacao = null, classificada_por = null, motivo_publico = false, aviso_de_apagamento_em = null,
         reanalise_em = null, email_reanalise_em = null, email_reanalise_reservado_ate = null,
         nao_voltou = c.nao_voltou - 'passou_em', original = c.original - 'passou_em'
   where c.id = v_e.id;
  perform set_config('frila.troca_de_classificacao', '', true);
  update privado.contestacao_da_retirada c set respondida_em = v_agora, respondida_por = p_operador
   where c.escondido_id = v_e.id and c.respondida_em is null;
  perform privado.equipe_registrar(p_ocorrencia, p_operador, 'reanalise_desfeita', v_motivo);

  -- Outro caso que confirmou violação no mesmo conteúdo continua valendo, com o bloqueio dele.
  v_outros := coalesce((
    select jsonb_agg(d.ocorrencia_id order by d.ocorrencia_id)
      from privado.conteudo_escondido x join privado.denuncia_detalhe d on d.escondido_id = x.id
     where x.conteudo = v_e.conteudo and x.referencia = v_e.referencia and x.id <> v_e.id and x.decisao = 'retirar'
       and not privado.conteudo_separado(x.id)), '[]');
  -- "Deixou de estar bloqueado" só se nada mais barra: outro caso, o mesmo texto, o mesmo arquivo de foto ou o conteúdo
  -- ainda fora do ar à espera de decisão.
  v_barrado := v_outros <> '[]'
    or exists (select 1 from privado.codigo_de_texto t where t.codigo = any (v_codigos))
    or v_exato is not null and privado.codigo_que_casa(array[v_exato], v_marca) is not null
    or exists (select 1 from privado.conteudo_escondido x where x.conteudo = v_e.conteudo and x.referencia = v_e.referencia
                  and x.id <> v_e.id and x.devolvido_em is null and x.decisao is distinct from 'manter');
  v_emails := privado.avisar_reanalise_desfeita(v_e.id, v_barrado, v_e.reanalise_em);

  return jsonb_build_object(
    'ocorrencia_id', p_ocorrencia, 'escondido_id', v_e.id, 'decisao', 'manter',
    'antes', jsonb_build_object('decisao', 'retirar', 'regra', v_e.regra_aplicada, 'motivo', v_e.decisao_motivo, 'decidido_em', v_e.decidido_em),
    'original_guardado', v_tem,
    'original_sai_a_partir_de', privado.original_apos_desfazer(v_e.id),
    'outros_casos_com_violacao', v_outros,
    'denuncias_abertas', privado.denuncias_abertas_do_conteudo(v_e.id),
    -- No próprio registro a ordem não recusa: o original segue guardado, e o bloqueio de reenvio cai.
    'ordem_de_autoridade_no_registro', privado.ordem_sobre_o_registro(v_e.id),
    -- Sobre nome não há peça publicada: vale a conta do nome, ou quem administra a casa.
    'conta_suspensa', exists (select 1 from public.usuario u
                               where u.estado = 'suspensa'
                                 and (u.id = privado.quem_publicou(v_e.conteudo, v_e.referencia)
                                   or v_e.conteudo = 'nome'
                                      and (u.id = v_e.referencia
                                        or exists (select 1 from public.membro_estabelecimento m
                                                    where m.estabelecimento_id = v_e.referencia and m.usuario_id = u.id
                                                      and m.papel = 'administrador')))),
    'mesma_pessoa', v_mesma,
    -- A conferência do motivo já recusa denúncia, contato e nome; esta palavra ela não pega, então só avisa.
    'motivo_cita_contestacao', privado.normalizar(v_motivo) ~ '(contest|reanalis|recurso)',
    'email_a_mao', v_e.conteudo = 'nome',
    'emails', v_emails);
end $$;

-- Sem o código da prévia, faz, mostra o que mudaria e desfaz.
create function privado.operacao_desfazer_reanalise(ocorrencia_id uuid, motivo text, operador_id uuid, confirmacao text default null,
                                                    justificativa text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_r      jsonb;
  v_codigo text;
begin
  begin
    v_r := privado.desfazer_reanalise(operacao_desfazer_reanalise.ocorrencia_id, operacao_desfazer_reanalise.motivo,
                                      operacao_desfazer_reanalise.operador_id, operacao_desfazer_reanalise.justificativa);
    -- Os pedidos de e-mail nascem com id novo a cada vez: ficam fora do código.
    v_codigo := left(md5((v_r - 'original_sai_a_partir_de')::text || operacao_desfazer_reanalise.motivo), 8);
    if operacao_desfazer_reanalise.confirmacao is distinct from v_codigo then
      raise exception 'falta_confirmar' using errcode = 'FR002';
    end if;
    if ((v_r ->> 'mesma_pessoa')::boolean or not (v_r ->> 'original_guardado')::boolean)
       and length(btrim(coalesce(operacao_desfazer_reanalise.justificativa, ''))) < 10 then
      perform public.erro(422, 'justificativa_insuficiente');
    end if;
  exception when sqlstate 'FR002' then
    return v_r || jsonb_build_object('confirmada', false, 'confirmacao', v_codigo);
  end;
  return (v_r - 'emails') || jsonb_build_object('confirmada', true);
end $$;

-- ── A contestação aceita confere o mesmo ─────────────────────────────────────

create or replace function privado.aceitar_contestacao(p_ocorrencia uuid, p_regra text, p_motivo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_regra  text := btrim(p_regra);
  v_motivo text;
  v_e      privado.conteudo_escondido%rowtype;
begin
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = p_ocorrencia for no key update of e;
  if not found then
    select e.* into v_e from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = p_ocorrencia::text
     order by e.escondido_em desc limit 1 for no key update;
  end if;
  perform privado.exigir_sem_relacao_com_o_conteudo(p_operador, p_ocorrencia, v_e.id);
  if v_regra is null or v_regra not in ('ofensa', 'discriminacao', 'conteudo_intimo', 'violencia', 'contato', 'golpe', 'dado_de_terceiro') then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  v_motivo := privado.conferir_motivo_da_decisao(p_motivo, array(select p_ocorrencia union select privado.denuncias_do_mesmo_conteudo(v_e.id)));
  if v_e.id is null or v_e.decisao is distinct from 'manter'
     or v_e.nao_voltou is null and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then
    perform public.erro(409, 'sem_retirada_para_contestar');
  end if;
  if privado.conteudo_separado(v_e.id)
     or exists (select 1 from privado.denuncia_detalhe d join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and g.marca in ('indicio', 'sem_indicio')) then
    perform public.erro(409, 'caso_separado');
  end if;
  perform privado.recusar_pelo_mesmo_conteudo(v_e.id);
  if not privado.contestacao_pendente(v_e.id) then
    perform public.erro(409, 'sem_contestacao_aberta');
  end if;
  -- A decisão anterior não tem mais o que mandar: um pedido dela ainda na fila se arquiva.
  update privado.conteudo_escondido c
     set decisao = 'retirar', regra_aplicada = v_regra, decisao_motivo = v_motivo, decidido_em = privado.agora(), decidido_por = p_operador,
         motivo_publico = false, email_decisao_em = coalesce(c.email_decisao_em, privado.agora()), aviso_de_apagamento_em = null,
         reanalise_em = privado.agora(), email_reanalise_em = null, email_reanalise_reservado_ate = null,
         nao_voltou = c.nao_voltou - 'passou_em', original = c.original - 'passou_em'
   where c.id = v_e.id;
  update privado.contestacao_da_retirada c set respondida_em = privado.agora(), respondida_por = p_operador
   where c.escondido_id = v_e.id and c.respondida_em is null;
  if v_e.conteudo <> 'nome' then
    perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_reanalise', 'escondido_id', v_e.id));
  end if;
  perform privado.equipe_registrar(p_ocorrencia, p_operador, 'contestacao_aceita', v_motivo);
  return jsonb_build_object('ocorrencia_id', p_ocorrencia, 'escondido_id', v_e.id, 'decisao', 'retirar', 'regra', v_regra,
           'guardado_ate_pelo_menos', privado.agora() + interval '6 months', 'email_a_mao', v_e.conteudo = 'nome',
           'denuncias_abertas', privado.denuncias_abertas_do_conteudo(v_e.id));
end $$;

-- Como antes, sem devolver o endereço.
create or replace function privado.operacao_aceitar_contestacao(ocorrencia_id uuid, regra text, motivo text, operador_id uuid,
                                                                confirmacao text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_r      jsonb;
  v_codigo text;
begin
  begin
    v_r := privado.aceitar_contestacao(operacao_aceitar_contestacao.ocorrencia_id, operacao_aceitar_contestacao.regra,
                                       operacao_aceitar_contestacao.motivo, operacao_aceitar_contestacao.operador_id);
    v_r := v_r || jsonb_build_object('emails', coalesce(
      (select jsonb_build_array((d.dados - 'para') || jsonb_build_object('lado', 'quem_publicou'))
         from (select privado.dados_do_email_da_reanalise((v_r ->> 'escondido_id')::uuid) as dados) d where d.dados is not null), '[]'));
    v_codigo := left(md5((v_r - 'guardado_ate_pelo_menos')::text || operacao_aceitar_contestacao.motivo), 8);
    if operacao_aceitar_contestacao.confirmacao is distinct from v_codigo then
      raise exception 'falta_confirmar' using errcode = 'FR002';
    end if;
  exception when sqlstate 'FR002' then
    return v_r || jsonb_build_object('confirmada', false, 'confirmacao', v_codigo);
  end;
  return (v_r - 'emails') || jsonb_build_object('confirmada', true);
end $$;

revoke all on function privado.denuncias_do_mesmo_conteudo(uuid), privado.denuncias_abertas_do_conteudo(uuid),
  privado.e_de_quem_publicou(uuid, uuid), privado.ordem_sobre_o_registro(uuid),
  privado.exigir_sem_relacao_com_o_conteudo(uuid, uuid, uuid), privado.recusar_pelo_mesmo_conteudo(uuid)
  from public, anon, authenticated;

revoke all on function privado.ja_decidiu_no_caso(uuid, uuid), privado.exigir_quem_julga_a_reanalise(uuid, uuid, uuid),
  privado.original_apos_desfazer(uuid), privado.dados_do_aviso_desfeito(uuid), privado.reservar_aviso_desfeito(uuid),
  privado.avisar_reanalise_desfeita(uuid, boolean, timestamptz), privado.desfazer_reanalise(uuid, text, uuid, text),
  privado.operacao_desfazer_reanalise(uuid, text, uuid, text, text) from public, anon, authenticated;
grant execute on function privado.operacao_desfazer_reanalise(uuid, text, uuid, text, text) to service_role;

-- O envio passa a conhecer o pedido novo. Cada troca conferida: texto diferente para a migração.
do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$if p_tipo = 'ma_fe' then$a$,
     $b$if p_tipo = 'decisao_desfeita' then
    return privado.reservar_aviso_desfeito(p_id);
  end if;
  if p_tipo = 'ma_fe' then$b$),
    ('privado.registrar_email_da_decisao(text,uuid)',
     $a$when 'pedido_de_dado' then null;$a$,
     $b$when 'pedido_de_dado' then null;
    when 'decisao_desfeita' then update privado.aviso_da_reanalise_desfeita a set enviado_em = coalesce(a.enviado_em, privado.agora()) where a.id = p_id;$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception 'reanalise_desfeita: trecho esperado não encontrado uma vez em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
