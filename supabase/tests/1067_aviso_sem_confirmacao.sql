-- 1067_aviso_sem_confirmacao.sql
--
-- O alerta de apagamento que fica sem a confirmação do envio (20261225417000): o toque próprio no Slack, a lista sem o texto
-- e a confirmação à mão. Ids `10670000`, só dados sintéticos. Nada sai daqui: o pedido fica na fila do pg_net e a transação
-- é desfeita.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1067';
set local frila.toque_function_url = 'http://funcao.invalid/tocar-alerta';
set local frila.problema_no_endereco = 'nao';
alter table public.ocorrencia alter column criada_em set default privado.agora();
delete from vault.secrets where name in ('toque_function_url', 'edge_function_url', 'agendador_secret');
select plan(79);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10670000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- A base é a do teste: o que o banco local já trouxe de fora sai do caminho, só dentro desta transação. Sem gatilho nem
-- cascata, para a saída de um registro não mexer em outro.
set local session_replication_role = 'replica';
delete from privado.conteudo_escondido;
delete from privado.guarda_da_apuracao;
delete from privado.vaga_ocultada;
delete from privado.texto_da_vaga_ocultado;
delete from privado.alerta_emitido where codigo like 'apagamento\_em\_7\_dias\_%';
delete from privado.aviso_pedido;
delete from privado.falha_execucao where origem = 'aviso_sem_confirmacao';
delete from privado.toque_de_aviso;
set local session_replication_role = 'origin';
insert into privado.toque_de_aviso (unico) values (true);

-- 1 publica pela casa 21; 3 e 5 são da equipe; 4 é da equipe e da casa; 22 denuncia.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1067.invalid', now(), now(), false, false
  from unnest(array[1, 3, 4, 5, 22]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1067.invalid', '+55619990067' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 4, 5, 22]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3)), (pg_temp.id(4)), (pg_temp.id(5));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1067', '99999999999967', 'food_service', 'Rua Sintética 1067', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
select pg_temp.id(u), pg_temp.id(21), 'administrador' from unnest(array[1, 4]) u;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 22:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1067, sala ' || n, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe que não pode sair ' || n,
       'Traje ' || n, 'Observação ' || n, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from unnest(array[31, 32, 33, 34]) n;
-- 31: texto escondido à mão. 32: vaga inteira. 33: texto retirado por decisão, com a denúncia 633.
select privado.operacao_moderar_texto(pg_temp.id(31), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3));
select privado.operacao_moderar_conteudo(pg_temp.id(32), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3));
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, resolvido_em, resultado)
values (pg_temp.id(633), 'denuncia', pg_temp.id(22), pg_temp.id(21), 'outro', 'Relato sintético', privado.agora(), 'Caso sintético decidido');
with r as (
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
  values ('texto_vaga', pg_temp.id(33), '{"observacoes": "Texto que não pode sair"}', privado.agora(), 'retirar', 'Motivo sintético da decisão',
          privado.agora(), pg_temp.id(3), 'ofensa') returning id)
insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id, conteudo, escondido_id)
select pg_temp.id(633), pg_temp.id(33), 'texto_vaga', r.id from r;

create function pg_temp.protocolo(v int) returns uuid language sql as $$
  select case v
    when 31 then (select ocorrencia_id from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(31))
    when 32 then (select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(32))
    else pg_temp.id(633) end
$$;
create function pg_temp.esperando() returns text language sql as $$
  select coalesce(string_agg(v::text, ' ' order by v), '-') from unnest(array[31, 32, 33]) v
   where exists (select 1 from privado.avisos_sem_confirmacao() a where a.protocolo = pg_temp.protocolo(v))
$$;
create function pg_temp.na_lista(op int) returns int language sql as $$
  select count(*)::int from privado.operacao_listar_avisos_sem_confirmacao(pg_temp.id(op)) l
   where l.protocolo in (pg_temp.protocolo(31), pg_temp.protocolo(32), pg_temp.protocolo(33))
