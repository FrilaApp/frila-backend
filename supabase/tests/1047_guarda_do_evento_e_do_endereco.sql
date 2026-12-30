-- 1047_guarda_do_evento_e_do_endereco.sql
--
-- Ids `10470000`, só dados sintéticos.
begin;
-- O relógio de teste (frila.agora) só vale com o ambiente marcado como de teste.
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1047';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
-- O envio do alerta sai na hora, e a função de e-mail o confirma (20261225410000).
create function pg_temp.envia() returns trigger language plpgsql as $$
begin
  perform privado.confirmar_aviso_de_apagamento(new.message ->> 'codigo');
  return null;
end $$;
create trigger envio_na_hora after insert on pgmq.q_email for each row
  when (new.message ->> 'codigo' like 'apagamento_em_7_dias_%') execute function pg_temp.envia();
select plan(13);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10470000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1047.invalid', now(), now(), false, false
  from unnest(array[1, 3, 12, 13, 21, 22, 23]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1047.invalid', '+5561999047' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 12, 13, 21, 22, 23]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n from unnest(array[1, 3, 12, 13, 21, 22, 23]) n where n > 9;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1047', '99999999999900', 'food_service', 'Rua Sintética 1047', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
-- Evento 90: 31, 32 e 34 no endereço do evento, com textos diferentes. Evento 91: 41. A 31 e a 41 tiveram turno.
-- A 36, também do evento 90, tem outro endereço: a publicação não faz isso (a escala usa um endereço só). Ela existe para que
-- a denúncia e a ordem sobre ela não entrem em registro nenhum, e só a conferência do evento possa segurar o nome e o local.
insert into public.evento (id, estabelecimento_id, nome, data, local, chave, vagas) values
  (pg_temp.id(90), pg_temp.id(21), 'Evento Sintético A', '2027-01-12', 'Rua Sintética 1047, casa 7', gen_random_uuid(), array[pg_temp.id(31), pg_temp.id(32), pg_temp.id(34), pg_temp.id(36)]),
  (pg_temp.id(91), pg_temp.id(21), 'Evento Sintético B', '2027-01-12', 'Rua Sintética 1047, galpão 2', gen_random_uuid(), array[pg_temp.id(41)]);
insert into public.vaga (id, estabelecimento_id, evento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), pg_temp.id(ev), (select id from public.funcao where nome = 'garçom'),
       '2027-01-12 21:00+00', '2027-01-13 02:00+00', local, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false,
       'Recebe Sintético', obs, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from (values (31, 90, 'Rua Sintética 1047, casa 7', 'Texto sintético um'), (32, 90, 'Rua Sintética 1047, casa 7', 'Texto sintético dois'),
               (34, 90, 'Rua Sintética 1047, casa 7', 'Texto sintético três'), (41, 91, 'Rua Sintética 1047, galpão 2', 'Texto sintético quatro'),
               (36, 90, 'Rua Sintética 1047, sala 2', 'Texto sintético seis')) x (v, ev, local, obs);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(331), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(112), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(431), pg_temp.id(331), 15000, 'pendente');
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(341), pg_temp.id(41), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(113), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(441), pg_temp.id(341), 15000, 'pendente');
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(336), pg_temp.id(36), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(122), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(436), pg_temp.id(336), 15000, 'pendente');
create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int, conteudo text, motivo text, vaga int) returns uuid
language plpgsql as $$
declare
  r jsonb;
  -- Os ids antes de trocar de papel: o `authenticated` não executa as funções de apoio.
  v_alvo uuid := pg_temp.id(alvo);
  v_vaga uuid := pg_temp.id(vaga);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => v_alvo, motivo => motivo, relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, vaga_id => v_vaga, parece_menor => 'nao',
    papel => case when motivo = 'conteudo_intimo' then 'outra_pessoa' end);
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create function pg_temp.decide(oc uuid, decisao text default 'retirar') returns uuid language sql as $$
  select privado.aplicar_decisao(oc, decisao, case when decisao = 'retirar' then 'O texto não segue as regras' else 'O texto está dentro das regras' end, pg_temp.id(3), '{}', false,
                                 case when decisao = 'retirar' then 'ofensa' end);
  select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = oc;
