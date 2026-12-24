-- 965_operacao_encerrar_denuncia.sql
--
-- A equipe encerra uma denúncia analisada (20261224252000).
--   1 casa (21)   2 equipe   3 equipe e da casa   4 já saiu da casa   11 desistiu e denunciou a casa   12 denunciada pela casa, e da equipe
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-12 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-965';
select plan(29);
alter table public.vaga alter column publicado_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('96500000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c965-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 3, 4, 11, 12]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(2)), (pg_temp.id(3)), (pg_temp.id(12));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 965', '96500000000121', 'food_service', 'Rua Sintética 965', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(3), pg_temp.id(21), 'operador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12]) n;
-- 31 turno cumprido; 32 turno do qual a 11 desistiu no dia, com falta.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), ini, ini + interval '5 hours', 'Rua Sintética 965', 'POINT(-47.8822 -15.7942)', 'Plano Piloto',
       15000, 1, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(), pg_temp.id(1), ini - interval '3 days', 'encerrada'
  from (values (31, '2027-01-04 21:00:00+00'::timestamptz), (32, '2027-01-11 21:00:00+00')) v(n, ini);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, falta, profissional_id, confirmado_em)
select pg_temp.id(v.n * 10), g.id, g.inicio_em, g.fim_em, v.estado::public.estado_posicao, v.falta, pg_temp.id(111), g.publicado_em
  from (values (31, 'cumprida', false), (32, 'cancelada', true)) v(n, estado, falta) join public.vaga g on g.id = pg_temp.id(v.n);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m) values
  (pg_temp.id(3100), pg_temp.id(310), 15000, 'verificado', '2027-01-04 21:00:00+00', 'geolocalizado', 20), (pg_temp.id(3200), pg_temp.id(320), 15000, 'nao_verificado', null, null, null);
insert into public.ocorrencia (tipo, posicao_id, usuario_id, autor_id, motivo, criada_em) values ('cancelamento', pg_temp.id(320), pg_temp.id(11), pg_temp.id(11), 'Motivo sintético', '2027-01-11 12:00:00+00');
-- A casa denuncia: 502 só pelo perfil, 504 com o turno e 505 com a chamada. Quem fez a 504 e a 505 já não é da casa.
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, expira_em, chave) values
  (pg_temp.id(41), pg_temp.id(31), pg_temp.id(111), pg_temp.id(21), pg_temp.id(4), 'recusada', '2027-01-04 12:00:00+00', gen_random_uuid());
insert into public.ocorrencia (id, tipo, turno_id, chamada_id, usuario_id, autor_id, motivo, relato, criada_em) values
  (pg_temp.id(504), 'denuncia', pg_temp.id(3100), null, pg_temp.id(11), pg_temp.id(4), 'outro', 'Relato sintético', '2027-01-11 13:00:00+00'),
  (pg_temp.id(505), 'denuncia', null, pg_temp.id(41), pg_temp.id(11), pg_temp.id(4), 'outro', 'Relato sintético', '2027-01-11 13:00:00+00');
insert into public.ocorrencia (id, tipo, turno_id, usuario_id, estabelecimento_id, autor_id, motivo, relato, criada_em) values
  (pg_temp.id(501), 'denuncia', pg_temp.id(3200), null, pg_temp.id(21), pg_temp.id(11), 'assedio', 'Relato sintético', '2027-01-11 13:00:00+00'),
  (pg_temp.id(502), 'denuncia', null, pg_temp.id(12), null, pg_temp.id(1), 'outro', 'Relato sintético', '2027-01-11 13:00:00+00'),
  (pg_temp.id(503), 'suporte', null, null, null, pg_temp.id(11), 'Pedido sintético', null, '2027-01-11 13:00:00+00');
select privado.recalcular_comparecimento(pg_temp.id(111));
create function pg_temp.encerrar(oc int, op int, just text default 'Analisada, caso sintético') returns text language plpgsql as $$
begin
  return (privado.operacao_encerrar_denuncia(pg_temp.id(oc), just, pg_temp.id(op)) ->> 'ja_estava_encerrada');
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
create function pg_temp.taxa() returns numeric language sql as $$ select taxa_comparecimento from public.profissional where id = pg_temp.id(111) $$;
create temp table antes as select (select count(*) from public.notificacao) as avisos, (select count(*) from public.ocorrencia) as linhas;

