-- A volta da migração 20261224321000. Vai ao servidor como migração nova, nunca à mão.
--
-- O e-mail da má-fé desfeita volta a não dizer o efeito, o arquivo dos dados volta a mostrar a retirada sem classificação, e
-- liberar um caso volta a não pedir escolha. Os e-mails na fila são montados na hora do envio, então saem no formato antigo, que
-- as duas versões da função `enviar-email` entendem.
--
-- RECUSA se alguma retirada apareceria diferente com a regra antiga: pendente, `crianca`, caso separado, ou classificação que só
-- a tabela nova guarda (a regra antiga citaria a seção 8 no lugar). Antes da primeira mudança confere também cada função e o
-- bloco do vigia; se outra migração mexeu neles, PARA sem trocar nada. Vai num bloco só.

do $volta$
declare
  v_def   text;
  v_quais text;
begin
  perform set_config('lock_timeout', '2s', true);
  -- Ninguém grava, classifica nem separa enquanto confere e troca.
  lock table privado.marca_da_proxima_retirada, privado.retirada_ligada_a_denuncia, privado.regra_da_decisao, privado.decisao_da_foto, privado.conteudo_escondido, privado.denuncia_detalhe in share mode;

  -- ── As retiradas ──
  -- O que a regra antiga mostraria: na decisão urgente, a regra dela; na foto, a última regra gravada em denúncia dela, ou a
  -- seção 8; na vaga, a mesma coluna.
  select string_agg(t.retirada::text, ', ') into v_quais
    from privado.retiradas() t
    left join lateral (select case t.tipo
           when 'decisao' then (select e.regra_aplicada from privado.conteudo_escondido e where e.id = t.retirada)
           when 'foto' then coalesce((select r.regra from privado.regra_da_decisao r join public.ocorrencia o on o.id = r.ocorrencia_id
                                       where o.tipo = 'denuncia' and o.midia_id = t.referencia order by r.gravada_em desc limit 1), 'termos')
           else t.classificacao end as regra) antiga on true
   where t.classificacao = 'crianca'
      or privado.retirada_separada(t.retirada)
      or (not t.fora and (t.classificacao = 'pendente' or t.classificacao is distinct from antiga.regra));
  if v_quais is not null then
    raise exception 'voltar_ma_fe_desfeita: retiradas que a regra antiga mostraria diferente: %', left(v_quais, 2000);
  end if;
  if exists (select 1 from privado.marca_da_proxima_retirada) then
    raise exception 'voltar_ma_fe_desfeita: há marca de tirar do arquivo esperando a próxima retirada; a regra antiga a mostraria';
  end if;

  -- ── As funções ──
  if md5(pg_get_functiondef('privado.dados_do_email_da_ma_fe(uuid)'::regprocedure)) <> '687342d27c8cf090620a1bb4db47c85d' then
    raise exception 'voltar_ma_fe_desfeita: privado.dados_do_email_da_ma_fe não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.ma_fe_no_arquivo(uuid)'::regprocedure)) <> '0c38e04f3ba042e363187d81c76f3481' then
    raise exception 'voltar_ma_fe_desfeita: privado.ma_fe_no_arquivo não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.decisoes_sobre_conteudo(uuid)'::regprocedure)) <> 'ad64f93905ec2df0ea6e2c45b0087d1f' then
    raise exception 'voltar_ma_fe_desfeita: privado.decisoes_sobre_conteudo não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.decisoes_da_denuncia(uuid)'::regprocedure)) <> '9b405395de503bafb2805ae7883e6cd1' then
    raise exception 'voltar_ma_fe_desfeita: privado.decisoes_da_denuncia não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.marcar_fora_do_arquivo(uuid)'::regprocedure)) <> 'b1674dc33424249c63c8d463cc63065f' then
    raise exception 'voltar_ma_fe_desfeita: privado.marcar_fora_do_arquivo não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.operacao_gravar_regra(uuid,text,uuid)'::regprocedure)) <> 'aecce383473f316a619437fa6bf3b9de' then
    raise exception 'voltar_ma_fe_desfeita: privado.operacao_gravar_regra não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.anotar_decisao_da_foto()'::regprocedure)) <> '1638952fa8fa7e985801f7856089f90f' then
    raise exception 'voltar_ma_fe_desfeita: privado.anotar_decisao_da_foto não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.operacao_tirar_do_arquivo(uuid,uuid)'::regprocedure)) <> '15233fcbb10f782dfeb86213277b0395' then
    raise exception 'voltar_ma_fe_desfeita: privado.operacao_tirar_do_arquivo não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure)) <> '9da5101082cc2549085cd98dcf89cdfb' then
    raise exception 'voltar_ma_fe_desfeita: privado.aplicar_ma_fe não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure)) <> '35ed34a09307dacdf455dad3e6ff3e03' then
    raise exception 'voltar_ma_fe_desfeita: privado.operacao_separar_denuncia não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)'::regprocedure)) <> '378a70ac087279146c19cab7da9a2ab6' then
    raise exception 'voltar_ma_fe_desfeita: privado.aplicar_decisao não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.retiradas_incertas(uuid)'::regprocedure)) <> 'ac47c0a4039dd8888affc6f2a387a0a7' then
    raise exception 'voltar_ma_fe_desfeita: privado.retiradas_incertas não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.recusar_retirada_incerta(text,text)'::regprocedure)) <> '25157ee66bb4e2ed350fc21c7c05f219' then
    raise exception 'voltar_ma_fe_desfeita: privado.recusar_retirada_incerta não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.operacao_liberar_com_regra(uuid,text,uuid,text)'::regprocedure)) <> '1d50c2140b6de70f3506b18e9500d04e' then
    raise exception 'voltar_ma_fe_desfeita: privado.operacao_liberar_com_regra não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)'::regprocedure)) <> '81c1c54678af167e074736c58b5e5129' then
    raise exception 'voltar_ma_fe_desfeita: privado.operacao_corrigir_classificacao não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.operacao_classificar_retirada(uuid,text,uuid)'::regprocedure)) <> '11717d2b7ae0a1b54410c2909115be27' then
    raise exception 'voltar_ma_fe_desfeita: privado.operacao_classificar_retirada não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.travar_retirada(uuid,uuid)'::regprocedure)) <> 'b7e63ebc61a7043ad1755c81012dde2d' then
    raise exception 'voltar_ma_fe_desfeita: privado.travar_retirada não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.gravar_classificacao(uuid,text,uuid)'::regprocedure)) <> '9060786761b9c11d64d0c5f11a15dae7' then
    raise exception 'voltar_ma_fe_desfeita: privado.gravar_classificacao não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.retirada_com_denuncia_liberada(uuid)'::regprocedure)) <> 'a6e8592f26bff91be7fdb8bee618ba52' then
    raise exception 'voltar_ma_fe_desfeita: privado.retirada_com_denuncia_liberada não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.recusar_regra_sem_denuncia()'::regprocedure)) <> '19e0dae4c8610998a09e89f9c6d975d8' then
    raise exception 'voltar_ma_fe_desfeita: privado.recusar_regra_sem_denuncia não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.retiradas_para_a_equipe()'::regprocedure)) <> 'f1f1bffeeebd7bde49fa59d7d295182b' then
    raise exception 'voltar_ma_fe_desfeita: privado.retiradas_para_a_equipe não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.retiradas_sem_classificar()'::regprocedure)) <> '7bb7023c6de7ac7767bc8431f38c6b5e' then
    raise exception 'voltar_ma_fe_desfeita: privado.retiradas_sem_classificar não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.retirada_de_foto_aparece(uuid)'::regprocedure)) <> '02743c35b602acad63f87ebaaccfcf14' then
    raise exception 'voltar_ma_fe_desfeita: privado.retirada_de_foto_aparece não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.classificar_o_que_ja_existe()'::regprocedure)) <> '566e2eecea9f53af93808b218107da87' then
    raise exception 'voltar_ma_fe_desfeita: privado.classificar_o_que_ja_existe não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.guardar_caso_separado_que_sai()'::regprocedure)) <> '714ec95c33488451a1417bf1b883a6de' then
    raise exception 'voltar_ma_fe_desfeita: privado.guardar_caso_separado_que_sai não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.levar_marca_a_vaga()'::regprocedure)) <> '24e883633151924494c5d91b191258ed' then
    raise exception 'voltar_ma_fe_desfeita: privado.levar_marca_a_vaga não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.anotar_retirada_da_equipe()'::regprocedure)) <> 'aefc16fd624e7662de5ca0c5077b277b' then
    raise exception 'voltar_ma_fe_desfeita: privado.anotar_retirada_da_equipe não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.nascer_retirada_da_decisao()'::regprocedure)) <> '81e89760d7a53d2e98bb5bfabe424e44' then
    raise exception 'voltar_ma_fe_desfeita: privado.nascer_retirada_da_decisao não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.nascer_retirada_da_foto()'::regprocedure)) <> 'fd0fb60d78b25033d0ea364c6bf21e0e' then
    raise exception 'voltar_ma_fe_desfeita: privado.nascer_retirada_da_foto não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.levar_marca_pendente(text,uuid)'::regprocedure)) <> '5c55d439361147d2a391960cd218740c' then
    raise exception 'voltar_ma_fe_desfeita: privado.levar_marca_pendente não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.rever_termos_da_foto()'::regprocedure)) <> '42a4bec0147112789181f0127651a547' then
    raise exception 'voltar_ma_fe_desfeita: privado.rever_termos_da_foto não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.recusar_troca_de_classificacao()'::regprocedure)) <> '8478145767217e902b51466eab12091f' then
    raise exception 'voltar_ma_fe_desfeita: privado.recusar_troca_de_classificacao não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.retirada_separada(uuid)'::regprocedure)) <> '5f4c33b1d772f557499b234fc31a5efd' then
    raise exception 'voltar_ma_fe_desfeita: privado.retirada_separada não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.retiradas_ligadas(uuid)'::regprocedure)) <> 'b3e3bf63888dd84d9642e6e1a48cda51' then
    raise exception 'voltar_ma_fe_desfeita: privado.retiradas_ligadas não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.retiradas_da_equipe_no_episodio(uuid)'::regprocedure)) <> 'cb7690569e68580e3e6343c5f4b3b69d' then
    raise exception 'voltar_ma_fe_desfeita: privado.retiradas_da_equipe_no_episodio não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.ligar_denuncia(uuid)'::regprocedure)) <> '74b90be60336b1b6f3e51a6ccf75f457' then
    raise exception 'voltar_ma_fe_desfeita: privado.ligar_denuncia não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.ligar_as_separadas(text,uuid)'::regprocedure)) <> '69c783f91831245eb9d48d44ce240f3e' then
    raise exception 'voltar_ma_fe_desfeita: privado.ligar_as_separadas não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.ligar_ao_separar()'::regprocedure)) <> '4bf6d24d6c7ae859960551d9d9dd7fa9' then
    raise exception 'voltar_ma_fe_desfeita: privado.ligar_ao_separar não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.ligar_retirada_da_foto()'::regprocedure)) <> '0b38ead46bb45624f08ecdb763aac9f4' then
    raise exception 'voltar_ma_fe_desfeita: privado.ligar_retirada_da_foto não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.anotar_foto_sensivel()'::regprocedure)) <> '70d338f2c17a332b1d75206a5db1e2c6' then
    raise exception 'voltar_ma_fe_desfeita: privado.anotar_foto_sensivel não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.travar_conteudo_de(uuid)'::regprocedure)) <> 'd9c3db9c0a3371144668aefd07074c72' then
    raise exception 'voltar_ma_fe_desfeita: privado.travar_conteudo_de não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.retiradas()'::regprocedure)) <> '1741f27f5f7da0fdde467df5014599e5' then
    raise exception 'voltar_ma_fe_desfeita: privado.retiradas não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.vaga_da_retirada(uuid)'::regprocedure)) <> 'bde6cb7c5cf29e41596bdb6aa13c1c35' then
    raise exception 'voltar_ma_fe_desfeita: privado.vaga_da_retirada não está como a 20261224321000 deixou';
  end if;
  if md5(pg_get_functiondef('privado.conteudo_da_denuncia(uuid)'::regprocedure)) <> '5a6ab555fb4455363a67653199f3eb65' then
    raise exception 'voltar_ma_fe_desfeita: privado.conteudo_da_denuncia não está como a 20261224321000 deixou';
  end if;
  -- O aviso fixo e o vigia: só o pedaço desta migração, porque outra pode ter mexido noutra parte.
  v_def := pg_get_functiondef('privado.meus_dados(uuid)'::regprocedure);
  if length(v_def) - length(replace(v_def, $x$Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. $x$, '')) <> length($x$Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. $x$) then
    raise exception 'voltar_ma_fe_desfeita: privado.meus_dados não está como a 20261224321000 deixou';
  end if;
  v_def := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  if length(v_def) - length(replace(v_def, $x$  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

$x$, '')) <> length($x$  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

$x$) then
    raise exception 'voltar_ma_fe_desfeita: verificar_saude não está como a 20261224321000 deixou';
  end if;

  -- ── A volta ──
  execute replace(pg_get_functiondef('privado.meus_dados(uuid)'::regprocedure), $x$Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. $x$, '');
  execute replace(pg_get_functiondef('privado.verificar_saude()'::regprocedure), $x$  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

$x$, '');
  execute replace(pg_get_functiondef('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)'::regprocedure), $x$where x is not null order by x);
  perform privado.travar_conteudo_de(v_id);