$$;
create function pg_temp.primeiro(v int) returns text language sql as $$
  select to_char(min(a.pedido_desde) at time zone 'UTC', 'MM-DD HH24:MI') from privado.avisos_sem_confirmacao() a
   where a.protocolo = pg_temp.protocolo(v)
$$;
create function pg_temp.vigia(em text) returns void language plpgsql as $$
begin
  perform pg_temp.agora(em);
  perform privado.vigiar_contestacoes();
end $$;
create function pg_temp.toca(em text) returns int language plpgsql as $$
begin
  perform pg_temp.agora(em);
  return privado.tocar_avisos_sem_confirmacao();
end $$;
create function pg_temp.pedidos() returns bigint language sql as
  $$ select count(*) from net.http_request_queue where url = 'http://funcao.invalid/tocar-alerta' $$;
create function pg_temp.corpo() returns jsonb language sql as $$
  select convert_from(body, 'UTF8')::jsonb from net.http_request_queue where url = 'http://funcao.invalid/tocar-alerta' order by id desc limit 1
$$;
create function pg_temp.responde(resultado text, codigo text default null) returns void language sql as $$
  insert into net._http_response (id, status_code, content)
  select pedido, 200, jsonb_strip_nulls(jsonb_build_object('resultado', resultado, 'codigo', codigo))::text
    from privado.toque_de_aviso where pedido is not null
$$;
create function pg_temp.confirma_texto(protocolo text, op int, motivo text default 'Conferido com a equipe no teste')
returns text language plpgsql as $$
begin
  perform privado.operacao_confirmar_aviso_a_mao(protocolo, motivo, pg_temp.id(op));
  return 'feito';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code');
end $$;
create function pg_temp.confirma(v int, op int, motivo text default 'Conferido com a equipe no teste') returns text language sql as
  $$ select pg_temp.confirma_texto(pg_temp.protocolo(v)::text, op, motivo) $$;
create function pg_temp.falhas() returns bigint language sql as
  $$ select count(*) from privado.falha_execucao where origem = 'aviso_sem_confirmacao' $$;
create function pg_temp.falha() returns text language sql as $$
  select codigo from privado.falha_execucao where origem = 'aviso_sem_confirmacao' order by criada_em desc limit 1
$$;
create function pg_temp.pede(n int, prefixo text default '') returns boolean language sql as $$
  select privado.emitir_alerta('apagamento_em_7_dias_' || prefixo || replace(pg_temp.id(n)::text, '-', ''), jsonb_build_object('valor', 1))
$$;
-- Uma retirada sem denúncia, que venceu há pouco ou vence em até 3 dias: o protocolo é o dela.
create function pg_temp.retirada(n int) returns void language sql as $$
  insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em,
    decidido_por, regra_aplicada)
  values (pg_temp.id(n), 'texto_vaga', pg_temp.id(34), '{}', privado.agora(), 'retirar', 'Motivo sintético da decisão',
    privado.agora() - interval '6 months' + interval '3 days', pg_temp.id(3), 'ofensa')
$$;
create function pg_temp.desde(n int) returns text language sql as $$
  select coalesce(to_char(min(a.pedido_desde) at time zone 'UTC', 'MM-DD'), '-') from privado.avisos_sem_confirmacao() a
   where a.protocolo = pg_temp.id(n)
$$;

-- ── O primeiro pedido ────────────────────────────────────────────────────────
select pg_temp.vigia('2027-07-06 12:00:00');
select is(pg_temp.esperando(), '31 32 33', 'A1: o pedido sem confirmação fica esperando, no texto, na vaga e na retirada');
select is(pg_temp.primeiro(31) || ' ' || pg_temp.primeiro(32) || ' ' || pg_temp.primeiro(33), '07-06 12:00 07-06 12:00 07-06 12:00',
  'A2: fica gravado quando se pediu pela primeira vez');
