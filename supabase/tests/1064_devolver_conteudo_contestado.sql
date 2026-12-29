-- Quem publicou contestou com razão: o conteúdo volta, os dois lados são avisados e a equipe vê o prazo (20261225414000).
-- Ids `10640000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1064';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(65);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10640000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return 'ok';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 é da casa e também da equipe; 3 decide; 7 devolve; 6 disse que conhece uma das partes. 12 a 18 publicam, 21 a 29 denunciam.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1064.invalid', now(), now(), false, false
  from unnest(array[1, 3, 6, 7, 12, 13, 14, 15, 16, 17, 18, 21, 22, 23, 24, 25, 26, 27, 28, 29]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética ' || chr(64 + n),
       'p' || n || '@t1064.invalid', '+5561999064' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 6, 7, 12, 13, 14, 15, 16, 17, 18, 21, 22, 23, 24, 25, 26, 27, 28, 29]) n;
insert into privado.conta_equipe (usuario_id) select pg_temp.id(n) from unnest(array[1, 3, 6, 7]) n;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n
  from unnest(array[12, 13, 14, 15, 16, 17, 18, 21, 22, 23, 24, 25, 26, 27, 28, 29]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(51), 'Casa Sintética 1064', '99999999999900', 'food_service', 'Rua Sintética 1064', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(51), 'administrador');
update privado.recurso set ligado = true where chave = 'perfil_rico';
update privado.configuracao_app set foto_de_perfil = true;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(51), (select id from public.funcao where nome = 'garçom'), '2027-01-22 21:00+00', '2027-01-23 02:00+00',
       'Rua Sintética 1064, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false,
       'Recebe Sintético', 'Texto sintético da vaga ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from unnest(array[31, 32, 33]) v;
-- 35 e 36 têm o mesmo texto; a 37 é a do texto que a equipe esconde à mão.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(51), (select id from public.funcao where nome = 'garçom'), '2027-01-22 21:00+00', '2027-01-23 02:00+00',
       'Rua Sintética 1064, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false,
       'Recebe Sintético', case when v = 37 then 'Texto sintético da vaga 37' else 'Texto sintético repetido 1064' end,
       'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from unnest(array[35, 36, 37]) v;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(331), pg_temp.id(31), '2027-01-22 21:00+00', '2027-01-23 02:00+00', 'confirmada', pg_temp.id(127), '2027-01-10 13:00+00'),
       (pg_temp.id(333), pg_temp.id(33), '2027-01-22 21:00+00', '2027-01-23 02:00+00', 'confirmada', pg_temp.id(128), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao)
values (pg_temp.id(431), pg_temp.id(331), 15000, 'pendente'), (pg_temp.id(433), pg_temp.id(333), 15000, 'pendente');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em)
values (pg_temp.id(83), pg_temp.id(13), 'profissional', 'foto_perfil', 'perfil/1064-13.jpg', 'image/jpeg', 1000, 'aprovada', '2027-01-10 12:00+00');
insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/1064-13.jpg') on conflict do nothing;
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, recado, expira_em, criada_em, chave)
values (pg_temp.id(60), pg_temp.id(32), pg_temp.id(115), pg_temp.id(51), pg_temp.id(1), 'expirada', 'Recado sintético denunciado',
        '2027-01-11 11:00+00', '2027-01-10 12:00+00', gen_random_uuid());

create temp table caso (k text primary key, oc uuid, esc uuid);
create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int, conteudo text, motivo text, vaga int default null, chamada int default null) returns uuid
language plpgsql as $$
declare
  r jsonb;
  v_alvo uuid := pg_temp.id(alvo);
  v_vaga uuid := pg_temp.id(vaga);
  v_chamada uuid := pg_temp.id(chamada);
begin
  perform pg_temp.como(conta);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => v_alvo, motivo => motivo, relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, vaga_id => v_vaga, chamada_id => v_chamada, parece_menor => 'nao',
    papel => case when motivo in ('conteudo_intimo', 'violencia_mulher') then 'outra_pessoa' end);
  reset role;
  perform pg_temp.como(null);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.esc(k text) returns uuid language sql as $$ select esc from caso c where c.k = esc.k $$;

insert into caso (k, oc) values ('perfil', pg_temp.denuncia(21, 'profissional', 112, 'texto_perfil', 'outro')),
                                ('foto', pg_temp.denuncia(22, 'profissional', 113, 'foto_perfil', 'outro')),
                                ('vaga', pg_temp.denuncia(23, 'estabelecimento', 51, 'texto_vaga', 'outro', 31)),
                                ('nome', pg_temp.denuncia(24, 'profissional', 114, 'nome', 'violencia_mulher')),
                                ('recado', pg_temp.denuncia(15, 'estabelecimento', 51, 'recado_chamada', 'outro', null, 60)),
                                ('troca', pg_temp.denuncia(25, 'profissional', 116, 'texto_perfil', 'outro')),
                                ('ordem', pg_temp.denuncia(26, 'profissional', 117, 'texto_perfil', 'outro')),
                                ('velho', pg_temp.denuncia(29, 'estabelecimento', 51, 'texto_vaga', 'outro', 33)),
                                ('copiada', pg_temp.denuncia(27, 'estabelecimento', 51, 'texto_vaga', 'outro', 35)),
                                ('mao', pg_temp.denuncia(28, 'estabelecimento', 51, 'texto_vaga', 'outro', 37));
update privado.denuncia_detalhe d set automatico = 'limite' from caso c where d.ocorrencia_id = c.oc and c.k not in ('nome', 'mao');
set local frila.problema_no_endereco = 'sim';
create function pg_temp.retira(k text) returns uuid language sql as $$
  select privado.aplicar_decisao(pg_temp.oc(k), 'retirar', 'O texto não segue as regras', pg_temp.id(3), '{}', false, 'ofensa');
  select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(k);
$$;
update caso set esc = pg_temp.retira(k) where k not in ('nome', 'mao');
select privado.operacao_trocar_nome(pg_temp.oc('nome'), pg_temp.id(3), 'trocar', 'motivo sintético') \g /dev/null
select privado.operacao_trocar_nome(pg_temp.oc('nome'), pg_temp.id(3), 'retirar', 'motivo sintético') \g /dev/null
select privado.operacao_encerrar_denuncia(pg_temp.oc('nome'), 'Caso sintético encerrado', pg_temp.id(3)) \g /dev/null
update caso set esc = (select e.id from privado.conteudo_escondido e where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = caso.oc::text) where k = 'nome';

-- O motivo de cancelamento retirado.
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(332), pg_temp.id(32), '2027-01-22 21:00+00', '2027-01-23 02:00+00', 'confirmada', pg_temp.id(118), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(432), pg_temp.id(332), 15000, 'pendente');
insert into public.ocorrencia (id, tipo, posicao_id, autor_id, motivo) values (pg_temp.id(811), 'cancelamento', pg_temp.id(332), pg_temp.id(18), 'Texto não disponível');
insert into public.ocorrencia (id, tipo, turno_id, autor_id, estabelecimento_id, motivo, relato, resolvido_em, resultado)
values (pg_temp.id(812), 'denuncia', pg_temp.id(432), pg_temp.id(27), pg_temp.id(51), 'outro', 'Relato sintético', privado.agora(), 'Encerrada no teste');
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo, decidido_em, decidido_por)
values (pg_temp.id(210), 'motivo_cancelamento', pg_temp.id(811), '{"motivo": "Motivo sintético denunciado"}', privado.agora(), 'retirar', 'ofensa',
  'Motivo sintético da decisão', privado.agora(), pg_temp.id(3));
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em) values (pg_temp.id(812), 'motivo_cancelamento', pg_temp.id(210), privado.agora());
insert into caso (k, oc, esc) values ('motivo', pg_temp.id(812), pg_temp.id(210));

-- Quem denunciou já ouviu a primeira decisão.
update privado.denuncia_detalhe d set email_decisao_em = privado.agora() from caso c where d.ocorrencia_id = c.oc and c.k <> 'nome';

create function pg_temp.devolve(k text, quem int default 7, codigo text default null, justificativa text default null) returns jsonb language sql as
  $$ select privado.operacao_devolver_conteudo(pg_temp.oc(k), 'As regras permitem este conteúdo', pg_temp.id(quem), codigo, justificativa) $$;
create function pg_temp.recusa(k text, quem int default 7) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_devolver_conteudo(%L, %L, %L)', pg_temp.oc(k), 'As regras permitem este conteúdo', pg_temp.id(quem))) $$;
create function pg_temp.confirma(k text, justificativa text default null) returns jsonb language sql as
  $$ select pg_temp.devolve(k, 7, pg_temp.devolve(k) ->> 'confirmacao', justificativa) $$;
create function pg_temp.contesta(k text) returns void language sql as
  $$ select privado.operacao_marcar_contestacao(pg_temp.oc(k), 'em_analise', 'contestação sintética recebida', pg_temp.id(3)) $$;
create function pg_temp.avisos(k text) returns text language sql as $$
  select coalesce(string_agg(privado.dados_do_aviso_desfeito(a.id) ->> 'modelo', ',' order by a.lado), '')
    from privado.aviso_da_reanalise_desfeita a where a.escondido_id = pg_temp.esc(k) $$;
-- Só os pedidos dos casos daqui: o banco local pode trazer os de outras execuções.
create function pg_temp.na_fila() returns int language sql as $$
  select count(*)::int from pgmq.q_email q join privado.aviso_da_reanalise_desfeita a on a.id::text = q.message ->> 'aviso_id'
   where a.escondido_id in (select esc from caso) $$;

-- ── A. Sem contestação, não se devolve ───────────────────────────────────────
select is(pg_temp.recusa('perfil'), 'sem_contestacao_aberta -', 'A1: sem contestação marcada, recusa');
select pg_temp.contesta(k) from caso where k in ('perfil', 'foto', 'vaga', 'nome', 'recado', 'motivo', 'troca', 'ordem', 'velho', 'copiada');

-- ── B. A prévia não muda nada ────────────────────────────────────────────────
create temp table previa as select pg_temp.devolve('vaga') as r;
select is((select (r ->> 'confirmada')::boolean from previa), false, 'B1: sem o código, é prévia');
select is((select r ->> 'voltou' from previa), 'tudo', 'B2: a prévia diz o que volta');
select is((select jsonb_array_length(r -> 'emails') from previa), 2, 'B3: e a quem se avisa');
select is((select decisao from privado.conteudo_escondido where id = pg_temp.esc('vaga')), 'retirar', 'B4: a decisão continua');
select is(pg_temp.na_fila(), 0, 'B5: nenhum e-mail na fila');

-- ── C. Cada tipo de conteúdo volta ───────────────────────────────────────────
select is(pg_temp.confirma('vaga') ->> 'voltou', 'tudo', 'C1: o texto da vaga volta inteiro');
select is((select observacoes from public.vaga where id = pg_temp.id(31)), 'Texto sintético da vaga 31', 'C2: está na vaga');
select is((select estado::text from public.posicao where id = pg_temp.id(331)), 'cancelada', 'C3: o turno cancelado não volta sozinho');
select is((select (privado.dados_do_aviso_desfeito(a.id) ->> 'turnos_cancelados')::boolean from privado.aviso_da_reanalise_desfeita a
            where a.escondido_id = pg_temp.esc('vaga') and a.lado = 'publicou'), true, 'C4: e o e-mail de quem publicou sabe disso');
select is(pg_temp.avisos('vaga'), 'devolvida_denunciou,devolvida_publicou', 'C5: os dois lados são avisados da volta');
select is((select respondida_em is not null from privado.contestacao_da_retirada where escondido_id = pg_temp.esc('vaga')), true,
          'C6: a contestação fecha');
select is((select concat_ws('|', decisao, regra_aplicada, classificacao, jsonb_array_length(reanalises_desfeitas)::text) from privado.conteudo_escondido
            where id = pg_temp.esc('vaga')), 'manter|1', 'C7: a decisão desfeita fica guardada');
select is((select count(*)::int from privado.codigo_do_caso where escondido_id = pg_temp.esc('vaga')), 0, 'C8: o bloqueio de reenvio se solta');
select is((select acao from privado.equipe_registro where ocorrencia_id = pg_temp.oc('vaga') order by id desc limit 1), 'conteudo_devolvido',
          'C9: fica quem devolveu');

select is(pg_temp.confirma('perfil') ->> 'voltou', 'tudo', 'C10: o texto do perfil volta');
select is((select apresentacao from public.profissional where id = pg_temp.id(112)), 'Apresentação sintética 12', 'C11: está no perfil');
select is(pg_temp.confirma('foto') ->> 'voltou', 'tudo', 'C12: a foto volta');
select is((select estado::text from privado.midia where id = pg_temp.id(83)), 'aprovada', 'C13: aprovada de novo');
select is(pg_temp.confirma('recado') ->> 'voltou', 'tudo', 'C14: o recado volta');
select is((select recado from public.chamada where id = pg_temp.id(60)), 'Recado sintético denunciado', 'C15: está na chamada');
select is(pg_temp.confirma('motivo') ->> 'voltou', 'tudo', 'C16: o motivo de cancelamento volta');
select is((select motivo from public.ocorrencia where id = pg_temp.id(811)), 'Motivo sintético denunciado', 'C17: está no cancelamento');
select is(pg_temp.confirma('nome') ->> 'voltou', 'tudo', 'C18: o nome volta');
select is((select nome from public.usuario where id = pg_temp.id(14)), 'Conta Sintética N', 'C19: é o nome de antes');
select is(pg_temp.avisos('nome'), 'devolvida_denunciou,devolvida_publicou', 'C20: sobre nome, os dois também são avisados');
select is((select (privado.dados_do_aviso_desfeito(a.id) ->> 'violencia_mulher')::boolean from privado.aviso_da_reanalise_desfeita a
            where a.escondido_id = pg_temp.esc('nome') and a.lado = 'denunciou'), true, 'C21: em violência contra a mulher, o e-mail sabe');

-- Repetir não muda nada e não manda de novo.
create temp table antes_de_repetir as select pg_temp.na_fila() as n;
select is(pg_temp.recusa('vaga'), 'sem_retirada_para_devolver -', 'C22: repetir recusa');
select is(pg_temp.na_fila(), (select n from antes_de_repetir), 'C23: e não manda e-mail de novo');

-- ── D. O que já foi trocado não se finge devolvido ───────────────────────────
update public.profissional set apresentacao = 'Apresentação nova sintética' where id = pg_temp.id(116);
select is(pg_temp.confirma('troca') ->> 'voltou', 'nada', 'D1: o que a pessoa trocou não volta');
select is(pg_temp.avisos('troca'), 'desfeita_denunciou,desfeita_publicou', 'D2: os e-mails não dizem que voltou');

-- ── E. Recusas ───────────────────────────────────────────────────────────────
select is(pg_temp.recusa('velho', 1), 'sem_permissao operador_id', 'E1: quem é da casa não devolve');
savepoint recusas;
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('velho');
select is(pg_temp.recusa('velho'), 'caso_separado -', 'E2: caso separado');
rollback to savepoint recusas;
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato)
values (pg_temp.id(813), 'denuncia', pg_temp.id(28), pg_temp.id(51), 'outro', 'Relato sintético');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, escondido_id) values (pg_temp.id(813), 'texto_vaga', pg_temp.id(33), pg_temp.esc('velho'));
select is(pg_temp.recusa('velho'), 'outras_denuncias_abertas -', 'E3: outra denúncia aberta sobre o mesmo conteúdo');
rollback to savepoint recusas;
insert into privado.conteudo_escondido (conteudo, referencia, original, decisao, regra_aplicada, decisao_motivo, decidido_em, decidido_por)
values ('texto_vaga', pg_temp.id(33), '{}', 'retirar', 'ofensa', 'Outra retirada sintética', privado.agora(), pg_temp.id(3));
select is(pg_temp.recusa('velho'), 'outra_retirada_em_vigor -', 'E4: outra retirada em vigor do mesmo conteúdo');
rollback to savepoint recusas;
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('velho'), pg_temp.id(6), 'conheco');
select is(pg_temp.recusa('velho', 6), 'sem_permissao operador_id', 'E5: quem disse que conhece a parte não devolve');
rollback to savepoint recusas;

savepoint foto_classificada;
insert into privado.decisao_da_foto (midia_id, situacao, classificacao, retirada_id, episodio_desde)
values (pg_temp.id(83), 'retirado', 'crianca', gen_random_uuid(), privado.agora());
insert into caso (k, oc, esc) select 'foto_de_novo', oc, esc from caso where k = 'foto';
update privado.conteudo_escondido set devolvido_em = null, decisao = 'retirar', regra_aplicada = 'ofensa' where id = pg_temp.esc('foto');
select is(pg_temp.recusa('foto_de_novo'), 'caso_separado -', 'E9: foto classificada como de criança na decisão dela não volta');
rollback to savepoint foto_classificada;

-- A mesma pessoa que decidiu escreve por quê; sem isso nada muda e nada sai.
create temp table antes_de_errar as select pg_temp.na_fila() as n;
select is(pg_temp.tenta(format('select pg_temp.devolve(%L, 3, pg_temp.devolve(%L, 3) ->> %L)', 'velho', 'velho', 'confirmacao')),
          'justificativa_insuficiente -', 'E6: quem decidiu precisa justificar');
select is((select decisao from privado.conteudo_escondido where id = pg_temp.esc('velho')), 'retirar', 'E7: e a falha não muda a decisão');
select is(pg_temp.na_fila(), (select n from antes_de_errar), 'E8: nem manda e-mail');

-- ── F. Com ordem de autoridade, a cópia vem antes ────────────────────────────
select privado.operacao_marcar_ordem('ocorrencia', pg_temp.oc('ordem'), 'oficio sintetico 1064', null, pg_temp.id(7)) \g /dev/null
select is((pg_temp.confirma('ordem') ->> 'copia_guardada_por_ordem')::boolean, true, 'F1: com ordem, devolve guardando cópia');
select is((select copia_sob_ordem -> 'original' ->> 'apresentacao' from privado.conteudo_escondido where id = pg_temp.esc('ordem')),
          'Apresentação sintética 17', 'F2: a cópia tem o original');
select is(privado.operacao_ler_original(pg_temp.oc('ordem'), 'resposta ao ofício sintético', pg_temp.id(7)) -> 'copia' -> 'original' ->> 'apresentacao',
          'Apresentação sintética 17', 'F3: a equipe a lê');
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is((select copia_sob_ordem is not null from privado.conteudo_escondido where id = pg_temp.esc('ordem')), true, 'F4: enquanto a ordem vale, fica');
select privado.operacao_encerrar_ordem(m.id, pg_temp.id(7)) from privado.ordem_de_autoridade m where m.alvo_id = pg_temp.oc('ordem') \g /dev/null
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is((select copia_sob_ordem from privado.conteudo_escondido where id = pg_temp.esc('ordem')), null, 'F5: encerrada, a cópia sai');

-- A ordem é sobre a outra vaga do mesmo texto: a cópia a acompanha.
select privado.operacao_marcar_ordem('vaga', pg_temp.id(36), 'oficio sintetico 1064 b', null, pg_temp.id(7)) \g /dev/null
select is((pg_temp.confirma('copiada') ->> 'copia_guardada_por_ordem')::boolean, true, 'F6: com ordem sobre a vaga copiada, a cópia é feita');
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is((select copia_sob_ordem is not null from privado.conteudo_escondido where id = pg_temp.esc('copiada')), true,
          'F7: e fica enquanto a ordem sobre a outra vaga vale');
select privado.operacao_encerrar_ordem(m.id, pg_temp.id(7)) from privado.ordem_de_autoridade m where m.alvo_id = pg_temp.id(36) and m.encerrada_em is null \g /dev/null
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is((select copia_sob_ordem from privado.conteudo_escondido where id = pg_temp.esc('copiada')), null, 'F8: encerrada, sai');

-- ── G. O prazo, contado da chegada ───────────────────────────────────────────
create function pg_temp.vence(k text, quem int default 7) returns timestamptz language sql as
  $$ select x.vence_em from privado.operacao_listar_contestacoes(pg_temp.id(quem)) x where x.protocolo = pg_temp.oc(k) $$;
select is(pg_temp.vence('velho'), '2027-01-19 03:00:00+00'::timestamptz, 'G1: o resto vence no fim do 5º dia útil');
select is(pg_temp.vence('velho', 1), null, 'G2: quem é da casa não vê');
select privado.operacao_registrar_chegada_da_contestacao(pg_temp.oc('velho'), '2027-01-08 12:00+00', pg_temp.id(7)) \g /dev/null
select is(pg_temp.vence('velho'), '2027-01-16 03:00:00+00'::timestamptz, 'G3: o prazo conta da chegada');
select is(pg_temp.tenta(format('select privado.operacao_registrar_chegada_da_contestacao(%L, %L, %L)', pg_temp.oc('velho'), '2027-02-01 12:00+00', pg_temp.id(7))),
          'campo_invalido chegou_em', 'G4: chegada no futuro não vale');
select pg_temp.contesta('velho');
select is(pg_temp.vence('velho'), '2027-01-16 03:00:00+00'::timestamptz, 'G5: remarcar não muda a chegada');
select is(privado.prazo_da_contestacao(pg_temp.oc('nome'), '2027-01-11 12:00+00'), '2027-01-12 12:00:00+00'::timestamptz,
          'G6: em violência contra a mulher, 24 horas');

-- ── H. O texto escondido à mão, e quem tem relação ───────────────────────────
insert into caso (k, oc)
values ('sup', (privado.operacao_moderar_texto(pg_temp.id(37), 'ocultar', 'motivo sintético', pg_temp.id(7)) ->> 'ocorrencia_id')::uuid);
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('mao'), pg_temp.id(6), 'conheco');
select is(pg_temp.tenta(format('select privado.operacao_marcar_contestacao(%L, %L, %L, %L)', pg_temp.oc('sup'), 'em_analise',
                               'contestação sintética recebida', pg_temp.id(6))), 'sem_permissao operador_id',
          'H1: quem conhece a parte não marca a contestação do texto escondido');
select pg_temp.contesta('sup');
select is(pg_temp.recusa('sup'), 'sem_retirada_para_devolver use reexibir-texto', 'H2: o texto escondido à mão volta pelo comando dele');
select is((select x.conteudo || ' ' || (x.vence_em = privado.prazo_da_contestacao(x.protocolo, x.chegou_em))::text
             from privado.operacao_listar_contestacoes(pg_temp.id(7)) x where x.protocolo = pg_temp.oc('sup')), 'texto_vaga true',
          'H3: a contestação dele entra na lista, com o prazo');
select is(pg_temp.vence('sup', 6), null, 'H4: quem conhece a parte não a vê');
select privado.operacao_registrar_chegada_da_contestacao(pg_temp.oc('sup'), '2027-07-01 12:00+00', pg_temp.id(7)) \g /dev/null
select pg_temp.contesta('sup');
select is(pg_temp.vence('sup'), '2027-07-09 03:00:00+00'::timestamptz, 'H5: o prazo conta da chegada, também depois de remarcar');
select is(pg_temp.tenta(format('select count(*) from privado.operacao_listar_contestacoes(%L)', pg_temp.id(12))), 'sem_permissao operador_id',
          'H6: quem não é da equipe não lista');
select is(pg_temp.tenta(format('select privado.operacao_moderar_texto(%L, %L, %L, %L)', pg_temp.id(37), 'reexibir', 'motivo sintético',
                               pg_temp.id(6))), 'sem_permissao operador_id', 'H7: quem conhece a parte não reexibe o texto da vaga');
select is(pg_temp.tenta(format('select privado.operacao_moderar_conteudo(%L, %L, %L, %L)', pg_temp.id(37), 'ocultar', 'motivo sintético',
                               pg_temp.id(6))), 'sem_permissao operador_id', 'H8: nem oculta a vaga');
insert into caso (k, oc) values ('ordem_mao', privado.operacao_marcar_ordem('ocorrencia', pg_temp.oc('mao'), 'oficio sintetico 1064 c', null, pg_temp.id(7)));
select is(pg_temp.tenta(format('select count(*) from privado.operacao_ler_guarda(%L, %L, %L)', pg_temp.oc('mao'), 'resposta sintética', pg_temp.id(6))),
          'sem_permissao operador_id', 'H9: nem lê a guarda do caso');
select is(pg_temp.tenta(format('select privado.operacao_marcar_ordem_judicial(%L, %L)', pg_temp.oc('ordem_mao'), pg_temp.id(6))),
          'nao_encontrado ordem_id', 'H10: para quem conhece a parte, a ordem não existe na marcação judicial');
select is(pg_temp.tenta(format('select privado.operacao_encerrar_ordem(%L, %L)', pg_temp.oc('ordem_mao'), pg_temp.id(1))),
          'nao_encontrado ordem_id', 'H11: nem, para quem é da casa, no encerramento');

select * from finish();
rollback;
