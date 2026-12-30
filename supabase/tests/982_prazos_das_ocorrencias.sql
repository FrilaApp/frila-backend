-- 982_prazos_das_ocorrencias.sql
--
-- Cada tipo de ocorrência tem prazo e sai inteiro quando ele vence (20261224291000; Jurídico, 24/12/2026, G1 e G2).
-- O relógio está em 11/01/2032, 12:00 UTC. Cinco anos antes é 11/01/2027, 12:00; doze meses antes, 11/01/2031, 12:00.
-- Em cada prazo há uma linha que vence naquele instante (sai) e uma que vence um segundo depois (fica). A tabela `caso` diz o que se
-- espera de cada uma, e o teste compara o que saiu com ela, linha por linha, antes e depois.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2032-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-982';
select plan(60);
-- As ocorrências do banco de exemplo já estariam vencidas em 2032 e entrariam na contagem.
select set_config('privado.retencao', 'on', true);
delete from public.ocorrencia;
select set_config('privado.retencao', 'off', true);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('98200000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.erro(sql text) returns text language plpgsql as $$
declare msg text;
begin
  execute sql;
  return 'sem erro';
exception when sqlstate 'PGRST' then
  get stacked diagnostics msg = message_text;
  return (msg::jsonb ->> 'code') || ' ' || coalesce(msg::jsonb ->> 'details', '-');
end $$;

-- 1 é a equipe, 2 é a casa, 11 a 24 são profissionais. 13 excluiu a conta há 5 anos; 14, um segundo depois disso.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em, criado_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c982-' || n || '@frila.test', '1990-01-01', '2026-11-13', now(), '2025-01-01' from unnest(array[1, 2, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24]) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 24) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 982', '98200000000121', 'food_service', 'Rua Sintética 982', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(2), pg_temp.id(21), 'administrador');
-- 31 acabou há exatos 5 anos; 32, um segundo depois disso; 33 e 34 são de 2030.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v.n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), v.fim - interval '5 hours', v.fim,
       'Rua Sintética 982', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Pessoa Sintética', 'urgencia',
       gen_random_uuid(), pg_temp.id(2), v.fim - interval '3 days', 'encerrada'
  from (values (31, '2027-01-11 12:00:00+00'::timestamptz), (32, '2027-01-11 12:00:01+00'), (33, '2030-03-01 23:00:00+00'), (34, '2030-04-01 23:00:00+00'),
               (35, '2026-03-01 23:00:00+00'), (36, '2027-02-01 12:00:00+00'), (37, '2027-02-01 12:00:00+00')) v (n, fim);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + v), g.id, g.inicio_em, g.fim_em, 'cumprida', pg_temp.id(80 + v), g.publicado_em
  from unnest(array[31, 32, 33, 34, 35, 36, 37]) v join public.vaga g on g.id = pg_temp.id(v);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m)
select pg_temp.id(3000 + v), pg_temp.id(300 + v), 15000, 'verificado', g.inicio_em, 'geolocalizado', 20
  from unnest(array[31, 32, 33, 34, 36, 37]) v join public.vaga g on g.id = pg_temp.id(v);
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, expira_em, criada_em, chave)
values (pg_temp.id(41), pg_temp.id(35), pg_temp.id(112), pg_temp.id(21), pg_temp.id(2), 'expirada', '2026-02-02', '2026-02-01', gen_random_uuid());

