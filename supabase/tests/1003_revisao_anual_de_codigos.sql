-- 1003_revisao_anual_de_codigos.sql
--
-- A revisão anual dos códigos, por lote (20261225210000): a lista, manter, apagar, o motivo, o que tem caso guardado, o registro,
-- o aviso, o prazo do registro e a liberação por e-mail de caso separado. As disputas estão em scripts/corrida-texto-retirado.sh. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1003';
select plan(73);
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10030000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return r;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
create function pg_temp.manter(tipo text, mes text, motivo text, op int default 8) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_manter_codigos(%L, %L, %L, %L)::text', tipo, mes, motivo, pg_temp.id(op))) $$;
create function pg_temp.apagar(tipo text, mes text, motivo text, op int default 8) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_apagar_codigos(%L, %L, %L, %L)::text', tipo, mes, motivo, pg_temp.id(op))) $$;
create function pg_temp.registro() returns text language sql as $$
  select coalesce(string_agg(format('%s %s %s %s %s', tipo, to_char(lote, 'MM/YYYY'), acao, motivo, quantidade), '; ' order by id), '')
    from privado.revisao_de_codigo
$$;
create function pg_temp.avisos() returns text language plpgsql as $$
begin
  delete from privado.alerta_emitido where codigo like 'codigos_de_reenvio%';
  perform privado.vigiar_reenvio();
  return (select coalesce(string_agg(codigo, ', ' order by codigo), '') from privado.alerta_emitido where codigo like 'codigos_de_reenvio%');
end $$;

-- Contas: 8 é da equipe; 10 é da equipe, suspensa; 17 não é da equipe.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Conta sintética zq', 'c1003-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[8, 10, 17]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8)), (pg_temp.id(10));
update public.usuario set estado = 'suspensa' where id = pg_temp.id(10);

-- ── Massa ─────────────────────────────────────────────────────────────────────
-- Casos guardados: 701 de foto; 702, 703 e 705 de texto.
insert into privado.conteudo_escondido (id, conteudo, referencia, original, regra_aplicada, decisao, decisao_motivo, decidido_em, codigo_em)
select pg_temp.id(700 + n), case when n = 1 then 'foto_perfil' else 'texto_perfil' end, gen_random_uuid(), '{}', 'ofensa', 'retirar',
       'Motivo sintético da decisão', privado.agora(), privado.agora()
  from unnest(array[1, 2, 3, 5]) n;
-- Foto. 01/2026: 801 sem caso, 802 com caso, 803 sem caso, do último instante do mês em Brasília. 02/2026: 804 já no prazo e 805
-- ainda não. 03/2026: 806, fora do prazo.
insert into privado.codigo_de_reenvio (id, exato, criado_em)
select pg_temp.id(800 + n), repeat(n::text, 64), em::timestamptz
  from (values (1, '2026-01-20 12:00-03'), (2, '2026-01-15 12:00-03'), (3, '2026-01-31 23:30-03'), (4, '2026-02-05 12:00-03'),
               (5, '2026-02-20 12:00-03'), (6, '2026-03-01 12:00-03')) x (n, em);
insert into privado.codigo_do_caso (escondido_id, codigo_id) values (pg_temp.id(701), pg_temp.id(802));
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em, atualizado_em)
values (pg_temp.id(601), pg_temp.id(17), 'profissional', 'foto_perfil', 'sintetico/1003.jpg', 'image/jpeg', 1000, 'ocultada', now(), now());
insert into privado.foto_barrada (midia_id, codigo_id) values (pg_temp.id(601), pg_temp.id(801));
-- Texto. 12/2025: 904 sem caso, há mais de um ano. 01/2026: 901 sem caso, 902 (só de quem publicou) e 903 com caso. 02/2026: 905.
insert into privado.codigo_de_texto (id, codigo, escondido_id, so_do_autor, criado_em)
select pg_temp.id(900 + n), repeat(n::text, 64), pg_temp.id(caso), so, em::timestamptz
  from (values (1, null, false, '2026-01-10 12:00-03'), (2, 702, true, '2026-01-05 12:00-03'), (3, 703, false, '2026-01-25 12:00-03'),
               (4, null, false, '2025-12-10 12:00-03'), (5, 705, false, '2026-02-05 12:00-03')) x (n, caso, so, em);

