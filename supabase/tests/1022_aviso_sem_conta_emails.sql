-- 1022_aviso_sem_conta_emails.sql
--
-- Os e-mails do aviso de quem não tem conta e os prazos de guarda dele (20261225365000).
--   Conta 3: operação da equipe. 11 a 20: profissionais, um por conteúdo, cada um com a sua foto.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1022';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(30);
alter table public.ocorrencia alter column criada_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10220000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-11 12:00:00');

create function pg_temp.nome(n int) returns text language sql immutable as
  $$ select (array['Alfa', 'Bravo', 'Charlie', 'Delta', 'Eco', 'Foxtrote', 'Golfe', 'Hotel', 'India', 'Julieta'])[n - 10] || ' Sintetico' $$;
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
create function pg_temp.dados(k int) returns jsonb language sql stable as $$ select privado.dados_do_email(pg_temp.oc(k)) $$;
create function pg_temp.recibos(variadic ks int[]) returns text language sql stable as
  $$ select string_agg(coalesce(pg_temp.dados(k) ->> 'autor_pendente', '-'), ' ' order by ordem) from unnest(ks) with ordinality u (k, ordem) $$;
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
create function pg_temp.decidir(k int, decisao text) returns void language plpgsql as $$
declare v text; v_regra text := case when decisao = 'retirar' then 'conteudo_intimo' end;
begin
  v := pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, %L, null, false, %L)', pg_temp.oc(k), decisao,
                            'Motivo escrito pela equipe', pg_temp.id(3), '{}', v_regra));
  perform privado.operacao_decidir_denuncia(pg_temp.oc(k), decisao, 'Motivo escrito pela equipe', pg_temp.id(3), '{}', v::jsonb ->> 'confirmacao',
                                            false, v_regra);
end $$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1022.invalid',
       now(), now(), false, false
  from unnest(array[3] || array(select generate_series(11, 20))) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', case when n = 3 then 'Operadora Sintética' else pg_temp.nome(n) end, 'p' || n || '@t1022.invalid',
       '1990-01-01', '2026-11-13', now()
  from unnest(array[3] || array(select generate_series(11, 20))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 20) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(500 + n), pg_temp.id(n), null, 'profissional', 'foto_perfil', 'perfil/1022-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from generate_series(11, 20) n;
update privado.denuncia_urgente_chave set ligada = true;
select privado.mudar_limite_do_aviso(100, 100, 100, 100, 100, 100, 100, pg_temp.id(3), 'valores de teste');

-- ── A. A porta está inteira ───────────────────────────────────────────────────
select ok(not ('sem_conta' = any (privado.falta_para_ligar_denuncia_urgente())), 'A1: a condição do aviso sem conta está cumprida');
select ok(not has_function_privilege('authenticated', 'privado.expurgar_avisos_sem_conta(integer)', 'execute')
          and not has_function_privilege('anon', 'privado.expurgar_avisos_sem_conta(integer)', 'execute'), 'A2: o app não apaga nada');

-- ── B. O recibo a quem avisou, com teto por endereço ──────────────────────────
-- Com a idade respondida: sem ela, o primeiro aviso a quem publicou espera uma pessoa.
select pg_temp.avisar(1, 11, '{"email":"mesma@aviso.invalid","parece_menor":"nao"}');
select pg_temp.avisar(2, 12, '{"email":"MESMA@aviso.invalid"}');
select pg_temp.avisar(3, 13, '{"email":"mesma@aviso.invalid"}');
select pg_temp.avisar(4, 14, '{"email":"mesma@aviso.invalid"}');
select is(pg_temp.recibos(1, 2, 3, 4), 'true true true false', 'B1: há um teto por endereço, maiúscula ou não');
select is(pg_temp.dados(1) ->> 'autor_email', 'mesma@aviso.invalid', 'B2: o recibo vai ao endereço do aviso');
select pg_temp.avisar(5, 15);
select is(pg_temp.recibos(5), 'true', 'B3: outro endereço não é afetado');
select pg_temp.agora('2027-02-12 03:00:00');
select pg_temp.avisar(6, 16, '{"email":"mesma@aviso.invalid"}');
select is(pg_temp.recibos(6), 'false', 'B4: virar o dia não zera o teto');
select pg_temp.agora('2027-02-12 12:01:00');
select pg_temp.avisar(7, 17, '{"email":"mesma@aviso.invalid"}');
select is(pg_temp.recibos(7), 'true', 'B5: passadas 24 horas, sai');

-- ── C. O que o e-mail precisa saber ───────────────────────────────────────────
select is(pg_temp.dados(5) #>> '{sem_conta,falta_dado}', 'false', 'C1: conteúdo localizado não pede dado');
select pg_temp.avisar(8, null);
select is(pg_temp.dados(8) #>> '{sem_conta,falta_dado}', 'true', 'C2: perfil não localizado pede o dado');
select pg_temp.avisar(9, 18, '{"conteudo":"nenhum"}');
select is(pg_temp.dados(9) #>> '{sem_conta,falta_dado}', 'false', 'C3: o que não está no Frila não pede dado');
select pg_temp.avisar(10, null, '{"parece_menor":"sim"}');
select is(pg_temp.dados(10) #>> '{sem_conta,falta_dado}', 'false', 'C4: no caso separado vai só o recibo');
select is(pg_temp.dados(8) ->> 'autor_email', 'a8@aviso.invalid', 'C5: o pedido do dado também vai a quem avisou');

-- ── D. A decisão sempre chega ─────────────────────────────────────────────────
select is(pg_temp.dados(4) ->> 'autor_pendente', 'false', 'D1: este ficou sem recibo, pelo teto');
select pg_temp.decidir(4, 'manter');
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc(4)) ->> 'para', 'mesma@aviso.invalid',
          'D2: a decisão vai assim mesmo');
select pg_temp.decidir(5, 'retirar');
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc(5)) - 'protocolo',
          '{"modelo":"denuncia_retirado","para":"a5@aviso.invalid","motivo":"Motivo escrito pela equipe"}'::jsonb, 'D3: a retirada também');

