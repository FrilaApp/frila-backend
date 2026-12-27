-- 1010_ocultar_nao_encerra_denuncia.sql
--
-- Ocultar a vaga (ou o texto) não encerra denúncia nenhuma. A má-fé é recusada na denúncia contra a casa cuja vaga está oculta
-- ou sem o texto, e o e-mail interno diz a vaga só quando o denunciado é a casa (20261225280000). Só dados sintéticos.
begin;
set local frila.agendador_secret = 'segredo-de-teste-1010';
select plan(17);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

-- 1 é da casa, 2 é quem denuncia (profissional), 3 é da equipe.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n = 2 then 'profissional' else 'contratante' end)::public.perfil_conta, 'Conta sintética 1010', 'c1010-' || n || '@frila.test',
       '1990-01-01', '2026-11-13', now() from unnest(array[1, 2, 3]) n;
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(102), pg_temp.id(2), 'POINT(-47.8822 -15.7852)');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(30), 'Casa Sintética 1010', '99999999999900', 'food_service', 'Rua Sintética 1010', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(30), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes, inclui_refeicao,
  inclui_transporte, exige_material_proprio, responsavel_local, modo, estado, chave_cliente, publicado_por)
select pg_temp.id(n), pg_temp.id(30), (select id from public.funcao order by nome limit 1), now() + interval '2 days', now() + interval '2 days 6 hours',
       'Local sintético', 'POINT(-47.8822 -15.7942)', 15000, 2, false, false, false, 'Gerente sintético', 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1)
  from unnest(array[40, 41, 42]) n;
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select pg_temp.id(50), v.id, 'confirmada', pg_temp.id(102), now(), v.inicio_em, v.fim_em from public.vaga v where v.id = pg_temp.id(40);
insert into public.turno (id, posicao_id, valor_acordado_centavos) values (pg_temp.id(51), pg_temp.id(50), 15000);
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
values (pg_temp.id(60), pg_temp.id(40), pg_temp.id(102), pg_temp.id(30), pg_temp.id(1), now() + interval '1 day', gen_random_uuid());
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em) values (pg_temp.id(70), 'texto_vaga', pg_temp.id(40), '{}', now());

-- A denúncia n contra a casa, com o que o caso pede.
create function pg_temp.denuncia(n int, vaga int default null, conteudo text default null, motivo text default 'outro', chamada int default null,
  turno int default null, menor text default null, separada boolean default false, escondido int default null) returns void language plpgsql as $$
begin
  insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, turno_id, chamada_id, motivo, relato)
  values (pg_temp.id(n), 'denuncia', pg_temp.id(2), pg_temp.id(30), pg_temp.id(turno), pg_temp.id(chamada), motivo, 'relato sintético');
  if coalesce(vaga::text, conteudo, menor, escondido::text) is not null or separada then
    insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id, conteudo, parece_menor, separada_em, escondido_id)
    values (pg_temp.id(n), pg_temp.id(vaga), conteudo, menor, case when separada then now() end, pg_temp.id(escondido));
  end if;
end $$;
create function pg_temp.encerradas() returns text language sql as $$
  select coalesce(string_agg(right(o.id::text, 3), ' ' order by o.id), '') from public.ocorrencia o
   where o.tipo = 'denuncia' and o.id::text like '10100000-%' and (o.resolvido_em is not null or o.resultado is not null)
$$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  execute sql into r;
  return case when r ? 'confirmacao' then 'aceita' else r::text end;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
