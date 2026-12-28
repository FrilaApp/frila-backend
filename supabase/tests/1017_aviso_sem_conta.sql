-- 1017_aviso_sem_conta.sql
--
-- Aviso de quem não tem conta (20261225360000, contrato 0.2.155): privado.notificar_conteudo, e o que lia o autor da denúncia.
--   Contas: 1 é da casa 21; 2 é da casa 22; 3 é da equipe (operação); 4 e 5 são da área da equipe; 11 a 16 são profissionais.
--   11 "Marina Sintetica Alves" e 12 "Marina Andrade" têm o mesmo nome curto. 13 "Joana Prado" é única. 14 "Rosa Lima" está suspensa.
--   15 "Vera Dias" foi anonimizada. 16 "Trevo Dourado" tem o nome da casa 22.
-- O que a segunda parte decide (limite, sem origem, depois de manter, alerta junto) está no 1021: aqui o limite é alto e todo aviso
-- tem origem, para o esconder não depender dele.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1017';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(80);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10170000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- O aviso, com o que o teste não disser preenchido. `k` é a chave, e também o apelido da ocorrência.
create temp table aviso (k int primary key, r jsonb);
create function pg_temp.avisar(k int, extra jsonb default '{}', ip text default '189.6.9.9') returns jsonb language plpgsql as $$
declare r jsonb;
begin
  r := privado.notificar_conteudo(jsonb_strip_nulls(jsonb_build_object(
         'nome', 'Quiteria Avisante', 'email', 'quiteria@aviso.invalid', 'papel', 'vitima', 'motivo', 'conteudo_intimo',
         'conteudo', 'foto_perfil', 'relato', 'Relato sintético do aviso ' || k, 'chave', pg_temp.id(9000 + k)) || extra), ip);
  delete from aviso a where a.k = avisar.k;
  insert into aviso select avisar.k, r;
  return r;
end $$;
create function pg_temp.oc(k int) returns uuid language sql stable as $$ select (r #>> '{corpo,protocolo}')::uuid from aviso where aviso.k = oc.k $$;
create function pg_temp.achados(k int) returns int language sql stable as
  $$ select a.achados from privado.aviso_sem_conta a where a.ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.fez(k int) returns text language sql stable as
  $$ select d.automatico from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.recusa(extra jsonb) returns text language plpgsql as $$
declare r jsonb;
begin
  r := privado.notificar_conteudo(jsonb_build_object('nome', 'Quiteria Avisante', 'email', 'quiteria@aviso.invalid', 'papel', 'vitima',
         'motivo', 'conteudo_intimo', 'conteudo', 'foto_perfil', 'relato', 'Relato sintético do aviso', 'chave', gen_random_uuid()) || extra);
  return (r ->> 'status') || ' ' || coalesce(r ->> 'code', '') || ' ' || coalesce(r ->> 'details', '');
end $$;
create function pg_temp.alertas(prefixo text, k int) returns bigint language sql stable as
  $$ select count(*) from privado.alerta_emitido where codigo = prefixo || left(replace(pg_temp.oc(k)::text, '-', ''), 8) $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  execute sql into r;
  return r::text;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;

-- ── Massa ─────────────────────────────────────────────────────────────────────
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1017.invalid',
       now(), now(), false, false
  from unnest(array[1, 2, 3, 4, 5, 11, 12, 13, 14, 15, 16]) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em, estado)
select pg_temp.id(n), case when n < 3 then 'contratante' else 'profissional' end::public.perfil_conta, nome,
       'p' || n || '@t1017.invalid', '1990-01-01', '2026-11-13', now(), case when n = 14 then 'suspensa' else 'ativa' end::public.estado_conta
  from (values (1, 'Dona Sintética'), (2, 'Dono Sintético'), (3, 'Operadora Sintética'), (4, 'Ana Equipe'), (5, 'Bruno Equipe'),
               (11, 'Marina Sintetica Alves'), (12, 'Marina Andrade'), (13, 'Joana Prado'), (14, 'Rosa Lima'), (15, 'Vera Dias'),
               (16, 'Trevo Dourado')) v (n, nome);
