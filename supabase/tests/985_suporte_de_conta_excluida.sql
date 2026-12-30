-- 985_suporte_de_conta_excluida.sql
--
-- O suporte sem resposta de quem excluiu a conta é encerrado no dia em que o texto sai, e o prazo conta daí (20261224291000; D4).
--   11  conta excluída em 01/01/2032      12  conta aberta      13  conta excluída muito antes, com o texto já apagado
--   14 e 15  contas excluídas em 10/01/2032; a 14 tem uma contestação aberta      1  equipe
-- As contas 11, 14 e 15 usam a rotina de verdade: o texto sai 15 dias depois. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2032-01-15 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-985';
select plan(42);
select set_config('privado.retencao', 'on', true);
delete from public.ocorrencia;
select set_config('privado.retencao', 'off', true);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('98500000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
create function pg_temp.estado(n int) returns text language sql as
  $$ select case when resolvido_em is null then 'aberto' else resultado || ' em ' || to_char(resolvido_em at time zone 'UTC', 'YYYY-MM-DD') end from public.ocorrencia where id = pg_temp.id(n) $$;
create function pg_temp.vence(n int) returns text language sql as
  $$ select classe || ' ' || coalesce(to_char(vence_em at time zone 'UTC', 'YYYY-MM-DD'), espera) from privado.prazo_da_ocorrencia(pg_temp.id(n)) $$;
-- A guarda da apuração, no que este teste usa: a ordem sobre a ocorrência citada em frila.teste_ordem.
do $$ begin
  if to_regprocedure('privado.casos_que_prendem(text,uuid)') is not null then
    alter function privado.casos_que_prendem(text, uuid) rename to casos_que_prendem_de_verdade;
    alter function privado.ordens_que_prendem(text, uuid) rename to ordens_que_prendem_de_verdade;
  end if;
end $$;
create function pg_temp.ligar_guarda() returns void language plpgsql as $$ begin
  create function privado.casos_que_prendem(p_origem text, p_id uuid) returns uuid[] language sql stable as $f$ select '{}'::uuid[] $f$;
  create function privado.ordens_que_prendem(p_origem text, p_id uuid) returns uuid[] language sql stable as
    $f$ select case when p_origem = 'ocorrencia' and p_id::text = current_setting('frila.teste_ordem', true) then array[p_id] else '{}' end $f$;
end $$;

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em, criado_em)
select pg_temp.id(n), 'contratante', 'Pessoa Sintética ' || n, 'c985-' || n || '@frila.test', '1990-01-01', '2026-11-13', now(), '2025-01-01' from unnest(array[1, 2, 11, 12, 13, 14, 15]) n;
insert into public.ocorrencia (id, tipo, origem, autor_id, usuario_id, motivo, relato, criada_em) values
  (pg_temp.id(101), 'suporte',          'app', pg_temp.id(11), null, 'outro',    null, '2031-12-20'),  -- comum
  (pg_temp.id(102), 'suporte',          'app', pg_temp.id(11), null, 'outro',    null, '2031-12-21'),  -- a equipe marca como pedido sobre os dados
  (pg_temp.id(103), 'suporte',          'app', pg_temp.id(11), null, 'conduta',  null, '2031-12-22'),  -- preso por ordem
  (pg_temp.id(104), 'denuncia',         null,  pg_temp.id(11), pg_temp.id(2),  'outro', 'Relato sintético', '2031-12-20'),
  (pg_temp.id(105), 'contestacao',      null,  pg_temp.id(14), pg_temp.id(14), 'Contestação de suspensão', 'Relato sintético', '2031-12-20'),
  (pg_temp.id(106), 'revisao_despacho', null,  pg_temp.id(14), null, 'revisao_despacho', 'Relato sintético', '2031-12-20'),
  (pg_temp.id(107), 'suporte',          'app', pg_temp.id(12), null, 'outro',    null, '2031-12-20'),  -- conta aberta
  (pg_temp.id(108), 'suporte',          'app', pg_temp.id(13), null, '[removido por exclusão de conta]', null, '2027-02-01'),  -- texto apagado antes desta mudança
  (pg_temp.id(109), 'suporte',          'app', pg_temp.id(11), null, 'atraso',   null, '2031-12-19'),  -- respondido a tempo
  (pg_temp.id(111), 'suporte',          'app', pg_temp.id(12), null, '[removido por exclusão de conta]', null, '2031-12-20'),  -- conta aberta com a marca de texto removido
  (pg_temp.id(112), 'suporte',          'app', pg_temp.id(15), null, 'outro',    null, '2031-12-20'),  -- o texto sai em 25/01
  (pg_temp.id(113), 'suporte',          'app', pg_temp.id(14), null, 'outro',    null, '2031-12-20');  -- da mesma conta da contestação aberta
