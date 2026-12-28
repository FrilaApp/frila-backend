-- 1022_aviso_sem_conta_emails.sql
--
-- Os e-mails do aviso de quem não tem conta, os prazos de guarda dele (20261225365000) e a equipe dizendo o perfil (20261225368000 e 20261225369000).
--   Conta 3: operação da equipe. 11 a 26: profissionais, um por conteúdo, cada um com a sua foto.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1022';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(92);
alter table public.ocorrencia alter column criada_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10220000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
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
create function pg_temp.decidir(k int, decisao text, outras int[] default '{}', publico boolean default false) returns void language plpgsql as $$
declare v text; v_regra text := case when decisao = 'retirar' then 'conteudo_intimo' end;
        v_outras uuid[] := coalesce((select array_agg(pg_temp.oc(o)) from unnest(outras) o), '{}');
begin
  v := pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, %L, null, %L, %L)', pg_temp.oc(k), decisao,
                            'Motivo escrito pela equipe', pg_temp.id(3), v_outras, publico, v_regra));
  perform privado.operacao_decidir_denuncia(pg_temp.oc(k), decisao, 'Motivo escrito pela equipe', pg_temp.id(3), v_outras, v::jsonb ->> 'confirmacao',
                                            publico, v_regra);
end $$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1022.invalid',
       now(), now(), false, false
  from unnest(array[3] || array(select generate_series(11, 26))) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', case when n = 3 then 'Operadora Sintética' else pg_temp.nome(n) end, 'p' || n || '@t1022.invalid',
       '1990-01-01', '2026-11-13', now()
  from unnest(array[3] || array(select generate_series(11, 26))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 26) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(500 + n), pg_temp.id(n), null, 'profissional', 'foto_perfil', 'perfil/1022-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from generate_series(11, 26) n;
update privado.denuncia_urgente_chave set ligada = true;
select privado.mudar_limite_do_aviso(100, 100, 100, 100, 100, 100, 100, pg_temp.id(3), 'valores de teste');
-- por endereço, por origem, total por hora
create function pg_temp.tetos(e int, o int, h int) returns void language sql as $$
  select privado.mudar_limite_do_recibo(e, o, h, pg_temp.id(3), 'valores de teste')
$$;
select pg_temp.tetos(3, 100, 100);
select privado.mudar_limite_dos_emails_do_aviso(100000, 100000, 100000, 1, pg_temp.id(3), 'valores de teste');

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
select is(pg_temp.dados(8) ->> 'autor_email', 'a8@aviso.invalid', 'C5: sem saber o conteúdo, o recibo vai do mesmo jeito');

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

-- ── I. Aviso repetido: a decisão anterior não é dita na hora ──────────────────
select pg_temp.agora('2027-02-13 12:00:00');
select pg_temp.avisar(30, 22, '{"parece_menor":"nao"}');
select pg_temp.decidir(30, 'manter', '{}', true);
select pg_temp.avisar(31, 22, '{"parece_menor":"nao"}');
select is((pg_temp.dados(31) ->> 'mantido_antes') || ' ' || coalesce(pg_temp.dados(31) ->> 'resposta_pronta', 'sem motivo') || ' ' || (pg_temp.dados(31) ->> 'autor_pendente'),
          'true sem motivo true', 'I1: a equipe lê que já houve decisão; quem avisou recebe só o recibo');