select is(pg_temp.na_lista(3), 0, 'A3: antes de um dia, não entra na lista');

update privado.toque set canal = 'C0000000001' where unico;
insert into privado.toque_destino (membro) values ('U0000000001') on conflict do nothing;
create temp table antes_do_toque as select * from privado.toque;
select is(pg_temp.toca('2027-07-07 11:00:00'), 0, 'A4: nem toca');

-- ── Um dia depois ────────────────────────────────────────────────────────────
select pg_temp.vigia('2027-07-07 13:00:00');
select is(pg_temp.primeiro(31), '07-06 12:00', 'B1: repetir o pedido não muda o primeiro');
select is(pg_temp.na_lista(3), 3, 'B2: depois de um dia, os três entram na lista');
select is(pg_temp.na_lista(4), 0, 'B3: quem é da casa não os vê');
select is(pg_temp.toca('2027-07-07 13:00:00'), 1, 'B4: o toque pede o envio');
select is((select string_agg(k, ' ' order by k) from jsonb_object_keys(pg_temp.corpo()) k) || ' ' || (pg_temp.corpo() ->> 'tipo'),
  'casos quantos tipo aviso_sem_confirmacao', 'B5: com o tipo próprio, e só ele, quantos e os casos');
select is((select count(*)::int from jsonb_array_elements(pg_temp.corpo() -> 'casos') c
            where (select string_agg(k, ' ' order by k) from jsonb_object_keys(c) k) = 'prazo protocolo'
              and c ->> 'protocolo' ~ '^[0-9a-f]{8}$' and c ->> 'prazo' ~ '^\d{2}/\d{2} \d{2}:\d{2}$'), 3,
  'B6: de cada um vão só o prazo e o protocolo curto');
select ok(pg_temp.corpo()::text !~* 'não pode sair|Sintétic', 'B7: nem texto, nem nome');
select is((select count(*)::int from (select * from privado.toque except select * from antes_do_toque) x), 0,
  'B8: o toque de urgência não muda');
select is(pg_temp.toca('2027-07-07 13:05:00'), 0, 'B9: à espera da resposta, não repete');

-- ── Falha, envio e o lembrete do dia ─────────────────────────────────────────
select pg_temp.responde('falhou');
select is(pg_temp.toca('2027-07-07 13:10:00'), 0, 'C1: falhou há pouco, espera');
select is(pg_temp.falhas() || ' ' || pg_temp.falha(), '1 nao_saiu', 'C1b: o que não saiu fica registrado');
select is(pg_temp.toca('2027-07-07 14:05:00'), 1, 'C2: uma hora depois, tenta de novo');
-- Uma rodada antes de a resposta chegar não a perde.
select pg_temp.toca('2027-07-07 14:06:00');
select pg_temp.responde('enviado');
select is(pg_temp.toca('2027-07-07 14:10:00'), 0, 'C3: saiu: não repete no mesmo dia');
select is((select to_char(enviado_em at time zone 'UTC', 'MM-DD HH24:MI') from privado.toque_de_aviso), '07-07 14:05',
  'C3b: o envio aceito fica marcado, com a hora do pedido');
select pg_temp.vigia('2027-07-08 13:00:00');
select is(pg_temp.toca('2027-07-08 13:00:00'), 0, 'C4: nem antes de fechar o dia');
select is(pg_temp.toca('2027-07-08 14:05:00'), 1, 'C5: um lembrete por dia enquanto durar');
-- Sem resposta nenhuma não se sabe se o Slack recebeu: tenta de novo, e o aviso pode se repetir.
select is(pg_temp.toca('2027-07-08 14:20:00'), 0, 'C6: resposta perdida: não tenta de novo na mesma hora');
select is(pg_temp.toca('2027-07-08 15:05:00'), 1, 'C7: e tenta uma hora depois');
select is(pg_temp.falhas(), 1::bigint, 'C8: sem resposta não se registra falha');