update public.ocorrencia set resolvido_em = '2031-12-23', resultado = 'Respondido' where id = pg_temp.id(109);
update public.usuario set estado = 'anonimizada', email = null, telefone = null,
       anonimizado_em = case id when pg_temp.id(11) then '2032-01-01 12:00:00+00'::timestamptz when pg_temp.id(13) then '2027-03-01 12:00:00+00' else '2032-01-10 12:00:00+00' end
 where id in (pg_temp.id(11), pg_temp.id(13), pg_temp.id(14), pg_temp.id(15));

-- ── A. Antes dos 15 dias, a equipe vê ──────────────────────────────────────────
select is((select string_agg(right(ocorrencia_id::text, 3) || ' ' || categoria || ' ' || to_char(texto_sai_a_partir_de at time zone 'UTC', 'DD/MM'), ', ' order by ocorrencia_id) from privado.suporte_de_conta_excluida()),
  '101 outro 16/01, 102 outro 16/01, 103 conduta 16/01, 112 outro 25/01, 113 outro 25/01', 'A1 aparecem os cinco pedidos abertos que ainda têm texto, com o dia em que ele sai');
create temp table a as select privado.executar_retencao_diaria() as j;
-- Sem as funções da guarda, só o passo dela pode falhar.
select is((select count(*)::int from a, jsonb_array_elements(j -> 'falhas') f where f ->> 'passo' <> 'guarda_da_apuracao_vencida'), 0, 'A2 a rotina roda sem falha');
select is((select (j -> 'suporte_de_conta_excluida') - 'presos' from a), '{"a_ler": 5, "encerrados": 0}'::jsonb, 'A3 nada se encerra, e há cinco por ler');
select is((select count(*)::int from pgmq.q_email where message ->> 'codigo' = 'suporte_de_conta_excluida' and (message ->> 'valor')::numeric = 5), 1, 'A4 a equipe recebe um alerta, só com a contagem');
select is(pg_temp.estado(101) || ', ' || (select motivo from public.ocorrencia where id = pg_temp.id(101)), 'aberto, outro', 'A5 o pedido continua aberto e com texto');
-- O operador das ações abaixo é da lista da equipe (20261225230000).
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(1)) on conflict do nothing;
select ok(privado.operacao_marcar_suporte(pg_temp.id(102), 'pedido_de_dados', pg_temp.id(1)), 'A6 a equipe marca um deles');

-- ── B. O texto sai, mas a guarda ainda não está no banco ───────────────────────
select pg_temp.agora('2032-01-16 12:00:00');
create temp table b as select privado.executar_retencao_diaria() as j;
select is((select motivo from public.ocorrencia where id = pg_temp.id(101)), '[removido por exclusão de conta]', 'B1 quinze dias depois, o texto sai');
select is(pg_temp.estado(101), 'aberto', 'B2 sem a guarda, o pedido não se encerra');
select is((select to_char(saiu_em at time zone 'UTC', 'YYYY-MM-DD') from privado.texto_do_suporte_saiu where ocorrencia_id = pg_temp.id(101)), '2032-01-16', 'B3 mas o dia em que o texto saiu fica anotado');
select is((select string_agg(right(ocorrencia_id::text, 3), ',' order by ocorrencia_id) from privado.suporte_de_conta_excluida()), '112,113', 'B4 sem texto, já não há o que ler; ficam os que ainda têm');

-- ── C. Com a guarda ────────────────────────────────────────────────────────────
select pg_temp.ligar_guarda();
select set_config('frila.teste_ordem', pg_temp.id(103)::text, true);
select pg_temp.agora('2032-01-20 12:00:00');
select is(privado.encerrar_suporte_de_conta_excluida(), '{"a_ler": 2, "presos": 1, "encerrados": 3}'::jsonb, 'C1 encerra os três que nada prende');
select is(pg_temp.estado(101), 'Encerrado sem resposta: conta excluída em 2032-01-20', 'C2 com o resultado que diz a verdade');
select is(pg_temp.vence(101), 'suporte_sem_resposta 2033-01-16', 'C3 e os 12 meses contam do dia em que o texto saiu');
select is(pg_temp.vence(102), 'suporte_ligado 2037-01-16', 'C4 o que é pedido sobre os dados fica 5 anos, do mesmo dia');
select is(pg_temp.estado(103), 'aberto', 'C5 o que uma ordem prende continua aberto');
select is(pg_temp.estado(107) || ', ' || pg_temp.estado(111) || ', ' || pg_temp.estado(109), 'aberto, aberto, Respondido em 2031-12-23', 'C6 o de conta aberta e o já respondido não mudam');
select is(pg_temp.estado(112), 'aberto', 'C6b nem o de conta excluída que ainda tem texto');
select is(pg_temp.vence(109), 'suporte 2032-12-23', 'C7 o respondido conta da resposta, e não da saída do texto');
select is(pg_temp.vence(108), 'suporte_sem_resposta 2033-01-20', 'C8 texto apagado antes desta mudança, sem data: conta do dia do encerramento');
select is(privado.encerrar_suporte_de_conta_excluida() ->> 'encerrados', '0', 'C9 repetir não encerra de novo');