select is((pg_temp.dados(31) #>> '{sem_conta,menor}') || ' ' || (pg_temp.dados(10) #>> '{sem_conta,menor}'), 'false true',
          'I2: o recibo da criança se escolhe pelo que a pessoa respondeu');

-- Mesmo que o caso fique ligado ao que a equipe manteve, o motivo pronto não sai para quem não tem conta.
update privado.denuncia_detalhe set escondido_id = pg_temp.escondido(30) where ocorrencia_id = pg_temp.oc(31);
select is((pg_temp.dados(31) ->> 'mantido_antes') || ' ' || coalesce(pg_temp.dados(31) ->> 'resposta_pronta', 'sem motivo') || ' ' ||
          coalesce(privado.motivo_da_resposta_pronta(pg_temp.oc(31)), 'nada'), 'true sem motivo Motivo escrito pela equipe',
          'I3: há motivo pronto no banco, e ele não vai');

-- ── J. O pedido do dado, por comando ──────────────────────────────────────────
select is(pg_temp.tenta(format('select privado.operacao_pedir_dado_do_aviso(%L, %L)', pg_temp.oc(8), pg_temp.id(3))) ~ '"pedido": true', true,
          'J1: a equipe pede o dado');
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'pedido_de_dado' and message ->> 'ocorrencia_id' = pg_temp.oc(8)::text), 1,
          'J2: o e-mail vai para a fila');
select is((select resolvido_em from public.ocorrencia where id = pg_temp.oc(8)), null, 'J3: o caso continua aberto');
select is(privado.dados_do_email_da_decisao('pedido_de_dado', pg_temp.oc(8)) - 'protocolo', '{"modelo":"pedido_de_dado","para":"a8@aviso.invalid"}'::jsonb,
          'J4: a quem avisou');
select lives_ok(format('select privado.registrar_email_da_decisao(%L, %L)', 'pedido_de_dado', pg_temp.oc(8)), 'J5: o envio se registra');
select is(pg_temp.tenta(format('select privado.operacao_pedir_dado_do_aviso(%L, %L)', pg_temp.oc(8), pg_temp.id(11))), 'sem_permissao operador_id',
          'J6: só a equipe pede');
select is(pg_temp.tenta(format('select privado.operacao_pedir_dado_do_aviso(%L, %L)', pg_temp.oc(30), pg_temp.id(3))), 'nao_encontrado ocorrencia_id',
          'J7: caso decidido não pede mais nada');

-- ── K. Os tetos do recibo ─────────────────────────────────────────────────────
select pg_temp.agora('2027-02-15 12:00:00');
select is((select count(distinct privado.chave_do_email(e))::int from unnest(array['joana@gmail.com', 'Jo.Ana+um@Gmail.com', ' j o a n a @googlemail.com', 'joana+x@googlemail.com.']) e),
          1, 'K1: a mesma caixa escrita de outro jeito conta junto');
select is((select count(distinct privado.chave_do_email(e))::int from unnest(array['jo.ana@outro.invalid', 'joana@outro.invalid', 'JOANA+y@outro.invalid']) e),
          2, 'K2: fora do Gmail, o ponto distingue');
