-- 1018_reexibir_confere_os_casos_da_vaga.sql
--
-- Devolver e reexibir conferem todos os casos da vaga (20261225345000): havendo caso separado ligado a ela pela vaga, pelo
-- turno, pela chamada, pelo conteúdo, pela retirada ou por vaga do mesmo evento com o mesmo texto, nem a vaga nem o texto
-- voltam. Ids próprios (`e1018000`). Só dados sintéticos.
begin;
set local frila.agendador_secret = 'segredo-de-teste-1018';
select plan(18);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('e1018000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

-- 1 é da casa, 2 é profissional e denuncia, 3 é da equipe, 4 é outra pessoa que recebe chamada.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n in (2, 4) then 'profissional' else 'contratante' end)::public.perfil_conta, 'Conta sintética 1018',
       'c1018-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[1, 2, 3, 4]) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[2, 4]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(30), 'Casa Sintética 1018', '99999999999900', 'food_service', 'Rua Sintética 1018', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(30), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes, inclui_refeicao,
  inclui_transporte, exige_material_proprio, responsavel_local, modo, estado, chave_cliente, publicado_por)
select pg_temp.id(n), pg_temp.id(30), (select id from public.funcao order by nome limit 1), now() + interval '2 days', now() + interval '2 days 6 hours',
       'Local sintético', 'POINT(-47.8822 -15.7942)', 15000, 2, false, false, false, 'Gerente sintético', 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1)
  from unnest(array[41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53]) n;
-- 48, 49 e 50 são de um mesmo evento; a 50 tem texto diferente.
insert into public.evento (id, estabelecimento_id, nome, data, local, chave, vagas)
values (pg_temp.id(90), pg_temp.id(30), 'Evento sintético', (now() + interval '2 days')::date, 'Local sintético', gen_random_uuid(),
        array[pg_temp.id(48), pg_temp.id(49), pg_temp.id(50)]);
update public.vaga set evento_id = pg_temp.id(90) where id in (pg_temp.id(48), pg_temp.id(49), pg_temp.id(50));
update public.vaga set observacoes = 'Outra observação sintética' where id = pg_temp.id(50);
-- Na 42 há um turno; na 43 e na 44, uma chamada.
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select pg_temp.id(52), v.id, 'confirmada', pg_temp.id(102), now(), v.inicio_em, v.fim_em from public.vaga v where v.id = pg_temp.id(42);
insert into public.turno (id, posicao_id, valor_acordado_centavos) values (pg_temp.id(62), pg_temp.id(52), 15000);
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
select pg_temp.id(n + 30), pg_temp.id(n), pg_temp.id(case n when 43 then 102 else 104 end), pg_temp.id(30), pg_temp.id(1), now() + interval '1 day', gen_random_uuid()
  from unnest(array[43, 44]) n;
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em)
values (pg_temp.id(84), 'recado_chamada', pg_temp.id(74), '{}', now());

create function pg_temp.tenta(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return 'feito';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
create function pg_temp.comando(funcao text, vaga int, acao text) returns text language sql as $$
  select pg_temp.tenta(format('select privado.%I(%L, %L, %L, %L)', funcao, pg_temp.id(vaga), acao, 'ensaio da prova', pg_temp.id(3)))
$$;
-- O texto primeiro, a vaga depois: as duas respostas.
create function pg_temp.reexibe(vaga int) returns text language sql as $$
  select pg_temp.comando('operacao_moderar_texto', vaga, 'reexibir') || ' | ' || pg_temp.comando('operacao_moderar_conteudo', vaga, 'reexibir')
$$;
create function pg_temp.denuncia(n int, vaga int default null, turno int default null, chamada int default null,
  escondido int default null, separada boolean default true, motivo text default 'outro') returns void language plpgsql as $$
begin
  insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, turno_id, chamada_id, motivo, relato)
  values (pg_temp.id(n), 'denuncia', pg_temp.id(2), pg_temp.id(30), pg_temp.id(turno), pg_temp.id(chamada), motivo, 'relato sintético');
  insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id, separada_em, escondido_id)
  values (pg_temp.id(n), pg_temp.id(vaga), case when separada then now() end, pg_temp.id(escondido));
end $$;

select is((select count(*)::int from unnest(array[41, 42, 43, 44, 45, 46]) n
            where pg_temp.comando('operacao_moderar_texto', n, 'ocultar') = 'feito'
              and pg_temp.comando('operacao_moderar_conteudo', n, 'ocultar') = 'feito'), 6, 'preparo: seis vagas fora do ar, texto e vaga');

-- ── Com caso separado ligado à vaga ──────────────────────────────────────────
select pg_temp.denuncia(101, vaga => 41), pg_temp.denuncia(102, turno => 62), pg_temp.denuncia(103, chamada => 73),
       pg_temp.denuncia(104, escondido => 84);
select is(pg_temp.reexibe(41), 'conteudo_em_denuncia vaga_id | conteudo_em_denuncia vaga_id', 'pela vaga');
select is(pg_temp.reexibe(42), 'conteudo_em_denuncia vaga_id | conteudo_em_denuncia vaga_id', 'pelo turno');
select is(pg_temp.reexibe(43), 'conteudo_em_denuncia vaga_id | conteudo_em_denuncia vaga_id', 'pela chamada');
select is(pg_temp.reexibe(44), 'conteudo_em_denuncia vaga_id | conteudo_em_denuncia vaga_id', 'pelo conteúdo');
select is((select string_agg(privado.vaga_oculta(pg_temp.id(n))::text || privado.texto_da_vaga_oculto(pg_temp.id(n))::text, ' ' order by n)
             from unnest(array[41, 42, 43, 44]) n), 'truetrue truetrue truetrue truetrue', 'e nada voltou ao ar');

