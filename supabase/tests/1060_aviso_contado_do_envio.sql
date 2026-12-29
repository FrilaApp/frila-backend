-- 1060_aviso_contado_do_envio.sql
--
-- O alerta de apagamento conta do envio confirmado, também no conteúdo retirado, e a confirmação vale para o que está a até
-- 7 dias de vencer (20261225410000). Ids `10600000`, só dados sintéticos.
begin;
-- O relógio de teste (frila.agora) só vale com o ambiente marcado como de teste.
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1060';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
set local frila.problema_no_endereco = 'sim';
select plan(26);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10600000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- A base é a do teste: o que o banco local já trouxe de fora sai do caminho, só dentro desta transação. Sem gatilho nem
-- cascata, para a saída de um registro não mexer em outro.
set local session_replication_role = 'replica';
delete from privado.conteudo_escondido;
delete from privado.guarda_da_apuracao;
delete from privado.vaga_ocultada;
delete from privado.texto_da_vaga_ocultado;
set local session_replication_role = 'origin';

-- 1 é da casa, 3 é da equipe; 12 é denunciado (a foto); 21 a 24 denunciam, um por caso.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1060.invalid', now(), now(), false, false
  from unnest(array[1, 3, 12, 21, 22, 23, 24, 25]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1060.invalid', '+55619990060' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 12, 21, 22, 23, 24, 25]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[12, 21, 22, 23, 24, 25]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1060', '99999999999900', 'food_service', 'Rua Sintética 1060', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1060, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe Sintético',
       'Texto sintético ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from unnest(array[31, 32, 33, 34, 35, 36]) v;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(50), pg_temp.id(12), 'profissional', 'foto_perfil', 'perfil/1060.jpg', 'image/jpeg', 1000, 'aprovada');
insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/1060.jpg') on conflict do nothing;

create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int, conteudo text, vaga int) returns uuid
language plpgsql as $$
declare
  r jsonb;
  v_alvo uuid := pg_temp.id(alvo);
  v_vaga uuid := pg_temp.id(vaga);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => v_alvo, motivo => 'violencia_mulher', relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, vaga_id => v_vaga, parece_menor => 'nao');
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create temp table caso (k text primary key, oc uuid);
insert into caso values ('texto', pg_temp.denuncia(21, 'estabelecimento', 21, 'texto_vaga', 31)),
                        ('foto', pg_temp.denuncia(22, 'profissional', 112, 'foto_perfil', null)),
                        ('revisto', pg_temp.denuncia(23, 'estabelecimento', 21, 'texto_vaga', 32));
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.esc(k text) returns uuid language sql as
  $$ select escondido_id from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc(k) $$;
select privado.aplicar_decisao(pg_temp.oc(k), case when k = 'revisto' then 'manter' else 'retirar' end,
         case when k = 'revisto' then 'O conteúdo está dentro das regras' else 'O conteúdo não segue as regras' end, pg_temp.id(3), '{}', false,
         case when k = 'revisto' then null else 'ofensa' end)
  from caso;

create function pg_temp.codigo(id uuid) returns text language sql as
  $$ select 'apagamento_em_7_dias_' || replace(id::text, '-', '') $$;
create function pg_temp.pedidos(id uuid) returns int language sql as
  $$ select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' = pg_temp.codigo(pedidos.id) $$;
create function pg_temp.confirma(id uuid) returns void language sql as $$ select privado.confirmar_aviso_de_apagamento(pg_temp.codigo(id)) $$;
create function pg_temp.aviso(k text) returns timestamptz language sql as
  $$ select aviso_de_apagamento_em from privado.conteudo_escondido where id = pg_temp.esc(k) $$;
create function pg_temp.texto(v int) returns text language sql as
  $$ select observacoes from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(v) $$;
create function pg_temp.vigia(em text) returns void language plpgsql as $$
begin
  perform pg_temp.agora(em);
  perform privado.vigiar_contestacoes();
end $$;
create function pg_temp.rotina(em text) returns void language plpgsql as $$
begin
  perform pg_temp.agora(em);
  perform privado.apagar_conteudo_retirado_vencido();
end $$;

