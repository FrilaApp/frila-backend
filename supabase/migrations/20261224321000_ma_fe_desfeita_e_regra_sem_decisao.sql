-- O aviso da má-fé desfeita diz o que mudou, e no arquivo dos dados uma retirada só aparece depois de classificada.
--
-- Pareceres J35 a J38 do Jurídico, 24/12/2026.
--   * Má-fé desfeita: o e-mail diz se o efeito automático voltou, se continua fora e até quando, ou nada, para quem não estava sem
--     ele. Quem escolhe é o servidor, depois de desfazer, e grava. O efeito vai num campo à parte: o modelo do e-mail é o mesmo, e
--     a versão anterior da função segue enviando.
--   * "Até [data]...", no e-mail e no arquivo, só com a chave da denúncia urgente ligada. No arquivo, vem logo depois da frase que
--     a causou.
--   * Retirada no arquivo dos dados só depois de classificada: uma regra gravada (`termos` é a seção 8 dos Termos) ou tirada do
--     arquivo. Sem isso fica fora, e o vigia chama a equipe. Assim a regra de crianças e adolescentes nunca sai como seção 8.
--     A foto retirada sem denúncia nenhuma não tem o que classificar, e sai como antes.
--   * O aviso fixo do arquivo passa a dizer que pode faltar decisão da equipe. É o mesmo para todas as contas, haja ou não
--     alguma esperando.
--   * Liberar um caso cuja foto já saiu pede a regra na mesma transação (privado.operacao_liberar_com_regra).
--   * A regra de crianças e adolescentes entra também na denúncia que uma pessoa olhou e liberou, na foto retirada sem a decisão
--     da denúncia urgente. Sem denúncia, a equipe não retira foto: na vaga e no texto dela, continua recusada.
--
-- Volta: supabase/operacao/voltar-ma-fe-desfeita-e-arquivo.sql.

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
  select jsonb_build_object('modelo', case when d.ma_fe_em is null then 'ma_fe_desfeita' when s.ate is null then 'ma_fe' else 'ma_fe_sem_automatico' end,
                            'para', u.email, 'protocolo', o.id, 'motivo', d.ma_fe_motivo)
         || case when d.ma_fe_em is not null and s.ate is not null then jsonb_build_object('vezes', privado.denuncias_de_ma_fe(o.autor_id), 'ate', s.ate)
                 when d.ma_fe_em is null and d.ma_fe_desfeita = 'voltou' and c.ligada then jsonb_build_object('efeito', 'voltou')
                 when d.ma_fe_em is null and d.ma_fe_desfeita = 'continua' and c.ligada then jsonb_build_object('efeito', 'continua', 'ate', d.ma_fe_desfeita_ate)
                 else '{}'::jsonb end
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    join public.usuario u on u.id = o.autor_id and u.estado <> 'anonimizada' and u.email is not null
   cross join (select ligada from privado.denuncia_urgente_chave where unica) c
   cross join lateral (select case when c.ligada then privado.sem_automatico_ate(o.autor_id) end as ate) s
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
    from (select privado.sem_automatico_ate(p_usuario) as ate) x
   where x.ate is not null and (select c.ligada from privado.denuncia_urgente_chave c where c.unica)
$$;

-- ── 3. Só o que foi classificado vai ao arquivo ───────────────────────────────

-- `termos`: a equipe conferiu, e a frase é a da seção 8 dos Termos.
alter table privado.regra_da_decisao drop constraint regra_da_decisao_conhecida;
alter table privado.regra_da_decisao add constraint regra_da_decisao_conhecida
  check (regra = 'termos' or privado.regra_da_comunidade(regra) is not null);

-- A foto do caso já saiu do ar e ninguém disse a regra.
create function privado.retirado_sem_regra(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.ocorrencia o
     where o.id = p_ocorrencia and o.tipo = 'denuncia'
       and (select f.situacao from privado.decisao_da_foto f where f.midia_id = o.midia_id order by f.id desc limit 1) = 'retirado'
       and not exists (select 1 from privado.regra_da_decisao r join public.ocorrencia d on d.id = r.ocorrencia_id where d.midia_id = o.midia_id))
$$;

