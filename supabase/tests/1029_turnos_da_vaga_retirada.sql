-- 1029_turnos_da_vaga_retirada.sql
--
-- O que acontece com os turnos quando o texto da vaga é retirado (20261225384000): com o problema no endereço, o turno que não
-- começou é cancelado, na vaga e nas cópias, sem reabrir e sem falta; o que está em andamento continua. Ids `10290000`, só
-- dados sintéticos.
begin;
-- O relógio de teste (frila.agora) só vale com o ambiente marcado como de teste.
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1029';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(39);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10290000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1029.invalid', now(), now(), false, false
  from unnest(array[1, 3, 11, 12, 14, 15, 16]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1029.invalid', '+55619990029' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 11, 12, 14, 15, 16]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 14, 15, 16]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1029', '99999999999900', 'food_service', 'Rua Sintética 1029', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');

-- 31 é a vaga denunciada; 32 e 33 são cópias (republicação, mesmo texto), a 33 já em andamento; 34 é outra vaga da casa.
create function pg_temp.vaga(n int, origem int, inicio timestamptz, fim timestamptz, lugares int, texto text) returns void language sql as $$
  insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
    inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em,
    republicada_de)
  values (pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), inicio, fim,
    'Rua Sintética 1029, casa 7', 'POINT(-47.9000 -15.8000)', 'Plano Piloto', 15000, lugares, true, false, false, 'Recebe Sintético', texto,
    'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00', case when origem is not null then pg_temp.id(origem) end);
$$;
select pg_temp.vaga(31, null, '2027-01-12 22:00+00', '2027-01-13 03:00+00', 3, 'Texto sintético');
select pg_temp.vaga(32, 31, '2027-01-13 22:00+00', '2027-01-14 03:00+00', 1, 'Texto sintético');
select pg_temp.vaga(33, 32, '2027-01-11 10:00+00', '2027-01-11 15:00+00', 1, 'Texto sintético');
select pg_temp.vaga(34, null, '2027-01-15 22:00+00', '2027-01-16 03:00+00', 1, 'Outro texto sintético');

insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(p), v.id, v.inicio_em, v.fim_em, case when prof is null then 'aberta' else 'confirmada' end::public.estado_posicao,
       case when prof is not null then pg_temp.id(100 + prof) end, case when prof is not null then '2027-01-10 13:00+00'::timestamptz end
  from (values (331, 31, 11), (332, 31, 12), (333, 31, null), (334, 32, 11), (335, 33, 15), (336, 34, 12)) t (p, vaga, prof)
  join public.vaga v on v.id = pg_temp.id(t.vaga);
update public.vaga set estado = 'preenchida' where id in (pg_temp.id(32), pg_temp.id(33), pg_temp.id(34));
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao)
select pg_temp.id(p + 100), pg_temp.id(p), 15000, 'pendente' from unnest(array[331, 332, 334, 335, 336]) p;
insert into public.candidatura (id, posicao_id, profissional_id, estado)
values (pg_temp.id(51), pg_temp.id(333), pg_temp.id(114), 'pendente');

select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(16), 'role', 'authenticated')::text, true);
create temp table d as select public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => pg_temp.id(21), motivo => 'violencia_mulher',
  relato => 'Relato sintético do caso de teste', chave => gen_random_uuid(), conteudo => 'texto_vaga', vaga_id => pg_temp.id(31), parece_menor => 'nao') as r;
select set_config('request.jwt.claims', '{}', true);
create function pg_temp.oc() returns uuid language sql as $$ select (r ->> 'ocorrencia_id')::uuid from d $$;
create function pg_temp.esc() returns uuid language sql as
  $$ select id from privado.conteudo_escondido where conteudo = 'texto_vaga' and referencia = pg_temp.id(31) and devolvido_em is null $$;
create function pg_temp.posicoes() returns text language sql as $$
  select string_agg((right(id::text, 3)) || ':' || estado || case when falta then ':falta' else '' end, ' ' order by id)
    from public.posicao where vaga_id in (select pg_temp.id(n) from unnest(array[31, 32, 33, 34]) n)