select privado.excluir_conta(pg_temp.id(15));
update public.usuario set nome = 'Vera Dias' where id = pg_temp.id(15);
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), nome, '101700000001' || n, 'food_service', 'Rua Sintética 1017', 'POINT(-47.8822 -15.7942)', regiao
  from (values (21, 'Bar Sintético Um', 'Plano Piloto'), (22, 'Trevo Dourado', 'Ceilândia')) v (n, nome, regiao);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15, 16]) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(500 + n), pg_temp.id(n), null, 'profissional', 'foto_perfil', 'perfil/1017-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from unnest(array[11, 12, 13, 14, 16]) n;
-- Só a segunda Marina atende no Lago Sul; a Joana, no Plano Piloto.
insert into public.profissional_regiao (profissional_id, regiao_id)
select pg_temp.id(100 + n), r.id from (values (12, 'Lago Sul'), (13, 'Plano Piloto')) v (n, nome) join public.regiao_administrativa r on r.nome = v.nome;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1017', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe Sintético', 'Traje sintético',
       'Observação sintética', 'urgencia', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00', 'publicada'
  from unnest(array[31, 32]) v;
update privado.denuncia_urgente_chave set ligada = true;
select privado.mudar_limite_do_aviso(100, 100, 100, 100, 100, 100, 100, pg_temp.id(3), 'teste');