create temp table caso (n int, sai boolean, tipo public.tipo_ocorrencia, origem text, autor int, alvo int, posicao int, turno int, criada timestamptz, resolvida timestamptz, motivo text, resultado text, o_que text);
insert into caso values
  -- Suporte pedido pelo app: 12 meses depois da resposta.
  (501, true,  'suporte', 'app', 11, null, null, 3034, '2030-12-01', '2031-01-11 12:00:00+00', 'atraso', 'ok', 'suporte respondido há 12 meses'),
  (502, false, 'suporte', 'app', 11, null, null, 3034, '2030-12-01', '2031-01-11 12:00:01+00', 'atraso', 'ok', 'suporte respondido há 12 meses menos 1 s'),
  (503, false, 'suporte', 'app', 11, null, null, 3034, '2025-02-01', null,                     'atraso', null, 'suporte sem resposta'),
  (504, true,  'suporte', 'app', 11, null, null, 3034, '2026-12-01', '2027-01-11 12:00:00+00', 'outro',  'ok', 'suporte marcado, 5 anos'),
  (505, false, 'suporte', 'app', 11, null, null, 3034, '2026-12-01', '2027-01-11 12:00:01+00', 'outro',  'ok', 'suporte marcado, 5 anos menos 1 s'),
  (506, false, 'suporte', 'app', 11, null, null, 3033, '2030-03-02', '2030-03-05',             'conduta', 'ok', 'suporte do turno denunciado'),
  -- Revisão de despacho: 5 anos da resposta, ou da exclusão da conta.
  (511, true,  'revisao_despacho', null, 11, null, null, null, '2027-01-05', '2027-01-11 12:00:00+00', 'revisao_despacho', 'ok', 'revisão respondida há 5 anos'),
  (512, false, 'revisao_despacho', null, 12, null, null, null, '2027-01-05', '2027-01-11 12:00:01+00', 'revisao_despacho', 'ok', 'revisão respondida há 5 anos menos 1 s'),
  (513, false, 'revisao_despacho', null, 15, null, null, null, '2025-01-05', null,                     'revisao_despacho', null, 'revisão sem resposta'),
  (514, true,  'revisao_despacho', null, 13, null, null, null, '2027-01-05', '2027-01-20',             'revisao_despacho', 'ok', 'revisão de quem excluiu a conta há 5 anos, antes da resposta'),
  (515, false, 'revisao_despacho', null, 14, null, null, null, '2027-01-05', '2027-01-20',             'revisao_despacho', 'ok', 'revisão de quem excluiu a conta há 5 anos menos 1 s'),
  (516, true,  'revisao_despacho', null, 13, null, null, null, '2027-01-06', null,                     'revisao_despacho', null, 'revisão sem resposta de quem excluiu a conta há 5 anos'),
  (517, false, 'revisao_despacho', null, 14, null, null, null, '2027-01-06', null,                     'revisao_despacho', null, 'revisão sem resposta de quem excluiu a conta há 5 anos menos 1 s'),
  -- Suspensão, reativação e contestação: 5 anos do fim da suspensão.
  (521, true,  'suspensao',   null, 1,  16, null, null, '2026-06-01', '2026-06-01',             'Agressão verbal', 'x', 'suspensão que acabou há 5 anos'),
  (522, true,  'suporte',     null, 1,  16, null, null, '2027-01-11 12:00:00+00', '2027-01-11 12:00:00+00', 'Reativação de conta: aceita', 'Conta reativada pela Equipe Frila via procedimento operacional.', 'a reativação dela'),
  (523, true,  'contestacao', null, 16, 16, null, null, '2026-06-02', '2026-06-05',             'Contestação de suspensão', 'ok', 'a contestação dela'),
  (524, false, 'suspensao',   null, 1,  17, null, null, '2026-06-01', '2026-06-01',             'Agressão verbal', 'x', 'suspensão que acabou há 5 anos menos 1 s'),
  (525, false, 'suporte',     null, 1,  17, null, null, '2027-01-11 12:00:01+00', '2027-01-11 12:00:01+00', 'Reativação de conta: aceita', 'Conta reativada pela Equipe Frila via procedimento operacional.', 'a reativação dela'),
  (526, false, 'contestacao', null, 17, 17, null, null, '2026-06-02', '2026-06-05',             'Contestação de suspensão', 'ok', 'a contestação dela'),
  (527, false, 'suspensao',   null, 1,  18, null, null, '2025-06-01', '2025-06-01',             'Agressão verbal', 'x', 'suspensão em vigor'),
  (528, false, 'contestacao', null, 18, 18, null, null, '2025-06-02', '2025-06-05',             'Contestação de suspensão', 'negada', 'a contestação negada dela'),
  (529, true,  'suspensao',   null, 1,  13, null, null, '2026-06-01', '2026-06-01',             'Agressão verbal', 'x', 'suspensão em vigor de quem excluiu a conta há 5 anos'),
  -- Denúncia, cancelamento e decisão sobre conteúdo: 5 anos do registro, ou do fim do turno.
  (531, true,  'denuncia',     null, 12, 2,  null, null, '2027-01-11 12:00:00+00', '2027-01-12', 'outro', 'ok', 'denúncia de 5 anos'),
  (532, false, 'denuncia',     null, 12, 2,  null, null, '2027-01-11 12:00:01+00', '2027-01-12', 'outro', 'ok', 'denúncia de 5 anos menos 1 s'),
  (533, false, 'denuncia',     null, 12, 2,  null, null, '2025-01-11', null,                     'outro', null, 'denúncia aberta'),
  (534, true,  'cancelamento', null, 2,  11, null, null, '2027-01-11 12:00:00+00', null,         'Mudança de planos', null, 'cancelamento de 5 anos'),
  (535, true,  'cancelamento', null, 2,  11, 331,  null, '2027-01-09', null,                     'Mudança de planos', null, 'cancelamento de turno que acabou há 5 anos'),
  (536, false, 'cancelamento', null, 2,  11, 332,  null, '2027-01-09', null,                     'Mudança de planos', null, 'cancelamento de turno que acabou há 5 anos menos 1 s'),
  (541, true,  'suporte', null, 1, 2, null, null, '2027-01-11 12:00:00+00', '2027-01-11 12:00:00+00', 'Moderação Diretriz 1.2: x', 'x', 'conteúdo retirado há 5 anos'),
  (542, false, 'suporte', null, 1, 2, null, null, '2027-01-11 12:00:01+00', '2027-01-11 12:00:01+00', 'Moderação Diretriz 1.2: x', 'x', 'conteúdo retirado há 5 anos menos 1 s'),
  (543, true,  'suporte', null, 1, 2, null, null, '2027-01-10', '2027-01-10', '[removido por exclusão de conta]', 'Texto livre da vaga reexibido pela Equipe Frila após análise.', 'conteúdo devolvido por quem já excluiu a conta'),
  (544, true,  'suporte', null, 1, null, null, null, '2027-01-10', '2027-01-10', 'Encerramento da denúncia x', 'x', 'encerramento de denúncia'),
  (545, true,  'suporte', null, 1, 11, null, 3031, '2027-01-10', '2027-01-10', 'Anulação de falta operacional: x', 'x', 'falta anulada de turno que acabou há 5 anos'),
  (546, false, 'suporte', null, 1, 2, null, null, '2027-01-10', '2027-01-10', 'Moderação Diretriz 1.2: x', 'x', 'conteúdo retirado que a vaga ainda oculta cita'),
  (548, true,  'suporte', 'app', 11, null, null, 3034, '2030-12-01', '2030-12-05', 'outro', 'Falta anulada pela Equipe Frila: x', 'pedido que pediu a anulação da falta, vencido'),
  (547, false, 'suporte', null, 1, 2, null, null, '2025-01-10', '2025-01-10', 'Texto que nenhuma operação grava', 'x', 'registro sem classe'),
  -- O que está ligado a caso aberto ou a ordem.
  (551, false, 'denuncia',     null, 11, 2,  null, 3033, '2030-03-02', null,                     'outro', null, 'denúncia aberta do turno 33'),
  (552, false, 'suporte',      'app', 11, null, null, 3033, '2026-03-02', '2026-03-05',         'conduta', 'ok', 'suporte vencido do turno com denúncia aberta'),
  (553, false, 'suspensao',    null, 1,  19, null, null, '2025-01-01', '2025-01-01',             'Agressão verbal', 'x', 'suspensão vencida de quem tem contestação aberta'),
  (554, false, 'suporte',      null, 1,  19, null, null, '2025-02-01', '2025-02-01',             'Reativação de conta: aceita', 'x', 'a reativação dela'),
  (555, false, 'contestacao',  null, 19, 19, null, null, '2025-01-02', null,                     'Contestação de suspensão', null, 'a contestação aberta'),
  (556, false, 'denuncia',     null, 20, 2,  null, null, '2025-01-02', '2025-01-03',             'outro', 'ok', 'denúncia vencida com ordem de autoridade'),
  (557, false, 'denuncia',     null, 21, 2,  null, null, '2025-01-02', '2025-01-03',             'outro', 'ok', 'denúncia vencida que a guarda da apuração prende'),
  (558, false, 'revisao_despacho', null, 19, null, null, null, '2025-01-01', '2025-01-03',       'revisao_despacho', 'ok', 'revisão vencida, escrita por quem tem contestação aberta'),
  -- Duas suspensões da mesma pessoa: a reativação antiga não encerra a nova, e cada uma acaba na primeira reativação depois dela.
  (561, true,  'suspensao',    null, 1,  23, null, null, '2025-01-01', '2025-01-01',             'Agressão verbal', 'x', 'primeira suspensão, que acabou em 2025'),
  (562, true,  'suporte',      null, 1,  23, null, null, '2025-02-01', '2025-02-01',             'Reativação de conta: x', 'x', 'a reativação dela'),
  (563, false, 'suspensao',    null, 1,  23, null, null, '2025-03-01', '2025-03-01',             'Agressão verbal', 'x', 'segunda suspensão, em vigor'),
  (564, true,  'suspensao',    null, 1,  24, null, null, '2026-06-01', '2026-06-01',             'Agressão verbal', 'x', 'primeira suspensão, que acabou em 07/2026'),
  (565, true,  'suporte',      null, 1,  24, null, null, '2026-07-01', '2026-07-01',             'Reativação de conta: x', 'x', 'a reativação dela'),
  (566, false, 'suspensao',    null, 1,  24, null, null, '2026-08-01', '2026-08-01',             'Agressão verbal', 'x', 'segunda suspensão, que acabou em 08/2027'),
  (567, false, 'suporte',      null, 1,  24, null, null, '2027-08-01', '2027-08-01',             'Reativação de conta: x', 'x', 'a reativação dela'),
  -- Ligadas a um caso aberto só pela posição, e só pela chamada.
  (568, false, 'cancelamento', null, 2,  15, 335,  null, '2026-02-01', null,                     'Mudança de planos', null, 'cancelamento vencido da posição de um caso aberto'),
  (569, false, 'denuncia',     null, 21, 2,  335,  null, '2026-03-02', null,                     'outro', null, 'o caso aberto da posição'),
  (570, false, 'denuncia',     null, 12, 2,  null, null, '2026-02-01', '2026-02-02',             'outro', 'ok', 'denúncia vencida da chamada de um caso aberto'),
  (571, false, 'denuncia',     null, 21, 2,  null, null, '2026-02-03', null,                     'outro', null, 'o caso aberto da chamada');
