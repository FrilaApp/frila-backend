-- Área da equipe, parte 1: quem entra, o código próprio, o termo, a fila, assumir, passar, o caso só para leitura e o registro de
-- abertura. Contrato 0.2.152. Quem responde é a Edge Function `equipe`, que só confere o token e chama as funções daqui; a regra mora aqui.
--
-- Regras:
-- - a lista é própria (não é privado.conta_equipe) e nasce vazia; quem entra e sai dela, por supabase/operacao;
-- - cada chamada confere: lista, conta ativa e que não seja de demonstração, sessão ainda aberta no Auth, aparelho confirmado,
--   nenhuma senha pendente, código de menos de 12 h, chamada há menos de 30 min, termo da versão que vale, e se a pessoa é parte do caso;
-- - relato, conteúdo e nomes só para quem está com o caso; e-mail, telefone, CPF, CNPJ, nascimento e endereço não saem nunca;
-- - cada entrega de relato, de conteúdo ou do nome de quem denunciou fica num registro que a área não apaga, por 5 anos;
-- - nenhuma recusa levanta exceção: a contagem de tentativas e o registro têm de sobreviver a ela.
--
-- Volta: tirar a função `equipe` do ar. As tabelas e as funções podem ficar; nada fora desta área as lê.

select set_config('lock_timeout', '2s', true);

-- ── 1. Quem está na área ───────────────────────────────────────────────────────

create table privado.equipe_area (
  id             bigint generated always as identity primary key,
  usuario_id     uuid not null,
  quem           text not null,
  entrou_em      timestamptz not null default privado.agora(),
  posto_por      uuid not null,
  motivo_entrada text not null constraint equipe_area_motivo_entrada check (length(btrim(motivo_entrada)) between 3 and 500),
  primeira       boolean not null default false,
  saiu_em        timestamptz,
  tirado_por     uuid,
  motivo_saida   text constraint equipe_area_motivo_saida check (length(btrim(motivo_saida)) between 3 and 500),
  constraint equipe_area_saida check ((saiu_em is null) = (tirado_por is null) and (saiu_em is null) = (motivo_saida is null))
);
create unique index equipe_area_uma_ativa on privado.equipe_area (usuario_id) where saiu_em is null;
comment on table privado.equipe_area is
  'Quem entra na área da equipe. Nasce vazia; entra e sai pelos comandos de operação. Sair marca saiu_em; a linha, com o nome, sai 5 anos depois da saída.';

create table privado.equipe_codigo (
  usuario_id    uuid primary key,
  resumo        text,
  expira_em     timestamptz,
  erros         smallint not null default 0,
  pedido_em     timestamptz,
  janela_desde  timestamptz,
  pedidos       smallint not null default 0,
  bloqueado_ate timestamptz
);
comment on table privado.equipe_codigo is
  'O código de entrada da área, um por conta: só o resumo, com validade, erros e pedidos. Os limites são por conta.';

create table privado.equipe_sessao (
  usuario_id    uuid not null,
  sessao_id     uuid not null,
  confirmada_em timestamptz not null,
  ultima_em     timestamptz not null,
  primary key (usuario_id, sessao_id)
);
comment on table privado.equipe_sessao is 'Sessões que passaram pelo código. Vale 12 h da confirmação e 30 min sem chamada.';

create table privado.equipe_termo_aceite (
  usuario_id uuid not null,
  versao     text not null,
  aceito_em  timestamptz not null default privado.agora(),
  primary key (usuario_id, versao)
);

create table privado.equipe_caso (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  com           uuid,
  assumido_em   timestamptz,
  parado_desde  timestamptz,
  contador      bigint not null default 0,
  constraint equipe_caso_com check ((com is null) = (assumido_em is null) and (com is null) = (parado_desde is null))
);
comment on table privado.equipe_caso is 'Com quem está cada caso. A posse vence pelo prazo, sem tarefa que a solte.';

create table privado.equipe_passagem (
  id            bigint generated always as identity primary key,
  ocorrencia_id uuid not null references public.ocorrencia (id) on delete cascade,
  usuario_id    uuid not null,
  por_que       text not null constraint equipe_passagem_por_que check (por_que in ('conheco', 'sem_tempo', 'outro')),
  texto         text constraint equipe_passagem_texto check (texto is null or length(texto) <= 500),
  em            timestamptz not null default privado.agora()
);
create index equipe_passagem_por_caso on privado.equipe_passagem (ocorrencia_id, usuario_id);

create table privado.equipe_acao (
  usuario_id    uuid not null,
  chave         uuid not null,
  ocorrencia_id uuid not null references public.ocorrencia (id) on delete cascade,
  acao          text not null,
  recusa        text,
  em            timestamptz not null default privado.agora(),
  primary key (usuario_id, chave)
);
create index equipe_acao_por_caso on privado.equipe_acao (ocorrencia_id, usuario_id);
comment on table privado.equipe_acao is 'Cada ação enviada, pela chave: repetida, devolve o resultado da primeira.';

create table privado.equipe_registro (
  id            bigint generated always as identity primary key,
  usuario_id    uuid not null,
  quem          text not null,
  ocorrencia_id uuid not null,
  em            timestamptz not null default privado.agora(),
  acao          text not null constraint equipe_registro_acao check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou')),
  motivo        text
);
create index equipe_registro_por_caso on privado.equipe_registro (ocorrencia_id);
comment on table privado.equipe_registro is
  'Quem abriu o quê na área da equipe, sem o relato. 5 anos. Não muda nem se apaga antes, e guarda o nome para dizer quem foi.';

create function privado.equipe_registro_so_vence()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if tg_op = 'DELETE' and old.em < privado.agora() - interval '5 years' then
    return old;
  end if;
  raise exception 'o registro da área da equipe não muda nem se apaga' using errcode = '55000';
end $$;
create trigger equipe_registro_so_vence before update or delete on privado.equipe_registro
  for each row execute function privado.equipe_registro_so_vence();
create trigger equipe_registro_sem_truncar before truncate on privado.equipe_registro
  for each statement execute function privado.equipe_registro_so_vence();

alter table privado.equipe_area enable row level security;
alter table privado.equipe_codigo enable row level security;
alter table privado.equipe_sessao enable row level security;
alter table privado.equipe_termo_aceite enable row level security;
alter table privado.equipe_caso enable row level security;
alter table privado.equipe_passagem enable row level security;
alter table privado.equipe_acao enable row level security;
alter table privado.equipe_registro enable row level security;
revoke all on privado.equipe_area, privado.equipe_codigo, privado.equipe_sessao, privado.equipe_termo_aceite, privado.equipe_caso,
  privado.equipe_passagem, privado.equipe_acao, privado.equipe_registro from public, anon, authenticated, service_role;

-- ── 2. A porta ─────────────────────────────────────────────────────────────────

create function privado.equipe_termo_versao()
returns text language sql immutable set search_path to '' as $$ select '2026-12-26'::text $$;