-- ── E. A quem publicou ────────────────────────────────────────────────────────
select is(privado.dados_do_email_da_decisao('conteudo_escondido', pg_temp.escondido(1)) ? 'por_pessoa', false,
          'E1: escondido pelo automático');
select is(privado.dados_do_email_da_decisao('conteudo_escondido', pg_temp.escondido(1)) ? 'protocolo', false,
          'E2: a quem publicou não vai o número da denúncia');
select pg_temp.avisar(11, 19, '{}', null);
create temp table mao as select privado.esconder_conteudo(pg_temp.oc(11)) as id;
select is(privado.dados_do_email_da_decisao('conteudo_escondido', (select id from mao)) ->> 'por_pessoa', 'true',
          'E3: escondido por uma pessoa, o primeiro aviso o diz');

-- ── F. A tabela ───────────────────────────────────────────────────────────────
select throws_ok(format('update privado.aviso_sem_conta set email = null where ocorrencia_id = %L', pg_temp.oc(5)), '23514', null,
                 'F1: nome e e-mail só faltam depois de apagados pelo prazo');

-- ── H. Criança sem alerta próprio entra no junto, contada ─────────────────────
create function pg_temp.criancas_no_junto() returns int language plpgsql as $$
begin
  delete from privado.alerta_emitido where codigo = 'avisos_sem_conta';
  perform privado.vigiar_avisos_sem_conta();
  return (select (m.message #>> '{detalhes,criancas}')::int from pgmq.q_email m
           where m.message ->> 'codigo' = 'avisos_sem_conta' order by m.msg_id desc limit 1);
end $$;
create temp table antes_crianca as select pg_temp.criancas_no_junto() as n;
-- Sem alerta próprio na hora: o teto é zero.
select privado.mudar_limite_do_aviso(100, 100, 100, 100, 0, 100, 100, pg_temp.id(3), 'valores de teste');
select pg_temp.avisar(20, 20, '{"parece_menor":"sim"}');
select is((select juntado from privado.aviso_sem_conta where ocorrencia_id = pg_temp.oc(20)), true, 'H1: passado o teto, a criança vai no junto');
select is((select count(*)::int from privado.alerta_emitido where codigo = 'caso_separado_' || left(replace(pg_temp.oc(20)::text, '-', ''), 8)), 0,
          'H2: sem o alerta próprio do caso separado');
select is(pg_temp.criancas_no_junto() - (select n from antes_crianca), 1, 'H3: e o junto a conta à parte');

-- ── G. Os prazos ──────────────────────────────────────────────────────────────
select pg_temp.agora('2027-08-11 11:00:00');
select is(privado.expurgar_avisos_sem_conta() ->> 'enderecos', '0', 'G1: antes de 6 meses o endereço fica');
select pg_temp.agora('2027-08-13 00:00:00');
select privado.expurgar_avisos_sem_conta();
select is((select count(*)::int from privado.denuncia_detalhe where ocorrencia_id in (pg_temp.oc(4), pg_temp.oc(5)) and ip is not null), 0,
          'G2: passados 6 meses, o endereço sai');
select is((select d.ip is not null from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(1)), true,
          'G3: o do caso que ainda se apura fica');
select is((select count(*)::int from privado.aviso_sem_conta where email like '%@aviso.invalid' and nome is not null) > 0, true,
          'G4: e o nome e o e-mail ficam, à espera da decisão e dos 12 meses');
select pg_temp.agora('2028-02-20 00:00:00');
-- Uma ordem de autoridade segura o caso 5: ele espera.
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('conta', pg_temp.id(15), 'ofício sintético', array['ocorrencia'], pg_temp.id(3));
select privado.expurgar_avisos_sem_conta();
select is((select s.nome is null and s.email is null and s.perfil_nome is null and s.identidade is null and s.apagado_em is not null
              and o.relato is null
             from privado.aviso_sem_conta s join public.ocorrencia o on o.id = s.ocorrencia_id where o.id = pg_temp.oc(4)), true,
          'G5: 12 meses depois da decisão, nome, e-mail e relato saem');
select is((select s.email from privado.aviso_sem_conta s where s.ocorrencia_id = pg_temp.oc(5)), 'a5@aviso.invalid',
          'G6: o que uma ordem de autoridade segura, fica');
select is((select s.email from privado.aviso_sem_conta s where s.ocorrencia_id = pg_temp.oc(6)), 'mesma@aviso.invalid',
          'G7: sem decisão, o prazo nem começa');
select ok((select privado.executar_retencao_diaria()) is not null and exists (
            select 1 from pg_proc p where p.oid = 'privado.executar_retencao_diaria()'::regprocedure
               and p.prosrc like '%expurgar_avisos_sem_conta%'), 'G8: entra na rotina diária de retenção');

select * from finish();
rollback;