insert into public.ocorrencia (id, tipo, origem, autor_id, usuario_id, posicao_id, turno_id, chamada_id, criada_em, resolvido_em, motivo, resultado, relato)
select pg_temp.id(n), tipo, origem, pg_temp.id(autor), pg_temp.id(alvo), pg_temp.id(posicao), pg_temp.id(turno), case when n in (570, 571) then pg_temp.id(41) end, criada, resolvida, motivo, resultado,
       case when tipo in ('contestacao', 'revisao_despacho', 'denuncia') then 'Relato sintético ' || n end from caso;
update public.usuario set estado = 'anonimizada', email = null, telefone = null, anonimizado_em = case id when pg_temp.id(13) then '2027-01-11 12:00:00+00'::timestamptz else '2027-01-11 12:00:01+00' end
 where id in (pg_temp.id(13), pg_temp.id(14));
insert into privado.vaga_ocultada (vaga_id, ocorrencia_id, oculta_em) values (pg_temp.id(34), pg_temp.id(546), '2027-01-10');
-- A falta anulada cita o registro da equipe e o pedido que a causou; a verificação de identidade cita a denúncia.
insert into privado.anulacao_falta (posicao_id, operador_id, motivo, ocorrencia_origem_id, ocorrencia_auditoria_id, anulada_em)
values (pg_temp.id(331), pg_temp.id(1), 'Falta anulada em teste', pg_temp.id(548), pg_temp.id(545), '2027-01-10');
insert into privado.verificacao_identidade (usuario_id, nivel, motivo, ocorrencia_id) values (pg_temp.id(12), 2, 'Verificação sintética', pg_temp.id(531));
create temp table reputacao as select p.id, privado.reputacao_profissional(p.id) as r from public.profissional p;

