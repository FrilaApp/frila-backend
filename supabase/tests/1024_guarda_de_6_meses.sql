-- 1024_guarda_de_6_meses.sql
--
-- O conteúdo retirado por denúncia urgente fica 6 meses depois da decisão e depois é apagado (20261225376000): texto, vaga e
-- cópias, e foto. O endereço sai ou fica conforme a resposta da equipe e o turno. Ids `10240000`, só dados sintéticos.
begin;
-- O relógio de teste (frila.agora) só vale com o ambiente marcado como de teste.
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1024';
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
select plan(24);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10240000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 é da casa, 3 é da equipe, 12 a 16 são denunciados; 21 a 29 denunciam, um por caso.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1024.invalid', now(), now(), false, false
  from unnest(array[1, 3, 12, 13, 14, 15, 16, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1024.invalid', '+55619990024' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 12, 13, 14, 15, 16, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n from unnest(array[12, 13, 14, 15, 16, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31]) n;
update privado.recurso set ligado = true where chave = 'perfil_rico';
update privado.configuracao_app set foto_de_perfil = true;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1024', '99999999999900', 'food_service', 'Rua Sintética 1024', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
-- 31 e 33: um evento, o mesmo texto (33 é cópia); a 31 teve turno. 32: solta, sem turno. 34: solta, com turno, e o problema
-- está no endereço.
insert into public.evento (id, estabelecimento_id, nome, data, local, chave, vagas)
values (pg_temp.id(90), pg_temp.id(21), 'Evento Sintético 1024', '2027-01-12', 'Rua Sintética 1024, sala 1', gen_random_uuid(), array[pg_temp.id(31), pg_temp.id(33)]);
insert into public.vaga (id, estabelecimento_id, evento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), case when v in (31, 33) then pg_temp.id(90) end, (select id from public.funcao where nome = 'garçom'),
       '2027-01-12 21:00+00', '2027-01-13 02:00+00', local, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false,
       'Recebe Sintético', obs, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from (values (31, 'Rua Sintética 1024, sala 1', 'Texto sintético que expõe'), (33, 'Rua Sintética 1024, sala 1', 'Texto sintético que expõe'),
               (32, 'Rua Sintética 1024, sala 2', 'Outro texto sintético'),
               (34, 'Casa sintética de quem denuncia, 7', 'Terceiro texto sintético')) x (v, local, obs);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(331), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(116), '2027-01-10 13:00+00'),
       (pg_temp.id(334), pg_temp.id(34), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(115), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao)
values (pg_temp.id(431), pg_temp.id(331), 15000, 'pendente'), (pg_temp.id(434), pg_temp.id(334), 15000, 'pendente');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(50 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'perfil/1024-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from unnest(array[12, 13, 14, 15, 16]) n;

create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int, conteudo text, motivo text, vaga int) returns uuid
language plpgsql as $$
declare
  r jsonb;
  -- Os ids antes de trocar de papel: o `authenticated` não executa as funções de apoio.
  v_alvo uuid := pg_temp.id(alvo);
  v_vaga uuid := pg_temp.id(vaga);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => v_alvo, motivo => motivo, relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, vaga_id => v_vaga, parece_menor => 'nao',
    papel => case when motivo = 'conteudo_intimo' then 'outra_pessoa' end);
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create function pg_temp.decide(oc uuid, decisao text default 'retirar') returns uuid language sql as $$
  select privado.aplicar_decisao(oc, decisao, case when decisao = 'retirar' then 'O texto não segue as regras' else 'O texto está dentro das regras' end, pg_temp.id(3), '{}', false,
                                 case when decisao = 'retirar' then 'ofensa' end);
  select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = oc;
$$;
create function pg_temp.validar(p int) returns boolean language sql as
  $$ select privado.validar_expurgo_midia_perfil(pg_temp.id(p), 'midia-perfil') $$;
create function pg_temp.troca(p int) returns void language sql as
  $$ update privado.midia set estado = 'removida', atualizado_em = privado.agora() where id = pg_temp.id(p) $$;
