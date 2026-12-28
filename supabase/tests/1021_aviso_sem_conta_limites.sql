-- 1021_aviso_sem_conta_limites.sql
--
-- Quando o aviso de quem não tem conta NÃO tira do ar sozinho, e como a equipe é avisada (20261225362000).
--   Conta 3: operação da equipe. 1: dona da casa 51, com as vagas 61 a 65 (61 e 62 com o mesmo texto).
--   11 a 47: profissionais, um por conteúdo, cada um com a sua foto.
--   Os limites deste arquivo são inventados para o teste. Cada bloco anda o relógio para não herdar a contagem do anterior.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1021';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(91);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10210000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-11 12:00:00');

create function pg_temp.nome(n int) returns text language sql immutable as
  $$ select (array['Alfa', 'Bravo', 'Charlie', 'Delta', 'Eco', 'Foxtrote', 'Golfe', 'Hotel', 'India', 'Julieta', 'Quilo', 'Lima', 'Metro',
                   'Neve', 'Oscar', 'Papa', 'Romeu', 'Sierra', 'Tango', 'Uniforme', 'Vitor', 'Xingu', 'Zulu', 'Abacate', 'Buriti',
                   'Cajazeira', 'Damasco', 'Embauba', 'Figueira', 'Guapuruvu', 'Jenipapo', 'Mangaba', 'Murici',
                   'Pequi', 'Sucupira', 'Umbu', 'Cagaita'])[n - 10] || ' Sintetico' $$;
create temp table aviso (k int primary key, r jsonb);
-- `k` é o apelido do aviso; `alvo` é o profissional; `ip` nulo é o aviso sem origem assinada.
create function pg_temp.avisar(k int, alvo int, extra jsonb default '{}', ip text default '189.6.9.9') returns text language plpgsql as $$
declare r jsonb;
begin
  r := privado.notificar_conteudo(jsonb_build_object(
         'nome', 'Quiteria Avisante', 'email', 'a' || k || '@aviso.invalid', 'papel', 'outra_pessoa', 'motivo', 'conteudo_intimo',
         'conteudo', 'foto_perfil', 'relato', 'Relato sintético do aviso ' || k, 'chave', pg_temp.id(9000 + k),
         'perfil_nome', case when alvo is null then 'Ninguém Deste Nome' else pg_temp.nome(alvo) end) || extra, ip);
  delete from aviso a where a.k = avisar.k;
  insert into aviso select avisar.k, r;
  return r ->> 'status';
end $$;
-- O aviso do texto de uma vaga, pelo link dela.
create function pg_temp.avisar_vaga(k int, vaga int, extra jsonb default '{}', ip text default '189.6.9.9') returns text language sql as $$
  select pg_temp.avisar(k, null, jsonb_build_object('conteudo', 'texto_vaga', 'perfil_nome', null,
                                                     'link', 'https://frilabr.com/app/v/' || pg_temp.id(vaga)) || extra, ip)
$$;
create function pg_temp.oc(k int) returns uuid language sql stable as $$ select (r #>> '{corpo,protocolo}')::uuid from aviso where aviso.k = oc.k $$;
create function pg_temp.fez(k int) returns text language sql stable as
  $$ select coalesce((select d.automatico from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(k)), 'nada') $$;
create function pg_temp.foto(n int) returns text language sql stable as
  $$ select estado::text from privado.midia where id = pg_temp.id(500 + n) $$;
create function pg_temp.alertas(prefixo text, k int) returns bigint language sql stable as
  $$ select count(*) from privado.alerta_emitido where codigo = prefixo || left(replace(pg_temp.oc(k)::text, '-', ''), 8) $$;
create function pg_temp.proprios(k int) returns bigint language sql stable as
  $$ select count(*) from privado.alerta_emitido where codigo ~ ('_' || left(replace(pg_temp.oc(k)::text, '-', ''), 8) || '$') $$;
create function pg_temp.juntado(k int) returns boolean language sql stable as
  $$ select juntado from privado.aviso_sem_conta where ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.juntados(variadic ks int[]) returns text language sql stable as
  $$ select string_agg(case when pg_temp.juntado(k) then 'junto' else 'proprio' end, ' ' order by ordem)
       from unnest(ks) with ordinality u (k, ordem) $$;
-- O último alerta deste código que foi para a fila.
create function pg_temp.detalhes(c text) returns jsonb language sql stable as
  $$ select m.message -> 'detalhes' from pgmq.q_email m where m.message ->> 'codigo' = c order by m.msg_id desc limit 1 $$;
create function pg_temp.junto_de_novo() returns jsonb language plpgsql as $$
begin
  delete from privado.alerta_emitido where codigo = 'avisos_sem_conta';
  perform privado.vigiar_avisos_sem_conta();
  return pg_temp.detalhes('avisos_sem_conta');
end $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  execute sql into r;
  return r::text;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
-- A equipe mantém: pede a prévia e confirma com o código dela.
create function pg_temp.manter(k int) returns void language plpgsql as $$
declare v text;
begin
  v := pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L)', pg_temp.oc(k), 'manter', 'Está dentro das regras', pg_temp.id(3)));
  perform privado.operacao_decidir_denuncia(pg_temp.oc(k), 'manter', 'Está dentro das regras', pg_temp.id(3), '{}', v::jsonb ->> 'confirmacao');
