-- Volta de 20261225213000 (revisões de foto no arquivo). Antes das voltas do reenvio de foto e da decisão por pessoa.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-revisoes-de-foto-no-arquivo.sql
--
-- RECUSA se há pedido sem pessoa, porque a coluna volta a ser obrigatória e não há a quem dá-lo, ou pedido aberto de casa que,
-- sem a coluna, nasceria no nome de quem enviou a foto sem ser dele. Havendo pedido de casa feito pelo app antes da ida, ou de
-- conta excluída, esta volta não passa.
begin;
set local lock_timeout = '2s';
-- O que se confere antes de apagar fica travado até o fim: o que confirma no meio é visto, ou espera a volta.
lock table privado.midia, privado.revisao_de_foto in access exclusive mode;

do $guarda$
begin
  if exists (select 1 from privado.revisao_de_foto r where r.usuario_id is null) then
    raise exception 'voltar_revisoes_de_foto_no_arquivo: há pedido de revisão sem pessoa';
  end if;
  if exists (select 1 from privado.midia m
              where m.estado = 'em_analise' and m.nova_analise_pedida_em is not null and m.estabelecimento_id is not null
                and m.nova_analise_pedida_por is distinct from m.dono_usuario_id
                and not exists (select 1 from privado.revisao_de_foto r where r.midia_id = m.id and r.encerrada_em is null)) then
    raise exception 'voltar_revisoes_de_foto_no_arquivo: há pedido de casa aberto que não é de quem enviou a foto, ou sem pessoa';
  end if;
end $guarda$;