$$;
create temp table caso (k text primary key, oc uuid, esc uuid);
insert into caso (k, oc) values ('turno', pg_temp.denuncia(21, 'estabelecimento', 21, 'texto_vaga', 'violencia_mulher', 41)),
                                ('nao', pg_temp.denuncia(22, 'estabelecimento', 21, 'texto_vaga', 'violencia_mulher', 31)),
                                ('sim', pg_temp.denuncia(23, 'estabelecimento', 21, 'texto_vaga', 'violencia_mulher', 32));
set local frila.problema_no_endereco = 'nao';
update caso set esc = pg_temp.decide(oc) where k in ('turno', 'nao');
set local frila.problema_no_endereco = 'sim';
update caso set esc = pg_temp.decide(oc) where k = 'sim';
-- Quantos eventos do registro ainda têm o campo.
create function pg_temp.evento(k text, campo text) returns integer language sql as $$
  select count(*)::int from privado.conteudo_escondido e join caso c on c.esc = e.id
   cross join lateral jsonb_array_elements(coalesce(e.original -> 'eventos', '[]')) x where c.k = evento.k and x ? campo
$$;
create function pg_temp.endereco(vaga int) returns text language sql as
  $$ select coalesce((select concat_ws(' · ', local, case when ponto is not null then 'ponto' end)
                        from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(vaga)), '') $$;
select pg_temp.agora('2027-07-04 12:00:00');
select privado.vigiar_contestacoes();
select pg_temp.agora('2027-07-12 12:00:00');

-- ── A. O que está em aberto segura o nome e o local ──────────────────────────
savepoint turno_aberto;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(334), pg_temp.id(34), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(121), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(434), pg_temp.id(334), 15000, 'pendente');
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, motivo, relato)
values (pg_temp.id(801), 'denuncia', pg_temp.id(434), pg_temp.id(21), 'outro', 'Relato sintético sobre o turno');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.evento('nao', 'nome') || ' ' || pg_temp.evento('nao', 'local'), '1 1',
  'A1: denúncia aberta sobre um turno de outra vaga do evento segura o nome e o local');
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.id(801);
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.evento('nao', 'nome') || ' ' || pg_temp.evento('nao', 'local'), '0 0', 'A2: encerrada, saem');
rollback to savepoint turno_aberto;
savepoint ordem;
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('vaga', pg_temp.id(34), 'Ofício sintético 1047', array['vaga'], pg_temp.id(3));
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.evento('nao', 'nome') || ' ' || pg_temp.evento('nao', 'local'), '1 1', 'A3: pedido de autoridade em aberto também segura');
rollback to savepoint ordem;

-- Só a conferência do evento: o registro é processado (o endereço da 31 sai) e mesmo assim o nome e o local ficam.
savepoint so_denuncia;
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, motivo, relato)
values (pg_temp.id(802), 'denuncia', pg_temp.id(436), pg_temp.id(21), 'outro', 'Relato sintético sobre o turno da vaga de outro endereço');
select privado.apagar_conteudo_retirado_vencido();
select is(concat_ws(' | ', pg_temp.evento('nao', 'nome'), pg_temp.evento('nao', 'local'), pg_temp.endereco(31)), '1 | 1 | ',
  'A6: a denúncia aberta, sozinha, segura o nome e o local');
rollback to savepoint so_denuncia;
savepoint so_ordem;
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('vaga', pg_temp.id(36), 'Ofício sintético 1047 B', array['vaga'], pg_temp.id(3));
select privado.apagar_conteudo_retirado_vencido();
select is(concat_ws(' | ', pg_temp.evento('nao', 'nome'), pg_temp.evento('nao', 'local'), pg_temp.endereco(31)), '1 | 1 | ',
  'A7: o pedido de autoridade em aberto, sozinho, também segura');