end $$;
-- origem, total íntimo, total violência, sem origem seguidos, próprios por hora, vítimas por hora, vítimas por conteúdo
create function pg_temp.limites(o int, i int, v int, s int default 3, p int default 100, vh int default 100, vc int default 100)
returns void language sql as $$
  select privado.mudar_limite_do_aviso(o, i, v, s, p, vh, vc, pg_temp.id(3), 'valores de teste')
$$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1021.invalid',
       now(), now(), false, false
  from unnest(array[1, 3] || array(select generate_series(11, 47))) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta,
       case n when 1 then 'Dona Sintética' when 3 then 'Operadora Sintética' else pg_temp.nome(n) end,
       'p' || n || '@t1021.invalid', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3] || array(select generate_series(11, 47))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 47) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(500 + n), pg_temp.id(n), null, 'profissional', 'foto_perfil', 'perfil/1021-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from generate_series(11, 47) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(51), 'Bar Sintético', '10210000000151', 'food_service', 'Rua Sintética 1021', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(51), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v), pg_temp.id(51), (select id from public.funcao where nome = 'garçom'), '2027-04-12 21:00+00', '2027-04-13 02:00+00',
       'Rua Sintética 1021', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe Sintético', 'Traje sintético',
       obs, 'urgencia', gen_random_uuid(), pg_temp.id(1), '2027-02-10 12:00+00', 'publicada'
  from (values (61, 'Observação igual'), (62, 'Observação igual'), (63, 'Observação três'), (64, 'Observação quatro'), (65, 'Observação cinco')) x (v, obs);
update privado.denuncia_urgente_chave set ligada = true;

-- ── A. Sem a linha de limite, nada sai sozinho; quem grava o limite ───────────
delete from privado.aviso_sem_conta_limite;
select is(pg_temp.avisar(1, 23), '200', 'A1: o aviso entra');
select is(pg_temp.fez(1) || ' ' || pg_temp.foto(23), 'limite aprovada', 'A2: sem limite gravado, nada sai do ar sozinho');
select is(pg_temp.alertas('aviso_segue_no_ar_', 1), 1::bigint, 'A3: e o alerta diz que segue no ar');
select ok(not has_function_privilege('authenticated', 'privado.mudar_limite_do_aviso(integer,integer,integer,integer,integer,integer,integer,uuid,text)', 'execute')
          and not has_table_privilege('authenticated', 'privado.aviso_sem_conta_limite', 'select')
          and not has_table_privilege('authenticated', 'privado.aviso_sem_conta_limite_historico', 'select'), 'A4: o app não lê nem muda o limite');
select is(pg_temp.tenta(format('select privado.mudar_limite_do_aviso(1,1,1,1,1,1,1,%L,%L)', pg_temp.id(11), 'x')), 'sem_permissao operador_id',
          'A5: só a equipe muda o limite');
select is(pg_temp.tenta(format('select privado.mudar_limite_do_aviso(1,1,1,1,1,1,1,%L,%L)', pg_temp.id(3), ' ')), 'campo_obrigatorio motivo',
          'A6: e diz por quê');