-- Quantas retiradas esperam classificação: vaga e texto que a equipe tirou, e foto que saiu sem a decisão da denúncia urgente.
create function privado.retiradas_sem_classificar()
returns integer language sql stable security definer set search_path to '' as $$
  select ((select count(*) from public.ocorrencia o
            where o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
              and not exists (select 1 from privado.regra_da_decisao r where r.ocorrencia_id = o.id)
              and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id))
        + (select count(*)
             from (select distinct on (f.midia_id) f.midia_id, f.situacao, f.fora_do_arquivo from privado.decisao_da_foto f order by f.midia_id, f.id desc) u
            where u.situacao = 'retirado' and not u.fora_do_arquivo
              and exists (select 1 from public.ocorrencia d where d.midia_id = u.midia_id and d.tipo = 'denuncia')
              and not exists (select 1 from privado.regra_da_decisao r join public.ocorrencia d on d.id = r.ocorrencia_id where d.midia_id = u.midia_id)
              and not exists (select 1 from public.ocorrencia d join privado.ocorrencia_fora_do_arquivo x on x.ocorrencia_id = d.id where d.midia_id = u.midia_id)
              and not exists (select 1 from public.ocorrencia o where o.midia_id = u.midia_id and o.tipo = 'denuncia' and privado.denuncia_separada(o.id))
              and not exists (select 1 from privado.conteudo_escondido e
                               where e.conteudo = 'foto_perfil' and e.referencia = u.midia_id
                                 and (e.decisao = 'retirar' or e.fora_do_arquivo or privado.conteudo_separado(e.id)))))::integer
$$;

create or replace function privado.decisoes_sobre_conteudo(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  with fato (em, situacao, regra) as (
    -- A vaga, ou o texto dela, que a equipe tirou do ar.
    select o.criada_em, 'retirado', r.regra
      from public.ocorrencia o
      join privado.regra_da_decisao r on r.ocorrencia_id = o.id
     where o.usuario_id = p_usuario and o.autor_id <> p_usuario and o.tipo = 'suporte'
       and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
       and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id)
    union all
    -- O que voltou, quando a retirada que se desfez é uma das de cima.
    select v.criada_em, 'voltou', null
      from privado.devolucao_da_retirada l
      join public.ocorrencia v on v.id = l.devolucao_id
      join public.ocorrencia o on o.id = l.retirada_id
     where o.usuario_id = p_usuario and o.autor_id <> p_usuario and o.tipo = 'suporte'
       and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
       and exists (select 1 from privado.regra_da_decisao r where r.ocorrencia_id = o.id)
       and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id in (o.id, v.id))
    union all
    select d.em, d.situacao, d.regra
      from (select x.*, lag(x.situacao) over (partition by x.referencia order by x.em) as anterior
              from privado.decisoes_da_denuncia(p_usuario) x where x.situacao in ('retirado', 'voltou')) d
     where (d.situacao = 'retirado' and d.regra is not null) or (d.situacao = 'voltou' and d.anterior = 'retirado')
    union all
    select f.em, f.situacao, c.regra
      from privado.decisao_da_foto f
      join privado.midia m on m.id = f.midia_id
      left join lateral (select r.regra from privado.regra_da_decisao r join public.ocorrencia d on d.id = r.ocorrencia_id
                          where d.midia_id = m.id order by r.gravada_em desc limit 1) c on true
     where (m.estabelecimento_id is null and m.dono_usuario_id = p_usuario
            or m.estabelecimento_id in (select e.estabelecimento_id from public.membro_estabelecimento e where e.usuario_id = p_usuario))
       and not exists (select 1 from privado.decisoes_da_denuncia(p_usuario) d where d.referencia = m.id)
       and not f.fora_do_arquivo
       -- A foto de uma denúncia espera a classificação. Sem denúncia não há o que classificar, e vale a frase da seção 8.
       and (c.regra is not null or not exists (select 1 from public.ocorrencia o where o.midia_id = m.id and o.tipo = 'denuncia'))
       -- O caso pode ser separado depois de o dia já estar anotado.
       and not exists (select 1 from public.ocorrencia o where o.midia_id = m.id and o.tipo = 'denuncia' and privado.denuncia_separada(o.id))
       and not exists (select 1 from privado.conteudo_escondido e
                        where e.conteudo = 'foto_perfil' and e.referencia = m.id and (e.fora_do_arquivo or privado.conteudo_separado(e.id)))
  ), linha (em, texto) as (
    select f.em, format(case
             when f.situacao = 'voltou' then 'Conteúdo voltou a aparecer em %1$s.'
             when f.regra is not null and f.regra <> 'termos' then 'Conteúdo retirado em %1$s, porque as Regras da Comunidade %2$s.'
             else 'Conteúdo retirado em %1$s, com base na seção 8 dos Termos de Uso (regras de conduta).'
           end, to_char(f.em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), privado.regra_da_comunidade(f.regra))
           || case when f.situacao = 'retirado' and (privado.agora() at time zone 'America/Sao_Paulo')::date <= privado.prazo_de_resposta(f.em)
                then ' Você pode contestar.' else '' end
      from fato f
  )
  select coalesce(jsonb_agg(l.texto order by l.em, l.texto), '[]'::jsonb) from (select x.em, x.texto from linha x union all select m.em, m.texto from privado.ma_fe_no_arquivo(p_usuario) m) l
