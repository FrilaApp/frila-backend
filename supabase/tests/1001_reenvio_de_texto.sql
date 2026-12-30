-- 1001_reenvio_de_texto.sql
--
-- O texto retirado não é escrito de novo (20261225200000): a marcação dos campos, a recusa em cada gravador e a tabela de estados
-- (ligar, desligar, religar × campo novo, texto antigo, frase de outra conta, caso separado, caso apagado, revisão liberada).
--   Contas: 1 administra a casa 21; 2, a casa 22; 8 é da equipe; 9 é da equipe e da casa 21; 11 a 17 são de profissionais.
-- Só dados sintéticos.
begin;
-- A resposta sobre o endereço, que a retirada de texto de vaga exige (20261225376000).
set local frila.problema_no_endereco = 'nao';
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1001';
select plan(87);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10010000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);

-- A recusa como o app a recebe: código e campo. `ok` quando passa.
create function pg_temp.como(conta int, sql text) returns text language plpgsql as $$
declare msg text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql;
    reset role;
    perform set_config('request.jwt.claims', '{}', true);
    return 'ok';
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text;
    reset role;
    perform set_config('request.jwt.claims', '{}', true);
    return (msg::jsonb ->> 'code') || ' ' || coalesce(msg::jsonb ->> 'details', '-');
  end;
end $$;
-- A recusa como o registro do servidor a vê: a mensagem inteira e a pilha das funções do banco, com as linhas.
create function pg_temp.no_log(conta int, sql text) returns text language plpgsql as $$
declare msg text; det text; ctx text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql;
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text, det = pg_exception_detail, ctx = pg_exception_context;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return msg || det || (select string_agg(l, ' ' order by n) from unnest(string_to_array(ctx, E'\n')) with ordinality x (l, n)
                         where l ~ '^PL/pgSQL function (public|privado)\.');
end $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return r;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;

-- ── Massa ─────────────────────────────────────────────────────────────────────
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta sintética zq', 'c1001-' || n || '@frila.test',
       '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 8, 9, 11, 12, 13, 14, 15, 16, 17]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8)), (pg_temp.id(9));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), nome, '100100000001' || n, 'food_service', 'Rua Sintética 1001', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from (values (21, 'Cantina Sintética'), (22, 'Padaria Vizinha')) x (n, nome);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador'), (pg_temp.id(9), pg_temp.id(21), 'operador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15, 16, 17]) n;
insert into public.profissional_funcao (profissional_id, funcao_id)
select pg_temp.id(100 + n), f.id from public.funcao f, unnest(array[11, 12, 13, 14, 15]) n where f.nome = 'garçom';
update privado.recurso set ligado = true where chave in ('chamada_direta', 'busca_profissionais', 'perfil_rico');
insert into public.equipe_confianca (estabelecimento_id, profissional_id) values (pg_temp.id(21), pg_temp.id(113));
insert into public.dispositivo (usuario_id, token_fcm, plataforma, versao_app) values (pg_temp.id(13), 'tok-sintetico-1001', 'ios', '1.2.0');

-- Os textos. `ruim` é o que a equipe retira; `inocente` sai no mesmo bloco, sem marca; `comum` outra conta também usa.
create temp table t (k text primary key, v text);
insert into t values
  ('ruim', 'Atendo festas fechadas com extras combinados por fora'),
  ('inocente', 'Já trabalhei em bares e restaurantes da Asa Sul'),
  ('comum', 'Sou pontual, educado e gosto de trabalhar em equipe'),
  ('curto', 'Coquetelaria'),
  ('obs', 'Chegar cedo, o resto a gente resolve entre nós depois'),
  ('traje', 'Camisa social preta e sapato fechado'),
  ('recado', 'Vem sozinha que o combinado de verdade é outro'),
  ('motivo', 'Desisti porque a casa é um lugar de gente imunda'),
  ('separado', 'Procuro gente bem novinha para servir na festa'),
  ('nome', 'Noite da turma que sabe o que rola depois');
create function pg_temp.t(chave text) returns text language sql as $$ select v from t where k = chave $$;

update public.profissional set apresentacao = pg_temp.t('ruim'), onde_trabalhei = pg_temp.t('inocente'), cursos = array[pg_temp.t('curto'), pg_temp.t('comum')]
 where id = pg_temp.id(111);
update public.profissional set apresentacao = pg_temp.t('comum') where id = pg_temp.id(112);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v), pg_temp.id(c), (select id from public.funcao where nome = 'garçom'), '2027-01-20 21:00+00', '2027-01-21 02:00+00', 'Rua Sintética 1001',
       'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 3, true, false, false, 'Recebe Sintético', traje, obs, 'urgencia', gen_random_uuid(), pg_temp.id(dono),
       '2027-01-10 12:00+00', 'publicada'
  from (values (31, 21, 1, pg_temp.t('traje'), pg_temp.t('obs')), (32, 21, 1, null, null), (33, 22, 2, null, null), (34, 21, 1, null, null), (35, 21, 1, null, null)) x (v, c, dono, traje, obs);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + n), pg_temp.id(v), '2027-01-20 21:00+00', '2027-01-21 02:00+00', 'confirmada', pg_temp.id(100 + n), '2027-01-10 13:00+00'
  from (values (12, 32), (13, 32), (14, 32), (15, 34)) x (n, v);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) select pg_temp.id(400 + n), pg_temp.id(300 + n), 15000, 'pendente' from unnest(array[12, 13, 14, 15]) n;
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, recado, expira_em, criada_em, chave)
values (pg_temp.id(41), pg_temp.id(31), pg_temp.id(112), pg_temp.id(21), pg_temp.id(1), 'aberta', pg_temp.t('recado'), '2027-01-19 12:00+00', '2027-01-11 11:00+00', gen_random_uuid());

