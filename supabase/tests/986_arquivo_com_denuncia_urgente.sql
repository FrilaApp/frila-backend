-- 986_arquivo_com_denuncia_urgente.sql
--
-- O arquivo de "Exportar meus dados" com a denúncia urgente ligada (20261224300500): enquanto não há decisão, ele é idêntico ao de antes,
-- em cada conteúdo que sai do ar. Depois, só a retirada aparece.
--   Contas: 1 e 4 administram a casa 21; 8 é da equipe; 11 tem foto e textos; 12 recebeu a chamada 41; 13 desistiu do turno; 14 e 15 só denunciam.
-- A massa é a do teste 984. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-986';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(41);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('98600000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb; msg text; det text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text, det = pg_exception_detail;
    r := msg::jsonb || det::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;

-- ── Massa ─────────────────────────────────────────────────────────────────────
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, nome, 'c986-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from (values (1, 'Dona Um'), (2, 'Vizinha Dois'), (4, 'Socia Quatro'), (8, 'Equipe Oito'), (9, 'Equipe Nove'), (11, 'Marcela Onze'), (12, 'Tadeu Doze'),
               (13, 'Rebeca Treze'), (14, 'Janaína Catorze'), (15, 'Otávio Quinze')) x (n, nome);
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8)), (pg_temp.id(9));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), nome, '986000000001' || n, 'food_service', 'Rua Sintética 984', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from (values (21, 'Cantina Sintética'), (22, 'Padaria Vizinha')) x (n, nome);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel, criado_em)
values (pg_temp.id(1), pg_temp.id(21), 'administrador', '2026-12-01'), (pg_temp.id(4), pg_temp.id(21), 'administrador', '2026-12-02'),
       (pg_temp.id(9), pg_temp.id(21), 'operador', '2026-11-01'), (pg_temp.id(2), pg_temp.id(22), 'administrador', '2026-12-01');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15]) n;
update public.profissional set apresentacao = 'Sobre mim sintético', onde_trabalhei = 'Lugares sintéticos', cursos = array['Curso um', 'Curso dois'] where id = pg_temp.id(111);
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(111), f.id from public.funcao f where f.nome = 'garçom';
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, inclui)
select pg_temp.id(111), f.id, 'hora', 5000, 'Inclui sintético' from public.funcao f where f.nome = 'garçom';
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'Rua Sintética 984',
       'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 5, true, false, false, 'Recebe Sintético', 'Traje sintético', 'Observação sintética', 'urgencia', gen_random_uuid(),
       pg_temp.id(1), '2027-01-10 12:00+00', 'publicada' from unnest(array[31, 32, 33, 34]) v;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + n), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(100 + n), '2027-01-10 13:00+00' from unnest(array[13, 14]) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) select pg_temp.id(400 + n), pg_temp.id(300 + n), 15000, 'pendente' from unnest(array[13, 14]) n;
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, recado, expira_em, criada_em, chave)
values (pg_temp.id(41), pg_temp.id(31), pg_temp.id(112), pg_temp.id(21), pg_temp.id(1), 'aberta', 'Recado sintético', '2027-01-12 12:00+00', '2027-01-11 11:00+00', gen_random_uuid());
update privado.recurso set ligado = true where chave in ('chamada_direta', 'busca_profissionais', 'perfil_rico');
update privado.configuracao_app set foto_de_perfil = true;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(51), pg_temp.id(11), null, 'profissional', 'foto_perfil', 'perfil/986-51.jpg', 'image/jpeg', 1000, 'aprovada'),
       (pg_temp.id(52), pg_temp.id(1), pg_temp.id(21), 'estabelecimento', 'foto_perfil', 'perfil/986-52.jpg', 'image/jpeg', 1000, 'aprovada');
select pg_temp.como(13, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(313), 'Motivo sintético da desistência'));