-- ── A. Sem a guarda da apuração, nada sai ──────────────────────────────────────
do $$ begin
  if to_regprocedure('privado.casos_que_prendem(text,uuid)') is not null then
    alter function privado.casos_que_prendem(text, uuid) rename to casos_que_prendem_de_verdade;
    alter function privado.ordens_que_prendem(text, uuid) rename to ordens_que_prendem_de_verdade;
  end if;
end $$;
select is(array(select distinct presa_por from privado.ocorrencias_vencidas()), array['sem_guarda'], 'A1 sem a guarda no banco, tudo o que venceu aparece como preso');
select is(privado.apagar_ocorrencias_vencidas() ->> 'apagadas', '0', 'A2 e a rotina não apaga nada');
create function privado.casos_que_prendem(p_origem text, p_id uuid) returns uuid[] language sql stable as $$ select '{}'::uuid[] $$;
select is(array(select distinct presa_por from privado.ocorrencias_vencidas()), array['sem_guarda'], 'A3 só uma das duas funções também não basta');
create function privado.ordens_que_prendem(p_origem text, p_id uuid) returns uuid[] language sql stable as $$ select null::uuid[] $$;
select is(array(select distinct presa_por from privado.ocorrencias_vencidas()), array['ordem'], 'A4 resposta nula sobre a ordem prende tudo');
create or replace function privado.ordens_que_prendem(p_origem text, p_id uuid) returns uuid[] language sql stable as $$ select '{}'::uuid[] $$;
create or replace function privado.casos_que_prendem(p_origem text, p_id uuid) returns uuid[] language sql stable as $$ select null::uuid[] $$;
select is(array(select distinct presa_por from privado.ocorrencias_vencidas()), array['apuracao'], 'A5 e sobre o caso também');
select is(privado.apagar_ocorrencias_vencidas() ->> 'apagadas', '0', 'A6 nada saiu até aqui');
-- As duas funções da guarda, no que este teste usa: o caso que prende a 557, e a ordem sobre a 556.
create or replace function privado.casos_que_prendem(p_origem text, p_id uuid) returns uuid[] language sql stable as
  $$ select case when p_origem = 'ocorrencia' and p_id::text = current_setting('frila.teste_caso', true) then array[p_id] else '{}' end $$;
create or replace function privado.ordens_que_prendem(p_origem text, p_id uuid) returns uuid[] language sql stable as
  $$ select case when p_origem = 'ocorrencia' and p_id::text = current_setting('frila.teste_ordem', true) then array[p_id] else '{}' end $$;
select set_config('frila.teste_ordem', pg_temp.id(556)::text, true), set_config('frila.teste_caso', pg_temp.id(557)::text, true);

-- ── B. A marca do suporte ──────────────────────────────────────────────────────
select is((select string_agg(classe, ',' order by ocorrencia_id) from privado.ocorrencias_vencidas() where ocorrencia_id in (pg_temp.id(504), pg_temp.id(505))), 'suporte,suporte', 'B1 sem a marca, os dois já teriam vencido');
-- O operador das ações abaixo é da lista da equipe (20261225230000).
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(1)) on conflict do nothing;
select is(privado.operacao_marcar_suporte(pg_temp.id(504), 'pedido_de_dados', pg_temp.id(1)) and privado.operacao_marcar_suporte(pg_temp.id(505), 'denuncia', pg_temp.id(1))
  and privado.operacao_marcar_suporte(pg_temp.id(505), 'denuncia', pg_temp.id(1)), true, 'B2 a equipe marca os dois, e repetir não muda nada');