create temp table antes as select coalesce(max(id), 0) as id from privado.aviso_sem_conta_limite_historico;
select pg_temp.limites(9, 9, 9);
select pg_temp.limites(2, 3, 2);
select is((select string_agg(h.valores ->> 'por_origem' || ' ' || (h.valores ->> 'operador_id' = pg_temp.id(3)::text)::text, ', ' order by h.id)
             from privado.aviso_sem_conta_limite_historico h, antes where h.id > antes.id), '9 true, 2 true',
          'A7: uma linha de histórico por mudança, com quem mudou');

-- ── B. Por origem ─────────────────────────────────────────────────────────────
select pg_temp.avisar(2, 11, '{}', '189.1.1.1');
select pg_temp.avisar(3, 12, '{}', '189.1.1.1');
select is(pg_temp.fez(2) || ' ' || pg_temp.fez(3), 'escondeu escondeu', 'B1: dentro do limite da origem, sai');
select pg_temp.avisar(4, 13, '{}', '189.1.1.1');
select is(pg_temp.fez(4) || ' ' || pg_temp.foto(13), 'limite aprovada', 'B2: passou do limite da origem, não sai');
select is(pg_temp.alertas('aviso_segue_no_ar_', 4), 1::bigint, 'B3: alerta na hora, dizendo que segue no ar');
select is((select array_agg(k order by k) from jsonb_object_keys((select r -> 'corpo' from aviso where k = 4)) k), array['criada_em', 'protocolo'],
          'B4: o recibo é o mesmo, sem falar de limite');
select ok(privado.denuncia_decidir_ate(pg_temp.oc(4)) = privado.agora() + interval '2 hours', 'B5: com o mesmo prazo');

-- ── C. No total, por motivo ───────────────────────────────────────────────────
select pg_temp.avisar(5, 11, '{}', '189.2.2.2');
select is(pg_temp.fez(5), 'ja_escondido', 'C1: repetir o que já saiu não conta de novo');
select pg_temp.avisar(6, 13, '{}', '189.2.2.2');
select is(pg_temp.fez(6), 'escondeu', 'C2: é o terceiro conteúdo do total');
select pg_temp.avisar(7, 14, '{}', '189.3.3.3');
select is(pg_temp.fez(7), 'limite', 'C3: passou do total do motivo');
select pg_temp.avisar(8, 14, '{"motivo":"violencia_mulher"}', '189.4.4.4');
select pg_temp.avisar(9, 15, '{"motivo":"violencia_mulher"}', '189.4.4.5');
select is(pg_temp.fez(8) || ' ' || pg_temp.fez(9), 'escondeu escondeu', 'C4: o total da violência é à parte');
select pg_temp.avisar(10, 16, '{"motivo":"violencia_mulher"}', '189.4.4.6');
select is(pg_temp.fez(10), 'limite', 'C5: e também tem teto');

-- ── H. Conta conteúdo, e não aviso nem vaga ───────────────────────────────────
select pg_temp.agora('2027-02-13 12:00:00');
select pg_temp.limites(100, 2, 100);
select pg_temp.avisar_vaga(40, 61);
select pg_temp.avisar_vaga(41, 62);
select is(pg_temp.fez(40) || ' ' || pg_temp.fez(41), 'escondeu escondeu', 'H1: duas vagas com o mesmo texto saem');
select pg_temp.avisar(42, 17);
select is(pg_temp.fez(42), 'escondeu', 'H2: e gastaram uma cota só');
select pg_temp.avisar(43, 21);
select is(pg_temp.fez(43), 'limite', 'H3: o terceiro conteúdo passa');

select pg_temp.agora('2027-02-15 12:00:00');
select pg_temp.avisar(44, 22);
select pg_temp.manter(44);
select pg_temp.avisar(45, 22, '{"papel":"vitima"}');
select is(pg_temp.fez(44) || ' ' || pg_temp.fez(45), 'escondeu escondeu', 'H4: o mesmo conteúdo sai duas vezes');
select pg_temp.avisar(46, 24);
select is(pg_temp.fez(46), 'escondeu', 'H5: e gastou uma cota só');

