-- "Exportar meus dados" passa a dizer o que não traz e a listar só o que entra (contrato 0.2.140).
--
-- Parecer do Jurídico de 24/12/2026 (J15; LGPD, arts. 18 e 19). O arquivo avisa que não é completo, com a mesma frase para todas as
-- contas, e quem pedir mais recebe resposta de uma pessoa. As ocorrências saem por lista do que entra:
--   * o que a própria pessoa escreveu ou abriu;
--   * suspensão e cancelamento que atingiram a conta dela;
--   * as decisões sobre o conteúdo dela, em frases prontas, só com o dia (chave nova `decisoes`).
-- Tipo novo de ocorrência não entra sozinho: alguém tem de pôr na lista.
--
-- `privado.meus_dados` continua com a mesma assinatura, e a Edge Function não muda. Esta migração não depende de nenhuma outra que
-- ainda não esteja no real, e pode ir antes ou depois de 20261216153000.
--
-- Volta: apagar o gatilho ocorrencia_motivo_da_suspensao e as funções criadas aqui, e renomear privado.meus_dados_colecoes de volta
-- para privado.meus_dados. A tabela privado.ocorrencia_fora_do_arquivo só sai depois de conferir que está vazia.

select set_config('lock_timeout', '2s', true);

-- ── 1. O caso que não é listado ───────────────────────────────────────────────
-- Há casos que o Jurídico precisa ver antes de qualquer resposta. A equipe marca a decisão, e ela não sai no arquivo automático.

create table privado.ocorrencia_fora_do_arquivo (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  marcada_por   uuid not null references public.usuario (id),
  marcada_em    timestamptz not null default privado.agora()
);
comment on table privado.ocorrencia_fora_do_arquivo is
  'Decisões que não saem no arquivo automático de "Exportar meus dados": o pedido sobre elas é respondido por uma pessoa, depois do Jurídico. Só privado.operacao_tirar_do_arquivo escreve aqui.';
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
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  return new;
end $$;

create trigger ocorrencia_motivo_da_suspensao
  before insert on public.ocorrencia
  for each row when (new.tipo = 'suspensao')
  execute function privado.conferir_motivo_da_suspensao();

-- ── 3. As ocorrências que entram ──────────────────────────────────────────────

create function privado.ocorrencias_do_arquivo(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id',           o.id,
           'tipo',         o.tipo,
           'papel',        case when o.autor_id = p_usuario then 'autor' else 'alvo' end,
           'criada_em',    o.criada_em,
           'resolvido_em', o.resolvido_em,
           'motivo',       case when o.autor_id = p_usuario then o.motivo
                                when o.tipo = 'suspensao' and not privado.motivo_cita_denuncia(o.motivo) then o.motivo end)
         order by o.criada_em desc, o.id), '[]'::jsonb)
    from public.ocorrencia o
   where o.autor_id = p_usuario
      or (o.usuario_id = p_usuario
          and o.tipo in ('suspensao', 'cancelamento')
          and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id))
$$;
comment on function privado.ocorrencias_do_arquivo(uuid) is
  'As ocorrências do arquivo do titular, por lista do que entra: as que ele abriu, e a suspensão e o cancelamento que atingiram a conta dele. Tipo novo só entra se for posto aqui.';

-- ── 4. As decisões sobre o conteúdo ───────────────────────────────────────────
-- As frases são as do Jurídico (J15), só com o dia de Brasília. A regra é sempre a mesma: a seção 8 dos Termos de Uso é a que diz o
-- que não pode ser publicado. A decisão da equipe sobre a vaga se reconhece pelos textos fixos que as operações de moderação gravam
-- (20260929230000 e 20260930171205): o começo do motivo ou o resultado. O motivo some quando quem decidiu exclui a própria conta.

create function privado.ato_da_equipe(p_motivo text, p_resultado text)
returns text language sql immutable set search_path to '' as $$
  select case
           when p_motivo like 'Moderação Diretriz 1.2%' or p_resultado like 'Vaga ocultada em até 24h%' or p_resultado like 'Texto livre da vaga ocultado%' then 'conteudo_retirado'
           when p_motivo like 'Moderação Reexibir%' or p_resultado like 'Vaga reexibida%' or p_resultado like 'Texto livre da vaga reexibido%' then 'conteudo_devolvido'
         end
