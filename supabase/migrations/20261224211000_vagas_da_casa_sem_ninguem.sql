-- A casa que ficou sem ninguém perde o endereço também nas vagas que outra pessoa publicou.
--
-- privado.limpar_contas_anonimizadas cuida das vagas publicadas por quem excluiu a conta. Esta função cuida das que outra
-- pessoa publicou, quando a casa não tem mais nenhum membro, com o mesmo critério: fica como está a vaga com presença
-- verificada (endereço e ponto) e a que tem turno em andamento (tudo). O ponto sai pelo gatilho de 20261224210000.
-- É um passo da retenção diária: as vagas que já existem são limpas na primeira rodada. Não há como voltar.

create function privado.limpar_vagas_de_casa_sem_ninguem(p_dias integer default 15)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  c_marca constant text := '[removido por exclusão de conta]';
  v_agora constant timestamptz := privado.agora();
  v_total integer;
begin
  if p_dias is null or p_dias < 1 then
    raise exception 'p_dias inválido: %', p_dias;
  end if;

  with casa as (
    select e.id
      from public.estabelecimento e
     where not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
       -- A casa sem a data (ou no banco sem a coluna) ficou vazia antes de a data existir: não há o que esperar.
       and coalesce((to_jsonb(e) ->> 'sem_membros_em')::timestamptz, '-infinity') <= v_agora - make_interval(days => p_dias)
  ), situacao as (
    select g.id,
           (g.estado = 'publicada' and g.inicio_em > v_agora)
           or exists (select 1 from public.posicao po join public.turno tu on tu.posicao_id = po.id
                       where po.vaga_id = g.id and po.estado <> 'cancelada'
                         and tu.checkout_em is null and po.fim_em + interval '7 days' >= v_agora) as em_uso,
           exists (select 1 from public.posicao po join public.turno tu on tu.posicao_id = po.id
                    where po.vaga_id = g.id and tu.verificacao = 'verificado') as verificada
      from public.vaga g
      join casa on casa.id = g.estabelecimento_id
      join public.usuario u on u.id = g.publicado_por
     where u.estado <> 'anonimizada'  -- as de quem excluiu a conta são de privado.limpar_contas_anonimizadas
  ), alvo as (
    select g.id, s.verificada
      from public.vaga g
      join situacao s on s.id = g.id
     where not s.em_uso
       and (g.responsavel_local not in (c_marca, 'Expurgado (LGPD)') or g.traje is not null or g.observacoes is not null
            or (not s.verificada and g.local not in (c_marca, 'Expurgado (LGPD)')))
     order by g.id
       for no key update of g
  )
  update public.vaga g
     set responsavel_local = case when g.responsavel_local = 'Expurgado (LGPD)' then g.responsavel_local else c_marca end,
         traje             = null,
         observacoes       = null,
         local             = case when a.verificada or g.local = 'Expurgado (LGPD)' then g.local else c_marca end
    from alvo a
   where g.id = a.id;
  get diagnostics v_total = row_count;
  return v_total;
end $$;
comment on function privado.limpar_vagas_de_casa_sem_ninguem(integer) is
  'Retenção (LGPD): na casa que está sem membros há p_dias (padrão 15) ou mais, tira endereço, ponto e texto livre das vagas publicadas por quem não excluiu a conta. Mantém o endereço da vaga com presença verificada e tudo da que tem turno em andamento. Devolve quantas mudou. Idempotente. Passo de privado.executar_retencao_diaria.';
revoke all on function privado.limpar_vagas_de_casa_sem_ninguem(integer) from public, anon, authenticated;
grant execute on function privado.limpar_vagas_de_casa_sem_ninguem(integer) to service_role;

do $passo$
declare
  c_antes constant text := '[''contas_anonimizadas_limpas'',       ''privado.limpar_contas_anonimizadas(15)''],';
  v_def text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, c_antes, ''))) <> length(c_antes) then
    raise exception 'executar_retencao_diaria mudou: confira onde entra o passo novo';
  end if;
  execute replace(v_def, c_antes, c_antes || E'\n    [''vagas_de_casa_sem_ninguem'',        ''privado.limpar_vagas_de_casa_sem_ninguem(15)''],');
end $passo$;