-- ── I. A origem IPv6 conta pelo bloco /64 ─────────────────────────────────────
select pg_temp.agora('2027-02-17 12:00:00');
select pg_temp.limites(1, 100, 100);
select pg_temp.avisar(50, 25, '{}', '2804:14c:1:2::a');
select pg_temp.avisar(51, 26, '{}', '2804:14c:1:2:ffff:1:2:b');
select pg_temp.avisar(52, 27, '{}', '2804:14c:1:3::a');
select is(pg_temp.fez(50) || ' ' || pg_temp.fez(51) || ' ' || pg_temp.fez(52), 'escondeu limite escondeu',
          'I1: endereços do mesmo /64 contam juntos; os de outro, não');

-- ── J. São 24 horas corridas, e não o dia ─────────────────────────────────────
select pg_temp.agora('2027-02-19 23:00:00');
select pg_temp.avisar(53, 28, '{}', '189.7.7.7');
select pg_temp.agora('2027-02-20 03:30:00');
select pg_temp.avisar(54, 29, '{}', '189.7.7.7');
select is(pg_temp.fez(53) || ' ' || pg_temp.fez(54), 'escondeu limite', 'J1: virar o dia não zera a contagem');
select pg_temp.agora('2027-02-20 23:01:00');
select pg_temp.avisar(55, 30, '{}', '189.7.7.7');
select is(pg_temp.fez(55), 'escondeu', 'J2: passadas 24 horas, sai');

-- ── D. Sem a origem assinada ──────────────────────────────────────────────────
select pg_temp.agora('2027-02-22 12:00:00');
select pg_temp.limites(100, 100, 100, 3);
select pg_temp.avisar(11, 31, '{}', null);
select is(pg_temp.fez(11) || ' ' || pg_temp.foto(31), 'sem_origem aprovada', 'D1: sem origem, não sai sozinho');
select is(pg_temp.alertas('aviso_segue_no_ar_', 11), 1::bigint, 'D2: e alerta');
select pg_temp.avisar(12, 32, '{}', null);
select is((select count(*)::int from privado.alerta_emitido where codigo = 'aviso_possivel_defeito_na_pagina'), 0, 'D3: dois seguidos ainda não');
select pg_temp.avisar(13, 33, '{}', null);
select is((select count(*)::int from privado.alerta_emitido where codigo = 'aviso_possivel_defeito_na_pagina'), 1,
          'D4: muitos seguidos sem origem avisam de defeito na página');

-- Escondido por outro aviso: o anterior já não fala de conteúdo no ar.
select is(privado.aviso_no_ar(pg_temp.oc(11)), true, 'K1: o conteúdo do aviso sem origem segue no ar');
select pg_temp.avisar(14, 31);
select is(pg_temp.fez(14) || ' ' || privado.aviso_no_ar(pg_temp.oc(11))::text, 'escondeu false', 'K2: outro aviso o escondeu: não conta mais como no ar');

-- ── E. Depois de a equipe manter ──────────────────────────────────────────────
select pg_temp.agora('2027-02-24 12:00:00');
select pg_temp.avisar(20, 18);
select pg_temp.manter(20);
select is(pg_temp.fez(20) || ' ' || pg_temp.foto(18), 'escondeu aprovada', 'E1: saiu, a equipe manteve e voltou');
select pg_temp.avisar(21, 18, '{"motivo":"violencia_mulher","papel":"vitima"}');
select is(pg_temp.fez(21) || ' ' || pg_temp.foto(18), 'ja_mantido aprovada', 'E2: outro e-mail e outro motivo não tiram o que foi mantido');
select is(pg_temp.alertas('aviso_segue_no_ar_', 21), 1::bigint, 'E3: e o alerta diz que segue no ar');

select pg_temp.avisar(22, 18, '{"papel":"vitima"}');
select is(pg_temp.fez(22) || ' ' || pg_temp.foto(18), 'escondeu ocultada', 'E4: imagem íntima dita pela vítima é fato novo: sai uma vez');
select is(pg_temp.alertas('aviso_fato_novo_', 22), 1::bigint, 'E5: com alerta próprio');
select pg_temp.manter(22);
select pg_temp.avisar(23, 18, '{"papel":"representante","representacao":"advogado"}');
select is(pg_temp.fez(23) || ' ' || pg_temp.foto(18), 'vez_gasta aprovada', 'E6: a vez da vítima é uma só por conteúdo, troque quem trocar o e-mail');
select is(pg_temp.alertas('aviso_segue_no_ar_', 23), 1::bigint, 'E7: e o alerta diz que segue no ar');