$$;
comment on function privado.ato_da_equipe(text, text) is
  'Que ato da Equipe Frila uma ocorrência de tipo suporte registra, pelos textos fixos do motivo e do resultado. Nulo: não é ato conhecido.';

create function privado.decisoes_sobre_conteudo(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  with decisao (em, frase) as (
    -- A vaga, ou o texto dela, que a equipe tirou do ar ou devolveu.
    select o.criada_em,
           case privado.ato_da_equipe(o.motivo, o.resultado)
             when 'conteudo_retirado'  then 'Conteúdo retirado em %s, pela regra da seção 8 dos Termos de Uso. Você pode contestar.'
             when 'conteudo_devolvido' then 'Conteúdo voltou a aparecer em %s.' end
      from public.ocorrencia o
     where o.usuario_id = p_usuario and o.autor_id <> p_usuario and o.tipo = 'suporte'
       and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id)
    union all
    -- A foto escondida que espera a decisão da equipe: o dia em que ela saiu do ar.
    select coalesce((select min(d.criada_em) from public.ocorrencia d where d.midia_id = m.id and d.tipo = 'denuncia'
                      group by d.autor_id order by 1 offset 1 limit 1), m.atualizado_em),
           'Conteúdo escondido em %s, de forma provisória.'
      from privado.midia m
     where m.estado = 'ocultada'
       and (m.estabelecimento_id is null and m.dono_usuario_id = p_usuario
            or m.estabelecimento_id in (select e.estabelecimento_id from public.membro_estabelecimento e where e.usuario_id = p_usuario))
       and not exists (select 1 from public.ocorrencia d join privado.ocorrencia_fora_do_arquivo f on f.ocorrencia_id = d.id where d.midia_id = m.id)
  )
  select coalesce(jsonb_agg(format(frase, to_char(em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY')) order by em, frase), '[]'::jsonb)
    from decisao
   where frase is not null
$$;
comment on function privado.decisoes_sobre_conteudo(uuid) is
  'As decisões que atingiram o conteúdo do titular, em frases prontas e só com o dia (J15). Decisão de tipo novo só entra se for posta aqui.';

-- ── 5. O arquivo ──────────────────────────────────────────────────────────────

alter function privado.meus_dados(uuid) rename to meus_dados_colecoes;

create function privado.meus_dados(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select privado.meus_dados_colecoes(p_usuario) || jsonb_build_object(
    'aviso',       'Este arquivo não traz tudo o que o Frila guarda. Para proteger outras pessoas, ele não diz se houve denúncia sobre você nem quem denunciou. Isso vale para todas as contas. Para pedir mais, escreva para suporte@frilabr.com.',
    'ocorrencias', privado.ocorrencias_do_arquivo(p_usuario),
    'decisoes',    privado.decisoes_sobre_conteudo(p_usuario))
$$;
comment on function privado.meus_dados(uuid) is
  'O arquivo de "Exportar meus dados" (LGPD, art. 18): as coleções de privado.meus_dados_colecoes, o aviso igual para todas as contas, as ocorrências por lista do que entra e as decisões sobre o conteúdo (contrato 0.2.140). O documento pessoal só sai como máscara.';
comment on function privado.meus_dados_colecoes(uuid) is
  'As coleções do arquivo do titular. Não é a exportação: quem exporta chama privado.meus_dados, que troca `ocorrencias`.';

revoke all on function privado.operacao_tirar_do_arquivo(uuid, uuid), privado.motivo_cita_denuncia(text), privado.ato_da_equipe(text, text), privado.conferir_motivo_da_suspensao(),
  privado.ocorrencias_do_arquivo(uuid), privado.decisoes_sobre_conteudo(uuid), privado.meus_dados_colecoes(uuid), privado.meus_dados(uuid)
  from public, anon, authenticated, service_role;
grant execute on function privado.operacao_tirar_do_arquivo(uuid, uuid), privado.meus_dados(uuid) to service_role;