select is(pg_temp.erro(format('select privado.operacao_marcar_suporte(%L, %L, %L)', pg_temp.id(502), 'outro', pg_temp.id(1))), 'campo_invalido motivo', 'B3 só há dois motivos');
select throws_ok(format('insert into privado.suporte_guarda_longa (ocorrencia_id, motivo) values (%L, %L)', pg_temp.id(502), 'outro'), '23514',
  'new row for relation "suporte_guarda_longa" violates check constraint "suporte_guarda_longa_motivo"', 'B3b suporte_guarda_longa_motivo: a tabela também recusa');
select is(pg_temp.erro(format('select privado.operacao_marcar_suporte(%L, %L, %L)', pg_temp.id(532), 'denuncia', pg_temp.id(1))), 'nao_encontrado ocorrencia_id', 'B4 só vale para suporte pedido pelo app');
select is(pg_temp.erro(format('select privado.operacao_marcar_suporte(%L, %L, %L)', pg_temp.id(502), 'denuncia', pg_temp.id(11))), 'campo_invalido operador_id', 'B5 quem pediu não marca o próprio pedido');

-- ── C. A lista, antes de apagar ────────────────────────────────────────────────
create temp table antes as select id from public.ocorrencia;
create temp table lista as select * from privado.ocorrencias_vencidas();
select is((select string_agg(c.o_que, '; ' order by c.n) from caso c join lista l on l.ocorrencia_id = pg_temp.id(c.n) where (l.presa_por is null or l.presa_por = 'sai_com_a_suspensao') and not c.sai), null, 'C1 nada do que deve ficar está solto na lista');
select is((select string_agg(c.o_que, '; ' order by c.n) from caso c left join lista l on l.ocorrencia_id = pg_temp.id(c.n) and (l.presa_por is null or l.presa_por = 'sai_com_a_suspensao') where c.sai and l.ocorrencia_id is null), null,
  'C2 tudo o que deve sair está na lista');
select is((select string_agg(right(ocorrencia_id::text, 3) || ' ' || presa_por, ', ' order by ocorrencia_id) from lista where presa_por is not null),
  '522 sai_com_a_suspensao, 546 citada, 552 apuracao, 553 apuracao, 554 apuracao, 556 ordem, 557 apuracao, 558 apuracao, 562 sai_com_a_suspensao, 565 sai_com_a_suspensao, 568 apuracao, 570 apuracao', 'C3 e diz o que prende o que venceu e fica');
select is((select string_agg(distinct p.espera, ',' order by p.espera) from caso c cross join lateral privado.prazo_da_ocorrencia(pg_temp.id(c.n)) p where c.n in (503, 513, 533, 555)), 'sem_resposta', 'C4 pedido e denúncia sem resposta não têm data');
select is((select string_agg(distinct p.espera, ',' order by p.espera) from caso c cross join lateral privado.prazo_da_ocorrencia(pg_temp.id(c.n)) p where c.n in (527, 528, 563)), 'suspensao_sem_fim', 'C5 suspensão em vigor também não, nem a contestação dela');

-- ── D. A rotina ────────────────────────────────────────────────────────────────
create temp table r as select privado.apagar_ocorrencias_vencidas() as j;
select is((select string_agg(c.o_que, '; ' order by c.n) from caso c where c.sai and exists (select 1 from public.ocorrencia o where o.id = pg_temp.id(c.n))), null, 'D1 tudo o que devia sair saiu');
select is((select string_agg(c.o_que, '; ' order by c.n) from caso c where not c.sai and not exists (select 1 from public.ocorrencia o where o.id = pg_temp.id(c.n))), null, 'D2 tudo o que devia ficar ficou');
select is((select count(*)::int from antes a where not exists (select 1 from public.ocorrencia o where o.id = a.id) and a.id not in (select pg_temp.id(n) from caso where sai)), 0, 'D3 nenhuma outra linha do banco saiu');
select is((select string_agg(coalesce(a.id, l.ocorrencia_id)::text, ',') from (select x.id from antes x where not exists (select 1 from public.ocorrencia o where o.id = x.id)) a
    full join (select ocorrencia_id from lista where presa_por is null or presa_por = 'sai_com_a_suspensao') l on l.ocorrencia_id = a.id where a.id is null or l.ocorrencia_id is null), null, 'D3b o que saiu é exatamente o que a lista dizia que ia sair');