-- ── O pedido não é o envio ───────────────────────────────────────────────────
select pg_temp.vigia('2027-07-05 12:00:00');
select is(pg_temp.pedidos(pg_temp.oc('texto')), 1, 'A1: a equipe é avisada 7 dias antes');
select is(pg_temp.aviso('texto'), null, 'A2: o pedido não grava a data');
select pg_temp.vigia('2027-07-05 14:00:00');
select is(pg_temp.pedidos(pg_temp.oc('texto')), 1, 'A3: no mesmo dia não se repete');
select pg_temp.vigia('2027-07-06 13:00:00');
select is(pg_temp.pedidos(pg_temp.oc('texto')), 2, 'A4: sem confirmação, é pedido de novo no dia seguinte');
select pg_temp.rotina('2027-07-20 12:00:00');
select ok(pg_temp.texto(31) is not null, 'A5: sem a confirmação do envio, não sai');
select ok(privado.foto_guardada_por_decisao(pg_temp.id(50)), 'A6: a foto retirada também fica');

-- ── A data não se regrava ────────────────────────────────────────────────────
update privado.conteudo_escondido set aviso_de_apagamento_em = '2027-07-04 12:00+00' where id = pg_temp.esc('texto');
select pg_temp.confirma(pg_temp.oc('texto'));
select is(pg_temp.aviso('texto'), '2027-07-04 12:00+00'::timestamptz, 'D1: uma confirmação atrasada não muda a data');
update privado.conteudo_escondido set aviso_de_apagamento_em = null where id = pg_temp.esc('texto');

-- ── Os 7 dias contam do envio ────────────────────────────────────────────────
select pg_temp.agora('2027-07-20 12:00:00');
select pg_temp.confirma(pg_temp.oc('texto')), pg_temp.confirma(pg_temp.oc('foto'));
select is(pg_temp.aviso('texto'), '2027-07-20 12:00+00'::timestamptz, 'B1: a confirmação grava a data do envio');
select pg_temp.rotina('2027-07-27 11:59:00');
select ok(pg_temp.texto(31) is not null and privado.foto_guardada_por_decisao(pg_temp.id(50)), 'B2: antes dos 7 dias do envio, ficam');
select pg_temp.rotina('2027-07-27 12:00:00');
select is(pg_temp.texto(31), null, 'B3: 7 dias depois, o texto sai');
select ok(not privado.foto_guardada_por_decisao(pg_temp.id(50)), 'B4: e a foto se solta');

-- ── A reanálise ──────────────────────────────────────────────────────────────
update privado.conteudo_escondido set nao_voltou = jsonb_build_object('vagas', jsonb_build_array(jsonb_build_object(
         'id', pg_temp.id(32), 'observacoes', 'Observação anterior sintética'))) where id = pg_temp.esc('revisto');
select pg_temp.agora('2027-02-01 12:00:00');
select privado.operacao_marcar_contestacao(pg_temp.oc('revisto'), 'em_analise', 'Contestação recebida por e-mail', pg_temp.id(3));
select pg_temp.agora('2027-02-15 12:00:00');
select privado.operacao_aceitar_contestacao(pg_temp.oc('revisto'), 'ofensa', 'O texto ofende, na reanálise', pg_temp.id(3),
  privado.operacao_aceitar_contestacao(pg_temp.oc('revisto'), 'ofensa', 'O texto ofende, na reanálise', pg_temp.id(3)) ->> 'confirmacao');
select pg_temp.vigia('2027-08-08 12:00:00');
select ok(pg_temp.pedidos(pg_temp.oc('revisto')) = 1 and pg_temp.aviso('revisto') is null, 'C1: na reanálise, o pedido também não grava a data');
select pg_temp.rotina('2027-08-20 12:00:00');
select ok((select nao_voltou is not null from privado.conteudo_escondido where id = pg_temp.esc('revisto')), 'C2: sem a confirmação, a cópia fica');
select pg_temp.confirma(pg_temp.oc('revisto'));
select pg_temp.rotina('2027-08-27 12:00:00');
select ok((select nao_voltou is null from privado.conteudo_escondido where id = pg_temp.esc('revisto')), 'C3: 7 dias depois do envio, sai');

-- ── Sem denúncia, o código é o da retirada ───────────────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
create temp table avulsa as with r as (
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
  values ('texto_vaga', pg_temp.id(34), '{}', privado.agora(), 'retirar', 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), 'ofensa') returning id)
select id from r;
select pg_temp.confirma((select id from avulsa));
select is((select aviso_de_apagamento_em from privado.conteudo_escondido where id = (select id from avulsa)), null,
  'E1: a confirmação não vale longe do vencimento');
select pg_temp.agora('2027-07-05 12:00:00');
select pg_temp.confirma((select id from avulsa));
select is((select aviso_de_apagamento_em from privado.conteudo_escondido where id = (select id from avulsa)), '2027-07-05 12:00+00'::timestamptz,
  'E2: perto do vencimento, vale');

