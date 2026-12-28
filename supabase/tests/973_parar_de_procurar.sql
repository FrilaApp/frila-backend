-- 973_parar_de_procurar.sql
--
-- A casa para de procurar gente: fecham só os lugares vazios, e nenhum lugar reabre depois (20261224246000).
-- Turnos das 21:00 às 02:00, casa 21, contas 1 e 2.
--   31  uma confirmada (11) e um lugar vazio, com uma chamada aberta à 19      32  só um lugar vazio
--   33  seleção: uma escolhida (13) e uma candidatura pendente (18)            34  a 14 exclui a conta depois
--   35  a 15 é suspensa depois      36  a 16 não vem, e a casa marca o atraso      37  um lugar reaberto por atraso, aceito pela 17
--   38  um lugar reaberto por atraso, sem ninguém      39  já cancelada      41  vaga direta, com a 28 chamada
--   42  três lugares: a 12 já presente, a 19 que ainda não chegou e um vazio
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-973';
select plan(56);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97300000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c973-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 3, 11, 12, 13, 14, 15, 16, 17, 18, 19, 27, 28]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 973', '97300000000121', 'food_service', 'Rua Sintética 973', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15, 16, 17, 18, 19, 27, 28]) n;
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(100 + n), f.id from public.funcao f, unnest(array[12, 17]) n where f.nome = 'garçom';
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-11 21:00+00', '2027-01-12 02:00+00', 'Rua Sintética 973', 'POINT(-47.8822 -15.7942)', 'Plano Piloto',
       15000, case when n in (31, 33) then 2 else 1 end, true, false, false, 'Pessoa Sintética', case n when 33 then 'selecao' else 'urgencia' end::public.modo_preenchimento, gen_random_uuid(), pg_temp.id(1),
       '2027-01-07 21:00+00', case when n in (31, 32, 33) then 'publicada' when n = 39 then 'cancelada' else 'preenchida' end::public.estado_vaga from generate_series(31, 39) n;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(4000 + v), pg_temp.id(v), '2027-01-11 21:00+00', '2027-01-12 02:00+00', 'confirmada', pg_temp.id(100 + p), '2027-01-08 21:00+00'
  from (values (31, 11), (33, 13), (34, 14), (35, 15), (36, 16), (37, 27), (38, 28)) x(v, p);
insert into public.posicao (id, vaga_id, inicio_em, fim_em) select pg_temp.id(4100 + v), pg_temp.id(v), '2027-01-11 21:00+00', '2027-01-12 02:00+00' from unnest(array[31, 32, 33]) v;
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(5000 + v), pg_temp.id(4000 + v), 15000 from unnest(array[31, 33, 34, 35, 36, 37, 38]) v;
insert into public.candidatura (id, posicao_id, profissional_id, estado) values (pg_temp.id(6018), pg_temp.id(4133), pg_temp.id(118), 'pendente');
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, criada_em, chave, estado)
values (pg_temp.id(7019), pg_temp.id(31), pg_temp.id(119), pg_temp.id(21), pg_temp.id(1), '2027-01-11 20:00+00', '2027-01-11 11:00+00', gen_random_uuid(), 'aberta');
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    r := sqlerrm::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;
create function pg_temp.parar(conta int, v int) returns text language sql as
  $$ select coalesce((r ->> 'code') || ' ' || coalesce(r ->> 'details', '-'), 'ok ' || (r ->> 'estado')) from pg_temp.como(conta, format('select public.parar_de_procurar(%L)', pg_temp.id(v))) r $$;
create function pg_temp.estado(v int) returns text language sql as
  $$ select g.estado || ': ' || (select string_agg(p.estado::text, ' ' order by p.estado) from public.posicao p where p.vaga_id = g.id) from public.vaga g where g.id = pg_temp.id(v) $$;