select pg_temp.avisar(40, null, '{"email":"joana@gmail.com"}');
select pg_temp.avisar(41, null, '{"email":"Jo.Ana+um@Gmail.com"}');
select pg_temp.avisar(42, null, '{"email":"joa.na@googlemail.com"}');
select pg_temp.avisar(43, null, '{"email":"j.o.a.n.a+dois@gmail.com"}');
select is(pg_temp.recibos(40, 41, 42, 43), 'true true true false', 'K3: o teto do endereço vale para todas as escritas');
select is(pg_temp.avisar(44, null, '{}', null), '200', 'K4: sem origem assinada o aviso entra');
select is((pg_temp.dados(44) ->> 'autor_pendente') || ' ' || (pg_temp.dados(44) #>> '{sem_conta,recibo}'), 'false false',
          'K5: sem recibo, e a equipe é avisada');
select pg_temp.agora('2027-02-17 12:00:00');
select pg_temp.tetos(100, 2, 100);
select pg_temp.avisar(45, null, '{}', '2804:14c:5:5::1');
select pg_temp.avisar(46, null, '{}', '2804:14c:5:5:ffff::2');
select pg_temp.avisar(47, null, '{}', '2804:14c:5:5::3');
select pg_temp.avisar(48, null, '{}', '189.9.9.1');
select is(pg_temp.recibos(45, 46, 47, 48), 'true true false true', 'K6: há um teto por origem');
select pg_temp.agora('2027-02-19 12:00:00');
select pg_temp.tetos(100, 100, 2);
select pg_temp.avisar(49, null, '{}', '189.9.9.2');
select pg_temp.avisar(50, null, '{}', '189.9.9.3');
select is(pg_temp.avisar(51, null, '{}', '189.9.9.4'), '200', 'K7: passado o teto o aviso entra');
select is(pg_temp.recibos(49, 50, 51), 'true true false', 'K8: há um teto total por hora');
delete from privado.alerta_emitido where codigo = 'avisos_sem_conta';
select privado.vigiar_avisos_sem_conta();
select ok((select (m.message #>> '{detalhes,sem_recibo}')::int > 0 from pgmq.q_email m where m.message ->> 'codigo' = 'avisos_sem_conta'
            order by m.msg_id desc limit 1), 'K9: o junto conta quantos ficaram sem recibo');
select throws_ok('update privado.aviso_sem_conta_limite set recibos_por_hora = -1', '23514', null, 'K10: o teto não é negativo');
select is(pg_temp.tenta(format('select privado.mudar_limite_do_recibo(1, 1, 1, %L, %L)', pg_temp.id(11), 'x')), 'sem_permissao operador_id',
          'K11: só a equipe muda o teto');

-- ── L. A decisão de vários avisos do mesmo conteúdo ───────────────────────────
select pg_temp.agora('2027-02-21 12:00:00');
select pg_temp.tetos(100, 100, 100);
select pg_temp.avisar(60, 21, '{"email":"tres@gmail.com","parece_menor":"nao"}');
select pg_temp.avisar(61, 21, '{"email":"Tr.es+b@gmail.com","parece_menor":"nao"}');
select pg_temp.avisar(62, 21, '{"email":"outra@aviso.invalid","parece_menor":"nao"}');
select pg_temp.decidir(60, 'manter', array[61, 62]);
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc(60)) ->> 'modelo', 'denuncia_mantido', 'L1: o primeiro leva a decisão');
select privado.registrar_email_da_decisao('decisao_denuncia', pg_temp.oc(60));
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc(61)), '{"ja_enviada": true}'::jsonb,
          'L2: o mesmo endereço, escrito de outro jeito, não recebe outro no mesmo dia');
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc(62)) ->> 'para', 'outra@aviso.invalid', 'L3: outro endereço recebe o dele');
select pg_temp.agora('2027-02-23 12:00:00');
select pg_temp.avisar(63, 21, '{"email":"tres@gmail.com","parece_menor":"nao"}');
select pg_temp.decidir(63, 'manter');
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc(63)) ->> 'modelo', 'denuncia_mantido', 'L4: em outro dia, sai de novo');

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
-- Os casos: 4 decidido; 5 decidido e com ordem de autoridade; 1 e 6 sem decisão; 10 de criança.
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('conta', pg_temp.id(15), 'ofício sintético', array['ocorrencia'], pg_temp.id(3));
create function pg_temp.ip(k int) returns text language sql stable as
  $$ select case when d.ip is null then 'saiu' else 'ficou' end from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.pessoais(k int) returns text language sql stable as $$
  select case
           when s.nome is null and s.email is null and s.perfil_nome is null and s.identidade is null and s.apagado_em is not null
                and o.relato is null then 'saiu'
           when s.email is not null and s.nome is not null and o.relato is not null then 'ficou'
           else 'pela metade' end
    from privado.aviso_sem_conta s join public.ocorrencia o on o.id = s.ocorrencia_id where o.id = pg_temp.oc(k)
$$;