-- ── A. Quem pode ──────────────────────────────────────────────────────────────
select is((select count(*)::int from unnest(array['privado.notificar_conteudo(jsonb,text)', 'privado.perfis_do_aviso(text,text,text,text,text)',
                                                  'privado.endereco_de_origem(text)', 'privado.recibo_do_aviso(uuid)']) f
            cross join unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')),
          0, 'A1: nenhuma função do aviso é executável por anon ou authenticated');
select ok(has_function_privilege('service_role', 'privado.notificar_conteudo(jsonb,text)', 'execute'), 'A2: a Edge Function chega pelo service_role');
select is((select count(*)::int from unnest(array['anon', 'authenticated']) papel
            where has_table_privilege(papel, 'privado.aviso_sem_conta', 'select, insert, update, delete')), 0,
          'A3: ninguém do app lê nem escreve o que a pessoa informou');
select throws_like($$ insert into public.ocorrencia (tipo, motivo) values ('suporte', 'sem autor') $$,
  '%ocorrencia_sem_autor_so_em_denuncia%', 'A4: só a denúncia pode não ter autor');

-- ── B. Recusas ────────────────────────────────────────────────────────────────
select is((select array_agg(pg_temp.recusa(jsonb_build_object(c, null)) order by i)
             from unnest(array['nome', 'email', 'papel', 'motivo', 'conteudo', 'relato', 'chave']) with ordinality t(c, i)),
          array['422 campo_obrigatorio nome', '422 campo_obrigatorio email', '422 campo_obrigatorio papel', '422 campo_obrigatorio motivo',
                '422 campo_obrigatorio conteudo', '422 campo_obrigatorio relato', '422 campo_obrigatorio chave'],
          'B1: cada obrigatório que falta diz o seu nome');
select is(pg_temp.recusa('{"papel":"representante"}'), '422 campo_obrigatorio representacao', 'B2: o representante diz como representa');
select is((select array_agg(pg_temp.recusa(t.e) order by t.i) from (values
             (1, '{"motivo":"outro"}'::jsonb), (2, '{"conteudo":"selfie"}'), (3, '{"email":"sem-arroba"}'), (4, '{"relato":"curto"}'),
             (5, '{"nome":"A"}'), (6, '{"perfil_tipo":"casa"}'), (7, '{"parece_menor":"talvez"}'), (8, '{"representacao":"advogado"}'),
             (9, '{"relato":123456789012}'), (10, '{"chave":"abc"}')) t (i, e)),
          array['422 campo_invalido motivo', '422 campo_invalido conteudo', '422 campo_invalido email', '422 campo_invalido relato',
                '422 campo_invalido nome', '422 campo_invalido perfil_tipo', '422 campo_invalido parece_menor',
                '422 campo_invalido representacao', '422 campo_invalido relato', '422 campo_invalido chave'],
          'B3: cada campo inválido diz o seu nome');
select is(pg_temp.recusa(jsonb_build_object('relato', repeat('é', 2000))), '200  ', 'B4: 2.000 letras acentuadas cabem');
select is((select count(*)::int from privado.aviso_sem_conta where email = 'quiteria@aviso.invalid'), 1, 'B5: e as recusas não gravaram nada');

-- ── C. Localizar ──────────────────────────────────────────────────────────────
select is((select array_agg(k order by k) from jsonb_object_keys(pg_temp.avisar(1, '{"perfil_nome":"joana  PRADO"}') -> 'corpo') k),
          array['criada_em', 'protocolo'], 'C1: a resposta diz só o protocolo e a hora');
select is(pg_temp.achados(1) || ' ' || pg_temp.fez(1), '1 escondeu', 'C2: nome igual, um perfil só: a foto sai do ar');
select is((select estado::text from privado.midia where id = pg_temp.id(513)), 'ocultada', 'C3: e fica ocultada');
select is((select usuario_id from public.ocorrencia where id = pg_temp.oc(1)), pg_temp.id(13), 'C4: o alvo é o perfil achado');
select is((select autor_id from public.ocorrencia where id = pg_temp.oc(1)), null, 'C5: sem autor');

select pg_temp.avisar(2, '{"perfil_nome":"Marina A."}');
select is(pg_temp.achados(2) || ' ' || coalesce(pg_temp.fez(2), 'nada'), '2 nada', 'C6: nome curto de duas pessoas: dois achados, nada sai');
select is((select estado::text from privado.midia where id = pg_temp.id(511)), 'aprovada', 'C7: a foto continua no ar');
select is(pg_temp.alertas('denuncia_urgente_', 2), 1::bigint, 'C8: e a equipe é avisada na hora');
select is((select usuario_id::text || estabelecimento_id::text from public.ocorrencia where id = pg_temp.oc(2)), null, 'C9: sem alvo');
select ok(privado.denuncia_decidir_ate(pg_temp.oc(2)) = privado.agora() + interval '2 hours', 'C10: com o prazo de urgente');

select pg_temp.avisar(3, '{"perfil_nome":"Marina Sintética Alves"}');
select is(pg_temp.achados(3) || ' ' || pg_temp.fez(3), '1 escondeu', 'C11: o nome inteiro separa as duas');

select pg_temp.avisar(4, '{"perfil_nome":"Trevo Dourado"}');
select is(pg_temp.achados(4), 2, 'C12: casa e pessoa de mesmo nome, sem o tipo, são dois');
select pg_temp.avisar(5, '{"perfil_nome":"Trevo Dourado","perfil_tipo":"profissional"}');
select is(pg_temp.achados(5) || ' ' || pg_temp.fez(5), '1 escondeu', 'C13: com o tipo, é um');
select pg_temp.avisar(6, '{"perfil_nome":"Rosa Lima"}');
select is(pg_temp.achados(6) || ' ' || pg_temp.fez(6), '1 escondeu', 'C14: conta suspensa entra: o conteúdo dela pode seguir no ar');
select pg_temp.avisar(7, '{"perfil_nome":"Vera Dias"}');
select is(pg_temp.achados(7), 0, 'C15: conta anonimizada não é achada');
select pg_temp.avisar(8, '{"perfil_nome":"Joana Prado","regiao":"Lago Sul"}');
select is(pg_temp.achados(8), 0, 'C16: região que não confere não acha');
select pg_temp.avisar(9, '{"perfil_nome":"Trevo Dourado","regiao":"ceilandia","perfil_tipo":"estabelecimento"}');
select is(pg_temp.achados(9), 1, 'C17: a região da casa confere sem acento');

-- O link da vaga, com uma marca de "fora do arquivo" à espera: quem avisa sem conta não tem arquivo, e o esconder não pode falhar.
insert into privado.marca_da_proxima_retirada (conteudo, referencia) values ('texto_vaga', pg_temp.id(31));
select pg_temp.avisar(10, jsonb_build_object('conteudo', 'texto_vaga', 'link', 'https://frilabr.com/app/v/' || pg_temp.id(31)));
select is(pg_temp.achados(10) || ' ' || pg_temp.fez(10), '1 escondeu', 'C18: o link da vaga acha e esconde o texto dela');
select is((select responsavel_local from public.vaga where id = pg_temp.id(31)), 'Texto não disponível', 'C19: o texto saiu');
select is((select responsavel_local from public.vaga where id = pg_temp.id(32)), 'Recebe Sintético', 'C20: a outra vaga fica');
select pg_temp.avisar(11, '{"conteudo":"texto_vaga","perfil_nome":"Bar Sintético Um"}');
select is(pg_temp.achados(11) || ' ' || coalesce(pg_temp.fez(11), 'nada'), '1 nada', 'C21: sem o link não se sabe qual vaga');
select is(pg_temp.alertas('aviso_um_perfil_', 11), 1::bigint, 'C22: o alerta diz que há um perfil só');

select pg_temp.avisar(12, '{"conteudo":"nao_sei","perfil_nome":"Joana Prado"}');
select is(pg_temp.achados(12) || ' ' || coalesce(pg_temp.fez(12), 'nada'), '1 nada', 'C23: "não sei" não esconde sozinho');
select is(pg_temp.alertas('aviso_um_perfil_', 12) + pg_temp.alertas('denuncia_urgente_', 12), 1::bigint, 'C24: e alerta uma vez, com um perfil');
select ok(privado.denuncia_decidir_ate(pg_temp.oc(12)) = privado.agora() + interval '2 hours', 'C25: com o prazo de urgente');
select pg_temp.avisar(13, '{"conteudo":"nenhum","perfil_nome":"Joana Prado"}');
select is(pg_temp.achados(13) + pg_temp.alertas('denuncia_urgente_', 13) + pg_temp.alertas('aviso_um_perfil_', 13), 0::bigint,
          'C26: fora do Frila não se procura nem se alerta');

-- Dois de mesmo nome: a região não desempata. Um só: a região tem de confirmar.
select pg_temp.avisar(14, '{"perfil_nome":"Marina A.","regiao":"Lago Sul"}');
select is(pg_temp.achados(14) || ' ' || coalesce(pg_temp.fez(14), 'nada'), '2 nada', 'C27: mesmo nome e região de uma só: ninguém é escondido');
select is((select estado::text from privado.midia where id = pg_temp.id(512)), 'aprovada', 'C28: a foto dela fica no ar');
select is((select juntado::text || ' ' || pg_temp.alertas('denuncia_urgente_', 14) from privado.aviso_sem_conta where ocorrencia_id = pg_temp.oc(14)),
          'true 0', 'C29: repete o que o aviso 2 já disse, e vai no alerta junto');
select is((select count(*)::int from privado.perfis_do_aviso('foto_perfil', null, 'Joana Prado', 'plano piloto', null)), 1,
          'C30: um só com o nome, e a região confirma');

-- O link: só endereço nosso, de rota de vaga, inteiro. Vaga encerrada continua sendo da casa.
create function pg_temp.pelo_link(l text) returns int language sql stable as
  $$ select count(*)::int from privado.perfis_do_aviso('texto_vaga', null, null, null, l) $$;
select is((select array_agg(pg_temp.pelo_link(replace(l, 'ID', pg_temp.id(32)::text)) order by i) from unnest(array[
             'https://frilabr.com/app/v/ID', 'https://www.frilabr.com/app/vagas/ID?de=aviso', 'frilabr.com/app/painel/vagas/ID#topo',
             '  HTTPS://FRILABR.COM:443/app/v/ID/  ']) with ordinality t (l, i)),
          array[1, 1, 1, 1], 'C31: os endereços de vaga do Frila');
select is((select array_agg(pg_temp.pelo_link(replace(l, 'ID', pg_temp.id(32)::text)) order by i) from unnest(array[
             'https://frilabr.com.exemplo.invalid/app/v/ID', 'https://exemplo.invalid/https://frilabr.com/app/v/ID',
             'https://frilabr.com@exemplo.invalid/app/v/ID', 'veja em https://frilabr.com/app/v/ID', 'http://frilabr.com/app/v/ID',
             'https://frilabr.com/app/casa/busca/ID', 'https://frilabr.com/app/v/ID/mais', 'https://frilabr.com/v/ID', 'ID']) with ordinality t (l, i)),
          array[0, 0, 0, 0, 0, 0, 0, 0, 0], 'C32: outro domínio, outra rota e trecho no meio de um texto não valem');
update public.vaga set estado = 'encerrada' where id = pg_temp.id(32);
select is(pg_temp.pelo_link('https://frilabr.com/app/v/' || pg_temp.id(32)), 1, 'C33: a vaga encerrada continua apontando a casa');

-- ── D. Repetir ────────────────────────────────────────────────────────────────
create temp table antes as select (select count(*) from public.ocorrencia) o, (select count(*) from pgmq.q_email) e;
select is(privado.notificar_conteudo(jsonb_build_object('nome', 'Outro Nome', 'chave', pg_temp.id(9001))),
          (select r from aviso where k = 1), 'D1: a mesma chave devolve o mesmo protocolo, seja qual for o resto');
select is((select count(*) from public.ocorrencia) || ' ' || (select count(*) from pgmq.q_email), (select o || ' ' || e from antes),
          'D2: sem outra ocorrência, sem outro e-mail');

-- ── E. Origem e volume ────────────────────────────────────────────────────────
select pg_temp.avisar(20, '{"perfil_nome":"Ninguém Assim"}', '2804:14c:1:2::9');
select is((select host(ip) from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc(20)), '2804:14c:1:2::9', 'E1: o endereço público fica');
select is((select array_agg(privado.endereco_de_origem(x) is null order by i) from
             unnest(array['10.0.0.1', '127.0.0.1', '203.0.113.7', '::1', 'fe80::1', '189.6.1.1/32', 'não é endereço', null]) with ordinality t(x, i)),
          array[true, true, true, true, true, true, true, true], 'E2: reservado, com máscara ou torto não se guarda');
select pg_temp.avisar(n, jsonb_build_object('perfil_nome', 'Joana Prado'), '189.6.1.1') from generate_series(21, 24) n;
select is((select count(*)::int from aviso where k between 21 and 24 and r ->> 'status' = '200'), 4, 'E3: nenhum é recusado por limite');
select is((select count(*)::int from privado.alerta_emitido where codigo = 'denuncias_urgentes_em_volume'), 1, 'E4: o quarto do dia só avisa a equipe');

-- ── F. Chave desligada ────────────────────────────────────────────────────────
update privado.denuncia_urgente_chave set ligada = false;
select pg_temp.avisar(30, '{"perfil_nome":"Marina Andrade","conteudo":"nome"}');
select is(pg_temp.achados(30) || ' ' || coalesce(pg_temp.fez(30), 'nada'), '1 nada', 'F1: desligada, o aviso é aceito e nada sai');
select is(pg_temp.alertas('aviso_um_perfil_', 30), 1::bigint, 'F2: e a equipe é avisada');
update privado.denuncia_urgente_chave set ligada = true;

-- ── G. O que lia o autor: fila, exportação, alertas e e-mail da equipe ────────
select ok((select count(*) from privado.moderacao_pendente() m where m.ocorrencia_id in (pg_temp.oc(1), pg_temp.oc(2))) = 2,
          'G1: a fila mostra o aviso achado e o não achado');
select is((select (d ->> 'autor_pendente') || ' ' || coalesce(d ->> 'autor_email', 'sem') || ' ' || (d ->> 'equipe_pendente')
             from privado.dados_do_email(pg_temp.oc(2)) d), 'true quiteria@aviso.invalid true', 'G2: o e-mail da equipe sai, e o de quem avisou vai ao endereço do aviso');
select is((select d ->> 'equipe_pendente' from privado.dados_do_email(pg_temp.oc(1)) d), 'false', 'G2a: o que já saiu do ar não tem e-mail próprio');
select ok((select privado.meus_dados_sem_documento(pg_temp.id(13))::text !~* 'quiteria|aviso\.invalid'),
          'G3: o arquivo de dados de quem foi denunciado não traz quem avisou');
select is((select (x ->> 'papel') || ' ' || coalesce(x ->> 'motivo', 'sem motivo')
             from jsonb_array_elements(privado.meus_dados_sem_documento(pg_temp.id(13)) -> 'ocorrencias') x where x ->> 'id' = pg_temp.oc(1)::text),
          'alvo sem motivo', 'G4: e traz este aviso, pelo id, como alvo e sem o motivo');

select ok((select c.convalidated from pg_constraint c where c.conname = 'ocorrencia_sem_autor_so_em_denuncia'),
          'G5: a regra do autor vale também para as linhas antigas');

-- ── H. Decidir, sem revelar, e repetir depois de mantido ──────────────────────
select is(pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L)', pg_temp.oc(6), 'manter',
          'A foto da Quiteria segue as regras', pg_temp.id(3))), 'motivo_revela nome', 'H1: o motivo não pode dizer o nome de quem avisou');