create function privado.equipe_na_area(p_conta uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.equipe_area a join public.usuario u on u.id = a.usuario_id
                  where a.usuario_id = p_conta and a.saiu_em is null and u.estado = 'ativa'
                    and not privado.eh_conta_demonstracao_auth(u.id))
$$;

create function privado.equipe_nome(p_conta uuid)
returns text language sql stable security definer set search_path to '' as $$
  select split_part(btrim(u.nome), ' ', 1) from public.usuario u where u.id = p_conta
$$;

create function privado.equipe_sessao_valida(p_conta uuid, p_sessao uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.equipe_sessao s
                  where s.usuario_id = p_conta and s.sessao_id = p_sessao
                    and s.confirmada_em > privado.agora() - interval '12 hours'
                    and s.ultima_em > privado.agora() - interval '30 minutes')
$$;

create function privado.equipe_recusa(p_status int, p_codigo text, p_detalhe text default null)
returns jsonb language sql immutable set search_path to '' as $$
  select jsonb_build_object('status', p_status, 'code', p_codigo, 'details', p_detalhe)
$$;

create function privado.equipe_ok(p_corpo jsonb)
returns jsonb language sql immutable set search_path to '' as $$
  select jsonb_build_object('status', 200, 'corpo', p_corpo)
$$;