select pg_temp.avisar(24, 18, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select is(pg_temp.fez(24) || ' ' || pg_temp.foto(18), 'escondeu ocultada', 'E8: a vez da criança é outra: a da vítima, gasta, não a gasta');
select is((select count(*)::int from privado.aviso_vez z where z.identidade like 'foto|' || pg_temp.id(18) || '|%'), 2, 'E9: no máximo duas por conteúdo');

select pg_temp.avisar(25, 19, '{"papel":"vitima","email":"mesma@aviso.invalid"}');
select pg_temp.manter(25);
select pg_temp.avisar(26, 19, '{"papel":"vitima","email":"MESMA@aviso.invalid"}');
select is(pg_temp.fez(26) || ' ' || pg_temp.foto(19), 'contestacao aprovada', 'E10: quem já tinha avisado como vítima está contestando');
select is(pg_temp.alertas('aviso_segue_no_ar_', 26), 1::bigint, 'E11: alerta na hora');
select ok(privado.denuncia_decidir_ate(pg_temp.oc(26)) <= privado.agora() + interval '24 hours', 'E12: e a pessoa responde em até 24 horas');
select pg_temp.avisar(27, 19, '{"papel":"vitima"}');
select is(pg_temp.fez(27), 'escondeu', 'E13: a contestação não gastou a vez de outra pessoa');

select pg_temp.avisar(28, 20, '{"motivo":"violencia_mulher"}');
select pg_temp.manter(28);
update privado.midia set estado = 'removida' where id = pg_temp.id(520);
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(720), pg_temp.id(20), null, 'profissional', 'foto_perfil', 'perfil/1021-20b.jpg', 'image/jpeg', 1000, 'aprovada');
select pg_temp.avisar(29, 20, '{"motivo":"violencia_mulher"}');
select is(pg_temp.fez(29), 'escondeu', 'E14: conteúdo mudado conta como novo');

-- Vaga diferente da mesma casa é outro conteúdo.
select pg_temp.avisar_vaga(30, 63, '{"papel":"vitima","email":"duas@aviso.invalid"}');
select pg_temp.manter(30);
select pg_temp.avisar_vaga(31, 64);
select pg_temp.manter(31);
select pg_temp.avisar_vaga(32, 64, '{"papel":"vitima","email":"duas@aviso.invalid"}');
select is(pg_temp.fez(30) || ' ' || pg_temp.fez(31) || ' ' || pg_temp.fez(32), 'escondeu escondeu escondeu',
          'E15: a vítima que avisou uma vaga não vira contestação ao avisar outra, já mantida');

-- A idade examinada em qualquer decisão anterior vale para sempre, mesmo que a última decisão não a tenha examinado.
select pg_temp.avisar(33, 16);
select pg_temp.manter(33);
update privado.denuncia_detalhe set vista_em = privado.agora() where ocorrencia_id = pg_temp.oc(33);
select pg_temp.avisar(34, 16, '{"papel":"vitima"}');
select pg_temp.manter(34);
select pg_temp.avisar(35, 16, '{"parece_menor":"sim"}');
select is(pg_temp.fez(34) || ' ' || pg_temp.fez(35) || ' ' || pg_temp.foto(16), 'escondeu ja_mantido aprovada',
          'E16: com a idade já examinada no histórico, quem decide é uma pessoa');
select is(pg_temp.proprios(35) > 0, true, 'E17: e a equipe é avisada');

-- ── L. Texto novo no mesmo perfil ─────────────────────────────────────────────
select pg_temp.agora('2027-02-26 12:00:00');
select pg_temp.limites(0, 100, 100);
update public.profissional set apresentacao = 'Apresentação sintética um' where usuario_id = pg_temp.id(34);
select pg_temp.avisar(60, 34, '{"conteudo":"texto_perfil"}');
select pg_temp.avisar(61, 34, '{"conteudo":"texto_perfil"}');
update public.profissional set apresentacao = 'Apresentação sintética dois' where usuario_id = pg_temp.id(34);
select pg_temp.avisar(62, 34, '{"conteudo":"texto_perfil"}');
select is(pg_temp.juntados(60, 61, 62), 'proprio junto proprio', 'L1: a repetição se junta; o texto novo tem alerta próprio');
select is(pg_temp.alertas('aviso_segue_no_ar_', 62), 1::bigint, 'L2: na hora');
select is(privado.aviso_no_ar(pg_temp.oc(60))::text || ' ' || privado.aviso_no_ar(pg_temp.oc(62))::text, 'true true',
          'L3: trocar o texto não encerra o caso antigo: sem decisão, ele segue à vista');

