-- 1023_alerta_que_toca.sql
--
-- O alerta que toca no Slack enquanto houver caso urgente sem dono (20261225378000, 20261225378500). O banco pede o envio à
-- função tocar-alerta. Nada sai daqui: o pedido fica na fila do pg_net e a transação é desfeita. 1: dona da casa 30. 2: profissional que denuncia. 3 e 4: operação da equipe.
--   201: imagem íntima sem peça. 202: violência contra a mulher com a peça no ar. 203: assédio, caso separado.
--   204: assédio comum (não toca). 205: imagem íntima já decidida (não toca).
--   206: imagem íntima separada e já comunicada (não toca: só se espera a validação de fora).
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1023';
select plan(35);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10230000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
-- O protocolo curto é o começo do id: cada caso ganha um começo só dele.
create function pg_temp.oc(n int) returns uuid language sql immutable as
  $$ select (lpad(n::text, 8, 'a') || '-1023-4000-8000-000000000000')::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-11 12:00:00');

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n = 2 then 'profissional' else 'contratante' end)::public.perfil_conta, 'Conta sintética 1023',
       'c1023-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[1, 2, 3, 4]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(30), 'Casa Sintética 1023', '99999999999900', 'food_service', 'Rua Sintética 1023', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(30), 'administrador');

insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, criada_em, resolvido_em, resultado)
select pg_temp.oc(n), 'denuncia', pg_temp.id(2), pg_temp.id(30), m, 'Relato que não pode sair ' || n, privado.agora(), r, t
  from (values (201, 'conteudo_intimo', null::timestamptz, null::text), (202, 'violencia_mulher', null, null),
               (203, 'assedio', null, null), (204, 'assedio', null, null),
               (205, 'conteudo_intimo', privado.agora(), 'Caso sintético decidido'), (206, 'conteudo_intimo', null, null)) v (n, m, r, t);
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, separada_em)
values (pg_temp.oc(201), 'nenhum', null), (pg_temp.oc(202), 'nome', null), (pg_temp.oc(203), 'nenhum', privado.agora()),
       (pg_temp.oc(204), 'nenhum', null), (pg_temp.oc(205), 'nenhum', null), (pg_temp.oc(206), 'nenhum', privado.agora());
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal)
values (pg_temp.oc(206), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética de teste', '2027-02-11', 'Canal sintético');

create function pg_temp.lista() returns text language sql as $$
  select string_agg(left(c.ocorrencia_id::text, 8) || ' ' || c.tipo, ' | ' order by c.ocorrencia_id) from privado.toque_casos() c
   where c.ocorrencia_id in (pg_temp.oc(201), pg_temp.oc(202), pg_temp.oc(203), pg_temp.oc(204), pg_temp.oc(205), pg_temp.oc(206))
$$;
-- Só os casos deste arquivo entram na conta: o que houver de outro fica assumido por muito tempo.
insert into privado.toque_posse (ocorrencia_id, com, assumido_em)
select c.ocorrencia_id, pg_temp.id(3), '2030-01-01' from privado.toque_casos() c where c.ocorrencia_id::text not like '%-1023-%';

-- Endereço que não existe: nada sai, a transação é desfeita antes de o pg_net ler a fila.
create function pg_temp.pedidos() returns bigint language sql as $$ select count(*) from net.http_request_queue where url = 'http://funcao.invalid/tocar-alerta' $$;
create function pg_temp.corpo() returns jsonb language sql as $$
  select convert_from(body, 'UTF8')::jsonb from net.http_request_queue where url = 'http://funcao.invalid/tocar-alerta' order by id desc limit 1
$$;
create function pg_temp.protocolos() returns text language sql as $$
  select string_agg(c ->> 'protocolo', ' ' order by c ->> 'protocolo') from jsonb_array_elements(pg_temp.corpo() -> 'casos') c
$$;
create function pg_temp.cala(n int) returns timestamptz language sql as $$ select cala_ate from privado.toque_casos() where ocorrencia_id = pg_temp.oc(n) $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return 'feito';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;

select is(pg_temp.lista(), 'aaaaa201 imagem íntima | aaaaa202 violência contra a mulher | aaaaa203 caso separado',
  'A1 entram o urgente sem decisão e o separado; o comum, o decidido e o já comunicado ficam de fora');

-- ── Sem destino, sem endereço ou sem segredo, não toca ───────────────────────
delete from vault.secrets where name in ('toque_function_url', 'edge_function_url', 'agendador_secret');
select is(privado.tocar(), 0, 'B1 sem canal e sem destino, não toca');
select is((select resultado from privado.toque), 'bloqueado', 'B2 e registra bloqueado');
select is(pg_temp.pedidos(), 0::bigint, 'B3 nada vai para a fila de envio');
update privado.toque set canal = 'C0000000001';
insert into privado.toque_destino (membro) values ('U0000000001'), ('U0000000002');
select pg_temp.agora('2027-02-11 12:10:00');
select is(privado.tocar(), 0, 'B4 com canal e destino e sem endereço da função, não toca');
select vault.create_secret('http://funcao.invalid/despachar', 'edge_function_url');
set local frila.agendador_secret = '';
update privado.toque set tocado_em = null;
select pg_temp.agora('2027-02-11 12:15:00');
select is(privado.tocar(), 0, 'B5 com endereço e sem o segredo do agendador, não toca');
select is(pg_temp.pedidos(), 0::bigint, 'B6 nada vai para a fila de envio');
set local frila.agendador_secret = 'segredo-de-teste-1023';

-- ── Toca ─────────────────────────────────────────────────────────────────────
update privado.toque set tocado_em = null;
select pg_temp.agora('2027-02-11 12:20:00');
select is(privado.tocar(), 1, 'C1 com tudo, toca: chama a função');
select is((select headers ->> 'x-agendador-secret' from net.http_request_queue where url = 'http://funcao.invalid/tocar-alerta'),
  'segredo-de-teste-1023', 'C2 com o segredo do agendador, no endereço derivado do despacho');
select ok(pg_temp.corpo() ->> 'quantos' = '3' and pg_temp.protocolos() = 'aaaaa201 aaaaa202 aaaaa203', 'C3 manda quantos e um item por caso');
select ok((select bool_and((select string_agg(k, ',' order by k) from jsonb_object_keys(c) k) = 'prazo,protocolo'
                           and c ->> 'prazo' ~ '^[0-9]{2}/[0-9]{2} [0-9]{2}:[0-9]{2}$')
             from jsonb_array_elements(pg_temp.corpo() -> 'casos') c)
          and (select string_agg(k, ',' order by k) from jsonb_object_keys(pg_temp.corpo()) k) = 'casos,quantos',
  'C4 só quantos, prazo e protocolo: nada de tipo, relato, nome, canal ou chave');
select is(privado.tocar(), 0, 'C5 na mesma hora, não repete');
select pg_temp.agora('2027-02-11 12:28:00');
select is(privado.tocar(), 0, 'C6 com 8 minutos, ainda não');
select pg_temp.agora('2027-02-11 12:30:00');
select is(privado.tocar(), 1, 'C7 com 10 minutos, repete');

-- ── Assumi ───────────────────────────────────────────────────────────────────
select is(pg_temp.tenta($$ select privado.operacao_assumir_toque('aaaaa201', '10230000-0000-4000-8000-000000000004') $$),
  'sem_permissao operador_id', 'D1 quem não é da equipe não assume');
select is(pg_temp.tenta($$ select privado.operacao_assumir_toque('ffffffff', '10230000-0000-4000-8000-000000000003') $$),
  'campo_invalido protocolo', 'D2 protocolo que não existe');
select is(pg_temp.tenta($$ select privado.operacao_assumir_toque('%', '10230000-0000-4000-8000-000000000003') $$),
  'campo_invalido protocolo', 'D3 curinga não passa por protocolo');
select privado.operacao_assumir_toque('aaaaa201', pg_temp.id(3));
select privado.operacao_assumir_toque('aaaaa202', pg_temp.id(3));
select is(pg_temp.cala(202), '2027-02-11 13:00:00+00'::timestamptz, 'D4 com a peça no ar, assumir cala 30 minutos');
select is(pg_temp.cala(201), (select privado.equipe_volta('2027-02-11 12:30:00+00', privado.denuncia_decidir_ate(pg_temp.oc(201)))),
  'D5 fora do ar, a posse vence pela mesma conta da área da equipe');
insert into privado.equipe_caso (ocorrencia_id, com, assumido_em, parado_desde)
values (pg_temp.oc(203), pg_temp.id(3), privado.agora(), privado.agora());
select ok(pg_temp.cala(203) > privado.agora(), 'D6 a posse dada na tela da área também cala');
select pg_temp.agora('2027-02-11 12:45:00');
select is(privado.tocar(), 0, 'D7 todos assumidos: silêncio');
select pg_temp.agora('2027-02-11 13:01:00');
select is(privado.tocar(), 1, 'D8 passados os 30 minutos, a peça no ar volta a tocar');
select ok(pg_temp.protocolos() ~ 'aaaaa202' and pg_temp.protocolos() !~ 'aaaaa201', 'D9 e só ela');

-- ── Decidido sai; envio que falha vira e-mail ─────────────────────────
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Caso sintético decidido' where id = pg_temp.oc(202);
select is(pg_temp.lista(), 'aaaaa201 imagem íntima | aaaaa203 caso separado', 'E1 decidido, sai da lista');
create function pg_temp.responde(status int, em text) returns void language plpgsql as $$
begin
  delete from privado.toque_posse where ocorrencia_id = pg_temp.oc(201);
  perform pg_temp.agora(em);
  perform privado.tocar();
  insert into net._http_response (id, status_code, content) select pedido, status, '{"resultado": "enviado"}' from privado.toque;
end $$;
-- O começo do arquivo, sem canal, já mandou o seu.
delete from privado.alerta_emitido where codigo = 'toque_falhou';
-- O último toque teve resposta boa: sem ela, contaria como falha.
insert into net._http_response (id, status_code, content) select pedido, 200, '{"resultado": "enviado"}' from privado.toque where pedido is not null;
select pg_temp.responde(500, '2027-02-11 13:20:00');
select pg_temp.responde(500, '2027-02-11 13:30:00');
select pg_temp.responde(500, '2027-02-11 13:40:00');
select is((select count(*)::int from privado.alerta_emitido where codigo = 'toque_falhou'), 0, 'E2 duas falhas vistas: ainda não');
select pg_temp.responde(200, '2027-02-11 13:50:00');
select is((select count(*)::int from privado.alerta_emitido where codigo = 'toque_falhou'), 1, 'E3 a terceira falha seguida vai por e-mail');
select pg_temp.agora('2027-02-11 14:00:00');
select privado.tocar();
select is((select falhas::int from privado.toque), 0, 'E4 uma resposta boa zera a conta');

-- ── Caso separado: toca enquanto há o que fazer ──────────────────────────────
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.oc(203), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética de teste');
select is(pg_temp.lista(), 'aaaaa201 imagem íntima | aaaaa203 caso separado', 'E5 marcado e ainda não comunicado, segue na lista');
update privado.guarda_menor set comunicado_em = '2027-02-11', canal = 'Canal sintético' where ocorrencia_id = pg_temp.oc(203);
select is(pg_temp.lista(), 'aaaaa201 imagem íntima', 'E6 comunicado, sai da lista');
-- Como a limpeza faz: só ela troca o motivo, com o sinal ligado.
set local privado.retencao = 'on';
update public.ocorrencia set motivo = '[removido por exclusão de conta]' where id = pg_temp.oc(201);
reset privado.retencao;
select is(pg_temp.lista(), 'aaaaa201 imagem íntima', 'E7 quem denunciou excluiu a conta: o urgente sem decisão segue na lista');

-- ── O vigia e as permissões ──────────────────────────────────────────────────
select ok(pg_get_functiondef('privado.verificar_saude()'::regprocedure) ~ 'perform privado\.tocar\(\)', 'F1 o vigia chama o toque, sem agendamento novo');
select ok(not exists (select 1 from unnest(array['anon', 'authenticated']) r,
    unnest(array['privado.toque_casos()', 'privado.tocar()', 'privado.operacao_assumir_toque(text,uuid)']) f
    where has_function_privilege(r, f, 'execute'))
  and not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r,
    unnest(array['privado.toque', 'privado.toque_destino', 'privado.toque_posse']) t where has_table_privilege(r, t, 'select, insert, update, delete')),
  'F2 ninguém de fora chama nem lê');

-- ── O que as tabelas recusam ─────────────────────────────────────────────────
select throws_ok($$ insert into privado.toque_destino (membro) values ('fulano') $$, '23514', null,
  'G1 só entra ID de membro do Slack: nome ou canal não');
select throws_ok($$ update privado.toque set resultado = 'talvez' $$, '23514', null, 'G2 o resultado é enviado ou bloqueado');
select throws_ok($$ insert into privado.toque (unico) values (false) $$, '23514', null, 'G3 o registro do toque é um só');

select * from finish();
rollback;