select pg_temp.agora('2027-08-11 11:00:00');
select is(privado.expurgar_avisos_sem_conta() ->> 'enderecos', '0', 'G1: antes de 6 meses o endereço fica');
select pg_temp.agora('2027-08-13 00:00:00');
select privado.expurgar_avisos_sem_conta();
select is(pg_temp.ip(4), 'saiu', 'G2: passados 6 meses, o endereço sai');
select is(pg_temp.ip(1) || ' ' || pg_temp.ip(6), 'saiu saiu', 'G3: sai também no caso sem decisão');
select is(pg_temp.ip(5), 'ficou', 'G4: com ordem de autoridade, fica');
select is(pg_temp.ip(10), 'ficou', 'G5: no caso de criança ou adolescente, fica');
select is(pg_temp.pessoais(4) || ' ' || pg_temp.pessoais(1), 'ficou ficou', 'G6: nome, e-mail e relato esperam os 12 meses');

select pg_temp.agora('2028-02-20 00:00:00');
select privado.expurgar_avisos_sem_conta();
select is(pg_temp.pessoais(4), 'saiu', 'G7: 12 meses depois da decisão, nome, e-mail e relato saem');
select is(pg_temp.pessoais(6), 'saiu', 'G8: sem decisão, saem 12 meses depois da chegada');
select is(pg_temp.pessoais(5), 'ficou', 'G9: com ordem de autoridade, ficam');
select is(pg_temp.pessoais(10), 'ficou', 'G10: no caso de criança ou adolescente, ficam');
select ok((select privado.executar_retencao_diaria()) is not null and exists (
            select 1 from pg_proc p where p.oid = 'privado.executar_retencao_diaria()'::regprocedure
               and p.prosrc like '%expurgar_avisos_sem_conta%'), 'G11: entra na rotina diária de retenção');

-- ── M. A equipe diz o perfil; o pedido do dado, a junção e o teto ─────────────
select pg_temp.agora('2029-03-01 12:00:00');
select pg_temp.tetos(100, 100, 1000);
create function pg_temp.pedir(k int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_pedir_dado_do_aviso(%L, %L)', pg_temp.oc(k), pg_temp.id(3))) $$;
create function pg_temp.dizer(k int, usuario int, casa int default null, conteudo text default null, op int default 3) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_dizer_o_perfil(%L, %L, %L, %L, %L, %L)', pg_temp.oc(k),
                                 pg_temp.id(usuario), pg_temp.id(casa), pg_temp.id(op), 'Respondeu com o link', conteudo)) $$;
create function pg_temp.fila() returns bigint language sql as $$ select count(*) from pgmq.q_email $$;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa Sintética ' || n, '102200000001' || n, 'food_service', 'Rua Sintética 1022', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from unnest(array[70, 71]) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
                         inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(80), pg_temp.id(71), (select id from public.funcao where nome = 'garçom'), '2029-03-12 21:00+00', '2029-03-13 02:00+00',
       'Rua Sintética 1022', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, false, false, false, 'Recebe Sintético', 'urgencia',
       gen_random_uuid(), pg_temp.id(26), '2029-03-01 10:00+00', 'publicada';