create temp table g (k text primary key, v jsonb);
create function pg_temp.denunciar(chave text, conta int, corpo jsonb) returns text language plpgsql as $$
declare r jsonb;
begin
  r := pg_temp.como(conta, 'select public.denunciar(' ||
    (select string_agg(format('%I => %L', k, v), ', ')
       from jsonb_each_text(jsonb_build_object('relato', 'Vi que a foto mostra a colega de trabalho e a foto mostra nudez', 'chave', gen_random_uuid(), 'motivo', 'violencia_mulher', 'parece_menor', 'nao') || corpo) e (k, v)) || ')');
  insert into g values (denunciar.chave, r);
  return coalesce(r ->> 'conteudo_oculto', r ->> 'code');
end $$;
create function pg_temp.pessoa(n int, extra jsonb) returns jsonb language sql as
  $$ select jsonb_build_object('alvo_tipo', 'profissional', 'alvo_id', pg_temp.id(100 + n)) || extra $$;
create function pg_temp.casa(extra jsonb) returns jsonb language sql as
  $$ select jsonb_build_object('alvo_tipo', 'estabelecimento', 'alvo_id', pg_temp.id(21)) || extra $$;
create function pg_temp.oc(k text) returns uuid language sql as $$ select (v ->> 'ocorrencia_id')::uuid from g where g.k = oc.k $$;
create function pg_temp.esc(k text) returns privado.conteudo_escondido language sql as
  $$ select e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = pg_temp.oc(k) $$;
-- A resposta da operação, ou o código e o detalhe da recusa.
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  execute sql into r;
  return r::text;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
-- Como quem decide faz: pede, lê a prévia e confirma com o código dela. `previa` é só o primeiro passo.
create function pg_temp.previa(k text, decisao text, op int default 8, motivo text default 'O texto está dentro das regras', outras text[] default '{}', codigo text default null, publico boolean default false, regra text default 'ofensa') returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, %L, %L, %L, %L)', pg_temp.oc(k), decisao, motivo, pg_temp.id(op), (select coalesce(array_agg(pg_temp.oc(x)), '{}') from unnest(outras) x), codigo, publico, case decisao when 'retirar' then regra end)) $$;
create function pg_temp.decidir(k text, decisao text, op int default 8, motivo text default 'O texto está dentro das regras', outras text[] default '{}', publico boolean default false, regra text default 'ofensa') returns text language plpgsql as $$
declare v text := pg_temp.previa(k, decisao, op, motivo, outras, null, publico, regra);
begin
  if v like '{%' and v::jsonb ? 'confirmacao' then
    v := pg_temp.previa(k, decisao, op, motivo, outras, v::jsonb ->> 'confirmacao', publico, regra);
  end if;
  return v;
end $$;

update privado.denuncia_urgente_condicao set cumprida_em = privado.agora() where cumprida_em is null;
select privado.confirmar_correio_das_decisoes();
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select pg_temp.agora('2027-01-11 13:00:00');
update public.profissional_servico set descricao_pacote = null, inclui = 'Inclui sintético' where profissional_id = pg_temp.id(111);

create temp table antes as select n, privado.meus_dados(pg_temp.id(n)) as j from unnest(array[1, 4, 11, 13]) n;
create function pg_temp.igual(n int) returns boolean language sql as $$ select privado.meus_dados(pg_temp.id(n)) = (select j from antes a where a.n = igual.n) $$;
create function pg_temp.decisoes(n int) returns jsonb language sql as $$ select privado.meus_dados(pg_temp.id(n)) -> 'decisoes' $$;
select ok((select j::text from antes where n = 11) like all (array['%Sobre mim sintético%', '%Lugares sintéticos%', '%Curso dois%', '%Inclui sintético%', '%"aprovada"%'])
  and (select j::text from antes where n = 4) like '%Recado sintético%' and (select j::text from antes where n = 13) like '%Motivo sintético da desistência%', 'partida: os arquivos trazem cada conteúdo');

