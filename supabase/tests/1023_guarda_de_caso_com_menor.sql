-- 1023_guarda_de_caso_com_menor.sql
--
-- A marca do caso com criança ou adolescente e a espera pela decisão sobre o aviso a quem publicou (20261225370000 e 20261225370500), e a guarda dos registros de quem publicou (20261225372000).
-- Nenhum registro de acesso é lido: só a guarda.
--   Conta 3: operação da equipe. 11 a 18: profissionais, cada um com a sua foto. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1023';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(48);
alter table public.ocorrencia alter column criada_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10230000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-11 12:00:00');

create function pg_temp.nome(n int) returns text language sql immutable as
  $$ select (array['Alfa', 'Bravo', 'Charlie', 'Delta', 'Eco', 'Foxtrote', 'Golfe', 'Hotel', 'India', 'Julieta', 'Quilo', 'Lima', 'Mike', 'Novembro', 'Oscar', 'Papa'])[n - 10] || ' Sintetico' $$;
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
  from unnest(array[3] || array(select generate_series(11, 18))) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', case when n = 3 then 'Operadora Sintética' else pg_temp.nome(n) end, 'p' || n || '@t1023.invalid',
       '1990-01-01', '2026-11-13', now()
  from unnest(array[3] || array(select generate_series(11, 18))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 18) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(500 + n), pg_temp.id(n), null, 'profissional', 'foto_perfil', 'perfil/1023-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from generate_series(11, 18) n;
update privado.denuncia_urgente_chave set ligada = true;
select privado.mudar_limite_do_aviso(100, 100, 100, 100, 100, 100, 100, pg_temp.id(3), 'valores de teste');
-- A quem publicou: o que sairia agora, dos pedidos que estão na fila. "-" é nada.
create function pg_temp.a_quem_publicou(k int) returns text language sql as $$
  select coalesce(string_agg(distinct x.modelo, ',' order by x.modelo), '-')
    from (select privado.dados_do_email_da_decisao(m.message ->> 'tipo', pg_temp.escondido(k)) ->> 'modelo' as modelo
            from pgmq.q_email m where m.message ->> 'escondido_id' = pg_temp.escondido(k)::text) x
$$;
create function pg_temp.marcar(k int, marca text) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_marcar_menor(%L, %L, %L, %L)', pg_temp.oc(k), marca, 'Olhado pela equipe', pg_temp.id(3))) $$;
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
select ok(not has_function_privilege('authenticated', 'privado.operacao_marcar_menor(uuid, text, text, uuid)', 'execute')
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

select * from finish();
rollback;