-- A denúncia que esconde, como o `denunciar` faz. Devolve a denúncia.
create function pg_temp.esconder(conteudo text, alvo int) returns uuid language plpgsql as $$
declare v_o uuid; v_e uuid;
begin
  insert into public.ocorrencia (tipo, autor_id, usuario_id, estabelecimento_id, chamada_id, turno_id, motivo)
  values ('denuncia', pg_temp.id(16),
          case when conteudo in ('texto_perfil', 'motivo_cancelamento') then pg_temp.id(alvo) end,
          case when conteudo in ('texto_vaga', 'recado_chamada') then pg_temp.id(21) end,
          case when conteudo = 'recado_chamada' then pg_temp.id(alvo) end,
          case when conteudo = 'motivo_cancelamento' then pg_temp.id(400 + alvo) end, 'violencia_mulher')
  returning id into v_o;
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id) values (v_o, conteudo, case when conteudo = 'texto_vaga' then pg_temp.id(alvo) end);
  v_e := privado.esconder_conteudo(v_o);
  update privado.denuncia_detalhe set escondido_id = v_e where ocorrencia_id = v_o;
  return v_o;
end $$;
create temp table d (k text primary key, oc uuid);
create function pg_temp.reg(chave text) returns uuid language sql as
  $$ select x.escondido_id from privado.denuncia_detalhe x join d on d.oc = x.ocorrencia_id where d.k = chave $$;
-- Como quem decide faz: pede, lê a prévia e confirma.
create function pg_temp.pedir(chave text, campos text[], codigo text default null) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, %L, %L, false, %L, %L)::text',
    (select oc from d where k = chave), 'retirar', 'O texto descumpre as regras', pg_temp.id(8), '{}'::uuid[], codigo, 'ofensa', campos))
$$;
create function pg_temp.retirar(chave text, campos text[]) returns jsonb language plpgsql as $$
declare v jsonb := pg_temp.pedir(chave, campos)::jsonb;
begin
  return pg_temp.pedir(chave, campos, v ->> 'confirmacao')::jsonb;
end $$;
create function pg_temp.marcar(chave text, campos text[], op int default 8) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_marcar_texto(%L, %L, %L)::text', pg_temp.reg(chave), campos, pg_temp.id(op))) $$;
create function pg_temp.codigos(chave text) returns text language sql as $$
  select count(*) || ' ' || count(*) filter (where so_do_autor) from privado.codigo_de_texto k where k.escondido_id = pg_temp.reg(chave) $$;
create function pg_temp.total() returns int language sql as $$ select count(*)::int from privado.codigo_de_texto $$;
create function pg_temp.ligar() returns void language sql as
  $$ select privado.chave_do_reenvio(); select privado.mudar_denuncia_urgente(true, 'teste sintetico'); $$;
