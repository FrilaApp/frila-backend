-- 975_endereco_de_turno_cancelado_antes.sql
--
-- Depois da exclusão da conta, o endereço e o ponto ficam só na vaga cujo turno aconteceu (20261224248000).
-- Vagas de 20/12/2026, 21:00 às 02:00, todas com a presença verificada da 11; a 36 tem também a 12.
--   31  turno cumprido      32  cancelado antes de começar      33  cancelado depois de começar      34  cancelado na hora exata do início
--   35  cancelado, sem o registro de quando      36  uma pessoa cancelada antes, a outra cumpriu
--   40 + n: as mesmas seis na casa 22, vazia há mais de 15 dias, publicadas pela conta 2, que segue ativa.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-26 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-975';
select plan(13);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97500000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c975-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 3, 11, 12]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa 975 ' || n, '975000000001' || n, 'food_service', 'Rua Sintética 975', 'POINT(-47.52 -15.67)', 'Planaltina' from unnest(array[21, 22]) n;
update public.estabelecimento set sem_membros_em = '2027-01-01 12:00+00' where id = pg_temp.id(22);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(3), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.65 -15.62)' from unnest(array[11, 12]) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(c + n), pg_temp.id(case c when 30 then 21 else 22 end), (select id from public.funcao where nome = 'garçom'), d.ini, d.ini + interval '5 hours',
       'Rua Sintética 975', 'POINT(-47.52 -15.67)', 'Planaltina', 15000, 2, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(),
       pg_temp.id(case c when 30 then 1 else 2 end), d.ini - interval '3 days', 'encerrada'
  from unnest(array[30, 40]) c, generate_series(1, 6) n, lateral (select '2026-12-20 21:00+00'::timestamptz + (c + n - 31) * interval '-1 day' as ini) d;
-- 1000 + vaga: o lugar da 11. 2000 + vaga: o da 12, só na 36 e na 46.
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(1000 + c + n), g.id, g.inicio_em, g.fim_em, case when n = 1 then 'cumprida' else 'cancelada' end::public.estado_posicao, pg_temp.id(111), g.publicado_em
  from unnest(array[30, 40]) c, generate_series(1, 6) n join public.vaga g on true where g.id = pg_temp.id(c + n)
union all
select pg_temp.id(2000 + c + 6), g.id, g.inicio_em, g.fim_em, 'cumprida', pg_temp.id(112), g.publicado_em
  from unnest(array[30, 40]) c join public.vaga g on g.id = pg_temp.id(c + 6);
insert into public.turno (posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m)
select p.id, 15000, 'verificado', p.inicio_em - interval '20 minutes', 'geolocalizado', 20 from public.posicao p where p.profissional_id in (pg_temp.id(111), pg_temp.id(112));
insert into public.ocorrencia (tipo, posicao_id, usuario_id, autor_id, motivo, criada_em)
select 'cancelamento', p.id, pg_temp.id(11), pg_temp.id(11), 'Motivo sintético', p.inicio_em + x.quando
  from unnest(array[30, 40]) c, (values (2, interval '-10 minutes'), (3, interval '30 minutes'), (4, interval '0'), (6, interval '-10 minutes')) x(n, quando), public.posicao p
 where p.id = pg_temp.id(1000 + c + x.n);
-- A 1 já excluiu a conta há mais de 15 dias.
update public.usuario set estado = 'anonimizada', anonimizado_em = '2027-01-01 12:00+00', email = 'removido-975@frila.test' where id = pg_temp.id(1);

create function pg_temp.fica(n int) returns text language sql as
  $$ select case when g.local = 'Rua Sintética 975' then 'endereço' else 'sem endereço' end || ' ' ||
            case when g.ponto operator(extensions.=) privado.ponto_expurgado() then 'sem ponto' else 'ponto' end from public.vaga g where g.id = pg_temp.id(n) $$;
create temp table antes as
select g.id, to_jsonb(g) - array['local', 'ponto', 'ponto_publico', 'responsavel_local'] as vaga, (select count(*) from public.ocorrencia o join public.posicao p on p.id = o.posicao_id where p.vaga_id = g.id) as cancelamentos,
       (select jsonb_agg(to_jsonb(t) order by t.id) from public.turno t join public.posicao p on p.id = t.posicao_id where p.vaga_id = g.id) as turnos
  from public.vaga g where g.estabelecimento_id in (pg_temp.id(21), pg_temp.id(22));

select ok(privado.limpar_contas_anonimizadas(15) >= 1, 'A0 a rotina passa pela conta excluída');
select ok(privado.limpar_vagas_de_casa_sem_ninguem(15) = 6, 'B0 e pelas seis vagas da casa sem ninguém');
select is(array[pg_temp.fica(30 + n), pg_temp.fica(40 + n)], array[r, r], 'C' || n || ' ' || d || ', nas duas rotinas')
  from (values (1, 'endereço ponto', 'o turno cumprido mantém o endereço e o ponto'),
               (2, 'sem endereço sem ponto', 'o cancelado antes de começar perde os dois, mesmo com a presença verificada'),
               (3, 'endereço ponto', 'o cancelado depois de começar mantém os dois'),
               (4, 'endereço ponto', 'o cancelado na hora do início também'),
               (5, 'endereço ponto', 'sem saber quando foi cancelado, ficam os dois'),
               (6, 'endereço ponto', 'se outra pessoa cumpriu o turno da mesma vaga, ficam os dois')) x(n, r, d) order by n;
select is((select count(*)::int from antes a join public.vaga g on g.id = a.id where to_jsonb(g) - array['local', 'ponto', 'ponto_publico', 'responsavel_local'] is distinct from a.vaga), 0,
  'D1 valor, horários e o resto das vagas não mudam');
select is((select count(*)::int from antes a where a.cancelamentos <> (select count(*) from public.ocorrencia o join public.posicao p on p.id = o.posicao_id where p.vaga_id = a.id)
              or a.turnos is distinct from (select jsonb_agg(to_jsonb(t) order by t.id) from public.turno t join public.posicao p on p.id = t.posicao_id where p.vaga_id = a.id)), 0,
  'D2 nem os turnos e os cancelamentos');
select is(privado.limpar_contas_anonimizadas(15) + privado.limpar_vagas_de_casa_sem_ninguem(15), 0, 'D3 rodar de novo não muda nada');
select is((select array_agg(g.ponto_publico operator(extensions.=) 'POINT(-47.52 -15.67)'::extensions.geography order by g.id) from public.vaga g where g.id in (pg_temp.id(31), pg_temp.id(32), pg_temp.id(42))),
  array[true, false, false], 'D4 o ponto público também deixa de ser o do lugar, só nas que perdem o endereço');
select ok(not has_function_privilege('authenticated', 'privado.turno_cancelado_antes_do_inicio(uuid)', 'execute') and not has_function_privilege('anon', 'privado.turno_cancelado_antes_do_inicio(uuid)', 'execute'),
  'E1 a função é só do servidor');
select * from finish();
rollback;
