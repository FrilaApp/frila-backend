-- 961_vagas_da_casa_sem_ninguem.sql
--
-- A casa que ficou sem nenhum membro perde o endereço também nas vagas que outra pessoa publicou (20261224211000).
--   21  casa que fica sem ninguém quando a conta 1 é excluída     22  casa vazia há mais de 15 dias     23  a mesma data, mas tem a conta 3
--   24  casa vazia sem a data em que ficou assim
--   A conta 2 publicou nas quatro, segue ativa e não é membro de nenhuma.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-961';
select plan(23);
alter table public.vaga alter column publicado_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('96100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c961-' || n || '@frila.test', now(), now(), false, false
  from unnest(array[1, 2, 3, 11]) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c961-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 3, 11]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  (pg_temp.id(21), 'Casa 961 A', '96100000021',    'evento',       'Rua Sintética 21', 'POINT(-47.72 -15.52)', 'Planaltina'),
  (pg_temp.id(22), 'Casa 961 B', '96100000000122', 'food_service', 'Rua Sintética 22', 'POINT(-47.52 -15.67)', 'Planaltina'),
  (pg_temp.id(23), 'Casa 961 C', '96100000000123', 'food_service', 'Rua Sintética 23', 'POINT(-47.62 -15.60)', 'Planaltina'),
  (pg_temp.id(24), 'Casa 961 D', '96100000024',    'evento',       'Rua Sintética 24', 'POINT(-47.66 -15.58)', 'Planaltina');
update public.estabelecimento set sem_membros_em = '2026-12-27 12:00:00+00' where id in (pg_temp.id(22), pg_temp.id(23));
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values
  (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(3), pg_temp.id(23), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.65 -15.62)');