create function pg_temp.desligar() returns void language sql as $$ select privado.mudar_denuncia_urgente(false, 'teste sintetico'); select privado.limpar_depois_de_desligar(); $$;

-- Os gravadores, cada um com um texto.
create function pg_temp.perfil(conta int, corpo jsonb) returns text language sql as
  $$ select pg_temp.como(conta, format('select public.atualizar_apresentacao_profissional(%L)', corpo)) $$;
create function pg_temp.servico(conta int, descricao text, inclui text) returns text language sql as $$
  select pg_temp.como(conta, format('select public.definir_servicos(%L)', jsonb_build_array(jsonb_build_object(
    'funcao_id', (select id from public.funcao where nome = 'garçom'), 'unidade', 'pacote', 'valor_centavos', 9000, 'descricao_pacote', descricao, 'inclui', inclui))))
$$;
create function pg_temp.vaga(obs text, traje text default null, resp text default 'Recebe Sintético', conta int default 1, casa int default 21, chave uuid default gen_random_uuid()) returns text language sql as $$
  select pg_temp.como(conta, format($f$select public.publicar_vaga(estabelecimento_id => %L, funcao_id => %L, inicio_em => '2027-01-25 21:00+00', fim_em => '2027-01-26 02:00+00',
    local => 'Rua Sintética 1001', ponto => '{"latitude": -15.7942, "longitude": -47.8822}', valor_centavos => 15000, posicoes => 1, inclui_refeicao => true,
    inclui_transporte => false, exige_material_proprio => false, responsavel_local => %L, modo => 'urgencia', chave => %L, traje => %L, observacoes => %L,
    regiao_administrativa => 'Plano Piloto')$f$, pg_temp.id(casa), (select id from public.funcao where nome = 'garçom'), resp, chave, traje, obs))
$$;
create function pg_temp.escala(nome text, obs1 text, obs2 text) returns text language sql as $$
  select pg_temp.como(1, format('select public.publicar_escala(%L, %L, %L, %L)', pg_temp.id(21),
    jsonb_build_object('nome', nome, 'data', '2027-01-26', 'local', 'SHN Quadra 5', 'regiao_administrativa', 'Plano Piloto', 'ponto', jsonb_build_object('latitude', -15.784, 'longitude', -47.889)),
    (select jsonb_agg(jsonb_build_object('funcao_id', (select id from public.funcao where nome = 'garçom'), 'inicio_em', '2027-01-26 21:00:00+00', 'fim_em', '2027-01-27 02:00:00+00',
       'valor_centavos', 15000, 'posicoes', 1, 'inclui_refeicao', true, 'inclui_transporte', false, 'exige_material_proprio', false, 'responsavel_local', 'Recebe Sintético',
       'modo', 'urgencia', 'observacoes', o) order by n) from unnest(array[obs1, obs2]) with ordinality x (o, n)), gen_random_uuid()))
$$;
create function pg_temp.chamar(recado text) returns text language sql as $$
  select pg_temp.como(1, format($f$select public.chamar_profissional(chave => gen_random_uuid(), profissional_id => %L, estabelecimento_id => %L, funcao_id => %L,
    inicio_em => '2027-01-28 21:00+00', fim_em => '2027-01-29 02:00+00', local => 'Rua Sintética 1001', regiao_administrativa => 'Plano Piloto',
    ponto => '{"latitude": -15.7942, "longitude": -47.8822}', valor_centavos => 15000, inclui_refeicao => true, inclui_transporte => false, exige_material_proprio => false,
    responsavel_local => 'Recebe Sintético', recado => %L)$f$, pg_temp.id(113), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), recado))
$$;
create function pg_temp.desistir(conta int, motivo text) returns text language sql as
  $$ select pg_temp.como(conta, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(300 + conta), motivo)) $$;
create function pg_temp.cancelar_vaga(v int, motivo text) returns text language sql as
  $$ select pg_temp.como(1, format('select public.cancelar_vaga(%L, %L)', pg_temp.id(v), motivo)) $$;

-- O motivo do 13 entra com a chave desligada, e é retirado depois.
select is(pg_temp.desistir(13, pg_temp.t('motivo')), 'ok', 'M0 o motivo que será retirado');