create function pg_temp.vaga_guardada(vaga int) returns text language sql as
  $$ select concat_ws('|', responsavel_local, observacoes, local) from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(vaga) $$;

create temp table caso (k text primary key, oc uuid, esc uuid);
insert into caso (k, oc) select k, pg_temp.denuncia(d, t, a, c, m, v)
  from (values ('com_turno', 21, 'estabelecimento', 21, 'texto_vaga', 'violencia_mulher', 31),
               ('sem_turno', 22, 'estabelecimento', 21, 'texto_vaga', 'violencia_mulher', 32),
               ('perfil', 23, 'profissional', 112, 'texto_perfil', 'conteudo_intimo', null::int),
               ('comum', 24, 'profissional', 113, 'texto_perfil', 'outro', null),
               ('foto', 25, 'profissional', 112, 'foto_perfil', 'conteudo_intimo', null),
               ('foto_excluida', 26, 'profissional', 113, 'foto_perfil', 'violencia_mulher', null),
               ('foto_sem_troca', 27, 'profissional', 114, 'foto_perfil', 'violencia_mulher', null),
               ('foto_mantida', 28, 'profissional', 115, 'foto_perfil', 'violencia_mulher', null),
               ('foto_comum', 29, 'profissional', 116, 'foto_perfil', 'outro', null),
               ('no_endereco', 30, 'estabelecimento', 21, 'texto_vaga', 'violencia_mulher', 34)) x (k, d, t, a, c, m, v);
-- Quem teve a foto mantida a apagou enquanto o caso estava aberto.
select pg_temp.troca(65);
savepoint guarda;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
values (pg_temp.id(35), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
  'Rua Sintética 1024, sala 5', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe Sintético', 'Quarto texto sintético',
  'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(31), 'role', 'authenticated')::text, true);
create temp table menor as select public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => pg_temp.id(21), motivo => 'violencia_mulher',
  relato => 'Relato sintético do caso de teste', chave => gen_random_uuid(), conteudo => 'texto_vaga', vaga_id => pg_temp.id(35), parece_menor => 'sim') as r;
select set_config('request.jwt.claims', '{}', true);
select privado.operacao_marcar_menor((select (r ->> 'ocorrencia_id')::uuid from menor), 'sem_indicio', 'Olhado pela equipe no teste', pg_temp.id(3), 'trabalho');
select is((select e.decisao || ' ' || e.endereco_no_problema from privado.conteudo_escondido e where e.conteudo = 'texto_vaga' and e.referencia = pg_temp.id(35)),
  'retirar true', 'A14: a retirada pela marca de menor não pergunta: na dúvida, o problema está no endereço');
rollback to savepoint guarda;
select throws_like(format('select pg_temp.decide(%L)', (select oc from caso where k = 'com_turno')), '%campo_obrigatorio%',
  'A0: sem dizer se o problema está no endereço, a retirada do texto da vaga é recusada');
set local frila.problema_no_endereco = 'nao';
-- Texto de outro motivo só chega à decisão da equipe quando a via automática o viu e não o escondeu.
update privado.denuncia_detalhe d set automatico = 'limite' from caso c where d.ocorrencia_id = c.oc and c.k = 'comum';
update caso set esc = pg_temp.decide(oc, case when k = 'foto_mantida' then 'manter' else 'retirar' end) where k <> 'no_endereco';
set local frila.problema_no_endereco = 'sim';
update caso set esc = pg_temp.decide(oc) where k = 'no_endereco';
-- O apagamento só vem com o aviso feito há 7 dias.
select pg_temp.agora('2027-07-04 12:00:00');
select privado.vigiar_contestacoes();
select ok(not privado.arquivo_da_foto_existe(pg_temp.id(64))
          and exists (select 1 from privado.conteudo_escondido e join caso c on c.esc = e.id
                       where c.k = 'foto_sem_troca' and e.aviso_de_apagamento_em is not null),
  'B0: a foto de motivo urgente é avisada também quando o arquivo já não existe');