--   31 sem turno, da conta 2     32 sem turno, da conta 1     41 sem turno     42 presença verificada     43 turno em andamento
--   44 já expurgada aos 5 anos   51 sem turno, na casa que ainda tem alguém   61 sem turno, na casa vazia sem data
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v.n), e.id, (select id from public.funcao where nome = 'garçom'), v.ini, v.ini + interval '5 hours',
       case when v.n = 44 then 'Expurgado (LGPD)' else e.endereco end, e.ponto, 'Planaltina', 15000, 1, true, false, false,
       case when v.n = 44 then 'Expurgado (LGPD)' else 'Pessoa Sintética' end, case when v.n <> 44 then 'Preto' end, case when v.n <> 44 then 'Portão azul' end,
       'urgencia', gen_random_uuid(), pg_temp.id(v.autor), v.ini - interval '3 days', 'encerrada'
  from (values (31, 1, 2, '2026-12-20 21:00:00+00'::timestamptz), (32, 1, 1, '2026-12-19 21:00:00+00'), (41, 2, 2, '2026-12-20 21:00:00+00'),
               (42, 2, 2, '2026-12-21 21:00:00+00'), (43, 2, 2, '2027-01-10 21:00:00+00'), (44, 2, 2, '2026-12-18 21:00:00+00'),
               (51, 3, 2, '2026-12-20 21:00:00+00'), (61, 4, 2, '2026-12-20 21:00:00+00')) v (n, casa, autor, ini)
  join public.estabelecimento e on e.id = pg_temp.id(20 + v.casa);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(g.n * 10), v.id, v.inicio_em, v.fim_em, g.estado::public.estado_posicao, pg_temp.id(111), v.publicado_em
  from (values (42, 'cumprida'), (43, 'confirmada')) g (n, estado) join public.vaga v on v.id = pg_temp.id(g.n);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m, checkout_em) values
  (pg_temp.id(4200), pg_temp.id(420), 15000, 'verificado', '2026-12-21 21:00:00+00', 'geolocalizado', 20, '2026-12-22 02:00:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos) values (pg_temp.id(4300), pg_temp.id(430), 15000);

create function pg_temp.texto(n int) returns text language sql as
  $$ select concat_ws(' | ', local, responsavel_local, coalesce(traje, '-'), coalesce(observacoes, '-')) from public.vaga where id = pg_temp.id(n) $$;
create function pg_temp.sem_ponto(n int) returns boolean language sql as
  $$ select ponto operator(extensions.=) privado.ponto_expurgado() from public.vaga where id = pg_temp.id(n) $$;
create temp table antes as select n, pg_temp.texto(n) as texto from unnest(array[31, 32, 41, 42, 43, 44, 51, 61]) n;
create function pg_temp.igual(n int) returns boolean language sql as $$ select pg_temp.texto(n) = a.texto and not pg_temp.sem_ponto(n) from antes a where a.n = igual.n $$;
create temp table limpo as select '[removido por exclusão de conta] | [removido por exclusão de conta] | - | -'::text as texto;

-- ── A. A casa vazia há 15 dias; a que tem gente e a sem data não mudam ──────────────
select is(privado.limpar_vagas_de_casa_sem_ninguem(15), 2, 'A1 mudam só as duas vagas da casa vazia que podem mudar');
select is(pg_temp.texto(41), (select texto from limpo), 'A2 a vaga sem turno perde endereço e texto livre');
select ok(pg_temp.sem_ponto(41), 'A3 e o ponto no mapa');
select is(pg_temp.texto(42), 'Rua Sintética 22 | [removido por exclusão de conta] | - | -', 'A4 a vaga com presença verificada mantém o endereço');
select ok(not pg_temp.sem_ponto(42), 'A5 e o ponto');
select ok(pg_temp.igual(43), 'A6 a vaga com turno em andamento não muda');
select is(pg_temp.texto(44), 'Expurgado (LGPD) | Expurgado (LGPD) | - | -', 'A7 a vaga já expurgada mantém a marca dela');
select ok(pg_temp.igual(51), 'A8 a vaga da casa que ainda tem alguém não muda');
select ok(pg_temp.igual(61), 'A8b nem a da casa vazia sem data');
select is(privado.limpar_vagas_de_casa_sem_ninguem(15), 0, 'A9 rodar de novo não muda nada');

-- ── B. A casa que acabou de ficar vazia espera 15 dias ─────────────────────────
select lives_ok($$ select privado.excluir_conta(pg_temp.id(1)) $$, 'B1 a última pessoa exclui a conta');
select set_config('frila.agora', '2027-01-26 11:59:59+00', true);
select ok(privado.limpar_vagas_de_casa_sem_ninguem(15) = 1 and pg_temp.igual(31), 'B2 antes dos 15 dias, a vaga dela não muda; muda só a 43, que deixou de estar em andamento');
select set_config('frila.agora', '2027-01-26 12:00:00+00', true);
create temp table rodada as select privado.executar_retencao_diaria() as r;
select is((select r ->> 'vagas_de_casa_sem_ninguem' from rodada), '1', 'B3 aos 15 dias, a retenção diária limpa a vaga da outra pessoa');
select is((select r -> 'falhas' from rodada), '[]'::jsonb, 'B4 e nenhum passo falha');
select ok(pg_temp.texto(31) = (select texto from limpo) and pg_temp.sem_ponto(31), 'B5 a vaga publicada pela outra pessoa fica sem endereço, texto e ponto');
select ok(pg_temp.texto(32) = (select texto from limpo) and pg_temp.sem_ponto(32), 'B6 e a de quem excluiu a conta também');
select ok(pg_temp.igual(51), 'B7 a da casa que ainda tem alguém continua igual');
select ok(pg_temp.igual(61), 'B8 e a da casa sem data também');
-- Conferida por uma pessoa, a casa recebe a data e segue o prazo.
update public.estabelecimento set sem_membros_em = privado.agora() - interval '15 days' where id = pg_temp.id(24);
select is(privado.limpar_vagas_de_casa_sem_ninguem(15), 1, 'B9 com a data gravada, ela entra na regra');

-- ── C. Quem pode ───────────────────────────────────────────────────────────────
select ok(not has_function_privilege('authenticated', 'privado.limpar_vagas_de_casa_sem_ninguem(integer)', 'execute')
      and not has_function_privilege('anon', 'privado.limpar_vagas_de_casa_sem_ninguem(integer)', 'execute'), 'C1 a função não é executável pelo app');
select throws_ok('select privado.limpar_vagas_de_casa_sem_ninguem(0)', 'P0001', null, 'C2 prazo menor que um dia é recusado');

-- ── D. O passo e o banco sem a coluna ──────────────────────────────────────────
select is((length(d) - length(replace(d, 'vagas_de_casa_sem_ninguem''', ''))) / length('vagas_de_casa_sem_ninguem'''), 1, 'D1 o passo está na retenção diária uma vez só')
  from pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure) d;
update public.vaga set local = 'Rua Sintética 24' where id = pg_temp.id(61);
alter table public.estabelecimento drop column sem_membros_em cascade;
select is(privado.limpar_vagas_de_casa_sem_ninguem(15), 0, 'D2 sem a coluna da data, a função não muda nada');

select * from finish();
rollback;