-- ── A. A condição e a marcação ────────────────────────────────────────────────
-- As condições para ligar têm o teste 1031. Aqui interessa o que acontece com a chave ligada.
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select '{}'::text[] $$;
select privado.chave_do_reenvio() \g /dev/null
-- Valores de teste. Os do servidor são outros, preenchidos à mão, e ficam fora do repositório.
insert into privado.reenvio_limite (distancia) values (11);
select is((select cumprida_em is null from privado.denuncia_urgente_condicao where codigo = 'reenvio'), true, 'A1 sem o tamanho mínimo do texto, a condição não se cumpre');
update privado.reenvio_limite set texto_minimo = 20;
select is((select cumprida_em is not null from privado.denuncia_urgente_condicao where codigo = 'reenvio'), true, 'A2 gravado, cumpre');
select lives_ok($$select pg_temp.ligar()$$, 'A3 e a chave liga');

insert into d values ('perfil', pg_temp.esconder('texto_perfil', 11)), ('vaga', pg_temp.esconder('texto_vaga', 31)),
  ('recado', pg_temp.esconder('recado_chamada', 41)), ('motivo', pg_temp.esconder('motivo_cancelamento', 13));

create temp table previa as select pg_temp.pedir('perfil', array['apresentacao', 'cursos'])::jsonb as r;
select is((select r -> 'codigo_de_texto' -> 'marcados' from previa), '["apresentacao", "cursos"]'::jsonb, 'A4 a prévia da decisão diz o que ganha código');
select is((select r -> 'codigo_de_texto' -> 'curtos' from previa), '["cursos"]'::jsonb, 'A5 e que campo curto não gera');
select is(pg_temp.total(), 0, 'A6 antes de confirmar, nada se grava');
create temp table feita as select pg_temp.retirar('perfil', array['apresentacao', 'cursos']) as r;
select is(pg_temp.codigos('perfil'), '2 1', 'A7 confirmada: um código por texto marcado, e o de uso em outra conta leva a marca');
select is((select jsonb_array_length(r -> 'codigo_de_texto' -> 'outros_usos') from feita), 1, 'A8 a equipe lê onde o outro uso está');
select ok(exists (select 1 from privado.alerta_emitido where codigo = 'texto_retirado_em_outra_conta'), 'A9 e é avisada');
select is((select count(*)::int from privado.codigo_de_texto k where k.codigo = privado.codigo_do_texto(pg_temp.t('inocente'))), 0, 'A10 o campo sem marca não ganha código');
select ok(not exists (select 1 from privado.codigo_de_texto k where k.codigo = encode(sha256(convert_to(privado.normalizar(pg_temp.t('ruim')), 'UTF8')), 'hex')),
  'A11 o código não se refaz sem a chave do servidor');

select is(pg_temp.retirar('vaga', null) -> 'codigo_de_texto' ->> 'aviso', 'Nenhum campo marcado: a retirada vale como antes, e nenhum código nasce.', 'A12 sem marca, o comando diz');
select is(pg_temp.codigos('vaga'), '0 0', 'A13 e nenhum código nasce');
select is((select array_agg(retirada) from privado.textos_para_marcar()), array[pg_temp.reg('vaga')], 'A14 a retirada sem marcação fica na lista');
select is(pg_temp.marcar('vaga', array['recado']), 'campo_invalido campos', 'A15 campo que não é daquele texto é recusado');
select is(pg_temp.marcar('vaga', array['observacoes'], 9), 'sem_permissao operador_id', 'A16 quem é da casa não marca o texto dela');
select is(pg_temp.marcar('vaga', array['observacoes'])::jsonb -> 'marcados', '["observacoes"]'::jsonb, 'A17 a equipe marca depois');
select is((select count(*)::int from privado.textos_para_marcar()), 0, 'A18 e a retirada sai da lista');
select is(pg_temp.retirar('recado', array['recado']) -> 'codigo_de_texto' -> 'marcados', '["recado"]'::jsonb, 'A19 o recado');
select is(pg_temp.retirar('motivo', array['motivo']) -> 'codigo_de_texto' -> 'marcados', '["motivo"]'::jsonb, 'A20 o motivo');

