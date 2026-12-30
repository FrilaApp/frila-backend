-- 1023_guarda_de_caso_com_menor.sql
--
-- A marca do caso com criança ou adolescente e a espera pela decisão sobre o aviso a quem publicou (20261225370000 e 20261225370500), e a guarda dos registros de quem publicou (20261225372000).
-- Nenhum registro de acesso é lido: só a guarda.
--   Conta 3: operação da equipe. 11 a 18: profissionais, cada um com a sua foto; 19 a 26 para os ajustes (20261225372500). Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1023';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(160);
alter table public.ocorrencia alter column criada_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10230000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-11 12:00:00');

create function pg_temp.nome(n int) returns text language sql immutable as
  $$ select (array['Alfa', 'Bravo', 'Charlie', 'Delta', 'Eco', 'Foxtrote', 'Golfe', 'Hotel', 'India', 'Julieta', 'Quilo', 'Lima', 'Mike', 'Novembro', 'Oscar', 'Papa', 'Romeu', 'Sierra', 'Tango', 'Uniforme', 'Victor', 'Whisky', 'Xingu', 'Yankee', 'Zulu', 'Amora', 'Brisa', 'Cedro', 'Duna', 'Faisca', 'Gralha', 'Hera', 'Ipe', 'Jade', 'Kiwi', 'Lirio', 'Manga', 'Nuvem', 'Orvalho', 'Pinho'])[n - 10] || ' Sintetico' $$;
create temp table aviso (k int primary key, r jsonb);
create function pg_temp.avisar(k int, alvo int, extra jsonb default '{}', ip text default '189.6.9.9') returns text language plpgsql as $$
declare r jsonb;
begin
  r := privado.notificar_conteudo(jsonb_build_object(
         'nome', 'Quiteria Avisante', 'email', 'a' || k || '@aviso.invalid', 'papel', 'outra_pessoa', 'motivo', 'conteudo_intimo',
         'conteudo', 'foto_perfil', 'relato', 'Relato sintético do aviso ' || k, 'chave', pg_temp.id(9000 + k),
         'perfil_nome', case when alvo is null then 'Ninguém Deste Nome' else pg_temp.nome(alvo) end) || extra, ip);
  insert into aviso values (k, r);
  return r ->> 'status';
end $$;
create function pg_temp.oc(k int) returns uuid language sql stable as $$ select (r #>> '{corpo,protocolo}')::uuid from aviso where aviso.k = oc.k $$;
create function pg_temp.escondido(k int) returns uuid language sql stable as
  $$ select escondido_id from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  execute sql into r;
  return r::text;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1023.invalid',
       now(), now(), false, false
  from unnest(array[3] || array(select generate_series(11, 50))) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', case when n = 3 then 'Operadora Sintética' else pg_temp.nome(n) end, 'p' || n || '@t1023.invalid',
       '1990-01-01', '2026-11-13', now()
  from unnest(array[3] || array(select generate_series(11, 50))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(1070), 'Casa Sintética 1023', '10230000001070', 'food_service', 'Rua Sintética 1023', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 50) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(500 + n), pg_temp.id(n), null, 'profissional', 'foto_perfil', 'perfil/1023-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from generate_series(11, 50) n;
update privado.denuncia_urgente_chave set ligada = true;
select privado.mudar_limite_do_aviso(100, 100, 100, 100, 100, 100, 100, pg_temp.id(3), 'valores de teste');
-- A quem publicou: o que sairia agora, dos pedidos que estão na fila. "-" é nada.
create function pg_temp.a_quem_publicou(k int) returns text language sql as $$
  select coalesce(string_agg(distinct x.modelo, ',' order by x.modelo), '-')
    from (select privado.dados_do_email_da_decisao(m.message ->> 'tipo', pg_temp.escondido(k)) ->> 'modelo' as modelo
            from pgmq.q_email m where m.message ->> 'escondido_id' = pg_temp.escondido(k)::text) x
$$;
create function pg_temp.marcar(k int, marca text, aviso text default null) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_marcar_menor(%L, %L, %L, %L, %L)', pg_temp.oc(k), marca, 'Olhado pela equipe', pg_temp.id(3),
                                 coalesce(aviso, case when marca = 'sem_indicio' then 'foto' end))) $$;
create function pg_temp.avisado(k int, decisao text) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_decidir_aviso_menor(%L, %L, %L, %L)', pg_temp.oc(k), decisao, 'Decisão registrada pela equipe', pg_temp.id(3))) $$;
create function pg_temp.separada(k int) returns boolean language sql as $$ select privado.denuncia_separada(pg_temp.oc(k)) $$;
create function pg_temp.marca(k int) returns text language sql as $$ select marca from privado.guarda_menor where ocorrencia_id = pg_temp.oc(k) $$;

select pg_temp.avisar(1, 11, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.avisar(2, 12, '{"parece_menor":"sim"}');
select pg_temp.avisar(3, 13, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.avisar(4, 14, '{"motivo":"violencia_mulher","parece_menor":"nao"}');
select pg_temp.avisar(5, 15, '{"motivo":"violencia_mulher","parece_menor":"sim"}');

select is(pg_temp.marcar(4, 'indicio'), 'caso_nao_separado -', 'B1: a marca é do caso separado');
select is(pg_temp.marcar(2, 'sem_indicio'), 'use_indicio -', 'B2: imagem íntima não tem a saída sem indício');
select is(pg_temp.a_quem_publicou(1), '-', 'B3: separado, nada sai a quem publicou');
select ok(pg_temp.marcar(1, 'sem_indicio') like '%sem_indicio%', 'B4: sem indício');
select ok((select e.decisao = 'retirar' and e.regra_aplicada = 'crianca' and e.decisao_motivo = 'aparece na foto uma criança ou um adolescente'
             from privado.conteudo_escondido e where e.id = pg_temp.escondido(1))
          and (select o.resolvido_em is not null from public.ocorrencia o where o.id = pg_temp.oc(1)), 'B5: a foto é retirada, com o motivo aprovado');
select is(pg_temp.a_quem_publicou(1), '-', 'B6: e quem publicou não recebe nada, nem o "escondemos"');
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc(1)), null::jsonb, 'B7: nem quem avisou');
-- O envio já leu o que estava na fila e arquivou sem mandar nada: o que sair agora tem de ser pedido de novo.
delete from pgmq.q_email;
select ok(pg_temp.avisado(1, 'nao_comunicar') like '%solto%', 'B8: decidido não comunicar');
select is(pg_temp.a_quem_publicou(1), 'retirado', 'B9: sai só o aviso da retirada');
select ok(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc(1)) ->> 'modelo' = 'denuncia_retirado'
          and (select count(*) = 1 from pgmq.q_email m where m.message ->> 'tipo' = 'decisao_denuncia' and m.message ->> 'ocorrencia_id' = pg_temp.oc(1)::text), 'B10: também a quem avisou');
select privado.registrar_email_da_decisao('decisao_conteudo', pg_temp.escondido(1));
select is(pg_temp.a_quem_publicou(1), '-', 'B11: uma vez só');
select is(pg_temp.avisado(1, 'nao_comunicar'), 'sem_aviso_esperando -', 'B12: decidido, não se decide de novo');