-- ── Sem caso separado ────────────────────────────────────────────────────────
select pg_temp.denuncia(105, vaga => 45, separada => false), pg_temp.denuncia(106, vaga => 46);
update privado.denuncia_detalhe set separada_em = null where ocorrencia_id = pg_temp.id(106);
select is(pg_temp.reexibe(45), 'feito | feito', 'com denúncia comum em aberto, volta');
select is(pg_temp.reexibe(46), 'feito | feito', 'desfeita a separação, volta');

-- ── Separar pelo comando ─────────────────────────────────────────────────────
select is(privado.operacao_separar_denuncia(pg_temp.id(105), 'Caso sintético, separado pela prova', pg_temp.id(3), true) ->> 'separada',
  'true', 'o comando de separar segue funcionando');
select is(pg_temp.comando('operacao_moderar_conteudo', 45, 'ocultar') || ' | ' || pg_temp.comando('operacao_moderar_conteudo', 45, 'reexibir'),
  'feito | conteudo_em_denuncia vaga_id', 'e, separado o caso, a vaga não volta');

-- ── As outras ligações ───────────────────────────────────────────────────────
select pg_temp.comando(f, n, 'ocultar') from unnest(array['operacao_moderar_texto', 'operacao_moderar_conteudo']) f, unnest(array[47, 49, 50]) n;
select pg_temp.denuncia(107), pg_temp.denuncia(112, vaga => 48);
insert into privado.retirada_ligada_a_denuncia (ocorrencia_id, retirada)
select pg_temp.id(107), v.ocorrencia_id from privado.vaga_ocultada v where v.vaga_id = pg_temp.id(47);
select is(pg_temp.reexibe(47), 'conteudo_em_denuncia vaga_id | conteudo_em_denuncia vaga_id', 'pela retirada ligada ao caso');
select is(pg_temp.reexibe(49), 'conteudo_em_denuncia vaga_id | conteudo_em_denuncia vaga_id', 'pela vaga do mesmo evento com o mesmo texto');
select is(pg_temp.reexibe(50), 'feito | feito', 'a do mesmo evento com outro texto volta');

-- ── Manter e desfazer separação também devolvem: conferem os mesmos casos ────
select pg_temp.denuncia(108, vaga => 51, separada => false, motivo => 'violencia_mulher'), pg_temp.denuncia(110, vaga => 52, separada => false);
update privado.denuncia_detalhe set conteudo = 'texto_vaga' where ocorrencia_id in (pg_temp.id(108), pg_temp.id(110));
update privado.denuncia_detalhe set escondido_id = privado.esconder_conteudo(pg_temp.id(108)) where ocorrencia_id = pg_temp.id(108);
select pg_temp.denuncia(109, vaga => 51);
select is(pg_temp.tenta(format('select privado.aplicar_decisao(%L, %L, %L, %L, %L, false, null)', pg_temp.id(108), 'manter',
            'O texto descreve o serviço da vaga', pg_temp.id(3), '{}')), 'conteudo_em_denuncia vaga_id', 'manter é recusado');
select privado.operacao_separar_denuncia(pg_temp.id(110), 'Caso sintético, separado pela prova', pg_temp.id(3), true);
select pg_temp.denuncia(111, vaga => 52);
-- Desde 20261225372500, o "liberar" só solta caso separado que alguém marcou.
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo) values (pg_temp.id(110), 'nao_menor', pg_temp.id(3), privado.agora(), 'Olhado, caso sintético');
select privado.operacao_liberar_com_regra(pg_temp.id(110), 'Caso sintético, liberado pela prova', pg_temp.id(3), 'sem-retirada');
select is(array[privado.texto_da_vaga_oculto(pg_temp.id(51)), privado.texto_da_vaga_oculto(pg_temp.id(52))], array[true, true],
  'e o texto segue fora do ar: no manter e ao desfazer a separação de um caso, havendo outro');

-- ── A recusa não conta que há um caso ────────────────────────────────────────
select pg_temp.denuncia(113, vaga => 53);
select is(pg_temp.reexibe(53), 'campo_invalido texto_nao_ocultado | campo_invalido vaga_nao_ocultada',
  'vaga que não está oculta responde o de sempre');

-- ── Permissões ───────────────────────────────────────────────────────────────
select ok(not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r,
    unnest(array['privado.vagas_da_denuncia(uuid)', 'privado.vaga_com_caso_separado(uuid)', 'privado.travar_vagas_da_denuncia(uuid)']) f
    where has_function_privilege(r, f, 'execute')), 'as funções novas não se chamam de fora');
select ok(has_function_privilege('service_role', 'privado.operacao_moderar_conteudo(uuid,text,text,uuid)', 'execute')
      and has_function_privilege('service_role', 'privado.operacao_moderar_texto(uuid,text,text,uuid)', 'execute')
      and not has_function_privilege('authenticated', 'privado.operacao_moderar_conteudo(uuid,text,text,uuid)', 'execute'),
  'e os comandos continuam com quem os chamava');

select * from finish();
rollback;
