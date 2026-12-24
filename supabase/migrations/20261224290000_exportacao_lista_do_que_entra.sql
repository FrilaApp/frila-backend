-- "Exportar meus dados" passa a dizer o que não traz e a listar só o que entra (contrato 0.2.140).
--
-- Pareceres do Jurídico de 24/12/2026 (J15, D2 e J23; LGPD, arts. 18 e 19). O arquivo avisa que não é completo, com a mesma frase para todas as
-- contas, e quem pedir mais recebe resposta de uma pessoa. As ocorrências saem por lista do que entra:
--   * o que a própria pessoa escreveu ou abriu;
--   * suspensão e cancelamento que atingiram a conta dela;
--   * o conteúdo dela que a equipe retirou, e o que voltou depois de retirado, em frases prontas, só com o dia (chave nova `decisoes`).
-- Tipo novo de ocorrência não entra sozinho: alguém tem de pôr na lista.
--
-- `privado.meus_dados` continua com a mesma assinatura, e a Edge Function não muda. Esta migração não depende de nenhuma outra que
-- ainda não esteja no real, e pode ir antes ou depois de 20261216153000.
--
-- Volta, nesta ordem, numa transação só:
--   1. devolver a situacao_da_conta o coalesce que estava no lugar de privado.motivo_da_suspensao;
--   2. apagar os gatilhos ocorrencia_motivo_da_suspensao e midia_anota_decisao;
--   3. apagar privado.meus_dados, renomear privado.meus_dados_colecoes para privado.meus_dados e dar
--      `grant execute on function privado.meus_dados(uuid) to service_role;`;
--   4. conferir que privado.ocorrencia_fora_do_arquivo, privado.regra_da_decisao e privado.decisao_da_foto estão vazias e apagá-las. Com
--      linha dentro, elas e as funções que as usam ficam, porque guardam decisões;
--   5. apagar as outras funções criadas aqui. Antes das tabelas não dá: regra_da_decisao usa privado.regra_da_comunidade.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que uma pessoa responde ──────────────────────────────────────────────
-- Há decisão que só uma pessoa responde. A equipe a marca, e ela não sai no arquivo automático.

create table privado.ocorrencia_fora_do_arquivo (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  marcada_por   uuid not null references public.usuario (id),
  marcada_em    timestamptz not null default privado.agora()
);
comment on table privado.ocorrencia_fora_do_arquivo is
  'Decisões que não saem no arquivo automático de "Exportar meus dados": quem responde sobre elas é uma pessoa. Só privado.operacao_tirar_do_arquivo escreve aqui.';
alter table privado.ocorrencia_fora_do_arquivo enable row level security;
revoke all on privado.ocorrencia_fora_do_arquivo from public, anon, authenticated, service_role;