-- ── A. A lista ───────────────────────────────────────────────────────────────
select set_eq('select * from privado.lotes_para_rever()',
  $$values ('foto', '01/2026', 3, 'nunca', 1), ('foto', '02/2026', 2, 'nunca', 0), ('texto', '12/2025', 1, 'nunca', 0),
           ('texto', '01/2026', 3, 'nunca', 2), ('texto', '02/2026', 1, 'nunca', 1)$$,
  'A1 os lotes com código há 11 meses sem revisão, contados inteiros, no mês de Brasília');
select is(pg_get_function_result('privado.lotes_para_rever()'::regprocedure),
  'TABLE(tipo text, mes text, quantos integer, ultima_revisao text, com_caso_guardado integer)', 'A2 e nada além disso: sem número de código, situação nem categoria');
select is((select tipo || ' ' || mes from privado.lotes_para_rever() limit 1), 'texto 12/2025', 'A3 o mais antigo primeiro');
select is(pg_temp.avisos(), 'codigos_de_reenvio_revisao_atrasada', 'A4 com um lote há mais de um ano, o aviso diz que está atrasada');
select is((select array_agg(a.attname::text order by a.attnum) from pg_attribute a where a.attrelid = 'privado.revisao_de_codigo'::regclass and a.attnum > 0 and not a.attisdropped),
  array['id', 'tipo', 'lote', 'acao', 'motivo', 'quantidade', 'feito_por', 'feito_em'], 'A5 o registro não tem onde guardar código, número de código nem categoria');

-- ── B. Quem pode, e o que recusa ─────────────────────────────────────────────
select is(pg_temp.manter('foto', '01/2026', 'em_uso', 17), 'sem_permissao operador_id', 'B1 quem não é da equipe não mantém');
select is(pg_temp.apagar('foto', '01/2026', 'criado_por_erro', 17), 'sem_permissao operador_id', 'B2 nem apaga');
select is(pg_temp.manter('foto', '01/2026', 'em_uso', 10), 'campo_invalido operador_id', 'B3 conta suspensa não revê');
select is(pg_temp.tenta($$select privado.operacao_manter_codigos('foto', '01/2026', 'em_uso', null)::text$$), 'campo_obrigatorio operador_id', 'B4 sem operador');
select is(pg_temp.manter('audio', '01/2026', 'em_uso'), 'campo_invalido tipo', 'B5 o tipo é foto ou texto');
select is(pg_temp.manter(null, '01/2026', 'em_uso'), 'campo_invalido tipo', 'B6 e é obrigatório');
select is(pg_temp.manter('foto', '1/2026', 'em_uso'), 'campo_invalido mes', 'B7 o mês como a lista mostra');
select is(pg_temp.manter('foto', '13/2026', 'em_uso'), 'campo_invalido mes', 'B8 mês que existe');
select is(pg_temp.manter('foto', null, 'em_uso'), 'campo_invalido mes', 'B9 e é obrigatório');
select is(pg_temp.manter('foto', '01/2026', null), 'campo_obrigatorio motivo', 'B10 sem motivo não se revê');
select is(pg_temp.apagar('foto', '01/2026', ''), 'campo_obrigatorio motivo', 'B11 nem com ele vazio');
select is(pg_temp.manter('foto', '01/2026', 'funcao_encerrada'), 'campo_invalido motivo', 'B12 motivo de apagar não serve para manter');
select is(pg_temp.apagar('foto', '01/2026', 'em_uso'), 'campo_invalido motivo', 'B13 função em uso não serve para apagar');
select is(pg_temp.apagar('foto', '01/2026', 'caso_guardado'), 'campo_invalido motivo', 'B14 nem caso guardado');
select is(pg_temp.apagar('foto', '01/2026', 'porque sim'), 'campo_invalido motivo', 'B15 a lista de motivos é fechada');
select is(pg_temp.manter('foto', '05/2024', 'em_uso'), 'nao_encontrado lote', 'B16 lote que não existe');
select is(pg_temp.apagar('foto', '03/2026', 'criado_por_erro'), 'fora_da_revisao lote', 'B17 lote que ainda não está no prazo');
select is(pg_temp.manter('foto', '01/2026', 'caso_guardado'), 'campo_invalido motivo', 'B18 num lote misto, o motivo é o do resto');
select ok((select count(*) = 6 from privado.codigo_de_reenvio) and (select count(*) = 5 from privado.codigo_de_texto) and pg_temp.registro() = ''
          and not exists (select 1 from privado.codigo_de_reenvio where revisto_em is not null)
          and not exists (select 1 from privado.codigo_de_texto where revisto_em is not null), 'B19 nada mudou nas recusas');

