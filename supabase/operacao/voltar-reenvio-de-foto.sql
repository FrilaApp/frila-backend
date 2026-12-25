-- Volta de 20261225190000 (reenvio de foto).
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-reenvio-de-foto.sql
--
-- Antes: publique a versão anterior da moderar-midia. RECUSA se há código de reenvio (não se refaz, e o que foi retirado voltaria a
-- entrar), foto barrada que ainda se pode contestar ou que um caso guarda, ou pedido de revisão dela (o registro de 5 anos se perderia). Para só parar de comparar, sem tirar nada,
-- desligue a chave: privado.mudar_denuncia_urgente(false, '<motivo>').
begin;
set local lock_timeout = '2s';
lock table privado.midia, privado.conteudo_escondido in share row exclusive mode;
-- O que se confere antes de apagar fica travado até o fim: o que confirma no meio é visto, ou espera a volta.
lock table privado.codigo_de_reenvio, privado.foto_barrada, privado.revisao_de_foto in access exclusive mode;

do $guarda$
begin
  if exists (select 1 from privado.codigo_de_reenvio) then
    raise exception 'voltar_reenvio_de_foto: há código de reenvio guardado';
  end if;
  -- A linha sai com a decisão ou com o arquivo: enquanto existe, a pessoa ainda pode pedir, ou o caso guarda a foto.
  if exists (select 1 from privado.foto_barrada b where not b.liberada) then
    raise exception 'voltar_reenvio_de_foto: há foto barrada no prazo de revisão ou guardada por um caso';
  end if;
  if exists (select 1 from privado.revisao_de_foto r where r.barrada) then
    raise exception 'voltar_reenvio_de_foto: há pedido de revisão de foto barrada';
  end if;
end $guarda$;

-- Desliga e solta quem esperava.
select privado.mudar_denuncia_urgente(false, 'volta do reenvio de foto')
  from privado.denuncia_urgente_chave where ligada;
select privado.zerar_reenvio();

drop trigger conteudo_escondido_ganha_codigo on privado.conteudo_escondido;
drop trigger conteudo_escondido_acompanha_decisao on privado.conteudo_escondido;
drop trigger conteudo_escondido_solta_codigo on privado.conteudo_escondido;
drop trigger midia_solta_o_que_se_leu on privado.midia;
drop trigger reenvio_limite_sem_valor on privado.reenvio_limite;
drop trigger reenvio_limite_com_valor on privado.reenvio_limite;
drop trigger midia_publica_so_conferida on privado.midia;
drop trigger revisao_de_foto_de_barrada on privado.revisao_de_foto;

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select * from (values
      ('privado.disparar_moderar_midia()'::regprocedure,
$a$  if exists (select 1 from pgmq.q_foto_pessoa q where q.vt <= clock_timestamp())
     or (privado.reenvio_ligado() and exists (select 1 from pgmq.q_codigo_de_foto q where q.vt <= clock_timestamp())) then$a$,
$b$  if exists (select 1 from pgmq.q_foto_pessoa q where q.vt <= clock_timestamp()) then$b$),
      ('privado.validar_expurgo_midia_perfil(uuid, text, jsonb)'::regprocedure,
$a$  -- O arquivo da foto escondida só se apaga depois de lido, dentro do teto.
  if privado.reenvio_ligado()
     and exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = 'foto_perfil' and e.referencia = p_id and e.devolvido_em is null and e.codigo_em is null
                    and e.escondido_em > privado.agora() - privado.teto_do_codigo()) then
    return false;
  end if;

  if privado.foto_presa_a_caso(p_id) then$a$,
$b$  if privado.foto_presa_a_caso(p_id) then$b$),
      ('privado.publicar_foto_decidida(uuid)'::regprocedure,
$a$  if privado.reenvio_ligado_travado() then
    if privado.ha_caso_separado_sem_codigo() or privado.foto_espera_decisao(p_midia) then
      return 'espera';
    end if;
    if not exists (select 1 from privado.foto_conferida f where f.midia_id = p_midia)
       and not exists (select 1 from privado.foto_barrada b where b.midia_id = p_midia and b.liberada) then
      perform privado.pedir_preparo(p_midia);
      return 'espera';
    end if;
    if privado.codigo_da_conferida(p_midia) is not null then
      update privado.revisao_de_foto r set encerrada_em = privado.agora() where r.id = v_r;
      perform privado.barrar_foto(p_midia, privado.codigo_da_conferida(p_midia));
      return 'barrada';
    end if;
  end if;
  update privado.revisao_de_foto r set publicada_em = privado.agora() where r.id = v_r;$a$,
$b$  update privado.revisao_de_foto r set publicada_em = privado.agora() where r.id = v_r;$b$),
      ('privado.operacao_abrir_foto(uuid, uuid)'::regprocedure,
$a$  insert into privado.revisao_de_foto_abertura (revisao_id, operador_id) values (v_r.id, v_op);
  if privado.reenvio_ligado() and not exists (select 1 from privado.foto_conferida f where f.midia_id = v_midia) then
    perform privado.pedir_preparo(v_midia);
  end if;$a$,
$b$  insert into privado.revisao_de_foto_abertura (revisao_id, operador_id) values (v_r.id, v_op);$b$),
      ('privado.operacao_abrir_foto(uuid, uuid)'::regprocedure,
$a$'origem', case when v_r.barrada then 'barrada' else v_r.origem end)
    || case when privado.copia_de_caso_separado(v_midia) then jsonb_build_object('aviso', 'parecida com conteúdo de um caso separado') else '{}'::jsonb end;$a$,
