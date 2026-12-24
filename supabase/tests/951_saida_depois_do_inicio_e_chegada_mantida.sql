-- 951_saida_depois_do_inicio_e_chegada_mantida.sql
--
-- Contrato 0.2.130.
--   A  a saída (check-out) só vale do início previsto do turno em diante: antes, 422 fora_da_janela com
--      `details: antes_do_inicio`, e nada é gravado
--   B  o resto da janela não mudou: fim + 60 min, relógio adiantado, conta de demonstração e saída sem chegada
--   C  a chegada boa (dentro do raio e do prazo) não é trocada por um toque longe ou sem posição
--   D  toque bom renova o prazo, e a chegada que já não vale é trocada como antes
--   E  as bordas: 50 e 51 m, e o reenvio de uma saída antecipada gravada antes desta regra
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste';
select set_config('frila.agora', '2027-01-11 20:00:00+00', true);
select plan(31);
update privado.recurso set ligado = true where chave = 'checkin_por_codigo';

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('95100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as
  $$ select set_config('frila.agora', '2027-01-11 ' || em || '+00', true) $$;

-- 1: a casa; 11 a 14: um profissional por turno (31 a 34). A 14 é de demonstração. Turno das 21h às 2h (UTC).
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em, demonstracao)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta ' || n,
       'c951-' || n || '@test.invalid', '1990-01-01', '2026-09-22', now(), n = 14
  from unnest(array[1, 11, 12, 13, 14]) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.88 -15.77)' from generate_series(11, 14) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.id(21), 'Bar 951', '95100000000121', 'food_service', 'Rua Sintética 951', 'POINT(-47.88 -15.77)');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
values (pg_temp.id(22), pg_temp.id(21), (select id from public.funcao order by nome limit 1), '2027-01-11 21:00:00+00', '2027-01-12 02:00:00+00',
        'Rua Sintética 951', 'POINT(-47.88 -15.77)', 15000, 4, false, false, false, 'Gerente', 'urgencia', gen_random_uuid(), pg_temp.id(1),
        '2027-01-10 12:00:00+00', 'publicada');
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select pg_temp.id(200 + n), pg_temp.id(22), 'confirmada', pg_temp.id(100 + n), '2027-01-10 13:00:00+00', '2027-01-11 21:00:00+00', '2027-01-12 02:00:00+00'
  from generate_series(11, 14) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(20 + n), pg_temp.id(200 + n), 15000 from generate_series(11, 14) n;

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
-- O turno do profissional n é o 20 + n.
create function pg_temp.chegar(n int, metros int) returns jsonb language sql as
  $$ select pg_temp.como(n, format('select public.fazer_checkin(%L, %L::int, %L)', pg_temp.id(20 + n), metros, privado.agora())) $$;
create function pg_temp.sair(n int, em timestamptz) returns jsonb language sql as
  $$ select pg_temp.como(n, format('select public.fazer_checkout(%L, null, %L)', pg_temp.id(20 + n), em)) $$;
create function pg_temp.codigo(n int) returns text language sql as
  $$ select case when r ? 'codigo' then 'gerou' else r->>'code' end from pg_temp.como(1, format('select public.gerar_codigo_checkin(%L)', pg_temp.id(20 + n))) r $$;
create function pg_temp.turno(n int) returns public.turno language sql as $$ select t from public.turno t where t.id = pg_temp.id(20 + n) $$;

-- ── A. A saída antes do início ─────────────────────────────────────────────────
select is(pg_temp.sair(11, '2027-01-11 20:00:00+00')->>'code', 'checkin_pendente', 'A1 sem chegada, a recusa continua a de antes');
select is(pg_temp.chegar(11, 20)->>'tipo', 'manual', 'A2 a chegada abre 60 minutos antes, como antes');
select is(pg_temp.sair(11, '2027-01-11 20:00:00+00') - 'message' - 'hint', '{"code": "fora_da_janela", "details": "antes_do_inicio"}'::jsonb, 'A3 sair 60 minutos antes do início: recusado, e o motivo diz por quê');
select pg_temp.agora('20:59:59');
select is(pg_temp.sair(11, '2027-01-11 20:59:59+00')->>'details', 'antes_do_inicio', 'A4 um segundo antes do início: recusado');
select is((pg_temp.turno(11)).checkout_em, null, 'A5 nada foi gravado');
select is((pg_temp.turno(11)).checkout_recebido_em, null, 'A6 nem a hora em que o pedido chegou');
select pg_temp.agora('21:10:00');
select is(pg_temp.sair(11, '2027-01-11 20:50:00+00')->>'details', 'antes_do_inicio', 'A7 toque de antes do início que chega depois (sem rede): recusado');
select pg_temp.agora('21:00:00');
select is((pg_temp.sair(11, '2027-01-11 21:00:00+00')->>'registrado_em')::timestamptz, '2027-01-11 21:00:00+00', 'A8 no início exato: aceito');