select is(pg_temp.tenta(format('select to_jsonb(privado.conferir_nota_da_foto(%L, %L))', 'A foto que Quiteria apontou segue no ar', pg_temp.id(513))),
          'motivo_revela nome', 'H1a: a nota sobre a foto também não diz o nome de quem avisou');
select is(pg_temp.tenta(format('select to_jsonb(privado.conferir_nota_da_foto(%L, %L))', 'A foto segue as regras', pg_temp.id(513))),
          '"A foto segue as regras"', 'H1b: sem nome, a nota passa');
update public.usuario set email = 'quiteria@aviso.invalid' where id = pg_temp.id(3);
select lives_ok(format('select privado.exigir_equipe_sem_relacao(%L, %L)', pg_temp.id(3), pg_temp.oc(6)),
          'H2: o e-mail digitado no aviso não impede ninguém');
select is((select operador_id from privado.aviso_citacao where ocorrencia_id = pg_temp.oc(6)), pg_temp.id(3), 'H2a: e fica anotado');
update public.usuario set email = 'p3@t1017.invalid' where id = pg_temp.id(3);
create temp table previa as select pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L)', pg_temp.oc(6), 'manter',
          'A foto está dentro das regras', pg_temp.id(3)))::jsonb ->> 'confirmacao' as c;