-- ── D. O que nunca se encerra sozinho ──────────────────────────────────────────
select pg_temp.agora('2032-01-26 12:00:00');
create temp table d as select privado.executar_retencao_diaria() as j;
select is((select string_agg(relato, ',') from public.ocorrencia where id in (pg_temp.id(104), pg_temp.id(105), pg_temp.id(106))), null, 'D1 o relato da denúncia, da contestação e da revisão saiu');
select is(pg_temp.estado(104) || ', ' || pg_temp.estado(105) || ', ' || pg_temp.estado(106), 'aberto, aberto, aberto', 'D2 e as três continuam abertas: a equipe decide');
select is(pg_temp.estado(112) || ', ' || pg_temp.vence(112), 'Encerrado sem resposta: conta excluída em 2032-01-26, suporte_sem_resposta 2033-01-26', 'D2b o suporte se encerra no mesmo dia em que o texto sai');
select is(pg_temp.estado(113), 'aberto', 'D2c menos o de quem tem contestação em apuração');
select is(pg_temp.vence(104) || ', ' || pg_temp.vence(105), 'denuncia sem_resposta, contestacao sem_resposta', 'D3 denúncia e contestação abertas não têm data');
select is(pg_temp.vence(106), 'revisao_despacho 2037-01-10', 'D4 a revisão conta 5 anos da exclusão da conta');

-- ── E. A ordem acaba ───────────────────────────────────────────────────────────
select set_config('frila.teste_ordem', '', true);
select pg_temp.agora('2032-06-01 12:00:00');
-- O texto saiu em B, sem a guarda no banco: a cópia ficou pendente e entrou na guarda na rotina de D, com a ordem em vigor. Ela
-- sai pelo passo da guarda, que na rotina roda depois do encerramento do suporte.
select is(privado.limpar_guarda_da_apuracao(), 1, 'E0 acabada a ordem, a cópia que ela prendia sai da guarda');
select is(privado.encerrar_suporte_de_conta_excluida() ->> 'encerrados', '1', 'E1 sem a ordem, o pedido se encerra');
select is(pg_temp.vence(103), 'suporte_sem_resposta 2033-01-26', 'E2 e conta do último dia em que a rotina o viu preso');

-- ── F. O prazo ─────────────────────────────────────────────────────────────────
select pg_temp.agora('2033-01-16 11:59:59');
select is(privado.apagar_ocorrencias_vencidas() ->> 'apagadas', '1', 'F1 um segundo antes dos 12 meses, só sai o que foi respondido em 2031');
select pg_temp.agora('2033-01-16 12:00:00');
select is(privado.apagar_ocorrencias_vencidas() -> 'por_classe', '{"suporte_sem_resposta": 1}'::jsonb, 'F2 nos 12 meses, sai o pedido, numa classe à parte da dos respondidos');
select is((select string_agg(right(id::text, 3), ',' order by id) from public.ocorrencia where id::text like '98500000-%'), '102,103,104,105,106,107,108,111,112,113', 'F3 e só ele');

-- ── G. A cópia na guarda, e os números ─────────────────────────────────────────
insert into public.ocorrencia (id, tipo, origem, autor_id, motivo, criada_em) values (pg_temp.id(110), 'suporte', 'app', pg_temp.id(11), '[removido por exclusão de conta]', '2032-12-01');
do $$ begin
  if to_regclass('privado.guarda_da_apuracao') is null then
    create table privado.guarda_da_apuracao (origem text, origem_id uuid, dados jsonb, nunca_antes_de timestamptz);
  end if;