rollback to savepoint so_ordem;

-- A contestação de outro conteúdo de uma vaga do evento: o motivo do cancelamento de um turno.
savepoint contestado;
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.vaga (id, estabelecimento_id, evento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
  posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
values (pg_temp.id(35), pg_temp.id(21), pg_temp.id(90), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
  'Rua Sintética 1047, casa 7', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe Sintético', 'Texto sintético cinco',
  'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00');
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(335), pg_temp.id(35), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(121), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(435), pg_temp.id(335), 15000, 'pendente');
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb; v_claims text := jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text;
begin
  perform set_config('request.jwt.claims', v_claims, true);
  set local role authenticated;
  execute sql into r;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;
select pg_temp.como(1, format('select to_jsonb(public.cancelar_vaga(%L, %L))', pg_temp.id(35), 'Motivo sintético que expõe')) \g /dev/null
create temp table motivo as select (pg_temp.como(21, format('select public.denunciar(alvo_tipo => %L, alvo_id => %L, motivo => %L, relato => %L,
    chave => gen_random_uuid(), conteudo => %L, turno_id => %L, parece_menor => %L)', 'estabelecimento', pg_temp.id(21), 'violencia_mulher',
  'Relato sintético sobre o motivo do cancelamento', 'motivo_cancelamento', pg_temp.id(435), 'nao')) ->> 'ocorrencia_id')::uuid as oc;
select pg_temp.decide((select oc from motivo)) \g /dev/null
select pg_temp.agora('2027-07-12 12:00:00');
select privado.operacao_marcar_contestacao((select oc from motivo), 'em_analise', 'Contestação sintética do teste', pg_temp.id(3)) \g /dev/null
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.evento('nao', 'nome') || ' ' || pg_temp.evento('nao', 'local'), '1 1',
  'A4: contestação sem resposta do motivo de um cancelamento segura o nome e o local do evento');
select privado.operacao_marcar_contestacao((select oc from motivo), 'respondida', 'Contestação sintética respondida', pg_temp.id(3)) \g /dev/null
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.evento('nao', 'nome') || ' ' || pg_temp.evento('nao', 'local'), '0 0', 'A5: respondida, saem');
rollback to savepoint contestado;

-- ── B. Só o turno no prazo ───────────────────────────────────────────────────
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.evento('turno', 'nome'), 0, 'B1: o turno no prazo não segura o nome do evento');
-- O ponto exato só vai para a guarda quando o problema é no endereço: aqui ele segue na vaga.
select is(concat_ws(' | ', pg_temp.evento('turno', 'local'), pg_temp.endereco(41),
            (select extensions.st_equals(ponto::extensions.geometry, 'SRID=4326;POINT(-47.8822 -15.7942)'::extensions.geometry)::text
               from public.vaga where id = pg_temp.id(41))),
  '1 | Rua Sintética 1047, galpão 2 | true',
  'B2: e segura o local e o endereço quando ninguém apontou problema nele, com o ponto na vaga');

-- ── C. O "sim" de um registro vence o "não" do outro ─────────────────────────
select is(pg_temp.endereco(31), '', 'C1: apontado no mesmo evento, o endereço da própria vaga sai, com o ponto, mesmo com turno');
select is(pg_temp.evento('nao', 'nome') || ' ' || pg_temp.evento('nao', 'local'), '0 0', 'C2: e o nome e o local do evento também');
select is(pg_temp.endereco(32), '', 'C3: o da vaga apontada sai como sempre');

select ok(not exists (select 1 from unnest(array['anon', 'authenticated']) r,
    unnest(array['privado.endereco_apontado(uuid)', 'privado.fica_pelo_turno(uuid, boolean)', 'privado.evento_apontado(uuid)',
                 'privado.evento_com_pendencia(uuid)']) f
    where has_function_privilege(r, f, 'execute')), 'D1: nada disso se chama de fora');

select * from finish();
rollback;
