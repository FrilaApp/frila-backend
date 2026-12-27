-- 1025_alerta_que_toca_ajustes.sql
--
-- Quando o toque fala, quando cala e por onde sai (20261225378500). Nada sai daqui: a transação é desfeita.
-- 1: dona da casa 30. 2: profissional que denuncia. 3: operação da equipe.
--   301: imagem íntima separada, já comunicada, com o conteúdo no ar (nome). 302: a mesma, com o conteúdo fora do ar.
--   303: "sem indício" encerrada, com a decisão do aviso em aberto. 304: imagem íntima sem peça, para o prazo e o e-mail.
--   305: motivo "outro", que vence em dias, e não em horas. 306: violência contra a mulher, para comparar as linhas.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1025';
select plan(26);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10250000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.oc(n int) returns uuid language sql immutable as
  $$ select (lpad(n::text, 8, 'b') || '-1025-4000-8000-000000000000')::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-11 12:00:00');

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n = 2 then 'profissional' else 'contratante' end)::public.perfil_conta, 'Conta sintética 1025',
       'c1025-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[1, 2, 3]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(30), 'Casa Sintética 1025', '99999999999901', 'food_service', 'Rua Sintética 1025', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(30), 'administrador');

insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, criada_em, resolvido_em, resultado)
select pg_temp.oc(n), 'denuncia', pg_temp.id(2), pg_temp.id(30), m, 'Relato sintético ' || n, privado.agora(), r, t
  from (values (301, 'conteudo_intimo', null::timestamptz, null::text), (302, 'conteudo_intimo', null, null),
               (303, 'assedio', privado.agora(), 'Caso sintético sem indício'), (304, 'conteudo_intimo', null, null),
               (305, 'outro', null, null), (306, 'violencia_mulher', null, null)) v (n, m, r, t);
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, separada_em)
values (pg_temp.oc(301), 'nome', privado.agora()), (pg_temp.oc(302), 'nenhum', privado.agora()),
       (pg_temp.oc(303), 'nenhum', privado.agora()), (pg_temp.oc(304), 'nome', null), (pg_temp.oc(305), 'nenhum', null), (pg_temp.oc(306), 'nome', null);
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal)
values (pg_temp.oc(301), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética de teste', '2027-02-11', 'Canal sintético'),
       (pg_temp.oc(302), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética de teste', '2027-02-11', 'Canal sintético'),
       (pg_temp.oc(303), 'sem_indicio', pg_temp.id(3), privado.agora(), 'Marca sintética de teste', null, null);

create function pg_temp.na_lista(n int) returns boolean language sql as
  $$ select exists (select 1 from privado.toque_casos() where ocorrencia_id = pg_temp.oc(n)) $$;

select ok(pg_temp.na_lista(301), 'A1 comunicado com o conteúdo no ar continua tocando');
select ok(not pg_temp.na_lista(302), 'A2 comunicado com o conteúdo fora do ar cala');

select ok(pg_temp.na_lista(303), 'B1 "sem indício" encerrada toca enquanto a decisão do aviso está em aberto');
select is((select c.tipo || ' ' || to_char(c.decidir_ate at time zone 'UTC', 'DD/MM HH24:MI') from privado.toque_casos() c
            where c.ocorrencia_id = pg_temp.oc(303)), 'caso separado 12/02 12:00', 'B2 com o prazo de 24 horas a contar da marca');
select is((select privado.operacao_assumir_toque('bbbbb303', pg_temp.id(3)) ->> 'protocolo'), 'bbbbb303', 'B3 e pode ser assumida');
update privado.guarda_menor set aviso_decisao = 'nao_comunicar', aviso_decidido_em = privado.agora(), aviso_decidido_por = pg_temp.id(3)
 where ocorrencia_id = pg_temp.oc(303);
select ok(not pg_temp.na_lista(303), 'B4 registrada a decisão, para de tocar');

-- ── Pedido sem resposta ──────────────────────────────────────────────────────
delete from privado.toque_posse;
insert into privado.toque_destino (membro) values ('U0000000001');
delete from vault.secrets where name = 'slack_toque_token';
-- Chave de mentira: nada sai, a transação é desfeita antes de o pg_net ler a fila.
select vault.create_secret('chave-sintetica-1025', 'slack_toque_token');
update privado.toque set tocado_em = null, resultado = null, pedido = null, falhas = 0, canal = null;
select is(privado.tocar(), 0, 'H1 sem canal, não toca');
select is((select resultado from privado.toque), 'bloqueado', 'H2 e registra bloqueado');
update privado.toque set tocado_em = null, resultado = null, canal = 'C0000000001';
select is(privado.tocar(), 1, 'C1 toca');
select pg_temp.agora('2027-02-11 12:05:00');
select privado.tocar();
select is((select falhas::int from privado.toque), 0, 'C2 sem resposta aos 5 minutos, ainda espera');
select pg_temp.agora('2027-02-11 12:10:00');
select privado.tocar();
select is((select falhas::int from privado.toque), 1, 'C3 sem resposta até o toque seguinte, conta como falha');

-- ── chat.postMessage ─────────────────────────────────────────────────────────
create function pg_temp.pedido() returns table (url text, canal text, chave text, texto text) language sql as $$
  select q.url, convert_from(q.body, 'UTF8')::jsonb ->> 'channel', q.headers ->> 'Authorization',
         convert_from(q.body, 'UTF8')::jsonb ->> 'text'
    from net.http_request_queue q join privado.toque t on t.pedido = q.id
$$;
select is((select url || ' ' || canal || ' ' || chave from pg_temp.pedido()),
  'https://slack.com/api/chat.postMessage C0000000001 Bearer chave-sintetica-1025', 'H3 endereço fixo, canal da configuração e a chave no cabeçalho');
-- Uma linha por caso, e nada nela diz o tipo: fora o prazo e o protocolo, todas são a mesma.
select is((select string_agg(distinct c.tipo, ', ' order by c.tipo) from privado.toque_casos() c
            where c.ocorrencia_id::text like '%-1025-%'), 'caso separado, imagem íntima, violência contra a mulher',
  'H9 há casos dos três tipos na lista');
select is((select string_agg(distinct regexp_replace(regexp_replace(l, '[0-9]{2}/[0-9]{2} [0-9]{2}:[0-9]{2}', 'PRAZO'), 'protocolo [0-9a-f]{8}$', 'protocolo P'), ' | ')
             from pg_temp.pedido() p, lateral regexp_split_to_table(p.texto, E'\n') with ordinality x (l, n) where x.n > 2),
  'caso urgente · decidir até PRAZO · protocolo P', 'H10 e a linha é a mesma para todos, fora prazo e protocolo');
select ok((select texto !~ 'chave-sintetica' from pg_temp.pedido()) and (select row_to_json(t)::text !~ 'chave-sintetica' from privado.toque t),
  'H4 a chave não vai no texto nem fica no registro do toque');
create function pg_temp.responde(corpo text, em text) returns int language plpgsql as $$
declare v_falhas int;
begin
  insert into net._http_response (id, status_code, content) select pedido, 200, corpo from privado.toque;
  perform pg_temp.agora(em);
  perform privado.tocar();
  select falhas into v_falhas from privado.toque;
  return v_falhas;
end $$;
select is(pg_temp.responde('{"ok": true}', '2027-02-11 12:20:00'), 0, 'H5 "ok": true é envio');
select is(pg_temp.responde('{"ok": false, "error": "not_in_channel"}', '2027-02-11 12:30:00'), 1, 'H6 200 com "ok": false é falha');
select is(pg_temp.responde('<html>erro</html>', '2027-02-11 12:40:00'), 2, 'H7 200 com corpo que não é JSON é falha');
select throws_ok($$ update privado.toque set canal = '#geral' $$, '23514', null, 'H8 só entra ID de canal');

-- ── O lugar do toque no vigia ────────────────────────────────────────────────
select ok((select strpos(d, 'perform privado.tocar()') > greatest(strpos(d, 'vigiar_guarda_menor'), strpos(d, 'conferencia_da_guarda_atrasada'))
             from pg_get_functiondef('privado.verificar_saude()'::regprocedure) d), 'D1 o toque é o último passo do vigia');
select ok((select 'lock_timeout=2s' = any (p.proconfig) and p.prosrc ~ 'skip locked' from pg_proc p where p.oid = 'privado.tocar()'::regprocedure),
  'D2 e não espera trava de outra rodada');

-- ── O motivo do caso, depois que quem denunciou excluiu a conta ──────────────
create temp table antes as select privado.denuncia_decidir_ate(pg_temp.oc(304)) as ate;
set local privado.retencao = 'on';
update public.ocorrencia set motivo = '[removido por exclusão de conta]', relato = null where autor_id = pg_temp.id(2);
reset privado.retencao;
select is(privado.denuncia_decidir_ate(pg_temp.oc(304)), (select ate from antes), 'E1 o prazo de decisão não muda');
delete from privado.alerta_emitido where codigo = 'denuncia_urgente_aberta';
-- Só o caso 304 pode acender o alerta por e-mail.
update privado.denuncia_detalhe set conteudo = 'nenhum' where ocorrencia_id = pg_temp.oc(301);
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'denuncia_urgente_aberta'), 1,
  'E2 e o alerta por e-mail de urgente aberta continua');
select is((select c.tipo from privado.toque_casos() c where c.ocorrencia_id = pg_temp.oc(304)), 'imagem íntima',
  'E3 e o toque também');
select is((select prazo_lei from privado.equipe_dados_do_caso(pg_temp.oc(304))), 2, 'E4 a tela da equipe mantém as horas do prazo');
select ok((select so_dia from privado.equipe_dados_do_caso(pg_temp.oc(305))), 'E5 e o motivo "outro" continua vencendo em dias');

select * from finish();
rollback;