create function pg_temp.avisos(n int, t text) returns int language sql as $$ select count(*)::int from public.notificacao where usuario_id = pg_temp.id(n) and tipo::text = t $$;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, origem)
select pg_temp.id(41), estabelecimento_id, funcao_id, '2027-01-13 21:00+00', '2027-01-14 02:00+00', local, ponto, regiao_administrativa, valor_centavos, 1, true, false, false,
       responsavel_local, 'urgencia', gen_random_uuid(), publicado_por, publicado_em, 'chamada_direta' from public.vaga where id = pg_temp.id(32);
insert into public.posicao (id, vaga_id, inicio_em, fim_em) values (pg_temp.id(4141), pg_temp.id(41), '2027-01-13 21:00+00', '2027-01-14 02:00+00');
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, criada_em, chave, estado)
values (pg_temp.id(7041), pg_temp.id(41), pg_temp.id(128), pg_temp.id(21), pg_temp.id(1), '2027-01-11 20:00+00', '2027-01-11 11:00+00', gen_random_uuid(), 'aberta');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(42), estabelecimento_id, funcao_id, '2027-01-11 12:30+00', '2027-01-11 17:30+00', local, ponto, regiao_administrativa, valor_centavos, 3, true, false, false,
       responsavel_local, 'urgencia', gen_random_uuid(), publicado_por, publicado_em from public.vaga where id = pg_temp.id(32);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(x.p), pg_temp.id(42), '2027-01-11 12:30+00', '2027-01-11 17:30+00', x.e::public.estado_posicao, pg_temp.id(x.quem), case when x.quem is not null then '2027-01-08 21:00+00'::timestamptz end
  from (values (4212, 'confirmada', 112), (4217, 'confirmada', 119), (4242, 'aberta', null)) x(p, e, quem);
insert into public.turno (id, posicao_id, valor_acordado_centavos, checkin_em, checkin_tipo, checkin_confirmado_em, verificacao)
values (pg_temp.id(5212), pg_temp.id(4212), 15000, '2027-01-11 12:05+00', 'manual', '2027-01-11 12:06+00', 'verificado'), (pg_temp.id(5217), pg_temp.id(4217), 15000, null, null, null, default);
create function pg_temp.no_painel(v int) returns jsonb language sql as
  $$ select x -> 'busca_encerrada_em' from jsonb_array_elements(pg_temp.como(1, format('select public.painel_estabelecimento(%L, %L, %L)', pg_temp.id(21), '2027-01-11 00:00+00', '2027-01-15 00:00+00')) -> 'vagas') x
      where x -> 'vaga' ->> 'id' = pg_temp.id(v)::text $$;
create function pg_temp.em_oferta(v int) returns int language sql as
  $$ select (x ->> 'posicoes_abertas')::int from jsonb_array_elements(pg_temp.como(1, format('select public.painel_estabelecimento(%L, %L, %L)', pg_temp.id(21), '2027-01-11 00:00+00', '2027-01-15 00:00+00')) -> 'vagas') x
      where x -> 'vaga' ->> 'id' = pg_temp.id(v)::text $$;
create function pg_temp.na_lista() returns int language sql as
  $$ select count(*)::int from jsonb_array_elements(pg_temp.como(12, 'select public.vagas_abertas()')) x where x ->> 'id' in (pg_temp.id(31)::text, pg_temp.id(32)::text) $$;
create temp table filas as select count(*) as n from pgmq.q_despacho;