select lives_ok(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, %L, %L)', pg_temp.oc(6), 'manter',
          'A foto está dentro das regras', pg_temp.id(3), '{}', (select c from previa)), 'H3: a equipe mantém a foto de um aviso sem conta');
select is((select estado::text from privado.midia where id = pg_temp.id(514)), 'aprovada', 'H4: e ela volta');
select pg_temp.avisar(40, '{"perfil_nome":"Rosa Lima"}');
select is(pg_temp.fez(40), 'contestacao', 'H5: o mesmo e-mail, de novo, é contestação e não esconde');

-- ── I. Responder a quem denunciou e má-fé ─────────────────────────────────────
select ok(privado.operacao_encerrar_denuncia(pg_temp.oc(2), 'Analisada, caso sintético', pg_temp.id(3)) is not null, 'I1: o não achado se encerra');
select is((select r.para || ' ' || r.conta_excluida from privado.denuncias_a_responder() r where r.ocorrencia_id = pg_temp.oc(2)),
          'quiteria@aviso.invalid false', 'I2: falta responder, e o endereço é o do aviso');
select is(pg_temp.tenta(format('select privado.operacao_registrar_resposta_de_denuncia(%L, %L, %L)', pg_temp.oc(2), 'sem_resposta_conta_excluida',
          pg_temp.id(3))), 'conta_ativa -', 'I3: não se dá por conta excluída: há para onde responder');
