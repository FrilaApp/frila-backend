-- Aviso de imagem íntima ou violência contra a mulher por quem não tem conta (contrato 0.2.155), primeira parte: receber, localizar,
-- esconder e avisar a equipe. Os e-mails a quem avisou e os prazos de guarda vêm na migração seguinte, e só ela marca `sem_conta`.
--
-- A porta é a Edge Function notificar-conteudo, que confere a origem assinada e chama privado.notificar_conteudo. Nada aqui é
-- executável por anon ou authenticated.
--
--   * Quem avisa não é conta: ocorrencia.autor_id passa a aceitar nulo, só em denúncia. O que a pessoa informou fica em
--     privado.aviso_sem_conta.
--   * O conteúdo só sai do ar quando o que veio aponta para um perfil só, com o mesmo caminho de denunciar
--     (privado.esconder_pela_denuncia). Nada é adivinhado: nome tem de ser igual, e dois achados nunca escondem.
--   * Nenhum aviso é recusado por limite. O volume de uma mesma origem só avisa a equipe.
--
-- Volta: supabase/operacao/voltar-aviso-sem-conta.sql (não apaga aviso recebido).

select set_config('lock_timeout', '2s', true);

-- ── 1. A ocorrência sem autor, e o que a pessoa informou ──────────────────────

alter table public.ocorrencia alter column autor_id drop not null;
-- Sem conferir as linhas antigas nesta transação: a conferência vem na migração seguinte, sem segurar a tabela.
alter table public.ocorrencia
  add constraint ocorrencia_sem_autor_so_em_denuncia check (autor_id is not null or tipo = 'denuncia') not valid;
comment on column public.ocorrencia.autor_id is
  'Quem abriu. Nulo só na denúncia de quem não tem conta: quem avisou está em privado.aviso_sem_conta.';

