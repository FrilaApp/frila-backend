-- 1021_aviso_sem_conta_limites.sql
--
-- Quando o aviso de quem não tem conta NÃO tira do ar sozinho, e como a equipe é avisada (20261225362000).
--   Conta 3: operação da equipe. 11 a 23: profissionais, um por conteúdo, cada um com a sua foto.
--   Os limites deste arquivo são inventados para o teste.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1021';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(48);
alter table public.ocorrencia alter column criada_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10210000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-11 12:00:00');

create function pg_temp.nome(n int) returns text language sql immutable as
  $$ select (array['Alfa', 'Bravo', 'Charlie', 'Delta', 'Eco', 'Foxtrote', 'Golfe', 'Hotel', 'India', 'Julieta', 'Quilo', 'Lima', 'Metro'])[n - 10]
            || ' Sintetico' $$;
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
create function pg_temp.oc(k int) returns uuid language sql stable as $$ select (r #>> '{corpo,protocolo}')::uuid from aviso where aviso.k = oc.k $$;
create function pg_temp.fez(k int) returns text language sql stable as
  $$ select coalesce((select d.automatico from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(k)), 'nada') $$;
create function pg_temp.foto(n int) returns text language sql stable as
  $$ select estado::text from privado.midia where id = pg_temp.id(500 + n) $$;
create function pg_temp.alertas(prefixo text, k int) returns bigint language sql stable as
  $$ select count(*) from privado.alerta_emitido where codigo = prefixo || left(replace(pg_temp.oc(k)::text, '-', ''), 8) $$;
create function pg_temp.juntado(k int) returns boolean language sql stable as
  $$ select juntado from privado.aviso_sem_conta where ocorrencia_id = pg_temp.oc(k) $$;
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
  v := pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L)', pg_temp.oc(k), 'manter', 'A foto está dentro das regras', pg_temp.id(3)));
  perform privado.operacao_decidir_denuncia(pg_temp.oc(k), 'manter', 'A foto está dentro das regras', pg_temp.id(3), '{}', v::jsonb ->> 'confirmacao');
end $$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1021.invalid',
       now(), now(), false, false
  from unnest(array[3] || array(select generate_series(11, 23))) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', case when n = 3 then 'Operadora Sintética' else pg_temp.nome(n) end, 'p' || n || '@t1021.invalid',
       '1990-01-01', '2026-11-13', now()
  from unnest(array[3] || array(select generate_series(11, 23))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 23) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(500 + n), pg_temp.id(n), null, 'profissional', 'foto_perfil', 'perfil/1021-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from generate_series(11, 23) n;
update privado.denuncia_urgente_chave set ligada = true;

-- ── A. Sem a linha de limite, nada sai sozinho ────────────────────────────────
delete from privado.aviso_sem_conta_limite;
select is(pg_temp.avisar(1, 23), '200', 'A1: o aviso entra');
select is(pg_temp.fez(1) || ' ' || pg_temp.foto(23), 'limite aprovada', 'A2: sem limite gravado, nada sai do ar sozinho');
select is(pg_temp.alertas('aviso_segue_no_ar_', 1), 1::bigint, 'A3: e o alerta diz que segue no ar');
select ok(not has_function_privilege('authenticated', 'privado.mudar_limite_do_aviso(integer,integer,integer,integer,text)', 'execute')
          and not has_table_privilege('authenticated', 'privado.aviso_sem_conta_limite', 'select'), 'A4: o app não lê nem muda o limite');
select privado.mudar_limite_do_aviso(2, 3, 2, 3, 'valores de teste');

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

-- ── C. No total, por motivo, contando conteúdo ────────────────────────────────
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