select ok(privado.operacao_registrar_resposta_de_denuncia(pg_temp.oc(2), 'F1', pg_temp.id(3)) is not null, 'I4: a resposta à mão se registra');
select is(pg_temp.tenta(format('select privado.operacao_reconhecer_ma_fe(%L, %L, %L)', pg_temp.oc(2), 'Motivo sintético do caso', pg_temp.id(3))),
          'denuncia_sem_conta -', 'I5: sem conta não há má-fé a reconhecer');

-- ── J. Área da equipe ─────────────────────────────────────────────────────────
create function pg_temp.sessao(n int) returns uuid language sql immutable as
  $$ select ('10170000-0000-4000-9000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.eq(funcao text, n int, corpo jsonb default '{}') returns jsonb language plpgsql as $$
declare r jsonb;
begin
  execute format('select privado.%I($1, $2, $3)', funcao) into r using pg_temp.id(n), pg_temp.sessao(n), corpo;
  return r;
end $$;
insert into auth.sessions (id, user_id, created_at, updated_at) values (pg_temp.sessao(4), pg_temp.id(4), now(), now());
insert into privado.sessoes_verificadas (session_id, usuario_id, verificada_em) values (pg_temp.sessao(4), pg_temp.id(4), privado.agora());
select privado.equipe_por(pg_temp.id(4), pg_temp.id(3), 'primeira pessoa');
create temp table cod as select pg_temp.eq('equipe_pedir_codigo', 4) ->> 'codigo' as c;
select pg_temp.eq('equipe_confirmar_codigo', 4, jsonb_build_object('codigo', (select c from cod)));
select pg_temp.eq('equipe_aceitar_termo', 4, '{"termo_versao":"2026-12-26"}');

select is((select count(*)::int from jsonb_array_elements(pg_temp.eq('equipe_fila', 4) #> '{corpo,casos}') c
            where c ->> 'id' in (pg_temp.oc(1)::text, pg_temp.oc(20)::text)), 2, 'J1: a fila do painel traz o achado e o não achado');
create temp table visto as select k, pg_temp.eq('equipe_caso_abrir', 4, jsonb_build_object('id', pg_temp.oc(k))) as r from unnest(array[1, 20]) k;
select is((select string_agg(r ->> 'status', ' ' order by k) from visto), '200 200', 'J2: os dois casos abrem, com perfil e sem');
select is((select count(*)::int from visto where r::text ~* 'quiteria|aviso\.invalid'), 0, 'J3: abrir o caso não mostra quem avisou');
select is((select pg_temp.eq('equipe_assumir', 4, jsonb_build_object('id', pg_temp.oc(20), 'versao', r #>> '{corpo,versao}',
             'chave', gen_random_uuid())) #>> '{corpo,situacao}' from visto where k = 20), 'comigo', 'J4: o caso sem perfil se assume');
select is(pg_temp.eq('equipe_mostrar_quem_denunciou', 4, jsonb_build_object('id', pg_temp.oc(20), 'motivo', 'entender_relato')) -> 'corpo',
          '{"nome":"Quiteria Avisante"}'::jsonb, 'J5: e o nome é o do aviso');

-- ── K. Excluir a conta de quem foi denunciado ─────────────────────────────────
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(13)), 'K1: a conta com avisos sem autor se exclui');
select is((select count(*)::int from privado.aviso_sem_conta a join public.ocorrencia o on o.id = a.ocorrencia_id where o.usuario_id = pg_temp.id(13)) > 0,
          true, 'K2: e os avisos sobre ela continuam');

-- ── L. O que a tabela recusa, mesmo por gravação direta ───────────────────────
create temp table solta as
with o as (
  insert into public.ocorrencia (tipo, motivo, relato, chave_cliente, criada_em)
  values ('denuncia', 'conteudo_intimo', 'Ocorrência sintética sem aviso', gen_random_uuid(), privado.agora()) returning id)
select id from o;
-- Grava um aviso na ocorrência solta, com um campo trocado.
create function pg_temp.gravar(achados int default 0, conteudo text default 'nenhum', perfil_tipo text default null,
                               chave uuid default gen_random_uuid()) returns text language sql as $$
  select format('insert into privado.aviso_sem_conta (ocorrencia_id, chave, nome, email, conteudo, perfil_tipo, achados)
                 values (%L, %L, %L, %L, %L, %L, %L)',
                (select id from solta), chave, 'Quiteria Avisante', 'quiteria@aviso.invalid', conteudo, perfil_tipo, achados)
$$;
select throws_ok(pg_temp.gravar(achados => -1), '23514', null, 'L1: não há menos de zero perfis achados');
select throws_ok(pg_temp.gravar(conteudo => 'outro'), '23514', null, 'L2: o conteúdo é um dos que o aviso conhece');
select throws_ok(pg_temp.gravar(perfil_tipo => 'vaga'), '23514', null, 'L3: o tipo de perfil é profissional ou estabelecimento');
select throws_ok(pg_temp.gravar(chave => pg_temp.id(9001)), '23505', null, 'L4: dois avisos não têm a mesma chave');

select * from finish();
rollback;
