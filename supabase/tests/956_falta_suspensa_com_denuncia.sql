-- 956_falta_suspensa_com_denuncia.sql
--
-- A falta de quem desiste e denuncia por assédio, discriminação ou risco fica fora da conta até a equipe encerrar a
-- denúncia (20261224160000). Cada pessoa tem um turno cumprido e um turno do qual sai: taxa 0,500 com a falta, 1,000 sem.
--   11 a 13  desiste e denuncia (assédio, discriminação, risco)      14  denuncia por "outro"
--   15  denuncia sem dizer o turno       16  denuncia 24 h e 1 s depois       17  denuncia 24 h depois
--   18  não apareceu e denuncia          19  denuncia antes de desistir       20  outra pessoa denuncia o mesmo turno
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-956';
select plan(32);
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
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c956-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from (select 1 union all select generate_series(11, 20)) s(n);
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 956', '95600000000121', 'food_service', 'Rua Sintética 956', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 20) n;
-- 31: o turno cumprido de cada um, na semana anterior. 32: o turno de hoje à noite.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v.n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), v.ini, v.ini + interval '5 hours',
       'Rua Sintética 956', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 10, true, false, false, 'Pessoa Sintética', 'urgencia',
       gen_random_uuid(), pg_temp.id(1), v.ini - interval '3 days', v.estado::public.estado_vaga
  from (values (31, '2027-01-04 21:00:00+00'::timestamptz, 'encerrada'), (32, '2027-01-11 21:00:00+00', 'publicada')) v (n, ini, estado);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(v * 100 + n), g.id, g.inicio_em, g.fim_em, case v when 31 then 'cumprida' else 'confirmada' end::public.estado_posicao,
       pg_temp.id(100 + n), g.inicio_em - interval '2 days'
  from unnest(array[31, 32]) v join public.vaga g on g.id = pg_temp.id(v) cross join generate_series(11, 20) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m)
select pg_temp.id(v * 1000 + n), pg_temp.id(v * 100 + n), 15000, case v when 31 then 'verificado' else 'pendente' end::public.verificacao_turno,
       case v when 31 then '2027-01-04 21:00:00+00'::timestamptz end, case v when 31 then 'geolocalizado' end::public.tipo_registro,
       case v when 31 then 30 end
  from unnest(array[31, 32]) v cross join generate_series(11, 20) n;

create function pg_temp.taxa(n int) returns numeric language sql as $$ select taxa_comparecimento from public.profissional where id = pg_temp.id(100 + n) $$;
create function pg_temp.desistir(n int) returns jsonb language sql as
  $$ select pg_temp.como(n, format($q$ select public.cancelar_posicao(%L, 'Motivo sintético') $q$, pg_temp.id(3200 + n))) $$;
create function pg_temp.denunciar(n int, motivo text, turno int default null) returns uuid language sql as $$
  select (pg_temp.como(n, format($q$ select public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => %L, motivo => %L, relato => 'Relato sintético de teste', chave => gen_random_uuid(), turno_id => %L) $q$,
    pg_temp.id(21), motivo, case when turno is null then null else pg_temp.id(turno) end))->>'ocorrencia_id')::uuid $$;
create function pg_temp.encerrar(oc uuid) returns void language sql as $$ update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'analisada' where id = oc $$;
create temp table d (n int, ordem int, oc uuid);

-- ── A. A regra ─────────────────────────────────────────────────────────────────
select is((select array_agg(distinct pg_temp.taxa(n)) from generate_series(11, 20) n), array[1.000], 'partida: todos com um turno cumprido e taxa 1');
insert into d select 19, 1, pg_temp.denunciar(19, 'assedio', 32019);
select is((select count(*)::int from unnest(array[11, 12, 13, 14, 15, 16, 17, 19, 20]) n where pg_temp.desistir(n)->>'falta' = 'true'), 9, 'A1 desistir no dia dá falta em todos, e a resposta diz isso');
select is((select array_agg(distinct pg_temp.taxa(n)) from unnest(array[11, 12, 13, 14, 15, 16, 17, 20]) n), array[0.500], 'A2 sem denúncia, a falta pesa na hora');
select is(pg_temp.taxa(19), 1.000, 'A3 quem já tinha denunciado antes de desistir não perde a taxa');
select pg_temp.agora('2027-01-11 13:00:00');
insert into d values (11, 1, pg_temp.denunciar(11, 'assedio', 32011)), (12, 1, pg_temp.denunciar(12, 'discriminacao', 32012)), (13, 1, pg_temp.denunciar(13, 'risco_seguranca', 32013));
select is((select array_agg(distinct pg_temp.taxa(n)) from unnest(array[11, 12, 13]) n), array[1.000], 'A4 assédio, discriminação e risco: a falta sai da conta');
select ok((select bool_and(falta) from public.posicao where id in (pg_temp.id(3211), pg_temp.id(3212), pg_temp.id(3213))), 'A5 mas continua gravada na posição');
insert into d values (14, 1, pg_temp.denunciar(14, 'outro', 32014)), (15, 1, pg_temp.denunciar(15, 'assedio'));
select is(pg_temp.taxa(14), 0.500, 'A6 denúncia por "outro": a falta conta');
select is(pg_temp.taxa(15), 0.500, 'A7 denúncia sem dizer o turno: a falta conta');
select is(pg_temp.taxa(20), 0.500, 'A8 a denúncia dos outros não tira a falta de quem não denunciou');