select pg_temp.marcar(3, 'sem_indicio');
create function pg_temp.liberar(k int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_liberar_com_regra(%L, %L, %L, %L)', pg_temp.oc(k), 'Liberado pela equipe', pg_temp.id(3), 'sem-retirada')) $$;
select is(pg_temp.liberar(3), 'caso_com_marca -', 'C0: o "liberar" não solta quem espera a decisão');
select pg_temp.avisado(3, 'comunicar');
select ok(pg_temp.marca(3) = 'indicio' and pg_temp.separada(3) and pg_temp.a_quem_publicou(3) = '-', 'C1: comunicar vira indício, e o aviso segue preso');
select is(pg_temp.marcar(3, 'nao_menor'), 'conteudo_ja_decidido -', 'C2: depois da retirada, só se sobe');
select is(pg_temp.liberar(3), 'caso_com_marca -', 'C3: nem o caso com indício');
select ok(pg_temp.separada(3) and pg_temp.a_quem_publicou(3) = '-', 'C4: e nada sai a quem publicou');
select pg_temp.marcar(5, 'nao_menor');
select ok(not pg_temp.separada(5) and pg_temp.marca(5) = 'nao_menor', 'D1: não é menor libera o caso');

select pg_temp.agora('2027-02-13 12:00:00');
select pg_temp.avisar(6, 16, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.avisar(7, 17, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(6, 'sem_indicio');
create function pg_temp.codigo(k int) returns text language sql as
  $$ select 'caso_separado_prazo_' || left(replace(pg_temp.oc(k)::text, '-', ''), 8) $$;
create function pg_temp.alertas(c text) returns bigint language sql as $$ select count(*) from pgmq.q_email m where m.message ->> 'codigo' = c $$;
select pg_temp.agora('2027-02-13 23:00:00');
select privado.vigiar_guarda_menor();
select is(pg_temp.alertas(pg_temp.codigo(6)), 0::bigint, 'E1: antes de 12 horas, nada');
select pg_temp.agora('2027-02-14 00:10:00');
select privado.vigiar_guarda_menor();
select pg_temp.agora('2027-02-14 03:00:00');
select privado.vigiar_guarda_menor();
select is(pg_temp.alertas(pg_temp.codigo(6)), 1::bigint, 'E2: às 12 horas, um');
select pg_temp.agora('2027-02-14 13:00:00');
select privado.vigiar_guarda_menor();
select ok(pg_temp.alertas(pg_temp.codigo(6)) = 2 and pg_temp.a_quem_publicou(6) = '-', 'E3: depois de 24 horas repete, e nada sai sozinho');
select pg_temp.agora('2027-02-15 00:00:00');
select privado.vigiar_guarda_menor();
select is(pg_temp.alertas('caso_separado_sem_marca'), 2::bigint, 'E4: o sem marca, um por dia');
select ok(not has_function_privilege('authenticated', 'privado.operacao_marcar_menor(uuid, text, text, uuid, text)', 'execute')
          and not has_function_privilege('authenticated', 'privado.operacao_decidir_aviso_menor(uuid, text, text, uuid)', 'execute'), 'F1: o app não marca');

-- ── G. Comunicado, validado e o fim da guarda ─────────────────────────────────
select pg_temp.agora('2027-03-01 12:00:00');
create function pg_temp.comunicado(k int, em date) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_registrar_comunicacao(%L, %L, %L, %L)', pg_temp.oc(k), em, 'Formulário da autoridade', pg_temp.id(3))) $$;
create function pg_temp.validado(k int, em date) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_registrar_validacao(%L, %L, %L)', pg_temp.oc(k), em, pg_temp.id(3))) $$;
create function pg_temp.presa(k int) returns boolean language sql as $$ select privado.aviso_sem_conta_guardado(pg_temp.oc(k)) $$;
-- 3 (já retirada, no comunicar), 6 e 7: indício. 6 valida tarde, 7 nunca.
select is(pg_temp.comunicado(1, '2027-03-01'), 'sem_indicio_a_comunicar -', 'G1: sem indício não há o que comunicar');
select is(pg_temp.validado(3, '2027-03-01'), 'sem_comunicacao_a_validar -', 'G2: nem se valida antes de comunicar');
select pg_temp.avisado(6, 'comunicar');
select pg_temp.marcar(7, 'indicio');
delete from privado.alerta_emitido where codigo like 'caso_separado_comunicar_%';
select privado.vigiar_guarda_menor();
select is((select count(distinct m.message ->> 'codigo')::int from pgmq.q_email m where m.message ->> 'codigo' like 'caso_separado_comunicar_%'), 3, 'G3: indício sem comunicar avisa a equipe');
select pg_temp.comunicado(3, '2027-03-01');
select pg_temp.comunicado(6, '2027-03-01');
select pg_temp.comunicado(7, '2027-03-01');
select pg_temp.validado(3, '2027-03-01');
select is(pg_temp.marcar(7, 'nao_menor'), 'conteudo_ja_decidido -', 'G17: comunicado, a marca não desce');
select pg_temp.avisar(9, 18, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(9, 'indicio');
select pg_temp.comunicado(9, '2027-03-01');
select ok(pg_temp.validado(9, '2027-03-01') like '%2027-09-01%', 'G4: validado cedo, a guarda vai até 6 meses depois da comunicação');
select ok((select o.resolvido_em is not null from public.ocorrencia o where o.id = pg_temp.oc(9))
          and (select e.decisao = 'retirar' from privado.conteudo_escondido e where e.id = pg_temp.escondido(9)), 'G5: o conteúdo é retirado e o caso encerrado');
select is(privado.dados_do_email_da_decisao('decisao_conteudo', pg_temp.escondido(9)), null::jsonb, 'G6: sem avisar ninguém');
select ok(pg_temp.presa(9) and pg_temp.oc(9) in (select caso from privado.casos_em_apuracao()), 'G7: encerrado, segue guardado');
-- Quem publicou exclui a conta no meio: o nome e o e-mail vão para a guarda.
select privado.excluir_conta(pg_temp.id(17));
select is((select string_agg(g.origem, ',' order by g.origem) from privado.guarda_da_apuracao g where g.origem_id = pg_temp.id(17)),
          'email,nome', 'G8: nome e e-mail de quem publicou ficam guardados');
select pg_temp.agora('2027-09-02 12:00:00');
select ok(not pg_temp.presa(9) and pg_temp.oc(9) not in (select caso from privado.casos_em_apuracao()), 'G9: passado o fim, solta');
select ok(pg_temp.presa(7), 'G10: sem validação, nunca solta');
select pg_temp.validado(6, '2027-09-02');
select ok(pg_temp.presa(6), 'G11: validado tarde, segura o dia da validação');
select pg_temp.agora('2027-09-03 12:00:00');
select ok(not pg_temp.presa(6), 'G12: e solta no dia seguinte');
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('ocorrencia', pg_temp.oc(9), 'Ofício sintético 1', array['ocorrencia'], pg_temp.id(3));
select ok(pg_temp.presa(9), 'G13: com ordem de autoridade por cima, segue guardado');
select pg_temp.agora('2028-04-01 12:00:00');
select privado.expurgar_avisos_sem_conta();
select ok((select s.email is null from privado.aviso_sem_conta s where s.ocorrencia_id = pg_temp.oc(6))
          and (select s.email is not null from privado.aviso_sem_conta s where s.ocorrencia_id = pg_temp.oc(7))
          and (select s.email is not null from privado.aviso_sem_conta s where s.ocorrencia_id = pg_temp.oc(9)),
          'G14: a limpeza apaga o que acabou e deixa o sem validação e o com ordem');
select ok(not has_function_privilege('authenticated', 'privado.operacao_registrar_comunicacao(uuid, date, text, uuid)', 'execute')
          and not has_function_privilege('authenticated', 'privado.operacao_registrar_validacao(uuid, date, uuid)', 'execute'), 'G15: o app não registra');
select is(pg_temp.validado(9, '2027-03-02'), 'sem_comunicacao_a_validar -', 'G16: validado não se valida de novo');

-- ── H. A guarda dos registros de quem publicou ────────────────────────────────
select pg_temp.agora('2028-05-01 12:00:00');
select privado.vigiar_guarda_menor();
create function pg_temp.guarda(conta int) returns text language sql as $$
  select coalesce(string_agg(to_char(g.ate at time zone 'America/Sao_Paulo', 'YYYY-MM-DD'), ',' order by g.id), '-')
    from privado.registro_acesso_guarda g where g.usuario_id = pg_temp.id(conta) and g.so_registros
$$;
select is(pg_temp.guarda(17), '2029-05-01', 'H1: sem validação, a guarda é renovada');
select ok((select count(*) = 1 and bool_and(g.referencia = pg_temp.oc(7)::text) from privado.registro_acesso_guarda g where g.usuario_id = pg_temp.id(17)),
          'H2: uma só, e a referência é só o protocolo');
select is(pg_temp.guarda(16), '2027-09-03', 'H3: validado, vai até o fim da guarda do caso');
select is(pg_temp.guarda(14), '-', 'H4: caso não separado não tem guarda');
select pg_temp.marcar(2, 'nao_menor');
select privado.vigiar_guarda_menor();
select ok((select g.ate <= privado.agora() from privado.registro_acesso_guarda g where g.usuario_id = pg_temp.id(12) and g.so_registros),
          'H5: liberado o caso, a guarda acaba');
-- A marca de uma sessão que acabou: a guarda só de registros não a segura; a pedida por autoridade, sim.
insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia)
values (pg_temp.id(16), privado.agora() - interval '1 day', privado.agora() + interval '30 days', 'Ofício sintético 2');
insert into privado.sessoes_verificadas (session_id, usuario_id, verificada_em)
select pg_temp.id(900 + n), pg_temp.id(n), privado.agora() - interval '1 day' from unnest(array[16, 17]) n;
select privado.apagar_marcas_de_sessao_encerrada();
select is((select string_agg(s.usuario_id::text, ',') from privado.sessoes_verificadas s where s.usuario_id in (pg_temp.id(16), pg_temp.id(17))),
          pg_temp.id(16)::text, 'H6: não segura sessão; a da autoridade segue segurando');
select ok((select (length(p.prosrc) - length(replace(p.prosrc, 'where not so_registros) g', ''))) / length('where not so_registros) g') = 3
             from pg_proc p where p.oid = 'privado.limpar_trilha_e_sessoes_auth(integer,integer)'::regprocedure), 'H7: nem a trilha de sessões');
select ok(not has_function_privilege('authenticated', 'privado.cuidar_guarda_dos_registros()', 'execute'), 'H8: o app não chama');

-- ── I. Os ajustes: o conteúdo inteiro, datas, autor, falha isolada e texto ────
select pg_temp.agora('2029-06-01 12:00:00');
create function pg_temp.dois(a int, b int, alvo int, motivo_b text default 'violencia_mulher') returns void language plpgsql as $$ begin
  perform pg_temp.avisar(a, alvo, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
  perform pg_temp.avisar(b, alvo, jsonb_build_object('motivo', motivo_b, 'parece_menor', 'sim'));
end $$;
create function pg_temp.aberta(k int) returns boolean language sql as $$ select resolvido_em is null from public.ocorrencia where id = pg_temp.oc(k) $$;
create function pg_temp.hoje() returns date language sql as $$ select (privado.agora() at time zone 'America/Sao_Paulo')::date $$;
-- Item 1: não comunicar não passa por cima do indício de outro caso do mesmo conteúdo.
select pg_temp.dois(20, 21, 19);
select is(pg_temp.escondido(21), pg_temp.escondido(20), 'I1: os dois casos são do mesmo conteúdo');
select pg_temp.marcar(20, 'sem_indicio');
select pg_temp.marcar(21, 'indicio');
select is(pg_temp.avisado(20, 'nao_comunicar'), 'outro_caso_no_conteudo -', 'I2: recusa com indício no outro caso');
select ok(pg_temp.separada(20) and pg_temp.separada(21) and pg_temp.a_quem_publicou(20) = '-', 'I3: e ninguém é avisado');
-- Item 2: imagem íntima em qualquer caso do conteúdo.
select pg_temp.dois(22, 23, 20, 'conteudo_intimo');
select is(pg_temp.marcar(22, 'sem_indicio'), 'use_indicio -', 'I4: o outro caso é de imagem íntima');
-- Item 4: validar um caso não solta o outro.
select pg_temp.dois(24, 25, 21);
select pg_temp.marcar(24, 'indicio');
select pg_temp.comunicado(24, pg_temp.hoje());
select ok(pg_temp.validado(24, pg_temp.hoje()) like '%esperando_outro_caso%', 'I5: validado um, o outro caso segura');
select pg_temp.agora('2030-02-01 12:00:00');
select ok(pg_temp.presa(24) and pg_temp.presa(25) and pg_temp.aberta(25), 'I6: passados os meses, o conteúdo segue guardado e o outro aberto');
select pg_temp.marcar(25, 'indicio');
select pg_temp.comunicado(25, pg_temp.hoje());
select pg_temp.validado(25, pg_temp.hoje());
select pg_temp.agora('2030-09-01 12:00:00');
select ok(not pg_temp.presa(24) and not pg_temp.presa(25), 'I7: com todos no fim, solta');
-- Item 3: a data da comunicação.
select pg_temp.avisar(26, 22, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(26, 'indicio');
select is(pg_temp.comunicado(26, pg_temp.hoje() - 1), 'campo_invalido em', 'I8: nunca antes do caso');
select is(pg_temp.comunicado(26, pg_temp.hoje() + 1), 'campo_invalido em', 'I9: nem no futuro');
select pg_temp.agora('2030-09-20 12:00:00');
select pg_temp.comunicado(26, pg_temp.hoje());
select is(pg_temp.comunicado(26, pg_temp.hoje()), 'sem_indicio_a_comunicar -', 'I10: comunica uma vez');
create function pg_temp.corrigir(k int, em date) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_corrigir_comunicacao(%L, %L, %L, %L, %L)', pg_temp.oc(k), em, 'Formulário da autoridade', 'A data foi digitada errada', pg_temp.id(3))) $$;
select pg_temp.validado(26, pg_temp.hoje());
select is(pg_temp.corrigir(26, date '2030-09-05'), pg_temp.corrigir(26, date '2030-09-05'), 'I11: a correção se repete sem erro');
select ok((select g.comunicado_em = date '2030-09-05' and g.historico @> '[{"corrigido_de": "2030-09-20"}]'
             from privado.guarda_menor g where g.ocorrencia_id = pg_temp.oc(26))
          and privado.fim_da_guarda_menor(pg_temp.oc(26)) = date '2031-03-05', 'I12: corrige com histórico, e o fim acompanha');
-- Itens 5 e 6: o autor do texto de uma vaga, também com a conta excluída.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c' || n || '@t1023.invalid', now(), now(), false, false
  from unnest(array[1027, 1028]) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'contratante', 'Contratante Sintética', 'c' || n || '@t1023.invalid', '1990-01-01', '2026-11-13', now()
  from unnest(array[1027, 1028]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel, criado_em)
values (pg_temp.id(1027), pg_temp.id(1070), 'administrador', '2029-01-01'), (pg_temp.id(1028), pg_temp.id(1070), 'administrador', '2029-01-02');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
                         inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(1080 + n), pg_temp.id(1070), (select id from public.funcao where nome = 'garçom'), '2030-10-12 21:00+00', '2030-10-13 02:00+00',
       'Rua Sintética 1023', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, false, false, false, 'Recebe Sintético', 'urgencia',
       gen_random_uuid(), pg_temp.id(1027), '2030-09-20 10:00+00', 'publicada' from unnest(array[1, 2, 3, 4, 5, 6, 7, 8]) n;
create function pg_temp.caso_da_vaga(n int) returns uuid language plpgsql as $$
declare v uuid := pg_temp.id(2000 + n);
begin
  insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, criada_em) values (v, 'denuncia', pg_temp.id(29), pg_temp.id(1070), 'violencia_mulher', privado.agora());
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, parece_menor, separada_em) values (v, 'texto_vaga', pg_temp.id(1080 + n), 'sim', privado.agora());
  return v;
end $$;
create temp table vagas_sep as select pg_temp.caso_da_vaga(1) as caso;
select is((select d.autor_do_conteudo from privado.denuncia_detalhe d, vagas_sep v where d.ocorrencia_id = v.caso), pg_temp.id(1027), 'I13: o autor é gravado na separação');
select privado.excluir_conta(pg_temp.id(1027));
select is((select string_agg(g.origem, ',' order by g.origem) from privado.guarda_da_apuracao g where g.origem_id = pg_temp.id(1027)), 'email,nome',
          'I14: excluída a conta de quem publicou pela casa, nome e e-mail ficam');
select privado.vigiar_guarda_menor();
select ok((select count(*) = 1 from privado.registro_acesso_guarda g where g.usuario_id = pg_temp.id(1027) and g.so_registros)
          and (select count(*) = 0 from privado.registro_acesso_guarda g where g.usuario_id = pg_temp.id(1028) and g.so_registros),
          'I15: a guarda é de quem publicou, e não de outro administrador');
select pg_temp.caso_da_vaga(2);
select is((select d.autor_do_conteudo from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.id(2002)), pg_temp.id(1027), 'I16: conta já excluída continua sendo a autora');
-- Item 8 e a marca que solta só com todos olhados.
select pg_temp.avisar(30, 23, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select is(pg_temp.liberar(30), 'marque_antes -', 'I17: separado sem marca, o "liberar" não solta');
select pg_temp.dois(32, 33, 24);
select ok(pg_temp.marcar(32, 'nao_menor') like '%esperando_outro_caso%' and pg_temp.separada(32), 'I18: não é menor num caso espera o outro');
select pg_temp.marcar(33, 'nao_menor');
select ok(not pg_temp.separada(32) and not pg_temp.separada(33), 'I19: olhados os dois, solta');
-- Item 9: baixar o indício avisa a equipe.
select pg_temp.avisar(31, 26, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(31, 'indicio');
select is(pg_temp.tenta(format('select privado.operacao_marcar_menor(%L, %L, %L, %L)', pg_temp.oc(31), 'nao_menor', 'curto', pg_temp.id(3))), 'justificativa_insuficiente -', 'I20: só com motivo');
select pg_temp.marcar(31, 'nao_menor');
select is((select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' = 'caso_separado_baixado_' || left(replace(pg_temp.oc(31)::text, '-', ''), 8)), 1,
          'I21: a equipe é avisada');
-- Item 12: texto, com o motivo aprovado escolhido.
update public.profissional set apresentacao = 'Texto sintético de apresentação' where usuario_id = pg_temp.id(25);
select pg_temp.avisar(34, 25, '{"motivo":"violencia_mulher","parece_menor":"sim","conteudo":"texto_perfil"}');
select is(pg_temp.marcar(34, 'sem_indicio', 'foto'), 'campo_invalido aviso', 'I22: o motivo da foto não vale para texto');
select ok(pg_temp.marcar(34, 'sem_indicio', 'trabalho') like '%sem_indicio%', 'I23: texto tem a saída sem indício');
select pg_temp.avisado(34, 'nao_comunicar');
select is(privado.dados_do_email_da_decisao('decisao_conteudo', pg_temp.escondido(34)) ->> 'motivo', 'o texto fala de uma pessoa com menos de 18 anos trabalhando',
          'I24: o e-mail leva o motivo aprovado');
-- A marca tem de valer para cada caso separado do conteúdo, e para a separação de agora.
select pg_temp.dois(35, 36, 27);
select ok(pg_temp.marcar(35, 'nao_menor') like '%esperando_outro_caso%', 'I28: marcado um, falta o outro');
select is(pg_temp.liberar(35), 'marque_antes -', 'I29: e o "liberar" não passa por cima do caso sem marca');
select pg_temp.marcar(36, 'nao_menor');
select ok(not pg_temp.separada(35) and not pg_temp.separada(36), 'I30: olhados os dois, solta');
-- O relógio deste trecho já está em 2030: separa depois da marca.
select pg_temp.agora('2030-12-01 12:00:00');
select privado.operacao_separar_denuncia(pg_temp.oc(35), 'Nova suspeita, caso sintético', pg_temp.id(3), true);
select is(pg_temp.liberar(35), 'marque_antes -', 'I31: separado de novo, a marca antiga não vale');
-- Retirada ligada ao caso: "não é menor" não solta sozinho, porque falta a regra, e o "liberar" com ela solta.
create temp table v3 as select pg_temp.caso_da_vaga(3) as caso;
select privado.operacao_separar_denuncia((select caso from v3), 'Separado pela equipe, caso sintético', pg_temp.id(3), true);
select privado.operacao_moderar_conteudo(pg_temp.id(1083), 'ocultar', 'Teste sintético', pg_temp.id(3));
select ok(pg_temp.tenta(format('select privado.operacao_marcar_menor(%L, %L, %L, %L)', (select caso from v3), 'nao_menor', 'Olhado pela equipe', pg_temp.id(3)))
          like '%falta_liberar_com_regra%', 'I32: com retirada ligada, a marca fica e falta a regra');
select ok(pg_temp.tenta(format('select privado.operacao_liberar_com_regra(%L, %L, %L, %L)', (select caso from v3), 'Liberado pela equipe', pg_temp.id(3), 'ofensa'))
          like '%"separada": false%', 'I33: e o "liberar" com a regra solta');

-- ── Denúncia repetida, correção e avisos (20261225380000) ─────────────────────
create function pg_temp.repetido(k int, c int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_encerrar_repetido(%L, %L, %L, %L)', pg_temp.oc(k), pg_temp.oc(c), 'Mesmo conteúdo, caso sintético', pg_temp.id(3))) $$;
create function pg_temp.comunicar(k int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_registrar_comunicacao(%L, %L, %L, %L)', pg_temp.oc(k), pg_temp.hoje(), 'Canal sintético', pg_temp.id(3))) $$;
create function pg_temp.validar(k int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_registrar_validacao(%L, %L, %L)', pg_temp.oc(k), pg_temp.hoje(), pg_temp.id(3))) $$;
create function pg_temp.alertas_de_prazo(k int) returns int language sql as
  $$ select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' = 'caso_separado_prazo_menor_' || left(replace(pg_temp.oc(k)::text, '-', ''), 8) $$;

-- "Não comunicar" com um caso do mesmo conteúdo que ninguém olhou.
select pg_temp.dois(46, 47, 31);
select pg_temp.marcar(46, 'sem_indicio');
select is(pg_temp.avisado(46, 'nao_comunicar'), 'outro_caso_no_conteudo -', 'I34: caso sem ser olhado segura o "não comunicar"');
select ok(pg_temp.repetido(47, 46) like '%"marca": "repetido"%', 'I35: o que foi retirado junto se liga ao caso decidido');
select ok(pg_temp.avisado(46, 'nao_comunicar') like '%solto%', 'I36: olhados todos, decide');

-- Repetido de caso com indício.
select pg_temp.avisar(48, 32, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(48, 'indicio');
select pg_temp.avisar(49, 32, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select is(pg_temp.repetido(49, 48), 'caso_sem_decisao caso_id', 'I37: antes de comunicar, não se liga');
select pg_temp.agora('2030-12-06 12:00:00');
select pg_temp.comunicar(48);
delete from pgmq.q_email;
select ok(pg_temp.repetido(49, 48) like '%"marca": "repetido"%', 'I38: comunicado, o repetido se liga e se encerra');
select ok(not pg_temp.aberta(49) and pg_temp.separada(49) and pg_temp.a_quem_publicou(49) = '-'
          and not exists (select 1 from pgmq.q_email m where m.message ->> 'tipo' <> 'alerta'), 'I39: encerrado, segue separado e ninguém é avisado');

-- A data corrigida para antes avisa a equipe; para depois, não.
delete from privado.alerta_emitido where codigo like 'caso_separado_prazo_menor_%';
select pg_temp.corrigir(48, pg_temp.hoje());
select is(pg_temp.alertas_de_prazo(48), 0, 'I40: a mesma data não alerta');
select pg_temp.corrigir(48, pg_temp.hoje() - 2);
select is(pg_temp.alertas_de_prazo(48), 1, 'I41: data para antes alerta');

select ok(pg_temp.validar(48) not like '%esperando_outro_caso%', 'I42: o repetido não segura a validação');
delete from privado.alerta_emitido where codigo like 'caso_separado_prazo_menor_%';
delete from pgmq.q_email;
select pg_temp.corrigir(48, pg_temp.hoje() - 4);
select is(pg_temp.alertas_de_prazo(48), 1, 'I43: validado, o fim que diminui alerta');

-- Chega outra depois de o conteúdo ter saído.
select pg_temp.avisar(50, 32, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select ok(pg_temp.repetido(50, 48) like '%"marca": "repetido"%', 'I44: repetido de conteúdo já retirado também se liga');
select pg_temp.avisar(51, 33, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select is(pg_temp.repetido(51, 48), 'conteudo_diferente caso_id', 'I45: outro conteúdo não se liga');
select pg_temp.marcar(51, 'indicio');
select is(pg_temp.repetido(51, 48), 'caso_com_marca -', 'I46: caso já olhado não vira repetido');
-- E o repetido de "sem indício".
select pg_temp.avisar(52, 34, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(52, 'sem_indicio');
select pg_temp.avisar(53, 34, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select is(pg_temp.repetido(53, 52), 'use_indicio -', 'I47: aviso novo de violência não entra como repetido de "sem indício"');
-- A suspensão fica sabendo.
select ok(privado.conta_com_caso_separado(pg_temp.id(32)) and not privado.conta_com_caso_separado(pg_temp.id(30)), 'I48: a conta com caso separado é dita');

-- Imagem íntima que repete um caso "sem indício" é mais grave: não se encerra como repetida.
select pg_temp.avisar(65, 35, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(65, 'sem_indicio');
select pg_temp.avisar(66, 35, '{"motivo":"conteudo_intimo","parece_menor":"sim"}');
select is(pg_temp.repetido(66, 65), 'use_indicio -', 'K1: imagem íntima não se liga a caso sem indício');
select is(pg_temp.avisado(65, 'nao_comunicar'), 'outro_caso_no_conteudo -', 'K2: e o "não comunicar" segue preso');

-- Conteúdo retirado por decisão comum, e depois um aviso de criança.
create function pg_temp.retirado_comum(k int, n int) returns void language plpgsql as $$ begin
  perform pg_temp.avisar(k, n, '{"motivo":"violencia_mulher","parece_menor":"nao"}');
  perform privado.aplicar_decisao(pg_temp.oc(k), 'retirar', 'O texto ameaça uma pessoa', pg_temp.id(3), '{}', false, 'ofensa');
end $$;
select pg_temp.retirado_comum(67, 36);
select pg_temp.avisar(68, 36, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select ok(pg_temp.separada(68) and pg_temp.escondido(68) = pg_temp.escondido(67), 'K3: o aviso de criança chega separado, sobre o que já saiu');
select ok(pg_temp.marcar(68, 'nao_menor') like '%decisao_anterior%', 'K4: e pode ser marcado como não sendo menor');
select ok(not pg_temp.separada(68)
          and (select e.decisao = 'retirar' and e.regra_aplicada = 'ofensa' and e.devolvido_em is null from privado.conteudo_escondido e where e.id = pg_temp.escondido(68)),
          'K5: o conteúdo continua retirado pela decisão comum, sem mudar a regra');

select pg_temp.retirado_comum(69, 37);
select pg_temp.avisar(70, 37, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select ok(pg_temp.marcar(70, 'sem_indicio') like '%sem_indicio%', 'K6: ou como criança sem indício');
select is((select e.regra_aplicada from privado.conteudo_escondido e where e.id = pg_temp.escondido(70)), 'ofensa', 'K7: a decisão comum não muda');
select ok(not pg_temp.aberta(70), 'K7b: e o aviso novo se encerra com ela');
select ok(pg_temp.avisado(70, 'nao_comunicar') like '%solto%', 'K8: e a decisão sobre o aviso fecha o caso');

-- Se a retirada foi como de criança, segue só o "indício".
select pg_temp.avisar(71, 34, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select is(pg_temp.marcar(71, 'nao_menor'), 'conteudo_ja_decidido -', 'K9: retirada de criança não vira "não é menor"');
select pg_temp.retirado_comum(72, 38);
select set_config('frila.troca_de_classificacao', 'correcao', true);
update privado.conteudo_escondido set classificacao = 'crianca' where id = pg_temp.escondido(72);
select pg_temp.avisar(73, 38, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select is(pg_temp.marcar(73, 'nao_menor'), 'conteudo_ja_decidido -', 'K10: nem a que foi classificada assim');
-- ── O que se apaga (20261225381000) ──────────────────────────────────────────
create function pg_temp.com_arquivo(n int) returns void language sql as
  $$ insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/1023-' || n || '.jpg') on conflict do nothing $$;
create function pg_temp.foto_retida(n int) returns boolean language sql as $$ select privado.foto_presa_a_caso(pg_temp.id(500 + n)) $$;
create function pg_temp.estado(n int) returns text language sql as $$ select estado from privado.midia where id = pg_temp.id(500 + n) $$;
create function pg_temp.pedidos(n int) returns int language sql as
  $$ select count(*)::int from pgmq.q_expurgo_midia q where q.message ->> 'verificacao_id' = pg_temp.id(500 + n)::text $$;
create function pg_temp.apagado_em(k int) returns timestamptz language sql as
  $$ select original_apagado_em from privado.guarda_menor where ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.alertas_como(codigo text) returns int language sql as
  $$ select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' like codigo || '%' $$;
create function pg_temp.indicio_comunicado(k int, n int, extra jsonb default '{}') returns void language plpgsql as $$ begin
  perform pg_temp.avisar(k, n, '{"motivo":"violencia_mulher","parece_menor":"sim"}'::jsonb || extra);
  perform pg_temp.marcar(k, 'indicio');
  perform pg_temp.comunicar(k);
end $$;

select pg_temp.agora('2030-12-10 12:00:00');
select pg_temp.com_arquivo(41);
select pg_temp.avisar(60, 41, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(60, 'indicio');
-- Uma cópia barrada, igual à foto do caso.
insert into privado.codigo_de_reenvio (id, exato) values (pg_temp.id(7001), repeat('a', 64));
insert into privado.codigo_do_caso (escondido_id, codigo_id) values (pg_temp.escondido(60), pg_temp.id(7001))
  on conflict (escondido_id) do update set codigo_id = excluded.codigo_id;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, motivo_codigo)
values (pg_temp.id(560), pg_temp.id(30), 'profissional', 'foto_perfil', 'perfil/1023-60.jpg', 'image/jpeg', 1000, 'recusada', 'conteudo_retirado');
-- Ao lado dela: uma só parecida, uma idêntica recente e uma idêntica com revisão aberta.
create function pg_temp.barrada(midia int, dono int, codigo int, exato text, ha interval) returns void language sql as $$
  insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, motivo_codigo)
  select pg_temp.id(midia), pg_temp.id(dono), 'profissional', 'foto_perfil', 'perfil/1023-b' || midia || '.jpg', 'image/jpeg', 1000, 'recusada', 'conteudo_retirado'
   where not exists (select 1 from privado.midia m where m.id = pg_temp.id(midia));
  insert into privado.foto_conferida (midia_id, exatos, marca) values (pg_temp.id(midia), array[repeat(exato, 64)], null);
  insert into privado.foto_barrada (midia_id, codigo_id, barrada_em) values (pg_temp.id(midia), pg_temp.id(codigo), privado.agora() - ha);
$$;
select pg_temp.barrada(560, 30, 7001, 'a', interval '4 days');
select pg_temp.barrada(561, 30, 7001, 'b', interval '4 days');
select pg_temp.barrada(562, 30, 7001, 'a', interval '1 hour');
select pg_temp.barrada(563, 30, 7001, 'a', interval '4 days');
insert into privado.revisao_de_foto (midia_id, usuario_id, origem, pedida_em) values (pg_temp.id(563), pg_temp.id(30), 'nova_analise', privado.agora());
select ok(pg_temp.foto_retida(41) and privado.foto_presa_a_caso(pg_temp.id(560)), 'J1: antes de validar, a foto e a cópia ficam');
select is(privado.apagar_original_validado(pg_temp.escondido(60)) ->> 'apaga', 'false', 'J2: nada se apaga sem validação, nem chamando direto');
select pg_temp.comunicar(60);
select ok(pg_temp.foto_retida(41), 'J3: comunicado ainda não apaga');
delete from pgmq.q_expurgo_midia;
select ok(pg_temp.validar(60) like '%"apaga": true%', 'J4: validado, apaga e diz');
select ok(pg_temp.estado(41) = 'removida' and not pg_temp.foto_retida(41), 'J5: a foto sai, sem esperar os 6 meses');
select ok(pg_temp.pedidos(41) >= 1, 'J6: o pedido de expurgo sai');
select ok(not privado.foto_presa_a_caso(pg_temp.id(560)) and exists (select 1 from pgmq.q_expurgo_midia q where q.message ->> 'verificacao_id' = pg_temp.id(560)::text),
          'J7: a cópia barrada idêntica sai junto');
select ok(privado.foto_presa_a_caso(pg_temp.id(561)) and not exists (select 1 from pgmq.q_expurgo_midia q where q.message ->> 'verificacao_id' = pg_temp.id(561)::text),
          'M1: a só parecida segue o caminho dela');
select ok(privado.foto_presa_a_caso(pg_temp.id(562)) and not exists (select 1 from pgmq.q_expurgo_midia q where q.message ->> 'verificacao_id' = pg_temp.id(562)::text),
          'M2: a idêntica de menos de 72 horas espera');
select ok(privado.foto_presa_a_caso(pg_temp.id(563)) and not exists (select 1 from pgmq.q_expurgo_midia q where q.message ->> 'verificacao_id' = pg_temp.id(563)::text),
          'M3: e a idêntica com revisão aberta também');
select privado.conferir_original_apagado();
select ok(pg_temp.apagado_em(60) is null and pg_temp.alertas_como('caso_separado_arquivo_ficou_') = 0, 'J8: com o arquivo lá, não diz que saiu, e no dia não alerta');
select pg_temp.agora('2030-12-11 12:00:00');
select privado.conferir_original_apagado();
select ok(pg_temp.apagado_em(60) is null and pg_temp.alertas_como('caso_separado_arquivo_ficou_') = 1, 'J9: no dia seguinte, a equipe é avisada');

-- Sem arquivo no armazenamento, o registro diz que saiu.
select pg_temp.indicio_comunicado(61, 42);
select pg_temp.validar(61);
select privado.conferir_original_apagado();
select ok(pg_temp.apagado_em(61) is not null, 'J10: conferido que o arquivo não está, o caso registra');

-- A foto que outra denúncia ainda precisa não sai.
select pg_temp.indicio_comunicado(62, 43);
insert into public.ocorrencia (tipo, autor_id, usuario_id, motivo, criada_em, midia_id)
values ('denuncia', pg_temp.id(30), pg_temp.id(43), 'assedio', privado.agora(), pg_temp.id(543));
select ok(pg_temp.validar(62) like '%"apaga": false%outro_caso_ou_ordem%', 'J11: outra denúncia segura, e é dito');
select is(pg_temp.pedidos(43), 0, 'J12: e nada é pedido para apagar');

-- Nem a que uma ordem de autoridade pede.
select pg_temp.indicio_comunicado(63, 44);
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('conta', pg_temp.id(44), 'Oficio sintetico 63', array['foto'], pg_temp.id(3));
select ok(pg_temp.validar(63) like '%"apaga": false%', 'J13: com ordem, não apaga');

-- O texto do perfil.
update public.profissional set apresentacao = 'Texto sintetico a apagar' where usuario_id = pg_temp.id(45);
select pg_temp.indicio_comunicado(64, 45, '{"conteudo":"texto_perfil"}');
select ok((select e.original ? 'apresentacao' from privado.conteudo_escondido e where e.id = pg_temp.escondido(64)), 'J14: antes, o original está guardado');
select ok(pg_temp.validar(64) like '%"o_que": "texto"%', 'J15: validado, apaga o texto');
select ok((select not e.original ? 'apresentacao' from privado.conteudo_escondido e where e.id = pg_temp.escondido(64)), 'J16: o original saiu');

-- Motivo comum, sem os 6 meses das denúncias urgentes: validado, o texto sai do mesmo jeito.
create temp table v4 as select pg_temp.id(2004) as caso;
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, criada_em) select caso, 'denuncia', pg_temp.id(29), pg_temp.id(1070), 'assedio', privado.agora() from v4;
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, parece_menor) select caso, 'texto_vaga', pg_temp.id(1087), 'sim' from v4;
select privado.operacao_separar_denuncia((select caso from v4), 'Separado pela equipe, caso sintético', pg_temp.id(3), true);
select privado.operacao_marcar_menor((select caso from v4), 'indicio', 'Olhado pela equipe', pg_temp.id(3));
select privado.operacao_registrar_comunicacao((select caso from v4), pg_temp.hoje(), 'Canal sintético', pg_temp.id(3));
select privado.operacao_registrar_validacao((select caso from v4), pg_temp.hoje(), pg_temp.id(3));
select is((select t.responsavel_local from privado.texto_da_vaga_ocultado t where t.vaga_id = pg_temp.id(1087)), 'Texto não disponível', 'J17: o texto da vaga sai');

-- ── Pedido de autoridade ──
delete from privado.ordem_de_autoridade;
delete from pgmq.q_email;
insert into privado.ordem_de_autoridade (id, alvo, alvo_id, referencia, pecas, vale_ate, criada_por, criada_em)
values (pg_temp.id(7101), 'conta', pg_temp.id(30), 'Pedido sintetico sem juiz', array['nome'], pg_temp.hoje() + 900, pg_temp.id(3), privado.agora() - interval '59 days'),
       (pg_temp.id(7102), 'conta', pg_temp.id(30), 'Ordem sintetica judicial', array['nome'], pg_temp.hoje() + 900, pg_temp.id(3), privado.agora() - interval '90 days'),
       (pg_temp.id(7103), 'conta', pg_temp.id(30), 'Ordem sintetica sem data', array['nome'], null, pg_temp.id(3), privado.agora() - interval '5 months');
select privado.operacao_marcar_ordem_judicial(pg_temp.id(7102), pg_temp.id(3));
select privado.operacao_marcar_ordem_judicial(pg_temp.id(7103), pg_temp.id(3));
select is(privado.vigiar_ordens(), 0, 'J18: nem 60 dias nem 6 meses: nada');
select pg_temp.agora('2031-01-12 12:00:00');
select is(privado.vigiar_ordens(), 2, 'J19: o sem juiz aos 60 dias e o sem data aos 6 meses');
select ok(pg_temp.alertas_como('ordem_sem_juiz_') = 1 and pg_temp.alertas_como('ordem_sem_data_') = 1, 'J20: cada um com o seu aviso, e o judicial com data, nenhum');
select pg_temp.agora('2031-01-20 12:00:00');
select is(privado.vigiar_ordens(), 0, 'J21: não repete na semana seguinte');
select pg_temp.agora('2031-07-20 12:00:00');
delete from privado.alerta_emitido where codigo like 'ordem_%';
select is(privado.vigiar_ordens(), 1, 'J22: o sem data volta 6 meses depois');
update privado.ordem_de_autoridade set lembrado_data_em = null, vale_ate = null where id = pg_temp.id(7101);
delete from privado.alerta_emitido where codigo like 'ordem_%';
delete from pgmq.q_email;
select privado.verificar_saude();
select ok(pg_temp.alertas_como('ordem_sem_data_') >= 1, 'J23: a rotina de saúde chama a conferência');
insert into privado.ordem_de_autoridade (id, alvo, alvo_id, referencia, pecas, vale_ate, criada_por, criada_em)
values (pg_temp.id(7104), 'conta', pg_temp.id(30), 'Pedido sintetico sem juiz e sem data', array['nome'], null, pg_temp.id(3), privado.agora() - interval '7 months');
-- Os ids sintéticos começam iguais: sem isto, o teto de um alerta por código esconderia o segundo.
delete from privado.alerta_emitido where codigo like 'ordem_%';
select is(privado.vigiar_ordens(), 2, 'J28: sem juiz e sem data, os dois lembretes');


-- Apagado o original, o aviso novo não acha o que esconder: ainda se liga, se for do mesmo lugar e nada estiver no ar.
select pg_temp.avisar(74, 41, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select ok(pg_temp.escondido(74) is null, 'J24: apagada a foto, o aviso novo não tem o que esconder');
select pg_temp.avisar(75, 46, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
update privado.denuncia_detalhe set escondido_id = null where ocorrencia_id = pg_temp.oc(75);
update privado.midia set estado = 'removida' where id = pg_temp.id(546);
select is(pg_temp.repetido(75, 60), 'conteudo_diferente caso_id', 'J25: o de outra conta não se liga');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(570), pg_temp.id(41), 'profissional', 'foto_perfil', 'perfil/1023-70.jpg', 'image/jpeg', 1000, 'aprovada');
select is(pg_temp.repetido(74, 60), 'conteudo_diferente caso_id', 'J26: com outra foto no ar, também não');
update privado.midia set estado = 'removida' where id = pg_temp.id(570);
select ok(pg_temp.repetido(74, 60) like '%"marca": "repetido"%', 'J27: sem nada no ar, liga-se ao caso já comunicado');

-- Motivo comum sobre texto: se decide só enquanto o caso está separado.
create temp table comum (n int primary key, id uuid);
create function pg_temp.caso_comum(n int, vaga int, separar boolean default true) returns void language plpgsql as $$
declare v uuid := pg_temp.id(3000 + n);
begin
  insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, criada_em) values (v, 'denuncia', pg_temp.id(29), pg_temp.id(1070), 'assedio', privado.agora());
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, parece_menor) values (v, 'texto_vaga', pg_temp.id(1080 + vaga), 'sim');
  if separar then
    perform privado.operacao_separar_denuncia(v, 'Separado pela equipe, caso sintético', pg_temp.id(3), true);
  end if;
  insert into comum values (n, v);
end $$;
create function pg_temp.c(k int) returns uuid language sql stable as $$ select id from comum where n = k $$;
create function pg_temp.decidir_direto(k int, decisao text) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.aplicar_decisao(%L, %L, %L, %L, %L, false, %s)', pg_temp.c(k), decisao,
       'O texto foi conferido pela equipe', pg_temp.id(3), '{}', case when decisao = 'retirar' then quote_literal('ofensa') else 'null' end)) $$;
select pg_temp.caso_comum(1, 4);
select privado.operacao_marcar_menor(pg_temp.c(1), 'indicio', 'Olhado pela equipe', pg_temp.id(3));
select privado.operacao_registrar_comunicacao(pg_temp.c(1), pg_temp.hoje(), 'Canal sintético', pg_temp.id(3));
select ok(pg_temp.tenta(format('select privado.operacao_registrar_validacao(%L, %L, %L)', pg_temp.c(1), pg_temp.hoje(), pg_temp.id(3))) like '%validado_em%',
          'K11: motivo comum, separado: a validação anda');
select pg_temp.caso_comum(2, 5);
select is(pg_temp.decidir_direto(2, 'fora_do_frila'), 'campo_invalido ocorrencia_id', 'K12: "fora do Frila" segue recusado em motivo comum');
select ok(pg_temp.tenta(format('select privado.operacao_marcar_menor(%L, %L, %L, %L, %L)', pg_temp.c(2), 'sem_indicio', 'Olhado pela equipe', pg_temp.id(3), 'dados'))
          like '%sem_indicio%', 'K13: e o "sem indício" anda');
select is(pg_temp.decidir_direto(2, 'retirar'), 'campo_invalido ocorrencia_id', 'K14: depois dele, o caso volta a não se decidir');
select pg_temp.caso_comum(3, 6, false);
select is(pg_temp.decidir_direto(3, 'retirar'), 'campo_invalido ocorrencia_id', 'K15: sem separar, continua recusado');

-- Motivo comum que chega depois de "sem indício" se liga; violência e risco, não.
create function pg_temp.repetido_direto(k int, c int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_encerrar_repetido(%L, %L, %L, %L)', pg_temp.c(k), pg_temp.c(c), 'Mesmo conteúdo, caso sintético', pg_temp.id(3))) $$;
select pg_temp.caso_comum(6, 5);
select ok(pg_temp.repetido_direto(6, 2) like '%"marca": "repetido"%', 'K16: motivo comum, conteúdo retirado sem indício: liga');
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, criada_em) values (pg_temp.id(3103), 'denuncia', pg_temp.id(29), pg_temp.id(1070), 'risco_seguranca', privado.agora());
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, parece_menor) values (pg_temp.id(3103), 'texto_vaga', pg_temp.id(1085), 'sim');
select privado.operacao_separar_denuncia(pg_temp.id(3103), 'Separado pela equipe, caso sintético', pg_temp.id(3), true);
insert into comum values (7, pg_temp.id(3103));
select is(pg_temp.repetido_direto(7, 2), 'use_indicio -', 'K17: risco à segurança em aviso novo não liga');

-- Decisão comum sobre o texto da vaga, e depois a vaga também ocultada à mão: a regra tem de ser escolhida.
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, criada_em) values (pg_temp.id(3101), 'denuncia', pg_temp.id(29), pg_temp.id(1070), 'violencia_mulher', privado.agora());
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, parece_menor) values (pg_temp.id(3101), 'texto_vaga', pg_temp.id(1088), 'nao');
select set_config('frila.problema_no_endereco', 'sim', true);
select privado.aplicar_decisao(pg_temp.id(3101), 'retirar', 'O texto ameaça uma pessoa', pg_temp.id(3), '{}', false, 'ofensa');
insert into comum values (8, pg_temp.id(3102));
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, criada_em) values (pg_temp.id(3102), 'denuncia', pg_temp.id(29), pg_temp.id(1070), 'violencia_mulher', privado.agora());
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, parece_menor) values (pg_temp.id(3102), 'texto_vaga', pg_temp.id(1088), 'sim');
select privado.operacao_separar_denuncia(pg_temp.id(3102), 'Separado pela equipe, caso sintético', pg_temp.id(3), true);
select privado.operacao_moderar_conteudo(pg_temp.id(1088), 'ocultar', 'Teste sintético', pg_temp.id(3));
select ok(pg_temp.tenta(format('select privado.operacao_marcar_menor(%L, %L, %L, %L)', pg_temp.id(3102), 'nao_menor', 'Olhado pela equipe', pg_temp.id(3)))
          like '%falta_liberar_com_regra%', 'K18: com a vaga também ocultada à mão, falta escolher a regra');
select ok(privado.denuncia_separada(pg_temp.id(3102)), 'K19: e o caso segue separado até lá');

-- ── Antes de apagar o que não volta ─────────────────────────────────────────
-- A cópia recente segura o "saiu" sem alertar; a presa por outro caso alerta uma vez, e o caso registra.
create function pg_temp.alertas_de_arquivo(k int) returns int language sql as
  $$ select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' = 'caso_separado_arquivo_ficou_' || left(replace(pg_temp.oc(k)::text, '-', ''), 8) $$;
create function pg_temp.conferir_de_novo() returns void language sql as $$
  delete from privado.alerta_emitido where codigo like 'caso_separado_arquivo_ficou_%';
  delete from pgmq.q_email where message ->> 'codigo' like 'caso_separado_arquivo_ficou_%';
  select privado.conferir_original_apagado();
$$;
select pg_temp.indicio_comunicado(76, 47);
insert into privado.codigo_de_reenvio (id, exato) values (pg_temp.id(7002), repeat('c', 64));
insert into privado.codigo_do_caso (escondido_id, codigo_id) values (pg_temp.escondido(76), pg_temp.id(7002))
  on conflict (escondido_id) do update set codigo_id = excluded.codigo_id;
select pg_temp.barrada(564, 30, 7002, 'c', interval '1 hour');
insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/1023-b564.jpg') on conflict do nothing;
select pg_temp.validar(76);
select pg_temp.agora('2031-07-22 12:00:00');
select pg_temp.conferir_de_novo();
update privado.foto_barrada set barrada_em = privado.agora() - interval '1 hour' where midia_id = pg_temp.id(564);
select pg_temp.conferir_de_novo();
select ok(pg_temp.apagado_em(76) is null and pg_temp.alertas_de_arquivo(76) = 0, 'M4: com cópia que ainda espera, não diz que saiu e não alerta');
update privado.foto_barrada set barrada_em = privado.agora() - interval '4 days' where midia_id = pg_temp.id(564);
insert into public.ocorrencia (tipo, autor_id, usuario_id, motivo, criada_em, midia_id)
values ('denuncia', pg_temp.id(29), pg_temp.id(30), 'assedio', privado.agora(), pg_temp.id(564));
select pg_temp.conferir_de_novo();
select ok(pg_temp.apagado_em(76) is not null and pg_temp.alertas_de_arquivo(76) = 1, 'M5: cópia presa por outro caso: avisa e registra que o original saiu');
select pg_temp.conferir_de_novo();
select is(pg_temp.alertas_de_arquivo(76), 0, 'M6: e não avisa de novo');

-- Conteúdo decidido antes como "manter" não se apaga, e não fica alertando.
select pg_temp.com_arquivo(48);
select pg_temp.indicio_comunicado(77, 48);
update privado.conteudo_escondido set decisao = 'manter', decisao_motivo = 'Mantido pela equipe, caso sintético', decidido_em = privado.agora() where id = pg_temp.escondido(77);
select ok(pg_temp.validar(77) like '%"apaga": false%nao_retirado%', 'M7: mantido não diz que apaga');
select pg_temp.agora('2031-07-24 12:00:00');
select pg_temp.conferir_de_novo();
select ok(pg_temp.apagado_em(77) is null and pg_temp.alertas_de_arquivo(77) = 0, 'M8: nem alerta que o arquivo ficou');

-- Texto escrito de novo é outro conteúdo.
select pg_temp.avisar(78, 45, '{"motivo":"violencia_mulher","parece_menor":"sim","conteudo":"texto_perfil"}');
-- O aviso que não achou o que esconder é ligado pelo lugar.
update privado.denuncia_detalhe set escondido_id = null where ocorrencia_id = pg_temp.oc(78);
update public.profissional set apresentacao = 'Texto sintetico escrito de novo' where usuario_id = pg_temp.id(45);
select is(pg_temp.repetido(78, 64), 'conteudo_diferente caso_id', 'M9: com o texto do perfil reescrito, não se liga');
update public.profissional set apresentacao = null where usuario_id = pg_temp.id(45);
select ok(pg_temp.repetido(78, 64) like '%"marca": "repetido"%', 'M10: sem texto novo, liga-se');

insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
values (pg_temp.id(8001), pg_temp.id(1081), pg_temp.id(149), pg_temp.id(1070), pg_temp.id(1027), privado.agora() + interval '1 day', gen_random_uuid());
create function pg_temp.caso_do_recado(id_do_caso int) returns uuid language plpgsql as $$
declare v uuid := pg_temp.id(id_do_caso);
begin
  insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, criada_em, chamada_id)
  values (v, 'denuncia', pg_temp.id(29), pg_temp.id(49), 'violencia_mulher', privado.agora(), pg_temp.id(8001));
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, parece_menor) values (v, 'recado_chamada', 'sim');
  perform privado.operacao_separar_denuncia(v, 'Separado pela equipe, caso sintético', pg_temp.id(3), true);
  return v;
end $$;
update public.chamada set recado = 'Recado sintetico' where id = pg_temp.id(8001);
select pg_temp.caso_do_recado(3201);
select privado.operacao_marcar_menor(pg_temp.id(3201), 'indicio', 'Olhado pela equipe', pg_temp.id(3));
select privado.operacao_registrar_comunicacao(pg_temp.id(3201), pg_temp.hoje(), 'Canal sintético', pg_temp.id(3));
select privado.operacao_registrar_validacao(pg_temp.id(3201), pg_temp.hoje(), pg_temp.id(3));
select pg_temp.caso_do_recado(3202);
create function pg_temp.repetido_do_recado() returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_encerrar_repetido(%L, %L, %L, %L)', pg_temp.id(3202), pg_temp.id(3201), 'Mesmo conteúdo, caso sintético', pg_temp.id(3))) $$;
update privado.denuncia_detalhe set escondido_id = null where ocorrencia_id = pg_temp.id(3202);
update public.chamada set recado = 'Outro recado sintetico' where id = pg_temp.id(8001);
select is(pg_temp.repetido_do_recado(), 'conteudo_diferente caso_id', 'M11: com o recado reescrito, não se liga');
update public.chamada set recado = null where id = pg_temp.id(8001);
select ok(pg_temp.repetido_do_recado() like '%"marca": "repetido"%', 'M12: sem recado novo, liga-se');

-- Quem solta o último caso fica sabendo que o original vai ser apagado.
select pg_temp.com_arquivo(39);
select pg_temp.retirado_comum(79, 39);
select pg_temp.avisar(80, 39, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select ok(pg_temp.marcar(80, 'nao_menor') like '%original_sai_em%', 'M13: "não é menor" que solta o último caso diz quando o original sai');
select pg_temp.com_arquivo(40);
select pg_temp.avisar(81, 40, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(81, 'sem_indicio');
select ok(pg_temp.avisado(81, 'nao_comunicar') like '%original_sai_em%', 'M14: e "não comunicar" também');
select is(privado.aviso_do_original(pg_temp.oc(60)), '{}'::jsonb, 'M15: caso que segue separado, com o original lá, não recebe o aviso');

-- O pedido com ordem judicial guarda quem marcou e quando.
select ok((select judicial_por = pg_temp.id(3) and judicial_em is not null from privado.ordem_de_autoridade where id = pg_temp.id(7102)),
          'M16: quem marcou a ordem judicial, e quando');

-- Item 7: a falha da guarda não derruba os outros alertas.
delete from privado.alerta_emitido where codigo = 'caso_separado_guarda_falhou';
create or replace function privado.cuidar_guarda_dos_registros() returns integer language plpgsql as $f$ begin raise exception 'falha de teste'; end $f$;
select lives_ok('select privado.vigiar_guarda_menor()', 'I25: a falha na guarda não derruba a vigilância');
select ok(exists (select 1 from pgmq.q_email m where m.message ->> 'codigo' = 'caso_separado_guarda_falhou'), 'I26: e a equipe é avisada');
create or replace function privado.vigiar_guarda_menor() returns integer language plpgsql as $f$ begin raise exception 'falha de teste'; end $f$;
select lives_ok('select privado.verificar_saude()', 'I27: nem os outros alertas do sistema');

select * from finish();
rollback;
