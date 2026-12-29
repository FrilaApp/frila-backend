-- 1030_endereco_igual_e_reservas_da_guarda.sql
--
-- O que sai junto do endereço denunciado e o que segura o apagamento (20261225385000). Ids `10300000`, só dados sintéticos.
begin;
-- O relógio de teste (frila.agora) só vale com o ambiente marcado como de teste.
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1030';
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
select plan(34);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10300000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 é da casa, 3 é da equipe; 11 se candidatou antes da denúncia, 12 depois, 13 tem turno; 21 e 22 denunciam.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1030.invalid', now(), now(), false, false
  from unnest(array[1, 3, 11, 12, 13, 21, 22, 23, 24]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1030.invalid', '+55619990030' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 11, 12, 13, 21, 22, 23, 24]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 21, 22, 23, 24]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1030', '99999999999900', 'food_service', 'Rua Sintética 1030', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
-- 31 a 33 são do mesmo evento: 32 tem o mesmo endereço da 31 e outro texto; 33, outro endereço. 34 é solta, com o mesmo
-- endereço escrito com outra caixa. 41 é solta: o texto sai pela mão da equipe antes da denúncia.
insert into public.evento (id, estabelecimento_id, nome, data, local, chave, vagas)
values (pg_temp.id(90), pg_temp.id(21), 'Evento Sintético 1030', '2027-01-12', 'Rua Sintética 1030, casa 7', gen_random_uuid(),
        array[pg_temp.id(31), pg_temp.id(32), pg_temp.id(33)]);
create function pg_temp.vaga(n int, evento int, onde text, obs text, traje text default null, origem int default null) returns void language sql as $$
  insert into public.vaga (id, estabelecimento_id, evento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
    posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, traje, modo, estado, chave_cliente,
    publicado_por, publicado_em, republicada_de)
  values (pg_temp.id(n), pg_temp.id(21), pg_temp.id(evento), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00',
    '2027-01-13 02:00+00', onde, 'POINT(-47.9000 -15.8000)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe Sintético', obs, traje,
    'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00', pg_temp.id(origem))
$$;
select pg_temp.vaga(31, 90, 'Rua Sintética 1030, casa 7', 'Texto sintético que expõe'),
       pg_temp.vaga(32, 90, 'Rua Sintética 1030, casa 7', 'Outro texto sintético', 'camisa preta'),
       pg_temp.vaga(33, 90, 'Rua Sintética 1030, sala 2', 'Terceiro texto sintético'),
       pg_temp.vaga(34, null, 'rua sintética 1030,  casa 7', 'Texto solto sintético'),
       pg_temp.vaga(41, null, 'Rua Sintética 1030, fundos', 'Quinto texto sintético');
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(332), pg_temp.id(32), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'aberta', null, null),
       (pg_temp.id(333), pg_temp.id(32), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(113), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(433), pg_temp.id(333), 15000, 'pendente');
insert into public.candidatura (posicao_id, profissional_id, criada_em)
values (pg_temp.id(332), pg_temp.id(111), '2027-01-10 14:00+00'), (pg_temp.id(332), pg_temp.id(112), '2027-01-11 13:00+00');

create function pg_temp.denuncia(conta int, vaga int) returns uuid language plpgsql as $$
declare
  r jsonb;
  v_casa uuid := pg_temp.id(21);
  v_vaga uuid := pg_temp.id(vaga);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => v_casa, motivo => 'violencia_mulher',
    relato => 'Relato sintético do caso de teste', chave => gen_random_uuid(), conteudo => 'texto_vaga', vaga_id => v_vaga, parece_menor => 'nao');
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
-- 'exato' ou 'centro', no ponto da vaga e no que quem não confirmou vê.
create function pg_temp.ponto(n int) returns text language sql as $$
  select case when extensions.st_equals(v.ponto::extensions.geometry, 'SRID=4326;POINT(-47.9000 -15.8000)'::extensions.geometry) then 'exato' else 'centro' end
      || '/' || case when v.mostra_endereco and extensions.st_equals(v.ponto_publico::extensions.geometry, v.ponto::extensions.geometry) then 'aberto' else 'centro' end
    from public.vaga v where v.id = pg_temp.id(n)
