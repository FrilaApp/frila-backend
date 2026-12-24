-- O aviso da má-fé desfeita diz o que mudou, e a regra de crianças e adolescentes chega às fotos retiradas sem a decisão da denúncia urgente.
--
-- Pareceres J35 a J38 do Jurídico, 24/12/2026.
--   * Má-fé desfeita: o e-mail diz se o efeito automático voltou, se continua fora e até quando, ou nada, para quem não estava sem ele. Quem
--     escolhe é o servidor, depois de desfazer, e grava: outra decisão antes de o e-mail sair não muda o que esta fez.
--   * No arquivo dos dados, "Até [data]..." vem logo depois da frase de má-fé que a causou, também quando as duas são do mesmo dia.
--   * operacao_gravar_regra aceita a regra de crianças e adolescentes na denúncia que uma pessoa olhou e liberou. Serve à foto retirada com a
--     chave desligada, que não passa pela decisão. Sem denúncia, a equipe não retira foto: na vaga e no texto dela, continua recusada.
--   * Enquanto o caso está separado, a foto retirada por esse caminho também não aparece no arquivo dos dados.
--
-- Volta: recriar privado.dados_do_email_da_ma_fe e privado.ma_fe_no_arquivo da 20261224310000 e desfazer as trocas da seção 3. As colunas podem ficar.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que se guarda ────────────────────────────────────────────────────────

alter table privado.denuncia_detalhe
  add column vista_em            timestamptz,
  add column ma_fe_desfeita      text constraint denuncia_detalhe_ma_fe_desfeita check (ma_fe_desfeita in ('voltou', 'continua', 'nenhum')),
  add column ma_fe_desfeita_ate  timestamptz,
  add constraint denuncia_detalhe_ma_fe_desfeita_ate check ((ma_fe_desfeita_ate is not null) = (ma_fe_desfeita is not distinct from 'continua'));
comment on column privado.denuncia_detalhe.vista_em is
  'Quando uma pessoa da equipe olhou o caso e o liberou: conteúdo comum, sem sinal de crime. Quem foi está na linha de auditoria. Nulo: ninguém liberou.';
comment on column privado.denuncia_detalhe.ma_fe_desfeita is
  'O que mudou para quem denunciou quando a má-fé desta denúncia foi desfeita: a foto que ele denuncia voltou a poder sair do ar na hora, continua sem isso por outras decisões, ou nada mudou. Nulo: não foi desfeita.';
comment on column privado.denuncia_detalhe.ma_fe_desfeita_ate is 'Só em `continua`: até quando, contado depois de desfazer.';

-- ── 2. O que quem denunciou lê ────────────────────────────────────────────────

