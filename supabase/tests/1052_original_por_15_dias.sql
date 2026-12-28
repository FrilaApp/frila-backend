-- 1052_original_por_15_dias.sql
--
-- "Não violou as regras" com o conteúdo já apagado ou trocado: o original fica 15 dias depois da decisão (20261225398000).
-- Nome, foto e textos. Ids `10520000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1052';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
set local frila.problema_no_endereco = 'nao';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(85);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10520000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 é da casa; 3 é da equipe; 11 a 15 são denunciados; 21 a 29 denunciam, um por caso.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1052.invalid', now(), now(), false, false
  from unnest(array[1, 3, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta,
       case n when 15 then 'Zuleica Quirino Sintetica' else 'Conta Sintética' end,
       'p' || n || '@t1052.invalid', '+55619990052' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44]) n;
update public.profissional set apresentacao = 'Apresentação original sintética', onde_trabalhei = 'Lugares originais sintéticos', cursos = array['Curso sintético']
 where id = pg_temp.id(111);
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1052', '99999999999900', 'food_service', 'Rua Sintética 1052', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1052, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe Sintético ' || v,
       'Observação sintética ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from unnest(array[31, 32]) v;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(50 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'perfil/1052-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from unnest(array[12, 13, 14]) n;
insert into storage.objects (bucket_id, name) select 'midia-perfil', 'perfil/1052-' || n || '.jpg' from unnest(array[12, 13, 14]) n;

create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int, conteudo text, vaga int default null, chamada int default null, turno int default null)
returns uuid language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.como(conta);
  v := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => pg_temp.id(alvo), motivo => 'violencia_mulher', relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, vaga_id => case when vaga is null then null else pg_temp.id(vaga) end,
    parece_menor => 'nao', papel => case when conteudo = 'nome' then 'outra_pessoa' end,
    chamada_id => case when chamada is null then null else pg_temp.id(chamada) end, turno_id => case when turno is null then null else pg_temp.id(turno) end);
  perform pg_temp.como(null);
  return (v ->> 'ocorrencia_id')::uuid;
end $$;
create temp table caso (k text primary key, oc uuid);
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.esc(k text) returns uuid language sql as $$
  select coalesce((select escondido_id from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc(k)),
                  (select id from privado.conteudo_escondido where conteudo = 'nome' and original ->> 'ocorrencia_id' = pg_temp.oc(k)::text)) $$;
create function pg_temp.manter(k text) returns void language sql as
  $$ select privado.aplicar_decisao(pg_temp.oc(k), 'manter', 'O conteúdo está dentro das regras', pg_temp.id(3), '{}', false, null) $$;
create function pg_temp.guardado(k text) returns jsonb language sql as
  $$ select nao_voltou - 'passou_em' from privado.conteudo_escondido where id = pg_temp.esc(k) $$;
create function pg_temp.marca(k text, acao text) returns jsonb language sql as
  $$ select privado.operacao_marcar_contestacao(pg_temp.oc(k), acao, 'Contestação recebida por e-mail', pg_temp.id(3)) $$;
create function pg_temp.le(k text, op int default 3) returns jsonb language sql as
  $$ select privado.operacao_ler_original(pg_temp.oc(k), 'Reexaminar o caso contestado', pg_temp.id(op)) $$;
create function pg_temp.rotina(em text) returns void language plpgsql as $$
begin
  perform pg_temp.agora(em);
  perform privado.apagar_conteudo_retirado_vencido();
end $$;

create function pg_temp.valida(k text) returns text language sql as
  $$ select (privado.apagar_original_validado(pg_temp.esc(k)) - 'o_que')::text $$;
-- O caso é separado e a autoridade valida a comunicação de crime.
create function pg_temp.crime(k text) returns void language plpgsql as $$
begin
  update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc(k);
  insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
  values (pg_temp.oc(k), 'indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste', privado.agora()::date, 'canal sintético', privado.agora()::date);
end $$;
create function pg_temp.ordem(alvo text, id uuid, peca text) returns void language plpgsql as $$
begin
  perform privado.operacao_marcar_ordem(alvo, id, 'oficio sintetico 1052 ' || peca, null, pg_temp.id(3), array[peca]);
end $$;

-- ── Textos: apagados e trocados antes da decisão ──────────────────────────────
insert into caso values ('perfil', pg_temp.denuncia(21, 'profissional', 111, 'texto_perfil')),
                        ('vaga', pg_temp.denuncia(22, 'estabelecimento', 21, 'texto_vaga', 31));
-- A pessoa troca a apresentação e nada escreve no resto; a casa exclui o texto da vaga.
update public.profissional set apresentacao = 'Texto novo sintético' where id = pg_temp.id(111);
update public.vaga set responsavel_local = '[removido por exclusão de conta]', observacoes = null where id = pg_temp.id(31);
select pg_temp.manter('perfil');
select pg_temp.manter('vaga');
select is(pg_temp.guardado('perfil'), '{"apresentacao": "Apresentação original sintética"}'::jsonb,
  'A1: perfil: fica só o que foi trocado; o que voltou à tela não ganha cópia');
select is((select array[apresentacao, onde_trabalhei] from public.profissional where id = pg_temp.id(111)),
  array['Texto novo sintético', 'Lugares originais sintéticos'], 'A2: o texto novo fica e o resto volta');
select is(pg_temp.guardado('vaga') -> 'vagas' -> 0 ->> 'responsavel_local', 'Recebe Sintético 31', 'A3: vaga: o texto apagado fica');
select is(pg_temp.guardado('vaga') -> 'vagas' -> 0 ->> 'observacoes', 'Observação sintética 31', 'A4: com as observações');
select is(pg_temp.le('perfil') -> 'original' ->> 'apresentacao', 'Apresentação original sintética', 'A5: a equipe lê o original guardado');
select is((select count(*)::int from privado.equipe_registro where acao = 'ver_original' and ocorrencia_id = pg_temp.oc('perfil')), 1, 'A6: e a leitura é anotada');
select throws_like($$ select pg_temp.le('perfil', 21) $$, '%sem_permissao%', 'A7: quem não é da equipe não lê');
select pg_temp.rotina('2027-01-26 11:59:00');
select ok(pg_temp.guardado('perfil') is not null and pg_temp.guardado('vaga') is not null, 'A8: até o 15º dia os textos estão lá');
select pg_temp.rotina('2027-01-26 12:00:00');
select ok(pg_temp.guardado('perfil') is null and pg_temp.guardado('vaga') is null, 'A9: vencidos os 15 dias, a rotina apaga');
select throws_like($$ select pg_temp.le('perfil') $$, '%nao_encontrado%', 'A10: e não há mais o que ler');
select throws_like($$ select pg_temp.marca('perfil', 'em_analise') $$, '%sem_retirada_para_contestar%', 'A11: nem o que contestar pelo comando');

-- ── O que não saiu do ar não ganha cópia ─────────────────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
insert into caso values ('intacto', pg_temp.denuncia(23, 'estabelecimento', 21, 'texto_vaga', 32)),
                        ('foto_intacta', pg_temp.denuncia(24, 'profissional', 114, 'foto_perfil'));
select pg_temp.manter('intacto');
select pg_temp.manter('foto_intacta');
select ok(pg_temp.guardado('intacto') is null and pg_temp.guardado('foto_intacta') is null, 'B1: texto e foto que voltaram não são guardados');
select ok(not privado.foto_presa_a_caso(pg_temp.id(64)), 'B2: e a foto que voltou não fica presa');
select throws_like($$ select pg_temp.marca('intacto', 'em_analise') $$, '%sem_retirada_para_contestar%', 'B3: o que voltou está no ar, sem marca de contestação');

-- ── Foto removida e foto trocada ─────────────────────────────────────────────
insert into caso values ('foto', pg_temp.denuncia(25, 'profissional', 112, 'foto_perfil')),
                        ('trocada', pg_temp.denuncia(26, 'profissional', 113, 'foto_perfil'));
select pg_temp.como(12);
select public.remover_midia(pg_temp.id(62));
select pg_temp.como(null);
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(73), pg_temp.id(13), 'profissional', 'foto_perfil', 'perfil/1052-nova.jpg', 'image/jpeg', 1000, 'aprovada');
select pg_temp.manter('foto');
select pg_temp.manter('trocada');
select is(array[pg_temp.guardado('foto') ->> 'foto', pg_temp.guardado('trocada') ->> 'foto'], array[pg_temp.id(62)::text, pg_temp.id(63)::text],
  'C1: a foto removida e a trocada ficam guardadas');
select ok((select bool_and(guardada_pelo_caso) from privado.midia where id in (pg_temp.id(62), pg_temp.id(63))), 'C2: já na decisão, os dois constam como guardados');
select ok(not privado.validar_expurgo_midia_perfil(pg_temp.id(62), 'midia-perfil') and not privado.validar_expurgo_midia_perfil(pg_temp.id(63), 'midia-perfil'),
  'C3: e o arquivo não se apaga');
select ok(privado.operacao_ver_foto_da_denuncia(pg_temp.oc('foto'), 'Reexaminar o caso contestado', pg_temp.id(3)) ? 'url', 'C4: a equipe abre a foto');
-- Outro caso sobre a mesma foto, validado como crime: este prazo não a segura.
savepoint guardada;
insert into public.ocorrencia (id, tipo, usuario_id, autor_id, midia_id, motivo, criada_em, resolvido_em)
values (pg_temp.id(701), 'denuncia', pg_temp.id(12), pg_temp.id(19), pg_temp.id(62), 'conteudo_intimo', privado.agora(), privado.agora());
with e as (
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
  values ('foto_perfil', pg_temp.id(62), '{}', privado.agora(), 'retirar', 'Motivo sintético da retirada', privado.agora(), pg_temp.id(3), 'conteudo_intimo') returning id)
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id) select pg_temp.id(701), 'foto_perfil', e.id from e
on conflict (ocorrencia_id) do update set conteudo = excluded.conteudo, escondido_id = excluded.escondido_id;
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
values (pg_temp.id(701), 'indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste', privado.agora()::date, 'canal sintético', privado.agora()::date);
select ok(not privado.foto_guardada_por_decisao(pg_temp.id(62)), 'C8: validada como crime, a foto segue a regra dela');
rollback to savepoint guardada;
select pg_temp.rotina('2027-01-26 11:59:00');
select ok(privado.foto_presa_a_caso(pg_temp.id(62)) and privado.foto_presa_a_caso(pg_temp.id(63)), 'C5: até o 15º dia a foto está lá');
select pg_temp.rotina('2027-01-26 12:00:00');
select privado.soltar_fotos_guardadas_pelo_caso();
select ok(not privado.foto_presa_a_caso(pg_temp.id(62)) and privado.validar_expurgo_midia_perfil(pg_temp.id(62), 'midia-perfil'), 'C6: vencido o prazo, o arquivo pode sair');
select ok(exists (select 1 from pgmq.q_expurgo_midia where message ->> 'verificacao_id' = pg_temp.id(62)::text)
          and not (select guardada_pelo_caso from privado.midia where id = pg_temp.id(62)), 'C7: e o apagamento é pedido');

-- ── Nome ─────────────────────────────────────────────────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
insert into caso values ('nome', pg_temp.denuncia(27, 'profissional', 115, 'nome'));
select privado.operacao_trocar_nome(pg_temp.oc('nome'), pg_temp.id(3), 'trocar', 'motivo sintético');
update public.usuario set nome = 'Nome Novo Sintetico' where id = pg_temp.id(15);
select privado.operacao_trocar_nome(pg_temp.oc('nome'), pg_temp.id(3), 'devolver', 'motivo sintético');
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.oc('nome');
create function pg_temp.nome() returns text language sql as
  $$ select original ->> 'nome' from privado.conteudo_escondido where id = pg_temp.esc('nome') $$;
select pg_temp.rotina('2027-01-12 12:00:00');
select pg_temp.rotina('2027-01-26 11:59:00');
select is(pg_temp.nome(), 'Zuleica Quirino Sintetica', 'D1: nome: até o 15º dia o anterior está guardado');
select is(pg_temp.le('nome') -> 'original' ->> 'nome', 'Zuleica Quirino Sintetica', 'D2: e a equipe o lê');
savepoint nome;
select lives_ok($$ select pg_temp.marca('nome', 'em_analise') $$, 'D3: a rotina antes do prazo não encerra a chance de contestar');
rollback to savepoint nome;
select pg_temp.rotina('2027-01-26 12:00:00');
select is(pg_temp.nome(), null, 'D4: vencidos os 15 dias, a rotina apaga o nome anterior');

-- ── Contestação, outra denúncia e ordem de autoridade seguram ────────────────
select pg_temp.agora('2027-01-11 12:00:00');
update public.profissional set apresentacao = 'Primeiro texto sintético' where id = pg_temp.id(111);
insert into caso values ('contestado', pg_temp.denuncia(28, 'profissional', 111, 'texto_perfil'));
update public.profissional set apresentacao = 'Segundo texto sintético' where id = pg_temp.id(111);
select pg_temp.manter('contestado');
select pg_temp.agora('2027-01-20 12:00:00');
select lives_ok($$ select pg_temp.marca('contestado', 'em_analise') $$, 'E1: quem denunciou contesta dentro do prazo');
select pg_temp.rotina('2027-01-27 12:00:00');
select is(pg_temp.guardado('contestado') ->> 'apresentacao', 'Primeiro texto sintético', 'E2: a contestação em análise segura além dos 15 dias');
select ok((select nao_voltou ? 'passou_em' from privado.conteudo_escondido where id = pg_temp.esc('contestado')), 'E3: e a passagem fica anotada');
select lives_ok($$ select pg_temp.marca('contestado', 'respondida') $$, 'E4: respondida');
select throws_like($$ select pg_temp.marca('contestado', 'em_analise') $$, '%prazo_de_contestar_encerrado%', 'E5: passado o prazo, não se abre outra');
savepoint respondida;
-- Outra denúncia sobre o mesmo texto, ainda sem decisão.
insert into caso values ('outra', pg_temp.denuncia(29, 'profissional', 111, 'texto_perfil'));
select pg_temp.rotina('2027-01-28 12:00:00');
select ok(pg_temp.guardado('contestado') is not null, 'E6: outra denúncia sobre o mesmo conteúdo em análise segura');
rollback to savepoint respondida;
select privado.operacao_marcar_ordem('conta', pg_temp.id(11), 'oficio sintetico 1052', null, pg_temp.id(3), array['vaga']);
select pg_temp.rotina('2027-01-28 12:00:00');
select ok(pg_temp.guardado('contestado') is not null, 'E7: ordem de autoridade segura');
rollback to savepoint respondida;
select pg_temp.rotina('2027-01-28 12:00:00');
select is(pg_temp.guardado('contestado'), null, 'E8: sem nada que segure, sai na rotina seguinte');

-- ── A retirada confirmada continua com 6 meses ───────────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
update public.profissional set apresentacao = 'Texto a retirar sintético' where id = pg_temp.id(111);
insert into caso values ('retirado', pg_temp.denuncia(29, 'profissional', 111, 'texto_perfil'));
select privado.aplicar_decisao(pg_temp.oc('retirado'), 'retirar', 'O conteúdo não segue as regras', pg_temp.id(3), '{}', false, 'ofensa');
select pg_temp.rotina('2027-03-11 12:00:00');
select is((select original ->> 'apresentacao' from privado.conteudo_escondido where id = pg_temp.esc('retirado')), 'Texto a retirar sintético',
  'F1: a retirada não sai aos 15 dias');
select ok((select nao_voltou is null from privado.conteudo_escondido where id = pg_temp.esc('retirado')), 'F2: e não ganha outra cópia');

-- ── Recado, motivo de cancelamento, nome do evento e a cópia ocultada à mão ───
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.evento (id, estabelecimento_id, nome, data, local)
values (pg_temp.id(81), pg_temp.id(21), 'Festa Sintética 1052', '2027-01-12', 'Rua Sintética 1052, salão');
insert into public.vaga (id, estabelecimento_id, funcao_id, evento_id, vaga_origem_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v.id), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), v.evento, v.origem, '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1052, ' || v.sala, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe ' || v.sala, 'Observação ' || v.sala,
       'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from (values (34, null::uuid, null::uuid, 'turno'), (35, pg_temp.id(81), null, 'evento'), (36, null, null, 'cópia')) v (id, evento, origem, sala);
insert into public.vaga (id, estabelecimento_id, funcao_id, vaga_origem_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(37), estabelecimento_id, funcao_id, id, inicio_em + interval '1 day', fim_em + interval '1 day', local, ponto, regiao_administrativa, valor_centavos, posicoes,
       inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, gen_random_uuid(), publicado_por, publicado_em
  from public.vaga where id = pg_temp.id(36);
delete from public.posicao where vaga_id = pg_temp.id(34);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(341), pg_temp.id(34), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(116), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(441), pg_temp.id(341), 15000, 'pendente');
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, recado, expira_em, criada_em, chave)
values (pg_temp.id(91), pg_temp.id(34), pg_temp.id(117), pg_temp.id(21), pg_temp.id(1), 'aberta', 'Recado original sintético', '2027-01-12 12:00+00', '2027-01-11 11:00+00', gen_random_uuid());
select pg_temp.como(16);
select public.cancelar_posicao(pg_temp.id(341), 'Motivo original sintético');
select pg_temp.como(null);
select privado.operacao_moderar_texto(pg_temp.id(37), 'ocultar', 'Teste sintético', pg_temp.id(3));
insert into caso values ('recado', pg_temp.denuncia(17, 'estabelecimento', 21, 'recado_chamada', chamada => 91)),
                        ('motivo', pg_temp.denuncia(1, 'profissional', 116, 'motivo_cancelamento', turno => 441)),
                        ('evento', pg_temp.denuncia(18, 'estabelecimento', 21, 'texto_vaga', 35)),
                        ('copia', pg_temp.denuncia(19, 'estabelecimento', 21, 'texto_vaga', 36));
-- Quem publicou troca o recado e o nome do evento, e o motivo sai com a conta.
update public.chamada set recado = 'Recado novo sintético' where id = pg_temp.id(91);
set local privado.retencao = 'on';
update public.ocorrencia set motivo = '[removido por exclusão de conta]' where tipo = 'cancelamento' and posicao_id = pg_temp.id(341);
set local privado.retencao = '';
update public.evento set nome = 'Festa Nova Sintética' where id = pg_temp.id(81);
select pg_temp.manter('recado');
select pg_temp.manter('motivo');
select pg_temp.manter('evento');
select pg_temp.manter('copia');
select is(pg_temp.guardado('recado'), '{"recado": "Recado original sintético"}'::jsonb, 'I1: o recado trocado fica');
select is(pg_temp.guardado('motivo'), '{"motivo": "Motivo original sintético"}'::jsonb, 'I2: o motivo apagado fica');
select is(pg_temp.guardado('evento') -> 'eventos' -> 0 ->> 'nome', 'Festa Sintética 1052', 'I3: o nome de evento trocado fica');
select is(pg_temp.guardado('copia'), null, 'I4: o texto que a equipe ocultou à mão continua onde está, sem cópia');
savepoint recado;
select pg_temp.crime('recado');
savepoint seguro;
select pg_temp.ordem('chamada', pg_temp.id(91), 'chamada');
select is(pg_temp.valida('recado'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}', 'R1: recado com pedido de autoridade: não responde que apaga');
rollback to savepoint seguro;
select ok(pg_temp.valida('recado') = '{"apaga": true}' and pg_temp.guardado('recado') is null, 'R2: recado sem quem segure: apaga, e responde que apaga');
rollback to savepoint recado;
savepoint motivo;
select pg_temp.crime('motivo');
savepoint seguro;
select pg_temp.ordem('conta', pg_temp.id(16), 'ocorrencia');
select is(pg_temp.valida('motivo'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}', 'R3: motivo com pedido de autoridade: não responde que apaga');
rollback to savepoint seguro;
select ok(pg_temp.valida('motivo') = '{"apaga": true}' and pg_temp.guardado('motivo') is null, 'R4: motivo sem quem segure: apaga, e responde que apaga');
rollback to savepoint motivo;
savepoint evento;
select pg_temp.crime('evento');
savepoint seguro;
select pg_temp.ordem('vaga', pg_temp.id(35), 'vaga');
select is(pg_temp.valida('evento'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}', 'R5: evento com pedido de autoridade: não responde que apaga');
rollback to savepoint seguro;
select ok(pg_temp.valida('evento') = '{"apaga": true}' and pg_temp.guardado('evento') is null, 'R6: evento sem quem segure: apaga, e responde que apaga');
rollback to savepoint evento;
select pg_temp.rotina('2027-01-26 12:00:00');
select ok(pg_temp.guardado('recado') is null and pg_temp.guardado('motivo') is null and pg_temp.guardado('evento') is null,
  'I5: os três saem vencido o prazo');

-- ── Cada campo do serviço por si: só o que não voltou ────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(130), f.id from public.funcao f where f.nome = 'garçom';
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, descricao_pacote, inclui)
select pg_temp.id(130), f.id, 'pacote', 5000, 'Pacote original sintético', 'Inclui original sintético' from public.funcao f where f.nome = 'garçom';
insert into caso values ('servico', pg_temp.denuncia(31, 'profissional', 130, 'texto_perfil'));
update public.profissional_servico set descricao_pacote = 'Pacote novo sintético' where profissional_id = pg_temp.id(130);
select pg_temp.manter('servico');
select is((select inclui from public.profissional_servico where profissional_id = pg_temp.id(130)), 'Inclui original sintético',
  'J1: o "inclui" voltou à tela');
select is((select v from jsonb_each(pg_temp.guardado('servico') -> 'servicos') s (k, v)), '{"descricao_pacote": "Pacote original sintético"}'::jsonb,
  'J2: e só a descrição do pacote, que foi trocada, fica');

-- ── Nome de evento: o que corre em outra vaga do mesmo evento segura ─────────
insert into public.evento (id, estabelecimento_id, nome, data, local)
values (pg_temp.id(82), pg_temp.id(21), 'Feira Sintética', '2027-01-12', 'Rua Sintética 1052, galpão');
insert into public.vaga (id, estabelecimento_id, funcao_id, evento_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v.id), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), pg_temp.id(82), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1052, ' || v.sala, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe ' || v.sala, 'Observação ' || v.sala,
       'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from (values (38, 'portão A'), (39, 'portão B')) v (id, sala);
insert into caso values ('feira_a', pg_temp.denuncia(32, 'estabelecimento', 21, 'texto_vaga', 38)),
                        ('feira_b', pg_temp.denuncia(33, 'estabelecimento', 21, 'texto_vaga', 39));
update public.evento set nome = 'Feira Nova Sintética' where id = pg_temp.id(82);
select pg_temp.manter('feira_a');
select is(pg_temp.guardado('feira_a') -> 'eventos' -> 0 ->> 'nome', 'Feira Sintética', 'K1: o nome anterior do evento fica guardado');
select ok(not pg_temp.guardado('feira_a') -> 'eventos' -> 0 ? 'local', 'K2: o endereço do evento, que voltou, não ganha cópia');
savepoint feira;
select pg_temp.rotina('2027-01-26 12:00:00');
select is(pg_temp.guardado('feira_a') -> 'eventos' -> 0 ->> 'nome', 'Feira Sintética',
  'K3: denúncia em análise em outra vaga do evento segura o nome dele');
select ok(not pg_temp.guardado('feira_a') ? 'vagas', 'K4: e só o nome: o texto da vaga sai no prazo');
select pg_temp.manter('feira_b');
select pg_temp.rotina('2027-01-27 12:00:00');
select is(pg_temp.guardado('feira_a'), null, 'K5: decidida a denúncia, o nome sai na rotina seguinte');
rollback to savepoint feira;
select pg_temp.manter('feira_b');
select privado.operacao_marcar_ordem('vaga', pg_temp.id(39), 'oficio sintetico 1052 b', null, pg_temp.id(3), array['vaga']);
select pg_temp.rotina('2027-01-26 12:00:00');
select is(pg_temp.guardado('feira_a') -> 'eventos' -> 0 ->> 'nome', 'Feira Sintética', 'K6: ordem de autoridade em outra vaga do evento também segura');
savepoint k6;
select pg_temp.crime('feira_a');
select is(pg_temp.valida('feira_a'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}',
  'K7: validado com ordem em outra vaga do evento, o comando não responde que apaga');
select is(pg_temp.guardado('feira_a') -> 'eventos' -> 0 ->> 'nome', 'Feira Sintética', 'K8: porque o nome do evento sobrou');
rollback to savepoint k6;

-- ── Validado como crime: a cópia não espera o prazo ──────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
update public.profissional set apresentacao = 'Texto do caso validado sintético' where id = pg_temp.id(136);
insert into caso values ('validado', pg_temp.denuncia(37, 'profissional', 136, 'texto_perfil'));
update public.profissional set apresentacao = 'Outro texto sintético' where id = pg_temp.id(136);
select pg_temp.manter('validado');
select ok(pg_temp.guardado('validado') is not null, 'M1: guardado pelo prazo de contestar');
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('validado');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
values (pg_temp.oc('validado'), 'indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste', privado.agora()::date, 'canal sintético', privado.agora()::date);
savepoint ordem;
select privado.operacao_marcar_ordem('conta', (select usuario_id from public.profissional where id = pg_temp.id(136)),
  'oficio sintetico 1052 m', null, pg_temp.id(3), array['vaga']);
select is(pg_temp.valida('validado'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}', 'M2: com pedido de autoridade, a validação não apaga');
select pg_temp.rotina('2027-01-30 12:00:00');
select ok(pg_temp.guardado('validado') is not null, 'M3: nem a rotina, mesmo passados os 15 dias');
rollback to savepoint ordem;
select is(pg_temp.valida('validado'), '{"apaga": true}', 'M4: sem quem segure, a resposta é apagar');
select is(pg_temp.guardado('validado'), null, 'M5: validado pela autoridade, a cópia sai na hora');
-- Mantido, sem nada guardado e depois validado: não há o que apagar.
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('intacto');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
values (pg_temp.oc('intacto'), 'indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste', privado.agora()::date, 'canal sintético', privado.agora()::date);
select is(pg_temp.valida('intacto'), '{"apaga": false, "porque": "nao_retirado"}', 'M6: sem cópia guardada, nada a apagar');

-- A validação vale para a versão validada: outra versão do texto do mesmo perfil segue o próprio prazo.
select pg_temp.agora('2027-01-11 12:00:00');
update public.profissional set apresentacao = 'Versão A sintética' where id = pg_temp.id(142);
insert into caso values ('versao_a', pg_temp.denuncia(38, 'profissional', 142, 'texto_perfil'));
select privado.aplicar_decisao(pg_temp.oc('versao_a'), 'retirar', 'O conteúdo não segue as regras', pg_temp.id(3), '{}', false, 'ofensa');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
values (pg_temp.oc('versao_a'), 'indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste', privado.agora()::date, 'canal sintético', privado.agora()::date);
update public.profissional set apresentacao = 'Versão B sintética' where id = pg_temp.id(142);
insert into caso values ('versao_b', pg_temp.denuncia(39, 'profissional', 142, 'texto_perfil'));
update public.profissional set apresentacao = 'Versão C sintética' where id = pg_temp.id(142);
select pg_temp.manter('versao_b');
select isnt(pg_temp.esc('versao_a'), pg_temp.esc('versao_b'), 'M7: são duas retiradas diferentes');
select pg_temp.rotina('2027-01-12 12:00:00');
select is(pg_temp.guardado('versao_b') ->> 'apresentacao', 'Versão B sintética', 'M8: validada a versão A, a B não sai antes dos 15 dias');
select is(pg_temp.valida('versao_b'), '{"apaga": false, "porque": "nao_retirado"}', 'M9: nem o comando da validação a apaga');

-- Foto mantida e depois validada: só responde que apaga quando o arquivo é pedido.
select pg_temp.agora('2027-01-11 12:00:00');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(76), pg_temp.id(40), 'profissional', 'foto_perfil', 'perfil/1052-val.jpg', 'image/jpeg', 1000, 'aprovada');
insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/1052-val.jpg');
insert into caso values ('foto_val', pg_temp.denuncia(41, 'profissional', 140, 'foto_perfil'));
select pg_temp.como(40);
select public.remover_midia(pg_temp.id(76));
select pg_temp.como(null);
select pg_temp.manter('foto_val');
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('foto_val');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
values (pg_temp.oc('foto_val'), 'indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste', privado.agora()::date, 'canal sintético', privado.agora()::date);
savepoint ordem_foto;
select privado.operacao_marcar_ordem('conta', pg_temp.id(40), 'oficio sintetico 1052 f', null, pg_temp.id(3), array['foto']);
select is(pg_temp.valida('foto_val'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}', 'M10: foto com pedido de autoridade: não responde que apaga');
select ok(not privado.validar_expurgo_midia_perfil(pg_temp.id(76), 'midia-perfil'), 'M11: e o arquivo não se apaga');
rollback to savepoint ordem_foto;
savepoint denuncia_foto;
insert into public.ocorrencia (tipo, autor_id, usuario_id, motivo, criada_em, midia_id)
values ('denuncia', pg_temp.id(29), pg_temp.id(40), 'assedio', privado.agora(), pg_temp.id(76));
select is(pg_temp.valida('foto_val'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}', 'M11b: outra denúncia sobre a foto: não responde que apaga');
rollback to savepoint denuncia_foto;
select is(pg_temp.valida('foto_val'), '{"apaga": true}', 'M12: sem quem segure, responde que apaga');
select ok(privado.validar_expurgo_midia_perfil(pg_temp.id(76), 'midia-perfil'), 'M13: e o expurgo do arquivo é autorizado');

-- Nome mantido e validado.
select pg_temp.agora('2027-01-11 12:00:00');
insert into caso values ('nome_val', pg_temp.denuncia(44, 'profissional', 143, 'nome'));
select privado.operacao_trocar_nome(pg_temp.oc('nome_val'), pg_temp.id(3), 'trocar', 'motivo sintético');
update public.usuario set nome = 'Outro Nome Sintetico' where id = pg_temp.id(43);
select privado.operacao_trocar_nome(pg_temp.oc('nome_val'), pg_temp.id(3), 'devolver', 'motivo sintético');
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.oc('nome_val');
update privado.denuncia_detalhe set escondido_id = pg_temp.esc('nome_val') where ocorrencia_id = pg_temp.oc('nome_val');
select pg_temp.crime('nome_val');
savepoint seguro;
select pg_temp.ordem('conta', pg_temp.id(43), 'nome');
select is(pg_temp.valida('nome_val'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}', 'R7: nome com pedido de autoridade: não responde que apaga');
rollback to savepoint seguro;
select is(pg_temp.valida('nome_val'), '{"apaga": true}', 'R8: nome sem quem segure: responde que apaga');
select ok(not (select original ? 'nome' from privado.conteudo_escondido where id = pg_temp.esc('nome_val')), 'R8b: e apaga');

-- O caminho da retirada validada responde do mesmo jeito: o nome do evento segurado por outra vaga não é "apaga".
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.evento (id, estabelecimento_id, nome, data, local)
values (pg_temp.id(83), pg_temp.id(21), 'Mostra Sintética', '2027-01-12', 'Rua Sintética 1052, pátio');
insert into public.vaga (id, estabelecimento_id, funcao_id, evento_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v.id), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), pg_temp.id(83), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1052, ' || v.sala, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe ' || v.sala, 'Observação ' || v.sala,
       'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from (values (45, 'porta um'), (46, 'porta dois')) v (id, sala);
insert into caso values ('mostra', pg_temp.denuncia(30, 'estabelecimento', 21, 'texto_vaga', 45));
select privado.aplicar_decisao(pg_temp.oc('mostra'), 'retirar', 'O conteúdo não segue as regras', pg_temp.id(3), '{}', false, 'ofensa');
select pg_temp.crime('mostra');
savepoint seguro;
select pg_temp.ordem('vaga', pg_temp.id(46), 'vaga');
select is(pg_temp.valida('mostra'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}',
  'R9: retirada validada com ordem em outra vaga do evento: não responde que apaga');
rollback to savepoint seguro;
savepoint liberada;
select is(pg_temp.valida('mostra')::jsonb - 'copias_depois', '{"apaga": true}', 'R10: sem quem segure, responde que apaga');
rollback to savepoint liberada;
-- Só o nome do evento sobra, segurado pela retirada de outra vaga dele.
savepoint outra_retirada;
insert into caso values ('mostra_b', pg_temp.denuncia(28, 'estabelecimento', 21, 'texto_vaga', 46));
select privado.aplicar_decisao(pg_temp.oc('mostra_b'), 'retirar', 'O conteúdo não segue as regras', pg_temp.id(3), '{}', false, 'ofensa');
-- A retirada de várias vagas guarda os nomes numa lista de eventos, e não numa chave só.
update privado.conteudo_escondido set original = (original - 'evento_nome')
  || jsonb_build_object('eventos', jsonb_build_array(jsonb_build_object('id', pg_temp.id(83), 'nome', 'Mostra Sintética')))
 where id = pg_temp.esc('mostra');
select is(pg_temp.valida('mostra'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}', 'R10b: só o nome do evento sobrou: não responde que apaga');
select ok((select responsavel_local = 'Texto não disponível' from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(45)),
  'R10c: o resto da retirada validada saiu');
rollback to savepoint outra_retirada;
update public.profissional set apresentacao = 'Texto retirado sintético' where id = pg_temp.id(112);
insert into caso values ('retirado_txt', pg_temp.denuncia(29, 'profissional', 112, 'texto_perfil'));
select privado.aplicar_decisao(pg_temp.oc('retirado_txt'), 'retirar', 'O conteúdo não segue as regras', pg_temp.id(3), '{}', false, 'ofensa');
select pg_temp.crime('retirado_txt');
savepoint seguro;
select pg_temp.ordem('conta', pg_temp.id(12), 'vaga');
select is(pg_temp.valida('retirado_txt'), '{"apaga": false, "porque": "outro_caso_ou_ordem"}', 'R11: texto retirado com pedido de autoridade: não responde que apaga');
rollback to savepoint seguro;
select is(pg_temp.valida('retirado_txt')::jsonb - 'copias_depois', '{"apaga": true}', 'R12: sem quem segure, responde que apaga');

-- ── A guarda fica fora do app ────────────────────────────────────────────────
select ok(not has_column_privilege('authenticated', 'privado.conteudo_escondido', 'nao_voltou', 'select')
          and not has_column_privilege('anon', 'privado.conteudo_escondido', 'nao_voltou', 'select'), 'G1: a coluna não se lê pelo app');
select is((select count(*)::int from unnest(array['privado.prazo_do_original()', 'privado.devolver_e_guardar(uuid)', 'privado.nao_voltou_segurado(uuid)',
                                                  'privado.operacao_ler_original(uuid,text,uuid)']) f, unnest(array['anon', 'authenticated']) papel
            where has_function_privilege(papel, f, 'execute')), 0, 'G2: nem as funções');
select is(privado.prazo_do_original(), interval '15 days', 'G3: o prazo é de 15 dias');

-- ── Nenhuma cópia nas telas ──────────────────────────────────────────────────
select pg_temp.como(21);
select ok((select public.perfil_publico(pg_temp.id(111))::text not like '%Apresentação original sintética%'), 'H1: o texto apagado não volta a aparecer');
select ok(not exists (select 1 from public.vaga where responsavel_local = 'Recebe Sintético 31'), 'H2: nem o da vaga');
select pg_temp.como(null);

select * from finish();
rollback;