end $$;
insert into privado.guarda_da_apuracao (origem, origem_id, dados, nunca_antes_de) values ('ocorrencia', pg_temp.id(110), '{}', privado.agora());
select is(privado.encerrar_suporte_de_conta_excluida() ->> 'encerrados' || ' ' || pg_temp.estado(110), '0 aberto', 'G1 com cópia do texto na guarda, o pedido continua aberto');
delete from privado.guarda_da_apuracao where origem_id = pg_temp.id(110);
select is(privado.encerrar_suporte_de_conta_excluida() ->> 'encerrados', '1', 'G2 a cópia saiu, e ele se encerra');
select is((select count(*)::int from pg_views v where v.schemaname in ('public', 'privado', 'metrica') and v.definition ~ 'resolvido_em|ocorrencia.*resultado'), 0, 'G3 nenhuma visão de número conta pedido encerrado como respondido');
select is(privado.resultado_sem_resposta(), 'Encerrado sem resposta: conta excluída', 'G4 a frase é a do Jurídico');
select ok(not has_function_privilege('service_role', 'privado.encerrar_suporte_de_conta_excluida()', 'execute') and has_function_privilege('service_role', 'privado.suporte_de_conta_excluida()', 'execute')
  and not has_table_privilege('service_role', 'privado.texto_do_suporte_saiu', 'select'), 'G5 a equipe lê a lista, e só a rotina encerra');

-- ── H. A cópia pendente de um texto cuja ordem já acabou não fica para trás ────
-- Com as funções da guarda de verdade, ordem marcada de verdade e a rotina inteira. A 1 é a equipe.
select pg_temp.agora('2033-02-01 12:00:00');
insert into public.ocorrencia (id, tipo, origem, autor_id, motivo, criada_em)
select pg_temp.id(n), 'suporte', 'app', pg_temp.id(11), 'outro', '2033-01-01' from unnest(array[114, 115]) n;
create temp table h as select n, privado.operacao_marcar_ordem('ocorrencia', pg_temp.id(n), 'Ofício sintético 985', null, pg_temp.id(1)) as ordem from unnest(array[114, 115]) n;
-- A cópia falha quando o texto sai: as funções da guarda não respondem.
drop function privado.casos_que_prendem(text, uuid);
drop function privado.ordens_que_prendem(text, uuid);
select set_config('privado.retencao', 'on', true);
update public.ocorrencia set motivo = '[removido por exclusão de conta]' where id in (pg_temp.id(114), pg_temp.id(115));
select set_config('privado.retencao', 'off', true);
alter function privado.casos_que_prendem_de_verdade(text, uuid) rename to casos_que_prendem;
alter function privado.ordens_que_prendem_de_verdade(text, uuid) rename to ordens_que_prendem;
create function pg_temp.guardado(n int) returns text language sql as $$
  select 'pendentes ' || (select count(*) from privado.guarda_pendente) || ', cópias ' || (select count(*) from privado.guarda_da_apuracao where origem_id = pg_temp.id(n)) $$;
select is(pg_temp.guardado(114) || ' e ' || (select count(*) from privado.guarda_da_apuracao where origem_id = pg_temp.id(115)), 'pendentes 2, cópias 0 e 0', 'H1 os dois textos saem, e as duas cópias ficam pendentes');
-- A ordem sobre o 114 acaba antes da tentativa seguinte; a do 115 continua.
select privado.operacao_encerrar_ordem((select ordem from h where n = 114), pg_temp.id(1));
select pg_temp.agora('2033-02-02 12:00:00');
create temp table h1 as select privado.executar_retencao_diaria() as j;
select is(pg_temp.guardado(114) || ', ' || pg_temp.estado(114), 'pendentes 0, cópias 0, Encerrado sem resposta: conta excluída em 2033-02-02',
  'H2 a rodada seguinte esvazia a pendência sem guardar o texto cuja ordem acabou');
select is(pg_temp.guardado(115) || ', ' || pg_temp.estado(115), 'pendentes 0, cópias 1, aberto', 'H3 o que a ordem ainda prende vai para a guarda');
select privado.operacao_encerrar_ordem((select ordem from h where n = 115), pg_temp.id(1));
select pg_temp.agora('2033-02-03 12:00:00');
create temp table h2 as select privado.executar_retencao_diaria() as j;
select is(pg_temp.guardado(115), 'pendentes 0, cópias 0', 'H4 acabada a ordem, a cópia sai da guarda na rodada seguinte');
select pg_temp.agora('2033-02-04 12:00:00');
create temp table h3 as select privado.executar_retencao_diaria() as j;
select is(pg_temp.estado(115), 'Encerrado sem resposta: conta excluída em 2033-02-04', 'H5 e na outra o pedido se encerra');

select * from finish();
rollback;