$$;
create function pg_temp.vagas() returns text language sql as $$
  select string_agg((right(id::text, 2)) || ':' || estado, ' ' order by id) from public.vaga where estabelecimento_id = pg_temp.id(21)
$$;
create function pg_temp.avisos() returns text language sql as $$
  select coalesce(string_agg(quem || '=' || n, ' ' order by quem), 'nenhum') from (
    select right(usuario_id::text, 2)::int as quem, count(*) as n from public.notificacao
     where tipo = 'cancelamento' and usuario_id in (select pg_temp.id(i) from unnest(array[1, 3, 11, 12, 14, 15, 16]) i)
     group by 1) x
$$;
create function pg_temp.partida() returns text language sql as
  $$ select pg_temp.posicoes() || ' | ' || pg_temp.vagas() || ' | ' || pg_temp.avisos() $$;
create temp table antes as select pg_temp.partida() as s;

-- ── A. A fila: o horário do turno que começa antes do prazo ──────────────────
select is((select count(*)::int from privado.vagas_do_registro(pg_temp.esc())), 3, 'A0 partida: o registro guarda a vaga e as duas cópias');
select is(privado.turno_antes_da_decisao(pg_temp.oc(), '2027-01-14 00:00+00'), '2027-01-12 22:00+00'::timestamptz,
  'A1 o primeiro turno que ainda vai começar, antes do prazo');
select is(privado.turno_antes_da_decisao(pg_temp.oc(), '2027-01-12 12:00+00'), null, 'A2 turno que começa depois do prazo não passa o caso à frente');
savepoint fila;
update public.posicao set estado = 'cancelada' where id in (pg_temp.id(331), pg_temp.id(332));
select is(privado.turno_antes_da_decisao(pg_temp.oc(), '2027-01-14 00:00+00'), '2027-01-13 22:00+00'::timestamptz, 'A3 conta também o turno da cópia');
rollback to savepoint fila;

-- ── B. A prévia diz quantos e não muda nada ──────────────────────────────────
create function pg_temp.decidir(no_endereco text, codigo text default null) returns jsonb language sql as $$
  select set_config('frila.problema_no_endereco', no_endereco, true);
  select privado.operacao_decidir_denuncia(pg_temp.oc(), 'retirar', 'O texto não segue as regras', pg_temp.id(3), '{}', codigo, false, 'ofensa');
$$;
create temp table previa as select pg_temp.decidir('sim') as v;
select is((select v -> 'turnos_da_vaga' from previa), '{"cancelados": 3, "a_comecar": 0, "em_andamento": 1, "o_que_fazer": "Turno em andamento, ou com a chegada já marcada, não é cancelado: fale agora com o profissional e com a casa e, se houver risco, diga para não ir ou sair do local. Depois do turno, confira se ficou falta e anule à mão."}'::jsonb,
  'B1 a prévia conta os cancelados e o que está em andamento');
select is(pg_temp.partida(), (select s from antes), 'B2 e não cancela nem avisa ninguém');

-- ── C. Problema no endereço: cancela o que não começou ───────────────────────
savepoint decidir;
create temp table feito as select pg_temp.decidir('sim', (select v ->> 'confirmacao' from previa)) as v;
select is((select v -> 'turnos_da_vaga' ->> 'cancelados' from feito), '3', 'C1 a decisão confirmada cancela os três turnos');
select is(pg_temp.posicoes(), '331:cancelada 332:cancelada 333:cancelada 334:cancelada 335:confirmada 336:confirmada',
  'C2 sem falta, sem posição nova; em andamento e outra vaga ficam como estavam');
select is(pg_temp.vagas(), '31:cancelada 32:cancelada 33:preenchida 34:preenchida', 'C3 a vaga e a cópia futura são recolhidas');
select is((select estado::text from public.candidatura where id = pg_temp.id(51)), 'retirada', 'C4 a candidatura pendente é retirada');
select is(pg_temp.avisos(), '1=2 11=2 12=1 14=1',
  'C5 um aviso por turno a quem trabalha; a casa, um por horário; o turno em andamento não avisa');
select is((select count(*)::int from (select 1 from public.notificacao where tipo = 'cancelamento'
             group by usuario_id, referencia_id having count(*) > 1) x), 0, 'C6 nenhum aviso repetido');