$x$, $x$where x is not null order by x);
$x$);
  execute replace(pg_get_functiondef('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure), $x$  perform privado.travar_conteudo_de(v_id);
  if not exists (select 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia') then
$x$, $x$  if not exists (select 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia') then
$x$);
  execute replace(pg_get_functiondef('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure), $x$  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if not v_separa and privado.denuncia_separada(v_id)
     and coalesce(current_setting('frila.regra_na_liberacao', true), '') <> v_id::text then
    perform public.erro(409, 'falta_a_regra', 'regra');
  end if;
$x$, $x$  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
$x$);
  execute replace(pg_get_functiondef('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure), $x$set separada_em = null, vista_em = case when v_muda then v_agora else d.vista_em end where$x$, $x$set separada_em = null where$x$);
  execute replace(pg_get_functiondef('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure), $x$ma_fe_motivo = excluded.ma_fe_motivo;
  if v_antes is not null then
    v_ate := privado.sem_automatico_ate(v_o.autor_id);
  end if;
  update privado.denuncia_detalhe d
     set ma_fe_desfeita = case when v_sim then null when v_antes is null then 'nenhum' when v_ate is null then 'voltou' else 'continua' end, ma_fe_desfeita_ate = v_ate
   where d.ocorrencia_id = v_id;
$x$, $x$ma_fe_motivo = excluded.ma_fe_motivo;
$x$);
  execute replace(pg_get_functiondef('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure), $x$  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);
  -- Com a chave desligada, nenhuma foto sai do ar sozinha: não há efeito que volte ou continue fora.
  if not v_sim and (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    v_antes := privado.sem_automatico_ate(v_o.autor_id);
  end if;
$x$, $x$  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);
$x$);
  execute replace(pg_get_functiondef('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure), $x$  perform pg_advisory_xact_lock(hashtextextended('ma-fe ' || o.autor_id, 0)) from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia';
  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
$x$, $x$  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
$x$);
  execute replace(pg_get_functiondef('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure), $x$  v_o      public.ocorrencia%rowtype;
  v_antes  timestamptz;
  v_ate    timestamptz;
begin
$x$, $x$  v_o      public.ocorrencia%rowtype;
begin
$x$);
  drop trigger denuncia_detalhe_liga on privado.denuncia_detalhe;
  drop trigger decisao_da_foto_liga on privado.decisao_da_foto;
  drop trigger decisao_da_foto_sensivel on privado.decisao_da_foto;
  drop trigger conteudo_escondido_sensivel on privado.conteudo_escondido;
  drop trigger decisao_da_foto_fixa on privado.decisao_da_foto;
  drop trigger conteudo_escondido_fixa on privado.conteudo_escondido;
  drop trigger regra_da_decisao_fixa on privado.regra_da_decisao;
  drop trigger decisao_da_foto_crianca on privado.decisao_da_foto;
  drop trigger conteudo_escondido_crianca on privado.conteudo_escondido;
  drop trigger conteudo_escondido_decisao_crianca on privado.conteudo_escondido;
  drop trigger decisao_da_foto_nasce on privado.decisao_da_foto;
  drop trigger conteudo_escondido_nasce on privado.conteudo_escondido;
  drop trigger ocorrencia_retirada_pendente on public.ocorrencia;
  drop trigger vaga_ocultada_leva_marca on privado.vaga_ocultada;
  drop trigger texto_da_vaga_ocultado_leva_marca on privado.texto_da_vaga_ocultado;
  drop trigger ocorrencia_caso_separado_sai on public.ocorrencia;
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
  drop function privado.decisoes_da_denuncia(uuid);
  execute $antiga$CREATE OR REPLACE FUNCTION privado.decisoes_da_denuncia(p_usuario uuid)
 RETURNS TABLE(referencia uuid, situacao text, em timestamp with time zone, regra text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select e.referencia, 'retirado', e.decidido_em, e.regra_aplicada
    from privado.conteudo_escondido e
   where e.decisao = 'retirar'
     and (privado.quem_publicou(e.conteudo, e.referencia) = p_usuario
          or (e.conteudo = 'foto_perfil'
              and exists (select 1 from privado.midia m join public.membro_estabelecimento x on x.estabelecimento_id = m.estabelecimento_id
                           where m.id = e.referencia and x.usuario_id = p_usuario)))
     and not privado.conteudo_separado(e.id)
     and not e.fora_do_arquivo and e.decidido_em > privado.agora() - interval '5 years'
$function$$antiga$;
  comment on function privado.decisoes_da_denuncia(uuid) is $x$Encaixe de privado.decisoes_sobre_conteudo: os fatos da denúncia urgente que atingiram o conteúdo do titular, com a regra que a equipe gravou. Vazia até a decisão da denúncia chegar ao banco.$x$;
  revoke all on function privado.decisoes_da_denuncia(uuid) from public, anon, authenticated, service_role;
  execute $antiga$CREATE OR REPLACE FUNCTION privado.marcar_fora_do_arquivo(p_ocorrencia uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  update privado.conteudo_escondido e set fora_do_arquivo = true
    from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia and e.id = d.escondido_id and not e.fora_do_arquivo;
  update privado.decisao_da_foto f set fora_do_arquivo = true
   where not f.fora_do_arquivo
     and f.midia_id in (select o.midia_id from public.ocorrencia o where o.id = p_ocorrencia
                        union all
                        select e.referencia from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
                         where d.ocorrencia_id = p_ocorrencia and e.conteudo = 'foto_perfil');
$function$$antiga$;
  execute $antiga$CREATE OR REPLACE FUNCTION privado.operacao_gravar_regra(ocorrencia_id uuid, regra text, operador_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  if operacao_gravar_regra.regra = 'crianca' or privado.regra_da_comunidade(operacao_gravar_regra.regra) is null then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  insert into privado.regra_da_decisao as r (ocorrencia_id, regra, gravada_por)
  values (v_o.id, operacao_gravar_regra.regra, operacao_gravar_regra.operador_id)
  on conflict on constraint regra_da_decisao_pkey do update
    set regra = excluded.regra, gravada_por = excluded.gravada_por, gravada_em = excluded.gravada_em;
  return true;
end $function$$antiga$;
  execute $antiga$CREATE OR REPLACE FUNCTION privado.anotar_decisao_da_foto()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_antes privado.decisao_da_foto%rowtype;
  v_fora  boolean;
begin
  select * into v_antes from privado.decisao_da_foto f where f.midia_id = new.id order by f.id desc limit 1;
  v_fora := coalesce(v_antes.fora_do_arquivo, false)
            or exists (select 1 from public.ocorrencia d join privado.ocorrencia_fora_do_arquivo x on x.ocorrencia_id = d.id where d.midia_id = new.id)
            or exists (select 1 from privado.conteudo_escondido e
                        where e.conteudo = 'foto_perfil' and e.referencia = new.id and (e.fora_do_arquivo or privado.conteudo_separado(e.id)));
  if new.estado <> 'aprovada' then
    insert into privado.decisao_da_foto (midia_id, situacao, fora_do_arquivo) values (new.id, 'retirado', v_fora);
  elsif v_antes.situacao = 'retirado' then
    insert into privado.decisao_da_foto (midia_id, situacao, fora_do_arquivo) values (new.id, 'voltou', v_fora);
  end if;
  return null;
end $function$$antiga$;
  execute $antiga$CREATE OR REPLACE FUNCTION privado.operacao_tirar_do_arquivo(ocorrencia_id uuid, operador_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$$antiga$;
  comment on function privado.operacao_gravar_regra(uuid, text, uuid) is $x$Grava, ou corrige, a regra que a equipe aplicou ao retirar um conteúdo. As chaves são as de privado.regra_da_comunidade, menos crianca, que só entra por privado.operacao_decidir_denuncia. Só o service_role executa.$x$;
  comment on function privado.operacao_tirar_do_arquivo(uuid, uuid) is $x$Tira uma decisão do arquivo automático de "Exportar meus dados". Repetir não muda nada. Só o service_role executa.$x$;
  drop function privado.retiradas_incertas(uuid);
  drop function privado.recusar_retirada_incerta(text,text);
  drop function privado.operacao_liberar_com_regra(uuid,text,uuid,text);
  drop function privado.operacao_corrigir_classificacao(uuid,text,text,uuid);
  drop function privado.operacao_classificar_retirada(uuid,text,uuid);
  drop function privado.travar_retirada(uuid,uuid);
  drop function privado.gravar_classificacao(uuid,text,uuid);
  drop function privado.retirada_com_denuncia_liberada(uuid);
  drop function privado.recusar_regra_sem_denuncia();
  drop function privado.retiradas_para_a_equipe();
  drop function privado.retiradas_sem_classificar();
  drop function privado.retirada_de_foto_aparece(uuid);
  drop function privado.classificar_o_que_ja_existe();
  drop function privado.guardar_caso_separado_que_sai();
  drop function privado.levar_marca_a_vaga();
  drop function privado.anotar_retirada_da_equipe();
  drop function privado.nascer_retirada_da_decisao();
  drop function privado.nascer_retirada_da_foto();
  drop function privado.levar_marca_pendente(text,uuid);
  drop function privado.rever_termos_da_foto();
  drop function privado.recusar_troca_de_classificacao();
  drop function privado.retirada_separada(uuid);
  drop function privado.retiradas_ligadas(uuid);
  drop function privado.retiradas_da_equipe_no_episodio(uuid);
  drop function privado.ligar_denuncia(uuid);
  drop function privado.ligar_as_separadas(text,uuid);
  drop function privado.ligar_ao_separar();
  drop function privado.ligar_retirada_da_foto();
  drop function privado.anotar_foto_sensivel();
  drop function privado.travar_conteudo_de(uuid);
  drop function privado.retiradas();
  drop function privado.vaga_da_retirada(uuid);
  drop function privado.conteudo_da_denuncia(uuid);
  drop table privado.marca_da_proxima_retirada, privado.retirada_ligada_a_denuncia, privado.retirada_de_foto_sensivel;
  delete from privado.regra_da_decisao where regra in ('pendente', 'termos');
  alter table privado.regra_da_decisao alter column gravada_por set not null;
  alter table privado.regra_da_decisao drop constraint regra_da_decisao_conhecida;
  alter table privado.regra_da_decisao add constraint regra_da_decisao_conhecida check (privado.regra_da_comunidade(regra) is not null);
  alter table privado.decisao_da_foto drop column episodio_desde, drop column escondido_id, drop column classificada_por, drop column classificacao, drop column retirada_id;
  alter table privado.conteudo_escondido drop column classificada_por, drop column classificacao;
  alter table privado.denuncia_detalhe drop column ma_fe_desfeita_ate, drop column ma_fe_desfeita, drop column vista_em;
end $volta$;