-- ── A. Antes do início ─────────────────────────────────────────────────────────
select is(pg_temp.no_painel(31) || to_jsonb(pg_temp.na_lista()), '[null, 2]'::jsonb, 'A0 antes, o painel não traz a hora, e as duas vagas estão na lista de abertas');
select is(pg_temp.em_oferta(31) || ' ' || pg_temp.em_oferta(34), '1 0', 'A0b o painel conta o lugar em oferta da 31, e nenhum na 34, completa');
select is(pg_temp.parar(1, 31), 'ok preenchida', 'A1 com alguém confirmado, a vaga fica preenchida');
select is(pg_temp.estado(31), 'preenchida: confirmada cancelada', 'A2 sai só o lugar vazio');
select is((select estado from public.chamada where id = pg_temp.id(7019)) || pg_temp.avisos(19, 'chamada_cancelada'), 'encerrada1', 'A3 a chamada aberta se encerra, com aviso');
select is(pg_temp.avisos(11, 'cancelamento'), 0, 'A4 quem já aceitou não é avisado de nada');
select is(pg_temp.parar(1, 32), 'ok encerrada', 'A5 sem ninguém, a vaga se encerra');
select is(pg_temp.parar(1, 33), 'ok preenchida', 'A6 a seleção com uma escolhida fica preenchida');
select is((select estado::text from public.candidatura where id = pg_temp.id(6018)) || pg_temp.avisos(18, 'selecao_encerrada'), 'expirada1', 'A7 a candidatura pendente expira, com aviso');
select is((select restantes || ' ' || motivo from privado.republicacao_da_selecao(pg_temp.id(33))), '0 sem_posicoes_restantes', 'A8 e não oferece republicar');
select is(pg_temp.como(12, format('select public.candidatar(%L)', pg_temp.id(31))) ->> 'code', 'posicao_ja_preenchida', 'A9 ninguém mais entra na vaga preenchida');
select is(pg_temp.como(12, format('select public.candidatar(%L)', pg_temp.id(32))) ->> 'code', 'vaga_encerrada', 'A10 nem na encerrada');
select is(pg_temp.na_lista(), 0, 'A11 as duas saem na hora da lista de abertas');
select is(pg_temp.em_oferta(31), 0, 'A11b e o painel não conta mais lugar em oferta na 31');
select is(pg_temp.no_painel(31), to_jsonb('2027-01-11 12:00+00'::timestamptz), 'A12 o painel traz a hora em que a casa parou');
select is(pg_temp.parar(1, 41) || ' ' || pg_temp.avisos(28, 'chamada_cancelada'), 'ok encerrada 1', 'A13 na vaga direta, a chamada se encerra, com aviso, e a vaga acaba');
select is(pg_temp.estado(41) || ' ' || (select estado from public.chamada where id = pg_temp.id(7041)), 'encerrada: cancelada encerrada', 'A14 sem lugar aberto nem chamada de pé');

-- ── B. Repetir, e quem pode ────────────────────────────────────────────────────
create temp table quando as select busca_encerrada_em as em from public.vaga where id = pg_temp.id(31);
select pg_temp.agora('2027-01-11 12:10:00');
select is(pg_temp.parar(1, 31) || ', ' || pg_temp.parar(2, 31) || ', ' || pg_temp.parar(1, 32), 'ok preenchida, ok preenchida, ok encerrada', 'B1 repetir responde igual, para qualquer pessoa da casa');
select is((select busca_encerrada_em from public.vaga where id = pg_temp.id(31)), (select em from quando), 'B2 com a hora da primeira vez');
select is(pg_temp.avisos(19, 'chamada_cancelada') + pg_temp.avisos(18, 'selecao_encerrada'), 2, 'B3 e sem avisar de novo');
select is(pg_temp.parar(1, 39), 'vaga_encerrada -', 'B4 a vaga cancelada já acabou');
select is(pg_temp.parar(3, 31), 'nao_encontrado -', 'B5 quem é de outra casa não a encontra');
select is(pg_temp.parar(1, 99), 'nao_encontrado -', 'B6 nem a vaga que não existe');
select is(pg_temp.parar(11, 31), 'perfil_incompativel -', 'B7 o profissional não usa esta operação');
select is(pg_temp.como(1, 'select public.parar_de_procurar(null)') ->> 'code', 'campo_obrigatorio', 'B8 a vaga é obrigatória');
select ok(not has_function_privilege('anon', 'public.parar_de_procurar(uuid)', 'execute') and has_function_privilege('authenticated', 'public.parar_de_procurar(uuid)', 'execute'), 'B9 só com a conta conectada');

