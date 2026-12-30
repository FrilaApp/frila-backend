-- O turno só conta como realizado, e na taxa de comparecimento, depois que acaba.
begin;
select plan(9);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2026-10-20 12:00:00+00', true);

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, estado, termos_versao, termos_aceite_em) values
  ('10270000-0000-4000-8000-0000000000a1', 'contratante',  'Dono 1027', '+5561910270001', 'dono-1027@t.test', '1980-01-01', 'ativa', '2026-09-22', '2026-09-22 12:00:00+00'),
  ('10270000-0000-4000-8000-0000000000b1', 'profissional', 'Pro 1027',  '+5561910270002', 'pro-1027@t.test',  '1995-01-01', 'ativa', '2026-09-22', '2026-09-22 12:00:00+00');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto) values
  ('10270000-0000-4000-8000-0000000000e1', 'Casa 1027', '10270000000001', 'food_service', 'CLN 201 Bloco A',
   'POINT(-47.8822 -15.7942)'::extensions.geography);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values
  ('10270000-0000-4000-8000-0000000000a1', '10270000-0000-4000-8000-0000000000e1', 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) values
  ('10270000-0000-4000-8000-0000000000c1', '10270000-0000-4000-8000-0000000000b1',
   'POINT(-47.88 -15.79)'::extensions.geography);

-- Uma vaga com a posição da pessoa e o turno dela. Devolve o id da posição.
create function pg_temp.montar(p_inicio timestamptz, p_fim timestamptz, p_estado text, p_verificacao text,
                               p_falta boolean default false)
returns uuid language plpgsql as $$
declare v_vaga uuid; v_pos uuid;
begin
  insert into public.vaga (estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
                           valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                           exige_material_proprio, responsavel_local, modo, chave_cliente,
                           publicado_por, publicado_em)
  values ('10270000-0000-4000-8000-0000000000e1', (select id from public.funcao order by nome limit 1),
          p_inicio, p_fim, 'CLN 201', 'POINT(-47.8822 -15.7942)'::extensions.geography,
          12000, 1, true, false, false, 'Responsável', 'urgencia', gen_random_uuid(),
          '10270000-0000-4000-8000-0000000000a1', p_inicio - interval '2 days')
  returning id into v_vaga;
  insert into public.posicao (vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em, falta)
  values (v_vaga, p_estado::public.estado_posicao, '10270000-0000-4000-8000-0000000000c1',
          p_inicio - interval '1 day', p_inicio, p_fim, p_falta)
  returning id into v_pos;
  if not p_falta then
    insert into public.turno (posicao_id, checkin_em, checkin_tipo, checkin_distancia_m, verificacao, valor_acordado_centavos)
    values (v_pos, p_inicio,
            case p_verificacao when 'verificado' then 'geolocalizado' else 'manual' end::public.tipo_registro,
            case p_verificacao when 'verificado' then 50 end,
            p_verificacao::public.verificacao_turno, 12000);
  end if;
  return v_pos;
end $$;

create function pg_temp.guardado() returns text language sql as $$
  select turnos_realizados::text || '/' || coalesce(taxa_comparecimento::text, 'nula')
    from public.profissional where id = '10270000-0000-4000-8000-0000000000c1'
$$;

-- Partida: um turno cumprido e uma falta.
select pg_temp.montar('2026-10-10 18:00+00', '2026-10-10 23:00+00', 'cumprida', 'verificado');
select pg_temp.montar('2026-10-11 18:00+00', '2026-10-11 23:00+00', 'cancelada', null, true);
select is(pg_temp.guardado(), '1/0.500', 'partida: um turno cumprido e uma falta');

-- Um turno em andamento, com o check-in verificado.
select pg_temp.montar('2026-10-20 11:00+00', '2026-10-20 15:00+00', 'confirmada', 'verificado');
select is(pg_temp.guardado(), '1/0.500', 'no meio do turno, o check-in verificado ainda não conta');
select is(
  (select (r ->> 'turnos_realizados') || ' de ' || (r ->> 'turnos_considerados')
     from privado.reputacao_profissional('10270000-0000-4000-8000-0000000000c1') r),
  '1 de 2', 'e o que os outros leem diz o mesmo');

-- A rotina diária, rodando no meio do turno, chega ao mesmo número.
update public.profissional set turnos_realizados = 9 where id = '10270000-0000-4000-8000-0000000000c1';
select privado.reconciliar_comparecimento();
select is(pg_temp.guardado(), '1/0.500', 'a reconciliação diária também não conta o turno em andamento');

-- O turno acaba e o fechamento roda.
select set_config('frila.agora', '2026-10-20 15:05:00+00', true);
select is(pg_temp.guardado(), '1/0.500', 'acabado o turno, é o fechamento que o põe na conta');
select lives_ok('select privado.fechar_turnos_e_vagas()', 'o fechamento roda depois do fim');
select is(pg_temp.guardado(), '2/0.667', 'depois do fim, o turno conta');

-- Confirmação da casa depois do fim, com a posição ainda por fechar: conta na hora.
create temp table tardio as
  select pg_temp.montar('2026-10-19 08:00+00', '2026-10-19 12:00+00', 'confirmada', 'pendente') as posicao;
update public.turno set verificacao = 'verificado', checkin_confirmado_em = privado.agora()
 where posicao_id = (select posicao from tardio);
select is(pg_temp.guardado(), '3/0.750', 'turno já terminado conta assim que a casa confirma');

-- Posição que já não está confirmada conta como antes, mesmo antes da hora de fim.
select pg_temp.montar('2026-10-20 14:00+00', '2026-10-20 20:00+00', 'cancelada', 'verificado');
select privado.recalcular_comparecimento('10270000-0000-4000-8000-0000000000c1');
select is(pg_temp.guardado(), '4/0.800', 'presença de turno encerrado antes da hora continua contando');

select * from finish();
rollback;