create function privado.operacao_tirar_do_arquivo(ocorrencia_id uuid, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_o public.ocorrencia%rowtype;
begin
  select * into v_o from public.ocorrencia o where o.id = operacao_tirar_do_arquivo.ocorrencia_id;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.operacao_exigir_operador(operacao_tirar_do_arquivo.operador_id, v_o.usuario_id);
  insert into privado.ocorrencia_fora_do_arquivo (ocorrencia_id, marcada_por)
  values (v_o.id, operacao_tirar_do_arquivo.operador_id)
  on conflict do nothing;
  return true;
end $$;
comment on function privado.operacao_tirar_do_arquivo(uuid, uuid) is
  'Tira uma decisão do arquivo automático de "Exportar meus dados". Repetir não muda nada. Só o service_role executa.';

-- ── 2. O motivo da suspensão ──────────────────────────────────────────────────
-- A pessoa suspensa lê o motivo no app e no arquivo. Ele diz a regra descumprida, e não como a equipe soube.

create function privado.motivo_cita_denuncia(p_motivo text)
returns boolean language sql immutable set search_path to '' as $$
  select coalesce(translate(normalize(p_motivo, nfc), 'úÚ', 'uU') ~* 'denunci', false)
$$;

create function privado.conferir_motivo_da_suspensao()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if privado.motivo_cita_denuncia(new.motivo) then
    perform public.erro(422, 'campo_invalido', 'motivo_cita_denuncia');
  end if;
  return new;
end $$;

create trigger ocorrencia_motivo_da_suspensao
  before insert on public.ocorrencia
  for each row when (new.tipo = 'suspensao')
  execute function privado.conferir_motivo_da_suspensao();

-- O motivo que a pessoa lê. O gravado antes desta regra, se não a segue, vira a frase que o app já usa quando não há motivo.
create function privado.motivo_da_suspensao(p_motivo text)
returns text language sql immutable set search_path to '' as $$
  select case when p_motivo is null or privado.motivo_cita_denuncia(p_motivo) then 'Suspensão de conta pela Equipe Frila' else p_motivo end
$$;

do $situacao$
declare
  c_antes constant text := 'coalesce(v_susp.motivo, ''Suspensão de conta pela Equipe Frila'')';
  v_def   text := pg_get_functiondef('public.situacao_da_conta()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'situacao_da_conta mudou: confira onde entra o motivo da suspensão';
  end if;
  execute replace(v_def, c_antes, 'privado.motivo_da_suspensao(v_susp.motivo)');
end $situacao$;

-- ── 3. As ocorrências que entram ──────────────────────────────────────────────

create function privado.ocorrencias_do_arquivo(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id',           o.id,
           'tipo',         o.tipo,
           'papel',        case when o.autor_id = p_usuario then 'autor' else 'alvo' end,
           'criada_em',    o.criada_em,
           'resolvido_em', o.resolvido_em,
           'motivo',       case when o.autor_id = p_usuario then o.motivo when o.tipo = 'suspensao' then privado.motivo_da_suspensao(o.motivo) end)
         order by o.criada_em desc, o.id), '[]'::jsonb)
    from public.ocorrencia o
   -- O que a pessoa abriu. O que ela gravou como equipe (suspensão e atos de tipo suporte) é sobre outras pessoas, e não entra.
   where (o.autor_id = p_usuario
          and (o.tipo in ('denuncia', 'contestacao', 'revisao_despacho', 'cancelamento') or (o.tipo = 'suporte' and o.origem = 'app')))
      or (o.usuario_id = p_usuario
          and o.tipo in ('suspensao', 'cancelamento')
          and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id))
$$;
comment on function privado.ocorrencias_do_arquivo(uuid) is
  'As ocorrências do arquivo do titular, por lista do que entra: as que ele abriu, e a suspensão e o cancelamento que atingiram a conta dele. Tipo novo só entra se for posto aqui.';

-- ── 4. A regra que a equipe aplicou ───────────────────────────────────────────
-- Quem teve o conteúdo retirado lê a regra que a equipe escolheu ao decidir, e nunca o motivo marcado por quem denunciou (D2). As
-- frases completam "porque as Regras da Comunidade ...". Cada uma é um item da seção 1 das Regras.

create function privado.regra_da_comunidade(p_chave text)
returns text language sql immutable set search_path to '' as $$
  select case p_chave
           when 'conteudo_intimo'  then 'proíbem nudez, conteúdo sexual e imagem de outra pessoa sem autorização'
           when 'ofensa'           then 'proíbem ofender, ameaçar, assediar ou perseguir qualquer pessoa'
           when 'discriminacao'    then 'proíbem discriminar por sexo, origem, raça, cor, idade, deficiência, estado civil, situação familiar, religião, orientação sexual ou aparência física'
           when 'violencia'        then 'proíbem publicar atos de violência'
           when 'contato'          then 'proíbem inserir dados de contato direto em textos livres'
           when 'golpe'            then 'proíbem pedir adiantamentos financeiros, códigos de verificação, senhas de acesso, dados bancários ou divulgar vagas falsas'
           when 'dado_de_terceiro' then 'proíbem divulgar fotos, documentos ou dados de terceiros sem a expressa e comprovada autorização do titular'
         end
$$;

create table privado.regra_da_decisao (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  regra         text not null constraint regra_da_decisao_conhecida check (privado.regra_da_comunidade(regra) is not null),
  gravada_por   uuid not null references public.usuario (id),
  gravada_em    timestamptz not null default privado.agora()
);
comment on table privado.regra_da_decisao is
  'A regra das Regras da Comunidade que a equipe aplicou ao retirar um conteúdo, por ocorrência: a da moderação, ou a denúncia decidida. Nunca sai do motivo de quem denunciou. Só privado.operacao_gravar_regra escreve aqui.';
alter table privado.regra_da_decisao enable row level security;
revoke all on privado.regra_da_decisao from public, anon, authenticated, service_role;