-- ── B. O resto da janela ───────────────────────────────────────────────────────
select is((pg_temp.sair(11, '2027-01-11 21:00:00+00')->>'registrado_em')::timestamptz, '2027-01-11 21:00:00+00', 'B1 reenviar devolve a saída gravada');
select is(pg_temp.chegar(12, 20)->>'tipo', 'manual', 'B2 a chegada do segundo turno');
select is(pg_temp.sair(12, '2027-01-11 21:05:00+00')->>'code', 'registro_no_futuro', 'B3 relógio adiantado: a recusa é a de antes');
select set_config('frila.agora', '2027-01-12 03:00:00+00', true);
select is(pg_temp.sair(12, '2027-01-12 03:00:01+00') - 'message' - 'hint', '{"code": "fora_da_janela", "details": null}'::jsonb, 'B4 depois do fim + 60 min: fora_da_janela, sem motivo, como antes');
select is((pg_temp.sair(12, '2027-01-12 03:00:00+00')->>'registrado_em')::timestamptz, '2027-01-12 03:00:00+00', 'B5 fim + 60 min exatos: aceito');
select pg_temp.agora('20:00:00');
select is(pg_temp.chegar(14, 20)->>'tipo', 'manual', 'B6 demonstração: a chegada');
select is((pg_temp.sair(14, '2027-01-11 20:00:00+00')->>'registrado_em')::timestamptz, '2027-01-11 20:00:00+00', 'B7 a conta de demonstração segue isenta da janela');

-- ── C. A chegada boa fica ──────────────────────────────────────────────────────
select pg_temp.agora('20:30:00');
select is(pg_temp.chegar(13, 30)->>'codigo_disponivel', 'true', 'C1 chegada a 30 m: a casa pode gerar o código');
select pg_temp.agora('20:35:00');
select is(pg_temp.chegar(13, 400) - 'registrado_em' - 'turno_id', '{"tipo": "manual", "verificacao": "pendente", "distancia_m": 30, "codigo_exigido": true, "codigo_disponivel": true}'::jsonb, 'C2 novo toque a 400 m: a resposta mantém a chegada boa');
select is(pg_temp.chegar(13, null)->>'distancia_m', '30', 'C3 novo toque sem posição: também');
select is(((pg_temp.turno(13)).checkin_distancia_m, (pg_temp.turno(13)).checkin_recebido_em)::text, (30, '2027-01-11 20:30:00+00'::timestamptz)::text, 'C4 distância e hora gravadas são as da chegada boa: o toque longe não estica o prazo');
select is(pg_temp.codigo(13), 'gerou', 'C5 e a casa gera o código');

-- ── D. Renovar e trocar ────────────────────────────────────────────────────────
select is(pg_temp.chegar(13, 45)->>'distancia_m', '45', 'D1 novo toque dentro do raio renova, mesmo um pouco mais longe');
select is((pg_temp.turno(13)).checkin_recebido_em, '2027-01-11 20:35:00+00'::timestamptz, 'D2 e o prazo recomeça');
select pg_temp.agora('20:50:00');
select is(pg_temp.chegar(13, 400)->>'distancia_m', '45', 'D3 no último segundo do prazo (15 min), a chegada boa ainda fica');
select pg_temp.agora('20:50:01');
select is(pg_temp.chegar(13, 400)->>'distancia_m', '400', 'D4 passado o prazo, vale o toque novo');
select is(pg_temp.codigo(13), 'checkin_pendente', 'D5 e a casa espera nova chegada');
select is((pg_temp.turno(13)).checkin_em, '2027-01-11 20:30:00+00'::timestamptz, 'D6 a hora da primeira chegada não muda em nenhum caso');

-- ── E. As bordas ───────────────────────────────────────────────────────────────
select is(pg_temp.chegar(13, 51)->>'codigo_disponivel', 'false', 'E1 a 51 m, um metro além do raio, a casa ainda não gera o código');
select is(pg_temp.chegar(13, 50)->>'codigo_disponivel', 'true', 'E2 a 50 m exatos, gera');
select is(pg_temp.chegar(13, 51)->>'distancia_m', '50', 'E3 e o toque a 51 m não troca a chegada a 50 m');
-- Saída gravada antes desta regra, 20 minutos antes do início: a janela é conferida antes da repetição, e o reenvio é
-- recusado como qualquer saída antecipada. O que está gravado fica.
update public.turno set checkout_em = '2027-01-11 20:40:00+00', checkout_recebido_em = '2027-01-11 20:40:00+00' where id = pg_temp.id(33);
select is(pg_temp.sair(13, '2027-01-11 20:40:00+00')->>'details', 'antes_do_inicio', 'E4 reenviar uma saída antecipada gravada antes da regra: recusado, com o motivo');
select is(((pg_temp.turno(13)).checkout_em, (pg_temp.turno(13)).checkout_recebido_em)::text, ('2027-01-11 20:40:00+00'::timestamptz, '2027-01-11 20:40:00+00'::timestamptz)::text, 'E5 e a saída gravada continua como estava');

select * from finish();
rollback;
