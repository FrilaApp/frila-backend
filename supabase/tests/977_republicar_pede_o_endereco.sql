-- 977_republicar_pede_o_endereco.sql
--
-- Republicar uma vaga cujo endereço ou responsável já saiu é recusado como campo que falta (20261224250000).
--   Casa 21, contas 1 (publicou e saiu) e 2. Vagas antigas: 31 completa, 32 sem endereço nem responsável, 33 com o endereço e sem o
--   responsável, 34 expurgada aos 5 anos. Vaga 35: seleção futura com um lugar que sobrou, sem o endereço.
--   Vaga 36: antiga, com o responsável tirado pela moderação. Diretas futuras: 37 completa, 38 com o responsável tirado pela moderação e
--   39 sem o endereço. A 11 é da equipe da casa.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-977';
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
alter table public.vaga alter column publicado_em set default privado.agora();
select plan(23);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97700000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'contratante', 'Pessoa Sintética ' || n, 'c977-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from generate_series(1, 3) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 977', '97700000000121', 'food_service', 'Rua Sintética 977', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(2), pg_temp.id(21), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), d.ini, d.ini + interval '5 hours',
       case n when 32 then '[removido por exclusão de conta]' when 35 then '[removido por exclusão de conta]' when 34 then 'Expurgado (LGPD)' else 'Rua Sintética 977' end,
       'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false,
       case n when 31 then 'Pessoa Sintética' when 34 then 'Expurgado (LGPD)' else '[removido por exclusão de conta]' end,
       case n when 35 then 'selecao' else 'urgencia' end::public.modo_preenchimento, gen_random_uuid(), pg_temp.id(1), d.ini - interval '5 days', case n when 35 then 'preenchida' else 'encerrada' end::public.estado_vaga
  from generate_series(31, 35) n, lateral (select case n when 35 then '2027-01-12 08:00+00' else '2026-12-20 21:00+00' end::timestamptz as ini) d;
insert into public.posicao (vaga_id, inicio_em, fim_em) select id, inicio_em, fim_em from public.vaga where id = pg_temp.id(35);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado, origem)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), d.ini, d.ini + interval '5 hours',
       case n when 39 then '[removido por exclusão de conta]' else 'Rua Sintética 977' end, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
       case when n in (36, 38) then '[removido pela moderação]' else 'Pessoa Sintética' end, 'urgencia', gen_random_uuid(), pg_temp.id(1), '2026-12-15 12:00+00',
       case n when 36 then 'encerrada' else 'publicada' end::public.estado_vaga, case n when 36 then 'publicacao' else 'chamada_direta' end
  from generate_series(36, 39) n, lateral (select case n when 36 then '2026-12-20 21:00+00' else '2027-01-19 21:00+00' end::timestamptz + (n - 36) * interval '1 day' as ini) d;
insert into public.posicao (vaga_id, inicio_em, fim_em) select id, inicio_em, fim_em from public.vaga where id in (pg_temp.id(37), pg_temp.id(38), pg_temp.id(39));
-- Quem a casa pode chamar: da equipe, com a função e com o aparelho na versão mínima.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em) values (pg_temp.id(11), 'profissional', 'Pessoa Sintética 11', 'c977-11@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.8822 -15.7800)');
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(111), id from public.funcao where nome = 'garçom';
insert into public.equipe_confianca (estabelecimento_id, profissional_id) values (pg_temp.id(21), pg_temp.id(111));
update privado.recurso set ligado = true where chave = 'chamada_direta';
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('chamada_direta', 'ios', '1.2.0') on conflict (recurso, plataforma) do nothing;
insert into public.dispositivo (usuario_id, token_fcm, plataforma, versao_app) values (pg_temp.id(11), 'tok-teste-977', 'ios', '1.2.0');
create function pg_temp.como(conta int, sql text) returns text language plpgsql as $$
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
  return coalesce((r ->> 'code') || ' ' || coalesce(r ->> 'details', '-'), 'ok');
end $$;
create function pg_temp.republicar(conta int, v int, chave int) returns text language sql as
  $$ select pg_temp.como(conta, format('select public.republicar_vaga(%L, %L, %L, %L)', pg_temp.id(v), '2027-01-15 21:00+00', '2027-01-16 02:00+00', pg_temp.id(chave))) $$;