-- ── D, parte 1. A equipe encerra, ainda dentro das 24 h ────────────────────────
select pg_temp.agora('2027-01-11 15:00:00');
select pg_temp.encerrar(oc) from d where n = 11;
select is(pg_temp.taxa(11), 0.500, 'D1 encerrada a denúncia, a falta volta a contar');
insert into d values (11, 2, pg_temp.denunciar(11, 'risco_seguranca', 32011));
select ok((select oc is not null from d where n = 11 and ordem = 2), 'D2 a pessoa pode denunciar o turno de novo');
select is(pg_temp.taxa(11), 0.500, 'D3 e a segunda denúncia do mesmo turno não suspende a falta outra vez');

-- ── B. A janela de 24 horas ────────────────────────────────────────────────────
select pg_temp.agora('2027-01-12 12:00:00');
insert into d values (17, 1, pg_temp.denunciar(17, 'risco_seguranca', 32017));
select is(pg_temp.taxa(17), 1.000, 'B1 denúncia 24 h exatas depois de desistir: vale');
select pg_temp.agora('2027-01-12 12:00:01');
insert into d values (16, 1, pg_temp.denunciar(16, 'risco_seguranca', 32016));
select ok((select oc is not null from d where n = 16), 'B2 um segundo depois, a denúncia é aceita');
select is(pg_temp.taxa(16), 0.500, 'B3 e a falta conta');

-- ── C. Só a desistência da própria pessoa ──────────────────────────────────────
update public.posicao set falta = true, estado = 'cancelada' where id = pg_temp.id(3218);
insert into public.ocorrencia (tipo, posicao_id, usuario_id, autor_id, motivo) values ('cancelamento', pg_temp.id(3218), pg_temp.id(18), pg_temp.id(1), 'reabertura_por_atraso');
insert into d values (18, 1, pg_temp.denunciar(18, 'assedio', 32018));
select ok((select oc is not null from d where n = 18), 'C1 quem não apareceu também pode denunciar');
select is(pg_temp.taxa(18), 0.500, 'C2 e a falta de quem não apareceu conta');

-- ── D, parte 2. A equipe anula ─────────────────────────────────────────────────
select pg_temp.encerrar(oc) from d where n = 12;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(1)) on conflict do nothing;
select ok((privado.anular_falta(pg_temp.id(3212), 'Denúncia procedente, caso sintético', pg_temp.id(1), (select oc from d where n = 12))->>'falta_anulada')::boolean, 'D4 a equipe anula a falta');
select is(pg_temp.taxa(12), 1.000, 'D5 e ela sai da conta de vez');
select lives_ok($$ select privado.anular_falta(pg_temp.id(3213), 'Anulada com a denúncia ainda aberta', pg_temp.id(1)) $$, 'D6 também dá para anular antes de encerrar');
select is(pg_temp.taxa(13), 1.000, 'D7 com a mesma taxa');

-- ── E. As outras contas dizem o mesmo ──────────────────────────────────────────
select is((select array_agg((privado.reputacao_profissional(pg_temp.id(100 + n))->>'turnos_considerados')::int order by n) from unnest(array[11, 17]) n), array[2, 1], 'E1 turnos_considerados: 2 com a falta contando, 1 com ela suspensa');
select is(pg_temp.como(17, 'select public.meu_perfil_profissional()') #>> '{reputacao,turnos_considerados}', coalesce(pg_temp.como(17, 'select public.meu_perfil_profissional()') #>> '{reputacao,turnos_realizados}', '?'), 'E2 no perfil da própria pessoa, só o turno cumprido é considerado');
create temp table antes as select id, taxa_comparecimento from public.profissional where id between pg_temp.id(111) and pg_temp.id(120);
select lives_ok($$ select privado.reconciliar_comparecimento() $$, 'E3 a reconciliação diária roda');
select is((select count(*)::int from antes a join public.profissional p using (id) where a.taxa_comparecimento is distinct from p.taxa_comparecimento), 0, 'E4 e não desfaz a suspensão de ninguém');

-- ── F. Sigilo e o que a equipe vê ──────────────────────────────────────────────
select is((select count(*)::int from public.notificacao where usuario_id = pg_temp.id(1) and (tipo::text ~* 'denuncia' or payload::text ~* 'denuncia|suspens')), 0, 'F1 a casa não recebe aviso da denúncia nem da suspensão');
select ok(pg_temp.como(1, format($$ select public.painel_estabelecimento(%L, '2027-01-11', '2027-01-13') $$, pg_temp.id(21)))::text !~* 'denuncia|suspensa', 'F2 nem lê isso no painel');
select is((select array[suspensas_agora, ja_encerradas] from privado.faltas_suspensas_por_pessoa() where usuario_id = pg_temp.id(17)), array[1, 0]::bigint[], 'F3 a equipe vê a falta suspensa agora');
select is((select array[suspensas_agora, ja_encerradas] from privado.faltas_suspensas_por_pessoa() where usuario_id = pg_temp.id(11)), array[0, 1]::bigint[], 'F4 e a que já passou por isso');
select is((select array[suspensas_agora, ja_encerradas] from privado.faltas_suspensas_por_pessoa() where usuario_id = pg_temp.id(12)), array[0, 1]::bigint[], 'F5 inclusive a que terminou anulada');
select is((select count(*)::int from privado.faltas_suspensas_por_pessoa() where usuario_id in (pg_temp.id(14), pg_temp.id(15), pg_temp.id(16), pg_temp.id(18), pg_temp.id(20))), 0, 'F6 quem não usou a regra não aparece');
select ok(not has_function_privilege('authenticated', 'privado.faltas_suspensas_por_pessoa()', 'execute') and not has_function_privilege('anon', 'privado.faltas_suspensas_por_pessoa()', 'execute')
      and not has_function_privilege('authenticated', 'privado.falta_suspensa(uuid)', 'execute') and not has_function_privilege('authenticated', 'privado.denuncia_que_suspende_falta(uuid)', 'execute'), 'F7 nenhuma das funções é executável pelo app');

select * from finish();
rollback;