select pg_temp.avisar(100, null);
select pg_temp.avisar(101, null, '{"conteudo":"nao_sei"}');
select pg_temp.avisar(102, null, '{"parece_menor":"sim"}');
select ok(pg_temp.pedir(100) like '%"pedido": true%', 'M1: a equipe pede o dado');
select is(pg_temp.pedir(100), 'dado_ja_pedido_hoje -', 'M2: uma vez por dia');
select is(pg_temp.pedir(102), 'caso_separado -', 'M3: nunca no caso separado');
select pg_temp.agora('2029-03-02 12:00:00');
select ok(pg_temp.pedir(100) like '%"pedido": true%', 'M4: no outro dia, pode');
select is(pg_temp.dizer(100, null) || ' | ' || pg_temp.dizer(100, 23, 70), 'campo_invalido usuario_id | campo_invalido usuario_id', 'M6: um perfil, nem nenhum nem dois');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(24));
select is(pg_temp.dizer(100, 24, null, null, 24), 'sem_permissao operador_id', 'M7: ninguém diz o próprio perfil');
select ok((select o.usuario_id is null from public.ocorrencia o where o.id = pg_temp.oc(100)), 'M8: e nada fica gravado');
select is(pg_temp.dizer(101, 23), 'campo_invalido conteudo', 'M9: sem o conteúdo no aviso, a equipe diz qual é');
update privado.denuncia_detalhe set vaga_id = pg_temp.id(80) where ocorrencia_id = pg_temp.oc(101);
select is(pg_temp.dizer(101, null, 70, 'foto_perfil'), 'campo_invalido estabelecimento_id', 'M10: com vaga no caso, só a casa dela');
select ok(pg_temp.dizer(101, null, 71, 'foto_perfil') like '%foto_perfil%', 'M11: a casa da vaga passa');
create temp table antes as select pg_temp.fila() as fila, (select count(*) from privado.conteudo_escondido) as escondidos;
select ok(pg_temp.dizer(100, 23) like '%"conteudo": "foto_perfil"%', 'M12: o perfil é dito');
select ok((select a.fila = pg_temp.fila() and a.escondidos = (select count(*) from privado.conteudo_escondido) from antes a), 'M13: sem esconder e sem e-mail');
select ok((select s.perfil_dito_por = pg_temp.id(3) and s.perfil_dito_em = privado.agora() and s.perfil_dito_motivo = 'Respondeu com o link'
                  and s.identidade not like '?|%' from privado.aviso_sem_conta s where s.ocorrencia_id = pg_temp.oc(100)), 'M14: quem, quando e por quê');
-- O perfil que o servidor achou (e não escondeu, sem origem) não se troca por aqui.
select pg_temp.avisar(108, 22, '{}', null);
select is(pg_temp.dizer(108, 23), 'caso_ja_tem_perfil -', 'M15: o perfil achado não se troca');
select pg_temp.decidir(100, 'retirar');
select ok((select k.decisao = 'retirar' from privado.conteudo_escondido k where k.id = pg_temp.escondido(100))
          and (select m.estado <> 'aprovada' from privado.midia m where m.id = pg_temp.id(523)), 'M16: e a equipe retira');
select is(pg_temp.dizer(100, 23), 'denuncia_encerrada -', 'M17: caso encerrado não muda');
select ok(not has_function_privilege('authenticated', 'privado.operacao_dizer_o_perfil(uuid, uuid, uuid, uuid, text, text)', 'execute'), 'M18: o app não diz perfil');
select pg_temp.avisar(103, null, '{"email":"mesma@aviso.invalid"}');
select pg_temp.avisar(104, null, '{"email":"mesma@aviso.invalid"}');
select pg_temp.decidir(103, 'fora_do_frila');
select privado.registrar_email_da_decisao('decisao_denuncia', pg_temp.oc(103));
select pg_temp.decidir(104, 'fora_do_frila');
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc(104)) ->> 'modelo', 'denuncia_fora',
          'M19: conteúdo não achado não se junta: cada protocolo tem a sua resposta');
select pg_temp.agora('2029-03-05 12:00:00');
delete from privado.alerta_emitido where codigo = 'aviso_recibos_no_teto';
create temp table marca as select coalesce(max(msg_id), 0) as id from pgmq.q_email;
create function pg_temp.cheios() returns text language sql as
  $$ select coalesce(string_agg((select string_agg(k, ',' order by k) from jsonb_object_keys(m.message || (m.message -> 'detalhes')) k), ' '), '-')
       from pgmq.q_email m, marca where m.msg_id > marca.id and m.message ->> 'codigo' = 'aviso_recibos_no_teto' $$;
