-- 1055_contestacao_aceita.sql
--
-- A reanálise da contestação concluiu que houve violação: prévia e confirmação, e-mail com marca própria, 6 meses com alerta
-- e a foto que não fica presa (20261225401000). Ids `10550000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1055';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
set local frila.problema_no_endereco = 'nao';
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
select plan(41);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10550000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 é da casa; 3 é da equipe; 11 a 15 são denunciados; 21 a 29 denunciam, um por caso.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1055.invalid', now(), now(), false, false
  from unnest(array[1, 3, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta,
       case n when 15 then 'Zuleica Quirino Sintetica' when 44 then 'Yolanda Prazeres Sintetica' else 'Conta Sintética' end,
       'p' || n || '@t1055.invalid', '+55619990052' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42]) n;
update public.profissional set apresentacao = 'Apresentação original sintética', onde_trabalhei = 'Lugares originais sintéticos', cursos = array['Curso sintético']
 where id = pg_temp.id(111);
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1055', '99999999999900', 'food_service', 'Rua Sintética 1055', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1055, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe Sintético ' || v,
       'Observação sintética ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from unnest(array[31, 32]) v;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(50 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'perfil/1055-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from unnest(array[12, 13, 14]) n;
insert into storage.objects (bucket_id, name) select 'midia-perfil', 'perfil/1055-' || n || '.jpg' from unnest(array[12, 13, 14]) n;

create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int, conteudo text, vaga int default null, chamada int default null, turno int default null)
returns uuid language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.como(conta);
  v := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => pg_temp.id(alvo), motivo => 'violencia_mulher', relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, vaga_id => case when vaga is null then null else pg_temp.id(vaga) end,
    parece_menor => 'nao', papel => case when conteudo = 'nome' then 'outra_pessoa' end,
    chamada_id => case when chamada is null then null else pg_temp.id(chamada) end, turno_id => case when turno is null then null else pg_temp.id(turno) end);
  perform pg_temp.como(null);
  return (v ->> 'ocorrencia_id')::uuid;
end $$;
create temp table caso (k text primary key, oc uuid);
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.esc(k text) returns uuid language sql as $$
  select coalesce((select escondido_id from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc(k)),
                  (select id from privado.conteudo_escondido where conteudo = 'nome' and original ->> 'ocorrencia_id' = pg_temp.oc(k)::text)) $$;
create function pg_temp.manter(k text) returns void language sql as
  $$ select privado.aplicar_decisao(pg_temp.oc(k), 'manter', 'O conteúdo está dentro das regras', pg_temp.id(3), '{}', false, null) $$;
create function pg_temp.guardado(k text) returns jsonb language sql as
  $$ select nao_voltou - 'passou_em' from privado.conteudo_escondido where id = pg_temp.esc(k) $$;
create function pg_temp.marca(k text, acao text) returns jsonb language sql as
  $$ select privado.operacao_marcar_contestacao(pg_temp.oc(k), acao, 'Contestação recebida por e-mail', pg_temp.id(3)) $$;
create function pg_temp.le(k text, op int default 3) returns jsonb language sql as
  $$ select privado.operacao_ler_original(pg_temp.oc(k), 'Reexaminar o caso contestado', pg_temp.id(op)) $$;
create function pg_temp.rotina(em text) returns void language plpgsql as $$
begin
  perform pg_temp.agora(em);
  perform privado.apagar_conteudo_retirado_vencido();
end $$;


create function pg_temp.valida(k text) returns text language sql as
  $$ select (privado.apagar_original_validado(pg_temp.esc(k)) - 'o_que')::text $$;
-- O comando sem o código só mostra; com o código da prévia, faz.
create function pg_temp.previa(k text, regra text default 'ofensa', codigo text default null) returns jsonb language sql as
  $$ select privado.operacao_aceitar_contestacao(pg_temp.oc(k), regra, 'O texto ofende, na reanálise', pg_temp.id(3), codigo) $$;
create function pg_temp.aceita(k text, regra text default 'ofensa') returns jsonb language plpgsql as $$
begin
  return pg_temp.previa(k, regra, pg_temp.previa(k, regra) ->> 'confirmacao');
end $$;
create function pg_temp.decisao(k text) returns text language sql as $$
  select concat_ws('|', decisao, regra_aplicada, to_char(decidido_em at time zone 'UTC', 'YYYY-MM-DD')) from privado.conteudo_escondido where id = pg_temp.esc(k) $$;
create function pg_temp.fila(k text, tipo text) returns int language sql as $$
  select count(*)::int from pgmq.q_email where message ->> 'tipo' = tipo and message ->> 'escondido_id' = pg_temp.esc(k)::text $$;
create function pg_temp.envio(k text, tipo text) returns jsonb language sql as
  $$ select privado.dados_do_email_da_decisao(tipo, pg_temp.esc(k)) $$;
create function pg_temp.enviado(k text, tipo text) returns void language sql as
  $$ select privado.registrar_email_da_decisao(tipo, pg_temp.esc(k)) $$;

-- ── Prévia ───────────────────────────────────────────────────────────────────
update public.profissional set apresentacao = 'Texto que violava sintético' where id = pg_temp.id(134);
insert into caso values ('aceita', pg_temp.denuncia(35, 'profissional', 134, 'texto_perfil'));
update public.profissional set apresentacao = 'Texto trocado sintético' where id = pg_temp.id(134);
-- O primeiro aviso já tinha saído, então a decisão "manter" tem e-mail a mandar.
update privado.conteudo_escondido set email_escondido_em = privado.agora() where id = pg_temp.esc('aceita');
select pg_temp.manter('aceita');
select throws_like($$ select pg_temp.previa('aceita') $$, '%sem_contestacao_aberta%', 'A1: sem contestação marcada não há o que aceitar');
select pg_temp.marca('aceita', 'em_analise');
select throws_like($$ select pg_temp.previa('aceita', 'crianca') $$, '%campo_invalido%', 'A2: a regra de crianças tem caminho próprio');
-- O envio antigo está em curso: leu a decisão "manter" e ainda não confirmou.
select ok(pg_temp.envio('aceita', 'decisao_conteudo') ->> 'modelo' = 'apagado', 'B1: o envio da decisão anterior está em curso');
select pg_temp.agora('2027-01-15 12:00:00');
select is(pg_temp.previa('aceita') -> 'emails' -> 0 ->> 'modelo', 'revisto', 'A3: a prévia mostra o e-mail que vai sair');
select is(pg_temp.previa('aceita', 'ofensa', 'errado') ->> 'confirmada', 'false', 'A4: com código errado, não faz');
select ok(pg_temp.decisao('aceita') like 'manter%' and pg_temp.fila('aceita', 'decisao_reanalise') = 0
          and privado.contestacao_pendente(pg_temp.esc('aceita'))
          and not exists (select 1 from privado.equipe_registro where acao = 'contestacao_aceita' and ocorrencia_id = pg_temp.oc('aceita')),
  'A5: a prévia não muda nada nem enfileira');

-- ── O endereço, as outras denúncias e o outro registro ───────────────────────
-- Prepara uma condição, roda a prévia, devolve a recusa (ou "aceitou") e desfaz a condição.
create function pg_temp.com(prep text, op int default 3, motivo text default 'O texto ofende, na reanálise') returns text
language plpgsql as $$
declare r text;
begin
  begin
    if prep <> '' then execute prep; end if;
    begin
      perform privado.operacao_aceitar_contestacao(pg_temp.oc('aceita'), 'ofensa', motivo, pg_temp.id(op));
      r := 'aceitou';
    exception when sqlstate 'PGRST' then
      r := concat_ws(' ', sqlerrm::jsonb ->> 'code', sqlerrm::jsonb ->> 'details');
    end;
    raise exception 'desfaz' using errcode = 'FR003';
  exception when sqlstate 'FR003' then
    return r;
  end;
end $$;
select ok(pg_temp.previa('aceita')::text !~ '@', 'G1: a prévia não mostra o endereço de ninguém');
-- Duas outras denúncias do mesmo registro: uma de quem é da equipe.
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(43)), (pg_temp.id(42));
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato, resolvido_em, resultado)
select pg_temp.id(n), 'denuncia', pg_temp.id(quem), pg_temp.id(34), 'violencia_mulher', relato, privado.agora(), 'Encerrada no teste'
  from (values (811, 43, 'Relato sintético'), (812, 44, 'Essa pessoa escreveu no perfil uma ofensa pesada contra mim ontem')) x (n, quem, relato);
insert into privado.denuncia_detalhe (ocorrencia_id, escondido_id) values (pg_temp.id(811), pg_temp.esc('aceita')), (pg_temp.id(812), pg_temp.esc('aceita'));
select is(pg_temp.com('', 43), 'sem_permissao operador_id', 'G2: quem denunciou o mesmo conteúdo não julga pelo protocolo de outra pessoa');
select is(pg_temp.com('', 42, 'O texto de Yolanda ofende'), 'motivo_revela nome', 'G3: o motivo não cita o nome de outra pessoa que denunciou');
select is(pg_temp.com('', 42, 'Onde se lê escreveu no perfil uma ofensa pesada contra, ofende'), 'motivo_revela relato',
  'G4: nem um trecho do relato de outra denúncia');
-- Outro registro do mesmo conteúdo.
insert into privado.conteudo_escondido
select (jsonb_populate_record(c, jsonb_build_object('id', pg_temp.id(920), 'decisao', null, 'regra_aplicada', null, 'decisao_motivo', null,
          'decidido_em', null, 'decidido_por', null))).*
  from privado.conteudo_escondido c where c.id = pg_temp.esc('aceita');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato)
values (pg_temp.id(821), 'denuncia', pg_temp.id(33), pg_temp.id(34), 'violencia_mulher', 'Relato sintético');
insert into privado.denuncia_detalhe (ocorrencia_id, escondido_id) values (pg_temp.id(821), pg_temp.id(920));
select is(pg_temp.com(''), 'aceitou', 'G5: denúncia comum aberta sobre o mesmo conteúdo não recusa');
select is(pg_temp.previa('aceita') -> 'denuncias_abertas', jsonb_build_array(pg_temp.id(821)), 'G6: e aparece na prévia');
select is(pg_temp.com($$ update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.id(821) $$),
  'caso_separado', 'G7: outro registro separado recusa');
select is(pg_temp.com($$ select set_config('frila.troca_de_classificacao', 'correcao', true);
                         update privado.conteudo_escondido set classificacao = 'crianca' where id = pg_temp.id(920) $$),
  'caso_separado', 'G8: de criança também');
select is(pg_temp.com($$ insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
                         values (pg_temp.id(821), 'indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste', privado.agora()::date,
                                 'canal sintético', privado.agora()::date) $$),
  'caso_separado', 'G9: validado pela autoridade');
select is(pg_temp.com($$ select privado.operacao_marcar_ordem('conta', pg_temp.id(34), 'oficio sintetico 1055', null, pg_temp.id(3), array['vaga']) $$),
  'aceitou', 'G10: ordem de autoridade não recusa: aceitar guarda por mais tempo e barra o reenvio');
delete from privado.denuncia_detalhe where ocorrencia_id in (pg_temp.id(811), pg_temp.id(812), pg_temp.id(821));
delete from privado.conteudo_escondido where id = pg_temp.id(920);

-- ── Aceita ───────────────────────────────────────────────────────────────────
select is(pg_temp.aceita('aceita') ->> 'confirmada', 'true', 'A6: com o código da prévia, a equipe aceita');
select is(pg_temp.decisao('aceita'), 'retirar|ofensa|2027-01-15', 'A7: a decisão passa a ser retirar, com a regra e o dia novo');
select is(pg_temp.fila('aceita', 'decisao_reanalise'), 1, 'A8: um pedido de e-mail para a decisão nova');
select ok(not privado.contestacao_pendente(pg_temp.esc('aceita')), 'A9: a contestação de quem denunciou fica respondida');
select is(pg_temp.le('aceita') ->> 'guardado_ate_pelo_menos', to_jsonb(timestamptz '2027-07-15 12:00:00+00') #>> '{}', 'A10: a leitura diz o prazo de 6 meses');

-- ── A marca de envio é da decisão nova ───────────────────────────────────────
select is(pg_temp.envio('aceita', 'decisao_conteudo'), null, 'B2: o pedido antigo ainda na fila não manda a decisão nova');
select pg_temp.enviado('aceita', 'decisao_conteudo');
select is(pg_temp.envio('aceita', 'decisao_reanalise') ->> 'modelo', 'revisto', 'B3: a confirmação atrasada do envio antigo não marca a decisão nova');
select is(pg_temp.envio('aceita', 'decisao_reanalise'), '{"aguardar": true}'::jsonb, 'B4: uma segunda leitura, com a primeira mandando, espera');
select pg_temp.agora('2027-01-15 12:01:00');
select is(pg_temp.envio('aceita', 'decisao_reanalise') ->> 'modelo', 'revisto', 'B5: se o envio falhou, a tentativa seguinte encontra o pedido livre');
select pg_temp.enviado('aceita', 'decisao_reanalise');
select pg_temp.agora('2027-01-15 12:05:00');
select is(pg_temp.envio('aceita', 'decisao_reanalise'), null, 'B6: confirmado o envio, não sai de novo');

-- ── 6 meses da nova decisão, com alerta ──────────────────────────────────────
select lives_ok($$ select pg_temp.marca('aceita', 'em_analise') $$, 'C1: quem publicou pode contestar a nova decisão');
select pg_temp.marca('aceita', 'respondida');
select pg_temp.rotina('2027-02-15 12:00:00');
select is(pg_temp.guardado('aceita') ->> 'apresentacao', 'Texto que violava sintético', 'C2: passados os 15 dias, continua guardado');
select pg_temp.agora('2027-03-01 12:00:00');
select privado.vigiar_contestacoes();
select ok((select aviso_de_apagamento_em is null from privado.conteudo_escondido where id = pg_temp.esc('aceita')), 'C3: meses antes do fim não há alerta');
select pg_temp.rotina('2027-07-20 12:00:00');
select ok(pg_temp.guardado('aceita') is not null, 'C4: vencido o prazo sem o alerta, não sai');
select pg_temp.agora('2027-07-20 12:00:00');
select privado.vigiar_contestacoes();
select pg_temp.rotina('2027-07-27 11:00:00');
select ok(pg_temp.guardado('aceita') is not null, 'C5: antes de 7 dias do alerta, fica');
select pg_temp.rotina('2027-07-27 12:00:00');
select is(pg_temp.guardado('aceita'), null, 'C6: 7 dias depois do alerta, sai');

-- ── Foto aceita por motivo urgente e depois validada: o arquivo sai ──────────
select pg_temp.agora('2027-01-11 12:00:00');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(76), pg_temp.id(40), 'profissional', 'foto_perfil', 'perfil/1055-val.jpg', 'image/jpeg', 1000, 'aprovada');
insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/1055-val.jpg');
insert into caso values ('foto', pg_temp.denuncia(41, 'profissional', 140, 'foto_perfil'));
select pg_temp.como(40);
select public.remover_midia(pg_temp.id(76));
select pg_temp.como(null);
select pg_temp.manter('foto');
select pg_temp.marca('foto', 'em_analise');
select is(pg_temp.aceita('foto', 'conteudo_intimo') ->> 'confirmada', 'true', 'D1: a contestação da foto é aceita');
select ok(privado.retirada_urgente(pg_temp.esc('foto')) and not privado.validar_expurgo_midia_perfil(pg_temp.id(76), 'midia-perfil'),
  'D2: retirada de motivo urgente: o arquivo fica guardado');
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('foto');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
values (pg_temp.oc('foto'), 'indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste', privado.agora()::date, 'canal sintético', privado.agora()::date);
select is(pg_temp.valida('foto'), '{"apaga": true}', 'D3: validada, o comando diz que apaga');
select ok(privado.validar_expurgo_midia_perfil(pg_temp.id(76), 'midia-perfil'), 'D4: e o arquivo pode mesmo sair');
select is(pg_temp.guardado('foto'), null, 'D5: nada dela fica guardado');

-- ── Nome: o e-mail vai à mão ─────────────────────────────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
insert into caso values ('nome', pg_temp.denuncia(27, 'profissional', 115, 'nome'));
select privado.operacao_trocar_nome(pg_temp.oc('nome'), pg_temp.id(3), 'trocar', 'motivo sintético');
update public.usuario set nome = 'Nome Novo Sintetico' where id = pg_temp.id(15);
select privado.operacao_trocar_nome(pg_temp.oc('nome'), pg_temp.id(3), 'devolver', 'motivo sintético');
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.oc('nome');
select pg_temp.marca('nome', 'em_analise');
select is(privado.operacao_aceitar_contestacao(pg_temp.oc('nome'), 'ofensa', 'Outro motivo, visto por ninguém', pg_temp.id(3),
            pg_temp.previa('nome') ->> 'confirmacao') ->> 'confirmada', 'false', 'F3: sem e-mail, o código vale só para o motivo da prévia');
select is(pg_temp.aceita('nome') ->> 'email_a_mao', 'true', 'F1: decisão sobre nome: aceita, e o e-mail vai à mão');
select is(pg_temp.fila('nome', 'decisao_reanalise'), 0, 'F2: sem pedido de e-mail na fila');

-- ── Quem chama ───────────────────────────────────────────────────────────────
select is((select count(*)::int from unnest(array['privado.operacao_aceitar_contestacao(uuid,text,text,uuid,text)', 'privado.aceitar_contestacao(uuid,text,text,uuid)',
                                                  'privado.dados_do_email_da_reanalise(uuid)', 'privado.reservar_email_da_reanalise(uuid)']) f,
                                      unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')), 0,
  'E1: o app não chama nenhuma delas');

select * from finish();
rollback;
