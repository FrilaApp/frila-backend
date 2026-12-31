-- 956_falta_suspensa_com_denuncia.sql
--
-- A falta de quem desiste e denuncia por assédio, discriminação ou risco fica fora da conta até a equipe encerrar a
-- denúncia (20261224160000). Cada pessoa tem um turno cumprido e um turno do qual sai: taxa 0,500 com a falta, 1,000 sem.
--   11 a 13  desiste e denuncia (assédio, discriminação, risco)      14  denuncia por "outro"
--   15  denuncia sem dizer o turno       16  denuncia 24 h e 1 s depois       17  denuncia 24 h depois
--   18  trocado por atraso e denuncia    19  denuncia antes de desistir       20  outra pessoa denuncia o mesmo turno
--   21  não aparece e denuncia depois    22  denuncia e não aparece           23  desiste depois do início e denuncia
--   24  a denúncia é encerrada antes de desistir; denuncia de novo depois     25  desiste um segundo antes do início e denuncia
--   Contas de casa: 1 é da casa do turno (21); 2 é de outra casa (22); 3 é das duas.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-956';
select plan(53);
-- A hora da desistência nasce do padrão da coluna; a da denúncia, de privado.agora(). Aqui as duas seguem o relógio do teste.
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('95600000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb; msg text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text;
    r := msg::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c956-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from (select generate_series(1, 3) union all select generate_series(11, 25)) s(n);
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 956', '95600000000121', 'food_service', 'Rua Sintética 956', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'),
       (pg_temp.id(22), 'Outra casa 956', '95600000000122', 'food_service', 'Rua Sintética 957', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador'),
  (pg_temp.id(3), pg_temp.id(21), 'operador'), (pg_temp.id(3), pg_temp.id(22), 'operador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 25) n;
-- 31: o turno cumprido de cada um, na semana anterior. 32: o turno de hoje à noite.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v.n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), v.ini, v.ini + interval '5 hours',
       'Rua Sintética 956', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 20, true, false, false, 'Pessoa Sintética', 'urgencia',
       gen_random_uuid(), pg_temp.id(1), v.ini - interval '3 days', v.estado::public.estado_vaga
  from (values (31, '2027-01-04 21:00:00+00'::timestamptz, 'encerrada'), (32, '2027-01-11 21:00:00+00', 'publicada')) v (n, ini, estado);
-- A outra casa também tem vaga: ler a conta com a falta depende de ser a casa daquele turno, e não de ter vagas.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(33), pg_temp.id(22), g.funcao_id, g.inicio_em, g.fim_em, g.local, g.ponto, g.regiao_administrativa, g.valor_centavos,
       1, true, false, false, g.responsavel_local, g.modo, gen_random_uuid(), pg_temp.id(2), g.publicado_em, g.estado from public.vaga g where g.id = pg_temp.id(31);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(v * 100 + n), g.id, g.inicio_em, g.fim_em, case v when 31 then 'cumprida' else 'confirmada' end::public.estado_posicao,
       pg_temp.id(100 + n), g.inicio_em - interval '2 days'
  from unnest(array[31, 32]) v join public.vaga g on g.id = pg_temp.id(v) cross join generate_series(11, 25) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m)
select pg_temp.id(v * 1000 + n), pg_temp.id(v * 100 + n), 15000, case v when 31 then 'verificado' else 'pendente' end::public.verificacao_turno,
       case v when 31 then '2027-01-04 21:00:00+00'::timestamptz end, case v when 31 then 'geolocalizado' end::public.tipo_registro,
       case v when 31 then 30 end
  from unnest(array[31, 32]) v cross join generate_series(11, 25) n;

create function pg_temp.taxa(n int) returns numeric language sql as $$ select taxa_comparecimento from public.profissional where id = pg_temp.id(100 + n) $$;
create function pg_temp.desistir(n int) returns jsonb language sql as
  $$ select pg_temp.como(n, format($q$ select public.cancelar_posicao(%L, 'Motivo sintético') $q$, pg_temp.id(3200 + n))) $$;
create function pg_temp.denunciar(n int, motivo text, turno int default null) returns uuid language sql as $$
  select (pg_temp.como(n, format($q$ select public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => %L, motivo => %L, relato => 'Relato sintético de teste', chave => gen_random_uuid(), turno_id => %L) $q$,
    pg_temp.id(21), motivo, case when turno is null then null else pg_temp.id(turno) end))->>'ocorrencia_id')::uuid $$;