-- O primeiro passo da má-fé: recusa como o passo que grava, ou devolve o código a confirmar.
create function pg_temp.ma_fe(n int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_reconhecer_ma_fe(%L, %L, %L, true, null)', pg_temp.id(n), 'O relato descreve um fato que não aconteceu', pg_temp.id(3)))
$$;
create function pg_temp.encerra(n int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_encerrar_denuncia(%L, %L, %L)', pg_temp.id(n), 'Analisada, caso sintético', pg_temp.id(3)))
$$;

-- Na vaga 40: pela vaga, pelo turno e pela chamada, comum, urgente e separada. Na 41 e sem vaga: as vizinhas. Na 42: a do texto.
select pg_temp.denuncia(101, 40), pg_temp.denuncia(102, 40, 'texto_vaga'), pg_temp.denuncia(104, turno => 51),
       pg_temp.denuncia(106, chamada => 60, conteudo => 'nenhum'), pg_temp.denuncia(111, 40, motivo => 'violencia_mulher'),
       pg_temp.denuncia(113, 40, separada => true), pg_temp.denuncia(116, 41), pg_temp.denuncia(117), pg_temp.denuncia(201, 42);
-- Contra o profissional, a casa da vaga é quem denunciou.
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, turno_id, motivo, relato)
values (pg_temp.id(301), 'denuncia', pg_temp.id(1), pg_temp.id(2), pg_temp.id(51), 'assedio', 'relato sintético');

-- ── A. Ocultar não encerra ───────────────────────────────────────────────────
select lives_ok($$select privado.operacao_moderar_conteudo(pg_temp.id(40), 'ocultar', 'ensaio', pg_temp.id(3))$$, 'A1 oculta a vaga');
select is(pg_temp.encerradas(), '', 'A2 nenhuma é encerrada nem ganha resultado, nem a do turno');
select lives_ok($$select privado.operacao_moderar_texto(pg_temp.id(n), 'ocultar', 'ensaio', pg_temp.id(3)) from unnest(array[40, 42]) n$$, 'A3 oculta só o texto, também na vaga da denúncia de turno');
select is(pg_temp.encerradas(), '', 'A4 idem');
-- Na 40 fica só a vaga oculta: cada condição da má-fé é provada sozinha.
-- Com caso separado ligado à vaga nada dela volta ao ar. Para montar a cena, a separação da 113 sai e volta.
update privado.denuncia_detalhe set separada_em = null where ocorrencia_id = pg_temp.id(113);
select privado.operacao_moderar_texto(pg_temp.id(40), 'reexibir', 'ensaio', pg_temp.id(3));
update privado.denuncia_detalhe set separada_em = now() where ocorrencia_id = pg_temp.id(113);

-- ── B. O e-mail interno ──────────────────────────────────────────────────────
select is(privado.dados_do_email(pg_temp.id(101)) -> 'vaga' ->> 'id', pg_temp.id(40)::text, 'B1 contra a casa, a vaga que a denúncia aponta');
select is(array[privado.dados_do_email(pg_temp.id(104)) -> 'vaga' ->> 'casa', privado.dados_do_email(pg_temp.id(104)) -> 'vaga' ->> 'id',
                (privado.dados_do_email(pg_temp.id(106)) -> 'vaga' ->> 'id')],
  array['Casa Sintética 1010', pg_temp.id(40)::text, pg_temp.id(40)::text], 'B2 e a do turno e a da chamada, com a casa');
select is(privado.dados_do_email(pg_temp.id(117)) ->> 'casa_id', pg_temp.id(30)::text, 'B3 sem vaga, a casa onde procurar');
select ok(not privado.dados_do_email(pg_temp.id(301)) ?| array['vaga', 'casa_id'], 'B4 contra um profissional, nem vaga nem casa');
select ok(privado.dados_do_email(pg_temp.id(301))::text !~ 'Casa Sintética|10100000-0000-4000-8000-000000000040', 'B5 e nada da casa de quem denunciou');

-- ── C. Má-fé ─────────────────────────────────────────────────────────────────
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.encerra(n) from unnest(array[101, 104, 106, 116, 117, 201, 301]) n;
select is(array[pg_temp.ma_fe(101), pg_temp.ma_fe(104), pg_temp.ma_fe(106)], array_fill('denuncia_confirmada vaga_oculta'::text, array[3]),
  'C1 com a vaga oculta, recusa: pela vaga, pelo turno e pela chamada');
select is(pg_temp.ma_fe(201), 'denuncia_confirmada vaga_oculta', 'C2 com o texto oculto, também');
select is(array[pg_temp.ma_fe(116), pg_temp.ma_fe(117)], array['aceita', 'aceita'], 'C3 a de outra vaga e a sem vaga não são afetadas');
select is(pg_temp.ma_fe(301), 'aceita', 'C4 a da casa contra o profissional não é protegida pela vaga que a própria casa publicou');
update privado.denuncia_detalhe set separada_em = null where ocorrencia_id = pg_temp.id(113);
select privado.operacao_moderar_conteudo(pg_temp.id(40), 'reexibir', 'ensaio', pg_temp.id(3));
select privado.operacao_moderar_texto(pg_temp.id(42), 'reexibir', 'ensaio', pg_temp.id(3));
update privado.denuncia_detalhe set separada_em = now() where ocorrencia_id = pg_temp.id(113);
select is(array[pg_temp.ma_fe(101), pg_temp.ma_fe(201)], array['aceita', 'aceita'], 'C5 reexibida a vaga, ou o texto, libera');

-- ── D. O que saiu e o que não se chama de fora ───────────────────────────────
select ok(to_regprocedure('privado.aviso_de_faltas(jsonb)') is null and to_regprocedure('privado.faltas_suspensas_da_vaga(uuid)') is null,
  'D1 as funções do aviso de falta saíram: nada é encerrado, nenhuma falta volta');
select ok(not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r
    where has_function_privilege(r, 'privado.vaga_da_denuncia(uuid)', 'execute')
       or has_function_privilege(r, 'privado.aplicar_ma_fe(uuid,text,uuid,boolean)', 'execute') and r <> 'service_role'), 'D2 a função nova não se chama de fora, e a má-fé não se chama do app');
select ok(has_function_privilege('service_role', 'privado.operacao_moderar_conteudo(uuid,text,text,uuid)', 'execute')
      and has_function_privilege('service_role', 'privado.dados_do_email(uuid)', 'execute'), 'D3 as redefinidas continuam com quem as chamava');

select * from finish();
rollback;