select is((select string_agg(distinct motivo || ' · ' || right(autor_id::text, 1), ', ') from public.ocorrencia
             where tipo = 'cancelamento' and posicao_id in (pg_temp.id(331), pg_temp.id(332), pg_temp.id(334))),
  'vaga retirada pela equipe · 3', 'C7 o motivo gravado é o da equipe, e o autor é quem decidiu');
select is((select turnos_cancelados from privado.conteudo_escondido where id = pg_temp.esc()), 3, 'C8 o registro guarda quantos turnos saíram');
select is(privado.dados_do_email_da_decisao('decisao_conteudo', pg_temp.esc()) ->> 'turnos_cancelados', 'true',
  'C9 o e-mail da decisão a quem publicou sabe que houve cancelamento');

-- O que os dois lados leem. A equipe entrar depois na casa não faz o cancelamento virar "a casa cancelou".
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(3), pg_temp.id(21), 'operador');
select is(privado.cancelamento_da_posicao(pg_temp.id(331)) - 'cancelada_em', '{"causa": "outro", "falta": false, "motivo": null}'::jsonb,
  'C10 o profissional lê outro, sem texto');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(1), 'role', 'authenticated')::text, true);
select is(jsonb_path_query_first(public.painel_estabelecimento(pg_temp.id(21), '2027-01-01+00', '2027-02-01+00'),
            '$.** ? (@.id == $p).cancelamento', jsonb_build_object('p', pg_temp.id(331))) - 'cancelada_em',
  '{"causa": "outro", "falta": false, "motivo": null}'::jsonb, 'C11 a casa também: não é a casa que cancelou');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(11), 'role', 'authenticated')::text, true);
create temp table d2 as select public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => pg_temp.id(21), motivo => 'violencia_mulher',
  relato => 'Outro relato sintético', chave => gen_random_uuid(), turno_id => pg_temp.id(431), conteudo => 'motivo_cancelamento') as r;
select set_config('request.jwt.claims', '{}', true);
select is((select motivo from public.ocorrencia where tipo = 'cancelamento' and posicao_id = pg_temp.id(331)), 'vaga retirada pela equipe',
  'C12 o código do servidor não é escondido como texto de alguém');

delete from public.membro_estabelecimento where usuario_id = pg_temp.id(3);

-- Decidir de novo não repete nada.
select set_config('frila.problema_no_endereco', 'sim', true);
select is(privado.aplicar_decisao(pg_temp.oc(), 'retirar', 'O texto não segue as regras', pg_temp.id(3), '{}', false, 'ofensa') ->> 'ja_estava_decidida',
  'true', 'C13 a segunda decisão já estava feita');
select is(pg_temp.avisos(), '1=2 11=2 12=1 14=1', 'C14 e não manda outro aviso');

-- ── D. O turno em andamento: ninguém leva falta porque o ponto foi para o centro ──
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(15), 'role', 'authenticated')::text, true);
select is(public.fazer_checkin(pg_temp.id(435), 5000, privado.agora()) ->> 'verificacao', 'pendente',
  'D1 a chegada longe do ponto é aceita, à espera da casa');
select set_config('frila.agora', '2027-01-11 15:00:00+00', true);
select is(public.fazer_checkout(pg_temp.id(435), 5000, privado.agora()) ->> 'turno_id', pg_temp.id(435)::text, 'D2 a saída longe do ponto também');
select set_config('request.jwt.claims', '{}', true);
select set_config('frila.agora', '2027-01-13 12:00:00+00', true);
select privado.fechar_turnos_passados();
select is((select estado::text || ' ' || falta::text from public.posicao where id = pg_temp.id(335)), 'cumprida false',
  'D3 o turno fecha como cumprido, sem falta');
rollback to savepoint decidir;

-- ── I. Quem já chegou antes da hora ──────────────────────────────────────────
update public.turno set checkin_em = privado.agora(), checkin_recebido_em = privado.agora(), checkin_tipo = 'manual' where id = pg_temp.id(432);
create temp table previa_chegou as select pg_temp.decidir('sim') as v;
create temp table feito_chegou as select pg_temp.decidir('sim', (select v ->> 'confirmacao' from previa_chegou)) as v;
select is((select (v -> 'turnos_da_vaga') - 'o_que_fazer' from feito_chegou), '{"cancelados": 2, "a_comecar": 0, "em_andamento": 2}'::jsonb,
  'I1: quem já chegou conta como em andamento');