-- ── C. Nenhum lugar reabre ─────────────────────────────────────────────────────
select is(pg_temp.como(11, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(4031), 'Motivo sintético')) ->> 'nova_posicao_id', null, 'C1 a pessoa da 31 desiste, e o lugar não reabre');
select is(pg_temp.estado(31), 'encerrada: cancelada cancelada', 'C2 sem mais ninguém, a vaga se encerra');
select is(pg_temp.avisos(1, 'cancelamento'), 1, 'C3 e a casa é avisada da saída');
select is(pg_temp.parar(1, 34) || ', ' || pg_temp.parar(1, 35) || ', ' || pg_temp.parar(1, 36), 'ok preenchida, ok preenchida, ok preenchida', 'C4 dá para parar de procurar com a vaga já completa');
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(14)), 'C5 a da 34 exclui a conta');
-- O operador das ações abaixo é da lista da equipe (20261225230000).
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3)) on conflict do nothing;
select lives_ok(format('select privado.operacao_suspender_conta(%L, %L, %L)', pg_temp.id(15), 'Motivo sintético', pg_temp.id(3)), 'C6 a da 35 é suspensa');
select is(pg_temp.estado(34) || ', ' || pg_temp.estado(35), 'encerrada: cancelada, encerrada: cancelada', 'C7 nos dois casos o lugar não reabre e a vaga se encerra');
select is(pg_temp.como(1, format('select public.cancelar_vaga(%L, %L)', pg_temp.id(42), 'Motivo sintético')) - 'message' - 'hint', '{"code": "posicao_nao_cancelavel", "details": "presenca_confirmada"}'::jsonb, 'C8 com alguém presente, a vaga 42 inteira não se cancela');
select is(pg_temp.parar(1, 42), 'ok preenchida', 'C9 mas a casa para de procurar');
select is(pg_temp.como(1, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(4217), 'Motivo sintético')) - 'posicao_id' - 'estado', '{"falta": false, "reaberta": false, "nova_posicao_id": null}'::jsonb, 'C10 e depois cancela quem não chegou: sem falta e sem reabrir');
select is(pg_temp.estado(42), 'preenchida: confirmada cancelada cancelada', 'C11 fica só quem está presente');
select is(pg_temp.avisos(19, 'cancelamento') || ' ' || pg_temp.avisos(12, 'cancelamento'), '1 0', 'C12 e só quem saiu é avisado');
select is((select count(*) from pgmq.q_despacho), (select n from filas), 'C13 e nenhum despacho saiu até aqui');