-- ── A confirmação do e-mail tira da espera ───────────────────────────────────
select privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || replace(pg_temp.protocolo(31)::text, '-', ''));
select is(pg_temp.esperando(), '32 33', 'D1: confirmado o envio, sai da espera');
select pg_temp.agora('2027-07-11 15:00:00');
select is(pg_temp.esperando(), '32 33', 'D2: sem a rotina repetir o pedido, o caso continua esperando');
-- O código muda quando há turno marcado: o primeiro pedido é o mesmo.
select privado.emitir_alerta('apagamento_em_7_dias_turno_' || replace(pg_temp.protocolo(32)::text, '-', ''), jsonb_build_object('valor', 1));
select is(pg_temp.primeiro(32) || ' ' || pg_temp.primeiro(33), '07-06 12:00 07-06 12:00',
  'D3: nem os dias sem pedir nem a troca do código recomeçam a conta');

-- ── Confirmar à mão ──────────────────────────────────────────────────────────
select is(pg_temp.confirma(32, 3), 'ainda_no_prazo', 'E1: antes da data da lista, não se confirma à mão');
select pg_temp.vigia('2027-07-13 13:00:00');
-- No protocolo da retirada entra um texto que só vence daqui a meses.
insert into privado.texto_da_vaga_ocultado (vaga_id, ocorrencia_id, oculto_em, responsavel_local)
values (pg_temp.id(34), pg_temp.id(633), '2027-07-01 12:00+00', 'Recebe que não pode sair 34');
select is((select count(*)::int from privado.avisos_sem_confirmacao() a where a.protocolo = pg_temp.protocolo(33)), 1,
  'E1b: no mesmo protocolo, o que está longe de vencer não está esperando');
select is(pg_temp.confirma(32, 4), 'sem_permissao', 'E2: quem é da casa não confirma');
select is(pg_temp.confirma(33, 4), 'sem_permissao', 'E3: nem na retirada por decisão');
-- O protocolo do que a equipe escondeu não é de denúncia, e quem o passou por conhecer alguém também não o vê.
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.protocolo(32), pg_temp.id(5), 'conheco');
select is(pg_temp.confirma(32, 5), 'sem_permissao', 'E3b: quem conhece alguém do caso não confirma');
select is(pg_temp.na_lista(5) || ' ' || pg_temp.na_lista(3), '1 2', 'E3c: nem o vê na lista');
select is(pg_temp.confirma(32, 3, 'curto'), 'campo_invalido', 'E4: sem motivo, não');

-- Quem vai confirmar vê o que segura o caso.
select is(privado.o_que_segura_o_aviso(pg_temp.protocolo(33)), 'nada', 'E4b: sem nada que segure');
insert into privado.contestacao_da_vaga_escondida (vaga_id, protocolo, ate)
values (pg_temp.id(32), pg_temp.protocolo(32), privado.agora() + interval '10 days');
select is(privado.o_que_segura_o_aviso(pg_temp.protocolo(32)), 'contestação aberta', 'E4c: a contestação aparece');
delete from privado.contestacao_da_vaga_escondida where vaga_id = pg_temp.id(32);
select privado.operacao_marcar_ordem('vaga', pg_temp.id(33), 'oficio sintetico 1067', null, pg_temp.id(3), array['vaga']) \g /dev/null
select is((select l.segura_hoje from privado.operacao_listar_avisos_sem_confirmacao(pg_temp.id(5)) l
            where l.protocolo = pg_temp.protocolo(33)), 'ordem de autoridade', 'E4d: a ordem aparece na lista');
select is((select count(*)::int from privado.operacao_listar_avisos_sem_confirmacao(pg_temp.id(3), pg_temp.protocolo(33))) || ' '
          || (select count(*)::int from privado.operacao_listar_avisos_sem_confirmacao(pg_temp.id(4), pg_temp.protocolo(33))), '1 0',
  'E4e: a prévia traz só o caso pedido, e a regra de relação vale nela');