select is(pg_temp.posicoes(), '331:cancelada 332:confirmada 333:cancelada 334:cancelada 335:confirmada 336:confirmada',
  'I2: e não é cancelado; o lugar vazio da vaga dele fecha');
select is(pg_temp.vagas(), '31:preenchida 32:cancelada 33:preenchida 34:preenchida', 'I3: a vaga de quem chegou não sai');
select is(pg_temp.avisos(), '1=2 11=2 14=1', 'I4: a quem chegou não vai aviso de cancelamento');
select matches((select v -> 'turnos_da_vaga' ->> 'o_que_fazer' from feito_chegou), 'chegada já marcada', 'I5: a equipe é mandada falar com os dois lados');
rollback to savepoint decidir;

-- ── E. Sem problema no endereço, nada é cancelado ────────────────────────────
create temp table previa_nao as select pg_temp.decidir('nao') as v;
create temp table feito_nao as select pg_temp.decidir('nao', (select v ->> 'confirmacao' from previa_nao)) as v;
select is((select (v -> 'turnos_da_vaga') - 'o_que_fazer' from feito_nao), '{"cancelados": 0, "a_comecar": 3, "em_andamento": 1}'::jsonb,
  'E1 a resposta diz quantos turnos há');
select matches((select v -> 'turnos_da_vaga' ->> 'o_que_fazer' from feito_nao), 'continuam confirmados', 'E2 e que continuam confirmados');
select is(pg_temp.partida(), (select s from antes), 'E3 turnos, vagas e avisos como estavam');
select is(privado.dados_do_email_da_decisao('decisao_conteudo', pg_temp.esc()) ->> 'turnos_cancelados', null,
  'E4 o e-mail não fala em cancelamento');
rollback to savepoint decidir;

-- ── F. Manter não mexe em turno ──────────────────────────────────────────────
create temp table feito_manter as select privado.aplicar_decisao(pg_temp.oc(), 'manter', 'O texto está dentro das regras', pg_temp.id(3), '{}', false, null) as v;
select is((select v -> 'turnos_da_vaga' from feito_manter), null, 'F1 mantido, a resposta não fala em turno');
select is(pg_temp.partida(), (select s from antes), 'F2 e nada muda');
rollback to savepoint decidir;

-- ── G. Caso separado: nada é cancelado e ninguém é avisado ───────────────────
select set_config('privado.guarda_menor', 'on', true);
create temp table feito_menor as select privado.aplicar_decisao(pg_temp.oc(), 'retirar', 'o texto traz dados de uma criança ou de um adolescente',
  pg_temp.id(3), '{}', false, 'crianca') as v;
select set_config('privado.guarda_menor', '', true);
select is((select (v -> 'turnos_da_vaga') - 'o_que_fazer' from feito_menor), '{"cancelados": 0, "a_comecar": 3, "em_andamento": 1}'::jsonb,
  'G1 a equipe vê quantos turnos há');
select matches((select v -> 'turnos_da_vaga' ->> 'o_que_fazer' from feito_menor), 'Primeiro siga o roteiro do caso separado. Só depois fale .* sem dizer o motivo',
  'G2 primeiro o roteiro, e só depois o contato, sem o motivo');
select doesnt_match((select v -> 'turnos_da_vaga' ->> 'o_que_fazer' from feito_menor), 'fale agora', 'G2b nada manda falar antes do roteiro');
select is(pg_temp.partida(), (select s from antes), 'G3 ninguém é avisado e nada é cancelado');
rollback to savepoint decidir;

select ok(not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r,
    unnest(array['privado.turnos_da_vaga_retirada(uuid,uuid)', 'privado.turno_antes_da_decisao(uuid,timestamptz)']) f
    where has_function_privilege(r, f, 'execute')), 'H1 as funções novas não se chamam de fora');

select * from finish();
rollback;
