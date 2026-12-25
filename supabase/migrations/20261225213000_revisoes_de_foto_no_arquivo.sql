-- "Exportar meus dados" traz as revisões de foto que uma pessoa da equipe concluiu (LGPD, art. 18, II), no arquivo de quem pediu.
--
--   * Só o que terminou: a recusa, e a aprovação depois de a foto ser publicada. Pedido aberto ou encerrado sem decisão não sai.
--   * Saem as datas (só o dia, de Brasília), como o pedido chegou, de que foto é, a decisão, o motivo e a publicação. Não saem
--     quem decidiu ou abriu, a nota, nem nada que diga de onde veio a recusa.
--   * Quem pediu é quem chamou a nova análise no app, ou quem escreveu ao suporte, e não quem enviou a foto. Depois de sair da
--     casa, a pessoa continua a ver o próprio pedido.
--   * A foto guarda quem pediu enquanto ela existe e a conta existe. Excluída a conta com o pedido aberto numa casa que
--     continua, o pedido segue até a decisão e não está no arquivo de ninguém.
--   * O e-mail sobre um pedido aberto de outra pessoa da casa não o toma: a resposta à equipe é `pedido_ja_aberto`.
--   * O e-mail que chegou antes de uma pessoa decidir, registrado depois, responde `ja_decidida_por_pessoa`.
--   * O pedido feito antes desta migração, no perfil, é do dono, o único que podia pedir. Na casa não se sabe quem pediu pelo app:
--     fica sem pessoa e não sai em arquivo nenhum. O pedido pelo suporte continua de quem escreveu.
--
-- Volta: supabase/operacao/voltar-revisoes-de-foto-no-arquivo.sql, antes das voltas do reenvio de foto e da decisão por pessoa.

select set_config('lock_timeout', '2s', true);

-- ── 1. Quem pediu ─────────────────────────────────────────────────────────────

alter table privado.midia add column nova_analise_pedida_por uuid references public.usuario (id) on delete set null;
comment on column privado.midia.nova_analise_pedida_por is 'Quem pediu a nova análise desta foto, no app ou pelo suporte. Sai com a foto e com a conta.';
create index midia_por_quem_pediu on privado.midia (nova_analise_pedida_por) where nova_analise_pedida_por is not null;

-- Só o perfil: ali quem pede é o dono. Na casa, quem enviou a foto não é, por isso, quem pediu.
update privado.midia m set nova_analise_pedida_por = m.dono_usuario_id
 where m.nova_analise_pedida_em is not null and m.estabelecimento_id is null
   and exists (select 1 from public.usuario u where u.id = m.dono_usuario_id and u.estado <> 'anonimizada');

-- Na casa, o pedido pode ficar sem pessoa: quem pediu excluiu a conta, ou o pedido é de antes de se guardar quem pede.
alter table privado.revisao_de_foto alter column usuario_id drop not null;
-- Os pedidos de casa feitos pelo app gravaram quem enviou a foto. Entregar o registro a essa pessoa seria dar a ela o de outra.
update privado.revisao_de_foto set usuario_id = null where estabelecimento_id is not null and origem = 'nova_analise';
alter table privado.revisao_de_foto add constraint revisao_de_foto_de_alguem check (usuario_id is not null or estabelecimento_id is not null);

create function privado.soltar_quem_pediu()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  new.nova_analise_pedida_por := null;
  return new;
