-- 1026_ponto_do_endereco_denunciado.sql
--
-- O ponto no mapa da vaga denunciada (20261225377000): só o centro da região enquanto não há decisão, para todos quando o
-- problema está no endereço, e de volta ao normal nos outros casos. Ids `10260000`, só dados sintéticos.
begin;
-- O relógio de teste (frila.agora) só vale com o ambiente marcado como de teste.
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1026';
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
select plan(11);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10260000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1026.invalid', now(), now(), false, false
  from unnest(array[1, 3, 11]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1026.invalid', '+55619990026' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 11]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.8822 -15.7852)');
-- Casa com CNPJ (documento de 14): o ponto exato é o que se mostra normalmente.
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1026', '99999999999900', 'food_service', 'Rua Sintética 1026', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
values (pg_temp.id(31), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
  'Rua Sintética 1026, casa 7', 'POINT(-47.9000 -15.8000)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe Sintético', 'Texto sintético',
  'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00');

-- 'exato' ou 'centro', no ponto da vaga e no que quem não confirmou vê.
create function pg_temp.ponto() returns text language sql as $$
  select case when extensions.st_equals(v.ponto::extensions.geometry, 'SRID=4326;POINT(-47.9000 -15.8000)'::extensions.geometry) then 'exato' else 'centro' end
      || '/' || case when v.mostra_endereco and extensions.st_equals(v.ponto_publico::extensions.geometry, v.ponto::extensions.geometry) then 'aberto' else 'centro' end
    from public.vaga v where v.id = pg_temp.id(31)
$$;
select is(pg_temp.ponto(), 'exato/aberto', 'A0: partida: a casa com CNPJ mostra o ponto da vaga');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(11), 'role', 'authenticated')::text, true);
create temp table d as select public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => pg_temp.id(21), motivo => 'violencia_mulher',
  relato => 'Relato sintético do caso de teste', chave => gen_random_uuid(), conteudo => 'texto_vaga', vaga_id => pg_temp.id(31), parece_menor => 'nao') as r;
select set_config('request.jwt.claims', '{}', true);
select is(pg_temp.ponto(), 'exato/centro', 'A1: sem decisão, quem não confirmou vê só o centro; o ponto da vaga fica');

create function pg_temp.decide(decisao text, no_endereco text) returns void language sql as $$
  select set_config('frila.problema_no_endereco', no_endereco, true);
  select privado.aplicar_decisao((select (r ->> 'ocorrencia_id')::uuid from d), decisao, case when decisao = 'retirar' then 'O texto não segue as regras' else 'O texto está dentro das regras' end, pg_temp.id(3), '{}', false,
                                 case when decisao = 'retirar' then 'ofensa' end);
$$;
savepoint decidir;
select pg_temp.decide('retirar', 'nao');
select is(pg_temp.ponto(), 'exato/aberto', 'B1: retirado sem problema no endereço, volta ao normal');
rollback to savepoint decidir;
select pg_temp.decide('manter', 'nao');
select is(pg_temp.ponto(), 'exato/aberto', 'B2: mantido, volta ao normal');
rollback to savepoint decidir;
select pg_temp.decide('retirar', 'sim');
select is(pg_temp.ponto(), 'centro/aberto', 'B3: com o problema no endereço, o ponto da vaga vira o centro para todos');
create function pg_temp.esc() returns uuid language sql as
  $$ select id from privado.conteudo_escondido where conteudo = 'texto_vaga' and referencia = pg_temp.id(31) and devolvido_em is null $$;
savepoint sim;
update privado.conteudo_escondido set endereco_no_problema = false where id = pg_temp.esc();
select is(pg_temp.ponto(), 'exato/aberto', 'B4: resposta corrigida para não, o ponto exato volta');
rollback to savepoint sim;
-- Contestação aceita: a decisão muda e o conteúdo é devolvido.
update privado.conteudo_escondido set decisao = 'manter' where id = pg_temp.esc();
select privado.devolver_conteudo(pg_temp.esc());
select is(pg_temp.ponto(), 'exato/aberto', 'B5: devolvido, o ponto exato volta para o confirmado e para a lista');
select is((select count(*)::int from privado.texto_da_vaga_ocultado where ponto is not null), 0, 'B6: e nada fica guardado');
rollback to savepoint sim;
rollback to savepoint decidir;
-- Região sem centro no catálogo: o ponto exato sai do mesmo jeito.
update public.vaga set regiao_administrativa = 'Ceilândia' where id = pg_temp.id(31);
delete from privado.centro_da_regiao where regiao_id = (select id from public.regiao_administrativa where nome = 'Ceilândia');
select pg_temp.decide('retirar', 'sim');
select is(split_part(pg_temp.ponto(), '/', 1), 'centro', 'B7: região sem centro não deixa o ponto exato');
rollback to savepoint decidir;
select pg_temp.decide('retirar', 'sim');
-- O apagamento só vem com o aviso feito há 7 dias.
select set_config('frila.agora', '2027-07-04 12:00:00+00', true);
select privado.vigiar_contestacoes();
select set_config('frila.agora', '2027-07-12 12:00:00+00', true);
select privado.apagar_conteudo_retirado_vencido();
select is((select concat_ws(' · ', (t.ponto is null)::text, (t.local is null)::text, pg_temp.ponto())
             from privado.texto_da_vaga_ocultado t where t.vaga_id = pg_temp.id(31)),
  'true · true · centro/aberto', 'C1: aos 6 meses o ponto exato guardado sai, com o endereço');

select ok(not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r,
    unnest(array['privado.centro_para_a_vaga(text)', 'privado.ponto_reservado(uuid)', 'privado.acompanhar_ponto_da_vaga()']) f
    where has_function_privilege(r, f, 'execute')), 'as funções novas não se chamam de fora');

select * from finish();
rollback;