-- ── B. Ligada: cada gravador recusa, com o mesmo erro do filtro comum ─────────
select is(pg_temp.perfil(12, jsonb_build_object('apresentacao', pg_temp.t('ruim'))), 'campo_invalido apresentacao', 'B1 perfil, de outra conta');
select is(pg_temp.perfil(12, jsonb_build_object('onde_trabalhei', upper(translate(pg_temp.t('ruim'), 'á', 'a')) || '!!!')), 'campo_invalido onde_trabalhei',
  'B2 sem contar maiúsculas, acentos e pontuação, em qualquer campo');
select is(pg_temp.perfil(12, jsonb_build_object('cursos', jsonb_build_array('Barista', pg_temp.t('ruim')))), 'campo_invalido cursos', 'B3 cursos');
select is(pg_temp.servico(12, pg_temp.t('ruim'), 'Gelo'), 'campo_invalido descricao_pacote', 'B4 pacote do serviço');
select is(pg_temp.servico(12, 'Pacote de festa', pg_temp.t('ruim')), 'campo_invalido inclui', 'B5 o que o serviço inclui');
select is(pg_temp.vaga(pg_temp.t('obs')), 'campo_invalido observacoes', 'B6 vaga nova');
select is(pg_temp.vaga(null, pg_temp.t('ruim')), 'campo_invalido traje', 'B7 o texto de um perfil não entra como traje de vaga');
select is(pg_temp.vaga(null, null, pg_temp.t('ruim'), 2, 22), 'campo_invalido responsavel_local', 'B8 nem como responsável, em outra casa');
select is(pg_temp.escala('Festa sintética', 'Sem novidade', pg_temp.t('obs')), 'campo_invalido vagas[1].observacoes', 'B9 escala, no item que repete o texto');
select is(pg_temp.escala(pg_temp.t('obs'), 'Sem novidade', 'Sem novidade'), 'campo_invalido evento.nome', 'B10 nome do evento');
select is(pg_temp.chamar(pg_temp.t('recado')), 'campo_invalido recado', 'B11 recado da chamada');
select is(pg_temp.desistir(14, pg_temp.t('motivo')), 'campo_invalido motivo', 'B12 motivo da desistência');
select is(pg_temp.cancelar_vaga(34, pg_temp.t('motivo')), 'campo_invalido motivo', 'B13 motivo do cancelamento da vaga');
select is(pg_temp.no_log(12, format('select public.atualizar_apresentacao_profissional(%L)', jsonb_build_object('apresentacao', pg_temp.t('ruim')))),
  pg_temp.no_log(12, format('select public.atualizar_apresentacao_profissional(%L)', jsonb_build_object('apresentacao', 'fale comigo em zq@exemplo.com'))),
  'B14 no registro do servidor, a recusa é a mesma do filtro comum (perfil)');
select is(pg_temp.no_log(1, format($f$select public.definir_servicos(%L)$f$, '[]')), pg_temp.no_log(1, 'select public.definir_servicos(''[]'')'), 'B15 a leitura da pilha é estável');
select is(pg_temp.no_log(14, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(314), pg_temp.t('motivo'))),
  pg_temp.no_log(14, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(314), 'me chama no 61 99999-8888')), 'B16 (motivo)');
select ok(pg_temp.no_log(14, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(314), pg_temp.t('motivo'))) like '%campo_invalido%motivo%cancelar_posicao%',
  'B17 e é a recusa que se comparou');
-- O campo inocente do mesmo bloco, o curto e a frase que outra conta usava.
select is(pg_temp.perfil(11, jsonb_build_object('onde_trabalhei', pg_temp.t('inocente'))), 'ok', 'B18 o autor volta a escrever o campo inocente');
select is(pg_temp.vaga(null, pg_temp.t('traje')), 'ok', 'B19 e a casa, o traje que saiu junto');
select is(pg_temp.perfil(13, jsonb_build_object('cursos', jsonb_build_array(pg_temp.t('curto')))), 'ok', 'B20 campo curto marcado não barra');
select is(pg_temp.perfil(13, jsonb_build_object('apresentacao', pg_temp.t('comum'))), 'ok', 'B21 a frase que outra conta já usava não barra terceiros');
select is(pg_temp.perfil(12, jsonb_build_object('onde_trabalhei', pg_temp.t('comum'))), 'ok', 'B22 nem quem já a usava');
select is(pg_temp.perfil(11, jsonb_build_object('apresentacao', pg_temp.t('comum'))), 'campo_invalido apresentacao', 'B23 só quem teve o texto retirado');
-- O motivo com contato, e o turno nunca fica preso.
select is(array[pg_temp.desistir(14, 'me chama no 61 99999-8888'), pg_temp.desistir(14, 'meu pix 3f2a1b4c-9d8e-4f6a-b1c2-d3e4f5a6b7c8'), pg_temp.desistir(14, 'veja em www.exemplo.com')],
  array['campo_invalido motivo', 'campo_invalido motivo', 'campo_invalido motivo'], 'B24 telefone, chave Pix e link não entram no motivo');