-- ── M. A criança no ar volta a ser lembrada ───────────────────────────────────
create temp table marca as select pg_temp.junto_de_novo() as d;
select pg_temp.avisar(63, 35, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select ok((select d.separada_em is not null and d.automatico = 'limite' from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(63)),
          'M1: caso separado, e o conteúdo ficou no ar');
select is((select (pg_temp.junto_de_novo() ->> 'no_ar')::int - (d ->> 'no_ar')::int from marca), 1, 'M2: o alerta junto o conta enquanto segue no ar');

-- ── N. Teto de alertas próprios por hora ──────────────────────────────────────
select pg_temp.agora('2027-02-28 12:00:00');
select pg_temp.limites(0, 100, 100, 3, 2);
select pg_temp.avisar(70, 36, '{"parece_menor":"sim","relato":"texto variado um"}');
select pg_temp.avisar(71, 37, '{"parece_menor":"sim","relato":"texto variado dois"}');
select pg_temp.avisar(72, 38, '{"parece_menor":"sim","relato":"texto variado três"}');
select pg_temp.avisar(73, 36, '{"parece_menor":"sim","relato":"texto variado quatro"}');
select is(pg_temp.juntados(70, 71, 72, 73), 'proprio proprio junto junto', 'N1: passado o teto da hora, vai tudo no alerta junto');
select is(pg_temp.proprios(72) + pg_temp.proprios(73), 0::bigint, 'N2: sem alerta próprio');
select is((select d ->> 'equipe_pendente' from privado.dados_do_email(pg_temp.oc(72)) d), 'false', 'N3: nem e-mail próprio à equipe');
update privado.denuncia_urgente_chave set ligada = false;
select pg_temp.agora('2027-02-28 14:00:00');
select pg_temp.avisar(74, 39);
select pg_temp.avisar(75, 40);
select pg_temp.avisar(76, 41);
select is(pg_temp.juntados(74, 75, 76), 'proprio proprio junto', 'N4: com a chave desligada, o mesmo teto');
update privado.denuncia_urgente_chave set ligada = true;

-- ── O. A vítima com o conteúdo no ar ──────────────────────────────────────────
select pg_temp.agora('2027-03-02 12:00:00');
select pg_temp.limites(0, 100, 100, 3, 0, 2, 2);
select pg_temp.avisar(80, 42);
select pg_temp.avisar(81, 42, '{"papel":"vitima"}');
select is(pg_temp.juntados(80, 81), 'junto proprio', 'O1: o aviso falso antes não deixa o da vítima só no junto');
select pg_temp.avisar(82, 42, '{"papel":"representante","representacao":"advogado"}');
select pg_temp.avisar(83, 42, '{"papel":"vitima"}');
select is(pg_temp.juntados(82, 83), 'proprio junto', 'O2: há um teto por conteúdo');
select is((select count(*)::int from privado.alerta_emitido where codigo = 'avisos_de_vitimas'), 0, 'O3: que não manda o alerta das vítimas');
select pg_temp.avisar(84, 43, '{"papel":"vitima"}');
select is(pg_temp.juntado(84), true, 'O4: passado o teto das vítimas na hora, vai no junto');
select is((select count(*)::int from privado.alerta_emitido where codigo = 'avisos_de_vitimas'), 1, 'O5: e o junto das vítimas sai na hora');
select ok((pg_temp.detalhes('avisos_de_vitimas') ->> 'valor')::int >= 1
          and pg_temp.detalhes('avisos_de_vitimas') ->> 'prazo' ~ '^[0-9]{2}/[0-9]{2} [0-9]{2}:[0-9]{2}$',
          'O6: com quantas vítimas esperam e o prazo mais próximo');

-- ── F. O alerta junto ─────────────────────────────────────────────────────────
select pg_temp.agora('2027-03-04 12:00:00');
select pg_temp.limites(100, 100, 100);
select pg_temp.avisar(90, null);
select is(pg_temp.juntado(90)::text || ' ' || pg_temp.alertas('denuncia_urgente_', 90), 'false 1', 'F1: o primeiro no ar tem alerta próprio');
select pg_temp.avisar(91, null);
select is(pg_temp.juntado(91)::text || ' ' || pg_temp.proprios(91), 'true 0', 'F2: a repetição não tem alerta próprio');
select is((select d ->> 'equipe_pendente' from privado.dados_do_email(pg_temp.oc(91)) d), 'false', 'F3: nem e-mail próprio à equipe');
select pg_temp.avisar(92, null, '{"papel":"vitima"}');
select is(pg_temp.juntado(92), false, 'F4: a vítima que fala dele pela primeira vez é fato novo, com alerta próprio');

delete from privado.alerta_emitido where codigo = 'avisos_sem_conta';
select is(privado.vigiar_avisos_sem_conta(), 1, 'F5: um alerta só para os que esperam');
select ok((select (d ->> 'valor')::int >= (d ->> 'no_ar')::int and (d ->> 'no_ar')::int >= (d ->> 'vitimas')::int and (d ->> 'vitimas')::int > 0
                  and d ->> 'prazo' ~ '^[0-9]{2}/[0-9]{2} [0-9]{2}:[0-9]{2}$' from pg_temp.detalhes('avisos_sem_conta') d),
          'F6: com quantos casos, quantos no ar, quantos de vítima e o prazo mais próximo');
select is(privado.vigiar_avisos_sem_conta(), 0, 'F7: no máximo um por hora');
select pg_temp.agora('2027-03-04 13:01:00');
select is(privado.vigiar_avisos_sem_conta(), 1, 'F8: e repete enquanto houver conteúdo no ar sem decisão');

-- ── R. Trocar o conteúdo não cala o alerta ────────────────────────────────────
select pg_temp.agora('2027-03-06 12:00:00');
select pg_temp.limites(0, 100, 100);
update public.profissional set apresentacao = 'Texto de antes' where usuario_id = pg_temp.id(44);
select pg_temp.avisar(100, 44, '{"conteudo":"texto_perfil"}');
update public.profissional set cursos = array['Curso sintético'] where usuario_id = pg_temp.id(44);
select is(privado.aviso_no_ar(pg_temp.oc(100)), true, 'R1: mudar os cursos não encerra o caso');
select pg_temp.avisar(101, 45);
update privado.midia set estado = 'removida' where id = pg_temp.id(545);
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(745), pg_temp.id(45), null, 'profissional', 'foto_perfil', 'perfil/1021-45b.jpg', 'image/jpeg', 1000, 'aprovada');
select is(privado.aviso_no_ar(pg_temp.oc(101)), true, 'R2: reenviar a foto não encerra o caso');
update public.profissional set apresentacao = null, cursos = null where usuario_id = pg_temp.id(44);
select is(privado.aviso_no_ar(pg_temp.oc(100)), false, 'R3: sem nada daquele tipo visível, sai do alerta');
create temp table antes_de_decidir as select (pg_temp.junto_de_novo() ->> 'valor')::int as n;
select pg_temp.manter(101);
select is((select n from antes_de_decidir) - (pg_temp.junto_de_novo() ->> 'valor')::int, 1, 'R4: a decisão encerra o caso no alerta');