create function pg_temp.publicar(l text, r text) returns text language sql as
  $$ select pg_temp.como(2, format('select public.publicar_vaga(estabelecimento_id => %L, funcao_id => %L, inicio_em => %L, fim_em => %L, local => %L, ponto => %L, valor_centavos => 15000, posicoes => 1,
       inclui_refeicao => true, inclui_transporte => false, exige_material_proprio => false, responsavel_local => %L, modo => %L, chave => %L, regiao_administrativa => %L)',
       pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-17 21:00+00', '2027-01-18 02:00+00', l, '{"latitude": -15.7942, "longitude": -47.8822}', r, 'urgencia', gen_random_uuid(), 'Plano Piloto')) $$;
create function pg_temp.chamar(l text, r text) returns text language sql as
  $$ select pg_temp.como(2, format('select public.chamar_profissional(chave => %L, profissional_id => %L, estabelecimento_id => %L, funcao_id => %L, inicio_em => %L, fim_em => %L, local => %L,
       regiao_administrativa => %L, ponto => %L, valor_centavos => 15000, inclui_refeicao => true, inclui_transporte => false, exige_material_proprio => false, responsavel_local => %L)',
       gen_random_uuid(), pg_temp.id(111), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-25 21:00+00', '2027-01-26 02:00+00', l, 'Plano Piloto', '{"latitude": -15.7942, "longitude": -47.8822}', r)) $$;
create function pg_temp.abrir(v int) returns text language sql as
  $$ select pg_temp.como(2, format('select public.publicar_a_partir_da_chamada(%L, %L)', pg_temp.id(v), gen_random_uuid())) $$;

select is(pg_temp.republicar(2, 31, 901), 'ok', 'A1 a vaga completa se republica, como antes');
select is(pg_temp.republicar(2, 31, 901), 'ok', 'A2 e o reenvio com a mesma chave também responde');
select is(pg_temp.republicar(2, 32, 902), 'campo_obrigatorio local', 'A3 sem o endereço, ela é recusada, e o erro diz o que falta');
select is(pg_temp.republicar(2, 33, 903), 'campo_obrigatorio responsavel_local', 'A4 com o endereço e sem o responsável, também');
select is(pg_temp.republicar(2, 34, 904), 'campo_obrigatorio local', 'A5 e a expurgada aos 5 anos');
select is(pg_temp.republicar(2, 36, 907), 'campo_obrigatorio responsavel_local', 'A5b e a que teve o responsável tirado pela moderação');
select is(pg_temp.republicar(3, 32, 905), 'sem_permissao -', 'A6 quem não é da casa não fica sabendo');
select is(pg_temp.como(2, format('select public.republicar_posicoes_restantes(%L, %L)', pg_temp.id(35), pg_temp.id(906))), 'campo_obrigatorio local', 'B1 os lugares que sobraram da seleção seguem a mesma regra');
select is((select republicada_de is null and estado = 'preenchida' from public.vaga where id = pg_temp.id(35)), true, 'B2 e a vaga de origem não muda');
select is(pg_temp.publicar('[removido por exclusão de conta]', 'Pessoa Sintética'), 'campo_obrigatorio local', 'C1 publicar com a marca no endereço também não passa');
select is(pg_temp.publicar('Rua Sintética 977', ' [removido por exclusão de conta] '), 'campo_obrigatorio responsavel_local', 'C2 nem com a marca em quem recebe');
select is(pg_temp.publicar('Rua Sintética 977', '[removido pela moderação]'), 'campo_obrigatorio responsavel_local', 'C2b nem com a marca da moderação');
select is(pg_temp.publicar('Rua Sintética 977', 'Pessoa Sintética'), 'ok', 'C3 com os dois escritos, publica');
select is((select count(*)::int from public.vaga where estabelecimento_id = pg_temp.id(21) and publicado_por = pg_temp.id(2)), 2, 'C4 só as duas vagas completas foram criadas');

-- ── D. A chamada direta ────────────────────────────────────────────────────────
select is(pg_temp.chamar('[removido por exclusão de conta]', 'Pessoa Sintética'), 'campo_obrigatorio local', 'D1 chamar alguém para um trabalho novo também pede o endereço');
select is(pg_temp.chamar('Rua Sintética 977', '[removido pela moderação]'), 'campo_obrigatorio responsavel_local', 'D2 e quem recebe');
select is((select count(*)::int from public.chamada where estabelecimento_id = pg_temp.id(21)), 0, 'D3 e nenhuma chamada sai');
select is(pg_temp.chamar('Rua Sintética 977', 'Pessoa Sintética'), 'ok', 'D4 com os dois, a chamada sai, como antes');
select is(pg_temp.abrir(38), 'campo_obrigatorio responsavel_local', 'D5 a vaga direta sem quem receba não se abre para todos');
select is(pg_temp.abrir(39), 'campo_obrigatorio local', 'D6 nem a sem endereço');
select is((select count(*)::int from public.vaga where vaga_origem_id in (pg_temp.id(38), pg_temp.id(39))) + (select count(*)::int from public.vaga where id in (pg_temp.id(38), pg_temp.id(39)) and estado <> 'publicada'), 0, 'D7 nada foi criado, e as duas diretas seguem como estavam');
select is(pg_temp.abrir(37), 'ok', 'D8 a completa se abre, como antes');
select ok(not has_function_privilege('authenticated', 'privado.sem_marca_de_removido(text)', 'execute'), 'E1 a função é só do servidor');
select * from finish();
rollback;