select is(pg_temp.cancelar_vaga(34, 'mande e-mail para zq@exemplo.com'), 'campo_invalido motivo', 'B25 nem no motivo da vaga');
select is(pg_temp.desistir(14, 'Imprevisto de saúde na família'), 'ok', 'B26 com outro texto, cancela');
select is(pg_temp.cancelar_vaga(34, 'O evento foi adiado'), 'ok', 'B27 a vaga também');
-- O motivo diz quando, onde e quanto: data, hora, período, CEP e valor entram, juntos na mesma frase. Contato continua fora.
select is((select array_agg(f) from unnest(array[
    'Turno de 26/12/2026 14:00 às 22:00 cancelado por falta de luz', 'Endereço errado, CEP 70000-000', 'Não consigo das 18:00 às 23:00 do dia 26/12/2026',
    'O evento de 26.12.2026 foi adiado para 02.01.2027', 'A casa pediu para pagar por Pix antes do turno', 'Combinei R$ 180,00 e mudaram para R$ 120,00',
    'Consulta no dia 26-12-2026 às 08:30 e retorno 28-12-2026 às 09:15', 'Só das 9h às 17h de 2026-12-26, na CEP: 70000-000, por R$ 1.200,00 ou 150 reais']) f
  where not privado.motivo_sem_contato(f)), null::text[], 'B30 quando, onde e quanto entram no motivo');
select is((select array_agg(f) from unnest(array[
    'Me chama no 61 99999-9999', 'Fala comigo no @fulano', 'Escreva para zq@exemplo.com', 'Veja em www.exemplo.com', 'Chave 3f2a1b4c-9d8e-4f6a-b1c2-d3e4f5a6b7c8',
    '26/12/2026 61 99999-9999', 'Liga 61 99999 9999 das 18:00 às 23:00', 'R$ 61999999999', '61999999999 reais', 'CEP 61 99999-9999', '61 9999 10:00 9999',
    'Pix 999.999.999-99', 'meu zap seis um nove nove nove nove nove nove nove nove nove']) f
  where privado.motivo_sem_contato(f)), null::text[], 'B31 telefone, @, e-mail, link e chave Pix não, nem disfarçados de data, hora, CEP ou valor');
select is(pg_temp.desistir(12, 'Turno de 26/12/2026 14:00 às 22:00 cancelado por falta de luz'), 'ok', 'B32 e o app cancela com a data e a hora');
select is(pg_temp.desistir(13, pg_temp.t('motivo')), 'ok', 'B28 o reenvio do cancelamento que já aconteceu segue respondendo');
select is(pg_temp.cancelar_vaga(34, pg_temp.t('motivo')), 'ok', 'B29 o da vaga também');

-- ── C. Desligada: nada se compara nem se grava ────────────────────────────────
select pg_temp.desligar();
select is(array[pg_temp.perfil(12, jsonb_build_object('apresentacao', pg_temp.t('ruim'))), pg_temp.vaga(pg_temp.t('obs')), pg_temp.chamar(pg_temp.t('recado'))],
  array['ok', 'ok', 'ok'], 'C1 desligada, o texto entra');
select is(pg_temp.marcar('vaga', array['traje'])::jsonb ->> 'aviso', 'A chave está desligada: nada foi gravado. A retirada fica na lista para marcar depois.', 'C2 e não se marca');
select is(pg_temp.total(), 5, 'C3 os códigos de antes ficam');