-- ── S. Conteúdo que muda enquanto o aviso espera ──────────────────────────────
-- Com a chave desligada o aviso guarda de que conteúdo fala; o conteúdo muda antes de o esconder ler com a trava na mão.
select pg_temp.limites(100, 100, 100);
update privado.denuncia_urgente_chave set ligada = false;
update public.profissional set apresentacao = 'Primeiro texto' where usuario_id = pg_temp.id(46);
select pg_temp.avisar(102, 46, '{"conteudo":"texto_perfil"}');
update public.profissional set apresentacao = 'Segundo texto' where usuario_id = pg_temp.id(46);
select pg_temp.avisar(103, 47);
update privado.midia set estado = 'removida' where id = pg_temp.id(547);
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(747), pg_temp.id(47), null, 'profissional', 'foto_perfil', 'perfil/1021-47b.jpg', 'image/jpeg', 1000, 'aprovada');
select pg_temp.avisar_vaga(104, 65);
update public.vaga set observacoes = 'Observação trocada' where id = pg_temp.id(65);
update privado.denuncia_urgente_chave set ligada = true;
select is(privado.esconder_pelo_aviso(pg_temp.oc(102)) || ' ' || (select apresentacao from public.profissional where usuario_id = pg_temp.id(46)),
          'falhou Segundo texto', 'S1: o texto trocado na espera não sai sozinho');