select is(pg_temp.confirma(32, 3), 'feito', 'E5: quem não tem relação confirma');
select is(pg_temp.confirma(32, 3), 'ja_confirmado', 'E5b: quem chega depois é avisado');
select is(pg_temp.confirma(33, 5), 'feito', 'E6: confirmar é atestar o aviso, mesmo com o caso segurado');
select is(pg_temp.confirma(31, 3), 'ja_confirmado', 'E6b: o que o e-mail confirmou também não se confirma de novo');
select is(pg_temp.esperando(), '-', 'E7: nada mais espera');
select is((select aviso_de_apagamento_em from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(34)), null,
  'E7b: a confirmação não data o que está longe de vencer');
select is((select count(*)::int from privado.equipe_registro r where r.acao = 'confirmar_aviso_a_mao'
            and r.ocorrencia_id in (pg_temp.protocolo(31), pg_temp.protocolo(32), pg_temp.protocolo(33))), 2,
  'E8: fica registrado só quem gravou');
select is((select apagado_em from privado.vaga_ocultada where vaga_id = pg_temp.id(32)), null, 'E9: confirmar não apaga na hora');

-- ── A pendência que muda de fato ─────────────────────────────────────────────
select pg_temp.agora('2027-08-01 12:00:00');
select pg_temp.retirada(737);
select pg_temp.pede(737);
select pg_temp.agora('2027-08-05 12:00:00');
select pg_temp.pede(737);
select is(pg_temp.desde(737), '08-01', 'F1: dias sem pedir não recomeçam a conta');
update privado.conteudo_escondido set decidido_em = decidido_em - interval '1 day' where id = pg_temp.id(737);
select is(pg_temp.desde(737), '-', 'F2: decisão nova é outra pendência, ainda não pedida');
select pg_temp.agora('2027-08-06 12:00:00');
select pg_temp.pede(737);
select is(pg_temp.desde(737), '08-06', 'F3: e a conta dela começa no pedido dela');

-- ── O começo do protocolo ────────────────────────────────────────────────────
-- Duas pendências com o mesmo começo de protocolo: confirmada uma, o começo não alcança a outra.
select pg_temp.retirada(741), pg_temp.retirada(742);
select pg_temp.pede(741), pg_temp.pede(742);
select pg_temp.agora('2027-08-15 12:00:00');
select is(pg_temp.confirma_texto(pg_temp.id(741)::text, 5), 'feito', 'G1: com o protocolo inteiro, confirma');
select is(pg_temp.confirma_texto(left(pg_temp.id(742)::text, 8), 5), 'campo_invalido', 'G2: o começo, igual ao da outra, é recusado');
select is(pg_temp.desde(742), '08-06', 'G3: e a outra continua esperando');

-- ── Retirada sem denúncia ────────────────────────────────────────────────────
-- Não há denúncia que aponte a casa: quem publicou continua sendo parte.
select pg_temp.retirada(734);
select pg_temp.pede(734);
select is(privado.sem_relacao_com_o_aviso(pg_temp.id(4), pg_temp.id(734)), false, 'H1: quem é da casa que publicou não vê nem confirma');
select is(privado.sem_relacao_com_o_aviso(pg_temp.id(5), pg_temp.id(734)), true, 'H2: quem não tem relação, sim');

-- ── O que não voltou na reanálise, e o que já se apagou ──────────────────────
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por,
  regra_aplicada, devolvido_em, nao_voltou, apagado_em)
select pg_temp.id(n), 'texto_vaga', pg_temp.id(34), '{}', privado.agora(), 'retirar', 'Motivo sintético da decisão',
       privado.agora() - interval '6 months' + interval '3 days', pg_temp.id(3), 'ofensa', d, v, a
  from (values (735, privado.agora(), '{"vagas": []}'::jsonb, null::timestamptz), (736, null, null, privado.agora())) x (n, d, v, a);