-- ── D. Depois do início ────────────────────────────────────────────────────────
select pg_temp.agora('2027-01-11 21:15:00');
select is(pg_temp.como(1, format('select public.reabrir_por_atraso(%L)', pg_temp.id(4036))) - 'posicao_id', '{"falta": true, "reaberta": false, "nova_posicao_id": null}'::jsonb, 'D1 a casa marca o atraso da 36: a falta vale, e o lugar não reabre');
select is(pg_temp.estado(36), 'preenchida: cancelada', 'D2 nenhum lugar novo');
select is((select count(*)::int from unnest(array[4037, 4038]) p where (pg_temp.como(1, format('select public.reabrir_por_atraso(%L)', pg_temp.id(p))) ->> 'reaberta')::boolean), 2, 'D3 sem parar de procurar, o atraso reabre, como antes');
-- A 37 ganha um lugar comum que ninguém pegou: depois do início ele não está mais em oferta.
insert into public.posicao (id, vaga_id, inicio_em, fim_em) values (pg_temp.id(4237), pg_temp.id(37), '2027-01-11 21:00+00', '2027-01-12 02:00+00');
select is(pg_temp.em_oferta(37), 1, 'D3b depois do início, só o lugar reaberto da 37 está em oferta, e não o comum vazio');
select is(pg_temp.como(17, format('select public.candidatar(%L)', pg_temp.id(37))) ->> 'estado', 'confirmada', 'D4 alguém aceita o lugar reaberto da 37');
select is(pg_temp.em_oferta(37), 0, 'D4b aceito o reaberto, o comum vazio não conta como em oferta');
select is(pg_temp.parar(1, 37) || ', ' || pg_temp.parar(1, 38), 'ok preenchida, ok encerrada', 'D5 a casa para de procurar nas duas');
select is(pg_temp.estado(37) || ', ' || pg_temp.estado(38), 'preenchida: confirmada cancelada cancelada, encerrada: cancelada cancelada', 'D6 quem aceitou segue confirmado, e o lugar sem ninguém fecha');
select is(pg_temp.avisos(17, 'confirmacao') || ' ' || pg_temp.avisos(17, 'cancelamento'), '1 0', 'D7 com o aviso da confirmação e nenhum de cancelamento');
select pg_temp.agora('2027-01-12 02:01:00');
select lives_ok('select privado.fechar_turnos_e_vagas()', 'D8 o fechamento roda');
select is((select string_agg(estado::text, ' ' order by id) from public.vaga where id in (pg_temp.id(33), pg_temp.id(36), pg_temp.id(37))), 'encerrada encerrada encerrada', 'D9 e as vagas acabam no fim do turno');
select is((select string_agg(estado || ' ' || falta, ' ' order by id) from public.posicao where id in (pg_temp.id(4033), pg_temp.id(4036))), 'cancelada true cancelada true', 'D10 parar de procurar não livra de falta quem não veio');
select is(pg_temp.parar(1, 33), 'ok encerrada', 'D11 repetir depois do fim continua respondendo');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(40), estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, 1, true, false, false, responsavel_local, 'urgencia', gen_random_uuid(), publicado_por, publicado_em, 'publicada' from public.vaga where id = pg_temp.id(38);
select is(pg_temp.parar(1, 40), 'vaga_encerrada -', 'D12 e a vaga que já terminou não tem o que procurar');

-- ── E. A casa exclui a conta ───────────────────────────────────────────────────
-- A 51 e a 52 são da casa 23, de uma pessoa só (conta 3), antes do início: na 51 a casa parou de procurar, e a 52 acabou de outro jeito.
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(23), 'Casa 973 B', '97300000000123', 'food_service', 'Rua Sintética 973 B', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(3), pg_temp.id(23), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(23), funcao_id, '2027-01-20 21:00+00', '2027-01-21 02:00+00', 'Rua Sintética 973 B', ponto, regiao_administrativa, valor_centavos, 1, true, false, false,
       'Pessoa Sintética', 'Preto', 'Portão azul', 'urgencia', gen_random_uuid(), pg_temp.id(3), publicado_em, case n when 51 then 'publicada' else 'encerrada' end::public.estado_vaga
  from public.vaga, unnest(array[51, 52]) n where id = pg_temp.id(32);
insert into public.posicao (id, vaga_id, inicio_em, fim_em) values (pg_temp.id(4151), pg_temp.id(51), '2027-01-20 21:00+00', '2027-01-21 02:00+00');
select is(pg_temp.parar(3, 51), 'ok encerrada', 'E1 a casa para de procurar, e a vaga sem ninguém se encerra');
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(3)), 'E2 a única pessoa da casa exclui a conta');
select is((select array_agg(concat_ws('|', estado, local, responsavel_local, coalesce(traje, '-'), coalesce(observacoes, '-')) order by id) from public.vaga where id in (pg_temp.id(51), pg_temp.id(52))),
  array['encerrada|[removido por exclusão de conta]|[removido por exclusão de conta]|-|-', 'encerrada|Rua Sintética 973 B|Pessoa Sintética|Preto|Portão azul'],
  'E3 o texto da vaga que ela parou de procurar sai na hora; o da outra segue o prazo de sempre');
select * from finish();
rollback;