$$;
create function pg_temp.vaga_texto(n int) returns text language sql as
  $$ select concat_ws('|', local, traje, observacoes) from public.vaga where id = pg_temp.id(n) $$;
create function pg_temp.no_arquivo(conta int, chave text) returns text language sql as $$
  select x -> 'vaga' ->> 'local' from jsonb_array_elements(privado.meus_dados(pg_temp.id(conta)) -> chave) x
   where x -> 'vaga' ->> 'id' = pg_temp.id(32)::text limit 1
$$;

-- O texto da 41 sai pela mão da equipe, e só depois vem a denúncia: dela sai só o endereço.
select privado.operacao_moderar_texto(pg_temp.id(41), 'ocultar', 'ensaio da prova', pg_temp.id(3));
create temp table d as select pg_temp.denuncia(21, 31) as oc, pg_temp.denuncia(22, 41) as oc41;

-- ── A. O mesmo endereço em outro texto ───────────────────────────────────────
select is(pg_temp.vaga_texto(32), 'Texto não disponível|camisa preta|Outro texto sintético',
  'A1: da vaga do mesmo evento com o mesmo endereço sai o endereço, e o resto do texto fica');
select is(pg_temp.vaga_texto(33), 'Rua Sintética 1030, sala 2|Terceiro texto sintético', 'A2: de outro endereço, nada sai');
select is(pg_temp.vaga_texto(34), 'rua sintética 1030,  casa 7|Texto solto sintético', 'A3: solta na casa, fica para o aviso');
select is(pg_temp.ponto(32), 'exato/centro', 'A4: sem decisão, quem não confirmou vê só o centro também nela');

-- ── B. O arquivo de dados ────────────────────────────────────────────────────
select is(concat_ws(' · ', pg_temp.no_arquivo(11, 'candidaturas'), pg_temp.no_arquivo(13, 'turnos'), pg_temp.no_arquivo(1, 'turnos')),
  'Rua Sintética 1030, casa 7 · Rua Sintética 1030, casa 7 · Rua Sintética 1030, casa 7',
  'B1: quem se candidatou ou teve turno antes, e a casa, recebem o endereço como era');
select ok(pg_temp.no_arquivo(12, 'candidaturas') in ('Texto não disponível', 'Endereço após a confirmação'),
  'B2: quem se candidatou depois de ele sair não o recebe');

-- ── C. O ponto segue a origem ────────────────────────────────────────────────
select pg_temp.vaga(35, null, 'Rua Sintética 1030, outra', 'Sexto texto sintético', null, 31);
select is(pg_temp.ponto(35), 'exato/centro', 'C1: vaga republicada da denunciada nasce com o ponto reservado');

select throws_like(format('select privado.operacao_moderar_texto(%L, %L, %L, %L)', pg_temp.id(41), 'reexibir', 'ensaio da prova', pg_temp.id(3)),
  '%conteudo_em_denuncia%', 'E1: vaga que entrou só pelo endereço não se reexibe sem decisão');

create function pg_temp.decide(oc uuid, decisao text) returns jsonb language sql as $$
  select privado.aplicar_decisao(oc, decisao, case when decisao = 'retirar' then 'O texto não segue as regras' else 'O texto está dentro das regras' end,
                                 pg_temp.id(3), '{}', false, case when decisao = 'retirar' then 'ofensa' end)
$$;
set local frila.problema_no_endereco = 'sim';
savepoint antes;
select pg_temp.decide((select oc from d), 'manter');
select is(pg_temp.vaga_texto(32) || ' · ' || pg_temp.ponto(32) || ' · ' || pg_temp.ponto(35),
  'Rua Sintética 1030, casa 7|camisa preta|Outro texto sintético · exato/aberto · exato/aberto', 'A5: mantido, o endereço e o ponto voltam');