create table privado.aviso_sem_conta (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  chave         uuid not null constraint aviso_sem_conta_chave unique,
  nome          text not null,
  email         text not null,
  conteudo      text not null constraint aviso_sem_conta_conteudo check (conteudo in
                  ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento', 'nome', 'nenhum', 'nao_sei')),
  perfil_tipo   text constraint aviso_sem_conta_perfil_tipo check (perfil_tipo in ('profissional', 'estabelecimento')),
  perfil_nome   text,
  regiao        text,
  link          text,
  achados       integer not null constraint aviso_sem_conta_achados check (achados >= 0),
  criado_em     timestamptz not null default privado.agora()
);
alter table privado.aviso_sem_conta enable row level security;
revoke all on privado.aviso_sem_conta from public, anon, authenticated;
comment on table privado.aviso_sem_conta is
  'O que a pessoa sem conta informou ao avisar. achados: quantos perfis o que veio apontou. Tem dado pessoal: nenhum papel do app lê, e quem publicou nunca sabe quem avisou.';

-- ── 2. Localizar sem adivinhar ────────────────────────────────────────────────

-- Uma linha por perfil que o que veio aponta. Nome igual, sem maiúscula, acento e pontuação: o inteiro ou o curto, como aparece no
-- app. Conta suspensa entra, porque o conteúdo dela pode seguir no ar. Sem o tipo, casa e pessoa de mesmo nome são duas linhas.
-- O nome é contado em toda a base ANTES da região: dois de mesmo nome continuam dois, e um só tem de ter a região confirmada.
-- O link só vale inteiro, num endereço do Frila, numa rota de vaga. A vaga encerrada continua apontando a casa dela.
create function privado.perfis_do_aviso(p_conteudo text, p_perfil_tipo text, p_perfil_nome text, p_regiao text, p_link text)
returns table (usuario_id uuid, estabelecimento_id uuid, vaga_id uuid)
language plpgsql stable security definer set search_path to '' as $$
declare
  v_nome    text := nullif(privado.normalizar(p_perfil_nome), '');
  v_regiao  text := nullif(privado.normalizar(p_regiao), '');
  v_trecho  text := substring(btrim(p_link) from
    '(?i)^(?:https://)?(?:www\.)?frilabr\.com(?::443)?/app/(?:v|vagas|painel/vagas)/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})/?(?:[?#]\S*)?$');
  v_vaga    uuid;
  v_casa    uuid;
begin
  if v_trecho is not null then
    select v.id, v.estabelecimento_id into v_vaga, v_casa from public.vaga v where v.id = v_trecho::uuid;
  end if;

  -- O link da vaga diz qual é o texto da vaga: o nome não muda isso.
  if p_conteudo = 'texto_vaga' and v_casa is not null and p_perfil_tipo is distinct from 'profissional' then
    return query select null::uuid, v_casa, v_vaga;
    return;
  end if;

  if v_nome is null then
    -- Sem nome, o link só aponta a casa.
    if v_casa is not null and p_perfil_tipo is distinct from 'profissional' then
      return query select null::uuid, v_casa, v_vaga;
    end if;
    return;
  end if;

  return query
    with achado as (
      select u.id as usuario, null::uuid as casa, null::uuid as vaga,
             v_regiao is null or p.atende_todo_df
             or exists (select 1 from public.profissional_regiao pr
                          join public.regiao_administrativa r on r.id = pr.regiao_id
                         where pr.profissional_id = p.id and privado.normalizar(r.nome) = v_regiao) as confere
        from public.profissional p
        join public.usuario u on u.id = p.usuario_id and u.estado <> 'anonimizada'
       where p_perfil_tipo is distinct from 'estabelecimento'
         and (privado.normalizar(u.nome) = v_nome or privado.normalizar(privado.nome_curto(u.nome)) = v_nome)
      union all
      -- Com o link, só a casa da vaga: o link diz de qual casa a pessoa fala.
      select null::uuid, e.id, case when e.id = v_casa then v_vaga end,
             v_regiao is null or privado.normalizar(e.regiao_administrativa) = v_regiao
        from public.estabelecimento e
       where p_perfil_tipo is distinct from 'profissional'
         and e.anonimizado_em is null
         and privado.normalizar(e.nome) = v_nome
         and (v_casa is null or e.id = v_casa)
    )
    select a.usuario, a.casa, a.vaga from achado a
     where (select count(*) from achado) > 1 or a.confere;
end $$;
comment on function privado.perfis_do_aviso(text, text, text, text, text) is
  'Os perfis que o aviso de quem não tem conta aponta, por link de vaga ou por nome igual. Só lê. Quem chama esconde apenas quando vem uma linha.';
revoke execute on function privado.perfis_do_aviso(text, text, text, text, text) from public, anon, authenticated;

-- ── 3. O aviso ────────────────────────────────────────────────────────────────

-- O endereço de quem avisou, ou nulo: o que não é endereço, e o que é reservado, não se guarda.
create function privado.endereco_de_origem(p_ip text)
returns inet language sql immutable set search_path to '' as $$
  select case when p_ip is not null and position('/' in p_ip) = 0 and pg_catalog.pg_input_is_valid(p_ip, 'inet')
               and not (p_ip::inet <<= any (array[
                     '0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16', '172.16.0.0/12', '192.0.0.0/24',
                     '192.0.2.0/24', '192.168.0.0/16', '198.18.0.0/15', '198.51.100.0/24', '203.0.113.0/24', '224.0.0.0/3',
                     '::/128', '::1/128', '::ffff:0:0/96', '2001:db8::/32', 'fc00::/7', 'fe80::/10', 'ff00::/8']::inet[]))
              then p_ip::inet end
$$;
revoke execute on function privado.endereco_de_origem(text) from public, anon, authenticated;

create function privado.notificar_conteudo(p_corpo jsonb, p_ip text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_chave_txt text := p_corpo ->> 'chave';
  v_chave     uuid;
  v_nome      text;
  v_email     text;
  v_papel     text;
  v_represent text;
  v_menor     text;
  v_motivo    text;
  v_conteudo  text;
  v_tipo      text;
  v_perfil    text;
  v_regiao    text;
  v_link      text;
  v_relato    text;
  v_campo     text;
  v_ip        inet := privado.endereco_de_origem(p_ip);
  v_achados   integer := 0;
  v_usuario   uuid;
  v_estab     uuid;
  v_vaga      uuid;
  v_esconde   boolean;
  v_fez       text;
  v_hoje      bigint;
  v_id        uuid;
begin
  -- Todos os campos são texto. Número, lista ou objeto no lugar é campo inválido.
  select c into v_campo
    from unnest(array['chave', 'nome', 'email', 'papel', 'representacao', 'parece_menor', 'motivo', 'conteudo', 'perfil_tipo',
                      'perfil_nome', 'regiao', 'link', 'relato']) with ordinality t(c, i)
   where coalesce(jsonb_typeof(p_corpo -> c), 'null') not in ('string', 'null')
   order by i limit 1;
  if v_campo is not null then
    return jsonb_build_object('status', 422, 'code', 'campo_invalido', 'details', v_campo);
  end if;

  if nullif(btrim(v_chave_txt), '') is null then
    return jsonb_build_object('status', 422, 'code', 'campo_obrigatorio', 'details', 'chave');
  end if;
  if not pg_catalog.pg_input_is_valid(v_chave_txt, 'uuid') then
    return jsonb_build_object('status', 422, 'code', 'campo_invalido', 'details', 'chave');
  end if;
  v_chave := v_chave_txt::uuid;

  -- Uma por vez na mesma chave: o mesmo aviso em dois envios juntos não vira dois.
  perform pg_advisory_xact_lock(hashtextextended('aviso sem conta ' || v_chave, 0));
  select a.ocorrencia_id into v_id from privado.aviso_sem_conta a where a.chave = v_chave;
  if found then
    return privado.recibo_do_aviso(v_id);
  end if;

  v_nome      := nullif(btrim(p_corpo ->> 'nome'), '');
  v_email     := nullif(btrim(p_corpo ->> 'email'), '');
  v_papel     := nullif(btrim(p_corpo ->> 'papel'), '');
  v_represent := nullif(btrim(p_corpo ->> 'representacao'), '');
  v_menor     := nullif(btrim(p_corpo ->> 'parece_menor'), '');
  v_motivo    := nullif(btrim(p_corpo ->> 'motivo'), '');
  v_conteudo  := nullif(btrim(p_corpo ->> 'conteudo'), '');
  v_tipo      := nullif(btrim(p_corpo ->> 'perfil_tipo'), '');
  v_perfil    := nullif(btrim(p_corpo ->> 'perfil_nome'), '');
  v_regiao    := nullif(btrim(p_corpo ->> 'regiao'), '');
  v_link      := nullif(btrim(p_corpo ->> 'link'), '');
  v_relato    := nullif(btrim(p_corpo ->> 'relato'), '');

  select c into v_campo
    from (values (1, 'nome', v_nome), (2, 'email', v_email), (3, 'papel', v_papel), (4, 'motivo', v_motivo),
                 (5, 'conteudo', v_conteudo), (6, 'relato', v_relato),
                 (7, 'representacao', case when v_papel = 'representante' then v_represent else '-' end)) t(i, c, v)
   where v is null
   order by i limit 1;
  if v_campo is not null then
    return jsonb_build_object('status', 422, 'code', 'campo_obrigatorio', 'details', v_campo);
  end if;

  v_campo := case
    when char_length(v_nome) not between 2 and 120 then 'nome'
    when char_length(v_email) > 254 or v_email !~ '^[^@[:space:]<>,;]+@[^@[:space:]<>,;]+\.[^@[:space:]<>,;]+$' then 'email'
    when v_papel not in ('vitima', 'representante', 'outra_pessoa') then 'papel'
    when v_represent is not null and (v_papel <> 'representante'
         or v_represent not in ('advogado', 'autoridade', 'responsavel_legal', 'pessoa_autorizada')) then 'representacao'
    when v_menor not in ('sim', 'nao', 'nao_sei') then 'parece_menor'
    when v_motivo not in ('conteudo_intimo', 'violencia_mulher') then 'motivo'
    when v_conteudo not in ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento', 'nome', 'nenhum', 'nao_sei') then 'conteudo'
    when v_tipo not in ('profissional', 'estabelecimento') then 'perfil_tipo'
    when char_length(v_perfil) > 120 then 'perfil_nome'
    when char_length(v_regiao) > 60 then 'regiao'
    when char_length(v_link) > 300 then 'link'
    when char_length(v_relato) not between 10 and 2000 then 'relato'
  end;
  if v_campo is not null then
    return jsonb_build_object('status', 422, 'code', 'campo_invalido', 'details', v_campo);
  end if;

  -- "Não é algo publicado no Frila" não tem o que localizar.
  if v_conteudo <> 'nenhum' then
    select count(*), (array_agg(x.usuario_id))[1], (array_agg(x.estabelecimento_id))[1], (array_agg(x.vaga_id))[1]
      into v_achados, v_usuario, v_estab, v_vaga
      from privado.perfis_do_aviso(v_conteudo, v_tipo, v_perfil, v_regiao, v_link) x;
    if v_achados <> 1 then
      v_usuario := null;
      v_estab   := null;
      v_vaga    := null;
    end if;
  end if;

  insert into public.ocorrencia (tipo, usuario_id, estabelecimento_id, motivo, relato, chave_cliente, criada_em)
  values ('denuncia', v_usuario, v_estab, v_motivo, v_relato, v_chave, privado.agora())
  returning id into v_id;

  insert into privado.aviso_sem_conta (ocorrencia_id, chave, nome, email, conteudo, perfil_tipo, perfil_nome, regiao, link, achados)
  values (v_id, v_chave, v_nome, v_email, v_conteudo, v_tipo, v_perfil, v_regiao, v_link, v_achados);

  -- "Não sei" não é um conteúdo: sem ele no detalhe, o prazo é o de urgente, e nada sai do ar sozinho.
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, papel, representacao, parece_menor, separada_em, ip)
  values (v_id, nullif(v_conteudo, 'nao_sei'), v_vaga, v_papel, v_represent, v_menor,
          case when v_menor = 'sim' then privado.agora() end, v_ip);
  if v_menor = 'sim' then
    perform privado.avisar_caso_separado(v_id);
  end if;
  v_esconde := v_achados = 1
    and (v_conteudo in ('foto_perfil', 'nome')
         or (v_conteudo = 'texto_perfil' and v_usuario is not null)
         or (v_conteudo = 'texto_vaga' and v_vaga is not null));
  perform pgmq.send('email', jsonb_build_object('tipo', 'denuncia', 'ocorrencia_id', v_id));
  if v_esconde and (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    v_fez := privado.esconder_pela_denuncia(v_id);
  end if;

  -- O conteúdo não saiu do ar: a equipe age agora. Um código por aviso, e outro quando há um perfil só, para quem abre agir rápido.
  if v_conteudo <> 'nenhum' and coalesce(v_fez, 'falhou') = 'falhou' then
    perform privado.emitir_alerta(
      case when v_achados = 1 then 'aviso_um_perfil_' else 'denuncia_urgente_' end || left(replace(v_id::text, '-', ''), 8), 1);
  end if;

  -- O volume de uma mesma origem só avisa.
  if v_ip is not null then
    select count(*) into v_hoje
      from public.ocorrencia o
      join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
     where o.tipo = 'denuncia' and o.autor_id is null and d.ip = v_ip
       and o.criada_em >= date_trunc('day', privado.agora() at time zone 'America/Sao_Paulo') at time zone 'America/Sao_Paulo';
    if v_hoje > 3 then
      perform privado.emitir_alerta('denuncias_urgentes_em_volume', v_hoje);
    end if;
  end if;

  return privado.recibo_do_aviso(v_id);
end $$;
comment on function privado.notificar_conteudo(jsonb, text) is
  'O aviso de quem não tem conta, chamado só pela Edge Function notificar-conteudo. Devolve {status, corpo} ou {status, code, details}. A resposta não diz se o perfil existe nem se o conteúdo saiu do ar. p_ip: o endereço que a função conferiu pela assinatura, ou nulo.';
revoke execute on function privado.notificar_conteudo(jsonb, text) from public, anon, authenticated;
grant  execute on function privado.notificar_conteudo(jsonb, text) to service_role;

-- A mesma resposta para o primeiro envio e para a repetição, tenha achado ou não.
create function privado.recibo_do_aviso(p_ocorrencia uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('status', 200, 'corpo', jsonb_build_object('protocolo', o.id, 'criada_em', o.criada_em))
    from public.ocorrencia o where o.id = p_ocorrencia
$$;
revoke execute on function privado.recibo_do_aviso(uuid) from public, anon, authenticated;

-- ── 4. O que lia o autor da denúncia ──────────────────────────────────────────
-- Cada função abaixo é a que estava no ar, com a troca dita no comentário dela. Privilégios e comentários continuam.

-- Quem avisa sem conta é reconhecido pelo e-mail: repetir depois de "manter" não esconde de novo sem fato novo.
CREATE OR REPLACE FUNCTION privado.decisao_anterior(p_ocorrencia uuid, p_escondido uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with decididas as (
    select k.id, k.decidido_em
      from privado.conteudo_escondido n
      join privado.conteudo_escondido k on k.conteudo = n.conteudo and k.referencia = n.referencia
     where n.id = p_escondido and not n.original ? 'ja_oculta'
       and not exists (select 1 from privado.denuncia_detalhe d where d.escondido_id = n.id)
       and k.decisao = 'manter' and k.voltou and k.impressao = privado.impressao_do_escondido(n.id)
  ), anteriores as (
    select k.id, k.decidido_em, privado.motivo_do_caso(o.id) as motivo, coalesce(o.autor_id::text, lower(s.email)) as quem, d.papel
      from decididas k
      join privado.denuncia_detalhe d on d.escondido_id = k.id
      join public.ocorrencia o on o.id = d.ocorrencia_id
      left join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
  )
  select a.id
    from anteriores a
    join public.ocorrencia o on o.id = p_ocorrencia and o.motivo = a.motivo
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    left join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
   -- Quem representa a pessoa exposta avisa por ela. O caso separado sempre esconde.
   where d.separada_em is null
     and (d.papel is null or d.papel = 'outra_pessoa'
          or exists (select 1 from anteriores x where x.quem = coalesce(o.autor_id::text, lower(s.email)) and x.papel in ('vitima', 'representante')))
   order by a.decidido_em desc
   limit 1
$function$;

-- Quem avisou sem conta também entra na lista de quem falta responder, pelo e-mail do aviso.
CREATE OR REPLACE FUNCTION privado.denuncias_a_responder()
 RETURNS TABLE(ocorrencia_id uuid, motivo text, criada_em timestamp with time zone, analise_ate timestamp with time zone, responder_ate date, para text, conta_excluida boolean, informacao_pedida_em timestamp with time zone, automatico_nao_saiu boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select o.id, o.motivo, o.criada_em, privado.denuncia_decidir_ate(o.id), privado.prazo_de_resposta(o.criada_em),
         case when o.autor_id is null then s.email when u.estado <> 'anonimizada' then u.email end, coalesce(u.estado = 'anonimizada', false), d.informacao_pedida_em,
         privado.denuncia_automatico_nao_saiu(o.id)
    from public.ocorrencia o
    left join public.usuario u on u.id = o.autor_id
    left join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.tipo = 'denuncia' and o.resolvido_em is not null
     and d.respondida_em is null and d.modelo_da_resposta is distinct from 'sem_resposta_conta_excluida'
     and not privado.denuncia_separada(o.id)
     and not privado.denuncia_avisada_por_email(o.id)
   order by o.motivo in ('risco_seguranca', 'assedio', 'discriminacao', 'violencia_mulher', 'conteudo_intimo') desc, o.criada_em, o.id
$function$;

-- Sem conta, o nome é o que a pessoa escreveu no aviso.
CREATE OR REPLACE FUNCTION privado.equipe_mostrar_quem_denunciou(p_conta uuid, p_sessao uuid, p_corpo jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v    jsonb;
  v_oc uuid;
  o    public.ocorrencia%rowtype;
begin
  v := privado.equipe_porta_do_caso(p_conta, p_sessao, p_corpo, '{id,motivo}');
  if v is not null then return v; end if;
  v_oc := (p_corpo ->> 'id')::uuid;
  if p_corpo ->> 'motivo' not in ('entender_relato', 'saber_se_repete', 'outro') then
    return privado.equipe_recusa(422, 'campo_invalido', 'motivo');
  end if;
  select * into o from public.ocorrencia x where x.id = v_oc for no key update;
  -- Na contestação quem pediu é a própria pessoa: não há quem denunciou.
  if o.tipo <> 'denuncia' then
    return privado.equipe_recusa(422, 'campo_invalido', 'id');
  end if;

  insert into privado.equipe_caso (ocorrencia_id) values (v_oc) on conflict (ocorrencia_id) do nothing;
  perform 1 from privado.equipe_caso c where c.ocorrencia_id = v_oc for update;
  if o.resolvido_em is not null then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_encerrado');
  end if;
  if (select d.com from privado.equipe_dono(v_oc) d) is distinct from p_conta then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_nao_esta_com_voce');
  end if;

  update privado.equipe_caso c set parado_desde = privado.agora(), contador = c.contador + 1 where c.ocorrencia_id = v_oc;
  perform privado.equipe_registrar(v_oc, p_conta, 'mostrar_quem_denunciou', p_corpo ->> 'motivo');
  return privado.equipe_ok(jsonb_build_object('nome',
    coalesce((select u.nome from public.usuario u where u.id = o.autor_id and u.estado <> 'anonimizada'),
             (select s.nome from privado.aviso_sem_conta s where s.ocorrencia_id = o.id))));
end $function$;

-- O motivo da decisão também não pode dizer o nome de quem avisou sem conta.
CREATE OR REPLACE FUNCTION privado.conferir_motivo_da_decisao(p_motivo text, p_ocorrencias uuid[])
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_motivo text := rtrim(btrim(regexp_replace(p_motivo, '\s+', ' ', 'g')), ' .');
  v_liso   text := ' ' || privado.normalizar(p_motivo) || ' ';
begin
  if v_motivo is null or v_motivo = '' then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if length(v_motivo) > 500 then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  -- Uma lista de palavras não pega tudo: quem decide ainda lê o texto pronto antes de confirmar.
  if v_liso ~ ' (denunci|vitima|queix|notific|report(ad|ou|aram)|reclam(ou|aram|ac)|avis(ou|aram|ad[oa])|pedi(u|ram) )'
     or v_liso ~ 'receb(emos|eu) (um |uma |o |a |seu )?(aviso|pedido|relato)|(mulher|pessoa|moca|menina|homem) expost|violencia contra (a )?mulher' then
    perform public.erro(422, 'motivo_revela', 'denuncia');
  end if;
  if not privado.texto_sem_contato_ou_pix(v_motivo) then
    perform public.erro(422, 'motivo_revela', 'contato');
  end if;
  -- As pessoas, por qualquer parte do nome; as casas, pelo nome inteiro.
  if exists (
    select 1
      from public.ocorrencia o
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
      left join privado.conteudo_escondido e on e.id = d.escondido_id
      join public.usuario u on u.id in (o.autor_id, o.usuario_id, privado.quem_publicou(e.conteudo, e.referencia))
     cross join lateral regexp_split_to_table(privado.normalizar(u.nome), ' ') n (parte)
     where o.id = any (p_ocorrencias) and length(n.parte) >= 3 and n.parte not in ('das', 'dos') and v_liso like '% ' || n.parte || ' %'
  ) or exists (
    select 1
      from public.ocorrencia o
      join public.estabelecimento c on c.id = o.estabelecimento_id
        or c.id in (select m.estabelecimento_id from public.membro_estabelecimento m where m.usuario_id = o.autor_id)
     where o.id = any (p_ocorrencias) and length(privado.normalizar(c.nome)) >= 3 and v_liso like '% ' || privado.normalizar(c.nome) || ' %'
  ) then
    perform public.erro(422, 'motivo_revela', 'nome');
  end if;
  if exists (
    select 1
      from privado.aviso_sem_conta s
     cross join lateral regexp_split_to_table(privado.normalizar(s.nome), ' ') n (parte)
     where s.ocorrencia_id = any (p_ocorrencias) and length(n.parte) >= 3 and n.parte not in ('das', 'dos') and v_liso like '% ' || n.parte || ' %'
  ) then
    perform public.erro(422, 'motivo_revela', 'nome');
  end if;
  if exists (
    select 1
      from public.ocorrencia o
     cross join lateral (select regexp_split_to_array(privado.normalizar(o.relato), ' ') as p) w
     cross join lateral generate_series(1, cardinality(w.p) - 5) n
     where o.id = any (p_ocorrencias) and v_liso like '% ' || array_to_string(w.p[n:n + 5], ' ') || ' %'
  ) then
    perform public.erro(422, 'motivo_revela', 'relato');
  end if;
  return v_motivo;
end $function$;

-- Quem da equipe avisou sem estar logado também não decide o próprio aviso.
CREATE OR REPLACE FUNCTION privado.tem_relacao_com_a_denuncia(p_ocorrencia uuid, p_usuario uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.ocorrencia o
     where o.id = p_ocorrencia
       and (p_usuario in (o.autor_id, o.usuario_id)
            or exists (select 1 from privado.aviso_sem_conta s join public.usuario u on lower(u.email::text) = lower(s.email)
                        where s.ocorrencia_id = o.id and u.id = p_usuario)
            or exists (
              select 1 from public.membro_estabelecimento m
               where m.usuario_id = p_usuario
                 and (m.estabelecimento_id = o.estabelecimento_id
                      or m.estabelecimento_id in (select v.estabelecimento_id from public.turno t
                                                    join public.posicao p on p.id = t.posicao_id
                                                    join public.vaga v on v.id = p.vaga_id
                                                   where t.id = o.turno_id)
                      or m.estabelecimento_id in (select c.estabelecimento_id from public.chamada c where c.id = o.chamada_id)
                      or m.estabelecimento_id in (select a.estabelecimento_id from public.membro_estabelecimento a where a.usuario_id = o.autor_id)))))
$function$;

-- Má-fé é sobre a conta: aviso sem conta não tem uma, e o e-mail não teria para onde ir.
CREATE OR REPLACE FUNCTION privado.aplicar_ma_fe(ocorrencia_id uuid, motivo text, operador_id uuid, reconhecer boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id     uuid := aplicar_ma_fe.ocorrencia_id;
  v_op     uuid := aplicar_ma_fe.operador_id;
  v_sim    boolean := coalesce(aplicar_ma_fe.reconhecer, true);
  v_agora  timestamptz := privado.agora();
  v_motivo text;
  v_o      public.ocorrencia%rowtype;
  v_antes  timestamptz;
  v_ate    timestamptz;
begin
  if v_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'ocorrencia_id');
  end if;
  perform pg_advisory_xact_lock(hashtextextended('ma-fe ' || o.autor_id, 0)) from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia';
  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_o.autor_id is null then
    perform public.erro(409, 'denuncia_sem_conta');
  end if;
  if v_sim = exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_id and d.ma_fe_em is not null) then
    return jsonb_build_object('ocorrencia_id', v_id, 'ma_fe', v_sim, 'mudou', false);
  end if;

  if v_sim then
    -- O aviso fala do efeito automático, que só existe com a chave ligada. Desfazer vale sempre.
    if not (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
      perform public.erro(409, 'denuncia_urgente_desligada');
    end if;
    -- Só depois da análise, e nunca na denúncia que a equipe confirmou: retirou o conteúdo, ocultou a vaga ou o texto, ou anulou a falta.
    if v_o.resolvido_em is null then
      perform public.erro(409, 'denuncia_aberta');
    end if;
    if privado.denuncia_separada(v_id) then
      perform public.erro(409, 'caso_separado');
    end if;
    if v_o.resultado is distinct from 'Denúncia analisada e encerrada pela Equipe Frila.'
       or exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id and e.decisao = 'retirar') then
      perform public.erro(409, 'denuncia_confirmada');
    end if;
    -- Ocultar não encerra a denúncia, então o resultado não conta que a equipe agiu: a da casa cuja vaga está fora do ar também
    -- não vira má-fé. Na dúvida, protege quem denunciou.
    if exists (select 1 from (select (privado.vaga_da_denuncia(v_id) #>> '{vaga,id}')::uuid as id) v
                where privado.vaga_oculta(v.id) or privado.texto_da_vaga_oculto(v.id)) then
      perform public.erro(409, 'denuncia_confirmada', 'vaga_oculta');
    end if;
  end if;
  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);
  -- Com a chave desligada, nenhuma foto sai do ar sozinha: não há efeito que volte ou continue fora.
  if not v_sim and (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    v_antes := privado.sem_automatico_ate(v_o.autor_id);
  end if;

  insert into privado.denuncia_detalhe as d (ocorrencia_id, ma_fe_em, ma_fe_motivo) values (v_id, case when v_sim then v_agora end, v_motivo)
  on conflict on constraint denuncia_detalhe_pkey do update set ma_fe_em = excluded.ma_fe_em, ma_fe_motivo = excluded.ma_fe_motivo;
  if v_antes is not null then
    v_ate := privado.sem_automatico_ate(v_o.autor_id);
  end if;
  update privado.denuncia_detalhe d
     set ma_fe_desfeita = case when v_sim then null when v_antes is null then 'nenhum' when v_ate is null then 'voltou' else 'continua' end, ma_fe_desfeita_ate = v_ate
   where d.ocorrencia_id = v_id;
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', v_op, case when v_sim then 'Má-fé reconhecida, denúncia ' else 'Má-fé desfeita, denúncia ' end || v_id || ': ' || v_motivo,
          v_agora, v_agora, 'Registro interno da Equipe Frila.');
  perform pgmq.send('email', jsonb_build_object('tipo', 'ma_fe', 'ocorrencia_id', v_id));
  return jsonb_build_object('ocorrencia_id', v_id, 'ma_fe', v_sim, 'mudou', true, 'em_90_dias', privado.denuncias_de_ma_fe(v_o.autor_id),
                            'sem_automatico_ate', privado.sem_automatico_ate(v_o.autor_id),
                            'emails', coalesce((select jsonb_build_array((x.dados - 'para') || '{"lado": "quem_denunciou"}') from (select privado.dados_do_email_da_ma_fe(v_id) as dados) x where x.dados is not null), '[]'::jsonb));
end $function$;

-- Aviso sem conta tem para onde responder: não cabe "conta excluída".
CREATE OR REPLACE FUNCTION privado.operacao_registrar_resposta_de_denuncia(ocorrencia_id uuid, modelo text, operador_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id     uuid := operacao_registrar_resposta_de_denuncia.ocorrencia_id;
  v_modelo text := pg_catalog.btrim(operacao_registrar_resposta_de_denuncia.modelo);
  v_op     uuid := operacao_registrar_resposta_de_denuncia.operador_id;
  v_o      public.ocorrencia%rowtype;
  v_d      privado.denuncia_detalhe%rowtype;
  v_agora  timestamptz := privado.agora();
begin
  if v_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'ocorrencia_id');
  end if;
  if v_modelo is null or v_modelo not in ('F1', 'F2', 'F3', 'automatico_a_mao', 'sem_resposta_conta_excluida') then
    perform public.erro(422, 'campo_invalido', 'modelo');
  end if;
  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if privado.denuncia_separada(v_id) then
    perform public.erro(409, 'caso_separado');
  end if;
  if privado.denuncia_avisada_por_email(v_id) then
    perform public.erro(409, 'ja_avisada_por_email');
  end if;
  -- F3 pede informação com o caso aberto; os outros respondem ou dão baixa no que já foi encerrado.
  if v_modelo = 'F3' and v_o.resolvido_em is not null then
    perform public.erro(409, 'denuncia_encerrada');
  elsif v_modelo <> 'F3' and v_o.resolvido_em is null then
    perform public.erro(409, 'denuncia_aberta');
  end if;

  -- O primeiro registro vale: o prazo conta dele.
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = v_id;
  if (v_modelo = 'F3' and v_d.informacao_pedida_em is not null)
     or (v_modelo <> 'F3' and (v_d.respondida_em is not null or v_d.modelo_da_resposta is not distinct from 'sem_resposta_conta_excluida')) then
    return jsonb_build_object('ocorrencia_id', v_id, 'ja_estava_registrada', true,
                              'modelo', case when v_modelo = 'F3' then 'F3' else v_d.modelo_da_resposta end,
                              'registrada_em', case when v_modelo = 'F3' then v_d.informacao_pedida_em else v_d.respondida_em end);
  end if;
  -- Com o automático que não saiu, o texto é o dele, e não F1 nem F2.
  if v_modelo in ('F1', 'F2') and privado.denuncia_automatico_nao_saiu(v_id) then
    perform public.erro(409, 'automatico_nao_saiu');
  elsif v_modelo = 'automatico_a_mao' and not privado.denuncia_automatico_nao_saiu(v_id) then
    perform public.erro(409, 'sem_automatico');
  end if;
  if v_modelo = 'sem_resposta_conta_excluida'
     and (v_o.autor_id is null
          or exists (select 1 from public.usuario u where u.id = v_o.autor_id and u.estado <> 'anonimizada')) then
    perform public.erro(409, 'conta_ativa');
  end if;

  insert into privado.denuncia_detalhe as d (ocorrencia_id, modelo_da_resposta, respondida_por, respondida_em, informacao_pedida_em)
  values (v_id, v_modelo, v_op, case when v_modelo in ('F1', 'F2', 'automatico_a_mao') then v_agora end, case when v_modelo = 'F3' then v_agora end)
  on conflict on constraint denuncia_detalhe_pkey do update
    set modelo_da_resposta = excluded.modelo_da_resposta, respondida_por = excluded.respondida_por, respondida_em = excluded.respondida_em,
        informacao_pedida_em = coalesce(d.informacao_pedida_em, excluded.informacao_pedida_em);

  return jsonb_build_object('ocorrencia_id', v_id, 'ja_estava_registrada', false, 'modelo', v_modelo, 'registrada_em', v_agora);
end $function$;

-- A marca de fora do arquivo é do arquivo de quem abriu: sem conta não há arquivo, e a coluna não aceita nulo.
CREATE OR REPLACE FUNCTION privado.levar_marca_a_vaga()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.ocorrencia_id is null then
    return null;
  end if;
  perform privado.ligar_as_separadas('texto_vaga', new.vaga_id);
  if privado.levar_marca_pendente('texto_vaga', new.vaga_id) then
    insert into privado.ocorrencia_fora_do_arquivo (ocorrencia_id, marcada_por)
    select o.id, o.autor_id from public.ocorrencia o where o.id = new.ocorrencia_id and o.autor_id is not null
    on conflict do nothing;
  end if;
  return null;
end $function$;

-- A nota sobre a foto também não pode dizer o nome de quem avisou sem conta sobre o dono dela.
CREATE OR REPLACE FUNCTION privado.conferir_nota_da_foto(p_nota text, p_midia uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_nota text := nullif(btrim(regexp_replace(coalesce(p_nota, ''), '\s+', ' ', 'g')), '');
  v_liso text;
begin
  if v_nota is null then
    return null;
  end if;
  if length(v_nota) > 200 then
    perform public.erro(422, 'campo_invalido', 'nota');
  end if;
  if not privado.texto_sem_contato_ou_pix(v_nota) then
    perform public.erro(422, 'motivo_revela', 'contato');
  end if;
  v_liso := ' ' || privado.normalizar(v_nota) || ' ';
  if v_liso ~ ' (casos?|protocolo|denunci[a-z]*) ' or v_nota ~* '\m[0-9a-f]{8}\M' then
    perform public.erro(422, 'motivo_revela', 'caso');
  end if;
  if exists (
    select 1 from privado.midia m
      join public.usuario u on u.id = m.dono_usuario_id
        or u.id in (select o.autor_id from public.ocorrencia o where o.tipo = 'denuncia' and o.midia_id = m.id)
        or u.id in (select x.usuario_id from public.membro_estabelecimento x where x.estabelecimento_id = m.estabelecimento_id)
     cross join lateral regexp_split_to_table(privado.normalizar(u.nome), ' ') n (parte)
     where m.id = p_midia and length(n.parte) >= 3 and n.parte not in ('das', 'dos') and v_liso like '% ' || n.parte || ' %'
  ) or exists (
    select 1 from privado.midia m join public.estabelecimento e on e.id = m.estabelecimento_id
     where m.id = p_midia and length(privado.normalizar(e.nome)) >= 3 and v_liso like '% ' || privado.normalizar(e.nome) || ' %'
  ) then
    perform public.erro(422, 'motivo_revela', 'nome');
  end if;
  if exists (
    select 1
      from privado.midia m
      join public.ocorrencia o on o.estabelecimento_id = m.estabelecimento_id
        or (m.estabelecimento_id is null and o.usuario_id = m.dono_usuario_id)
      join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
     cross join lateral regexp_split_to_table(privado.normalizar(s.nome), ' ') n (parte)
     where m.id = p_midia and length(n.parte) >= 3 and n.parte not in ('das', 'dos') and v_liso like '% ' || n.parte || ' %'
  ) then
    perform public.erro(422, 'motivo_revela', 'nome');
  end if;
  return v_nota;
end $function$;
