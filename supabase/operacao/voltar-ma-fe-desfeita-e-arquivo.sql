-- A volta da migração 20261224321000. Vai ao servidor como migração nova, nunca à mão.
--
-- O e-mail da má-fé desfeita volta a não dizer o efeito, o arquivo dos dados volta a mostrar a retirada sem classificação, e
-- liberar um caso volta a não pedir regra. Os e-mails na fila são montados na hora do envio, então saem no formato antigo, que
-- as duas versões da função `enviar-email` entendem. As classificações `termos` são apagadas: a frase delas é a de antes.
--
-- Antes da primeira mudança confere cada função e o bloco do vigia; se outra migração mexeu neles, PARA sem trocar nada. Vai
-- num bloco só.

do $volta$
declare
  v_def text;
begin
  perform set_config('lock_timeout', '2s', true);
  if md5(pg_get_functiondef('privado.dados_do_email_da_ma_fe(uuid)'::regprocedure)) <> '687342d27c8cf090620a1bb4db47c85d' then
    raise exception 'voltar_ma_fe_desfeita: privado.dados_do_email_da_ma_fe não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.ma_fe_no_arquivo(uuid)'::regprocedure)) <> '0c38e04f3ba042e363187d81c76f3481' then
    raise exception 'voltar_ma_fe_desfeita: privado.ma_fe_no_arquivo não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.decisoes_sobre_conteudo(uuid)'::regprocedure)) <> 'a79a888e276a32ab7b267f0eb742b4c2' then
    raise exception 'voltar_ma_fe_desfeita: privado.decisoes_sobre_conteudo não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure)) <> '9da5101082cc2549085cd98dcf89cdfb' then
    raise exception 'voltar_ma_fe_desfeita: privado.aplicar_ma_fe não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure)) <> '613d18e742344cf00d2596e74bdd85b9' then
    raise exception 'voltar_ma_fe_desfeita: privado.operacao_separar_denuncia não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.operacao_gravar_regra(uuid,text,uuid)'::regprocedure)) <> '46519dd772668897e108a523ed557340' then
    raise exception 'voltar_ma_fe_desfeita: privado.operacao_gravar_regra não está como a 20261224321000 deixou';
  end if;
  -- O aviso fixo: basta a frase estar lá uma vez, porque outra migração pode ter mexido noutra parte do arquivo.
  v_def := pg_get_functiondef('privado.meus_dados(uuid)'::regprocedure);
  if length(v_def) - length(replace(v_def, 'Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. ', '')) <> length('Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. ') then
    raise exception 'voltar_ma_fe_desfeita: privado.meus_dados não está como a 20261224321000 deixou';
  end if;

  -- Só o bloco desta migração, sem a linha em que ele se apoiou: outra migração pode ter entrado entre os dois.
  v_def := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  if length(v_def) - length(replace(v_def, $b$  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

$b$, '')) <> length($b$  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

$b$) then
    raise exception 'voltar_ma_fe_desfeita: verificar_saude não está como a 20261224321000 deixou';
  end if;

  execute replace(pg_get_functiondef('privado.meus_dados(uuid)'::regprocedure), 'Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. ', '');
  v_def := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  execute replace(v_def, $b$  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

$b$, '');
  execute replace(pg_get_functiondef('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure), $b$  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if not v_separa and privado.denuncia_separada(v_id) and privado.retirado_sem_regra(v_id)
     and coalesce(current_setting('frila.regra_na_liberacao', true), '') <> v_id::text then
    perform public.erro(409, 'falta_a_regra', 'regra');
  end if;
$b$, E'  perform privado.exigir_equipe_sem_relacao(v_op, v_id);\n');
  execute replace(pg_get_functiondef('privado.operacao_gravar_regra(uuid,text,uuid)'::regprocedure), $b$if operacao_gravar_regra.regra = 'crianca' then
    if v_o.tipo <> 'denuncia' then
      perform privado.recusar_regra_sem_denuncia();
    end if;
    if privado.denuncia_separada(v_o.id) or not exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and d.vista_em is not null) then
      perform public.erro(409, 'falta_liberar_o_caso', 'regra');
    end if;
  end if;
  if operacao_gravar_regra.regra is distinct from 'termos' and privado.regra_da_comunidade($b$, 'if operacao_gravar_regra.regra = ''crianca'' or privado.regra_da_comunidade(');
  execute replace(pg_get_functiondef('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure), 'set separada_em = null, vista_em = case when v_muda then v_agora else d.vista_em end where', 'set separada_em = null where');
  execute replace(pg_get_functiondef('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure), $b$ma_fe_motivo = excluded.ma_fe_motivo;
  if v_antes is not null then
    v_ate := privado.sem_automatico_ate(v_o.autor_id);
  end if;
  update privado.denuncia_detalhe d
     set ma_fe_desfeita = case when v_sim then null when v_antes is null then 'nenhum' when v_ate is null then 'voltou' else 'continua' end, ma_fe_desfeita_ate = v_ate
   where d.ocorrencia_id = v_id;
$b$, E'ma_fe_motivo = excluded.ma_fe_motivo;\n');
  execute replace(pg_get_functiondef('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure), $b$  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);
  -- Com a chave desligada, nenhuma foto sai do ar sozinha: não há efeito que volte ou continue fora.
  if not v_sim and (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    v_antes := privado.sem_automatico_ate(v_o.autor_id);
  end if;
$b$, E'  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);\n');
  execute replace(pg_get_functiondef('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure), $b$  perform pg_advisory_xact_lock(hashtextextended('ma-fe ' || o.autor_id, 0)) from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia';
  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
$b$, E'  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = ''denuncia'' for no key update;\n');
  execute replace(pg_get_functiondef('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure), E'  v_o      public.ocorrencia%rowtype;\n  v_antes  timestamptz;\n  v_ate    timestamptz;\nbegin\n', E'  v_o      public.ocorrencia%rowtype;\nbegin\n');
  execute $antiga$CREATE OR REPLACE FUNCTION privado.dados_do_email_da_ma_fe(p_ocorrencia uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('modelo', case when d.ma_fe_em is null then 'ma_fe_desfeita' when s.ate is null then 'ma_fe' else 'ma_fe_sem_automatico' end,
                            'para', u.email, 'protocolo', o.id, 'motivo', d.ma_fe_motivo)
         || case when d.ma_fe_em is not null and s.ate is not null then jsonb_build_object('vezes', privado.denuncias_de_ma_fe(o.autor_id), 'ate', s.ate) else '{}'::jsonb end
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    join public.usuario u on u.id = o.autor_id and u.estado <> 'anonimizada' and u.email is not null
   cross join lateral (select privado.sem_automatico_ate(o.autor_id) as ate) s
   where o.id = p_ocorrencia and d.ma_fe_motivo is not null
     and case when d.ma_fe_em is null then d.ma_fe_avisada = 'reconhecida' else d.ma_fe_avisada is distinct from 'reconhecida' end
$function$$antiga$;
  execute $antiga$CREATE OR REPLACE FUNCTION privado.ma_fe_no_arquivo(p_usuario uuid)
 RETURNS TABLE(em timestamp with time zone, texto text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select d.ma_fe_em, format('Em %s, a equipe concluiu que a sua denúncia de protocolo %s foi feita de má-fé. Motivo: %s.',
                            to_char(d.ma_fe_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), upper(left(replace(o.id::text, '-', ''), 8)), d.ma_fe_motivo)
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.autor_id = p_usuario and d.ma_fe_em is not null
  union all
  select privado.agora(), format('Até %s, as fotos que você denunciar por motivo comum esperam a análise da equipe antes de sair do ar.', to_char(x.ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'))
    from (select privado.sem_automatico_ate(p_usuario) as ate) x where x.ate is not null
$function$$antiga$;
  execute $antiga$CREATE OR REPLACE FUNCTION privado.decisoes_sobre_conteudo(p_usuario uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with fato (em, situacao, regra) as (
    -- A vaga, ou o texto dela, que a equipe tirou do ar.
    select o.criada_em, 'retirado', (select r.regra from privado.regra_da_decisao r where r.ocorrencia_id = o.id)
      from public.ocorrencia o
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
       and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id in (o.id, v.id))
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
       and not f.fora_do_arquivo
       -- O caso pode ser separado depois de o dia já estar anotado.
       and not exists (select 1 from privado.conteudo_escondido e
                        where e.conteudo = 'foto_perfil' and e.referencia = m.id and (e.fora_do_arquivo or privado.conteudo_separado(e.id)))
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
  select coalesce(jsonb_agg(l.texto order by l.em, l.texto), '[]'::jsonb) from (select x.em, x.texto from linha x union all select m.em, m.texto from privado.ma_fe_no_arquivo(p_usuario) m) l
$function$$antiga$;
  comment on function privado.operacao_gravar_regra(uuid, text, uuid) is 'Grava, ou corrige, a regra que a equipe aplicou ao retirar um conteúdo. As chaves são as de privado.regra_da_comunidade, menos crianca, que só entra por privado.operacao_decidir_denuncia. Só o service_role executa.';

  drop function privado.operacao_liberar_com_regra(uuid, text, uuid, text);
  drop function privado.retiradas_sem_classificar();
  drop function privado.retirado_sem_regra(uuid);
  drop function privado.recusar_regra_sem_denuncia();
  delete from privado.regra_da_decisao where regra = 'termos';
  alter table privado.regra_da_decisao drop constraint regra_da_decisao_conhecida;
  alter table privado.regra_da_decisao add constraint regra_da_decisao_conhecida check (privado.regra_da_comunidade(regra) is not null);
  alter table privado.denuncia_detalhe drop column ma_fe_desfeita_ate, drop column ma_fe_desfeita, drop column vista_em;
end $volta$;