rollback to savepoint antes;

create temp table r as select pg_temp.decide((select oc from d), 'retirar') as r;
savepoint segunda;
create temp table s as select pg_temp.denuncia(23, 32) as oc;
select ok(pg_temp.no_arquivo(11, 'candidaturas') in ('Texto não disponível', 'Endereço após a confirmação'),
  'B3: decidido que o problema é o endereço, outra denúncia pendente não o devolve ao arquivo');
rollback to savepoint segunda;
select is((select r -> 'outras_vagas_com_o_mesmo_texto' ->> 'quantas' from r), '1', 'A6: e aponta a solta que tem só o endereço igual');
select is(pg_temp.ponto(32) || ' ' || pg_temp.ponto(35), 'centro/aberto centro/aberto', 'C2: com o problema no endereço, o centro vale nelas todas');
select pg_temp.vaga(36, null, 'Rua Sintética 1030, outra', 'Sétimo texto sintético', null, 35);
select is(pg_temp.ponto(36), 'centro/aberto', 'C3: a republicada depois da decisão também não leva o ponto exato');
select pg_temp.decide((select oc41 from d), 'retirar');
select throws_like(format('select privado.operacao_moderar_texto(%L, %L, %L, %L)', pg_temp.id(41), 'reexibir', 'ensaio da prova', pg_temp.id(3)),
  '%conteudo_em_denuncia%', 'E2: e nem depois de retirar');

-- ── F. O que segura o apagamento ─────────────────────────────────────────────
create function pg_temp.esc() returns uuid language sql as
  $$ select escondido_id from privado.denuncia_detalhe where ocorrencia_id = (select oc from d) $$;
create function pg_temp.presa() returns boolean language sql as $$ select privado.retirada_ainda_presa(pg_temp.esc()) $$;
select ok(not pg_temp.presa(), 'F0: decidido e sem nada pendente, não segura');
-- Denúncia sobre o turno da vaga que só tem o mesmo endereço, sem dizer o conteúdo.
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, motivo, relato)
values (pg_temp.id(801), 'denuncia', pg_temp.id(433), pg_temp.id(21), 'outro', 'Relato sintético sobre o turno');
select ok(pg_temp.presa(), 'F1: denúncia aberta sobre o turno segura');
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.id(801);
insert into privado.denuncia_detalhe (ocorrencia_id) values (pg_temp.id(801)) on conflict (ocorrencia_id) do nothing;
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.id(801);
select ok(pg_temp.presa(), 'F2a: separado e ainda sem marca segura, mesmo com a denúncia encerrada');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.id(801), 'sem_indicio', pg_temp.id(3), privado.agora(), 'Olhado pela equipe no teste');
select ok(pg_temp.presa(), 'F2: caso separado sem fim segura');
update privado.guarda_menor set aviso_decisao = 'trabalho', aviso_decidido_em = privado.agora(), aviso_decidido_por = pg_temp.id(3)
 where ocorrencia_id = pg_temp.id(801);
select ok(not pg_temp.presa(), 'F3: "sem indício" com o aviso decidido tem fim, sem precisar de comunicação');
update privado.guarda_menor set marca = 'indicio', aviso_decisao = null, aviso_decidido_em = null, aviso_decidido_por = null
 where ocorrencia_id = pg_temp.id(801);
select ok(pg_temp.presa(), 'F4: com indício e sem validação, segura');
update privado.guarda_menor set comunicado_em = '2027-01-11', canal = 'Canal sintético', validado_em = '2027-01-11' where ocorrencia_id = pg_temp.id(801);
select ok(not pg_temp.presa(), 'F5: validado, não segura');
savepoint derivada;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(335), pg_temp.id(35), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(111), '2027-01-11 14:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(435), pg_temp.id(335), 15000, 'pendente');
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, motivo, relato)
values (pg_temp.id(803), 'denuncia', pg_temp.id(435), pg_temp.id(21), 'outro', 'Relato sintético sobre o turno da republicada');
select ok(pg_temp.presa(), 'F7: denúncia aberta na vaga derivada, que o apagamento também alcança, segura');
rollback to savepoint derivada;
savepoint aberta;
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, motivo, relato)
values (pg_temp.id(802), 'denuncia', pg_temp.id(433), pg_temp.id(21), 'outro', 'Outro relato sintético');
select ok(pg_temp.presa(), 'F6: e a denúncia aberta segura mesmo o que já foi validado');
rollback to savepoint aberta;