-- ── C. Manter ────────────────────────────────────────────────────────────────
select is(pg_temp.manter('foto', '01/2026', 'em_uso')::jsonb, '{"com_caso_guardado_mantidos": 1, "mantidos": 2}', 'C1 mantém o lote');
select is((select array_agg(id order by id) from privado.codigo_de_reenvio where revisto_em = privado.agora()),
  array[pg_temp.id(801), pg_temp.id(802), pg_temp.id(803)], 'C2 a data vai no lote inteiro, e em nenhum outro');
select is(pg_temp.registro(), 'foto 01/2026 manter caso_guardado 1; foto 01/2026 manter em_uso 2', 'C3 o de caso guardado é registrado como tal');
select ok((select bool_and(feito_por = pg_temp.id(8) and feito_em = privado.agora()) from privado.revisao_de_codigo), 'C4 com quem e quando');
select is(pg_temp.manter('foto', '01/2026', 'em_uso'), 'fora_da_revisao lote', 'C5 mantido sai da lista');
select is(pg_temp.manter('foto', '02/2026', 'em_uso')::jsonb, '{"com_caso_guardado_mantidos": 0, "mantidos": 2}', 'C6 o lote vai inteiro, também o que ainda não venceu');
select is(pg_temp.manter('texto', '02/2026', 'caso_guardado')::jsonb, '{"com_caso_guardado_mantidos": 1, "mantidos": 0}', 'C7 lote só de casos guardados aceita o motivo');

-- ── D. Apagar ────────────────────────────────────────────────────────────────
delete from privado.revisao_de_codigo;
update privado.codigo_de_reenvio set revisto_em = null;
update privado.codigo_de_texto set revisto_em = null;
select is(pg_temp.apagar('foto', '01/2026', 'criado_por_erro')::jsonb, '{"com_caso_guardado_mantidos": 1, "apagados": 2}', 'D1 apaga o que não tem caso');
select is((select array_agg(id order by id) from privado.codigo_de_reenvio where id in (pg_temp.id(801), pg_temp.id(802), pg_temp.id(803))),
  array[pg_temp.id(802)], 'D2 o de caso guardado fica');
select ok((select revisto_em = privado.agora() from privado.codigo_de_reenvio where id = pg_temp.id(802))
          and exists (select 1 from privado.codigo_do_caso where codigo_id = pg_temp.id(802)), 'D3 revisto, e ligado ao caso');
select is((select coalesce(codigo_id::text, '-') from privado.foto_barrada where midia_id = pg_temp.id(601)), '-', 'D4 a barrada que citava um apagado segue para uma pessoa');
select is(pg_temp.registro(), 'foto 01/2026 manter caso_guardado 1; foto 01/2026 apagar criado_por_erro 2', 'D5 o registro separa o que ficou do que saiu');
create temp table antes as select id, escondido_id, so_do_autor from privado.codigo_de_texto where escondido_id is not null;
select is(pg_temp.apagar('texto', '01/2026', 'funcao_encerrada')::jsonb, '{"com_caso_guardado_mantidos": 2, "apagados": 1}', 'D6 o mesmo no texto');
select set_eq('select id, escondido_id, so_do_autor from privado.codigo_de_texto where escondido_id is not null', 'select * from antes',
  'D7 os de caso guardado ficam como estavam, com o mesmo alcance');
