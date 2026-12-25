-- Volta de 20261225170000 (a foto com nova análise pedida espera).
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-prazo-da-nova-analise.sql
--
-- Volta a regra em que o arquivo sai 24 horas depois da recusa, mesmo com a análise pendente. Quem ainda espera ganha
-- pelo menos 24 horas a partir da volta, para a equipe olhar antes. Os avisos já enviados ficam como estão.
begin;
set local lock_timeout = '2s';
lock table privado.midia in share row exclusive mode;

do $guarda$
begin
  if exists (select 1 from privado.midia where guardada_pelo_caso)
     or exists (select 1 from pgmq.q_expurgo_midia q join privado.midia m on m.id::text = q.message ->> 'verificacao_id'
                 where q.message ->> 'origem' = 'foto_perfil' and privado.foto_presa_a_caso(m.id)) then
    raise exception 'voltar_prazo_da_nova_analise: há foto guardada por um caso, ou pedido de apagar esperando um. A regra antiga apagaria o arquivo ou não o soltaria: espere o caso fechar';
  end if;
end $guarda$;

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select * from (values
      ('public.pedir_nova_analise_midia(uuid)'::regprocedure,
$a$expurgo_ate = null,
           recusa_expurgo_ate = v_m.atualizado_em + interval '24 hours',$a$,
$b$expurgo_ate = v_m.atualizado_em + interval '24 hours',$b$),
      ('privado.foto_tem_envio_disponivel(uuid, boolean)'::regprocedure,
$a$-- Nova análise que passou do teto não vai mais ao provedor: quem decide é uma pessoa.
    when exists (select 1 from privado.midia f where f.id = p_midia_id and f.estado = 'em_analise'
                    and f.nova_analise_pedida_em <= privado.agora() - privado.teto_da_nova_analise()) then false
    -- Regra antiga: o último envio$a$,
$b$-- Regra antiga: o último envio$b$),
      ('privado.encerrar_foto_sem_analise(uuid)'::regprocedure,
$a$where id = p_midia_id and estado = 'em_analise'
     and nova_analise_pedida_em is null;  -- com nova análise pedida, só sai da fila: a foto espera uma pessoa$a$,
$b$where id = p_midia_id and estado = 'em_analise';$b$),
      ('privado.conferir_fotos_presas(uuid[])'::regprocedure,
$a$when d.disponivel then 'recusada: ainda tem envio disponível'
              when m.nova_analise_pedida_em is not null then 'recusada: nova análise pedida, espera uma pessoa'$a$,
$b$when d.disponivel then 'recusada: ainda tem envio disponível'$b$),
      ('public.confirmar_upload_midia(uuid)'::regprocedure,
$a$  -- Outra foto troca a que espera uma nova análise pedida pela pessoa.
  perform privado.trocar_foto_pendente(v_m.id);
  begin
    update privado.midia set estado='em_analise',$a$,
$b$  begin
    update privado.midia set estado='em_analise',$b$),
      ('privado.validar_expurgo_midia_perfil(uuid, text, jsonb)'::regprocedure,
$a$   where id = p_id
     for update;  -- trava a foto antes de ler: a denúncia que chega junto espera ou é esperada$a$,
$b$   where id = p_id;$b$),
      ('privado.validar_expurgo_midia_perfil(uuid, text, jsonb)'::regprocedure,
$a$  -- O caso é conferido na hora de apagar. O pedido fica na fila e volta; fechado o caso, o validador autoriza.
  if privado.foto_presa_a_caso(p_id) then
    update privado.midia m set guardada_pelo_caso = true where m.id = p_id and not m.guardada_pelo_caso;
    return false;
  end if;
  update privado.midia m set guardada_pelo_caso = false where m.id = p_id and m.guardada_pelo_caso;

  if privado.guardar_foto_da_ordem(p_id) then$a$,
$b$  if privado.guardar_foto_da_ordem(p_id) then$b$),
      ('privado.expurgar_midias_recusadas()'::regprocedure,
$a$  perform privado.soltar_fotos_guardadas_pelo_caso();
  return v_qtd;$a$,
$b$  return v_qtd;$b$),
      ('privado.verificar_saude()'::regprocedure,
$a$  -- Nova análise de foto esperando: a equipe sabe com 24 horas de espera, de novo no 5º dia e, passado o teto, uma vez por dia.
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

$a$,
$b$$b$),
      ('public.minhas_midias()'::regprocedure,
$a$where m.estado not in ('expurgada', 'removida')$a$,
$b$where m.estado <> 'expurgada'$b$),
      ('privado.midias_do_arquivo(uuid, jsonb)'::regprocedure,
$a$  -- A trocada ou removida não sai, nem a escondida que já deu lugar a outra: igual, haja ou não um caso sobre ela.
  select coalesce(jsonb_agg(z.m order by z.n) filter (where z.m ->> 'estado' <> 'removida'), '[]'::jsonb)
    from (select x.n, case when x.m ->> 'estado' <> 'ocultada' then x.m
           else x.m || jsonb_build_object('estado', case
             when exists (select 1 from privado.decisoes_da_denuncia(p_usuario) d where d.referencia = (x.m ->> 'id')::uuid and d.situacao = 'retirado') then 'recusada'
             when exists (select 1 from jsonb_array_elements(p_midias) with ordinality y (m, n)
                           where y.m -> 'estabelecimento_id' is not distinct from x.m -> 'estabelecimento_id'
                             and (y.m ->> 'estado' = 'aprovada' or (y.m ->> 'estado' = 'ocultada' and y.n < x.n))) then 'removida'
             else 'aprovada' end) end as m
    from jsonb_array_elements(p_midias) with ordinality x (m, n)) z$a$,
$b$  select coalesce(jsonb_agg(case when x.m ->> 'estado' <> 'ocultada' then x.m
           else x.m || jsonb_build_object('estado', case
             when exists (select 1 from privado.decisoes_da_denuncia(p_usuario) d where d.referencia = (x.m ->> 'id')::uuid and d.situacao = 'retirado') then 'recusada'
             when exists (select 1 from jsonb_array_elements(p_midias) with ordinality y (m, n)
                           where y.m -> 'estabelecimento_id' is not distinct from x.m -> 'estabelecimento_id'
                             and (y.m ->> 'estado' = 'aprovada' or (y.m ->> 'estado' = 'ocultada' and y.n < x.n))) then 'removida'
             else 'aprovada' end) end order by x.n), '[]'::jsonb)
    from jsonb_array_elements(p_midias) with ordinality x (m, n)$b$),
      ('public.pedir_nova_analise_midia(uuid)'::regprocedure,
$a$if v_m.estado in ('expurgada', 'removida')$a$,
$b$if v_m.estado = 'expurgada'$b$)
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
  'Se a foto ainda pode ser enviada ao provedor: 3 envios enquanto ele falha, mais 1 com pedido de nova análise, 4 no total. Único lugar destes números.';
comment on function privado.encerrar_foto_sem_analise(uuid) is
  'A foto em análise vira nao_publicada (nao_analisada) e sai da fila. Não confere envios: uso interno das funções de moderação.';

update privado.midia set expurgo_ate = greatest(recusa_expurgo_ate, privado.agora() + interval '24 hours')
 where estado = 'em_analise' and expurgo_ate is null and recusa_expurgo_ate is not null;

drop trigger midia_guarda_foto_de_caso on privado.midia;
drop function privado.guardar_foto_de_caso();
drop trigger usuario_devolve_prazo_da_foto on public.usuario;
drop function privado.devolver_prazo_na_exclusao(), privado.devolver_prazo_das_fotos_sem_conta(), privado.teto_da_nova_analise(),
  privado.trocar_foto_pendente(uuid), privado.soltar_fotos_guardadas_pelo_caso(), privado.pedir_expurgo_da_foto(uuid), privado.foto_presa_a_caso(uuid);
alter table privado.midia drop column guardada_pelo_caso, drop column recusa_expurgo_ate;
commit;