savepoint fotos;
-- ── B. Foto ──────────────────────────────────────────────────────────────────
select pg_temp.agora('2027-03-01 12:00:00');
select pg_temp.troca(62);
select privado.excluir_conta(pg_temp.id(13));
-- A limpeza da conta excluída só alcança contas anonimizadas há pelo menos um dia.
select pg_temp.agora('2027-03-03 12:00:00');
select privado.limpar_foto_e_perfil_rico_de_contas_anonimizadas(1);
select is(pg_temp.validar(62)::text || ' ' || pg_temp.validar(63)::text, 'false false',
  'B1: trocada ou com a conta excluída no meio, a foto confirmada não se apaga');
select privado.soltar_fotos_guardadas_pelo_caso();
select is(pg_temp.validar(65)::text, 'true', 'B2: mantida e já apagada pela pessoa, sai de vez: manter não guarda');
select pg_temp.troca(66);
select is(pg_temp.validar(66)::text, 'true', 'B3: de outro motivo, a troca apaga como sempre');

select pg_temp.agora('2027-07-10 12:00:00');
select privado.soltar_fotos_guardadas_pelo_caso();
select privado.apagar_conteudo_retirado_vencido();
select is((select string_agg(right(id::text, 2) || ' ' || estado || ' ' || guardada_pelo_caso, ', ' order by id) from privado.midia
            where id in (pg_temp.id(62), pg_temp.id(64))), '62 removida true, 64 ocultada false', 'B4: um dia antes, as duas seguem');
select pg_temp.agora('2027-07-12 12:00:00');
delete from pgmq.q_expurgo_midia;
select privado.soltar_fotos_guardadas_pelo_caso();
select privado.apagar_conteudo_retirado_vencido();
select is((select string_agg(right(id::text, 2) || ' ' || estado, ', ' order by id) from privado.midia
            where id in (pg_temp.id(62), pg_temp.id(63), pg_temp.id(64))), '62 removida, 63 removida, 64 removida',
  'B5: um dia depois, sai mesmo sem troca');
select is((select string_agg(distinct right(message ->> 'verificacao_id', 2), ' ' order by right(message ->> 'verificacao_id', 2)) from pgmq.q_expurgo_midia),
  '62 63 64', 'B6: e o apagamento de cada arquivo é pedido');
select is(pg_temp.validar(62)::text || pg_temp.validar(63)::text || pg_temp.validar(64)::text, 'truetruetrue', 'B7: que agora passa');

rollback to savepoint fotos;

-- ── A. Texto ─────────────────────────────────────────────────────────────────
select pg_temp.agora('2027-07-10 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(concat_ws(' / ', pg_temp.vaga_guardada(31), pg_temp.vaga_guardada(32), (select original ->> 'apresentacao' from privado.conteudo_escondido e, caso c where e.id = c.esc and c.k = 'perfil')),
  'Recebe Sintético|Texto sintético que expõe|Rua Sintética 1024, sala 1 / Recebe Sintético|Outro texto sintético|Rua Sintética 1024, sala 2 / Apresentação sintética 12',
  'A1: um dia antes do prazo, o texto está guardado');

select pg_temp.agora('2027-07-12 12:00:00');
savepoint separado;
update privado.denuncia_detalhe d set separada_em = privado.agora() from caso c where d.ocorrencia_id = c.oc and c.k = 'sem_turno';
select privado.apagar_conteudo_retirado_vencido();
select ok(pg_temp.vaga_guardada(32) like '%Outro texto sintético%', 'A2: caso separado fica');
rollback to savepoint separado;
savepoint aberta;
insert into public.ocorrencia (id, tipo, estabelecimento_id, motivo, relato) values (pg_temp.id(801), 'denuncia', pg_temp.id(21), 'outro', 'Relato sintético aberto');
insert into privado.denuncia_detalhe (ocorrencia_id, escondido_id) select pg_temp.id(801), esc from caso where k = 'sem_turno';
select privado.apagar_conteudo_retirado_vencido();
select ok(pg_temp.vaga_guardada(32) like '%Outro texto sintético%', 'A3: denúncia sem decisão sobre o mesmo conteúdo segura');
rollback to savepoint aberta;
savepoint ordem;
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('vaga', pg_temp.id(32), 'Ofício sintético 1', array['vaga'], pg_temp.id(3)),
       ('conta', pg_temp.id(12), 'Ofício sintético 2', array['nome'], pg_temp.id(3));