-- ── G. Depois de apagado ─────────────────────────────────────────────────────
-- O apagamento só vem com o aviso feito há 7 dias.
select pg_temp.agora('2027-07-04 12:00:00');
select privado.vigiar_contestacoes();
select pg_temp.agora('2027-07-12 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is((select count(*)::int from privado.endereco_da_vaga_ocultado where vaga_id in (pg_temp.id(32), pg_temp.id(35), pg_temp.id(36))), 0,
  'G1: aos 6 meses o endereço e o ponto guardados sozinhos saem');
update privado.conteudo_escondido set decisao = 'manter' where id = pg_temp.esc();
select throws_like('select privado.devolver_conteudo(pg_temp.esc())', '%conteudo_apagado%', 'G2: devolver o que já foi apagado recusa com clareza');

-- ── H. Duas denúncias em vagas irmãs, nas duas ordens, com contestação ───────
-- 61, 62 e 63: mesmo evento e endereço, textos diferentes. O profissional 12 se candidata à 62 depois de o endereço dela sair.
insert into public.evento (id, estabelecimento_id, nome, data, local, chave, vagas)
values (pg_temp.id(91), pg_temp.id(21), 'Segundo Evento Sintético 1030', '2027-01-12', 'Rua Sintética 1030, sala 9', gen_random_uuid(),
        array[pg_temp.id(61), pg_temp.id(62), pg_temp.id(63)]);
select pg_temp.agora('2027-01-11 15:00:00');
select pg_temp.vaga(61, 91, 'Rua Sintética 1030, sala 9', 'Texto da 61'),
       pg_temp.vaga(62, 91, 'Rua Sintética 1030, sala 9', 'Texto da 62'),
       pg_temp.vaga(63, 91, 'Rua Sintética 1030, sala 9', 'Texto da 63');
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado) values (pg_temp.id(362), pg_temp.id(62), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'aberta');
create function pg_temp.no_arquivo_de(conta int, vaga int) returns text language sql as $$
  select x -> 'vaga' ->> 'local' from jsonb_array_elements(privado.meus_dados(pg_temp.id(conta)) -> 'candidaturas') x
   where x -> 'vaga' ->> 'id' = pg_temp.id(vaga)::text limit 1
$$;
create function pg_temp.texto_guardado(vaga int) returns text language sql as
  $$ select concat_ws('|', observacoes, local) from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(vaga) $$;
create function pg_temp.esc_de(oc uuid) returns uuid language sql as
  $$ select escondido_id from privado.denuncia_detalhe where ocorrencia_id = oc $$;
create function pg_temp.prazo_vence() returns void language plpgsql as $$
begin
  perform pg_temp.agora('2027-07-05 12:00:00');
  perform privado.vigiar_contestacoes();
  perform pg_temp.agora('2027-07-13 12:00:00');
  perform privado.apagar_conteudo_retirado_vencido();
end $$;
create function pg_temp.evento_guardado(oc uuid, campo text) returns integer language sql as $$
  select count(*)::int from privado.conteudo_escondido e
   cross join lateral jsonb_array_elements(coalesce(e.original -> 'eventos', '[]')) x
   where e.id = pg_temp.esc_de(oc) and x ? campo