select is((select (j ->> 'apagadas')::int from r), (select count(*)::int from caso where sai), 'D4 a contagem bate com a tabela');
select is((select j - 'apagadas' - 'sem_prazo' from r), '{"presas": {"ordem": 1, "citada": 1, "apuracao": 7}, "por_classe": {"denuncia": 1, "suporte": 2, "suspensao": 4, "contestacao": 1, "cancelamento": 2, "falta_anulada": 1, "suporte_ligado": 1, "conta_reativada": 3, "revisao_despacho": 3, "conteudo_retirado": 1, "conteudo_devolvido": 1, "denuncia_encerrada": 1}}'::jsonb,
  'D5 por classe, com a que a vaga oculta ainda cita e as presas');
select is((select count(*)::int from public.ocorrencia o cross join lateral privado.prazo_da_ocorrencia(o.id) p where p.espera = 'sem_classe'), (select (j ->> 'sem_prazo')::int from r), 'D6 e conta o que não tem classe, para a equipe ver');
select is((select count(*)::int from privado.auditoria_ciclo a join caso c on a.entidade_id = pg_temp.id(c.n) where a.entidade = 'ocorrencia' and c.sai), 0, 'D7 a trilha do que saiu sai junto');
select is((select count(distinct a.entidade_id)::int from privado.auditoria_ciclo a join caso c on a.entidade_id = pg_temp.id(c.n) where a.entidade = 'ocorrencia' and not c.sai), (select count(*)::int from caso where not sai), 'D8 e a do que ficou, fica');
select is((select count(*)::int from privado.suporte_guarda_longa where ocorrencia_id in (pg_temp.id(504), pg_temp.id(505))), 1, 'D9 a marca do suporte que saiu sai com ele');
select is(privado.apagar_ocorrencias_vencidas() ->> 'apagadas', '0', 'D10 a segunda rodada não apaga nada');
select is(current_setting('privado.retencao', true), 'off', 'D11 a passagem da retenção fica fechada');

select is((select (ocorrencia_origem_id is null and ocorrencia_auditoria_id is null)::text || ' ' || motivo from privado.anulacao_falta where posicao_id = pg_temp.id(331)), 'true Falta anulada em teste', 'D12 a falta anulada solta as duas citações, e a anulação continua gravada');
select is((select falta from public.posicao where id = pg_temp.id(331)), false, 'D13 a falta continua anulada');
select is((select count(*)::int from reputacao a where a.r is distinct from privado.reputacao_profissional(a.id)), 0, 'D14 e a reputação de ninguém muda');
select is((select count(*)::int from privado.verificacao_identidade where usuario_id = pg_temp.id(12) and ocorrencia_id is null), 1, 'D15 a verificação de identidade também solta a dela');

-- ── E. Um segundo depois, e quando o que prendia acaba ─────────────────────────
select set_config('frila.agora', '2032-01-11 12:00:01+00', true);
select is(privado.apagar_ocorrencias_vencidas(1) ->> 'apagadas', '1', 'E1 o limite da rodada vale, e o que fica não ocupa a vez, mesmo sendo mais antigo');
select is((select sum((privado.apagar_ocorrencias_vencidas() ->> 'apagadas')::int)::int from generate_series(1, 2)), 10, 'E2 um segundo depois, saem as que venciam nele');
select is((select string_agg(right(o.id::text, 3), ',' order by o.id) from public.ocorrencia o join caso c on pg_temp.id(c.n) = o.id), '503,506,513,527,528,533,546,547,551,552,553,554,555,556,557,558,563,566,567,568,569,570,571', 'E3 e só elas');
select set_config('frila.teste_ordem', '', true), set_config('frila.teste_caso', '', true);
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'ok' where id in (pg_temp.id(551), pg_temp.id(555), pg_temp.id(569), pg_temp.id(571));
delete from privado.vaga_ocultada where vaga_id = pg_temp.id(34);
select is((select j -> 'por_classe' from (select privado.apagar_ocorrencias_vencidas() as j) x), '{"denuncia": 5, "suporte_ligado": 1, "suspensao": 1, "conta_reativada": 1, "conteudo_retirado": 1, "cancelamento": 1, "revisao_despacho": 1}'::jsonb, 'E4 acabados os casos, a ordem e a citação, sai o que já tinha vencido');
select is((select string_agg(right(o.id::text, 3), ',' order by o.id) from public.ocorrencia o join caso c on pg_temp.id(c.n) = o.id), '503,506,513,527,528,533,547,551,555,563,566,567', 'E5 e fica o que não venceu, não teve resposta ou não tem classe');

-- ── F. Quem exclui a conta ─────────────────────────────────────────────────────
insert into public.ocorrencia (id, tipo, origem, autor_id, usuario_id, criada_em, resolvido_em, motivo, relato) values
  (pg_temp.id(601), 'suporte',          'app', pg_temp.id(22), null,           '2031-12-01', '2031-12-02', 'outro', null),
  (pg_temp.id(602), 'revisao_despacho', null,  pg_temp.id(22), null,           '2031-12-01', '2031-12-02', 'revisao_despacho', 'Relato sintético 602'),
  (pg_temp.id(603), 'contestacao',      null,  pg_temp.id(22), pg_temp.id(22), '2031-12-03', '2031-12-04', 'Contestação de suspensão', 'Relato sintético 603'),
  (pg_temp.id(604), 'suspensao',        null,  pg_temp.id(1),  pg_temp.id(22), '2031-12-02', '2031-12-02', 'Agressão verbal', null);
