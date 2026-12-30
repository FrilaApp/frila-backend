-- 1048_retirada_comum_vence_aos_6_meses.sql
--
-- Ids `10480000`, só dados sintéticos.
begin;
-- O relógio de teste (frila.agora) só vale com o ambiente marcado como de teste.
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1048';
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
select plan(14);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10480000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1048.invalid', now(), now(), false, false
  from unnest(array[1, 3, 12, 13, 14, 21, 22, 23]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1048.invalid', '+5561999048' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 12, 13, 14, 21, 22, 23]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n from unnest(array[1, 3, 12, 13, 14, 21, 22, 23]) n where n > 9;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1048', '99999999999900', 'food_service', 'Rua Sintética 1048', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
update privado.recurso set ligado = true where chave = 'perfil_rico';
update privado.configuracao_app set foto_de_perfil = true;
insert into public.vaga (id, estabelecimento_id, evento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), pg_temp.id(ev), (select id from public.funcao where nome = 'garçom'),
       '2027-01-12 21:00+00', '2027-01-13 02:00+00', local, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false,
       'Recebe Sintético', obs, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from (values (31, null::int, 'Rua Sintética 1048, sala 1', 'Texto sintético comum')) x (v, ev, local, obs);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(331), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(114), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(431), pg_temp.id(331), 15000, 'pendente');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(50), pg_temp.id(13), 'profissional', 'foto_perfil', 'perfil/1048.jpg', 'image/jpeg', 1000, 'aprovada');
insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/1048.jpg') on conflict do nothing;
create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int, conteudo text, motivo text, vaga int) returns uuid
language plpgsql as $$
declare
  r jsonb;
  -- Os ids antes de trocar de papel: o `authenticated` não executa as funções de apoio.
  v_alvo uuid := pg_temp.id(alvo);
  v_vaga uuid := pg_temp.id(vaga);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => v_alvo, motivo => motivo, relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, vaga_id => v_vaga, parece_menor => 'nao',
    papel => case when motivo = 'conteudo_intimo' then 'outra_pessoa' end);
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create function pg_temp.decide(oc uuid, decisao text default 'retirar') returns uuid language sql as $$
  select privado.aplicar_decisao(oc, decisao, case when decisao = 'retirar' then 'O texto não segue as regras' else 'O texto está dentro das regras' end, pg_temp.id(3), '{}', false,
                                 case when decisao = 'retirar' then 'ofensa' end);
  select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = oc;
$$;
create temp table caso (k text primary key, oc uuid, esc uuid);
insert into caso (k, oc) values ('perfil', pg_temp.denuncia(21, 'profissional', 112, 'texto_perfil', 'outro', null)),
                                ('foto', pg_temp.denuncia(22, 'profissional', 113, 'foto_perfil', 'outro', null)),
                                ('vaga', pg_temp.denuncia(23, 'estabelecimento', 21, 'texto_vaga', 'outro', 31));
-- Texto de motivo comum só chega à decisão da equipe quando a via automática o viu e não o escondeu.
update privado.denuncia_detalhe d set automatico = 'limite' from caso c where d.ocorrencia_id = c.oc and c.k <> 'foto';
set local frila.problema_no_endereco = 'nao';
update caso set esc = pg_temp.decide(oc);
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.sobra(k text) returns text language sql as $$
  select case k
    when 'perfil' then coalesce((select e.original ->> 'apresentacao' from privado.conteudo_escondido e join caso c on c.esc = e.id where c.k = 'perfil'), '')
    when 'vaga' then coalesce((select concat_ws(' · ', observacoes, local) from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(31)), '')
    else (select estado::text from privado.midia where id = pg_temp.id(50)) end
$$;
create function pg_temp.marca(k text, acao text) returns jsonb language sql as
  $$ select privado.operacao_marcar_contestacao(pg_temp.oc(k), acao, 'Contestação recebida por e-mail', pg_temp.id(3)) $$;
create function pg_temp.avisado(k text) returns boolean language sql as
  $$ select exists (select 1 from privado.alerta_emitido where codigo = 'apagamento_em_7_dias_' || replace(pg_temp.oc(k)::text, '-', '')) $$;

select pg_temp.agora('2027-07-10 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.sobra('vaga'), 'Texto sintético comum · Rua Sintética 1048, sala 1', 'A1: antes dos 6 meses, a retirada comum está guardada');
select pg_temp.agora('2027-07-12 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.sobra('vaga'), 'Texto sintético comum · Rua Sintética 1048, sala 1', 'A2: vencida e sem aviso, não sai');
select privado.vigiar_contestacoes();
select ok(pg_temp.avisado('perfil') and pg_temp.avisado('foto') and pg_temp.avisado('vaga'), 'A3: cada uma recebe o aviso');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.sobra('perfil'), 'Apresentação sintética 12', 'A4: e não sai no mesmo dia');

savepoint contestadas;
select pg_temp.marca('perfil', 'em_analise');
select pg_temp.marca('foto', 'em_analise');
select pg_temp.agora('2027-07-20 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.sobra('perfil') || ' · ' || pg_temp.sobra('foto'), 'Apresentação sintética 12 · ocultada',
  'B1: a contestação em análise segura o texto e a foto');
select ok(privado.foto_presa_a_caso(pg_temp.id(50)), 'B2: e o arquivo da foto não pode ser expurgado');
select ok((pg_temp.marca('perfil', 'respondida') ->> 'apaga_a_partir_de') is not null, 'B3: respondida, diz a partir de quando apaga');
select pg_temp.marca('foto', 'respondida');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.sobra('perfil') || ' · ' || pg_temp.sobra('foto'), ' · removida', 'B4: e sai');
rollback to savepoint contestadas;

savepoint aberta;
insert into public.ocorrencia (id, tipo, estabelecimento_id, motivo, relato) values (pg_temp.id(801), 'denuncia', pg_temp.id(21), 'outro', 'Relato sintético aberto');
insert into privado.denuncia_detalhe (ocorrencia_id, escondido_id) select pg_temp.id(801), esc from caso where k = 'vaga';
select pg_temp.agora('2027-07-20 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.sobra('vaga'), 'Texto sintético comum · Rua Sintética 1048, sala 1', 'C1: denúncia aberta sobre o conteúdo segura');
rollback to savepoint aberta;

select pg_temp.agora('2027-07-20 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.sobra('perfil'), '', 'D1: 7 dias depois do aviso, o texto do perfil sai');
select is(pg_temp.sobra('foto'), 'removida', 'D2: a foto também');
select is(pg_temp.sobra('vaga'), 'Rua Sintética 1048, sala 1', 'D3: do texto da vaga sai tudo, e o endereço fica pelo turno');
select lives_ok($$ select pg_temp.marca('vaga', 'em_analise') $$, 'E1: só com o endereço guardado, ainda se contesta');
select throws_like($$ select pg_temp.marca('perfil', 'em_analise') $$, '%conteudo_apagado%', 'E2: sem nada guardado, não');

select * from finish();
rollback;