create function privado.ato_da_equipe(p_motivo text, p_resultado text)
returns text language sql immutable set search_path to '' as $$
  select case
           when p_motivo like 'Moderação Diretriz 1.2%' or p_resultado like 'Vaga ocultada em até 24h%' or p_resultado like 'Texto livre da vaga ocultado%' then 'conteudo_retirado'
           when p_motivo like 'Moderação Reexibir%' or p_resultado like 'Vaga reexibida%' or p_resultado like 'Texto livre da vaga reexibido%' then 'conteudo_devolvido'
         end
$$;
comment on function privado.ato_da_equipe(text, text) is
  'Que ato da Equipe Frila uma ocorrência de tipo suporte registra, pelos textos fixos que as operações gravam (20260929230000 e 20260930171205): o começo do motivo ou o resultado. O motivo some quando quem decidiu exclui a própria conta. Nulo: não é ato conhecido.';

create function privado.operacao_gravar_regra(ocorrencia_id uuid, regra text, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_o public.ocorrencia%rowtype;
begin
  select * into v_o from public.ocorrencia o
   where o.id = operacao_gravar_regra.ocorrencia_id
     and (o.tipo = 'denuncia' or (o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'));
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.operacao_exigir_operador(operacao_gravar_regra.operador_id, v_o.usuario_id);
  if privado.regra_da_comunidade(operacao_gravar_regra.regra) is null then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  insert into privado.regra_da_decisao as r (ocorrencia_id, regra, gravada_por)
  values (v_o.id, operacao_gravar_regra.regra, operacao_gravar_regra.operador_id)
  on conflict on constraint regra_da_decisao_pkey do update
    set regra = excluded.regra, gravada_por = excluded.gravada_por, gravada_em = excluded.gravada_em;
  return true;
end $$;
comment on function privado.operacao_gravar_regra(uuid, text, uuid) is
  'Grava, ou corrige, a regra que a equipe aplicou ao retirar um conteúdo. As chaves são as de privado.regra_da_comunidade. Só o service_role executa.';

-- ── 5. As decisões sobre o conteúdo ───────────────────────────────────────────
-- As frases são as do Jurídico (D2 e J23), só com o dia de Brasília. Sem regra gravada, a retirada cita a seção 8 dos Termos de Uso.
-- `Você pode contestar.` sai até o quinto dia útil. Só a retirada entra, e a volta só depois de uma retirada.

-- O encaixe da denúncia urgente. Hoje não devolve nada: quem trouxer a decisão da denúncia (20261224300000) recria esta função e
-- devolve uma linha por fato, `retirado` ou `voltou`. `referencia` é o conteúdo, para a foto não sair duas vezes. `regra` é a chave que
-- a equipe gravou em privado.regra_da_decisao, obrigatória em `retirado`: a seção 8 não fala de nudez. O caso com roteiro próprio não
-- entra.
create function privado.decisoes_da_denuncia(p_usuario uuid)
returns table (referencia uuid, situacao text, em timestamptz, regra text)
language sql stable security definer set search_path to '' as $$
  select null::uuid, null::text, null::timestamptz, null::text where false
$$;
comment on function privado.decisoes_da_denuncia(uuid) is
  'Encaixe de privado.decisoes_sobre_conteudo: os fatos da denúncia urgente que atingiram o conteúdo do titular, com a regra que a equipe gravou. Vazia até a decisão da denúncia chegar ao banco.';

-- A foto muda de estado sem guardar o dia. Aqui fica o dia em que ela foi retirada e, se for o caso, o dia em que voltou. Apagar ou
-- trocar a própria foto não é decisão da equipe, e não entra.
create table privado.decisao_da_foto (
  id       bigint generated always as identity primary key,
  midia_id uuid not null references privado.midia (id) on delete cascade,
  situacao text not null constraint decisao_da_foto_situacao check (situacao in ('retirado', 'voltou')),
  em       timestamptz not null default privado.agora()
);
create index decisao_da_foto_midia on privado.decisao_da_foto (midia_id);
comment on table privado.decisao_da_foto is
  'O dia em que uma foto de perfil foi retirada e o dia em que voltou depois disso. Sem a imagem e sem o porquê. Lida por privado.decisoes_sobre_conteudo.';
alter table privado.decisao_da_foto enable row level security;
revoke all on privado.decisao_da_foto from public, anon, authenticated, service_role;

create function privado.anotar_decisao_da_foto()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.estado <> 'aprovada' then
    insert into privado.decisao_da_foto (midia_id, situacao) values (new.id, 'retirado');
  elsif (select f.situacao from privado.decisao_da_foto f where f.midia_id = new.id order by f.id desc limit 1) = 'retirado' then
    insert into privado.decisao_da_foto (midia_id, situacao) values (new.id, 'voltou');
  end if;
  return null;
end $$;
create trigger midia_anota_decisao
  after update of estado on privado.midia
  for each row when ((old.estado = 'ocultada' and new.estado in ('recusada', 'nao_publicada')) or (old.estado <> 'aprovada' and new.estado = 'aprovada'))
  execute function privado.anotar_decisao_da_foto();

create function privado.decisoes_sobre_conteudo(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  with ato (em, id, chave, situacao, regra) as (
    -- A vaga, ou o texto dela, que a equipe tirou do ar ou devolveu. A ocorrência não diz qual vaga: a conta é por casa.
    select o.criada_em, o.id, concat(o.estabelecimento_id, coalesce(o.motivo like '%(texto)%' or o.resultado like 'Texto%', false)),
           case privado.ato_da_equipe(o.motivo, o.resultado) when 'conteudo_retirado' then 'retirado' when 'conteudo_devolvido' then 'voltou' end,
           (select r.regra from privado.regra_da_decisao r where r.ocorrencia_id = o.id)
      from public.ocorrencia o
     where o.usuario_id = p_usuario and o.autor_id <> p_usuario and o.tipo = 'suporte'
       and privado.ato_da_equipe(o.motivo, o.resultado) is not null
       and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id)
  ), fato (em, situacao, regra) as (
    -- Só volta o que foi retirado antes: há mais retiradas do que voltas até ali.
    select a.em, a.situacao, a.regra
      from (select x.*, count(*) filter (where x.situacao = 'retirado') over antes as retiradas,
                        count(*) filter (where x.situacao = 'voltou') over antes as voltas
              from ato x window antes as (partition by x.chave order by x.em, x.id rows between unbounded preceding and 1 preceding)) a
     where a.situacao = 'retirado' or a.retiradas > a.voltas
    union all
    select d.em, d.situacao, d.regra
      from (select x.*, lag(x.situacao) over (partition by x.referencia order by x.em) as anterior
              from privado.decisoes_da_denuncia(p_usuario) x where x.situacao in ('retirado', 'voltou')) d
     where d.situacao = 'retirado' or d.anterior = 'retirado'
    union all
    select f.em, f.situacao,
           (select r.regra from privado.regra_da_decisao r join public.ocorrencia d on d.id = r.ocorrencia_id where d.midia_id = m.id order by r.gravada_em desc limit 1)
      from privado.decisao_da_foto f
      join privado.midia m on m.id = f.midia_id
     where (m.estabelecimento_id is null and m.dono_usuario_id = p_usuario
            or m.estabelecimento_id in (select e.estabelecimento_id from public.membro_estabelecimento e where e.usuario_id = p_usuario))
       and not exists (select 1 from privado.decisoes_da_denuncia(p_usuario) d where d.referencia = m.id)
       and not exists (select 1 from public.ocorrencia d join privado.ocorrencia_fora_do_arquivo x on x.ocorrencia_id = d.id where d.midia_id = m.id)
  ), linha (em, texto) as (
    select f.em, format(case
             when f.situacao = 'voltou' then 'Conteúdo voltou a aparecer em %1$s.'
             when f.regra is not null   then 'Conteúdo retirado em %1$s, porque as Regras da Comunidade %2$s.'
             else 'Conteúdo retirado em %1$s, com base na seção 8 dos Termos de Uso (regras de conduta).'
           end, to_char(f.em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), privado.regra_da_comunidade(f.regra))
           || case when f.situacao = 'retirado' and (privado.agora() at time zone 'America/Sao_Paulo')::date <= privado.prazo_de_resposta(f.em)
                then ' Você pode contestar.' else '' end
      from fato f
  )
  select coalesce(jsonb_agg(l.texto order by l.em, l.texto), '[]'::jsonb) from linha l
$$;
comment on function privado.decisoes_sobre_conteudo(uuid) is
  'As decisões que atingiram o conteúdo do titular, em frases prontas e só com o dia (D2 e J23): a retirada, e a volta depois dela. Decisão de tipo novo só entra se for posta aqui.';

-- ── 6. O arquivo ──────────────────────────────────────────────────────────────

-- No arquivo, o estado da foto é o da última decisão tomada sobre ela, e não se ela está no ar neste momento. A foto que já deu lugar a
-- outra é `removida`, como em qualquer troca, e a que a equipe retirou é `recusada`.
create function privado.midias_do_arquivo(p_usuario uuid, p_midias jsonb)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(case when x.m ->> 'estado' <> 'ocultada' then x.m
           else x.m || jsonb_build_object('estado', case
             when exists (select 1 from privado.decisoes_da_denuncia(p_usuario) d where d.referencia = (x.m ->> 'id')::uuid and d.situacao = 'retirado') then 'recusada'
             when exists (select 1 from jsonb_array_elements(p_midias) with ordinality y (m, n)
                           where y.m -> 'estabelecimento_id' is not distinct from x.m -> 'estabelecimento_id'
                             and (y.m ->> 'estado' = 'aprovada' or (y.m ->> 'estado' = 'ocultada' and y.n < x.n))) then 'removida'
             else 'aprovada' end) end order by x.n), '[]'::jsonb)
    from jsonb_array_elements(p_midias) with ordinality x (m, n)
$$;

-- O encaixe dos textos. Hoje devolve o arquivo como veio: nenhum texto que sai nele muda antes de uma decisão. Quem trouxer essa mudança
-- (20261224261000) recria esta função para pôr de volta, no arquivo, o texto que a própria pessoa escreveu.
create function privado.textos_do_arquivo(p_usuario uuid, p_arquivo jsonb)
returns jsonb language sql stable security definer set search_path to '' as $$ select p_arquivo $$;
comment on function privado.textos_do_arquivo(uuid, jsonb) is
  'Encaixe de privado.meus_dados: o arquivo sai com o texto que a pessoa escreveu, enquanto não houver decisão sobre ele.';

alter function privado.meus_dados(uuid) rename to meus_dados_colecoes;

create function privado.meus_dados(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select privado.textos_do_arquivo(p_usuario, c.j || jsonb_build_object(
    'aviso',       'Este arquivo não traz tudo o que o Frila guarda. Para proteger outras pessoas, ele não diz se houve denúncia sobre você, quem denunciou nem se um conteúdo seu ficou escondido durante uma análise. Isso vale para todas as contas. Para pedir mais, escreva para suporte@frilabr.com.',
    'midias',      privado.midias_do_arquivo(p_usuario, c.j -> 'midias'),
    'ocorrencias', privado.ocorrencias_do_arquivo(p_usuario),
    'decisoes',    privado.decisoes_sobre_conteudo(p_usuario)))
    from (select privado.meus_dados_colecoes(p_usuario) as j) c
$$;
comment on function privado.meus_dados(uuid) is
  'O arquivo de "Exportar meus dados" (LGPD, art. 18): as coleções de privado.meus_dados_colecoes, o aviso igual para todas as contas, as ocorrências por lista do que entra e as decisões sobre o conteúdo (contrato 0.2.140). O documento pessoal só sai como máscara.';
comment on function privado.meus_dados_colecoes(uuid) is
  'As coleções do arquivo do titular. Não é a exportação: quem exporta chama privado.meus_dados, que troca `ocorrencias` e `midias`.';

revoke all on function privado.operacao_tirar_do_arquivo(uuid, uuid), privado.motivo_cita_denuncia(text), privado.motivo_da_suspensao(text), privado.anotar_decisao_da_foto(), privado.regra_da_comunidade(text), privado.operacao_gravar_regra(uuid, text, uuid),
  privado.ato_da_equipe(text, text), privado.conferir_motivo_da_suspensao(), privado.decisoes_da_denuncia(uuid),
  privado.ocorrencias_do_arquivo(uuid), privado.decisoes_sobre_conteudo(uuid), privado.midias_do_arquivo(uuid, jsonb), privado.textos_do_arquivo(uuid, jsonb), privado.meus_dados_colecoes(uuid), privado.meus_dados(uuid)
  from public, anon, authenticated, service_role;
grant execute on function privado.operacao_tirar_do_arquivo(uuid, uuid), privado.operacao_gravar_regra(uuid, text, uuid), privado.meus_dados(uuid)
  to service_role;
