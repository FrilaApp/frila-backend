begin;
insert into privado.ambiente(id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(42);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('1081' || lpad(n::text, 4, '0') || '-0000-4000-8000-000000000000')::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare v_msg text;
begin
  execute sql;
  return 'ok';
exception when sqlstate 'PGRST' then
  get stacked diagnostics v_msg = message_text;
  return concat_ws(' ', v_msg::json ->> 'code', v_msg::json ->> 'details');
end $$;
create function pg_temp.como(quem int, comando text) returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(quem), 'role', 'authenticated')::text, true);
  execute comando into j;
  perform set_config('request.jwt.claims', '', true);
  return j;
end $$;
select pg_temp.agora('2027-03-01 12:00:00');

-- 3 e 6: equipe (6 também profissional). 21 a 25: profissionais. 31 e 32: casas.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1081.invalid', now(), now(), false, false
  from unnest(array[3, 6, 21, 22, 23, 24, 25, 31, 32, 33]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 30 then 'profissional' else 'contratante' end::perfil_conta, 'Conta Sintética', 'p' || n || '@t1081.invalid',
       '+5561999081' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[3, 6, 21, 22, 23, 24, 25, 31, 32, 33]) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[6, 21, 22, 23, 24, 25]) n;
insert into privado.conta_equipe (usuario_id) select pg_temp.id(n) from unnest(array[3, 6]) n;

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(c), 'Casa Sintética', d, 'food_service', 'Rua Sintética 1081', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from (values (41, '99999999999942'), (42, '99999999999999')) v (c, d);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(31), pg_temp.id(41), 'administrador'), (pg_temp.id(32), pg_temp.id(42), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(c), (select id from public.funcao where nome = 'garçom'), '2027-03-01 14:00:00+00', '2027-03-01 18:00:00+00',
       'Rua Sintética 1081', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 4, true, false, false, 'Recebe', 'urgencia', 'publicada',
       gen_random_uuid(), pg_temp.id(dono), privado.agora()
  from (values (411, 41, 31), (421, 42, 32)) x (v, c, dono);
-- Posição 5NN e turno 9NN são da pessoa NN. 21 e 23 marcaram a chegada; 22 não; 24 foi verificado na chegada.
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select pg_temp.id(500 + n), pg_temp.id(v), 'confirmada', pg_temp.id(100 + n), privado.agora(), '2027-03-01 14:00:00+00', '2027-03-01 18:00:00+00'
  from (values (21, 411), (22, 411), (24, 411), (23, 421), (25, 421)) x (n, v);
insert into public.turno (id, posicao_id, verificacao, valor_acordado_centavos, checkin_em, checkin_tipo, checkin_distancia_m)
select pg_temp.id(900 + n), pg_temp.id(500 + n), v::public.verificacao_turno, 15000,
       case when n <> 22 then '2027-03-01 14:00:00+00'::timestamptz end, t::public.tipo_registro, d
  from (values (21, 'pendente', 'manual', null), (22, 'pendente', null, null), (23, 'pendente', 'manual', null),
               (24, 'verificado', 'geolocalizado', 10), (25, 'pendente', 'manual', null)) x (n, v, t, d);

-- A casa com gente confirma à mão a chegada de 25: é o que a confirmação da equipe tem de parecer.
select pg_temp.agora('2027-03-01 14:30:00');
select pg_temp.como(32, format('select public.confirmar_checkin_manual(%L)', pg_temp.id(925))) \g /dev/null
select privado.excluir_conta(pg_temp.id(31)) \g /dev/null

create function pg_temp.confirma(n int, quem int, motivo text default 'Conferido no teste sintético') returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_confirmar_presenca(%L, %L, %L)', pg_temp.id(500 + n), motivo, pg_temp.id(quem))) $$;

select is(has_function_privilege('anon', 'privado.operacao_confirmar_presenca(uuid,text,uuid)', 'execute')
          or has_function_privilege('authenticated', 'privado.operacao_confirmar_presenca(uuid,text,uuid)', 'execute'), false, 'P1');
select is(has_function_privilege('service_role', 'privado.operacao_confirmar_presenca(uuid,text,uuid)', 'execute'), true, 'P2');
select is(pg_temp.confirma(21, 3), 'turno_nao_fechado posicao_id', 'C1');

select pg_temp.agora('2027-03-02 19:00:00');
select privado.fechar_turnos_passados() \g /dev/null

select is(pg_temp.confirma(21, 21), 'campo_invalido operador_id', 'R1');
select is(pg_temp.confirma(21, 31), 'campo_invalido operador_id', 'R2');
savepoint relacao;
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select pg_temp.id(771), id, 'cumprida', pg_temp.id(106), privado.agora(), inicio_em, fim_em from public.vaga where id = pg_temp.id(411);
select is(pg_temp.confirma(21, 6), 'sem_permissao operador_id', 'R3');
rollback to savepoint relacao;
insert into public.candidatura (posicao_id, profissional_id, estado) values (pg_temp.id(521), pg_temp.id(106), 'pendente');
select is(pg_temp.confirma(21, 6), 'sem_permissao operador_id', 'R4');
rollback to savepoint relacao;
insert into public.chamada (vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
values (pg_temp.id(411), pg_temp.id(106), pg_temp.id(41), pg_temp.id(32), privado.agora() + interval '1 day', gen_random_uuid());
select is(pg_temp.confirma(21, 6), 'sem_permissao operador_id', 'R5');
rollback to savepoint relacao;
insert into public.ocorrencia (tipo, autor_id, turno_id, motivo, relato, origem)
values ('denuncia', pg_temp.id(6), pg_temp.id(921), 'outro', 'Relato sintético', 'app');
select is(pg_temp.confirma(21, 6), 'sem_permissao operador_id', 'R6');
rollback to savepoint relacao;
insert into public.chamada (vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
values (pg_temp.id(411), pg_temp.id(125), pg_temp.id(41), pg_temp.id(6), privado.agora() + interval '1 day', gen_random_uuid());
select is(pg_temp.confirma(21, 6), 'sem_permissao operador_id', 'R7');
rollback to savepoint relacao;
update public.vaga set publicado_por = pg_temp.id(6) where id = pg_temp.id(411);
select is(privado.relacao_com_a_vaga(pg_temp.id(411), pg_temp.id(6))::text || ' ' || pg_temp.confirma(21, 6),
          'false sem_permissao operador_id', 'R8');
rollback to savepoint relacao;

select is(pg_temp.confirma(23, 3), 'casa_com_equipe posicao_id', 'C2');
select is(pg_temp.confirma(22, 3), 'checkin_pendente posicao_id', 'C3');
select is(pg_temp.confirma(24, 3), 'checkin_ja_confirmado posicao_id', 'C4');
select is(pg_temp.confirma(21, 3, 'curto'), 'justificativa_insuficiente', 'C5');

select is((select turnos_realizados || ' ' || coalesce(taxa_comparecimento::text, '-') from public.profissional where id = pg_temp.id(121)), '0 -', 'E0');
select is(pg_temp.confirma(21, 3), 'ok', 'E1');
select is((select t.verificacao || ' ' || t.checkin_tipo || ' ' || (t.checkin_confirmado_em = privado.agora()) || ' ' || p.turnos_realizados || ' ' || p.taxa_comparecimento
             from public.turno t, public.profissional p where t.id = pg_temp.id(921) and p.id = pg_temp.id(121)),
          'verificado manual true 1 1.000', 'E2');
create function pg_temp.oc() returns uuid language sql as
  $$ select ocorrencia_id from privado.presenca_confirmada_pela_equipe where turno_id = pg_temp.id(921) $$;
select is((select concat_ws(' ', o.autor_id = pg_temp.id(3), o.usuario_id = pg_temp.id(21), o.estabelecimento_id is null,
                            privado.ato_da_equipe(o.motivo, o.resultado), o.motivo !~ 'teste sintético',
                            r.confirmada_por = o.autor_id, r.confirmada_em = o.criada_em, r.motivo)
             from public.ocorrencia o join privado.presenca_confirmada_pela_equipe r on r.ocorrencia_id = o.id
            where o.id = pg_temp.oc()),
          't t t presenca_confirmada t t t Conferido no teste sintético', 'E3');
create temp table repetida as
  select privado.operacao_confirmar_presenca(pg_temp.id(521), 'Conferido no teste sintético', pg_temp.id(3)) as j;
select is((select concat_ws(' ', r.j ->> 'ja_estava_confirmada', (r.j ->> 'ocorrencia_id')::uuid = pg_temp.oc(),
                            (select count(*) from public.ocorrencia where turno_id = pg_temp.id(921) and tipo = 'suporte'))
             from repetida r), 'true t 1', 'E4');
-- A função responde antes de gravar de novo: a unicidade se prova direto na tabela. O que passar é desfeito.
insert into public.ocorrencia (id, tipo, autor_id, motivo, relato, origem) values (pg_temp.id(999), 'denuncia', pg_temp.id(3), 'outro', 'Relato sintético', 'app');
create function pg_temp.regra(comando text) returns text language plpgsql as $$
declare nome text;
begin
  execute comando;
  raise exception using errcode = 'P9999';
exception
  when sqlstate 'P9999' then return 'ok';
  when unique_violation then
    get stacked diagnostics nome = constraint_name;
    return nome;
end $$;
select is(pg_temp.regra(format('insert into privado.presenca_confirmada_pela_equipe (ocorrencia_id, turno_id, fim_do_turno, confirmada_por, confirmada_em, motivo) values (%L, %L, privado.agora(), %L, privado.agora(), %L)',
                               pg_temp.id(999), pg_temp.id(921), pg_temp.id(3), 'Conferido no teste sintético')),
          'presenca_confirmada_pela_equipe_turno_id_key', 'U1');

-- Na tela, a confirmação da equipe nunca aparece como da casa.
create function pg_temp.na_tela(quem int, turno int, casa int default null) returns text language sql as $$
  select concat_ws(' ', x ->> 'checkin_tipo', x ->> 'verificacao', (x ->> 'checkin_confirmado_em') is not null,
                   coalesce(x ->> 'checkin_confirmado_por', '-'))
    from jsonb_array_elements(pg_temp.como(quem, format('select public.meus_turnos(null, null, %L)', pg_temp.id(casa)))) x
   where x ->> 'id' = pg_temp.id(900 + turno)::text $$;
select is(pg_temp.na_tela(21, 21), 'manual verificado t equipe_frila', 'A1');
select is(pg_temp.na_tela(25, 25), 'manual verificado t estabelecimento', 'A2');
select is(pg_temp.na_tela(23, 23), 'manual nao_verificado f -', 'A3');
create function pg_temp.no_painel(quem int, casa int, turno int) returns text language sql as $$
  select coalesce(jsonb_path_query_first(
           pg_temp.como(quem, format('select public.painel_estabelecimento(%L, %L, %L)', pg_temp.id(casa), '2027-02-28 00:00+00', '2027-03-03 00:00+00')),
           format('$.** ? (@.turno_id == "%s").checkin_confirmado_por', pg_temp.id(900 + turno))::jsonpath) #>> '{}', 'nada') $$;
savepoint casa_de_volta;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(33), pg_temp.id(41), 'administrador');
select is(pg_temp.no_painel(33, 41, 21), 'equipe_frila', 'A4');
select is(pg_temp.na_tela(33, 21, 41), 'manual verificado t equipe_frila', 'A5');
rollback to savepoint casa_de_volta;
select is(pg_temp.no_painel(32, 42, 25) || ' ' || pg_temp.na_tela(32, 25, 42), 'estabelecimento manual verificado t estabelecimento', 'A6');
select is(privado.decisoes_sobre_conteudo(pg_temp.id(21)), '[]'::jsonb, 'A7');

-- O prazo: 5 anos depois do fim do turno (18:00 de 01/03/2027), e nunca antes de o turno sair.
create function pg_temp.situacao() returns text language sql as
  $$ select coalesce((select coalesce(v.presa_por, 'sai') from privado.ocorrencias_vencidas(pg_temp.oc()) v), 'no prazo') $$;
select is((select p.classe || ' ' || p.espera from privado.prazo_da_ocorrencia(pg_temp.oc()) p), 'presenca_confirmada turno_existe', 'Z1');
savepoint prazo;
select pg_temp.agora('2032-03-01 18:01:00');
select is(pg_temp.situacao(), 'no prazo', 'Z2');
-- A rotina apaga as ocorrências primeiro, com o turno ainda consultável: os dois leitores continuam dizendo a equipe.
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(33), pg_temp.id(41), 'administrador');
select privado.apagar_ocorrencias_vencidas(500) \g /dev/null
select is(concat_ws(' ', (select count(*) from privado.presenca_confirmada_pela_equipe where turno_id = pg_temp.id(921)),
                    pg_temp.na_tela(21, 21), pg_temp.no_painel(33, 41, 21)),
          '1 manual verificado t equipe_frila equipe_frila', 'Z3');
savepoint com_o_turno;
-- O turno sai: o prazo é o do fim dele, e já passou.
select privado.expurgar_turnos_antigos(5, 500) \g /dev/null
select is((select concat_ws(' ', (select count(*) from public.turno where id = pg_temp.id(921)), pg_temp.situacao(),
                            p.vence_em = '2032-03-01 18:00:00+00') from privado.prazo_da_ocorrencia(pg_temp.oc()) p), '0 sai t', 'Z4');
savepoint ordem;
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('ocorrencia', pg_temp.oc(), 'Ofício sintético', array['ocorrencia'], pg_temp.id(3));
select is(pg_temp.situacao(), 'ordem', 'Z5');
rollback to savepoint ordem;
create temp table saiu as select pg_temp.oc() as id;
select privado.apagar_ocorrencias_vencidas(500) \g /dev/null
select is((select count(*)::int from public.ocorrencia o join saiu s on s.id = o.id) || ' '
          || (select count(*) from privado.presenca_confirmada_pela_equipe where turno_id = pg_temp.id(921)), '0 0', 'Z6');
rollback to savepoint com_o_turno;
-- Denúncia aberta sobre o turno antes de ele sair: continua segurando depois.
insert into public.ocorrencia (tipo, autor_id, turno_id, motivo, relato, origem)
values ('denuncia', pg_temp.id(32), pg_temp.id(921), 'outro', 'Relato sintético', 'app');
select privado.guardar_ligacoes_das_ocorrencias() \g /dev/null
select privado.expurgar_turnos_antigos(5, 500) \g /dev/null
select is(pg_temp.situacao(), 'apuracao', 'Z7');
rollback to savepoint prazo;

savepoint profissional;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(33), pg_temp.id(41), 'administrador');
select privado.excluir_conta(pg_temp.id(21)) \g /dev/null
select pg_temp.agora('2027-04-01 12:00:00');
select privado.limpar_contas_anonimizadas(15) \g /dev/null
select is((select concat_ws(' ', (select count(*) from privado.presenca_confirmada_pela_equipe where turno_id = pg_temp.id(921)),
                            p.classe, p.espera,
                            pg_temp.no_painel(33, 41, 21), pg_temp.na_tela(33, 21, 41))
             from privado.prazo_da_ocorrencia(pg_temp.oc()) p),
          '1 presenca_confirmada turno_existe equipe_frila manual verificado t equipe_frila', 'Z10');
rollback to savepoint profissional;

-- Quem confirmou, quando e por quê continuam depois de a conta de quem confirmou ser excluída e limpa.
savepoint operador;
select privado.excluir_conta(pg_temp.id(3)) \g /dev/null
select pg_temp.agora('2027-04-01 12:00:00');
select privado.limpar_contas_anonimizadas(15) \g /dev/null
select is((select r.motivo || ' ' || (r.confirmada_por = pg_temp.id(3)) || ' ' || (o.motivo = '[removido por exclusão de conta]')
             from privado.presenca_confirmada_pela_equipe r join public.ocorrencia o on o.id = r.ocorrencia_id where r.turno_id = pg_temp.id(921)),
          'Conferido no teste sintético true true', 'Z8');
select is((select p.classe from privado.prazo_da_ocorrencia(pg_temp.oc()) p), 'presenca_confirmada', 'Z9');
rollback to savepoint operador;

-- A anulação de falta recusa quem tem relação, pela mesma conferência.
create function pg_temp.anula(quem int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.anular_falta(%L, %L, %L)', pg_temp.id(522), 'Conferido no teste sintético', pg_temp.id(quem))) $$;
insert into public.candidatura (posicao_id, profissional_id, estado) values (pg_temp.id(521), pg_temp.id(106), 'pendente');
select is(pg_temp.anula(6), 'sem_permissao operador_id', 'F1');
delete from public.candidatura where posicao_id = pg_temp.id(521) and profissional_id = pg_temp.id(106);
savepoint criou;
insert into public.chamada (vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
values (pg_temp.id(411), pg_temp.id(125), pg_temp.id(41), pg_temp.id(6), privado.agora() + interval '1 day', gen_random_uuid());
select is(pg_temp.anula(6), 'sem_permissao operador_id', 'F4');
rollback to savepoint criou;
select is(pg_temp.anula(3), 'ok', 'F2');
select is((select falta from public.posicao where id = pg_temp.id(522)), false, 'F3');

select * from finish();
rollback;
