-- Com a nova análise de uma foto pedida, a foto espera a resposta: o prazo de apagar o arquivo fica suspenso.
--
--   * Recusada de novo, o arquivo sai 24 horas depois da segunda decisão. Aprovada, fica sem prazo.
--   * A equipe é avisada com 24 horas de espera, contadas do pedido, e de novo no 5º dia.
--   * No teto (privado.teto_da_nova_analise, 7 dias corridos) nada é apagado: a foto segue escondida, sai da fila automática,
--     passa a esperar uma pessoa, e o aviso se repete uma vez por dia.
--   * Se a nova análise automática falhar, a foto não é encerrada: espera uma pessoa.
--   * A foto trocada ou apagada pela própria pessoa, de conta excluída ou de casa que ficou sem membros sai no prazo de sempre.
--   * A foto trocada ou removida sai na hora da lista e da exportação de quem é dono, igual haja ou não um caso sobre ela.
--   * Mandar outra foto troca a que espera uma nova análise: o pedido antigo se encerra e a antiga sai como qualquer foto
--     trocada. A primeira conferência continua uma por vez.
--
--   * A foto de denúncia aberta ou caso separado não é apagada, saia da lista por onde sair: o dono vê o mesmo de sempre.
--
-- Publicação: isto só vai ao servidor real junto do texto da Política que diz que a foto denunciada fica guardada.
-- E esta migração vai ao servidor ANTES da função moderar-midia, que passa a ler privado.foto_presa_a_caso.
-- Volta: supabase/operacao/voltar-prazo-da-nova-analise.sql.

select set_config('lock_timeout', '2s', true);

alter table privado.midia add column recusa_expurgo_ate timestamptz;
comment on column privado.midia.recusa_expurgo_ate is
  'Só com nova análise pedida: o prazo que a recusa tinha. Volta a valer se a conta for excluída antes de a análise sair.';

create function privado.teto_da_nova_analise()
returns interval language sql immutable set search_path to '' as $$ select interval '7 days' $$;
comment on function privado.teto_da_nova_analise() is 'Quanto uma nova análise pode esperar antes de passar a uma pessoa. Nada é apagado no teto.';

-- Conta excluída e casa sem nenhum membro não seguram o arquivo: o prazo da recusa volta, e a rotina de sempre apaga.
create function privado.devolver_prazo_das_fotos_sem_conta()
returns void language sql security definer set search_path to '' as $$
  update privado.midia m set expurgo_ate = m.recusa_expurgo_ate
   where m.estado = 'em_analise' and m.expurgo_ate is null and m.recusa_expurgo_ate is not null
     and (m.estabelecimento_id is null
          and exists (select 1 from public.usuario u where u.id = m.dono_usuario_id and u.estado = 'anonimizada')
          or exists (select 1 from public.estabelecimento e
                      where e.id = m.estabelecimento_id and e.sem_membros_em is not null
                        and not exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = e.id)))
$$;
create function privado.devolver_prazo_na_exclusao()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.devolver_prazo_das_fotos_sem_conta();
  return null;
end $$;
create trigger usuario_devolve_prazo_da_foto after update of estado on public.usuario
  for each row when (old.estado <> 'anonimizada' and new.estado = 'anonimizada') execute function privado.devolver_prazo_na_exclusao();

alter table privado.midia add column guardada_pelo_caso boolean not null default false;
comment on column privado.midia.guardada_pelo_caso is
  'Saiu com denúncia aberta ou caso separado: o arquivo fica até o caso fechar. Para a pessoa, é uma foto removida.';

create function privado.foto_presa_a_caso(p_midia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.ocorrencia o
     where o.tipo = 'denuncia'
       and (o.midia_id = p_midia
            or exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
                        where d.ocorrencia_id = o.id and e.conteudo = 'foto_perfil' and e.referencia = p_midia))
       and (o.resolvido_em is null or privado.denuncia_separada(o.id)))
$$;

-- O ponto único: remover, trocar, aprovar outra, devolver, excluir a conta e a casa sem membros passam todos por aqui.
create function privado.guardar_foto_de_caso()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  new.guardada_pelo_caso := privado.foto_presa_a_caso(old.id);
  return new;
end $$;
create trigger midia_guarda_foto_de_caso before update of estado on privado.midia
  for each row when (new.estado = 'removida' and old.estado <> 'removida') execute function privado.guardar_foto_de_caso();