-- ── D. Religada ───────────────────────────────────────────────────────────────
select pg_temp.ligar();
select is(pg_temp.perfil(12, jsonb_build_object('apresentacao', pg_temp.t('ruim'))), 'ok', 'D1 o que já estava gravado e não muda, passa');
select is(pg_temp.perfil(13, jsonb_build_object('apresentacao', pg_temp.t('ruim'))), 'campo_invalido apresentacao', 'D2 escrito agora, não');
update public.profissional_funcao set funcao_id = funcao_id where profissional_id = pg_temp.id(115);
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, descricao_pacote, inclui)
select pg_temp.id(115), id, 'pacote', 9000, 'Pacote de festa', pg_temp.t('ruim') from public.funcao where nome = 'garçom';
select is(pg_temp.servico(15, 'Pacote de festa', pg_temp.t('ruim')), 'ok', 'D3 nos serviços, o que já estava também passa');
select is(pg_temp.servico(15, pg_temp.t('ruim'), pg_temp.t('ruim')), 'ok', 'D3b e o mesmo texto, já gravado, em outro campo do serviço');
select is(pg_temp.como(2, format('select public.republicar_vaga(%L, %L, %L, gen_random_uuid())', pg_temp.id(33), '2027-01-30 21:00+00', '2027-01-31 02:00+00')),
  'ok', 'D4 republicar uma vaga sem texto retirado passa');
update public.vaga set observacoes = pg_temp.t('obs') where id = pg_temp.id(35);
select is(pg_temp.como(1, format('select public.republicar_vaga(%L, %L, %L, gen_random_uuid())', pg_temp.id(35), '2027-01-30 21:00+00', '2027-01-31 02:00+00')),
  'campo_invalido observacoes', 'D5 republicar outra com o texto retirado é publicar de novo');

-- ── E. Caso separado ─────────────────────────────────────────────────────────
select pg_temp.desligar();
update public.profissional set apresentacao = pg_temp.t('separado') where id = pg_temp.id(117);
select pg_temp.ligar();
insert into d values ('separado', pg_temp.esconder('texto_perfil', 17));
select is(pg_temp.marcar('separado', array['apresentacao']), 'sem_retirada retirada', 'E1 sem decisão nem separação, não há o que marcar');
update privado.denuncia_detalhe set separada_em = privado.agora() where escondido_id = pg_temp.reg('separado');
select is(pg_temp.marcar('separado', array['apresentacao'])::jsonb -> 'marcados', '["apresentacao"]'::jsonb, 'E2 o caso separado se marca antes da decisão');
select is(pg_temp.perfil(13, jsonb_build_object('apresentacao', pg_temp.t('separado'))), 'campo_invalido apresentacao', 'E3 e barra');
select pg_temp.desligar();
select pg_temp.ligar();
select is(pg_temp.perfil(14, jsonb_build_object('apresentacao', pg_temp.t('separado'))), 'campo_invalido apresentacao', 'E4 religada, segue barrando');
-- O caso foi visto e volta ao caminho comum: separado, o conteúdo não volta (20261225374000).
update privado.denuncia_detalhe set separada_em = null where escondido_id = pg_temp.reg('separado');
update privado.conteudo_escondido set decisao = 'manter', decisao_motivo = 'Caso sintético', decidido_em = privado.agora() where id = pg_temp.reg('separado');
select privado.devolver_conteudo(pg_temp.reg('separado')) \g /dev/null
select is(array[pg_temp.codigos('separado'), pg_temp.perfil(14, jsonb_build_object('apresentacao', pg_temp.t('separado')))], array['0 0', 'ok'],
  'E5 mantido o conteúdo, o código sai');

-- ── F. Caso apagado ───────────────────────────────────────────────────────────
create temp table perfil_reg as select pg_temp.reg('perfil') as id;
update privado.codigo_de_texto set criado_em = '2027-01-11 12:00+00' where escondido_id = (select id from perfil_reg);
delete from privado.conteudo_escondido where id = (select id from perfil_reg);
select is((select array[count(*)::text, min(criado_em at time zone 'America/Sao_Paulo')::text] from privado.codigo_de_texto
            where codigo = privado.codigo_do_texto(pg_temp.t('ruim')) and escondido_id is null),
  array['1', '2027-01-01 00:00:00'], 'F1 apagado o caso, sobra o código geral, com o mês');
select is((select count(*)::int from privado.codigo_de_texto where codigo = privado.codigo_do_texto(pg_temp.t('comum'))), 0, 'F2 o que valia só para quem publicou sai com o caso');
select is(array[pg_temp.perfil(13, jsonb_build_object('onde_trabalhei', pg_temp.t('ruim'))), pg_temp.perfil(11, jsonb_build_object('apresentacao', pg_temp.t('comum')))],
  array['campo_invalido onde_trabalhei', 'ok'], 'F3 o geral segue barrando, e o autor volta a escrever a frase comum');
