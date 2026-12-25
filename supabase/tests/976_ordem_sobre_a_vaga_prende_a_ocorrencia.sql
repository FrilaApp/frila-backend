-- A ordem de autoridade sobre a VAGA segura a ocorrência (suporte/denúncia) de um turno ou de uma posição dessa vaga
-- (20261225120000). Sem a migração, a ocorrência não era presa pela ordem na vaga, e a cópia dela podia sair na rotina.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-20 12:00:00+00', true);
select plan(5);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97600000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

-- 1 dono, 9 equipe, 11 profissional; casa 21; vaga 31 (com turno) e vaga 32 (com posição sem turno); vaga 33 sem relação.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n in (11, 12) then 'profissional' else 'contratante' end::public.perfil_conta,
       'Pessoa Sintética ' || n, 's976-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 9, 11, 12]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(9));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 976', '97600000021', 'evento', 'Rua Sintética 21', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.8822 -15.7852)'), (pg_temp.id(112), pg_temp.id(12), 'POINT(-47.8822 -15.7852)');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
                         inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-10 21:00+00', '2027-01-11 02:00+00',
       'Rua Sintética ' || n, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Responsável ' || n, 'urgencia',
       gen_random_uuid(), pg_temp.id(1), '2027-01-07 12:00+00', 'encerrada'
  from unnest(array[31, 32, 33]) n;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(4031), pg_temp.id(31), '2027-01-10 21:00+00', '2027-01-11 02:00+00', 'cumprida', pg_temp.id(111), '2027-01-07 12:00+00'),
       (pg_temp.id(4032), pg_temp.id(32), '2027-01-10 21:00+00', '2027-01-11 02:00+00', 'cumprida', pg_temp.id(112), '2027-01-07 12:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao)
values (pg_temp.id(5031), pg_temp.id(4031), 15000, 'nao_verificado');
-- Ocorrência 61: suporte de um TURNO da vaga 31. Ocorrência 62: denúncia por POSIÇÃO da vaga 32 (sem turno).
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(61), 'denuncia', pg_temp.id(5031), pg_temp.id(21), pg_temp.id(11), 'assedio', 'Relato sintético 61', '2027-01-15 12:00+00');
insert into public.ocorrencia (id, tipo, posicao_id, estabelecimento_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(62), 'denuncia', pg_temp.id(4032), pg_temp.id(21), pg_temp.id(11), 'assedio', 'Relato sintético 62', '2027-01-15 12:00+00');

-- Uma ordem sobre cada vaga, pegando a peça 'ocorrencia'; e uma sobre a vaga 33, que não tem ocorrência.
create temp table ord as
select 31 as v, privado.operacao_marcar_ordem('vaga', pg_temp.id(31), 'Ofício sintético 31', null, pg_temp.id(9), array['ocorrencia']) as id
union all select 32, privado.operacao_marcar_ordem('vaga', pg_temp.id(32), 'Ofício sintético 32', null, pg_temp.id(9), array['ocorrencia'])
union all select 33, privado.operacao_marcar_ordem('vaga', pg_temp.id(33), 'Ofício sintético 33', null, pg_temp.id(9), array['ocorrencia']);

-- A prova: a ordem sobre a vaga do turno/posição prende a ocorrência.
select ok(privado.ordens_que_prendem('ocorrencia', pg_temp.id(61)) @> array[(select id from ord where v = 31)],
  'a ordem sobre a vaga do TURNO prende a ocorrência de suporte daquele turno');
select ok(privado.ordens_que_prendem('ocorrencia', pg_temp.id(62)) @> array[(select id from ord where v = 32)],
  'a ordem sobre a vaga da POSIÇÃO prende a ocorrência daquela posição');
-- A ordem de uma vaga sem relação com a ocorrência não a prende.
select ok(not (privado.ordens_que_prendem('ocorrencia', pg_temp.id(61)) @> array[(select id from ord where v = 33)]),
  'a ordem de outra vaga não prende a ocorrência');
select is((select array_agg(distinct x order by x) from unnest(privado.ordens_que_prendem('ocorrencia', pg_temp.id(61))) x),
          (select array_agg(id order by id) from ord where v = 31),
  'a ocorrência do turno é presa só pela ordem da sua vaga, nenhuma outra');

-- Ordem encerrada (ou vencida) não prende: encerrada a ordem da vaga 31, a ocorrência 61 deixa de ser presa.
select privado.operacao_encerrar_ordem((select id from ord where v = 31), pg_temp.id(9));
select is(privado.ordens_que_prendem('ocorrencia', pg_temp.id(61)), '{}'::uuid[], 'ordem encerrada da vaga não prende a ocorrência');

select * from finish();
rollback;
