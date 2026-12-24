-- As contas de revisão da loja passam a ter também um turno já terminado, com a presença e a saída registradas, pronto para os dois
-- lados avaliarem. É só dado dessas contas: nenhuma regra muda.
--
-- O turno é sempre o mesmo (ids de000000-…-22 e -32): cada renovação o põe de volta no lugar, 8 dias atrás ou no dia livre
-- anterior mais perto na agenda do profissional de revisão. Oito dias porque fechar_turnos_e_vagas avisa da avaliação os turnos que
-- terminaram nos últimos 7: assim ninguém é avisado de nada. As duas avaliações dadas NELE saem a cada renovação, com a soma na reputação desfeita, para a próxima
-- revisão poder avaliar de novo. As avaliações de outros turnos ficam.
-- Vale a partir da próxima renovação: aplicar esta migração não cria nada.

create function privado.renovar_turno_terminado_da_demonstracao(p_agora timestamptz, p_contratante uuid, p_profissional uuid, p_estabelecimento uuid, p_funcao uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  c_vaga    constant uuid := 'de000000-0000-4000-8000-000000000022'::uuid;
  c_posicao constant uuid := 'de000000-0000-4000-8000-000000000032'::uuid;
  c_duracao constant interval := interval '6 hours';
  v_inicio  timestamptz;
begin
  -- Só as contas de revisão.
  if p_profissional is null
     or not exists (select 1 from public.usuario u where u.id = p_contratante and u.demonstracao)
     or not exists (select 1 from public.usuario u join public.profissional r on r.usuario_id = u.id where r.id = p_profissional and u.demonstracao) then
    return;
  end if;

  -- O profissional não pode ter dois turnos na mesma hora: vale o dia livre mais perto, de 8 dias atrás para trás.
  select p_agora - make_interval(days => d) into v_inicio
    from generate_series(8, 67) d
   where not exists (select 1 from public.posicao p
                      where p.profissional_id = p_profissional and p.id <> c_posicao and p.estado in ('confirmada', 'cumprida')
                        and tstzrange(p.inicio_em, p.fim_em) operator(pg_catalog.&&) tstzrange(p_agora - make_interval(days => d), p_agora - make_interval(days => d) + c_duracao))
   order by d limit 1;
  if v_inicio is null then
    return;
  end if;

  perform set_config('privado.retencao', 'on', true);
  with saem as (
    delete from public.avaliacao a using public.turno t
     where t.id = a.turno_id and t.posicao_id = c_posicao
    returning a.alvo_tipo, a.alvo_id, a.resposta
  ), prof as (
    update public.profissional r
       set aval_total = r.aval_total - 1, aval_positivas = r.aval_positivas - s.resposta::int
      from saem s where s.alvo_tipo = 'profissional' and s.alvo_id = r.id
  )
  update public.estabelecimento e
     set aval_total = e.aval_total - 1, aval_positivas = e.aval_positivas - s.resposta::int
    from saem s where s.alvo_tipo = 'estabelecimento' and s.alvo_id = e.id;
  delete from public.ocorrencia o
   where o.posicao_id = c_posicao or o.turno_id in (select t.id from public.turno t where t.posicao_id = c_posicao);
  perform set_config('privado.retencao', 'off', true);

  insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, regiao_administrativa, ponto, valor_centavos, posicoes,
                           inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, estado, chave_cliente, publicado_por, publicado_em)
  values (c_vaga, p_estabelecimento, p_funcao, v_inicio, v_inicio + c_duracao, 'CLS 405, Asa Sul', 'Plano Piloto', 'POINT(-47.8880 -15.8020)'::extensions.geography,
          18000, 1, true, true, false, 'Gerente da Revisão', 'urgencia', 'encerrada', c_vaga, p_contratante, v_inicio - interval '2 days')
  on conflict (id) do update
    set inicio_em = excluded.inicio_em, fim_em = excluded.fim_em, estado = 'encerrada', publicado_por = excluded.publicado_por, publicado_em = excluded.publicado_em;

  insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, falta, inicio_em, fim_em)
  values (c_posicao, c_vaga, 'cumprida', p_profissional, v_inicio - interval '1 day', false, v_inicio, v_inicio + c_duracao)
  on conflict (id) do update
    set estado = 'cumprida', profissional_id = excluded.profissional_id, confirmado_em = excluded.confirmado_em, falta = false,
        inicio_em = excluded.inicio_em, fim_em = excluded.fim_em;

  insert into public.turno (posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_recebido_em, checkin_tipo, checkin_distancia_m,
                            checkout_em, checkout_recebido_em, checkout_distancia_m)
  values (c_posicao, 18000, 'verificado', v_inicio - interval '10 minutes', v_inicio - interval '10 minutes', 'geolocalizado', 30,
          v_inicio + c_duracao, v_inicio + c_duracao, 30)
  on conflict (posicao_id) do update
    set valor_acordado_centavos = 18000, verificacao = 'verificado', a_caminho_em = null, checkin_confirmado_em = null,
        checkin_em = excluded.checkin_em, checkin_recebido_em = excluded.checkin_recebido_em, checkin_tipo = excluded.checkin_tipo,
        checkin_distancia_m = excluded.checkin_distancia_m, checkout_em = excluded.checkout_em, checkout_recebido_em = excluded.checkout_recebido_em,
        checkout_distancia_m = excluded.checkout_distancia_m;
end $$;
comment on function privado.renovar_turno_terminado_da_demonstracao(timestamptz, uuid, uuid, uuid, uuid) is
  'Põe de volta o turno já terminado das contas de revisão da loja, sem avaliação, para os dois lados poderem avaliar. Só a renovar_dados_demonstracao chama.';
revoke all on function privado.renovar_turno_terminado_da_demonstracao(timestamptz, uuid, uuid, uuid, uuid) from public, anon, authenticated, service_role;

do $passo$
declare
  c_antes constant text := E'  -- 9. Recalcula histórico de comparecimento do profissional de revisão\n';
  v_def text := pg_get_functiondef('privado.renovar_dados_demonstracao(timestamptz)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'renovar_dados_demonstracao mudou: confira onde entra o turno terminado';
  end if;
  execute replace(v_def, c_antes, E'  -- 8b. Um turno já terminado, para a avaliação\n'
    || E'  perform privado.renovar_turno_terminado_da_demonstracao(v_agora, v_contratante_uid, v_prof_id, v_estabelecimento_id, v_funcao_garcom);\n\n' || c_antes);
end $passo$;