delete from privado.revisao_de_codigo;
select is(pg_temp.apagar('texto', '02/2026', 'calculo_mudou')::jsonb, '{"com_caso_guardado_mantidos": 1, "apagados": 0}', 'D8 lote só de casos guardados não perde nada');
select is(pg_temp.registro(), 'texto 02/2026 manter caso_guardado 1', 'D9 e é registrado como mantido');
select is(pg_temp.apagar('foto', '02/2026', 'ordem_ou_lei')::jsonb, '{"com_caso_guardado_mantidos": 0, "apagados": 2}', 'D10 lote sem caso nenhum sai inteiro');
select is(pg_temp.apagar('texto', '12/2025', 'funcao_encerrada')::jsonb, '{"com_caso_guardado_mantidos": 0, "apagados": 1}', 'D11 também o atrasado');

-- ── E. O aviso, e o efeito ───────────────────────────────────────────────────
select ok(pg_temp.avisos() = '' and not exists (select 1 from privado.lotes_para_rever()), 'E1 tudo revisto: sem lote e sem aviso');
select set_config('frila.agora', '2027-02-05 12:00:00+00', true) \g /dev/null
select is(pg_temp.avisos(), 'codigos_de_reenvio_para_rever', 'E2 entre 11 e 12 meses, o aviso de rever');
select set_config('frila.agora', '2027-02-05 14:00:00+00', true) \g /dev/null
select privado.vigiar_reenvio() \g /dev/null
select is((select (ultimo_em = '2027-02-05 12:00:00+00')::text || ' ' || suprimidos from privado.alerta_emitido where codigo = 'codigos_de_reenvio_para_rever'), 'true 0',
  'E3 uma vez por dia');
select set_config('frila.agora', '2027-03-15 12:00:00+00', true) \g /dev/null
select is(pg_temp.avisos(), 'codigos_de_reenvio_revisao_atrasada', 'E4 passado o ano, atrasada');
select is((select count(*)::int from privado.codigo_de_reenvio where id = pg_temp.id(806)), 1, 'E5 e nada sai sozinho');
-- As condições para ligar têm o teste 1031. Aqui interessa o que acontece com a chave ligada.
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select '{}'::text[] $$;
select privado.chave_do_reenvio() \g /dev/null
-- Valores de teste, que não são os do servidor.
insert into privado.reenvio_limite (distancia, texto_minimo) values (11, 20);
select privado.mudar_denuncia_urgente(true, 'teste sintetico') \g /dev/null
insert into privado.codigo_de_texto (codigo, criado_em) values (privado.codigo_do_texto('Frase sintética de um lote antigo'), '2025-11-10 12:00-03');
select ok(privado.texto_retirado('Frase sintética de um lote antigo'), 'E6 o texto de um código sem caso é recusado');
select pg_temp.apagar('texto', '11/2025', 'funcao_encerrada') \g /dev/null
select ok(not privado.texto_retirado('Frase sintética de um lote antigo'), 'E7 apagado o lote, pode ser escrito de novo');

-- ── F. O registro ────────────────────────────────────────────────────────────
create function pg_temp.grava(tipo text, acao text, motivo text, n int, op int) returns void language sql as $$
  insert into privado.revisao_de_codigo (tipo, lote, acao, motivo, quantidade, feito_por) values (tipo, '2026-01-01', acao, motivo, n, pg_temp.id(op))