-- ── A. Quem não encerra, e o que não se encerra ────────────────────────────────
select is(pg_temp.taxa(), 1.000, 'partida: a denúncia aberta suspende a falta');
select is(pg_temp.encerrar(501, 1), 'sem_permissao operador_id', 'A1 a casa denunciada não encerra');
select is(pg_temp.encerrar(501, 11), 'sem_permissao operador_id', 'A2 nem quem denunciou, que não é da equipe');
select is(pg_temp.encerrar(501, 3), 'sem_permissao operador_id', 'A3 nem alguém da equipe que é da casa denunciada');
select is(pg_temp.encerrar(502, 12), 'sem_permissao operador_id', 'A4 nem alguém da equipe que foi denunciado');
select is(pg_temp.encerrar(501, 2, '   '), 'campo_obrigatorio justificativa', 'A5 sem justificativa, não');
select is(pg_temp.encerrar(501, 2, 'Curta'), 'justificativa_insuficiente -', 'A6 justificativa curta, não');
select is(pg_temp.encerrar(503, 2), 'nao_encontrado ocorrencia_id', 'A7 pedido de suporte não é denúncia');
select is(pg_temp.encerrar(599, 2), 'nao_encontrado ocorrencia_id', 'A8 protocolo que não existe');
select is(pg_temp.encerrar(501, 99), 'campo_invalido operador_id', 'A9 operador que não existe');
select is(pg_temp.encerrar(504, 3), 'sem_permissao operador_id', 'A10 nem alguém da equipe que é da casa que denunciou, pelo turno');
select is(pg_temp.encerrar(505, 3), 'sem_permissao operador_id', 'A11 pela chamada');
select is(pg_temp.encerrar(502, 3), 'sem_permissao operador_id', 'A12 ou por ser da mesma casa de quem denunciou, sem turno nem chamada');
select ok((select bool_and(resolvido_em is null) from public.ocorrencia where id in (pg_temp.id(501), pg_temp.id(502), pg_temp.id(504), pg_temp.id(505))) and pg_temp.taxa() = 1.000, 'A13 nada mudou até aqui');

-- ── B. A equipe encerra ────────────────────────────────────────────────────────
select is(pg_temp.encerrar(501, 2), 'false', 'B1 a equipe encerra');
select is((select array[resolvido_em::text, resultado] from public.ocorrencia where id = pg_temp.id(501)), array[privado.agora()::text, 'Denúncia analisada e encerrada pela Equipe Frila.'], 'B2 com a hora e o texto fixo');
select is(pg_temp.taxa(), 0.500, 'B3 a falta que ela suspendia volta a contar');
select ok((select falta from public.posicao where id = pg_temp.id(320)), 'B4 e continua gravada: encerrar não anula');
select is((select count(*)::int from public.ocorrencia where tipo = 'suporte' and autor_id = pg_temp.id(2) and motivo = 'Encerramento da denúncia ' || pg_temp.id(501) || ': Analisada, caso sintético'), 1, 'B5 uma linha de auditoria, com o operador e a justificativa');
select is((select num_nulls(usuario_id, estabelecimento_id, turno_id, posicao_id) from public.ocorrencia where tipo = 'suporte' and autor_id = pg_temp.id(2)), 4, 'B6 que não aponta a casa, o turno nem pessoa alguma');
select is(pg_temp.encerrar(501, 2), 'true', 'B7 repetir responde que já estava encerrada');
select is((select count(*) from public.ocorrencia), (select linhas + 1 from antes), 'B8 e não grava outra linha');
select is((select count(*) from public.notificacao), (select avisos from antes), 'B9 ninguém recebe aviso');

-- ── C. O que cada um lê ────────────────────────────────────────────────────────
create function pg_temp.le(conta int) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(o.tipo || ':' || coalesce(o.resultado, '-') || ':' || o.motivo, ' / ' order by o.criada_em, o.tipo) into r from public.ocorrencia o where o.tipo in ('denuncia', 'suporte');
  reset role;
  return coalesce(r, 'nada');
end $$;
select ok(pg_temp.le(11) like '%Denúncia analisada e encerrada pela Equipe Frila.%' and pg_temp.le(11) !~ 'caso sintético|Encerramento', 'C1 quem denunciou lê o texto fixo, e não a justificativa');
select ok(pg_temp.le(1) !~ 'assedio|Encerramento|caso sintético', 'C2 a casa não lê a denúncia nem o encerramento');
select ok(not has_function_privilege('authenticated', 'privado.operacao_encerrar_denuncia(uuid,text,uuid)', 'execute')
      and not has_function_privilege('anon', 'privado.operacao_encerrar_denuncia(uuid,text,uuid)', 'execute'), 'C3 o app não executa a operação');
select ok(not has_function_privilege('authenticated', 'privado.tem_relacao_com_a_denuncia(uuid,uuid)', 'execute')
      and not has_function_privilege('anon', 'privado.tem_relacao_com_a_denuncia(uuid,uuid)', 'execute'), 'C4 nem a conferência de relação com o caso');

-- ── D. Quem não tem relação com o caso encerra as da casa também ───────────────
select is(array[pg_temp.encerrar(502, 2), pg_temp.encerrar(504, 2), pg_temp.encerrar(505, 2)], array['false', 'false', 'false'], 'D1 a equipe encerra as três que a casa fez');
select is(pg_temp.encerrar(504, 3), 'sem_permissao operador_id', 'D2 e a recusa vale também para a denúncia já encerrada');
select * from finish();
rollback;