select pg_temp.pede(735), pg_temp.pede(736);
select is(pg_temp.desde(735), '08-15', 'H3: o que não voltou na reanálise também espera a confirmação');
select is(pg_temp.desde(736), '-', 'H4: o que já se apagou não espera');

-- ── O que não sai ────────────────────────────────────────────────────────────
-- É o caminho reserva: falta de canal, destinatário, endereço ou chave, e recusa, ficam registrados.
select pg_temp.agora('2027-08-17 11:00:00');
update privado.toque_de_aviso set tentado_em = null, enviado_em = null, pedido = null;
update privado.toque set canal = null where unico;
select is(pg_temp.toca('2027-08-17 12:00:00') || ' ' || pg_temp.falha(), '0 sem_canal', 'I1: sem canal');
create temp table falhas_antes as select pg_temp.falhas() as n;
select is(pg_temp.toca('2027-08-17 13:00:00') || ' ' || (pg_temp.falhas() - (select n from falhas_antes)), '0 0',
  'I1b: o mesmo motivo, uma hora depois, não se registra de novo');
update privado.toque set canal = 'C0000000001' where unico;
delete from privado.toque_destino;
select is(pg_temp.toca('2027-08-17 14:00:00') || ' ' || pg_temp.falha(), '0 sem_destinatario', 'I2: sem destinatário');
insert into privado.toque_destino (membro) values ('U0000000001');
set local frila.toque_function_url = '';
select is(pg_temp.toca('2027-08-17 15:00:00') || ' ' || pg_temp.falha(), '0 sem_endereco', 'I3: sem endereço da função');
set local frila.toque_function_url = 'http://funcao.invalid/tocar-alerta';
set local frila.agendador_secret = '';
select is(pg_temp.toca('2027-08-17 16:00:00') || ' ' || pg_temp.falha(), '0 sem_chave', 'I4: sem chave');
set local frila.agendador_secret = 'segredo-de-teste-1067';
select is(pg_temp.toca('2027-08-17 17:00:00'), 1, 'I5: com tudo no lugar, pede o envio');
select pg_temp.responde('bloqueado');
select pg_temp.toca('2027-08-17 17:10:00');
select is(pg_temp.falha(), 'bloqueado', 'I6: a função sem chave ou configuração também fica registrada');
update privado.toque set canal = null where unico;
update falhas_antes set n = pg_temp.falhas();
select is(pg_temp.toca('2027-08-18 13:00:00') || ' ' || (pg_temp.falhas() - (select n from falhas_antes)), '0 1',
  'I7: no dia seguinte, o mesmo motivo volta a ser registrado');

-- ── Uma falha por dia para cada causa ────────────────────────────────────────
update privado.toque set canal = 'C0000000001' where unico;
update falhas_antes set n = pg_temp.falhas();
create function pg_temp.tentativa(hora text, codigo text) returns text language plpgsql as $$
declare
  v_pediu int;
begin
  v_pediu := pg_temp.toca('2027-08-18 ' || hora || ':00:00');
  perform pg_temp.responde('falhou', codigo);
  perform pg_temp.toca('2027-08-18 ' || hora || ':10:00');
  return v_pediu || ' ' || (pg_temp.falhas() - (select n from falhas_antes)) || ' ' || pg_temp.falha();
end $$;
select is(pg_temp.tentativa('14', 'sem_resposta'), '1 1 sem_resposta', 'I8: o Slack sem responder é uma causa');
select is(pg_temp.tentativa('15', 'http_403'), '1 2 http_403', 'I9: a recusa, no mesmo dia, é outra e também fica');
select is(pg_temp.tentativa('16', 'http_403'), '1 2 http_403', 'I10: a mesma causa repetida não se registra de novo');
select is(pg_temp.tentativa('17', 'Recado livre com um nome'), '1 3 nao_saiu', 'I11: o que não é conhecido não entra como veio');
select is(array[privado.causa_do_aviso(null, null), privado.causa_do_aviso(500, 'erro'), privado.causa_do_aviso(200, 'texto'),
                privado.causa_do_aviso(200, '{"resultado":"falhou","codigo":"channel_not_found"}')],
  array['sem_resposta', 'funcao_500', 'nao_saiu', 'channel_not_found'], 'I12: sem resposta, função fora e recusa com o código');