select is(privado.esconder_pelo_aviso(pg_temp.oc(103)) || ' ' || (select estado::text from privado.midia where id = pg_temp.id(747)),
          'falhou aprovada', 'S2: nem a foto trocada');
select is(privado.esconder_pelo_aviso(pg_temp.oc(104)) || ' ' || (select observacoes from public.vaga where id = pg_temp.id(65)),
          'falhou Observação trocada', 'S3: nem o texto da vaga');

-- ── T. O junto das vítimas não olha caso a caso ───────────────────────────────
select pg_temp.agora('2027-03-08 12:00:00');
select pg_temp.limites(0, 100, 100, 3, 100, 0, 100);
create temp sequence chamadas;
-- Conta as vezes que o "no ar" é perguntado durante o pedido: uma, a do próprio aviso.
create or replace function privado.aviso_no_ar(p_ocorrencia uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  perform nextval('pg_temp.chamadas');
  return true;
end $$;
delete from privado.alerta_emitido where codigo = 'avisos_de_vitimas';
select pg_temp.avisar(105, 42, '{"papel":"vitima"}');
select is(currval('chamadas'), 1::bigint, 'T1: com muitos casos abertos, o pedido pergunta só pelo seu');
create temp table um as select (pg_temp.detalhes('avisos_de_vitimas') ->> 'valor')::int as n;
delete from privado.alerta_emitido where codigo = 'avisos_de_vitimas';
select pg_temp.avisar(106, 43, '{"papel":"vitima"}');
select is((pg_temp.detalhes('avisos_de_vitimas') ->> 'valor')::int - (select n from um), 1, 'T2: e a conta das vítimas anda de um em um');
select ok(pg_temp.detalhes('avisos_de_vitimas') ->> 'prazo' ~ '^[0-9]{2}/[0-9]{2} [0-9]{2}:[0-9]{2}$', 'T3: com o prazo mais próximo');

-- ── Q. O que as tabelas recusam, mesmo por gravação direta ────────────────────
select throws_ok('update privado.aviso_sem_conta_limite set por_origem = -1', '23514', null, 'Q1: o limite por origem não desce disso');
select throws_ok('update privado.aviso_sem_conta_limite set total_intimo = -1', '23514', null, 'Q2: o total da imagem íntima não desce disso');
select throws_ok('update privado.aviso_sem_conta_limite set total_violencia = -1', '23514', null, 'Q3: o total da violência não desce disso');
select throws_ok('update privado.aviso_sem_conta_limite set sem_origem_seguidos = 0', '23514', null, 'Q4: os seguidos sem origem não desce disso');
select throws_ok('update privado.aviso_sem_conta_limite set proprios_por_hora = -1', '23514', null, 'Q5: o teto dos alertas próprios não desce disso');
select throws_ok('update privado.aviso_sem_conta_limite set vitimas_por_hora = -1', '23514', null, 'Q6: o teto das vítimas por hora não desce disso');
select throws_ok('update privado.aviso_sem_conta_limite set vitimas_por_conteudo = -1', '23514', null, 'Q7: o teto das vítimas por conteúdo não desce disso');
select throws_ok('update privado.aviso_sem_conta_limite set unica = false', '23514', null, 'Q8: os limites são uma linha só');
select throws_ok($$insert into privado.aviso_vez (identidade, tipo) values ('sintetica', 'outra')$$, '23514', null,
                 'Q9: a vez é de vítima ou de criança');

-- ── G. A rotina de sempre ─────────────────────────────────────────────────────
delete from privado.alerta_emitido where codigo in ('avisos_sem_conta', 'denuncia_urgente_aberta');
select privado.verificar_saude();
select is((select string_agg(codigo, ' ' order by codigo) from privado.alerta_emitido where codigo in ('avisos_sem_conta', 'denuncia_urgente_aberta')),
          'avisos_sem_conta', 'G1: a rotina repete o alerta dos avisos, e não o conta de novo como denúncia de conta');

select * from finish();
rollback;