create function pg_temp.encerrar(oc uuid) returns void language sql as $$ update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'analisada' where id = oc $$;
create temp table d (n int, ordem int, oc uuid);
-- O que cada leitor lê do comparecimento da pessoa n: a taxa e os turnos considerados.
create function pg_temp.lido(leitor int, n int) returns text language sql as $$
  select (r->>'taxa_comparecimento') || ' de ' || (r->>'turnos_considerados')
    from (select case when leitor = n then pg_temp.como(n, 'select public.meu_perfil_profissional()')
                      else pg_temp.como(leitor, format('select public.perfil_publico(%L)', pg_temp.id(100 + n))) end -> 'reputacao' as r) x $$;
create function pg_temp.painel(leitor int) returns text language sql as
  $$ select pg_temp.como(leitor, format($q$ select public.painel_estabelecimento(%L, '2027-01-11', '2027-01-13') $q$, pg_temp.id(21)))::text $$;

-- ── A. A regra ─────────────────────────────────────────────────────────────────
select is((select array_agg(distinct pg_temp.taxa(n)) from generate_series(11, 20) n), array[1.000], 'partida: todos com um turno cumprido e taxa 1');
insert into d select 19, 1, pg_temp.denunciar(19, 'assedio', 32019);
select is((select count(*)::int from unnest(array[11, 12, 13, 14, 15, 16, 17, 19, 20]) n where pg_temp.desistir(n)->>'falta' = 'true'), 9, 'A1 desistir no dia dá falta em todos, e a resposta diz isso');
select is((select array_agg(distinct pg_temp.taxa(n)) from unnest(array[11, 12, 13, 14, 15, 16, 17, 20]) n), array[0.500], 'A2 sem denúncia, a falta pesa na hora');
create temp table olhar as select pg_temp.painel(1) as painel, pg_temp.como(1, format('select public.perfil_publico(%L)', pg_temp.id(112)))::text as perfil;
select is(array[pg_temp.lido(12, 12), pg_temp.lido(1, 12), pg_temp.lido(2, 12), pg_temp.lido(3, 12)], array_fill('0.500 de 2'::text, array[4]), 'G1 sem denúncia, todos leem a falta');
select is(pg_temp.taxa(19), 1.000, 'A3 quem já tinha denunciado antes de desistir não perde a taxa');
select pg_temp.agora('2027-01-11 13:00:00');
insert into d values (11, 1, pg_temp.denunciar(11, 'assedio', 32011)), (12, 1, pg_temp.denunciar(12, 'discriminacao', 32012)), (13, 1, pg_temp.denunciar(13, 'risco_seguranca', 32013));
select is((select array_agg(distinct pg_temp.taxa(n)) from unnest(array[11, 12, 13]) n), array[1.000], 'A4 assédio, discriminação e risco: a falta sai da conta');
select is(pg_temp.lido(12, 12), '1.000 de 1', 'G2 denúncia aberta: a própria pessoa lê sem a falta');
select is(pg_temp.lido(2, 12), '1.000 de 1', 'G3 outra casa também');
select is(pg_temp.lido(1, 12), '0.500 de 2', 'G4 a casa do turno lê com ela');
select is(pg_temp.lido(3, 12), '0.500 de 2', 'G5 e quem é das duas casas também');
select is(pg_temp.como(1, format('select public.perfil_publico(%L)', pg_temp.id(112)))::text, (select perfil from olhar), 'G6 para a casa do turno, o perfil inteiro é o mesmo de antes da denúncia');
select is(pg_temp.painel(1), (select painel from olhar), 'G7 e o painel inteiro também');
select ok((select painel from olhar) like '%"falta": true%' and (select painel from olhar) like '%' || pg_temp.id(112) || '%', 'G8 e ele mostra a falta e a pessoa: a comparação vale');
select ok((select bool_and(falta) from public.posicao where id in (pg_temp.id(3211), pg_temp.id(3212), pg_temp.id(3213))), 'A5 mas continua gravada na posição');
insert into d values (14, 1, pg_temp.denunciar(14, 'outro', 32014)), (15, 1, pg_temp.denunciar(15, 'assedio'));
select is(pg_temp.taxa(14), 0.500, 'A6 denúncia por "outro": a falta conta');
select is(pg_temp.taxa(15), 0.500, 'A7 denúncia sem dizer o turno: a falta conta');
select is(pg_temp.taxa(20), 0.500, 'A8 a denúncia dos outros não tira a falta de quem não denunciou');