-- ── O que já não espera sai ──────────────────────────────────────────────────
create function pg_temp.linhas(alvo uuid) returns int language sql as
  $$ select count(*)::int from privado.aviso_pedido k where split_part(k.pendencia, ':', 2) = alvo::text $$;
-- Um texto que espera e ficou longe de vencer, com o pedido já gravado.
insert into privado.aviso_pedido (pendencia, desde)
select p.chave, privado.agora() from privado.pendencia_de_aviso('texto', pg_temp.id(34), true) p;
update privado.conteudo_escondido set devolvido_em = privado.agora() where id = pg_temp.id(742);
update privado.conteudo_escondido set apagado_em = privado.agora() where id = pg_temp.id(734);
select is(pg_temp.linhas(pg_temp.id(737)), 2, 'K1: antes da limpeza, a decisão antiga ainda tem a linha dela');
select privado.limpar_avisos_pedidos(500);
select is(pg_temp.linhas(pg_temp.id(737)) || ' ' || pg_temp.desde(737), '1 08-06', 'K2: da decisão antiga a linha sai, e a nova fica');
select is(pg_temp.linhas(pg_temp.id(741)) + pg_temp.linhas(pg_temp.id(32)) + pg_temp.linhas(pg_temp.id(31)), 0, 'K3: o confirmado sai');
select is(pg_temp.linhas(pg_temp.id(742)) + pg_temp.linhas(pg_temp.id(734)), 0, 'K4: o devolvido e o apagado saem');
select is(pg_temp.linhas(pg_temp.id(735)), 1, 'K5: o que ainda espera fica');
select is(pg_temp.linhas(pg_temp.id(34)), 1, 'K6: o que espera e está longe de vencer também fica');
select ok(pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure) like '%privado.limpar_avisos_pedidos(500)%',
  'K7: a limpeza é um passo da rotina diária');

-- ── Quem chama ───────────────────────────────────────────────────────────────
select is((select count(*)::int from unnest(array['privado.avisos_sem_confirmacao()', 'privado.tocar_avisos_sem_confirmacao()',
                                                  'privado.operacao_listar_avisos_sem_confirmacao(uuid,uuid)',
                                                  'privado.operacao_confirmar_aviso_a_mao(text,text,uuid)', 'privado.pendencias_de_aviso()',
                                                  'privado.o_que_segura_o_aviso(uuid)', 'privado.limpar_avisos_pedidos(integer)', 'privado.causa_do_aviso(integer,text)']) f,
                                      unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')), 0,
  'J1: o app não chama nenhuma delas');
-- A lista de ações do registro só ganha a nova: as que já existiam continuam valendo.
select is((select count(*)::int from unnest(array['abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto', 'contestacao',
            'contestacao_respondida', 'ver_original', 'contestacao_aceita', 'reanalise_desfeita', 'confirmar_aviso_a_mao']) a
            where pg_get_constraintdef((select c.oid from pg_constraint c where c.conname = 'equipe_registro_acao')) like '%''' || a || '''%'),
  10, 'J3: o registro aceita todas as ações de antes e a nova');
select ok(position('privado.tocar_avisos_sem_confirmacao()' in prosrc) between 1 and position('privado.tocar()' in prosrc) - 1,
  'J2: o vigia chama o aviso antes do toque de urgência, que segue por último')
  from pg_proc where oid = 'privado.verificar_saude()'::regprocedure;

select throws_ok($$ insert into privado.toque_de_aviso (unico) values (false) $$, '23514', null,
  'J4: o estado do toque é uma linha só');

select * from finish();
rollback;