update public.usuario set estado = 'anonimizada', email = null, telefone = null, anonimizado_em = privado.agora() - interval '15 days' where id = pg_temp.id(22);
select is((select privado.executar_retencao_diaria() -> 'falhas'), '[]'::jsonb, 'F1 a rotina diária inteira roda sem falha');
select is((select string_agg(motivo || '|' || coalesce(relato, '-'), ', ' order by id) from public.ocorrencia where id in (pg_temp.id(601), pg_temp.id(602), pg_temp.id(603))),
  '[removido por exclusão de conta]|-, [removido por exclusão de conta]|-, [removido por exclusão de conta]|-', 'F2 quinze dias depois, sai o texto que a pessoa escreveu nos três pedidos');
select is((select motivo from public.ocorrencia where id = pg_temp.id(604)), 'Agressão verbal', 'F3 o motivo da suspensão, escrito pela equipe, fica');
select is((select p.vence_em from privado.prazo_da_ocorrencia(pg_temp.id(604)) p), (select anonimizado_em + interval '5 years' from public.usuario where id = pg_temp.id(22)), 'F4 e vence 5 anos depois da exclusão');

-- ── H. O turno e a chamada saem antes da ocorrência ────────────────────────────
-- 36 e 37 acabaram em 01/02/2027. A rotina de 04/02/2032 apaga os dois turnos.
insert into public.ocorrencia (id, tipo, origem, autor_id, usuario_id, turno_id, posicao_id, chamada_id, criada_em, resolvido_em, motivo) values
  (pg_temp.id(581), 'suporte',      'app', pg_temp.id(11), null,           pg_temp.id(3036), null, null, '2027-02-02', '2027-06-15 12:00:00+00', 'conduta'),
  (pg_temp.id(582), 'denuncia',     null,  pg_temp.id(12), pg_temp.id(2),  pg_temp.id(3036), null, null, '2027-02-02', '2027-02-05', 'outro'),
  (pg_temp.id(583), 'cancelamento', null,  pg_temp.id(2),  pg_temp.id(11), null, pg_temp.id(337), null, '2027-01-31', null, 'Mudança de planos'),
  (pg_temp.id(584), 'denuncia',     null,  pg_temp.id(12), pg_temp.id(2),  pg_temp.id(3037), null, null, '2027-02-03', null, 'outro');
select set_config('frila.agora', '2032-02-04 12:00:00+00', true);
create temp table h as select privado.executar_retencao_diaria() as j;
select is((select (j -> 'falhas')::text || (j -> 'ligacoes_das_ocorrencias' ->> 'suportes') from h), '[]1', 'H1 a rotina grava o suporte do turno denunciado');
select is((select count(*)::int from public.turno where id in (pg_temp.id(3036), pg_temp.id(3037))) + (select count(*)::int from public.ocorrencia where id in (pg_temp.id(581), pg_temp.id(583), pg_temp.id(584)) and (turno_id is not null or posicao_id is not null)), 0, 'H2 e, na mesma rodada, os dois turnos saem e a ligação por eles some');
select is((select string_agg(right(id::text, 3), ',' order by id) from public.ocorrencia where id in (pg_temp.id(581), pg_temp.id(582), pg_temp.id(583), pg_temp.id(584))), '581,583,584', 'H3 sai só a denúncia encerrada que venceu');
select is((select classe || ' ' || to_char(vence_em at time zone 'UTC', 'YYYY-MM-DD') from privado.prazo_da_ocorrencia(pg_temp.id(581))), 'suporte_ligado 2032-06-15', 'H4 o suporte continua com 5 anos, contados da resposta');
select is((select presa_por from privado.ocorrencias_vencidas(pg_temp.id(583))), 'apuracao', 'H5 o cancelamento continua preso ao caso aberto');
select is((select marcada_por from privado.suporte_guarda_longa where ocorrencia_id = pg_temp.id(581)), null, 'H6 quem marcou foi o servidor');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'ok' where id = pg_temp.id(584);
select is(privado.apagar_ocorrencias_vencidas() -> 'por_classe', '{"denuncia": 1, "cancelamento": 1}'::jsonb, 'H7 encerrado o caso, saem os dois');
select set_config('frila.agora', '2032-06-15 11:59:59+00', true);
select is(privado.apagar_ocorrencias_vencidas() -> 'por_classe' -> 'suporte_ligado', null, 'H8 um segundo antes dos 5 anos, o suporte fica');
select set_config('frila.agora', '2032-06-15 12:00:00+00', true);
select is(privado.apagar_ocorrencias_vencidas() -> 'por_classe' -> 'suporte_ligado', '1'::jsonb, 'H9 e sai nos 5 anos');
-- A chamada não aceita sai aos 90 dias, e a ligação por ela fica.
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, expira_em, criada_em, chave)
select pg_temp.id(42), pg_temp.id(35), pg_temp.id(112), pg_temp.id(21), pg_temp.id(2), 'expirada', privado.agora() - interval '1 day', privado.agora() - interval '2 days', gen_random_uuid();
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, chamada_id, criada_em, resolvido_em, motivo) values
  (pg_temp.id(585), 'denuncia', pg_temp.id(12), pg_temp.id(2), pg_temp.id(42), privado.agora(), privado.agora(), 'outro'), (pg_temp.id(586), 'denuncia', pg_temp.id(21), pg_temp.id(2), pg_temp.id(42), privado.agora(), null, 'outro');