-- ── Vaga e texto escondidos: o envio de um pedido anterior à decisão ─────────
select pg_temp.agora('2027-01-11 12:00:00');
select privado.operacao_moderar_conteudo(pg_temp.id(35), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3));
select privado.operacao_moderar_texto(pg_temp.id(36), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3));
select pg_temp.agora('2027-07-05 12:00:00');
-- A decisão sai entre o pedido e o envio: os 6 meses passam a contar dela.
insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
select 'texto_vaga', pg_temp.id(v), '{}', privado.agora(), 'retirar', 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), 'ofensa'
  from unnest(array[35, 36]) v;
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, resolvido_em)
select pg_temp.id(600 + v), 'denuncia', pg_temp.id(25), pg_temp.id(21), 'outro', 'Relato sintético do caso de teste', privado.agora() from unnest(array[35, 36]) v;
insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id, conteudo, escondido_id)
select pg_temp.id(600 + v), pg_temp.id(v), 'texto_vaga', e.id from unnest(array[35, 36]) v join privado.conteudo_escondido e on e.referencia = pg_temp.id(v);
select pg_temp.agora('2027-07-05 13:00:00');
select pg_temp.confirma((select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(35)));
select pg_temp.confirma((select ocorrencia_id from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(36)));
select is((select aviso_de_apagamento_em from privado.vaga_ocultada where vaga_id = pg_temp.id(35)), null, 'F1: na vaga, o envio antigo não conta');
select is((select aviso_de_apagamento_em from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(36)), null, 'F2: no texto, também não');
select pg_temp.agora('2027-12-30 12:00:00');
select pg_temp.confirma((select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(35)));
select pg_temp.confirma((select ocorrencia_id from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(36)));
select ok((select aviso_de_apagamento_em is not null from privado.vaga_ocultada where vaga_id = pg_temp.id(35))
          and (select aviso_de_apagamento_em is not null from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(36)),
  'F3: perto do prazo novo, o envio conta');

-- ── A guarda da retirada é uma só ────────────────────────────────────────────
-- Vagas 35 e 36, ainda escondidas e já avisadas. O que `retirada_ainda_presa` passar a segurar segura também a vaga e o
-- texto escondidos, sem repetir a regra. Aqui ela é trocada só para o teste, e a transação se desfaz no fim.
update privado.conteudo_escondido set decisao = 'manter', regra_aplicada = null, devolvido_em = privado.agora()
 where referencia in (pg_temp.id(35), pg_temp.id(36));
select pg_temp.agora('2028-03-01 12:00:00');
create or replace function privado.retirada_ainda_presa(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(current_setting('frila.teste_presa', true) = 'sim', false)
$$;
set local frila.teste_presa = 'sim';
select privado.apagar_vaga_escondida_vencida(), privado.apagar_texto_escondido_vencido();
select ok((select apagado_em is null from privado.vaga_ocultada where vaga_id = pg_temp.id(35)), 'H1: a guarda da retirada segura a vaga escondida');
select ok((select apagado_em is null from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(36)), 'H2: e o texto escondido');
set local frila.teste_presa = 'nao';
select privado.apagar_vaga_escondida_vencida(), privado.apagar_texto_escondido_vencido();
select ok((select apagado_em is not null from privado.vaga_ocultada where vaga_id = pg_temp.id(35))
          and (select apagado_em is not null from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(36)), 'H3: solta, saem');
select ok(pg_temp.id(31) = any (privado.vagas_do_alvo('ocorrencia', pg_temp.oc('texto'))), 'I1: a ordem sobre uma denúncia trava as vagas dela');

select is((select count(*)::int from unnest(array['anon', 'authenticated']) papel
            where has_function_privilege(papel, 'privado.confirmar_aviso_de_apagamento(text)', 'execute')), 0, 'G1: o app não chama a confirmação');

-- ── O pedido e a confirmação contam o mesmo prazo ────────────────────────────
-- Decidida em 07/03: os 6 meses vencem em 07/09. Somar a partir da decisão e tirar de hoje diferem na virada de fevereiro.
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por,
  regra_aplicada)
values (pg_temp.id(92), 'recado_chamada', pg_temp.id(93), '{}', '2027-03-07 12:00+00', 'retirar', 'Motivo sintético da decisão',
  '2027-03-07 12:00+00', pg_temp.id(3), 'ofensa');
select pg_temp.vigia('2027-08-28 12:00:00');
select is(pg_temp.pedidos(pg_temp.id(92)), 0, 'J1: mais de 7 dias antes do vencimento, não pede');
select pg_temp.vigia('2027-08-31 12:00:00');
select is(pg_temp.pedidos(pg_temp.id(92)), 1, 'J2: a 7 dias, pede');

select * from finish();
rollback;