-- Nulo quando pode passar. Toda chamada de quem está na lista conta como atividade, enquanto a entrada vale.
create function privado.equipe_porta(p_conta uuid, p_sessao uuid, p_exige_codigo boolean, p_exige_termo boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_vale boolean;
begin
  -- A função fala direto com o banco, sem a guarda que o PostgREST põe em toda requisição. A mesma conferência é feita aqui, e
  -- quem falha nela está fora: saiu da conta ou trocou a senha (a sessão some do Auth), não confirmou o aparelho ou deve a senha.
  if p_conta is null or p_sessao is null or not privado.equipe_na_area(p_conta)
     or not exists (select 1 from auth.sessions s
                     where s.id = p_sessao and s.user_id = p_conta and (s.not_after is null or s.not_after > privado.agora()))
     or not privado.sessao_tem_dispositivo_verificado(p_sessao, p_conta)
     or privado.usuario_precisa_definir_senha(p_conta, p_sessao) then
    return jsonb_build_object('status', 404, 'fora', true);
  end if;
  v_vale := privado.equipe_sessao_valida(p_conta, p_sessao);
  if v_vale then
    update privado.equipe_sessao s set ultima_em = privado.agora() where s.usuario_id = p_conta and s.sessao_id = p_sessao;
  else
    delete from privado.equipe_sessao s where s.usuario_id = p_conta and s.sessao_id = p_sessao;
  end if;
  if p_exige_codigo and not v_vale then
    return privado.equipe_recusa(403, 'sem_permissao', 'precisa_codigo');
  end if;
  if p_exige_termo and not exists (select 1 from privado.equipe_termo_aceite t
                                    where t.usuario_id = p_conta and t.versao = privado.equipe_termo_versao()) then
    return privado.equipe_recusa(403, 'sem_permissao', 'termo_pendente');
  end if;
  return null;
end $$;

-- Confere o corpo: objeto, sem campo de fora, com os obrigatórios. Nulo quando está certo.
create function privado.equipe_campos(p_corpo jsonb, p_obrigatorios text[], p_opcionais text[] default '{}')
returns jsonb language plpgsql immutable set search_path to '' as $$
declare
  v_campo text;
begin
  if p_corpo is null or jsonb_typeof(p_corpo) <> 'object' then
    return privado.equipe_recusa(422, 'campo_invalido', 'corpo');
  end if;
  select k into v_campo from jsonb_object_keys(p_corpo) k
   where k <> all (p_obrigatorios || p_opcionais) order by k limit 1;
  if v_campo is not null then
    return privado.equipe_recusa(422, 'campo_invalido', v_campo);
  end if;
  foreach v_campo in array p_obrigatorios loop
    if coalesce(jsonb_typeof(p_corpo -> v_campo), 'null') = 'null' then
      return privado.equipe_recusa(422, 'campo_obrigatorio', v_campo);
    end if;
  end loop;
  foreach v_campo in array p_obrigatorios || p_opcionais loop
    if jsonb_typeof(p_corpo -> v_campo) not in ('string', 'null') then
      return privado.equipe_recusa(422, 'campo_invalido', v_campo);
    end if;
  end loop;
  return null;
end $$;

create function privado.equipe_e_uuid(p_texto text)
returns boolean language sql immutable set search_path to '' as $$
  select coalesce(p_texto ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$', false)
$$;

create function privado.equipe_entrada_estado(p_conta uuid, p_sessao uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'precisa_codigo', not privado.equipe_sessao_valida(p_conta, p_sessao),
    'reenviar_em_segundos', coalesce((select greatest(0, ceil(extract(epoch from (c.pedido_em + interval '60 seconds' - privado.agora()))))::int
                                        from privado.equipe_codigo c where c.usuario_id = p_conta and c.resumo is not null), 0),
    'termo_aceito', exists (select 1 from privado.equipe_termo_aceite t
                             where t.usuario_id = p_conta and t.versao = privado.equipe_termo_versao()),
    'termo_versao', privado.equipe_termo_versao())
$$;

create function privado.equipe_entrada(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v jsonb;
begin
  v := coalesce(privado.equipe_porta(p_conta, p_sessao, false, false), privado.equipe_campos(p_corpo, '{}'));
  if v is not null then return v; end if;
  return privado.equipe_ok(privado.equipe_entrada_estado(p_conta, p_sessao));
end $$;

-- Devolve à função, só quando um código novo sai, o `codigo` e o `para` que ela usa no envio. Nenhum dos dois vai ao cliente.
create function privado.equipe_pedir_codigo(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v        jsonb;
  v_agora  timestamptz := privado.agora();
  v_c      privado.equipe_codigo%rowtype;
  v_codigo text;
  v_email  text;
begin
  v := coalesce(privado.equipe_porta(p_conta, p_sessao, false, false), privado.equipe_campos(p_corpo, '{}'));
  if v is not null then return v; end if;

  insert into privado.equipe_codigo (usuario_id) values (p_conta) on conflict (usuario_id) do nothing;
  select * into v_c from privado.equipe_codigo c where c.usuario_id = p_conta for update;

  if v_c.pedido_em > v_agora - interval '60 seconds' and v_c.resumo is not null then
    return privado.equipe_ok(jsonb_build_object('reenviar_em_segundos',
      ceil(extract(epoch from (v_c.pedido_em + interval '60 seconds' - v_agora)))::int));
  end if;
  if v_c.janela_desde is null or v_c.janela_desde <= v_agora - interval '1 hour' then
    v_c.janela_desde := v_agora;
    v_c.pedidos := 0;
  end if;
  if v_c.pedidos >= 5 then
    return privado.equipe_recusa(429, 'limite_excedido');
  end if;

  v_codigo := lpad((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint % 1000000)::text, 6, '0');
  update privado.equipe_codigo c
     set resumo = extensions.crypt(v_codigo, extensions.gen_salt('bf', 8)),
         expira_em = v_agora + interval '10 minutes',
         erros = 0,
         pedido_em = v_agora,
         janela_desde = v_c.janela_desde,
         pedidos = v_c.pedidos + 1
   where c.usuario_id = p_conta;

  select au.email into v_email from auth.users au where au.id = p_conta;
  return privado.equipe_ok(jsonb_build_object('reenviar_em_segundos', 60))
         || jsonb_build_object('codigo', v_codigo, 'para', v_email);
end $$;

-- O envio falhou: o código não vale, e um novo pode ser pedido na hora (o pedido continua contado no limite).
create function privado.equipe_codigo_nao_saiu(p_conta uuid)
returns void language sql security definer set search_path to '' as $$
  update privado.equipe_codigo c set resumo = null, expira_em = null, pedido_em = null where c.usuario_id = p_conta
$$;

create function privado.equipe_confirmar_codigo(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v       jsonb;
  v_agora timestamptz := privado.agora();
  v_c     privado.equipe_codigo%rowtype;
begin
  v := coalesce(privado.equipe_porta(p_conta, p_sessao, false, false), privado.equipe_campos(p_corpo, '{codigo}'));
  if v is not null then return v; end if;
  if (p_corpo ->> 'codigo') !~ '^[0-9]{6}$' then
    return privado.equipe_recusa(422, 'campo_invalido', 'codigo');
  end if;

  insert into privado.equipe_codigo (usuario_id) values (p_conta) on conflict (usuario_id) do nothing;
  select * into v_c from privado.equipe_codigo c where c.usuario_id = p_conta for update;

  if v_c.bloqueado_ate > v_agora then
    return privado.equipe_recusa(429, 'limite_excedido');
  end if;
  if v_c.resumo is null or v_c.expira_em <= v_agora or extensions.crypt(p_corpo ->> 'codigo', v_c.resumo) <> v_c.resumo then
    -- Ao quinto erro o código morre: quem tenta precisa pedir outro, e os pedidos têm limite.
    update privado.equipe_codigo c
       set erros = case when c.erros >= 4 then 0 else c.erros + 1 end,
           resumo = case when c.erros >= 4 then null else c.resumo end,
           bloqueado_ate = case when c.erros >= 4 then v_agora + interval '1 minute' else c.bloqueado_ate end
     where c.usuario_id = p_conta;
    return privado.equipe_recusa(422, 'codigo_invalido');
  end if;

  update privado.equipe_codigo c set resumo = null, expira_em = null, erros = 0 where c.usuario_id = p_conta;
  insert into privado.equipe_sessao (usuario_id, sessao_id, confirmada_em, ultima_em)
  values (p_conta, p_sessao, v_agora, v_agora)
  on conflict (usuario_id, sessao_id) do update set confirmada_em = excluded.confirmada_em, ultima_em = excluded.ultima_em;
  return privado.equipe_ok(privado.equipe_entrada_estado(p_conta, p_sessao));
end $$;

create function privado.equipe_aceitar_termo(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v jsonb;
begin
  v := coalesce(privado.equipe_porta(p_conta, p_sessao, true, false), privado.equipe_campos(p_corpo, '{termo_versao}'));
  if v is not null then return v; end if;
  if (p_corpo ->> 'termo_versao') is distinct from privado.equipe_termo_versao() then
    return privado.equipe_recusa(422, 'campo_invalido', 'termo_versao');
  end if;
  insert into privado.equipe_termo_aceite (usuario_id, versao) values (p_conta, p_corpo ->> 'termo_versao')
  on conflict (usuario_id, versao) do nothing;
  return privado.equipe_ok(privado.equipe_entrada_estado(p_conta, p_sessao));
end $$;

create function privado.equipe_sair(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v jsonb;
begin
  v := coalesce(privado.equipe_porta(p_conta, p_sessao, false, false), privado.equipe_campos(p_corpo, '{}'));
  if v is not null then return v; end if;
  delete from privado.equipe_sessao s where s.usuario_id = p_conta and s.sessao_id = p_sessao;
  return privado.equipe_ok(privado.equipe_entrada_estado(p_conta, p_sessao));
end $$;

-- ── 3. Os casos ────────────────────────────────────────────────────────────────

-- O que vale de um caso, e nada para o que não é caso desta área. Caso: denúncia ou contestação de suspensão.
create function privado.equipe_dados_do_caso(p_oc uuid)
returns table (tipo text, motivo text, decidir_ate timestamptz, so_dia boolean, prazo_lei int, encerrado_em timestamptz)
language sql stable security definer set search_path to '' as $$
  select o.tipo::text,
         case when o.tipo = 'denuncia' then o.motivo end,
         case when o.tipo = 'denuncia' then privado.denuncia_decidir_ate(o.id)
              else ((privado.prazo_de_resposta(o.criada_em) + 1)::timestamp at time zone 'America/Sao_Paulo') - interval '1 microsecond' end,
         o.tipo = 'contestacao' or (o.motivo = 'outro' and o.midia_id is null),
         case when o.tipo = 'denuncia' and privado.motivo_urgente(o.motivo) and d.conteudo is distinct from 'nenhum'
                   and not privado.denuncia_esconde(o.id)
              then case o.motivo when 'conteudo_intimo' then 2 else 6 end end,
         o.resolvido_em
    from public.ocorrencia o
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.id = p_oc and o.tipo in ('denuncia', 'contestacao')
$$;

-- Parte: quem denunciou, quem foi denunciado, quem é da equipe da casa envolvida (inclusive quem entrou nela depois), quem
-- publicou a vaga da denúncia, do turno ou da chamada e quem enviou a chamada, mesmo que já tenha saído da casa.
create function privado.equipe_e_parte(p_oc uuid, p_conta uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.tem_relacao_com_a_denuncia(p_oc, p_conta)
      or exists (select 1 from privado.denuncia_detalhe d
                   join public.vaga v on v.id = d.vaga_id
                   join public.membro_estabelecimento m on m.estabelecimento_id = v.estabelecimento_id
                  where d.ocorrencia_id = p_oc and m.usuario_id = p_conta)
      or exists (select 1 from public.ocorrencia o
                   left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
                   join public.vaga v on v.id = any (array[
                          d.vaga_id,
                          (select p.vaga_id from public.turno t join public.posicao p on p.id = t.posicao_id where t.id = o.turno_id),
                          (select c.vaga_id from public.chamada c where c.id = o.chamada_id)])
                  where o.id = p_oc and v.publicado_por = p_conta)
      or exists (select 1 from public.ocorrencia o join public.chamada c on c.id = o.chamada_id
                  where o.id = p_oc and c.criada_por = p_conta)
$$;

-- Para quem não pode ver, o caso não existe: parte, passado por conhecer alguém, ou separado.
create function privado.equipe_visivel(p_oc uuid, p_conta uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.equipe_dados_do_caso(p_oc))
     and not privado.denuncia_separada(p_oc)
     and not privado.equipe_e_parte(p_oc, p_conta)
     and not exists (select 1 from privado.equipe_passagem x
                      where x.ocorrencia_id = p_oc and x.usuario_id = p_conta and x.por_que = 'conheco')
$$;

-- Volta à fila no menor entre 4 h parado e o maior entre 30 min parado e o prazo menos 4 h.
create function privado.equipe_volta(p_parado timestamptz, p_decidir timestamptz)
returns timestamptz language sql immutable set search_path to '' as $$
  select least(p_parado + interval '4 hours', greatest(p_parado + interval '30 minutes', p_decidir - interval '4 hours'))
$$;

-- Com quem o caso está agora. Nada quando a posse venceu ou a pessoa saiu da área.
create function privado.equipe_dono(p_oc uuid)
returns table (com uuid, assumido_em timestamptz, volta timestamptz)
language sql stable security definer set search_path to '' as $$
  select c.com, c.assumido_em, privado.equipe_volta(c.parado_desde, d.decidir_ate)
    from privado.equipe_caso c
   cross join privado.equipe_dados_do_caso(c.ocorrencia_id) d
   where c.ocorrencia_id = p_oc and c.com is not null and d.encerrado_em is null
     and privado.agora() < privado.equipe_volta(c.parado_desde, d.decidir_ate)
     and privado.equipe_na_area(c.com) and not privado.equipe_e_parte(c.ocorrencia_id, c.com)
$$;

-- Quem suspendeu não decide a contestação.
create function privado.equipe_suspensao_do_caso(p_oc uuid)
returns setof public.ocorrencia language sql stable security definer set search_path to '' as $$
  select s.* from public.ocorrencia c
    join public.ocorrencia s on s.usuario_id = c.usuario_id and s.tipo = 'suspensao' and s.criada_em <= c.criada_em
   where c.id = p_oc and c.tipo = 'contestacao'
   order by s.criada_em desc, s.id desc
   limit 1
$$;

create function privado.equipe_linha(p_oc uuid, p_conta uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  d       record;
  v_dono  record;
  v_agora timestamptz := privado.agora();
  v_fim   boolean;
  v_meu   boolean;
begin
  select * into d from privado.equipe_dados_do_caso(p_oc);
  select * into v_dono from privado.equipe_dono(p_oc);
  v_fim := d.decidir_ate - v_agora <= interval '1 hour' and d.encerrado_em is null;
  v_meu := coalesce((select s.autor_id = p_conta from privado.equipe_suspensao_do_caso(p_oc) s), false);
  return jsonb_build_object(
    'id', p_oc,
    'protocolo_curto', upper(left(p_oc::text, 8)),
    'motivo', d.motivo,
    'tipo', d.tipo,
    'decidir_ate', case when d.so_dia then to_jsonb((d.decidir_ate at time zone 'America/Sao_Paulo')::date) else to_jsonb(d.decidir_ate) end,
    'vencido', v_agora > d.decidir_ate,
    'prazo_por_lei_horas', d.prazo_lei,
    'com_voce', coalesce(v_dono.com = p_conta, false),
    'assumido_por', privado.equipe_nome(v_dono.com),
    'assumido_em', v_dono.assumido_em,
    'posso_assumir', d.encerrado_em is null and not v_meu and (v_dono.com is null or (v_fim and v_dono.com <> p_conta)),
    'ultima_hora', v_fim,
    'decidido_por_mim', v_meu);
end $$;

-- O que foi denunciado. Só chega a quem está com o caso.
create function privado.equipe_conteudo(p_oc uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  o         public.ocorrencia%rowtype;
  v_det     privado.denuncia_detalhe%rowtype;
  v_esc     privado.conteudo_escondido%rowtype;
  v_tipo    text;
  v_ref     uuid;
  v_orig    jsonb;
  v_campos  jsonb := '[]'::jsonb;
  v_vaga_id uuid;
  v_vaga    jsonb;
  v_turno   jsonb;
  v_no_ar   boolean;
begin
  select * into o from public.ocorrencia x where x.id = p_oc;
  if o.tipo <> 'denuncia' then return null; end if;
  select * into v_det from privado.denuncia_detalhe d where d.ocorrencia_id = p_oc;
  select c.conteudo, c.referencia into v_tipo, v_ref from privado.conteudo_da_denuncia(p_oc) c;
  v_tipo := coalesce(v_tipo, nullif(v_det.conteudo, 'nenhum'));
  if v_det.escondido_id is not null then
    select * into v_esc from privado.conteudo_escondido e where e.id = v_det.escondido_id;
    if v_esc.devolvido_em is null then v_orig := v_esc.original; end if;
  end if;

  if v_tipo = 'texto_vaga' then
    select jsonb_agg(jsonb_build_object('rotulo', t.rotulo, 'texto', t.texto) order by t.n) into v_campos
      from public.vaga v left join public.evento ev on ev.id = v.evento_id
      -- Texto tirado do ar: o original está guardado à parte, e é ele que a equipe lê.
      left join privado.texto_da_vaga_ocultado g on g.vaga_id = v.id
     cross join lateral (values
        (1, 'Responsável no local', case when g.vaga_id is null then v.responsavel_local else g.responsavel_local end),
        (2, 'Traje', case when g.vaga_id is null then v.traje else g.traje end),
        (3, 'Observações', case when g.vaga_id is null then v.observacoes else g.observacoes end),
        (4, 'Nome do evento', coalesce(v_orig ->> 'evento_nome', ev.nome))) t (n, rotulo, texto)
     where v.id = v_ref and nullif(btrim(t.texto), '') is not null;
  elsif v_tipo = 'texto_perfil' then
    select jsonb_agg(jsonb_build_object('rotulo', t.rotulo, 'texto', t.texto) order by t.n) into v_campos
      from public.profissional p
     cross join lateral (
        select 1 as n, 'Apresentação' as rotulo, coalesce(v_orig ->> 'apresentacao', p.apresentacao) as texto
        union all select 2, 'Onde trabalhei', coalesce(v_orig ->> 'onde_trabalhei', p.onde_trabalhei)
        union all select 3, 'Cursos', coalesce((select string_agg(x, ', ') from jsonb_array_elements_text(v_orig -> 'cursos') x),
                                               array_to_string(p.cursos, ', '))
        union all select 4, 'Descrição do pacote', coalesce(v_orig #>> array['servicos', s.funcao_id::text, 'descricao_pacote'], s.descricao_pacote)
                    from public.profissional_servico s where s.profissional_id = p.id
        union all select 5, 'O que inclui', coalesce(v_orig #>> array['servicos', s.funcao_id::text, 'inclui'], s.inclui)
                    from public.profissional_servico s where s.profissional_id = p.id) t
     where p.id = v_ref and nullif(btrim(t.texto), '') is not null;
  elsif v_tipo = 'recado_chamada' then
    select jsonb_build_array(jsonb_build_object('rotulo', 'Recado', 'texto', coalesce(v_orig ->> 'recado', c.recado))) into v_campos
      from public.chamada c where c.id = v_ref and coalesce(v_orig ->> 'recado', c.recado) is not null;
  elsif v_tipo = 'motivo_cancelamento' then
    select jsonb_build_array(jsonb_build_object('rotulo', 'Motivo do cancelamento', 'texto', coalesce(v_orig ->> 'motivo', c.motivo))) into v_campos
      from public.ocorrencia c where c.id = v_ref;
  elsif v_tipo = 'nome' then
    select jsonb_build_array(jsonb_build_object('rotulo', 'Nome', 'texto', n.nome)) into v_campos
      from (select u.nome from public.usuario u where u.id = o.usuario_id
            union all select e.nome from public.estabelecimento e where e.id = o.estabelecimento_id) n
     limit 1;
  end if;

  v_no_ar := case when v_tipo is null then null
                  when v_esc.id is not null and v_esc.devolvido_em is null then privado.conteudo_no_ar(v_esc)
                  else true end;

  v_vaga_id := coalesce(v_det.vaga_id, case when v_tipo = 'texto_vaga' then v_ref end);
  if v_vaga_id is not null then
    select jsonb_build_object(
             'funcao', f.nome, 'inicio', v.inicio_em, 'fim', v.fim_em, 'casa', e.nome, 'estado', v.estado,
             'confirmados', (select count(*) from public.posicao p where p.vaga_id = v.id and p.estado in ('confirmada', 'cumprida')),
             'candidaturas_pendentes', (select count(*) from public.candidatura c join public.posicao p on p.id = c.posicao_id
                                         where p.vaga_id = v.id and c.estado = 'pendente'))
      into v_vaga
      from public.vaga v join public.funcao f on f.id = v.funcao_id join public.estabelecimento e on e.id = v.estabelecimento_id
     where v.id = v_vaga_id;
  elsif o.turno_id is not null then
    select jsonb_build_object('funcao', f.nome, 'inicio', p.inicio_em, 'fim', p.fim_em) into v_turno
      from public.turno t join public.posicao p on p.id = t.posicao_id join public.vaga v on v.id = p.vaga_id
      join public.funcao f on f.id = v.funcao_id
     where t.id = o.turno_id;
  end if;

  return jsonb_build_object('de_que_se_trata', v_tipo, 'campos', coalesce(v_campos, '[]'::jsonb), 'no_ar', v_no_ar,
                            'vaga', v_vaga, 'turno', v_turno);
end $$;

create function privado.equipe_denunciado(p_oc uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  o        public.ocorrencia%rowtype;
  v_casa   uuid;
  v_publ   uuid;
  v_quem   record;
begin
  select * into o from public.ocorrencia x where x.id = p_oc;
  if o.tipo <> 'denuncia' then return null; end if;
  if o.usuario_id is not null then
    select u.nome, u.estado::text as estado into v_quem from public.usuario u where u.id = o.usuario_id;
    return jsonb_build_object('nome', case when v_quem.estado <> 'anonimizada' then v_quem.nome end, 'papel', 'profissional',
                              'conta_estado', v_quem.estado, 'publicada_por', null);
  end if;
  select v.publicado_por, v.estabelecimento_id into v_publ, v_casa
    from public.vaga v
   where v.id = coalesce((select d.vaga_id from privado.denuncia_detalhe d where d.ocorrencia_id = p_oc),
                         (select p.vaga_id from public.turno t join public.posicao p on p.id = t.posicao_id where t.id = o.turno_id),
                         (select c.vaga_id from public.chamada c where c.id = o.chamada_id));
  v_casa := coalesce(o.estabelecimento_id, v_casa);
  if v_casa is null then return null; end if;
  return jsonb_build_object(
    'nome', (select e.nome from public.estabelecimento e where e.id = v_casa),
    'papel', 'estabelecimento',
    -- O estado é o da conta de quem publicou; sem vaga, o da casa: sem ninguém nela, conta excluída.
    'conta_estado', coalesce((select u.estado::text from public.usuario u where u.id = v_publ),
                             (select u.estado::text from public.membro_estabelecimento m join public.usuario u on u.id = m.usuario_id
                               where m.estabelecimento_id = v_casa order by (u.estado = 'ativa') desc limit 1),
                             'anonimizada'),
    'publicada_por', (select u.nome from public.usuario u where u.id = v_publ and u.estado <> 'anonimizada'));
end $$;

create function privado.equipe_contestacao(p_oc uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'texto', c.relato,
    'suspensa_em', s.criada_em,
    'suspensa_por', coalesce(privado.equipe_nome(s.autor_id), 'Equipe Frila'),
    'motivo_lido_pela_pessoa', coalesce(s.motivo, 'Suspensão de conta pela Equipe Frila'),
    'houve_cancelamento', exists (select 1 from public.ocorrencia x
                                   where x.tipo = 'cancelamento' and x.motivo = 'suspensão de conta' and x.criada_em = s.criada_em
                                     and x.autor_id in (s.usuario_id, s.autor_id)),
    'suspensa_ate', null)
    from public.ocorrencia c
   cross join privado.equipe_suspensao_do_caso(c.id) s
   where c.id = p_oc and c.tipo = 'contestacao'
$$;

-- O que se mostra a quem está com o caso, sem o que depende de quem chama.
create function privado.equipe_miolo(p_oc uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  o public.ocorrencia%rowtype;
begin
  select * into o from public.ocorrencia x where x.id = p_oc;
  return jsonb_build_object(
    'criada_em', o.criada_em,
    'caminho', case when o.tipo = 'contestacao' then 'contestacao'
                    when coalesce((select d.conteudo from privado.denuncia_detalhe d where d.ocorrencia_id = p_oc), '') = 'foto_perfil'
                         or o.midia_id is not null then 'foto'
                    when exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = p_oc and d.conteudo <> 'nenhum') then 'conteudo'
                    else 'comum' end,
    'relato', case when o.tipo = 'denuncia' then o.relato end,
    'conteudo', privado.equipe_conteudo(p_oc),
    'denunciado', privado.equipe_denunciado(p_oc),
    'contestacao', privado.equipe_contestacao(p_oc),
    'tem_foto', o.midia_id is not null
                or exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = p_oc and d.conteudo = 'foto_perfil'),
    'falta_parada', o.resolvido_em is null and exists (
        select 1 from public.turno t cross join privado.denuncia_que_suspende_falta(t.posicao_id) f
         where t.id = o.turno_id and f.ocorrencia_id = p_oc),
    'houve_medida', exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
                             where d.ocorrencia_id = p_oc and e.devolvido_em is null)
                    or exists (select 1 from privado.retirada_ligada_a_denuncia r where r.ocorrencia_id = p_oc)
                    or exists (select 1 from public.ocorrencia s
                                where s.tipo = 'suspensao' and s.usuario_id = o.usuario_id and o.tipo = 'denuncia' and s.criada_em >= o.criada_em));
end $$;

-- A versão é um resumo do que o caso mostra e de com quem está: muda com cada ação e com cada mudança no que ele mostra.
create function privado.equipe_versao(p_oc uuid)
returns text language sql stable security definer set search_path to '' as $$
  select md5(jsonb_build_array(
           coalesce((select c.contador from privado.equipe_caso c where c.ocorrencia_id = p_oc), 0),
           (select d.com from privado.equipe_dono(p_oc) d),
           (select to_jsonb(k) from privado.equipe_dados_do_caso(p_oc) k),
           privado.equipe_miolo(p_oc))::text)
$$;

create function privado.equipe_registrar(p_oc uuid, p_conta uuid, p_acao text, p_motivo text default null)
returns void language sql security definer set search_path to '' as $$
  insert into privado.equipe_registro (usuario_id, quem, ocorrencia_id, acao, motivo)
  select u.id, coalesce(u.nome, 'sem nome'), p_oc, p_acao, p_motivo from public.usuario u where u.id = p_conta
$$;

create function privado.equipe_feito(p_oc uuid, p_conta uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('em', x.em, 'acao', x.acao, 'chave', x.chave) order by x.em, x.acao), '[]'::jsonb)
    from (select a.em, a.acao, a.chave::text as chave from privado.equipe_acao a
           where a.ocorrencia_id = p_oc and a.usuario_id = p_conta and a.recusa is null
          union all
          select r.em, r.acao, null from privado.equipe_registro r
           where r.ocorrencia_id = p_oc and r.usuario_id = p_conta and r.acao = 'mostrar_quem_denunciou') x
$$;

-- O que a pessoa pode ver de um caso, lido inteiro numa fotografia só do banco: a função é STABLE, e tudo o que ela chama também,
-- então todos os campos valem para o mesmo instante. Quem assume no meio da leitura aparece inteiro ou não aparece.
create function privado.equipe_foto(p_oc uuid, p_conta uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  d       record;
  v_dono  record;
  v_linha jsonb;
  v_autor uuid;
begin
  select * into d from privado.equipe_dados_do_caso(p_oc);
  if d.encerrado_em is not null then
    -- A denúncia se encerra com um registro que leva o número dela; a contestação, com a reativação da conta, no mesmo instante.
    if d.tipo = 'denuncia' then
      select s.autor_id into v_autor from public.ocorrencia s
       where s.tipo = 'suporte' and s.motivo like 'Encerramento da denúncia ' || p_oc || ':%'
       order by s.criada_em desc limit 1;
    else
      select s.autor_id into v_autor from public.ocorrencia c
        join public.ocorrencia s on s.tipo = 'suporte' and s.usuario_id = c.usuario_id and s.criada_em = c.resolvido_em
                                and s.motivo like 'Reativação de conta:%'
       where c.id = p_oc limit 1;
    end if;
    return jsonb_build_object('situacao', 'encerrado', 'id', p_oc, 'protocolo_curto', upper(left(p_oc::text, 8)),
                              'encerrado_por', coalesce(privado.equipe_nome(v_autor), 'Equipe Frila'),
                              'encerrado_por_mim', coalesce(v_autor = p_conta, false),
                              'encerrado_em', d.encerrado_em);
  end if;
  v_linha := privado.equipe_linha(p_oc, p_conta);
  select * into v_dono from privado.equipe_dono(p_oc);
  if v_dono.com is distinct from p_conta then
    return jsonb_build_object('situacao', 'antes_de_assumir') || v_linha
           || jsonb_build_object('versao', privado.equipe_versao(p_oc),
                                 'volta_para_a_fila_em', coalesce(v_dono.volta, privado.equipe_volta(privado.agora(), d.decidir_ate)));
  end if;
  return jsonb_build_object('situacao', 'comigo') || v_linha
         || jsonb_build_object('versao', privado.equipe_versao(p_oc), 'volta_para_a_fila_em', v_dono.volta)
         || privado.equipe_miolo(p_oc)
         || jsonb_build_object('feito_por_mim', privado.equipe_feito(p_oc, p_conta));
end $$;

-- A fotografia do caso, e o registro de quem a recebeu inteira.
create function privado.equipe_visao(p_oc uuid, p_conta uuid, p_registro text default 'abrir')
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v jsonb;
begin
  v := privado.equipe_foto(p_oc, p_conta);
  if v ->> 'situacao' = 'comigo' and p_registro is not null then
    perform privado.equipe_registrar(p_oc, p_conta, p_registro);
  end if;
  return v;
end $$;

create function privado.equipe_fila(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v jsonb;
begin
  v := coalesce(privado.equipe_porta(p_conta, p_sessao, true, true), privado.equipe_campos(p_corpo, '{}'));
  if v is not null then return v; end if;
  return privado.equipe_ok(jsonb_build_object(
    'atualizado_em', privado.agora(),
    'existe_caso_com_roteiro_proprio', exists (
      select 1 from public.ocorrencia o
       where o.tipo = 'denuncia' and o.resolvido_em is null and privado.denuncia_separada(o.id)
         and not privado.equipe_e_parte(o.id, p_conta)),
    'casos', coalesce((
      select jsonb_agg(privado.equipe_linha(o.id, p_conta) order by k.decidir_ate, o.criada_em, o.id)
        from public.ocorrencia o
       cross join lateral privado.equipe_dados_do_caso(o.id) k
       where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null and privado.equipe_visivel(o.id, p_conta)), '[]'::jsonb)));
end $$;

-- Os passos comuns a toda rota de um caso: porta, corpo, id e se a pessoa o pode ver. Nulo quando pode seguir.
create function privado.equipe_porta_do_caso(p_conta uuid, p_sessao uuid, p_corpo jsonb, p_obrigatorios text[], p_opcionais text[] default '{}')
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v       jsonb;
  v_campo text;
begin
  v := coalesce(privado.equipe_porta(p_conta, p_sessao, true, true), privado.equipe_campos(p_corpo, p_obrigatorios, p_opcionais));
  if v is not null then return v; end if;
  foreach v_campo in array array['id', 'chave'] loop
    if v_campo = any (p_obrigatorios) and not privado.equipe_e_uuid(p_corpo ->> v_campo) then
      return privado.equipe_recusa(422, 'campo_invalido', v_campo);
    end if;
  end loop;
  if not privado.equipe_visivel((p_corpo ->> 'id')::uuid, p_conta) then
    return privado.equipe_recusa(404, 'nao_encontrado');
  end if;
  return null;
end $$;

create function privado.equipe_caso_abrir(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v jsonb;
begin
  v := privado.equipe_porta_do_caso(p_conta, p_sessao, p_corpo, '{id}');
  if v is not null then return v; end if;
  return privado.equipe_ok(privado.equipe_visao((p_corpo ->> 'id')::uuid, p_conta));
end $$;

-- Recusa de estado: nada é feito, e vai junto o caso como está agora para quem chamou.
create function privado.equipe_recusa_com_caso(p_oc uuid, p_conta uuid, p_codigo text)
returns jsonb language plpgsql security definer set search_path to '' as $$
begin
  return privado.equipe_recusa(409, p_codigo) || jsonb_build_object('caso', privado.equipe_visao(p_oc, p_conta));
end $$;

-- A chave repetida devolve o resultado da primeira vez, com o caso como a pessoa pode vê-lo agora. Nulo quando a chave é nova.
create function privado.equipe_repetida(p_oc uuid, p_conta uuid, p_chave uuid, p_acao text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  a privado.equipe_acao%rowtype;
begin
  select * into a from privado.equipe_acao x where x.usuario_id = p_conta and x.chave = p_chave;
  if not found then return null; end if;
  if a.ocorrencia_id <> p_oc or a.acao <> p_acao then
    return privado.equipe_recusa(422, 'campo_invalido', 'chave');
  end if;
  if a.recusa is not null then
    return privado.equipe_recusa_com_caso(p_oc, p_conta, a.recusa);
  end if;
  if p_acao = 'passar' then
    return privado.equipe_ok(jsonb_build_object('passado', true));
  end if;
  -- `assumir` deu certo: se o caso já não é da pessoa, ela não recebe o conteúdo de volta.
  if (select d.com from privado.equipe_dono(p_oc) d) is distinct from p_conta then
    return privado.equipe_recusa_com_caso(p_oc, p_conta, 'caso_nao_esta_com_voce');
  end if;
  return privado.equipe_ok(privado.equipe_visao(p_oc, p_conta));
end $$;

create function privado.equipe_assumir(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v       jsonb;
  v_oc    uuid;
  v_chave uuid;
  v_agora timestamptz := privado.agora();
  v_linha jsonb;
  v_recusa text;
begin
  v := privado.equipe_porta_do_caso(p_conta, p_sessao, p_corpo, '{id,versao,chave}');
  if v is not null then return v; end if;
  v_oc := (p_corpo ->> 'id')::uuid;
  v_chave := (p_corpo ->> 'chave')::uuid;

  -- Trava o caso antes de conferir qualquer coisa. Primeiro a ocorrência, que é o que quem encerra trava: o encerramento espera a
  -- ação terminar, ou a ação espera por ele e já lê o caso encerrado. Depois a linha da área, para quem chega junto.
  perform 1 from public.ocorrencia o where o.id = v_oc for no key update;
  insert into privado.equipe_caso (ocorrencia_id) values (v_oc) on conflict (ocorrencia_id) do nothing;
  perform 1 from privado.equipe_caso c where c.ocorrencia_id = v_oc for update;

  v := privado.equipe_repetida(v_oc, p_conta, v_chave, 'assumir');
  if v is not null then return v; end if;

  v_linha := privado.equipe_linha(v_oc, p_conta);
  v_recusa := case
    when (select k.encerrado_em from privado.equipe_dados_do_caso(v_oc) k) is not null then 'caso_encerrado'
    when (v_linha ->> 'decidido_por_mim')::boolean then 'suspensao_decidida_por_voce'
    when not (v_linha ->> 'posso_assumir')::boolean and not (v_linha ->> 'com_voce')::boolean then 'caso_ja_assumido'
    when p_corpo ->> 'versao' is distinct from privado.equipe_versao(v_oc) then 'caso_mudou'
  end;
  insert into privado.equipe_acao (usuario_id, chave, ocorrencia_id, acao, recusa) values (p_conta, v_chave, v_oc, 'assumir', v_recusa);
  if v_recusa is not null then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, v_recusa);
  end if;

  update privado.equipe_caso c
     set com = p_conta, assumido_em = v_agora, parado_desde = v_agora, contador = c.contador + 1
   where c.ocorrencia_id = v_oc;
  return privado.equipe_ok(privado.equipe_visao(v_oc, p_conta, 'assumir'));
end $$;

create function privado.equipe_passar(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v        jsonb;
  v_oc     uuid;
  v_chave  uuid;
  v_texto  text;
  v_porque text;
  v_recusa text;
  a        privado.equipe_acao%rowtype;
begin
  -- Depois de passar por conhecer alguém o caso não existe mais para a pessoa: a repetição do mesmo envio é reconhecida antes.
  v := coalesce(privado.equipe_porta(p_conta, p_sessao, true, true),
                privado.equipe_campos(p_corpo, '{id,versao,chave,por_que}', '{texto}'));
  if v is not null then return v; end if;
  if privado.equipe_e_uuid(p_corpo ->> 'chave') and privado.equipe_e_uuid(p_corpo ->> 'id') then
    select * into a from privado.equipe_acao x where x.usuario_id = p_conta and x.chave = (p_corpo ->> 'chave')::uuid;
    if found and a.acao = 'passar' and a.recusa is null and a.ocorrencia_id = (p_corpo ->> 'id')::uuid then
      return privado.equipe_ok(jsonb_build_object('passado', true));
    end if;
  end if;
  v := privado.equipe_porta_do_caso(p_conta, p_sessao, p_corpo, '{id,versao,chave,por_que}', '{texto}');
  if v is not null then return v; end if;
  v_oc := (p_corpo ->> 'id')::uuid;
  v_chave := (p_corpo ->> 'chave')::uuid;
  v_porque := p_corpo ->> 'por_que';
  v_texto := nullif(btrim(p_corpo ->> 'texto'), '');
  if v_porque not in ('conheco', 'sem_tempo', 'outro') then
    return privado.equipe_recusa(422, 'campo_invalido', 'por_que');
  end if;
  if v_porque = 'outro' and v_texto is null then
    return privado.equipe_recusa(422, 'campo_obrigatorio', 'texto');
  end if;
  if length(v_texto) > 500 then
    return privado.equipe_recusa(422, 'campo_invalido', 'texto');
  end if;

  perform 1 from public.ocorrencia o where o.id = v_oc for no key update;
  insert into privado.equipe_caso (ocorrencia_id) values (v_oc) on conflict (ocorrencia_id) do nothing;
  perform 1 from privado.equipe_caso c where c.ocorrencia_id = v_oc for update;

  v := privado.equipe_repetida(v_oc, p_conta, v_chave, 'passar');
  if v is not null then return v; end if;

  v_recusa := case
    when (select k.encerrado_em from privado.equipe_dados_do_caso(v_oc) k) is not null then 'caso_encerrado'
    when (select d.com from privado.equipe_dono(v_oc) d) is distinct from p_conta then 'caso_nao_esta_com_voce'
    when p_corpo ->> 'versao' is distinct from privado.equipe_versao(v_oc) then 'caso_mudou'
  end;
  insert into privado.equipe_acao (usuario_id, chave, ocorrencia_id, acao, recusa) values (p_conta, v_chave, v_oc, 'passar', v_recusa);
  if v_recusa is not null then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, v_recusa);
  end if;

  insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que, texto) values (v_oc, p_conta, v_porque, v_texto);
  update privado.equipe_caso c
     set com = null, assumido_em = null, parado_desde = null, contador = c.contador + 1
   where c.ocorrencia_id = v_oc;
  -- Avisa a equipe, só com o número do caso.
  perform privado.emitir_alerta('area_caso_passado_' || left(replace(v_oc::text, '-', ''), 8), '{}'::jsonb);
  return privado.equipe_ok(jsonb_build_object('passado', true));
end $$;

create function privado.equipe_mostrar_quem_denunciou(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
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
    (select u.nome from public.usuario u where u.id = o.autor_id and u.estado <> 'anonimizada')));
end $$;

-- ── 4. Quem entra e sai da lista (só pelos comandos de operação) ───────────────

create function privado.equipe_listar()
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'total', count(*),
    'na_lista', coalesce(jsonb_agg(jsonb_build_object(
        'conta', a.usuario_id, 'nome', split_part(btrim(a.quem), ' ', 1), 'desde', a.entrou_em,
        'posto_por', privado.equipe_nome(a.posto_por), 'vale_agora', privado.equipe_na_area(a.usuario_id)) order by a.entrou_em, a.id),
      '[]'::jsonb))
    from privado.equipe_area a where a.saiu_em is null
$$;

-- Acha a conta pelo e-mail digitado na hora, para quem executa confirmar que é a certa. Não devolve o e-mail.
create function privado.equipe_conferir(p_email text)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce((select jsonb_build_object(
      'conta', u.id, 'estado', u.estado, 'demonstracao', privado.eh_conta_demonstracao_auth(u.id),
      'na_lista', exists (select 1 from privado.equipe_area a where a.usuario_id = u.id and a.saiu_em is null))
    from public.usuario u
   where u.id = (select au.id from auth.users au where lower(au.email) = lower(btrim(p_email)) limit 1)),
    jsonb_build_object('conta', null))
$$;

create function privado.equipe_exigir_operador(p_operador uuid, p_motivo text)
returns void language plpgsql stable security definer set search_path to '' as $$
begin
  if p_operador is null or not exists (select 1 from public.usuario u where u.id = p_operador and u.estado = 'ativa') then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if coalesce(length(btrim(p_motivo)), 0) not between 3 and 500 then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
end $$;

create function privado.equipe_por(p_conta uuid, p_operador uuid, p_motivo text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  u public.usuario%rowtype;
begin
  -- Uma entrada de cada vez: a primeira entrada é uma só.
  perform pg_advisory_xact_lock(hashtextextended('privado.equipe_area', 0));
  perform privado.equipe_exigir_operador(p_operador, p_motivo);
  select * into u from public.usuario x where x.id = p_conta;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'conta');
  end if;
  if u.estado <> 'ativa' or privado.eh_conta_demonstracao_auth(u.id) then
    perform public.erro(422, 'campo_invalido', 'conta');
  end if;
  if exists (select 1 from privado.equipe_area a where a.usuario_id = p_conta and a.saiu_em is null) then
    perform public.erro(409, 'ja_na_lista', 'conta');
  end if;
  insert into privado.equipe_area (usuario_id, quem, posto_por, motivo_entrada, primeira)
  values (p_conta, coalesce(u.nome, 'sem nome'), p_operador, btrim(p_motivo), not exists (select 1 from privado.equipe_area));
  return privado.equipe_listar();
end $$;

create function privado.equipe_tirar(p_conta uuid, p_operador uuid, p_motivo text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_casos  integer;
  v_resto  integer;
begin
  perform pg_advisory_xact_lock(hashtextextended('privado.equipe_area', 0));
  perform privado.equipe_exigir_operador(p_operador, p_motivo);
  update privado.equipe_area a set saiu_em = privado.agora(), tirado_por = p_operador, motivo_saida = btrim(p_motivo)
   where a.usuario_id = p_conta and a.saiu_em is null;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'conta');
  end if;
  -- A sessão antes do caso, na ordem das rotas: quem sai no meio de uma ação espera, em vez de travar as duas.
  delete from privado.equipe_sessao s where s.usuario_id = p_conta;
  delete from privado.equipe_codigo k where k.usuario_id = p_conta;
  update privado.equipe_caso c set com = null, assumido_em = null, parado_desde = null, contador = c.contador + 1 where c.com = p_conta;
  get diagnostics v_casos = row_count;
  select count(*) into v_resto from privado.equipe_area a where a.saiu_em is null and privado.equipe_na_area(a.usuario_id);
  return privado.equipe_listar() || jsonb_build_object(
    'casos_devolvidos', v_casos,
    'menos_de_duas_pessoas_com_caso_aberto', v_resto < 2 and exists (
      select 1 from public.ocorrencia o where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null));
end $$;

-- ── 5. Guarda: o que vence sai na rotina diária ─────────────────────────────────

create function privado.equipe_apagar_vencidos(p_limite int default 500)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  n integer := 0;
  k integer;
begin
  delete from privado.equipe_registro r
   where r.id in (select x.id from privado.equipe_registro x where x.em < privado.agora() - interval '5 years' limit p_limite);
  get diagnostics k = row_count; n := n + k;
  -- Quem saiu da lista há mais de 5 anos: a linha sai, com o nome.
  delete from privado.equipe_area a
   where a.id in (select x.id from privado.equipe_area x where x.saiu_em < privado.agora() - interval '5 years' limit p_limite);
  get diagnostics k = row_count; n := n + k;
  delete from privado.equipe_sessao s
   where (s.usuario_id, s.sessao_id) in (select x.usuario_id, x.sessao_id from privado.equipe_sessao x
                                          where x.confirmada_em < privado.agora() - interval '1 day' limit p_limite);
  get diagnostics k = row_count; n := n + k;
  delete from privado.equipe_codigo c
   where c.usuario_id in (select x.usuario_id from privado.equipe_codigo x
                           where coalesce(x.pedido_em, x.janela_desde, '-infinity') < privado.agora() - interval '1 day'
                             and coalesce(x.bloqueado_ate, '-infinity') < privado.agora() limit p_limite);
  get diagnostics k = row_count; n := n + k;
  return n;
end $$;

-- No fim da lista: os outros passos entram "antes de" um passo que já está lá, então este fica por último em qualquer ordem em que
-- as migrações cheguem ao banco, sem se meter entre dois passos que andam juntos (20261224302000).
do $rotina$
declare
  c_fim  constant text := E'\n  ];';
  v_def  text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, c_fim, ''))) <> length(c_fim) then
    raise exception 'executar_retencao_diaria: o fim da lista de passos não está como esperado';
  end if;
  execute replace(v_def, c_fim,
    E',\n    [''area_da_equipe_vencida'',          ''privado.equipe_apagar_vencidos(500)'']' || c_fim);
end $rotina$;

-- ── 6. Permissões ──────────────────────────────────────────────────────────────

do $permissoes$
declare
  f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname like 'equipe\_%' loop
    execute format('revoke execute on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $permissoes$;
