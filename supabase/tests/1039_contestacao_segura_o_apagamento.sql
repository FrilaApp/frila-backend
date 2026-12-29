-- 1039_contestacao_segura_o_apagamento.sql
--
-- A contestação em análise segura o apagamento do conteúdo retirado (20261225385200). Ids `10390000`, só dados sintéticos.
begin;
-- O relógio de teste (frila.agora) só vale com o ambiente marcado como de teste.
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1039';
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
select plan(29);
-- O registro da equipe não se apaga: o banco local pode trazer linhas de outras execuções. Contam só as daqui em diante.
create temp table registro_antes as select coalesce(max(id), 0) as id from privado.equipe_registro;

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10390000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 é da casa, 3 é da equipe; 12 é denunciado (a foto); 21 a 24 denunciam, um por caso.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1039.invalid', now(), now(), false, false
  from unnest(array[1, 3, 12, 21, 22, 23, 24, 25]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1039.invalid', '+55619990039' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 12, 21, 22, 23, 24, 25]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[12, 21, 22, 23, 24, 25]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1039', '99999999999900', 'food_service', 'Rua Sintética 1039', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1039, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe Sintético',
       'Texto sintético ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from unnest(array[31, 32, 33, 34]) v;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(50), pg_temp.id(12), 'profissional', 'foto_perfil', 'perfil/1039.jpg', 'image/jpeg', 1000, 'aprovada');
insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/1039.jpg') on conflict do nothing;

create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int, conteudo text, vaga int, menor text default 'nao') returns uuid
language plpgsql as $$
declare
  r jsonb;
  v_alvo uuid := pg_temp.id(alvo);
  v_vaga uuid := pg_temp.id(vaga);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => v_alvo, motivo => 'violencia_mulher', relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, vaga_id => v_vaga, parece_menor => menor);
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create temp table caso (k text primary key, oc uuid);
insert into caso values ('texto', pg_temp.denuncia(21, 'estabelecimento', 21, 'texto_vaga', 31)),
                        ('foto', pg_temp.denuncia(22, 'profissional', 112, 'foto_perfil', null)),
                        ('mantido', pg_temp.denuncia(23, 'estabelecimento', 21, 'texto_vaga', 32)),
                        ('menor', pg_temp.denuncia(24, 'estabelecimento', 21, 'texto_vaga', 33, 'sim'));
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.esc(k text) returns uuid language sql as
  $$ select escondido_id from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc(k) $$;
set local frila.problema_no_endereco = 'sim';
select privado.aplicar_decisao(pg_temp.oc(k), case when k = 'mantido' then 'manter' else 'retirar' end,
         case when k = 'mantido' then 'O conteúdo está dentro das regras' else 'O conteúdo não segue as regras' end, pg_temp.id(3), '{}', false,
         case when k = 'mantido' then null else 'ofensa' end)
  from caso where k <> 'menor';
select privado.operacao_marcar_menor(pg_temp.oc('menor'), 'sem_indicio', 'Olhado pela equipe no teste', pg_temp.id(3), 'trabalho');

create function pg_temp.marca(k text, acao text, motivo text default 'Contestação recebida por e-mail', op int default 3) returns jsonb
language sql as $$ select privado.operacao_marcar_contestacao(pg_temp.oc(k), acao, motivo, pg_temp.id(op)) $$;
create function pg_temp.alerta(prefixo text, k text) returns boolean language sql as
  $$ select exists (select 1 from privado.alerta_emitido where codigo = prefixo || case when prefixo = 'apagamento_em_7_dias_'
       then replace(pg_temp.oc(k)::text, '-', '') else left(replace(pg_temp.oc(k)::text, '-', ''), 8) end) $$;
create function pg_temp.texto() returns text language sql as
  $$ select observacoes from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(31) $$;

-- ── 0. O que já venceu sem aviso ─────────────────────────────────────────────
savepoint vencido;
create temp table v as select pg_temp.denuncia(25, 'estabelecimento', 21, 'texto_vaga', 34) as oc;
select privado.aplicar_decisao((select oc from v), 'retirar', 'O conteúdo não segue as regras', pg_temp.id(3), '{}', false, 'ofensa');
update privado.conteudo_escondido set decidido_em = privado.agora() - interval '7 months' where referencia = pg_temp.id(34);
create function pg_temp.v() returns text language sql as $$ select observacoes from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(34) $$;
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.v(), 'Texto sintético 34', 'V1: vencido e sem aviso, não se apaga');
select privado.vigiar_contestacoes();
select ok(exists (select 1 from privado.alerta_emitido where codigo = 'apagamento_em_7_dias_' || replace((select oc from v)::text, '-', '')),
  'V2: o que já venceu recebe o aviso');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.v(), 'Texto sintético 34', 'V3: e não sai no mesmo dia');