$b$'origem', case when v_r.barrada then 'barrada' else v_r.origem end);$b$),
      ('privado.recusar_foto_da_pessoa(uuid, text, text)'::regprocedure,
$a$privado.foto_presa_a_denuncia(p_midia)$a$,
$b$privado.foto_presa_a_caso(p_midia)$b$),
      ('privado.publicar_foto_decidida(uuid)'::regprocedure,
$a$privado.foto_presa_a_denuncia(p_midia)$a$,
$b$privado.foto_presa_a_caso(p_midia)$b$),
      ('privado.operacao_decidir_foto(uuid, text, text, text, uuid)'::regprocedure,
$a$privado.foto_presa_a_denuncia(v_midia)$a$,
$b$privado.foto_presa_a_caso(v_midia)$b$),
      ('privado.operacao_decidir_foto(uuid, text, text, text, uuid)'::regprocedure,
$a$  -- Na barrada, a pessoa lê sempre o mesmo motivo: outro daria a entender que houve algo além da foto.
  if v_r.barrada and v_pedido = 'recusar' and v_motivo <> 'foto_inadequada' then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  if v_pedido = 'aprovar' and privado.reenvio_ligado() and not v_r.barrada then
    if not exists (select 1 from privado.foto_conferida f where f.midia_id = v_midia) then
      perform public.erro(409, 'foto_nao_conferida', 'midia_id');
    end if;
    if privado.codigo_da_conferida(v_midia) is not null then
      perform privado.barrar_foto(v_midia, privado.codigo_da_conferida(v_midia));
      return jsonb_build_object('midia_id', v_midia, 'ja_estava_decidida', false, 'decisao', 'barrada');
    end if;
  end if;
  if v_r.barrada then
    if v_pedido = 'aprovar' then
      -- Liberada, sai também do caso com que se parecia.
      update privado.foto_barrada b set liberada = true, codigo_id = null where b.midia_id = v_midia;
      update privado.midia m set guardada_pelo_caso = false where m.id = v_midia and m.guardada_pelo_caso;
    elsif not privado.copia_de_caso_separado(v_midia) then
      delete from privado.foto_barrada b where b.midia_id = v_midia;
    end if;
  end if;

  update privado.revisao_de_foto r
     set decisao =$a$,
$b$  update privado.revisao_de_foto r
     set decisao =$b$),
      ('privado.operacao_registrar_pedido_de_foto(uuid, timestamptz, uuid, uuid)'::regprocedure,
$a$  if v_m.estado = 'expurgada' and v_m.motivo_codigo = 'conteudo_retirado' then
    return jsonb_build_object('resultado', 'barrada_sem_arquivo', 'responda_assim', 'Recebemos o seu pedido de revisão dentro do prazo, mas o arquivo da foto já tinha sido apagado quando o registramos. Por isso, uma pessoa da equipe não consegue mais olhar essa foto. O atraso foi nosso, não seu. Você pode continuar a usar o app sem foto ou pôr outra foto no perfil quando quiser.');
  end if;

  if v_m.estado = 'expurgada' then
$a$,
$b$  if v_m.estado = 'expurgada' then
$b$),
      ('privado.operacao_abrir_foto(uuid, uuid)'::regprocedure,
$a$'origem', case when v_r.barrada then 'barrada' else v_r.origem end);$a$,
$b$'origem', v_r.origem);$b$),
      ('privado.fotos_para_pessoa()'::regprocedure,
$a$select m.id, case when r.barrada then 'barrada' else coalesce(r.origem, 'nova_analise') end,$a$,
$b$select m.id, coalesce(r.origem, 'nova_analise'),$b$),
      ('privado.fotos_para_pessoa()'::regprocedure,
$a$(r.barrada or r.origem in ('suporte', 'suporte_sem_arquivo')$a$,
$b$(r.origem in ('suporte', 'suporte_sem_arquivo')$b$),
      ('public.pedir_nova_analise_midia(uuid)'::regprocedure,
$a$  if exists (select 1 from privado.foto_barrada b where b.midia_id = v_m.id) then
    insert into privado.revisao_de_foto (midia_id, usuario_id, estabelecimento_id, origem, pedida_em)
    values (v_m.id, v_m.dono_usuario_id, v_m.estabelecimento_id, 'nova_analise', v_m.nova_analise_pedida_em);
    perform pgmq.send('foto_pessoa', jsonb_build_object('midia_id', v_m.id, 'acao', 'preparar'));
  else
    perform pgmq.send('moderacao_midia', jsonb_build_object('midia_id', v_m.id, 'reanalise', true));
  end if;$a$,
$b$  perform pgmq.send('moderacao_midia', jsonb_build_object('midia_id', v_m.id, 'reanalise', true));$b$),
      ('privado.mudar_denuncia_urgente(boolean, text)'::regprocedure,
$a$  if p_ligar then
    perform privado.pedir_codigo(e.id) from privado.conteudo_escondido e where e.devolvido_em is null and e.codigo_em is null;
    perform privado.repor_preparo();
  else
    perform privado.zerar_reenvio();
  end if;
  return p_ligar;
$a$,
$b$  return p_ligar;
$b$),
      ('privado.devolver_conteudo(uuid)'::regprocedure,
$a$  if v_e.conteudo = 'foto_perfil' then
    perform privado.travar_dono_da_foto(privado.dono_da_foto(v_e.referencia));
  end if;
  case v_e.conteudo
    when 'foto_perfil'         then perform 1$a$,
$b$  case v_e.conteudo
    when 'foto_perfil'         then perform 1$b$),
      ('privado.esconder_conteudo(uuid)'::regprocedure,
$a$  if v_d.conteudo = 'foto_perfil' then
    perform privado.travar_dono_da_foto(coalesce(privado.dono_da_foto(v_o.midia_id), v_o.estabelecimento_id, v_o.usuario_id));
    select m.id into v_ref$a$,
$b$  if v_d.conteudo = 'foto_perfil' then
    select m.id into v_ref$b$),
      ('privado.travar_conta_da_foto(uuid, uuid)'::regprocedure,
$a$begin
  perform privado.travar_dono_da_foto(coalesce(p_estabelecimento, p_usuario));
  if p_estabelecimento is null then$a$,
$b$begin
  if p_estabelecimento is null then$b$),
      ('privado.travar_conteudo(text, uuid)'::regprocedure,
$a$  if p_conteudo = 'foto_perfil' then
    perform privado.travar_dono_da_foto(privado.dono_da_foto(p_referencia));
  end if;
  case p_conteudo
$a$,
$b$  case p_conteudo
$b$)
    ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

create or replace function privado.foto_presa_a_caso(p_midia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.ocorrencia o
     where o.tipo = 'denuncia'
       and (o.midia_id = p_midia
            or exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
                        where d.ocorrencia_id = o.id and e.conteudo = 'foto_perfil' and e.referencia = p_midia))
       and (o.resolvido_em is null or privado.denuncia_separada(o.id)))
$$;

-- A saúde volta inteira, como a 20261225185000 a deixou: antes de a vigilância do reenvio sair.
CREATE OR REPLACE FUNCTION privado.verificar_saude()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_alertas               int := 0;
  v_idade_despacho        interval;
  v_idade_email           interval;
  v_falhas_cron           int;
  v_notif_falhas          int;
  v_fcm_config_falhas     int;
  v_despachos_travados    int;
  v_falhas_exec           int;
  v_moderacoes_vencidas   int;
  v_contestacoes_vencidas int;
  v_tentativas            int;
  v_pgnet_transporte_falhas int;
  v_pgnet_recusadas_falhas  int;
  v_agora                 timestamptz := privado.agora();
  v_teto_janela           interval;
  v_coleta                privado.registro_acesso_coleta%rowtype;
  v_atraso_mb             numeric;
  v_gatilhos_ausentes     int := 0;
  v_com_nome_ou_foto      int := 0;
  v_entradas_antigas      int := 0;
  v_conferiu_nome_e_foto  boolean := true;
  v_lock_timeout          text;
begin
  -- 0. Autoproteção do slot do registro de acessos (20261108110000). Vem antes de qualquer alerta, porque recriar
  --    o slot exige uma transação sem escrita. Se falhar aqui, o item 11 ainda alerta pelo atraso.
  begin
    perform privado.proteger_slot_registro_acesso('verificar_saude');
  exception when others then
    null;
  end;

  -- 1. Job de despacho ativo (RNF12)
  if not exists (
    select 1 from cron.job
     where jobname = 'reprocessar_despacho' and active = true
  ) then
    if privado.emitir_alerta('job_despacho_parado', 1) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 2. Idade da mensagem mais velha nas filas pgmq (teto de 15 minutos)
  if exists (select 1 from pg_tables where schemaname = 'pgmq' and tablename = 'q_despacho') then
    select v_agora - min(enqueued_at) into v_idade_despacho from pgmq.q_despacho;
    if v_idade_despacho is not null and v_idade_despacho > interval '15 minutes' then
      if privado.emitir_alerta('fila_despacho_antiga', extract(epoch from v_idade_despacho)::numeric) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  end if;

  if exists (select 1 from pg_tables where schemaname = 'pgmq' and tablename = 'q_email') then
    select v_agora - min(enqueued_at) into v_idade_email from pgmq.q_email;
    if v_idade_email is not null and v_idade_email > interval '15 minutes' then
      if privado.emitir_alerta('fila_email_antiga', extract(epoch from v_idade_email)::numeric) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  end if;

  -- 3. Falhas recentes em cron.job_run_details (últimos 15 minutos)
  if exists (select 1 from pg_tables where schemaname = 'cron' and tablename = 'job_run_details') then
    select count(*) into v_falhas_cron
      from cron.job_run_details
     where status = 'failed'
       and end_time > v_agora - interval '15 minutes';
    if v_falhas_cron > 0 then
      if privado.emitir_alerta('job_cron_falhou', v_falhas_cron) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  end if;

  -- 4. Notificações com estado 'falhou' na última hora, menos as que não tinham aparelho capaz de receber
  --    ('sem_dispositivo', 'versao_nao_suportada'): não são falha de entrega nossa (B-119). 'is distinct from'
  --    para motivo nulo (ou motivo novo) continuar contando.
  select count(*) into v_notif_falhas
    from public.notificacao
   where estado_entrega = 'falhou'
     and motivo_falha is distinct from 'sem_dispositivo'
     and motivo_falha is distinct from 'versao_nao_suportada'
     and enviada_em > v_agora - interval '1 hour';
  if v_notif_falhas > 0 then
    if privado.emitir_alerta('notificacao_push_falhou', v_notif_falhas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 4b. Falha de configuração do FCM (projeto inexistente ou URL incorreta):
  -- Notificações que falharam com motivo 'NOT_FOUND' nos últimos 15 minutos (sugestão do Oráculo).
  select count(*) into v_fcm_config_falhas
    from public.notificacao
   where motivo_falha = 'NOT_FOUND'
     and estado_entrega = 'falhou'
     and enviada_em > v_agora - interval '15 minutes';
  if v_fcm_config_falhas > 0 then
    if privado.emitir_alerta('fcm_configuracao_suspeita', v_fcm_config_falhas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 5. Despachos esperando além do teto de RN23
  v_teto_janela := coalesce(privado.parametro_de_notificacao('teto_janela'), interval '30 minutes');
  select count(*) into v_despachos_travados
    from public.despacho d
    join public.vaga v on v.id = d.vaga_id
   where d.notificacao_id is null
     and v.estado = 'publicada'
     and v.inicio_em > v_agora
     and d.criado_em < v_agora - (v_teto_janela + interval '15 minutes');
  if v_despachos_travados > 0 then
    if privado.emitir_alerta('despacho_esperando_alem_do_teto', v_despachos_travados) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 6. Falhas de execução registradas por Edge Functions nos últimos 15 minutos
  select count(*) into v_falhas_exec
    from privado.falha_execucao
   where criada_em > v_agora - interval '15 minutes' and origem <> 'limite_documento';
  if v_falhas_exec > 0 then
    if privado.emitir_alerta('falha_execucao_edge_function', v_falhas_exec) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- Alerta próprio para o limite de tentativas ao informar o documento: um por código, sem disputar a vez de outra falha.
  declare v_limite record;
  begin
    for v_limite in
      select f.codigo, count(*) as total from privado.falha_execucao f
       where f.origem = 'limite_documento' and f.criada_em > v_agora - interval '15 minutes'
       group by f.codigo
    loop
      if privado.emitir_alerta(left('limite_documento_' || v_limite.codigo, 60), v_limite.total) then
        v_alertas := v_alertas + 1;
      end if;
    end loop;
  end;

  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  -- Documento de teste: avisa sempre que houver linha na tabela.
  declare v_documentos_de_teste integer;
  begin
    select count(*) into v_documentos_de_teste from privado.documento_de_teste;
    if v_documentos_de_teste > 0 and privado.emitir_alerta('documento_de_teste_no_banco', v_documentos_de_teste) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  -- Nova análise de foto esperando: a equipe sabe com 24 horas de espera, de novo no 5º dia e, passado o teto, uma vez por dia.
  declare
    v_analises integer;
    v_marca    record;
  begin
    for v_marca in
      select * from (values ('nova_analise_24h', interval '24 hours'), ('nova_analise_5_dias', interval '96 hours')) t (codigo, espera)
    loop
      -- Só quem chegou à marca depois do último aviso dela.
      select count(*) into v_analises from privado.midia m
       where m.estado = 'em_analise' and m.nova_analise_pedida_em + v_marca.espera <= v_agora
         and m.nova_analise_pedida_em + v_marca.espera
             > coalesce((select a.ultimo_em from privado.alerta_emitido a where a.codigo = v_marca.codigo), '-infinity');
      if v_analises > 0 and privado.emitir_alerta(v_marca.codigo, v_analises) then v_alertas := v_alertas + 1; end if;
    end loop;

    select count(*) into v_analises from privado.midia m
     where m.estado = 'em_analise' and m.nova_analise_pedida_em <= v_agora - privado.teto_da_nova_analise();
    if v_analises > 0
       and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'nova_analise_espera_pessoa' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('nova_analise_espera_pessoa', v_analises) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  -- 7. Denúncias abertas além do prazo do tipo (Diretriz 1.2 da App Store, Item 21; regra do Cauê, 24/11/2026):
  --    a regra mora em privado.denuncia_prazo_ate (a mesma que a fila de plantão, privado.moderacao_pendente,
  --    e o console consultar-ocorrencias.sql usam): motivo 'outro' sem foto vence depois de 5 dias úteis; todo o
  --    resto (foto, risco_seguranca, assedio, discriminacao e motivo irreconhecível, falha fechada) vence em 24 h.
  select count(*) into v_moderacoes_vencidas
    from public.ocorrencia
   where tipo = 'denuncia'
     and resolvido_em is null
     and v_agora > privado.denuncia_decidir_ate(id);
  if v_moderacoes_vencidas > 0 then
    if privado.emitir_alerta('moderacao_vencida', v_moderacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 7b. Denúncia urgente aberta com o conteúdo ainda no ar: repete a cada hora até alguém agir, sem esperar vencer.
  select count(*) into v_moderacoes_vencidas
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.tipo = 'denuncia'
     and o.resolvido_em is null
     and privado.motivo_urgente(o.motivo)
     and d.conteudo <> 'nenhum'
     and not privado.denuncia_esconde(o.id)
     and not privado.denuncia_de_conteudo_mantido(o.id);
  if v_moderacoes_vencidas > 0 then
    if privado.emitir_alerta('denuncia_urgente_aberta', v_moderacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 7c. Conteúdo escondido e sem decisão perto do fim das 24 horas.
  v_alertas := v_alertas + privado.avisar_decisao_perto_do_prazo();

  -- 8. Contestações de suspensão abertas há mais de 5 dias úteis sem resolução (RN13, Item 21b)
  select count(*) into v_contestacoes_vencidas
    from public.ocorrencia
   where tipo = 'contestacao'
     and resolvido_em is null
     and (v_agora at time zone 'America/Sao_Paulo')::date > privado.prazo_de_resposta(criada_em);
  if v_contestacoes_vencidas > 0 then
    if privado.emitir_alerta('contestacao_vencida', v_contestacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 9. Falhas assíncronas do pg_net em net._http_response nos últimos 15 min (Item 22)
  begin
    if (
      exists (select 1 from privado.ambiente where eh_teste)
      and coalesce(current_setting('frila.simular_sem_pgnet', true), 'off') = 'on'
    ) then
      if privado.emitir_alerta('pgnet_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
    elsif exists (select 1 from pg_tables where schemaname = 'net' and tablename = '_http_response')
       and has_table_privilege('postgres', 'net._http_response', 'select') then
      if (
        exists (select 1 from privado.ambiente where eh_teste)
        and coalesce(current_setting('frila.simular_excecao_pgnet', true), 'off') = 'on'
      ) then
        raise exception 'simulacao de erro pgnet em tempo de execucao';
      end if;

      execute $dyn$
        select count(*)
          from net._http_response
         where created > $1 - interval '15 minutes'
           and (
             timed_out = true
             or error_msg is not null
             or status_code >= 500
           )
      $dyn$ into v_pgnet_transporte_falhas using v_agora;

      if v_pgnet_transporte_falhas >= 3 then
        if privado.emitir_alerta('pgnet_falha_transporte', v_pgnet_transporte_falhas) then
          v_alertas := v_alertas + 1;
        end if;
      end if;

      execute $dyn$
        select count(*)
          from net._http_response
         where created > $1 - interval '15 minutes'
           and status_code in (401, 403, 404)
      $dyn$ into v_pgnet_recusadas_falhas using v_agora;

      if v_pgnet_recusadas_falhas > 0 then
        if privado.emitir_alerta('pgnet_resposta_recusada', v_pgnet_recusadas_falhas) then
          v_alertas := v_alertas + 1;
        end if;
      end if;
    else
      if privado.emitir_alerta('pgnet_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  exception
    when others then
      if privado.emitir_alerta('pgnet_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
  end;

  -- 10. Tentativas recusadas de demonstração nos últimos 15 min (demonstracao_sob_ataque)
  select count(*) into v_tentativas
    from public.entrada_demonstracao
   where aceita = false
     and em >= v_agora - interval '15 minutes';

  if v_tentativas >= 10 then
    if privado.emitir_alerta(
      'demonstracao_sob_ataque',
      jsonb_build_object(
        'tentativas_recusadas_15min', v_tentativas,
        'teto', 10
      )
    ) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 11. Registro de acessos (Marco Civil art. 15, 20261108110000), só com a coleta ligada:
  --  a) o consumidor não consome há mais de 15 minutos;
  --  b) o atraso do slot passou da metade do teto (a autoproteção derruba no teto).
  -- Os buracos já entram em privado.falha_execucao e acendem o item 6.
  begin
    select c.* into v_coleta from privado.registro_acesso_coleta c where c.unica;
    if coalesce(v_coleta.ligada, false) then
      if coalesce(v_coleta.consumido_em, v_coleta.alterada_em) < v_agora - interval '15 minutes' then
        if privado.emitir_alerta('registro_acesso_parado', jsonb_build_object(
             'valor', round(extract(epoch from v_agora - coalesce(v_coleta.consumido_em, v_coleta.alterada_em)) / 60),
             'unidade', 'minutos')) then
          v_alertas := v_alertas + 1;
        end if;
      end if;
      -- Pelo restart_lsn, que é o que retém o WAL (Lince AG 2, E7b).
      select round(pg_wal_lsn_diff(pg_current_wal_lsn(), s.restart_lsn) / 1048576.0, 1)
        into v_atraso_mb
        from pg_catalog.pg_replication_slots s
       where s.slot_name = privado.slot_registro_acesso();
      if v_atraso_mb is not null and v_atraso_mb > v_coleta.teto_wal_mb / 2.0 then
        if privado.emitir_alerta('registro_acesso_wal_atrasado', jsonb_build_object(
             'valor', v_atraso_mb, 'teto_mb', v_coleta.teto_wal_mb)) then
          v_alertas := v_alertas + 1;
        end if;
      end if;
    end if;
  exception
    when others then
      if privado.emitir_alerta('registro_acesso_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
  end;

  -- 12. Nome e foto do login social (Política 1.8, 20/12/2026; migrações 20261220110000 e 20261220110500). Só
  --     contagens. Falha na própria conferência (o Auth mudou uma tabela, a função sumiu, a tabela está travada) também
  --     avisa e não derruba o resto.
  --
  --     A rodada é uma transação só: esperar por uma tabela do Auth travada (um `alter table` de atualização) seguraria
  --     os alertas dos itens acima. Por isso a leitura espera trava por no máximo 2 s, só aqui; o valor de quem chamou
  --     volta no fim (na falha, o próprio rollback do bloco o devolve). Limite deste cuidado: o `statement_timeout` do
  --     comando inteiro, se estourar, ainda derruba a rodada toda, porque o `when others` não pega o cancelamento.
  --     Os avisos saem fora do bloco, para uma falha na leitura não desfazer o que já foi medido.
  v_lock_timeout := current_setting('lock_timeout');
  begin
    perform set_config('lock_timeout', '2s', true);

    -- a) gatilho ausente ou desligado, em qualquer das três tabelas do Auth.
    select count(*) into v_gatilhos_ausentes
      from (values ('auth.users'), ('auth.identities'), ('auth.audit_log_entries')) t(tabela)
     where not exists (select 1 from pg_catalog.pg_trigger g
                        where g.tgrelid = to_regclass(t.tabela) and g.tgname = 'frila_sem_nome_nem_foto'
                          and g.tgenabled in ('O', 'A'));

    -- b) a rotina diária deixou entrada não terminada com mais de 2 dias. Entre o agendamento e a primeira rodada as
    --    antigas ainda estão lá: enquanto o job está ativo e nunca rodou, não é falha. O histórico do pg_cron é
    --    guardado por 7 dias, então um job diário que já rodou sempre tem registro.
    select count(*) into v_entradas_antigas
      from auth.flow_state f
     where f.created_at < v_agora - interval '2 days'
       and not exists (
         select 1 from cron.job j
          where j.jobname = 'apagar_entradas_nao_terminadas' and j.active
            and not exists (select 1 from cron.job_run_details d where d.jobid = j.jobid));

    -- c) ligação social ou conta que guarda o que os gatilhos teriam tirado. Por último: são as tabelas mais usadas,
    --    e o que foi medido acima sai mesmo se esta leitura falhar.
    select (select count(*) from auth.identities i
             where i.provider not in ('email', 'phone')
               and i.identity_data is distinct from privado.ligacao_sem_nome_nem_foto(i.identity_data))
         + (select count(*) from auth.users u
             where u.raw_user_meta_data is distinct from privado.metadados_sem_nome_nem_foto(u.raw_user_meta_data))
      into v_com_nome_ou_foto;

    perform set_config('lock_timeout', v_lock_timeout, true);
  exception
    when others then
      v_conferiu_nome_e_foto := false;
  end;

  if v_gatilhos_ausentes > 0 then
    if privado.emitir_alerta('nome_foto_gatilho_ausente', v_gatilhos_ausentes) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
  if v_com_nome_ou_foto > 0 then
    if privado.emitir_alerta('nome_foto_guardado', v_com_nome_ou_foto) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
  if v_entradas_antigas > 0 then
    if privado.emitir_alerta('entrada_nao_terminada_antiga', v_entradas_antigas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
  if not v_conferiu_nome_e_foto then
    if privado.emitir_alerta('nome_foto_monitor_indisponivel', 1) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- Ponto cego das listas: caso aberto há mais de 30 dias que, mesmo havendo conferência depois disso, não entrou em nenhuma
  -- (a lista esconde de cada operador os casos com que ele tem relação). Só a contagem; nunca o id.
  declare v_guarda_cegos int;
  begin
    select count(*) into v_guarda_cegos from public.ocorrencia o
     where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null
       and floor(extract(epoch from (v_agora - o.criada_em)) / 86400) > 30
       and exists (select 1 from privado.guarda_da_apuracao_conferencia k where floor(extract(epoch from (k.conferida_em - o.criada_em)) / 86400) > 30)
       and not exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.casos_antigos ? o.id::text);
    if v_guarda_cegos > 0 and privado.emitir_alerta('caso_guarda_sem_conferencia', v_guarda_cegos) then
      v_alertas := v_alertas + 1;
    end if;
  exception when others then null;
  end;
  -- Conferência da guarda atrasada: só existe com caso aberto. Passam mais de 10 dias desde o mais recente entre a última
  -- conferência e o caso aberto mais antigo: um caso recém-chegado não herda o atraso de uma conferência velha. Só a contagem
  -- de dias (nunca qual caso).
  declare v_aberto_desde timestamptz; v_dias_sem numeric;
  begin
    select min(o.criada_em) into v_aberto_desde from public.ocorrencia o where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null;
    if v_aberto_desde is not null then
      -- greatest ignora nulo: nunca conferida, conta desde o caso.
      select extract(epoch from (v_agora - greatest(v_aberto_desde, max(c.conferida_em)))) / 86400 into v_dias_sem
        from privado.guarda_da_apuracao_conferencia c;
      if v_dias_sem > 10 and privado.emitir_alerta('conferencia_da_guarda_atrasada', round(v_dias_sem)) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  exception when others then null;
  end;
  return v_alertas;
end $function$;

drop function privado.reenvio_ligado(), privado.reenvio_ligado_travado(), privado.cumprir_condicao_do_reenvio(), privado.confirmar_reenvio(text), privado.reenvio_ganhou_limite(), privado.reenvio_ficou_sem_limite(), privado.chave_do_reenvio(), privado.travar_dono_da_foto(uuid), privado.dono_da_foto(uuid), privado.codigo_vale(uuid), privado.codigo_que_casa(text[], bit), privado.teto_do_codigo(), privado.foto_espera_decisao(uuid), privado.ha_caso_separado_sem_codigo(), privado.pedir_codigo(uuid), privado.guardar_codigo_da_foto(uuid, text, text), privado.soltar_fotos_que_esperam(uuid), privado.pedir_preparo(uuid), privado.repor_preparo(), privado.acompanhar_escondido(), privado.barrar_foto(uuid, uuid), privado.conferir_foto(uuid, text[], text, bigint), privado.codigo_da_conferida(uuid), privado.concluir_foto(bigint, uuid, boolean, text, text), privado.soltar_o_que_se_leu(), privado.publicar_so_conferida(), privado.marcar_revisao_de_barrada(), privado.foto_presa_a_denuncia(uuid), privado.copia_de_caso_separado(uuid), privado.vigiar_reenvio(), privado.zerar_reenvio();
drop table privado.foto_em_espera, privado.foto_conferida, privado.foto_barrada, privado.codigo_do_caso, privado.codigo_de_reenvio, privado.reenvio_confirmacao, privado.reenvio_limite;
alter table privado.conteudo_escondido drop column codigo_em, drop column codigo_falhou;
alter table privado.revisao_de_foto drop column barrada;
select pgmq.drop_queue('codigo_de_foto');
commit;