$$;
select throws_ok($$select pg_temp.grava('audio', 'manter', 'em_uso', 1, 8)$$, '23514', null, 'F1 só foto ou texto');
select throws_ok($$select pg_temp.grava('foto', 'trocar', 'funcao_encerrada', 1, 8)$$, '23514', null, 'F2 só manter ou apagar');
select throws_ok($$select pg_temp.grava('foto', 'apagar', 'outro', 1, 8)$$, '23514', null, 'F3 motivo da lista');
select throws_ok($$select pg_temp.grava('foto', 'apagar', 'em_uso', 1, 8)$$, '23514', null, 'F4 motivo que combina com o ato');
select throws_ok($$select pg_temp.grava('foto', 'manter', 'em_uso', 0, 8)$$, '23514', null, 'F5 ato sem código não se registra');
select throws_ok($$select pg_temp.grava('foto', 'manter', 'em_uso', 1, 999)$$, '23503', null, 'F6 quem assina existe');
delete from privado.revisao_de_codigo;
insert into privado.revisao_de_codigo (tipo, lote, acao, motivo, quantidade, feito_por, feito_em)
values ('foto', '2021-01-01', 'manter', 'em_uso', 1, pg_temp.id(8), privado.agora() - interval '5 years'),
       ('foto', '2021-02-01', 'manter', 'em_uso', 1, pg_temp.id(8), privado.agora() - interval '5 years' + interval '1 day');
select is(privado.executar_retencao_diaria() ->> 'revisoes_de_codigo_vencidas', '1', 'F7 a rotina diária apaga o registro com 5 anos');
select is(pg_temp.registro(), 'foto 02/2021 manter em_uso 1', 'F8 e só ele');
select ok((select c.relrowsecurity from pg_class c where c.oid = 'privado.revisao_de_codigo'::regclass)
          and not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r, unnest(array['select', 'insert', 'update', 'delete']) p
                           where has_table_privilege(r, 'privado.revisao_de_codigo', p)), 'F9 nenhum papel lê nem escreve o registro');
select ok(not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r, pg_proc p
                       where p.pronamespace = 'privado'::regnamespace and p.proname in ('codigos_de_reenvio', 'lotes_para_rever', 'rever_lote',
                             'operacao_manter_codigos', 'operacao_apagar_codigos', 'apagar_revisoes_de_codigo_vencidas') and has_function_privilege(r, p.oid, 'execute')),
  'F10 nenhum papel do app nem o service_role executa a revisão');

-- ── G. A liberação por e-mail e o caso separado ──────────────────────────────
-- O mesmo texto em três códigos: de um caso separado (710), de um caso comum guardado (711) e sem caso.
insert into privado.conteudo_escondido (id, conteudo, referencia, original, regra_aplicada, decisao, decisao_motivo, decidido_em, codigo_em)
select pg_temp.id(700 + n), 'texto_perfil', gen_random_uuid(), '{}', 'ofensa', 'retirar', 'Motivo sintético da decisão', privado.agora(), privado.agora()
  from unnest(array[10, 11]) n;
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo) values (pg_temp.id(720), 'denuncia', pg_temp.id(17), pg_temp.id(10), 'violencia_mulher');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, separada_em) values (pg_temp.id(720), 'texto_perfil', pg_temp.id(710), privado.agora());
insert into privado.codigo_de_texto (codigo, escondido_id)
select privado.codigo_do_texto('Frase sintética de três retiradas'), pg_temp.id(x) from (values (710), (711), (null)) x (x);
create function pg_temp.revisar(liberar boolean) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_revisar_texto(%L, %L, %L)::text', 'Frase sintética de três retiradas', pg_temp.id(8), liberar)) $$;
create function pg_temp.restam() returns text language sql as $$
  select count(*) || ' ' || (select count(*) from privado.liberacao_de_texto) from privado.codigo_de_texto
   where codigo = privado.codigo_do_texto('Frase sintética de três retiradas')
$$;
select is(pg_temp.revisar(true), 'caso_separado decida o caso e tire a separação antes de liberar', 'G1 com um código de caso separado, liberar recusa');
select is(pg_temp.restam(), '3 0', 'G2 e nada sai nem é registrado, nem os outros');
select is(array[pg_temp.revisar(false)::jsonb ->> 'casou', jsonb_array_length(pg_temp.revisar(false)::jsonb -> 'codigos')::text, pg_temp.restam()],
  array['true', '3', '3 0'], 'G3 sem liberar, a consulta continua mostrando');