-- Do mesmo titular, a que espera uma nova análise dá lugar à que chega. A trava da linha faz duas trocas e o moderador
-- esperarem a vez: quem chega depois lê que ela já saiu. A resposta antiga não a alcança, porque só muda foto em análise.
create function privado.trocar_foto_pendente(p_nova uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_a privado.midia%rowtype;
begin
  select m.* into v_a from privado.midia m join privado.midia n on n.id = p_nova
   where m.id <> n.id and m.tipo = 'foto_perfil' and m.estado = 'em_analise' and m.nova_analise_pedida_em is not null
     and m.dono_tipo = n.dono_tipo and coalesce(m.estabelecimento_id, m.dono_usuario_id) = coalesce(n.estabelecimento_id, n.dono_usuario_id)
     for update of m;
  if not found then
    return;
  end if;
  update privado.midia set estado = 'removida', atualizado_em = privado.agora() where id = v_a.id;
  perform pgmq.delete('moderacao_midia', q.msg_id) from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = v_a.id::text;
  -- O pedido de apagar vai como o de qualquer outra: quem decide se apaga é o validador, na hora.
  perform privado.pedir_expurgo_da_foto(v_a.id);
end $$;

create function privado.pedir_expurgo_da_foto(p_midia uuid)
returns void language sql security definer set search_path to '' as $$
  select pgmq.send('expurgo_midia', jsonb_build_object(
           'verificacao_id', m.id::text, 'bucket', 'midia-perfil',
           'caminhos', jsonb_build_array(m.storage_path, replace(m.storage_path, '.jpg', '_thumb.jpg')), 'origem', 'foto_perfil'))
    from privado.midia m where m.id = p_midia
$$;

-- Fechado o caso, a guardada sai na mesma rotina das recusadas.
create function privado.soltar_fotos_guardadas_pelo_caso()
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid;
begin
  for v_id in select m.id from privado.midia m
               where m.guardada_pelo_caso and m.estado in ('removida', 'expurgada', 'recusada', 'nao_publicada') and not privado.foto_presa_a_caso(m.id)
                 for update skip locked loop
    update privado.midia set guardada_pelo_caso = false, atualizado_em = privado.agora() where id = v_id;
    perform privado.pedir_expurgo_da_foto(v_id);
  end loop;
end $$;

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select * from (values
      ('public.pedir_nova_analise_midia(uuid)'::regprocedure,
$a$expurgo_ate = v_m.atualizado_em + interval '24 hours',$a$,
$b$expurgo_ate = null,
           recusa_expurgo_ate = v_m.atualizado_em + interval '24 hours',$b$),
      ('privado.foto_tem_envio_disponivel(uuid, boolean)'::regprocedure,
$a$-- Regra antiga: o último envio$a$,
$b$-- Nova análise que passou do teto não vai mais ao provedor: quem decide é uma pessoa.
    when exists (select 1 from privado.midia f where f.id = p_midia_id and f.estado = 'em_analise'
                    and f.nova_analise_pedida_em <= privado.agora() - privado.teto_da_nova_analise()) then false
    -- Regra antiga: o último envio$b$),
      ('privado.encerrar_foto_sem_analise(uuid)'::regprocedure,
$a$where id = p_midia_id and estado = 'em_analise';$a$,
$b$where id = p_midia_id and estado = 'em_analise'
     and nova_analise_pedida_em is null;  -- com nova análise pedida, só sai da fila: a foto espera uma pessoa$b$),
      ('privado.conferir_fotos_presas(uuid[])'::regprocedure,
$a$when d.disponivel then 'recusada: ainda tem envio disponível'$a$,
$b$when d.disponivel then 'recusada: ainda tem envio disponível'
              when m.nova_analise_pedida_em is not null then 'recusada: nova análise pedida, espera uma pessoa'$b$),
      ('public.confirmar_upload_midia(uuid)'::regprocedure,
$a$  begin
    update privado.midia set estado='em_analise',$a$,
$b$  -- Outra foto troca a que espera uma nova análise pedida pela pessoa.
  perform privado.trocar_foto_pendente(v_m.id);
  begin
    update privado.midia set estado='em_analise',$b$),
      ('privado.validar_expurgo_midia_perfil(uuid, text, jsonb)'::regprocedure,
$a$   where id = p_id;$a$,
$b$   where id = p_id
     for update;  -- trava a foto antes de ler: a denúncia que chega junto espera ou é esperada$b$),
      ('privado.validar_expurgo_midia_perfil(uuid, text, jsonb)'::regprocedure,
$a$  if privado.guardar_foto_da_ordem(p_id) then$a$,
$b$  -- O caso é conferido na hora de apagar. O pedido fica na fila e volta; fechado o caso, o validador autoriza.
  if privado.foto_presa_a_caso(p_id) then
    update privado.midia m set guardada_pelo_caso = true where m.id = p_id and not m.guardada_pelo_caso;
    return false;
  end if;
  update privado.midia m set guardada_pelo_caso = false where m.id = p_id and m.guardada_pelo_caso;

  if privado.guardar_foto_da_ordem(p_id) then$b$),
      ('privado.expurgar_midias_recusadas()'::regprocedure,
$a$  return v_qtd;$a$,
$b$  perform privado.soltar_fotos_guardadas_pelo_caso();
  return v_qtd;$b$),
      ('privado.verificar_saude()'::regprocedure,
$a$  -- 7. Denúncias abertas além do prazo do tipo$a$,
$b$  -- Nova análise de foto esperando: a equipe sabe com 24 horas de espera, de novo no 5º dia e, passado o teto, uma vez por dia.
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

  -- 7. Denúncias abertas além do prazo do tipo$b$),
      ('public.minhas_midias()'::regprocedure,
$a$where m.estado <> 'expurgada'$a$,
$b$where m.estado not in ('expurgada', 'removida')$b$),
      ('privado.midias_do_arquivo(uuid, jsonb)'::regprocedure,
$a$  select coalesce(jsonb_agg(case when x.m ->> 'estado' <> 'ocultada' then x.m
           else x.m || jsonb_build_object('estado', case
             when exists (select 1 from privado.decisoes_da_denuncia(p_usuario) d where d.referencia = (x.m ->> 'id')::uuid and d.situacao = 'retirado') then 'recusada'
             when exists (select 1 from jsonb_array_elements(p_midias) with ordinality y (m, n)
                           where y.m -> 'estabelecimento_id' is not distinct from x.m -> 'estabelecimento_id'
                             and (y.m ->> 'estado' = 'aprovada' or (y.m ->> 'estado' = 'ocultada' and y.n < x.n))) then 'removida'
             else 'aprovada' end) end order by x.n), '[]'::jsonb)
    from jsonb_array_elements(p_midias) with ordinality x (m, n)$a$,
$b$  -- A trocada ou removida não sai, nem a escondida que já deu lugar a outra: igual, haja ou não um caso sobre ela.
  select coalesce(jsonb_agg(z.m order by z.n) filter (where z.m ->> 'estado' <> 'removida'), '[]'::jsonb)
    from (select x.n, case when x.m ->> 'estado' <> 'ocultada' then x.m
           else x.m || jsonb_build_object('estado', case
             when exists (select 1 from privado.decisoes_da_denuncia(p_usuario) d where d.referencia = (x.m ->> 'id')::uuid and d.situacao = 'retirado') then 'recusada'
             when exists (select 1 from jsonb_array_elements(p_midias) with ordinality y (m, n)
                           where y.m -> 'estabelecimento_id' is not distinct from x.m -> 'estabelecimento_id'
                             and (y.m ->> 'estado' = 'aprovada' or (y.m ->> 'estado' = 'ocultada' and y.n < x.n))) then 'removida'
             else 'aprovada' end) end as m
    from jsonb_array_elements(p_midias) with ordinality x (m, n)) z$b$),
      ('public.pedir_nova_analise_midia(uuid)'::regprocedure,
$a$if v_m.estado = 'expurgada'$a$,
$b$if v_m.estado in ('expurgada', 'removida')$b$)
    ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

comment on function privado.foto_tem_envio_disponivel(uuid, boolean) is
  'Se a foto ainda pode ser enviada ao provedor: 3 envios enquanto ele falha, mais 1 com pedido de nova análise, 4 no total. Único lugar destes números. Nova análise além do teto não tem envio.';
comment on function privado.encerrar_foto_sem_analise(uuid) is
  'Tira da fila a foto em análise e a encerra como nao_publicada (nao_analisada). Com nova análise pedida, só tira da fila: uma pessoa decide. Não confere envios: uso interno das funções de moderação.';

-- As que já esperam, com o prazo vencido ou por vencer: o mesmo que um pedido feito agora.
update privado.midia set recusa_expurgo_ate = expurgo_ate, expurgo_ate = null
 where estado = 'em_analise' and nova_analise_pedida_em is not null and expurgo_ate is not null;
select privado.devolver_prazo_das_fotos_sem_conta();

revoke all on function privado.teto_da_nova_analise(), privado.devolver_prazo_das_fotos_sem_conta(), privado.devolver_prazo_na_exclusao(),
  privado.guardar_foto_de_caso(), privado.foto_presa_a_caso(uuid), privado.trocar_foto_pendente(uuid), privado.pedir_expurgo_da_foto(uuid), privado.soltar_fotos_guardadas_pelo_caso()
  from public, anon, authenticated, service_role;