select pg_temp.desligar();
select is(pg_temp.perfil(13, jsonb_build_object('onde_trabalhei', pg_temp.t('ruim'))), 'ok', 'F4 desligada, passa');
select pg_temp.ligar();
select is(pg_temp.perfil(14, jsonb_build_object('onde_trabalhei', pg_temp.t('ruim'))), 'campo_invalido onde_trabalhei', 'F5 religada, barra');

-- ── G. A revisão pela equipe ──────────────────────────────────────────────────
create temp table revisao as select privado.operacao_revisar_texto(upper(pg_temp.t('obs')), pg_temp.id(8)) as r;
select is((select array[r ->> 'casou', r ->> 'liberado', (r -> 'codigos' -> 0 ->> 'retirada')] from revisao), array['true', 'false', pg_temp.reg('vaga')::text],
  'G1 a equipe lê com que retirada o texto casa');
select is(pg_temp.tenta(format('select privado.operacao_revisar_texto(%L, %L)::text', pg_temp.t('obs'), pg_temp.id(9))), 'sem_permissao operador_id', 'G2 sem relação com o caso');
select is(pg_temp.tenta(format('select privado.operacao_revisar_texto(%L, %L)::text', pg_temp.t('obs'), pg_temp.id(1))), 'sem_permissao operador_id', 'G3 e só a equipe');
select is(privado.operacao_revisar_texto('Texto que não casa com nada do que saiu', pg_temp.id(8)) ->> 'casou', 'false', 'G4 o que não casa, a equipe fica sabendo');
select is(privado.operacao_revisar_texto(pg_temp.t('obs'), pg_temp.id(8), true) ->> 'liberado', 'true', 'G5 liberado');
select is((select array[count(*)::text, min(liberado_por::text)] from privado.liberacao_de_texto), array['1', pg_temp.id(8)::text], 'G6 com quem e quando, sem o texto');
select is(pg_temp.vaga(pg_temp.t('obs')), 'ok', 'G7 e o texto volta a passar, para qualquer um');
select pg_temp.desligar();
select pg_temp.ligar();
select is(pg_temp.vaga(pg_temp.t('obs')), 'ok', 'G8 também depois de religar');

-- ── H. Quem lê e quem executa ────────────────────────────────────────────────
select ok(not bool_or(has_table_privilege(r, x, 'select')), 'H1 nenhum papel lê a chave nem os códigos')
  from unnest(array['anon', 'authenticated', 'service_role']) r, unnest(array['privado.chave_do_texto', 'privado.codigo_de_texto', 'privado.liberacao_de_texto']) x;
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'H2 o app não compara nem marca por chamada própria')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.texto_retirado(text, uuid)', 'privado.codigo_do_texto(text)', 'privado.operacao_marcar_texto(uuid, text[], uuid)',
                    'privado.operacao_revisar_texto(text, uuid, boolean)', 'privado.textos_para_marcar()', 'privado.motivo_sem_contato(text)', 'privado.exigir_texto_aceitavel(jsonb, uuid, text[])']) f;
select throws_ok($$insert into privado.codigo_de_texto (codigo) values ('abc')$$, '23514', null, 'H3 o código tem o formato dele');
select throws_ok($$insert into privado.codigo_de_texto (codigo, so_do_autor) values (repeat('a', 64), true)$$, '23514',
  'new row for relation "codigo_de_texto" violates check constraint "codigo_de_texto_do_autor_com_caso"', 'H4 o que vale só para quem publicou precisa do caso');
select throws_ok($$insert into privado.codigo_de_texto (codigo, escondido_id) select codigo, escondido_id from privado.codigo_de_texto where escondido_id is not null limit 1$$,
  '23505', null, 'H5 um código por caso e texto');
select throws_ok($$insert into privado.chave_do_texto (unica, chave) values (false, '\x00')$$, '23514', null, 'H6 uma chave só');
select throws_ok($$update privado.reenvio_limite set texto_minimo = 0$$, '23514', null, 'H7 o tamanho mínimo é positivo');

select * from finish();
rollback;