create or replace function privado.dados_do_email_da_ma_fe(p_ocorrencia uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('modelo', case when d.ma_fe_em is not null then case when s.ate is null then 'ma_fe' else 'ma_fe_sem_automatico' end
                                           when d.ma_fe_desfeita in ('voltou', 'continua') then 'ma_fe_desfeita_' || d.ma_fe_desfeita
                                           else 'ma_fe_desfeita' end,
                            'para', u.email, 'protocolo', o.id, 'motivo', d.ma_fe_motivo)
         || case when d.ma_fe_em is not null and s.ate is not null then jsonb_build_object('vezes', privado.denuncias_de_ma_fe(o.autor_id), 'ate', s.ate)
                 when d.ma_fe_em is null and d.ma_fe_desfeita_ate is not null then jsonb_build_object('ate', d.ma_fe_desfeita_ate)
                 else '{}'::jsonb end
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    join public.usuario u on u.id = o.autor_id and u.estado <> 'anonimizada' and u.email is not null
   cross join lateral (select privado.sem_automatico_ate(o.autor_id) as ate) s
   where o.id = p_ocorrencia and d.ma_fe_motivo is not null
     and case when d.ma_fe_em is null then d.ma_fe_avisada = 'reconhecida' else d.ma_fe_avisada is distinct from 'reconhecida' end
$$;

create or replace function privado.ma_fe_no_arquivo(p_usuario uuid)
returns table (em timestamptz, texto text) language sql stable security definer set search_path to '' as $$
  with ma_fe as (
    select d.ma_fe_em, format('Em %s, a equipe concluiu que a sua denúncia de protocolo %s foi feita de má-fé. Motivo: %s.',
                              to_char(d.ma_fe_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), upper(left(replace(o.id::text, '-', ''), 8)), d.ma_fe_motivo) as frase
      from public.ocorrencia o
      join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
     where o.autor_id = p_usuario and d.ma_fe_em is not null
  )
  select m.ma_fe_em, m.frase from ma_fe m
  union all
  -- Logo depois da mais nova, que é a que causou.
  select (select max(m.ma_fe_em) from ma_fe m) + interval '1 microsecond',
         format('Até %s, as fotos que você denunciar por motivo comum esperam a análise da equipe antes de sair do ar.', to_char(x.ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'))
    from (select privado.sem_automatico_ate(p_usuario) as ate) x where x.ate is not null
$$;

-- ── 3. As funções que mudam em poucas linhas ──────────────────────────────────

-- Sem denúncia, a frase desta regra não se aplica à vaga nem ao texto, e a seção 8 dos Termos não fala de crianças: a decisão sai do arquivo.
create function privado.recusar_regra_sem_denuncia()
returns void language plpgsql set search_path to '' as $$
begin
  raise sqlstate 'PGRST' using
    message = json_build_object('code', 'campo_invalido', 'message', 'campo_invalido', 'details', 'regra',
                                'hint', 'Sem denúncia, esta regra não se grava. Tire esta decisão do arquivo dos dados: ./scripts/moderar.sh tirar-do-arquivo <ocorrencia> <operador>.')::text,
    detail  = json_build_object('status', 422, 'headers', json_build_object())::text;
end $$;

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select *
      from (values
        -- Duas decisões ao mesmo tempo sobre a mesma conta: a segunda espera e conta o que a primeira fez.
        ('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure, E'  v_o      public.ocorrencia%rowtype;\nbegin\n',
         E'  v_o      public.ocorrencia%rowtype;\n  v_antes  timestamptz;\n  v_ate    timestamptz;\nbegin\n'),
        ('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure, E'  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = ''denuncia'' for no key update;\n',
$b$  perform pg_advisory_xact_lock(hashtextextended('ma-fe ' || o.autor_id, 0)) from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia';
  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
$b$),
        ('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure, E'  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);\n',
$b$  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);
  -- Com a chave desligada, nenhuma foto sai do ar sozinha: não há efeito que volte ou continue fora.
  if not v_sim and (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    v_antes := privado.sem_automatico_ate(v_o.autor_id);
  end if;
$b$),
        ('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure, E'ma_fe_motivo = excluded.ma_fe_motivo;\n',
$b$ma_fe_motivo = excluded.ma_fe_motivo;
  if v_antes is not null then
    v_ate := privado.sem_automatico_ate(v_o.autor_id);
  end if;
  update privado.denuncia_detalhe d
     set ma_fe_desfeita = case when v_sim then null when v_antes is null then 'nenhum' when v_ate is null then 'voltou' else 'continua' end, ma_fe_desfeita_ate = v_ate
   where d.ocorrencia_id = v_id;
$b$),

        -- Liberar é uma pessoa dizendo que olhou. Fica gravado mesmo quando não há conteúdo escondido, como na foto retirada com a chave desligada.
        ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure, 'set separada_em = null where', 'set separada_em = null, vista_em = case when v_muda then v_agora else d.vista_em end where'),

        ('privado.operacao_gravar_regra(uuid,text,uuid)'::regprocedure, 'if operacao_gravar_regra.regra = ''crianca'' or privado.regra_da_comunidade(',
$b$if operacao_gravar_regra.regra = 'crianca' then
    if v_o.tipo <> 'denuncia' then
      perform privado.recusar_regra_sem_denuncia();
    end if;
    if privado.denuncia_separada(v_o.id) or not exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and d.vista_em is not null) then
      perform public.erro(409, 'falta_liberar_o_caso', 'regra');
    end if;
  end if;
  if privado.regra_da_comunidade($b$),

        -- A foto retirada antes de o caso ser separado não tem conteúdo escondido que diga isso: quem diz é a denúncia.
        ('privado.decisoes_sobre_conteudo(uuid)'::regprocedure, 'and not f.fora_do_arquivo',
         'and not f.fora_do_arquivo and not exists (select 1 from public.ocorrencia o where o.midia_id = m.id and o.tipo = ''denuncia'' and privado.denuncia_separada(o.id))')
      ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

comment on function privado.operacao_gravar_regra(uuid, text, uuid) is
  'Grava, ou corrige, a regra que a equipe aplicou ao retirar um conteúdo. As chaves são as de privado.regra_da_comunidade. crianca só em denúncia que uma pessoa liberou por privado.operacao_separar_denuncia; sem denúncia, recusa. Só o service_role executa.';

revoke execute on function privado.recusar_regra_sem_denuncia() from public, anon, authenticated;