-- ── A. Escondido, o arquivo não muda ──────────────────────────────────────────
select is(pg_temp.denunciar('foto', 14, pg_temp.pessoa(11, '{"conteudo": "foto_perfil"}')), 'true', 'A1 a foto da pessoa sai do ar');
select is(pg_temp.denunciar('perfil', 14, pg_temp.pessoa(11, '{"conteudo": "texto_perfil"}')), 'true', 'A2 e os textos do perfil');
select is(pg_temp.denunciar('foto_casa', 14, pg_temp.casa('{"conteudo": "foto_perfil"}')), 'true', 'A3 a foto da casa');
select is(pg_temp.denunciar('vaga', 14, pg_temp.casa(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(31)))), 'true', 'A4 o texto da vaga');
select is(pg_temp.denunciar('recado', 12, pg_temp.casa(jsonb_build_object('conteudo', 'recado_chamada', 'chamada_id', pg_temp.id(41)))), 'true', 'A5 o recado da chamada');
select is(pg_temp.denunciar('motivo', 1, pg_temp.pessoa(13, jsonb_build_object('conteudo', 'motivo_cancelamento', 'turno_id', pg_temp.id(413)))), 'true', 'A6 o motivo da desistência');
select ok((select p.apresentacao is null and p.onde_trabalhei is null and p.cursos is null from public.profissional p where p.id = pg_temp.id(111)) and (select recado is null from public.chamada where id = pg_temp.id(41)), 'A7 partida: os textos saíram mesmo do ar');
select is(privado.meus_dados(pg_temp.id(11)), (select j from antes where n = 11), 'A8 o arquivo da pessoa é idêntico ao de antes');
select is(privado.meus_dados(pg_temp.id(4)), (select j from antes where n = 4), 'A9 o de quem administra a casa também');
select is(privado.meus_dados(pg_temp.id(13)), (select j from antes where n = 13), 'A10 e o de quem desistiu');
select is(privado.meus_dados(pg_temp.id(1)) - 'ocorrencias', (select j - 'ocorrencias' from antes where n = 1), 'A11 quem administra e denunciou outra pessoa só tem a mais a denúncia que abriu');
select ok((select bool_and(privado.meus_dados(pg_temp.id(n))::text !~* 'em análise|não disponível|removido pela|ocultada') from unnest(array[1, 4, 11, 13]) n), 'A12 e nenhum traz a marca de que algo saiu do ar');

-- ── B. O que a pessoa muda durante a análise ──────────────────────────────────
savepoint muda;
update public.profissional set apresentacao = 'Texto novo' where id = pg_temp.id(111);
select ok(privado.meus_dados(pg_temp.id(11)) -> 'perfil_profissional' ->> 'apresentacao' = 'Texto novo'
  and privado.meus_dados(pg_temp.id(11)) -> 'perfil_profissional' ->> 'onde_trabalhei' = 'Lugares sintéticos', 'B1 vale o texto novo, e o resto continua como ela escreveu');
select privado.marcar_texto_apagado(pg_temp.id(111), array['onde_trabalhei']);
select is(privado.meus_dados(pg_temp.id(11)) -> 'perfil_profissional' -> 'onde_trabalhei', 'null'::jsonb, 'B2 o que ela apagou não volta no arquivo');
rollback to savepoint muda;

-- ── C. O caso com roteiro próprio ─────────────────────────────────────────────
savepoint separa;
select ok(pg_temp.tenta(format('select privado.operacao_separar_denuncia(%L, %L, %L, true)', pg_temp.oc('foto'), 'Roteiro próprio, caso sintético', pg_temp.id(8))) like '{%', 'C1 a equipe separa o caso');
select ok(pg_temp.igual(11), 'C2 e o arquivo continua idêntico');
rollback to savepoint separa;