$$;

-- ── 4. Liberar e classificar na mesma transação ───────────────────────────────

create function privado.operacao_liberar_com_regra(ocorrencia_id uuid, justificativa text, operador_id uuid, regra text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid := operacao_liberar_com_regra.ocorrencia_id;
  v_r  jsonb;
begin
  if nullif(btrim(operacao_liberar_com_regra.regra), '') is null then
    perform public.erro(422, 'campo_obrigatorio', 'regra');
  end if;
  perform set_config('frila.regra_na_liberacao', v_id::text, true);
  v_r := privado.operacao_separar_denuncia(v_id, operacao_liberar_com_regra.justificativa, operacao_liberar_com_regra.operador_id, false);
  perform set_config('frila.regra_na_liberacao', '', true);
  -- A regra recusada aqui desfaz a liberação junto.
  perform privado.operacao_gravar_regra(v_id, operacao_liberar_com_regra.regra, operacao_liberar_com_regra.operador_id);
  return v_r || jsonb_build_object('regra', operacao_liberar_com_regra.regra);
end $$;
comment on function privado.operacao_liberar_com_regra(uuid, text, uuid, text) is
  'Libera o caso separado e grava a regra na mesma transação: sem regra aceita, nada muda. É o caminho do caso cuja foto já saiu do ar. Só o service_role executa.';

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
  if operacao_gravar_regra.regra is distinct from 'termos' and privado.regra_da_comunidade($b$),

        -- Liberar um caso cuja foto já saiu pede a regra na mesma transação.
        ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure, E'  perform privado.exigir_equipe_sem_relacao(v_op, v_id);\n',
$b$  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if not v_separa and privado.denuncia_separada(v_id) and privado.retirado_sem_regra(v_id)
     and coalesce(current_setting('frila.regra_na_liberacao', true), '') <> v_id::text then
    perform public.erro(409, 'falta_a_regra', 'regra');
  end if;
$b$),

        -- O aviso fixo (J23) diz que pode faltar decisão. Sai sempre igual: não conta se há alguma em conferência.
        ('privado.meus_dados(uuid)'::regprocedure, 'Este arquivo não traz tudo o que o Frila guarda. ', 'Este arquivo não traz tudo o que o Frila guarda. Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. '),

        ('privado.verificar_saude()'::regprocedure, '  -- 7. Denúncias abertas além do prazo do tipo',
$b$  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  -- 7. Denúncias abertas além do prazo do tipo$b$)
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
  'Grava, ou corrige, a classificação de uma retirada, lida no arquivo dos dados de quem publicou: uma chave de privado.regra_da_comunidade, ou termos (a seção 8 dos Termos). Sem ela a retirada não aparece. crianca só em denúncia que uma pessoa liberou; sem denúncia, recusa. Só o service_role executa.';

revoke execute on function privado.recusar_regra_sem_denuncia(), privado.retirado_sem_regra(uuid), privado.retiradas_sem_classificar(),
  privado.operacao_liberar_com_regra(uuid, text, uuid, text) from public, anon, authenticated;
grant execute on function privado.operacao_liberar_com_regra(uuid, text, uuid, text) to service_role;