update privado.denuncia_detalhe set separada_em = null where ocorrencia_id = pg_temp.id(720);
select is(pg_temp.revisar(true)::jsonb ->> 'liberado', 'true', 'G4 visto o caso, o comum guardado é liberado como antes');
select is(pg_temp.restam(), '0 3', 'G5 saem os três, e cada liberação fica registrada');

-- ── H. O prazo no calendário, e a troca do aviso ─────────────────────────────
-- Um código de 31/03 e, depois, um de 29/02. O histórico dos avisos só é limpo entre os dois cenários.
delete from privado.codigo_de_reenvio;
delete from privado.codigo_de_texto;
delete from privado.alerta_emitido where codigo like 'codigos_de_reenvio%';
insert into privado.codigo_de_reenvio (exato, criado_em) values (repeat('c', 64), '2026-03-31 12:00-03');
create function pg_temp.em(quando timestamptz) returns text language sql as $$
  select set_config('frila.agora', quando::text, true);
  select privado.vigiar_reenvio();
  select coalesce(string_agg(tipo || ' ' || mes, ', '), 'nada') from privado.lotes_para_rever();
$$;
create function pg_temp.historico() returns text language sql as $$
  select coalesce(string_agg(replace(codigo, 'codigos_de_reenvio_', '') || ' ' || to_char(ultimo_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI'),
                             '; ' order by codigo), '') from privado.alerta_emitido where codigo like 'codigos_de_reenvio%'
$$;
create temp table h (n int, visto text);
insert into h values (1, pg_temp.em('2027-02-28 11:59-03'));
select is((select visto from h where n = 1) || ' | ' || pg_temp.historico(), 'nada | ', 'H1 o de 31/03 ainda não venceu às 11h59 de 28/02');
insert into h values (2, pg_temp.em('2027-02-28 12:00-03'));
select is((select visto from h where n = 2) || ' | ' || pg_temp.historico(), 'foto 03/2026 | para_rever 28/02/2027 12:00', 'H2 onze meses depois é 28/02, e não 03/03');
insert into h values (3, pg_temp.em('2027-03-30 12:00-03'));
select is(pg_temp.historico(), 'para_rever 30/03/2027 12:00', 'H3 ainda é só para rever');
insert into h values (4, pg_temp.em('2027-03-31 12:00-03'));
select is(pg_temp.historico(), 'para_rever 30/03/2027 12:00; revisao_atrasada 31/03/2027 12:00', 'H4 passado o ano sai o de atrasada, sem o histórico limpo');
insert into h values (5, pg_temp.em('2027-04-01 12:00-03'));
select is(pg_temp.historico(), 'para_rever 30/03/2027 12:00; revisao_atrasada 01/04/2027 12:00', 'H5 e daí em diante só ele se repete');
delete from privado.codigo_de_reenvio;
delete from privado.alerta_emitido where codigo like 'codigos_de_reenvio%';
insert into privado.codigo_de_texto (codigo, criado_em) values (repeat('d', 64), '2028-02-29 12:00-03');
insert into h values (6, pg_temp.em('2029-01-29 11:59-03'));
select is((select visto from h where n = 6) || ' | ' || pg_temp.historico(), 'nada | ', 'H6 o de 29/02 não vence antes de 29/01');
insert into h values (7, pg_temp.em('2029-01-29 12:00-03'));
select is((select visto from h where n = 7) || ' | ' || pg_temp.historico(), 'texto 02/2028 | para_rever 29/01/2029 12:00', 'H7 e vence em 29/01');
insert into h values (8, pg_temp.em('2029-02-28 11:59-03'));
select ok(pg_temp.historico() !~ 'atrasada', 'H8 às 11h59 de 28/02 não está atrasado');
insert into h values (9, pg_temp.em('2029-02-28 12:00-03'));
select is(pg_temp.historico(), 'para_rever 28/02/2029 11:59; revisao_atrasada 28/02/2029 12:00', 'H9 faz um ano em 28/02, e não em 01/03');

select * from finish();
rollback;