-- ── D. Sem a origem assinada ──────────────────────────────────────────────────
select privado.mudar_limite_do_aviso(100, 100, 100, 3, 'valores de teste');
select pg_temp.avisar(11, 17, '{}', null);
select is(pg_temp.fez(11) || ' ' || pg_temp.foto(17), 'sem_origem aprovada', 'D1: sem origem, não sai sozinho');
select is(pg_temp.alertas('aviso_segue_no_ar_', 11), 1::bigint, 'D2: e alerta');
select pg_temp.avisar(12, 21, '{}', null);
select is((select count(*)::int from privado.alerta_emitido where codigo = 'aviso_possivel_defeito_na_pagina'), 0, 'D3: dois seguidos ainda não');
select pg_temp.avisar(13, 22, '{}', null);
select is((select count(*)::int from privado.alerta_emitido where codigo = 'aviso_possivel_defeito_na_pagina'), 1,
          'D4: muitos seguidos sem origem avisam de defeito na página');

-- ── E. Depois de a equipe manter ──────────────────────────────────────────────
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
select is((select count(*)::int from privado.aviso_vez z where z.referencia = pg_temp.id(518)), 2, 'E9: no máximo duas por conteúdo');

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

select pg_temp.avisar(33, 16);
select pg_temp.manter(33);
-- A equipe já tinha olhado a idade neste caso.
update privado.denuncia_detalhe set vista_em = privado.agora() where ocorrencia_id = pg_temp.oc(33);
select pg_temp.avisar(34, 16, '{"parece_menor":"sim"}');
select is(pg_temp.fez(34) || ' ' || pg_temp.foto(16), 'ja_mantido aprovada', 'E15: com a idade já examinada, quem decide é uma pessoa');
select is(pg_temp.alertas('aviso_segue_no_ar_', 34) + pg_temp.alertas('caso_separado_', 34) > 0, true, 'E16: e a equipe é avisada');

-- ── F. O alerta junto ─────────────────────────────────────────────────────────
select pg_temp.avisar(30, null);
select is(pg_temp.juntado(30)::text || ' ' || pg_temp.alertas('denuncia_urgente_', 30), 'false 1', 'F1: o primeiro no ar tem alerta próprio');
select pg_temp.avisar(31, null);
select is(pg_temp.juntado(31)::text || ' ' || (pg_temp.alertas('denuncia_urgente_', 31) + pg_temp.alertas('aviso_segue_no_ar_', 31)), 'true 0',
          'F2: a repetição não tem alerta próprio');
select is((select d ->> 'equipe_pendente' from privado.dados_do_email(pg_temp.oc(31)) d), 'false', 'F3: nem e-mail próprio à equipe');
select pg_temp.avisar(32, null, '{"papel":"vitima"}');
select is(pg_temp.juntado(32), false, 'F4: a vítima que fala dele pela primeira vez é fato novo, com alerta próprio');

delete from privado.alerta_emitido where codigo = 'avisos_sem_conta';
select is(privado.vigiar_avisos_sem_conta(), 1, 'F5: um alerta só para os que esperam');
select ok((select (m.message #>> '{detalhes,valor}')::int >= (m.message #>> '{detalhes,no_ar}')::int
                  and (m.message #>> '{detalhes,no_ar}')::int > 0 and m.message #>> '{detalhes,prazo}' ~ '^[0-9]{2}/[0-9]{2} [0-9]{2}:[0-9]{2}$'
             from pgmq.q_email m where m.message ->> 'codigo' = 'avisos_sem_conta' order by m.msg_id desc limit 1),
          'F6: com quantos casos, quantos no ar e o prazo mais próximo');
select is(privado.vigiar_avisos_sem_conta(), 0, 'F7: no máximo um por hora');
select pg_temp.agora('2027-02-11 13:01:00');
select is(privado.vigiar_avisos_sem_conta(), 1, 'F8: e repete enquanto houver conteúdo no ar sem decisão');

-- ── G. A rotina de sempre ─────────────────────────────────────────────────────
delete from privado.alerta_emitido where codigo in ('avisos_sem_conta', 'denuncia_urgente_aberta');
select privado.verificar_saude();
select is((select string_agg(codigo, ' ' order by codigo) from privado.alerta_emitido where codigo in ('avisos_sem_conta', 'denuncia_urgente_aberta')),
          'avisos_sem_conta', 'G1: a rotina repete o alerta dos avisos, e não o conta de novo como denúncia de conta');

select * from finish();
rollback;