select isnt(privado.executar_retencao_diaria(), null, 'H10 a rotina roda com a chamada ainda no banco');
delete from public.chamada where id = pg_temp.id(42);
select set_config('frila.agora', '2037-06-16 12:00:00+00', true);
select is((select presa_por from privado.ocorrencias_vencidas(pg_temp.id(585))), 'apuracao', 'H11 sem a chamada, a denúncia vencida continua presa ao caso aberto');

-- ── J. O dia da decisão sobre a foto ───────────────────────────────────────────
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(n), pg_temp.id(23), 'profissional', 'foto_perfil', 'sintetico/982-' || n || '.jpg', 'image/jpeg', 1000, 'recusada' from unnest(array[701, 702]) n;
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, criada_em, motivo) values (pg_temp.id(703), 'denuncia', pg_temp.id(12), pg_temp.id(23), pg_temp.id(702), '2032-06-01', 'outro');
insert into privado.decisao_da_foto (midia_id, situacao, em) values (pg_temp.id(701), 'retirado', '2032-06-16 12:00:00+00'), (pg_temp.id(701), 'voltou', '2032-06-16 12:00:01+00'), (pg_temp.id(702), 'retirado', '2032-06-01');
select is(privado.apagar_decisoes_da_foto_vencidas(), 1, 'J1 sai uma');
select is((select string_agg(right(midia_id::text, 3) || ' ' || situacao, ', ' order by id) from privado.decisao_da_foto), '701 voltou, 702 retirado', 'J2 a de 5 anos; ficam a de 5 anos menos 1 s e a da foto com denúncia aberta');

-- ── G. Quem pode ───────────────────────────────────────────────────────────────
select ok((select privado.executar_retencao_diaria()) ? 'ocorrencias_vencidas', 'G1 o passo está na rotina diária');
select hasnt_function('privado', 'anonimizar_ocorrencias_antigas', 'G2 e o antigo, que deixava a linha para sempre, saiu');
select is((select count(*)::int from pg_proc p where p.pronamespace = 'privado'::regnamespace
  and p.proname in ('lugares_da_ocorrencia', 'guardar_ligacoes_da_ocorrencia', 'ligacao_se_solta', 'ligacoes_das_ocorrencias', 'guardar_ligacoes_das_ocorrencias', 'ocorrencia_citada', 'por_que_fica', 'apagar_decisoes_da_foto_vencidas', 'encerrar_suporte_de_conta_excluida', 'suporte_de_conta_excluida', 'anotar_saida_do_texto', 'operacao_marcar_suporte', 'fim_da_suspensao', 'prazo_da_ocorrencia', 'o_que_prende_a_ocorrencia', 'ocorrencias_vencidas', 'apagar_ocorrencias_vencidas')
  and p.prosecdef and p.proconfig @> array['search_path=""'] and not has_function_privilege('anon', p.oid, 'execute') and not has_function_privilege('authenticated', p.oid, 'execute')), 17, 'G3 ninguém do app executa nenhuma das dezessete');
select ok(not has_table_privilege('service_role', 'privado.suporte_guarda_longa', 'select') and not has_table_privilege('service_role', 'privado.ocorrencia_ligada', 'select') and not has_table_privilege('service_role', 'privado.ocorrencia_lugar', 'select') and (select relrowsecurity from pg_class where oid = 'privado.suporte_guarda_longa'::regclass), 'G4 nem lê a marca do suporte');

-- O piso de 12 meses segura a rotina mesmo que a conta dos prazos quebre: aqui, tudo venceria em 2000.
create or replace function privado.prazo_da_ocorrencia(p_ocorrencia uuid) returns table (classe text, vence_em timestamptz, espera text)
language sql stable as $$ select 'quebrada', '2000-01-01'::timestamptz, null::text $$;
insert into public.ocorrencia (tipo, autor_id, motivo, criada_em) values ('denuncia', pg_temp.id(12), 'outro', privado.agora() - interval '1 month');
select ok((select count(*) from privado.ocorrencias_vencidas()) > 0 and not exists (select 1 from privado.ocorrencias_vencidas() v where v.criada_em > privado.agora() - interval '12 months'),
  'G5 nada com menos de 12 meses entra na lista, aconteça o que acontecer');

select * from finish();
rollback;