select pg_temp.tetos(100, 100, 2);
select pg_temp.avisar(105, null);
select is(pg_temp.cheios(), '-', 'M20: com vaga no teto, sem alerta');
select pg_temp.avisar(106, null);
select is(pg_temp.cheios(), 'codigo,detalhes,tipo,valor', 'M21: o teto encheu, a equipe é avisada, sem dado de quem avisou');
select pg_temp.avisar(107, null);
select is(pg_temp.cheios(), 'codigo,detalhes,tipo,valor', 'M22: no máximo um por hora');
select pg_temp.agora('2030-06-01 12:00:00');
select privado.expurgar_avisos_sem_conta();
select ok((select s.perfil_dito_motivo is null and s.perfil_dito_historico = '[]' and s.perfil_dito_por is not null from privado.aviso_sem_conta s where s.ocorrencia_id = pg_temp.oc(100)),
          'M23: o que a equipe escreveu sai com os outros dados');

-- ── N. Trocar e limpar o perfil dito; o caso separado; o conteúdo que acompanha ──
select pg_temp.agora('2031-03-01 12:00:00');
select pg_temp.tetos(100, 100, 1000);
create function pg_temp.dono(k int) returns uuid language sql stable as $$ select usuario_id from public.ocorrencia where id = pg_temp.oc(k) $$;
create function pg_temp.aviso(k int) returns privado.aviso_sem_conta language sql stable as
  $$ select s from privado.aviso_sem_conta s where s.ocorrencia_id = pg_temp.oc(k) $$;
select pg_temp.avisar(110, null, '{"parece_menor":"sim"}');
create temp table antes_n as select (select count(*) from privado.conteudo_escondido) as escondidos;
select ok(pg_temp.dizer(110, 25) like '%foto_perfil%', 'N1: o caso separado aceita o perfil');
select ok((select a.escondidos = (select count(*) from privado.conteudo_escondido) from antes_n a), 'N2: e nada sai do ar sozinho');
select privado.operacao_separar_denuncia(pg_temp.oc(110), 'Aviso com criança: esconder', pg_temp.id(3));
select isnt(pg_temp.escondido(110), null::uuid, 'N3: o "separar" esconde pelo caso');
-- O pedido de e-mail que o esconder enfileira não vira e-mail no caso separado.
select is(privado.dados_do_email_da_decisao('conteudo_escondido', pg_temp.escondido(110)), null::jsonb, 'N3b: sem avisar quem publicou');
select is(pg_temp.dizer(110, 26), 'conteudo_ja_escondido -', 'N4: com conteúdo escondido, o perfil não se troca');
select pg_temp.avisar(111, null);
create temp table original as select (pg_temp.aviso(111)).identidade as identidade;
select is(pg_temp.dizer(111, null), 'campo_invalido usuario_id', 'N5: sem perfil dito, não há o que limpar');
select pg_temp.dizer(111, 25);
select pg_temp.dizer(111, 26);
select is(pg_temp.dono(111), pg_temp.id(26), 'N6: perfil errado se troca');
select pg_temp.dizer(111, null);
select is(pg_temp.dono(111), null::uuid, 'N7: e se limpa');
select ok((pg_temp.aviso(111)).identidade = (select identidade from original)
          and jsonb_array_length((pg_temp.aviso(111)).perfil_dito_historico) = 3, 'N8: limpo, o aviso volta como chegou, com o histórico');
select pg_temp.avisar(113, null, '{"conteudo":"nenhum"}');
select ok(not privado.aviso_no_ar(pg_temp.oc(113)), 'N9: "não está no Frila" não conta como no ar');
select pg_temp.dizer(113, 26, null, 'foto_perfil');
select ok(privado.aviso_no_ar(pg_temp.oc(113)), 'N10: dito o que é, o alerta junto passa a contar');
select pg_temp.dizer(113, null);
select ok((pg_temp.aviso(113)).conteudo = 'nenhum'
          and (select d.conteudo = 'nenhum' from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(113)), 'N11: limpo, o conteúdo volta');

select * from finish();
rollback;