-- ── D. Decidido ───────────────────────────────────────────────────────────────
select ok(pg_temp.decidir('foto_casa', 'manter') like '%"decisao": "manter"%', 'D1 a equipe mantém a foto da casa');
select ok(pg_temp.igual(4), 'D2 e o arquivo da casa continua idêntico: nunca houve retirada');
select ok(pg_temp.decidir('foto', 'retirar', motivo => 'A imagem mostra nudez e não pode ficar no perfil', regra => 'conteudo_intimo') like '%"decisao": "retirar"%', 'D4 e retira a da pessoa, com a regra que escolheu');
select is(pg_temp.decisoes(11), '["Conteúdo retirado em 11/01/2027, porque as Regras da Comunidade proíbem nudez, conteúdo sexual e imagem de outra pessoa sem autorização. Você pode contestar."]'::jsonb, 'D5 a pessoa lê a retirada, com a regra');
select is(privado.meus_dados(pg_temp.id(11)) -> 'midias' -> 0 ->> 'estado', 'recusada', 'D6 e a foto sai como recusada');
select ok(privado.meus_dados(pg_temp.id(11)) - 'decisoes' - 'midias' = (select j - 'decisoes' - 'midias' from antes where n = 11), 'D7 o resto do arquivo não muda');
select ok(pg_temp.decidir('perfil', 'retirar', motivo => 'O texto ofende e não pode ficar no perfil') like '%"decisao": "retirar"%', 'D8 retira os textos do perfil');
select ok(privado.meus_dados(pg_temp.id(11)) -> 'perfil_profissional' -> 'apresentacao' = 'null' and jsonb_array_length(pg_temp.decisoes(11)) = 2, 'D9 o texto retirado sai do arquivo, e a decisão entra');
select ok(pg_temp.decidir('motivo', 'retirar', motivo => 'O texto ofende e não pode ficar no turno') like '%"decisao": "retirar"%', 'D10 retira o motivo da desistência');
select ok(privado.meus_dados(pg_temp.id(13))::text !~ 'em análise|Motivo sintético' and jsonb_array_length(pg_temp.decisoes(13)) = 1, 'D11 ele sai sem texto, com a decisão');
select is(jsonb_array_length(pg_temp.decisoes(14)), 0, 'D12 quem denunciou não lê decisão sobre o conteúdo dos outros');

-- ── E. A volta de um conteúdo que não sai no arquivo ──────────────────────────
create function pg_temp.moderar(qual text, vaga int, acao text) returns uuid language plpgsql as $$ declare r jsonb; begin
  execute format('select privado.operacao_moderar_%s(%L, %L, %L, %L)', qual, pg_temp.id(vaga), acao, 'Caso sintético', pg_temp.id(8)) into r;
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create temp table m as select pg_temp.moderar('conteudo', 32, 'ocultar') as a;
select pg_temp.agora('2027-01-12 13:00:00');
select isnt(pg_temp.moderar('conteudo', 33, 'ocultar'), null, 'E1 a equipe retira as vagas A e B');
select ok(privado.operacao_tirar_do_arquivo((select a from m), pg_temp.id(8)), 'E2 e marca a A para não sair no arquivo');
select is(pg_temp.decisoes(1), '["Conteúdo retirado em 12/01/2027, com base na seção 8 dos Termos de Uso (regras de conduta). Você pode contestar."]'::jsonb, 'E3 o arquivo mostra só a B');
select isnt(pg_temp.moderar('conteudo', 32, 'reexibir'), null, 'E4 a A volta');
select is(jsonb_array_length(pg_temp.decisoes(1)), 1, 'E5 e o arquivo não diz que algo voltou');
select pg_temp.agora('2027-01-13 13:00:00');
select isnt(pg_temp.moderar('conteudo', 33, 'reexibir'), null, 'E6 a B volta');
select is(pg_temp.decisoes(1) ->> 1, 'Conteúdo voltou a aparecer em 13/01/2027.', 'E7 e essa volta aparece');
create temp table mt as select pg_temp.moderar('texto', 33, 'ocultar') as a;
select ok((select a from mt) is not null and pg_temp.moderar('texto', 33, 'reexibir') is not null, 'E8 o texto da B sai e volta');
select is(jsonb_array_length(pg_temp.decisoes(1)), 4, 'E9 com o texto, a mesma coisa: a retirada e a volta dele');
select ok(privado.operacao_tirar_do_arquivo((select a from mt), pg_temp.id(8)), 'E10 marcada a retirada do texto');
select is(jsonb_array_length(pg_temp.decisoes(1)), 2, 'E10b a volta dele sai junto');
select ok(not has_table_privilege('service_role', 'privado.devolucao_da_retirada', 'select'), 'E11 ninguém lê a ligação');

-- ── F. A condição da chave ────────────────────────────────────────────────────
update privado.denuncia_urgente_condicao set cumprida_em = null where codigo <> 'arquivo';
select ok(not 'arquivo' = any (privado.falta_para_ligar_denuncia_urgente()), 'F1 a condição do arquivo se cumpre com esta migração');

select * from finish();
rollback;