select pg_temp.agora('2027-01-18 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.v(), null::text, 'V4: sai 7 dias depois do aviso');
rollback to savepoint vencido;

-- ── A. Marcar ────────────────────────────────────────────────────────────────
savepoint parcial;
update privado.conteudo_escondido set apagado_em = privado.agora() where id = pg_temp.esc('texto');
select lives_ok($$ select pg_temp.marca('texto', 'em_analise') $$, 'A8: saiu só uma parte e o original ainda está lá: contesta-se');
rollback to savepoint parcial;
select is((pg_temp.marca('texto', 'em_analise') ->> 'em_analise_ate')::timestamptz, '2027-02-10 12:00+00'::timestamptz,
  'A1: a marca vale 30 dias');
select pg_temp.marca('foto', 'em_analise');
select ok(privado.retirada_ainda_presa(pg_temp.esc('texto')) and privado.retirada_ainda_presa(pg_temp.esc('foto')),
  'A2: texto e foto ficam presos');
select throws_like($$ select pg_temp.marca('mantido', 'em_analise') $$, '%sem_retirada_para_contestar%', 'A3: o que foi mantido não se contesta');
select throws_like($$ select pg_temp.marca('menor', 'em_analise') $$, '%caso_separado%', 'A4: caso de criança segue a regra dele');
select throws_like($$ select pg_temp.marca('texto', 'em_analise', 'curto') $$, '%justificativa_insuficiente%', 'A5: sem motivo não marca');
select throws_ok($$ select pg_temp.marca('texto', 'em_analise', 'Contestação recebida por e-mail', 1) $$, null, null, 'A6: só a equipe marca');
select throws_like($$ select pg_temp.marca('texto', 'apagar') $$, '%campo_invalido%', 'A7: só as duas ações');

-- ── B. Vencida, avisa todo dia e não apaga ───────────────────────────────────
select pg_temp.agora('2027-02-11 12:00:00');
select privado.vigiar_contestacoes();
select ok(pg_temp.alerta('contestacao_vencida_', 'texto') and pg_temp.alerta('contestacao_vencida_', 'foto'), 'B1: vencida, a equipe é avisada');
select is(privado.vigiar_contestacoes(), 0, 'B2: no mesmo dia não repete');
select pg_temp.agora('2027-02-12 13:00:00');
select is(privado.vigiar_contestacoes(), 2, 'B3: no dia seguinte avisa de novo');
select is((pg_temp.marca('texto', 'em_analise', 'Falta a resposta do Jurídico') ->> 'em_analise_ate')::timestamptz, '2027-03-14 13:00+00'::timestamptz,
  'B4: renova por mais 30 dias, com o motivo');
select is((select jsonb_array_length(historico) from privado.contestacao_da_retirada where escondido_id = pg_temp.esc('texto')), 1,
  'B5: e a marca anterior fica no histórico');

-- ── C. Sete dias antes ───────────────────────────────────────────────────────
select pg_temp.agora('2027-07-03 12:00:00');
select privado.vigiar_contestacoes();
select ok(not pg_temp.alerta('apagamento_em_7_dias_', 'texto'), 'C1: oito dias antes ainda não há aviso');
select pg_temp.agora('2027-07-05 12:00:00');
select privado.vigiar_contestacoes();
select ok(pg_temp.alerta('apagamento_em_7_dias_', 'texto') and pg_temp.alerta('apagamento_em_7_dias_', 'foto')
          and not pg_temp.alerta('apagamento_em_7_dias_', 'mantido'), 'C2: sete dias antes, um aviso por retirada');

-- ── D. O prazo ───────────────────────────────────────────────────────────────
select pg_temp.agora('2027-07-12 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.texto(), 'Texto sintético 31', 'D1: passado o prazo, o texto contestado continua guardado');
select ok(privado.foto_presa_a_caso(pg_temp.id(50)), 'D2: e a foto também');
select is((pg_temp.marca('texto', 'respondida', 'Respondida; a retirada fica') ->> 'apaga_a_partir_de')::timestamptz, '2027-07-12 12:00+00'::timestamptz,
  'D3: respondida, vale o prazo de sempre');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.texto(), null::text, 'D4: e o texto sai');
select ok(privado.foto_presa_a_caso(pg_temp.id(50)), 'D5: a foto, sem resposta, segue presa');
select throws_like($$ select pg_temp.marca('texto', 'respondida') $$, '%sem_contestacao_aberta%', 'D6: responder duas vezes é recusado');
select throws_like($$ select pg_temp.marca('texto', 'em_analise') $$, '%conteudo_apagado%', 'D7: depois de apagado não se marca mais');
update privado.conteudo_escondido set apagado_em = null, aviso_de_apagamento_em = null where id = pg_temp.esc('texto');
select throws_like($$ select pg_temp.marca('texto', 'em_analise') $$, '%conteudo_apagado%', 'D8: e sem a marca também não');

-- ── E. Registro, rotina e permissões ─────────────────────────────────────────
select is((select string_agg(acao || ' ' || n, ', ' order by acao) from (select acao, count(*) as n from privado.equipe_registro
             where acao like 'contestacao%' and id > (select id from registro_antes) group by acao) x), 'contestacao 3, contestacao_respondida 1', 'E1: cada marca fica no registro da equipe');
select ok(pg_get_functiondef('privado.verificar_saude()'::regprocedure) like '%vigiar_contestacoes()%'
  and not exists (select 1 from unnest(array['anon', 'authenticated']) r,
    unnest(array['privado.operacao_marcar_contestacao(uuid, text, text, uuid)', 'privado.contestacao_pendente(uuid)', 'privado.vigiar_contestacoes()']) f
    where has_function_privilege(r, f, 'execute'))
  and not has_table_privilege('authenticated', 'privado.contestacao_da_retirada', 'select'),
  'E2: a rotina vigia, e nada disso se chama nem se lê de fora');

select * from finish();
rollback;
