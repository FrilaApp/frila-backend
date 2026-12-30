-- Volta de 20261225180000 (uma pessoa decide a foto).
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-pessoa-decide-a-foto.sql
--
-- RECUSA se há pedido ou decisão registrados, ou foto na fila da pessoa: o registro de 5 anos se perderia, e a foto ficaria
-- esperando quem a função antiga não chama. Decida e guarde o registro antes.
begin;
set local lock_timeout = '2s';
lock table privado.midia, privado.revisao_de_foto in share row exclusive mode;
-- O que se confere antes de apagar fica travado até o fim: o que confirma no meio é visto, ou espera a volta.
lock table privado.revisao_de_foto, pgmq.q_foto_pessoa in access exclusive mode;

do $guarda$
begin
  if exists (select 1 from privado.revisao_de_foto) then
    raise exception 'voltar_pessoa_decide_a_foto: há pedido ou decisão registrados';
  end if;
  if exists (select 1 from pgmq.q_foto_pessoa) then
    raise exception 'voltar_pessoa_decide_a_foto: há foto na fila da pessoa';
  end if;
end $guarda$;

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select * from (values
      ('privado.executar_retencao_diaria()'::regprocedure,
$a$'privado.apagar_decisoes_da_foto_vencidas(1000)'],
    ['revisoes_de_foto_vencidas',        'privado.apagar_revisoes_de_foto_vencidas(1000)']$a$,
$b$'privado.apagar_decisoes_da_foto_vencidas(1000)']$b$),
      ('privado.encerrar_fotos_presas(uuid[])'::regprocedure,
$a$  -- A foto que espera uma pessoa não é desta lista: fica como está, sem desfazer o resto.
  perform privado.encerrar_foto_sem_analise(i.id) from (select distinct unnest(p_ids) as id) i where not privado.foto_e_da_pessoa(i.id);
  return (select count(distinct x) from unnest(p_ids) x where not privado.foto_e_da_pessoa(x));$a$,
$b$  perform privado.encerrar_foto_sem_analise(i.id) from (select distinct unnest(p_ids) as id) i;
  return (select count(distinct x) from unnest(p_ids) x);$b$),
      ('privado.encerrar_fotos_presas(uuid[])'::regprocedure,
$a$from privado.conferir_fotos_presas(p_ids) f where f.situacao <> 'encerrar' and not privado.foto_e_da_pessoa(f.midia_id);$a$,
$b$from privado.conferir_fotos_presas(p_ids) f where f.situacao <> 'encerrar';$b$),
      ('privado.resolver_link_leitura_midia(uuid, text)'::regprocedure,
$a$  -- O link de quem da equipe está decidindo a foto serve o arquivo enviado, e não a miniatura.
  if v_equipe then
    return privado.caminho_para_a_equipe(p_midia_id, v_leitor);
  end if;

  select m.* into v_m from privado.midia m where m.id = p_midia_id;
$a$,
$b$  select m.* into v_m from privado.midia m where m.id = p_midia_id;
$b$),
      ('privado.resolver_link_leitura_midia(uuid, text)'::regprocedure,
$a$returning l.leitor_id, l.equipe into v_leitor, v_equipe;$a$,
$b$returning l.leitor_id into v_leitor;$b$),
      ('privado.resolver_link_leitura_midia(uuid, text)'::regprocedure,
$a$  v_prof     uuid;
  v_equipe   boolean;
begin$a$,
$b$  v_prof     uuid;
begin$b$),
      ('privado.disparar_moderar_midia()'::regprocedure,
$a$  v_parada boolean;
begin
  -- A fila da pessoa não usa o provedor: a função é chamada mesmo com a moderação parada.
  if exists (select 1 from pgmq.q_foto_pessoa q where q.vt <= clock_timestamp()) then
    return privado.chamar_moderar_midia(jsonb_build_object('origem', 'pessoa'), 5000);
  end if;

$a$,
$b$  v_parada boolean;
begin
$b$),
      ('public.confirmar_upload_midia(uuid)'::regprocedure,
$a$  -- A conta marcada manda a próxima foto direto para uma pessoa, sem a conferência automática.
  if not privado.levar_foto_para_pessoa(v_m.id) then
    perform pgmq.send('moderacao_midia',jsonb_build_object('midia_id',v_m.id));
  end if;$a$,
$b$  perform pgmq.send('moderacao_midia',jsonb_build_object('midia_id',v_m.id));$b$)
    ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

drop trigger midia_anota_hora on privado.midia;
drop trigger midia_encerra_revisao on privado.midia;
drop trigger midia_da_pessoa on privado.midia;
drop trigger midia_apaga_de_novo on privado.midia;
drop trigger usuario_encerra_pedidos_de_foto on public.usuario;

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
revoke all on function privado.devolver_prazo_das_fotos_sem_conta(), privado.devolver_prazo_na_exclusao() from public, anon, authenticated, service_role;
comment on column privado.midia.recusa_expurgo_ate is
  'Só com nova análise pedida: o prazo que a recusa tinha. Volta a valer se a conta for excluída antes de a análise sair.';

drop function privado.anotar_hora_da_foto(), privado.exigir_equipe_da_foto(uuid, uuid, uuid), privado.fotos_para_pessoa(), privado.operacao_registrar_pedido_de_foto(uuid, timestamptz, uuid, uuid), privado.operacao_registrar_resposta_de_foto(uuid, timestamptz, uuid), privado.levar_foto_para_pessoa(uuid), privado.operacao_abrir_foto(uuid, uuid), privado.caminho_para_a_equipe(uuid, uuid), privado.conferir_nota_da_foto(text, uuid), privado.operacao_decidir_foto(uuid, text, text, text, uuid), privado.publicar_foto_decidida(uuid), privado.encerrar_revisao_da_foto(), privado.apagar_revisoes_de_foto_vencidas(integer), privado.travar_conta_da_foto(uuid, uuid), privado.exigir_conta_da_foto(uuid), privado.foto_e_da_pessoa(uuid), privado.foto_tem_conta(uuid), privado.deixar_foto_com_a_pessoa(), privado.recusar_foto_da_pessoa(uuid, text, text), privado.apagar_a_foto_de_novo(), privado.encerrar_pedidos_de_foto_sem_conta();
drop table privado.revisao_de_foto_abertura, privado.revisao_de_foto;
alter table privado.midia_link_leitura drop column equipe;
alter table privado.midia drop column recusada_em, drop column arquivo_apagado_em;
select pgmq.drop_queue('foto_pessoa');
commit;