$$;
savepoint cruzado;
-- Primeiro a 61, depois a 62.
create temp table h as select pg_temp.denuncia(23, 61) as a;
select pg_temp.agora('2027-01-11 16:00:00');
insert into public.candidatura (posicao_id, profissional_id, criada_em) values (pg_temp.id(362), pg_temp.id(112), '2027-01-11 16:00+00');
select pg_temp.agora('2027-01-11 17:00:00');
alter table h add column b uuid;
update h set b = pg_temp.denuncia(24, 62);
select ok(pg_temp.no_arquivo_de(12, 62) in ('Texto não disponível', 'Endereço após a confirmação'),
  'H1: vale a data mais antiga: quem se candidatou depois de o endereço sair não o recebe');
select pg_temp.decide((select a from h), 'retirar'), pg_temp.decide((select b from h), 'retirar');
select privado.operacao_marcar_contestacao((select b from h), 'em_analise', 'Contestação sintética da segunda', pg_temp.id(3));
select pg_temp.prazo_vence();
select is(concat_ws(' / ', pg_temp.texto_guardado(61), pg_temp.texto_guardado(62)),
  'Rua Sintética 1030, sala 9 / Texto da 62|Rua Sintética 1030, sala 9',
  'H2: vencida a primeira, sai o texto dela; o texto e o endereço que a contestada guarda ficam');
select is((select count(*)::int from privado.endereco_da_vaga_ocultado where vaga_id = pg_temp.id(63) and local is not null), 1,
  'H3: e o endereço que as duas dividem também fica');
select is(pg_temp.evento_guardado((select a from h), 'nome') || ' ' || pg_temp.evento_guardado((select a from h), 'local'), '1 1', 'H6: o nome e o local do evento ficam enquanto a contestada guarda vaga dele');
select privado.operacao_marcar_contestacao((select b from h), 'respondida', 'Respondida no teste sintético', pg_temp.id(3));
select privado.apagar_conteudo_retirado_vencido();
select is(concat_ws(' / ', coalesce(nullif(pg_temp.texto_guardado(61), ''), 'nada'), coalesce(nullif(pg_temp.texto_guardado(62), ''), 'nada'),
            (select count(*)::text from privado.endereco_da_vaga_ocultado where vaga_id = pg_temp.id(63))), 'nada / nada / 0',
  'H4: respondida, sai tudo');
select is(pg_temp.evento_guardado((select a from h), 'nome'), 0, 'H7: e o nome do evento junto');
select is(pg_temp.evento_guardado((select a from h), 'local'), 0, 'H8: e o local dele');
rollback to savepoint cruzado;
-- A outra ordem: primeiro a 62, depois a 61, e a contestação na segunda.
select pg_temp.agora('2027-01-11 15:00:00');
create temp table h2 as select pg_temp.denuncia(23, 62) as a;
alter table h2 add column b uuid;
update h2 set b = pg_temp.denuncia(24, 61);
select pg_temp.decide((select a from h2), 'retirar'), pg_temp.decide((select b from h2), 'retirar');
select privado.operacao_marcar_contestacao((select b from h2), 'em_analise', 'Contestação sintética da segunda', pg_temp.id(3));
select pg_temp.prazo_vence();
select is(concat_ws(' / ', pg_temp.texto_guardado(62), pg_temp.texto_guardado(61)),
  'Rua Sintética 1030, sala 9 / Texto da 61|Rua Sintética 1030, sala 9', 'H5: na outra ordem, a mesma regra');
rollback to savepoint cruzado;

select ok(not exists (select 1 from unnest(array['anon', 'authenticated']) r,
    unnest(array['privado.esconder_enderecos(uuid)', 'privado.devolver_enderecos(uuid, jsonb, uuid[])', 'privado.enderecos_do_arquivo(uuid, jsonb)',
                 'privado.pendencia_no_registro(uuid)', 'privado.ponto_segue_a_origem()']) f
    where has_function_privilege(r, f, 'execute'))
  and not has_table_privilege('authenticated', 'privado.endereco_da_vaga_ocultado', 'select'), 'P1: nada disso se chama nem se lê de fora');

select * from finish();
rollback;