end $$;
create trigger midia_solta_quem_pediu before update of estado on privado.midia
  for each row when (new.estado in ('removida', 'expurgada') and new.nova_analise_pedida_por is not null)
  execute function privado.soltar_quem_pediu();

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
  -- Quem pede é travado antes da foto, na ordem da exclusão da conta: excluída no mesmo instante, o pedido não a grava.
  perform 1 from public.usuario u where u.id = v_uid for share;
  perform privado.exigir_conta_ativa();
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
           nova_analise_pedida_por = v_uid,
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
    values (v_m.id, v_m.nova_analise_pedida_por, v_m.estabelecimento_id, 'nova_analise', v_m.nova_analise_pedida_em);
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
    values (v_midia, coalesce(v_m.nova_analise_pedida_por, case when v_m.estabelecimento_id is null then v_m.dono_usuario_id end),  -- no perfil, só o dono pede
            v_m.estabelecimento_id, 'nova_analise', v_m.nova_analise_pedida_em)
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
  v_quem    uuid;
  v_de_outro boolean;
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
  -- A própria pessoa, travada e conferida de novo na ordem da exclusão, a conta e depois o vínculo: excluída ou fora da casa no
  -- mesmo instante, nada é gravado no nome dela.
  perform 1 from public.usuario u where u.id = v_usuario and u.estado <> 'anonimizada' for share;
  if not found then
    perform public.erro(409, 'conta_excluida', 'usuario_id');
  end if;
  if v_casa is not null then
    perform 1 from public.membro_estabelecimento x where x.estabelecimento_id = v_casa and x.usuario_id = v_usuario for share;
    if not found then
      perform public.erro(404, 'nao_encontrado', 'usuario_id');
    end if;
  end if;

  -- O e-mail que chegou antes de uma pessoa decidir, e é registrado depois: a foto foi revista, ainda que a recusa dela tenha
  -- ganhado a hora da decisão. Vale a última foto mandada antes do e-mail.
  if exists (select 1 from privado.revisao_de_foto r
              where r.decisao is not null and r.decidida_em >= v_chegou
                and r.midia_id = (select n.id from privado.midia n
                                   where n.tipo = 'foto_perfil' and coalesce(n.estabelecimento_id, n.dono_usuario_id) = v_dono
                                     and n.dono_tipo = case when v_casa is null then 'profissional' else 'estabelecimento' end
                                     and n.estado <> 'enviando' and n.criado_em <= v_chegou
                                   order by n.criado_em desc limit 1)) then
    perform public.erro(409, 'ja_decidida_por_pessoa', 'midia_id');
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
  -- O pedido aberto é de quem o fez. O e-mail só o assume se for da mesma pessoa, ou se ele estiver sem pessoa: sem ninguém, ou
  -- de conta excluída. Sem registro ainda, o dono do pedido do app é o que a foto diz.
  if v_id is not null then
    select r.usuario_id into v_quem from privado.revisao_de_foto r where r.id = v_id;
  elsif v_m.estado = 'em_analise' and v_m.nova_analise_pedida_em is not null then
    v_quem := v_m.nova_analise_pedida_por;
  end if;
  v_de_outro := v_quem is distinct from v_usuario
                and exists (select 1 from public.usuario u where u.id = v_quem and u.estado <> 'anonimizada');
  if v_id is null then
    -- De outra pessoa, o registro nasce como o do app, no nome dela. A foto vai à pessoa: quem escreveu também pediu uma.
    insert into privado.revisao_de_foto (midia_id, usuario_id, estabelecimento_id, origem, pedida_em, registrada_por)
    values (v_m.id, case when v_de_outro then v_quem else v_usuario end, v_casa,
            case when v_de_outro then 'nova_analise' else 'suporte' end,
            case when v_de_outro then v_m.nova_analise_pedida_em else v_chegou end, operacao_registrar_pedido_de_foto.operador_id)
    returning id into v_id;
  elsif not v_de_outro then
    update privado.revisao_de_foto r
       set origem = 'suporte', pedida_em = v_chegou, registrada_por = operacao_registrar_pedido_de_foto.operador_id,
           usuario_id = v_usuario  -- o registro passa a ser o do e-mail, e é de quem o escreveu
     where r.id = v_id and (r.origem = 'nova_analise' or r.origem = 'suporte' and r.usuario_id is distinct from v_usuario);
  end if;
  -- A foto diz o mesmo que o registro, esteja ela já em análise ou não.
  update privado.midia m set nova_analise_pedida_por = (select r.usuario_id from privado.revisao_de_foto r
                                                          join public.usuario u on u.id = r.usuario_id and u.estado <> 'anonimizada'
                                                         where r.id = v_id)
   where m.id = v_m.id;
  if v_m.estado <> 'em_analise' then
    update privado.midia m
       set estado = 'em_analise', motivo_recusa = null, motivo_codigo = null, nova_analise_pedida_em = v_chegou,
           expurgo_ate = null, recusa_expurgo_ate = v_m.recusada_em + interval '24 hours', atualizado_em = privado.agora()
     where m.id = v_m.id;
    perform pgmq.send('foto_pessoa', jsonb_build_object('midia_id', v_m.id, 'acao', 'preparar'));
  end if;
  -- A pessoa pediu uma pessoa: o que estava na fila automática sai dela.
  perform pgmq.delete('moderacao_midia', q.msg_id) from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = v_m.id::text;
  return jsonb_build_object('resultado', case when v_de_outro then 'pedido_ja_aberto' else 'na_fila_da_equipe' end,
                            'pedido_id', v_id, 'midia_id', v_m.id);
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
  -- A foto deixa de dizer quem pediu. Na casa que continua, o pedido segue até a decisão, sem estar no arquivo de ninguém.
  update privado.midia m set nova_analise_pedida_por = null where m.nova_analise_pedida_por = new.id;
  -- A nova análise automática não a vê mais. A mensagem da pessoa fica: sem gravar nada enquanto a foto espera o apagamento, é
  -- por ela que o que tenha sobrado sai do Storage.
  perform pgmq.delete('moderacao_midia', q.msg_id) from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' in (select x::text from unnest(v_fotos) x);
  return null;
end $function$;

-- ── 2. No arquivo ─────────────────────────────────────────────────────────────

create function privado.revisoes_de_foto_do_arquivo(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'pedida_em',   (r.pedida_em at time zone 'America/Sao_Paulo')::date,
           'decidida_em', (r.decidida_em at time zone 'America/Sao_Paulo')::date,
           'origem',      case r.origem when 'nova_analise' then 'nova análise no app' else 'pedido ao suporte' end,
           'foto',        case when r.estabelecimento_id is null then 'perfil profissional' else 'estabelecimento' end,
           'decisao',     r.decisao,
           'motivo',      case when r.decisao = 'recusada' then case r.motivo
                                 when 'foto_inadequada' then 'foto inadequada para o perfil'
                                 when 'texto_ou_dado_pessoal' then 'texto ou dado pessoal na foto'
                                 when 'nao_e_pessoa_ou_servico' then 'a foto não mostra uma pessoa nem um serviço' end end,
           'publicada_em', case when r.decisao = 'aprovada' then (r.publicada_em at time zone 'America/Sao_Paulo')::date end
         ) order by r.decidida_em, r.id), '[]'::jsonb)
    from privado.revisao_de_foto r
   where r.usuario_id = p_usuario and r.decisao is not null and (r.decisao = 'recusada' or r.publicada_em is not null)
$$;
comment on function privado.revisoes_de_foto_do_arquivo(uuid) is
  'As revisões de foto concluídas que a pessoa pediu, para "Exportar meus dados" (contrato 0.2.147).';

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
    'decisoes',    privado.decisoes_sobre_conteudo(p_usuario),
    'revisoes_de_foto', privado.revisoes_de_foto_do_arquivo(p_usuario)))
    from (select privado.meus_dados_colecoes(p_usuario) as j) c
$function$;

revoke all on function privado.soltar_quem_pediu(), privado.revisoes_de_foto_do_arquivo(uuid) from public, anon, authenticated, service_role;