CREATE OR REPLACE FUNCTION privado.meus_dados(p_usuario uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select privado.textos_do_arquivo(p_usuario, c.j || jsonb_build_object(
    'aviso',       'Este arquivo não traz tudo o que o Frila guarda. Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. Para proteger outras pessoas, ele não diz se houve denúncia sobre você, quem denunciou nem se um conteúdo seu ficou escondido durante uma análise. Isso vale para todas as contas. Para pedir mais, escreva para suporte@frilabr.com.',
    'midias',      privado.midias_do_arquivo(p_usuario, c.j -> 'midias'),
    'ocorrencias', privado.ocorrencias_do_arquivo(p_usuario),
    'decisoes',    privado.decisoes_sobre_conteudo(p_usuario)))
    from (select privado.meus_dados_colecoes(p_usuario) as j) c
$function$;

CREATE OR REPLACE FUNCTION public.pedir_nova_analise_midia(midia_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := privado.usuario_midia(true);   -- 401, 403 recurso_desligado, 403 conta_suspensa
  v_m   privado.midia;
begin
  select m.* into v_m from privado.midia m
   where m.id = pedir_nova_analise_midia.midia_id
     and (m.estabelecimento_id is null and m.dono_usuario_id = v_uid
          or privado.eh_membro(m.estabelecimento_id))
   for update;
  if not found then perform public.erro(404, 'nao_encontrado'); end if;

  -- Repetir o pedido devolve o estado atual, sem outra análise.
  if v_m.nova_analise_pedida_em is not null then
    return privado.midia_em_json(v_m);
  end if;

  -- Arquivo expurgado, ou já vencido o prazo de 24 h da decisão: o pedido não estende a retenção.
  if v_m.estado in ('expurgada', 'removida')
     or (v_m.estado in ('recusada', 'nao_publicada')
         and v_m.atualizado_em + interval '24 hours' <= privado.agora()) then
    perform public.erro(409, 'midia_indisponivel', 'expurgada');
  end if;

  if v_m.estado not in ('recusada', 'nao_publicada') then
    perform public.erro(409, 'midia_indisponivel', 'estado_invalido');
  end if;

  begin
    update privado.midia
       set estado = 'em_analise',
           motivo_recusa = null,
           motivo_codigo = null,
           nova_analise_pedida_em = privado.agora(),
           expurgo_ate = null,
           recusa_expurgo_ate = v_m.atualizado_em + interval '24 hours',
           atualizado_em = privado.agora()
     where id = v_m.id
    returning * into v_m;
  exception when unique_violation then
    -- O titular já tem outra foto em análise: esta não pode voltar a em_analise.
    perform public.erro(409, 'midia_indisponivel', 'estado_invalido');
  end;

  -- `reanalise: true` autoriza no moderar-midia exatamente UMA consulta extra ao provedor
  -- (limite de 2 chamadas no total por foto, `index.ts`, reservarChamada), com o teto mensal
  -- e a falha fechada de sempre. Sem o marcador, a chamada da recusa original já esgotou o
  -- limite e a nova análise nunca chegaria ao provedor (bloqueio do Lince Codex no #433).
  if exists (select 1 from privado.foto_barrada b where b.midia_id = v_m.id) then
    insert into privado.revisao_de_foto (midia_id, usuario_id, estabelecimento_id, origem, pedida_em)
    values (v_m.id, v_m.dono_usuario_id, v_m.estabelecimento_id, 'nova_analise', v_m.nova_analise_pedida_em);
    perform pgmq.send('foto_pessoa', jsonb_build_object('midia_id', v_m.id, 'acao', 'preparar'));
  else
    perform pgmq.send('moderacao_midia', jsonb_build_object('midia_id', v_m.id, 'reanalise', true));
  end if;
  return privado.midia_em_json(v_m);
end $function$;

CREATE OR REPLACE FUNCTION privado.operacao_abrir_foto(midia_id uuid, operador_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_midia uuid := operacao_abrir_foto.midia_id;
  v_op    uuid := operacao_abrir_foto.operador_id;
  v_m     privado.midia%rowtype;
  v_r     privado.revisao_de_foto%rowtype;
  v_token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  perform privado.exigir_conta_da_foto(v_midia);
  perform privado.travar_conteudo('foto_perfil', v_midia);
  -- A linha travada: a conferência automática em voo espera, e depois lê que a foto é da pessoa.
  select * into v_m from privado.midia m where m.id = v_midia for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'midia_id');
  end if;
  perform privado.exigir_equipe_da_foto(v_op, v_m.dono_usuario_id, v_m.estabelecimento_id);
  -- A foto de um caso cujo arquivo já tinha saído: quem é da equipe lê isso, com a data, e não um erro.
  if v_m.estado = 'expurgada' and not v_m.guardada_pelo_caso
     and exists (select 1 from public.ocorrencia o where o.tipo = 'denuncia' and o.midia_id = v_midia) then
    return jsonb_build_object('resultado', 'arquivo_ja_apagado',
      'aviso', 'O arquivo já tinha sido apagado quando a denúncia chegou.',
      'apagado_em', to_char(v_m.arquivo_apagado_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'));
  end if;
  if not exists (select 1 from privado.fotos_para_pessoa() f where f.midia_id = v_midia) then
    perform public.erro(409, 'nao_espera_pessoa', 'midia_id');
  end if;
  select * into v_r from privado.revisao_de_foto r where r.midia_id = v_midia and r.decisao is null and r.encerrada_em is null for update;
  if not found then
    insert into privado.revisao_de_foto (midia_id, usuario_id, estabelecimento_id, origem, pedida_em)
    values (v_midia, v_m.dono_usuario_id, v_m.estabelecimento_id, 'nova_analise', v_m.nova_analise_pedida_em)
    returning * into v_r;
  end if;
  if v_r.analise_ate > privado.agora() and v_r.analise_por is distinct from v_op then
    perform public.erro(409, 'em_analise_por_outra_pessoa', 'midia_id');
  end if;
  update privado.revisao_de_foto r set analise_por = v_op, analise_ate = privado.agora() + interval '30 minutes' where r.id = v_r.id;
  insert into privado.revisao_de_foto_abertura (revisao_id, operador_id) values (v_r.id, v_op);
  if privado.reenvio_ligado() and not exists (select 1 from privado.foto_conferida f where f.midia_id = v_midia) then
    perform privado.pedir_preparo(v_midia);
  end if;
  insert into privado.midia_link_leitura (token_hash, midia_id, leitor_id, expira_em, equipe)
  values (encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), v_midia, v_op, privado.agora() + interval '10 minutes', true);
  return jsonb_build_object(
    'url', privado.url_ler_midia() || '?midia_id=' || v_midia || '&token=' || v_token,
    'link_ate', privado.agora() + interval '10 minutes',
    'em_analise_ate', privado.agora() + interval '30 minutes',
    'origem', case when v_r.barrada then 'barrada' else v_r.origem end)
    || case when privado.copia_de_caso_separado(v_midia) then jsonb_build_object('aviso', 'parecida com conteúdo de um caso separado') else '{}'::jsonb end;
end $function$;

CREATE OR REPLACE FUNCTION privado.operacao_registrar_pedido_de_foto(usuario_id uuid, chegou_em timestamp with time zone, operador_id uuid, estabelecimento_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_usuario uuid := operacao_registrar_pedido_de_foto.usuario_id;
  v_casa    uuid := operacao_registrar_pedido_de_foto.estabelecimento_id;
  v_chegou  timestamptz := operacao_registrar_pedido_de_foto.chegou_em;
  v_dono    uuid;
  v_m       privado.midia%rowtype;
  v_id      uuid;
begin
  if v_usuario is null or v_chegou is null or v_chegou > privado.agora() then
    perform public.erro(422, 'campo_invalido', case when v_usuario is null then 'usuario_id' else 'chegou_em' end);
  end if;
  perform privado.exigir_equipe_da_foto(operacao_registrar_pedido_de_foto.operador_id, v_usuario, v_casa);
  if not exists (select 1 from public.usuario u where u.id = v_usuario)
     or (v_casa is not null and not exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = v_casa and x.usuario_id = v_usuario)) then
    perform public.erro(404, 'nao_encontrado', 'usuario_id');
  end if;
  v_dono := coalesce(v_casa, v_usuario);
  perform pg_advisory_xact_lock(hashtextextended('revisao de foto ' || v_dono, 0));
  if not privado.travar_conta_da_foto(v_usuario, v_casa) then
    perform public.erro(409, 'conta_excluida', 'usuario_id');
  end if;

  select m.* into v_m from privado.midia m
   where m.tipo = 'foto_perfil' and coalesce(m.estabelecimento_id, m.dono_usuario_id) = v_dono
     and m.dono_tipo = case when v_casa is null then 'profissional' else 'estabelecimento' end
     and m.recusada_em is not null and v_chegou >= m.recusada_em and v_chegou <= m.recusada_em + interval '24 hours'
     and (m.estado in ('recusada', 'nao_publicada', 'expurgada') or (m.estado = 'em_analise' and m.nova_analise_pedida_em is not null))
   order by m.recusada_em desc limit 1 for update;
  if not found then
    perform public.erro(404, 'sem_recusa_no_prazo', 'chegou_em');
  end if;
  -- A recusa que veio de denúncia se contesta pelo app, e não é a da conferência.
  if exists (select 1 from privado.conteudo_escondido e where e.conteudo = 'foto_perfil' and e.referencia = v_m.id and e.decisao = 'retirar') then
    perform public.erro(409, 'decisao_de_denuncia', 'midia_id');
  end if;
  if exists (select 1 from privado.revisao_de_foto r where r.midia_id = v_m.id and r.decisao is not null) then
    perform public.erro(409, 'ja_decidida_por_pessoa', 'midia_id');
  end if;
  if exists (select 1 from privado.midia n
              where n.tipo = 'foto_perfil' and n.dono_tipo = v_m.dono_tipo and coalesce(n.estabelecimento_id, n.dono_usuario_id) = v_dono
                and n.criado_em > v_m.criado_em and n.estado in ('em_analise', 'aprovada', 'ocultada')) then
    perform public.erro(409, 'foto_trocada', 'midia_id');
  end if;

  if v_m.estado = 'expurgada' and v_m.motivo_codigo = 'conteudo_retirado' then
    return jsonb_build_object('resultado', 'barrada_sem_arquivo', 'responda_assim', 'Recebemos o seu pedido de revisão dentro do prazo, mas o arquivo da foto já tinha sido apagado quando o registramos. Por isso, uma pessoa da equipe não consegue mais olhar essa foto. O atraso foi nosso, não seu. Você pode continuar a usar o app sem foto ou pôr outra foto no perfil quando quiser.');
  end if;

  if v_m.estado = 'expurgada' then
    select r.id into v_id from privado.revisao_de_foto r
     where coalesce(r.estabelecimento_id, r.usuario_id) = v_dono and r.origem = 'suporte_sem_arquivo' and r.midia_id is null and r.encerrada_em is null;
    if found and exists (select 1 from privado.revisao_de_foto r where r.id = v_id and r.vale_ate <= privado.agora()) then
      update privado.revisao_de_foto r set encerrada_em = privado.agora() where r.id = v_id;
      v_id := null;
    end if;
    if v_id is null then
      -- A marca se dá uma vez: nem de novo pela mesma recusa, nem pela foto que entrou por uma marca.
      if exists (select 1 from privado.revisao_de_foto r where r.recusa_de = v_m.id or (r.midia_id = v_m.id and r.origem = 'suporte_sem_arquivo')) then
        return jsonb_build_object('resultado', 'reenvio_ja_concedido', 'responda_assim', 'Recebemos a sua mensagem. Quando o arquivo da foto já foi apagado, o reenvio para uma pessoa da equipe vale uma vez para cada recusa, por até 7 dias. Para esta recusa, ele já foi usado ou o prazo acabou. Você pode mandar outra foto pelo app quando quiser. Se a conferência automática recusar, você pode pedir a revisão por uma pessoa em até 24 horas.');
      end if;
      insert into privado.revisao_de_foto (usuario_id, estabelecimento_id, origem, pedida_em, registrada_por, vale_ate, recusa_de)
      values (v_usuario, v_casa, 'suporte_sem_arquivo', v_chegou, operacao_registrar_pedido_de_foto.operador_id, privado.agora() + interval '7 days', v_m.id)
      returning id into v_id;
    end if;
    -- A resposta já saiu e o prazo corre desde ela: o texto traz a data e a hora, e não "em até 7 dias" outra vez.
    if exists (select 1 from privado.revisao_de_foto r where r.id = v_id and r.respondida_em is not null) then
      return (select jsonb_build_object('resultado', 'arquivo_ja_apagado', 'pedido_id', r.id, 'prazo_ate', r.vale_ate,
                       'responda_assim', replace('Você ainda pode mandar a foto de novo pelo app até [data e hora]. Esse reenvio vale uma vez. Uma pessoa da equipe vai olhar e decidir, sem a conferência automática. Não mande foto com nudez ou violência: nesse caso, a recusa fica mantida.', '[data e hora]', to_char(r.vale_ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY "às" HH24:MI')))
                from privado.revisao_de_foto r where r.id = v_id);
    end if;
    return jsonb_build_object('resultado', 'arquivo_ja_apagado', 'pedido_id', v_id, 'responda_assim', 'Recebemos o seu pedido de revisão, mas o arquivo da foto já tinha sido apagado. Se quiser continuar, mande a foto de novo pelo app em até 7 dias. Esse reenvio vale uma vez. Uma pessoa da equipe vai olhar e decidir, sem a conferência automática. Não mande foto com nudez ou violência: nesse caso, a recusa fica mantida.');
  end if;

  select r.id into v_id from privado.revisao_de_foto r where r.midia_id = v_m.id and r.decisao is null and r.encerrada_em is null;
  if found then
    update privado.revisao_de_foto r
       set origem = 'suporte', pedida_em = v_chegou, registrada_por = operacao_registrar_pedido_de_foto.operador_id
     where r.id = v_id and r.origem = 'nova_analise';
  else
    insert into privado.revisao_de_foto (midia_id, usuario_id, estabelecimento_id, origem, pedida_em, registrada_por)
    values (v_m.id, v_usuario, v_casa, 'suporte', v_chegou, operacao_registrar_pedido_de_foto.operador_id)
    returning id into v_id;
  end if;
  if v_m.estado <> 'em_analise' then
    update privado.midia m
       set estado = 'em_analise', motivo_recusa = null, motivo_codigo = null, nova_analise_pedida_em = v_chegou,
           expurgo_ate = null, recusa_expurgo_ate = v_m.recusada_em + interval '24 hours', atualizado_em = privado.agora()
     where m.id = v_m.id;
    perform pgmq.send('foto_pessoa', jsonb_build_object('midia_id', v_m.id, 'acao', 'preparar'));
  end if;
  -- A pessoa pediu uma pessoa: o que estava na fila automática sai dela.
  perform pgmq.delete('moderacao_midia', q.msg_id) from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = v_m.id::text;
  return jsonb_build_object('resultado', 'na_fila_da_equipe', 'pedido_id', v_id, 'midia_id', v_m.id);
end $function$;

CREATE OR REPLACE FUNCTION privado.encerrar_pedidos_de_foto_sem_conta()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_fotos uuid[];
begin
  select coalesce(array_agg(m.id), '{}') into v_fotos
    from privado.midia m
   where m.estado = 'em_analise' and m.nova_analise_pedida_em is not null
     and (m.estabelecimento_id is null and m.dono_usuario_id = new.id
          or m.estabelecimento_id in (select e.id from public.estabelecimento e
                                       where e.sem_membros_em is not null
                                         and not exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = e.id)));
  update privado.midia m set expurgo_ate = privado.agora() where m.id = any (v_fotos);
  update privado.revisao_de_foto r set encerrada_em = privado.agora(), analise_ate = null
   where r.encerrada_em is null and (r.decisao is null or (r.decisao = 'aprovada' and r.publicada_em is null))
     and (r.midia_id = any (v_fotos)
          or r.estabelecimento_id is null and r.usuario_id = new.id
          or r.estabelecimento_id in (select e.id from public.estabelecimento e
                                       where e.sem_membros_em is not null
                                         and not exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = e.id)));
  -- A nova análise automática não a vê mais. A mensagem da pessoa fica: sem gravar nada enquanto a foto espera o apagamento, é
  -- por ela que o que tenha sobrado sai do Storage.
  perform pgmq.delete('moderacao_midia', q.msg_id) from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' in (select x::text from unnest(v_fotos) x);
  return null;
end $function$;

drop function privado.revisoes_de_foto_do_arquivo(uuid);
drop trigger midia_solta_quem_pediu on privado.midia;
drop function privado.soltar_quem_pediu();
alter table privado.revisao_de_foto drop constraint revisao_de_foto_de_alguem;
alter table privado.revisao_de_foto alter column usuario_id set not null;
alter table privado.midia drop column nova_analise_pedida_por;
commit;