-- A denúncia da 24 é analisada e encerrada antes de ela desistir. A da 22 fica aberta, e ela não desiste.
insert into d values (24, 1, pg_temp.denunciar(24, 'assedio', 32024)), (22, 1, pg_temp.denunciar(22, 'risco_seguranca', 32022));
select pg_temp.encerrar(oc) from d where n = 24;
select pg_temp.agora('2027-01-11 14:00:00');
select is(pg_temp.desistir(24)->>'falta', 'true', 'A9 desistir depois de a equipe encerrar a denúncia dá falta');
select is(pg_temp.taxa(24), 0.500, 'A10 e a falta conta: a denúncia encerrada antes não a suspende');
insert into d values (24, 2, pg_temp.denunciar(24, 'risco_seguranca', 32024));
select is(pg_temp.taxa(24), 1.000, 'A11 a denúncia nova, feita depois de desistir, suspende');

-- ── D, parte 1. A equipe encerra, ainda dentro das 24 h ────────────────────────
select pg_temp.agora('2027-01-11 15:00:00');
select pg_temp.encerrar(oc) from d where n = 11;
select is(pg_temp.taxa(11), 0.500, 'D1 encerrada a denúncia, a falta volta a contar');
insert into d values (11, 2, pg_temp.denunciar(11, 'risco_seguranca', 32011));
select ok((select oc is not null from d where n = 11 and ordem = 2), 'D2 a pessoa pode denunciar o turno de novo');
select is(pg_temp.taxa(11), 0.500, 'D3 e a segunda denúncia do mesmo turno não suspende a falta outra vez');

-- ── C. Só a desistência antes do início do turno, 21:00 ───────────────────────────────────────
select pg_temp.agora('2027-01-11 20:59:59');
select is(pg_temp.desistir(25)->>'falta', 'true', 'C1 desistir um segundo antes do início dá falta');
insert into d values (25, 1, pg_temp.denunciar(25, 'assedio', 32025));
select is(pg_temp.taxa(25), 1.000, 'C2 e a denúncia a suspende');
select pg_temp.agora('2027-01-11 21:00:00');
select is(pg_temp.desistir(23)->>'falta', 'true', 'C3 desistir na hora do início dá falta');
insert into d values (23, 1, pg_temp.denunciar(23, 'assedio', 32023));
select is(pg_temp.taxa(23), 0.500, 'C4 e a denúncia não a suspende');
-- A casa troca quem não chegou, pela operação de verdade.
select pg_temp.agora('2027-01-11 21:20:00');
select is((select pg_temp.como(1, format($$ select to_jsonb(public.reabrir_por_atraso(%L)) $$, pg_temp.id(3218))) ->> 'code'), null, 'C5 a casa troca quem se atrasou');
insert into d values (18, 1, pg_temp.denunciar(18, 'assedio', 32018));
select ok((select oc is not null from d where n = 18), 'C6 quem foi trocado também pode denunciar');
select is(pg_temp.taxa(18), 0.500, 'C7 e a falta conta');
-- O fechamento de verdade, no fim do turno: a 21 e a 22 não apareceram.
select pg_temp.agora('2027-01-12 02:05:00');
select privado.fechar_turnos_e_vagas();
select is((select array_agg(o.motivo || ' ' || (o.autor_id = o.usuario_id) order by o.posicao_id) from public.ocorrencia o where o.tipo = 'cancelamento' and o.posicao_id in (pg_temp.id(3221), pg_temp.id(3222))),
  array['no_show_sem_checkin true', 'no_show_sem_checkin true'], 'C8 o fechamento grava o não comparecimento em nome da própria pessoa');
insert into d values (21, 1, pg_temp.denunciar(21, 'assedio', 32021));
select is(pg_temp.taxa(21), 0.500, 'C9 não apareceu e denuncia depois: a falta conta');
select is(pg_temp.taxa(22), 0.500, 'C10 denunciou antes e não apareceu: a falta conta');

-- ── B. A janela de 24 horas ────────────────────────────────────────────────────
select pg_temp.agora('2027-01-12 12:00:00');
insert into d values (17, 1, pg_temp.denunciar(17, 'risco_seguranca', 32017));
select is(pg_temp.taxa(17), 1.000, 'B1 denúncia 24 h exatas depois de desistir: vale');
select pg_temp.agora('2027-01-12 12:00:01');
insert into d values (16, 1, pg_temp.denunciar(16, 'risco_seguranca', 32016));
select ok((select oc is not null from d where n = 16), 'B2 um segundo depois, a denúncia é aceita');
select is(pg_temp.taxa(16), 0.500, 'B3 e a falta conta');