select privado.apagar_conteudo_retirado_vencido();
select ok(pg_temp.vaga_guardada(32) like '%Outro texto sintético%'
          and (select original ? 'apresentacao' from privado.conteudo_escondido e, caso c where e.id = c.esc and c.k = 'perfil'),
  'A4: ordem de autoridade segura o texto da vaga e o do perfil');
rollback to savepoint ordem;

savepoint rotina;
select ok(privado.executar_retencao_diaria() ? 'conteudo_retirado_vencido', 'A5: o passo está na rotina diária');
rollback to savepoint rotina;
select privado.apagar_conteudo_retirado_vencido();
select is(concat_ws(' / ', pg_temp.vaga_guardada(31), pg_temp.vaga_guardada(33), pg_temp.vaga_guardada(32)),
  'Texto não disponível|Rua Sintética 1024, sala 1 / Texto não disponível / Texto não disponível',
  'A6: um dia depois sai o texto, da vaga e da cópia; o endereço fica só onde houve turno');
select is((select string_agg(c.k || ' ' || (e.original ?| array['apresentacao', 'evento_nome'] or e.original::text like '%Evento Sintético%')::text, ', ' order by c.k)
             from privado.conteudo_escondido e join caso c on c.esc = e.id where c.k in ('com_turno', 'perfil', 'comum')),
  'com_turno false, comum false, perfil false', 'A7: sai o original do perfil e o nome do evento, também o da retirada por outro motivo');
select is((select count(*)::int from privado.conteudo_escondido e join caso c on c.esc = e.id
            where c.k in ('com_turno', 'sem_turno', 'perfil') and e.decisao = 'retirar' and e.decidido_por = pg_temp.id(3)
              and e.decisao_motivo is not null and e.decidido_em is not null), 3, 'A8: o registro da decisão fica');
select is(pg_temp.vaga_guardada(34), 'Texto não disponível', 'A9: com o problema no endereço, ele sai aos 6 meses mesmo com turno');
select is((select (e.endereco_apagado_em is not null and e.endereco_apagado_protocolo = c.oc and e.decidido_por = pg_temp.id(3)
                   and to_jsonb(e)::text not like '%Casa sintética de quem denuncia%')::text
             from privado.conteudo_escondido e join caso c on c.esc = e.id where c.k = 'no_endereco'), 'true',
  'A10: fica anotado quando saiu e o protocolo, sem o endereço');
savepoint sem_resposta;
update privado.conteudo_escondido e set endereco_no_problema = null from caso c where c.esc = e.id and c.k = 'com_turno';
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.vaga_guardada(31), 'Texto não disponível', 'A11: retirada anterior à pergunta vale como sim');
rollback to savepoint sem_resposta;
select pg_temp.agora('2032-01-12 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.vaga_guardada(31), 'Texto não disponível|Rua Sintética 1024, sala 1', 'A12: antes dos 5 anos do fim do turno, o endereço fica');
select pg_temp.agora('2032-01-14 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.vaga_guardada(31), 'Texto não disponível', 'A13: depois, sai');

select ok(not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r,
    unnest(array['privado.resposta_do_endereco()', 'privado.retirada_urgente(uuid)', 'privado.vagas_do_registro(uuid)', 'privado.turno_no_prazo(uuid)', 'privado.retirada_ainda_presa(uuid)',
                 'privado.foto_guardada_por_decisao(uuid)', 'privado.apagar_conteudo_retirado_vencido()']) f
    where has_function_privilege(r, f, 'execute')), 'as funções novas não se chamam de fora');

select * from finish();
rollback;