-- ── D, parte 2. A equipe anula ─────────────────────────────────────────────────
select pg_temp.encerrar(oc) from d where n = 12;
select is(array[pg_temp.lido(12, 12), pg_temp.lido(1, 12), pg_temp.lido(2, 12)], array_fill('0.500 de 2'::text, array[3]), 'G9 encerrada a análise, todos leem o mesmo');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(1)) on conflict do nothing;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(4), 'contratante', 'Pessoa Sintética 4', 'c956-4@frila.test', '1990-01-01', '2026-11-13', now());
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(4));
select throws_ok($$ select privado.anular_falta(pg_temp.id(3212), 'Tentativa de quem é da casa', pg_temp.id(1)) $$, 'PGRST', null, 'D3b');
select ok((privado.anular_falta(pg_temp.id(3212), 'Denúncia procedente, caso sintético', pg_temp.id(4), (select oc from d where n = 12))->>'falta_anulada')::boolean, 'D4 a equipe anula a falta');
select is(pg_temp.taxa(12), 1.000, 'D5 e ela sai da conta de vez');
select lives_ok($$ select privado.anular_falta(pg_temp.id(3213), 'Anulada com a denúncia ainda aberta', pg_temp.id(4)) $$, 'D6 também dá para anular antes de encerrar');
select is(pg_temp.taxa(13), 1.000, 'D7 com a mesma taxa');

-- ── E. As outras contas dizem o mesmo ──────────────────────────────────────────
select is((select array_agg((privado.reputacao_profissional(pg_temp.id(100 + n))->>'turnos_considerados')::int order by n) from unnest(array[11, 17]) n), array[2, 1], 'E1 turnos_considerados: 2 com a falta contando, 1 com ela suspensa');
select is(pg_temp.como(17, 'select public.meu_perfil_profissional()') #>> '{reputacao,turnos_considerados}', coalesce(pg_temp.como(17, 'select public.meu_perfil_profissional()') #>> '{reputacao,turnos_realizados}', '?'), 'E2 no perfil da própria pessoa, só o turno cumprido é considerado');
create temp table antes as select id, taxa_comparecimento from public.profissional where id between pg_temp.id(111) and pg_temp.id(125);
select lives_ok($$ select privado.reconciliar_comparecimento() $$, 'E3 a reconciliação diária roda');
select is((select count(*)::int from antes a join public.profissional p using (id) where a.taxa_comparecimento is distinct from p.taxa_comparecimento), 0, 'E4 e não desfaz a suspensão de ninguém');

-- ── F. Sigilo e o que a equipe vê ──────────────────────────────────────────────
select is((select count(*)::int from public.notificacao where usuario_id = pg_temp.id(1) and (tipo::text ~* 'denuncia' or payload::text ~* 'denuncia|suspens')), 0, 'F1 a casa não recebe aviso da denúncia nem da suspensão');
select ok(pg_temp.como(1, format($$ select public.painel_estabelecimento(%L, '2027-01-11', '2027-01-13') $$, pg_temp.id(21)))::text !~* 'denuncia|suspensa', 'F2 nem lê isso no painel');
select is((select array[suspensas_agora, ja_encerradas] from privado.faltas_suspensas_por_pessoa() where usuario_id = pg_temp.id(17)), array[1, 0]::bigint[], 'F3 a equipe vê a falta suspensa agora');
select is((select array[suspensas_agora, ja_encerradas] from privado.faltas_suspensas_por_pessoa() where usuario_id = pg_temp.id(11)), array[0, 1]::bigint[], 'F4 e a que já passou por isso');
select is((select array[suspensas_agora, ja_encerradas] from privado.faltas_suspensas_por_pessoa() where usuario_id = pg_temp.id(12)), array[0, 1]::bigint[], 'F5 inclusive a que terminou anulada');
select is((select count(*)::int from privado.faltas_suspensas_por_pessoa() where usuario_id in (pg_temp.id(14), pg_temp.id(15), pg_temp.id(16), pg_temp.id(18), pg_temp.id(20), pg_temp.id(21), pg_temp.id(22), pg_temp.id(23))), 0, 'F6 quem não usou a regra não aparece');
select ok(not has_function_privilege('authenticated', 'privado.faltas_suspensas_por_pessoa()', 'execute') and not has_function_privilege('anon', 'privado.faltas_suspensas_por_pessoa()', 'execute')
      and not has_function_privilege('authenticated', 'privado.falta_suspensa(uuid)', 'execute') and not has_function_privilege('authenticated', 'privado.denuncia_que_suspende_falta(uuid)', 'execute'), 'F7 nenhuma das funções é executável pelo app');

select * from finish();
rollback;
