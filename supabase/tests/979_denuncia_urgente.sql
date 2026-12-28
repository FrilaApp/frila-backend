-- 979_denuncia_urgente.sql
--
-- Denúncia urgente (20261224261000, contrato 0.2.139): nos motivos conteudo_intimo e violencia_mulher, o conteúdo indicado sai do ar
-- na hora, com a chave ligada.
--   Contas: 1 é da casa 21; 2 é da casa 22; 11 a 15 são profissionais.
--   11 confirmado na vaga 31 (com evento)   12 recebeu a chamada 41 da casa 21   13 desistiu do turno e escreveu um motivo
--   14 e 15 só denunciam.   Fotos: 51 da pessoa 11, 52 da casa 21.
-- O que cada leitor vê é lido pelas RPCs públicas, e não pelas tabelas. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-979';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(125);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97900000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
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
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c979-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 11, 12, 13, 14, 15]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa 979 ' || n, '979000000001' || n, 'food_service', 'Rua Sintética 979', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from unnest(array[21, 22]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15]) n;
update public.profissional set apresentacao = 'Sobre mim sintético', onde_trabalhei = 'Lugares sintéticos', cursos = array['Curso um', 'Curso dois']
 where id = pg_temp.id(111);
insert into public.profissional_funcao (profissional_id, funcao_id)
select pg_temp.id(111), f.id from public.funcao f where f.nome = 'garçom';
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, descricao_pacote, inclui)
select pg_temp.id(111), f.id, 'pacote', 20000, 'Pacote sintético', 'Inclui sintético' from public.funcao f where f.nome = 'garçom';
insert into public.evento (id, estabelecimento_id, nome, data, local) values (pg_temp.id(61), pg_temp.id(21), 'Evento sintético', '2027-01-12', 'Rua Sintética 979');
insert into public.vaga (id, estabelecimento_id, evento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v), pg_temp.id(casa), case v when 31 then pg_temp.id(61) end, (select id from public.funcao where nome = 'garçom'),
       '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'Rua Sintética 979', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 5, true, false, false,
       'Recebe Sintético', 'Traje sintético', 'Observação sintética', 'urgencia', gen_random_uuid(), pg_temp.id(dono), '2027-01-10 12:00+00', 'publicada'
  from (values (31, 21, 1), (32, 22, 2)) x (v, casa, dono);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + n), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(100 + n), '2027-01-10 13:00+00'
  from unnest(array[11, 13, 14]) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao)
select pg_temp.id(400 + n), pg_temp.id(300 + n), 15000, 'pendente' from unnest(array[11, 13, 14]) n;
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, recado, expira_em, criada_em, chave)
values (pg_temp.id(41), pg_temp.id(31), pg_temp.id(112), pg_temp.id(21), pg_temp.id(1), 'aberta', 'Recado sintético', '2027-01-12 12:00+00', '2027-01-11 11:00+00', gen_random_uuid());
insert into public.equipe_confianca (estabelecimento_id, profissional_id) values (pg_temp.id(21), pg_temp.id(111));
update privado.recurso set ligado = true where chave in ('chamada_direta', 'busca_profissionais', 'perfil_rico');
update privado.configuracao_app set foto_de_perfil = true;
delete from vault.secrets where name in ('storage_jwt_secret', 'ler_midia_function_url');
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(51), pg_temp.id(11), null, 'profissional', 'foto_perfil', 'perfil/979-51.jpg', 'image/jpeg', 1000, 'aprovada'),
       (pg_temp.id(52), pg_temp.id(1), pg_temp.id(21), 'estabelecimento', 'foto_perfil', 'perfil/979-52.jpg', 'image/jpeg', 1000, 'aprovada');
select is(pg_temp.como(13, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(313), 'Motivo sintético da desistência')) ->> 'falta', 'false', 'partida: 13 desiste com mais de 24 h e escreve um motivo');

-- Denunciar com os parâmetros por nome, como o app faz.
create function pg_temp.denunciar(conta int, corpo jsonb) returns jsonb language sql as $$
  select pg_temp.como(conta, 'select public.denunciar(' ||
    (select string_agg(format('%I => %L', k, v), ', ')
       from jsonb_each_text(jsonb_build_object('relato', 'Relato sintético de teste', 'chave', gen_random_uuid()) || corpo) e (k, v)) || ')') $$;
create function pg_temp.casa21(extra jsonb) returns jsonb language sql as
  $$ select jsonb_build_object('alvo_tipo', 'estabelecimento', 'alvo_id', pg_temp.id(21), 'motivo', 'violencia_mulher') || extra $$;
create function pg_temp.pessoa(n int, extra jsonb) returns jsonb language sql as
  $$ select jsonb_build_object('alvo_tipo', 'profissional', 'alvo_id', pg_temp.id(100 + n), 'motivo', 'conteudo_intimo', 'papel', 'outra_pessoa') || extra $$;
create function pg_temp.perfil(leitor int, alvo int) returns jsonb language sql as
  $$ select pg_temp.como(leitor, format('select public.perfil_publico(%L)', pg_temp.id(alvo))) $$;
create function pg_temp.vaga(leitor int) returns jsonb language sql as
  $$ select pg_temp.como(leitor, format('select public.detalhe_vaga(%L)', pg_temp.id(31))) $$;
create function pg_temp.chamada() returns jsonb language sql as
  $$ select pg_temp.como(12, format('select public.detalhe_chamada(%L)', pg_temp.id(41))) $$;
create function pg_temp.painel() returns text language sql as
  $$ select pg_temp.como(1, format('select public.painel_estabelecimento(%L, %L, %L)', pg_temp.id(21), '2027-01-12', '2027-01-14'))::text $$;
create function pg_temp.avisos(codigo text) returns int language sql as
  $$ select count(*)::int from pgmq.q_email q where q.message ->> 'tipo' = 'alerta' and q.message ->> 'codigo' like codigo $$;
create temp table g (k text primary key, v jsonb);
-- Tudo o que os outros leem, sem o que muda a cada leitura (o token do link da foto).
create function pg_temp.tudo() returns text language sql as $$
  select regexp_replace(concat_ws(E'\n', pg_temp.perfil(1, 111)::text, pg_temp.perfil(11, 21)::text, pg_temp.vaga(11)::text, pg_temp.chamada()::text, pg_temp.painel()), 'token=[0-9a-f]{64}', '', 'g') $$;
create temp table antes as select pg_temp.tudo() as t;
select ok((select t from antes) like all (array['%Sobre mim sintético%', '%Lugares sintéticos%', '%Curso dois%', '%Pacote sintético%', '%Inclui sintético%', '%Recebe Sintético%',
  '%Traje sintético%', '%Observação sintética%', '%Recado sintético%', '%Motivo sintético da desistência%', '%"foto_id": "' || pg_temp.id(51) || '"%', '%"foto_id": "' || pg_temp.id(52) || '"%']),
  'partida: os leitores veem cada conteúdo que se vai esconder');

-- ── A. Quem não manda os campos novos recebe a mesma resposta ─────────────────
insert into g select 'comum', pg_temp.denunciar(14, pg_temp.casa21('{"motivo": "outro"}'));
select is((select array_agg(k order by k) from jsonb_object_keys((select v from g where k = 'comum')) k), array['criada_em', 'ocorrencia_id', 'prazo_resposta_ate', 'tipo'], 'A1 motivo comum: as quatro chaves de sempre');
select is((select v ->> 'prazo_resposta_ate' from g where k = 'comum'), '2027-01-18', 'A2 com o prazo de 5 dias úteis');
select is((select count(*)::int from privado.denuncia_detalhe), 0, 'A3 e sem detalhe gravado');

-- ── B. Recusas ─────────────────────────────────────────────────────────────────
create function pg_temp.recusa(conta int, corpo jsonb) returns text language sql as
  $$ select r ->> 'code' || ' ' || coalesce(r ->> 'details', '-') from pg_temp.denunciar(conta, corpo) r $$;
select is(pg_temp.recusa(14, pg_temp.casa21('{}')), 'campo_obrigatorio conteudo', 'B1 motivo urgente sem dizer o conteúdo');
select is(pg_temp.recusa(14, pg_temp.casa21('{"conteudo": "video"}')), 'campo_invalido conteudo', 'B2 conteúdo fora da lista');
select is(pg_temp.recusa(14, pg_temp.casa21('{"conteudo": "texto_perfil"}')), 'campo_invalido conteudo', 'B3 casa não tem texto de perfil');
select is(pg_temp.recusa(1, pg_temp.pessoa(11, '{"conteudo": "texto_vaga"}')), 'campo_invalido conteudo', 'B4 pessoa não tem texto de vaga');
select is(pg_temp.recusa(1, pg_temp.pessoa(11, '{"conteudo": "recado_chamada"}')), 'campo_invalido conteudo', 'B5 nem recado de chamada');
select is(pg_temp.recusa(14, pg_temp.casa21('{"conteudo": "texto_vaga"}')), 'campo_obrigatorio vaga_id', 'B6 texto da vaga sem a vaga');
select is(pg_temp.recusa(14, pg_temp.casa21(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(32)))), 'campo_invalido vaga_id', 'B7 vaga de outra casa');
select is(pg_temp.recusa(14, pg_temp.casa21(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(99)))), 'campo_invalido vaga_id', 'B8 vaga que não existe: a mesma recusa');
select is(pg_temp.recusa(14, pg_temp.casa21('{"conteudo": "recado_chamada"}')), 'campo_obrigatorio chamada_id', 'B9 recado sem a chamada');
select is(pg_temp.recusa(14, pg_temp.casa21(jsonb_build_object('conteudo', 'recado_chamada', 'chamada_id', pg_temp.id(41)))), 'campo_invalido chamada_id', 'B10 chamada de outra pessoa');
select is(pg_temp.recusa(1, pg_temp.pessoa(13, '{"conteudo": "motivo_cancelamento"}')), 'campo_obrigatorio turno_id', 'B11 motivo do cancelamento sem o turno');
select is(pg_temp.recusa(1, pg_temp.pessoa(11, '{"conteudo": "foto_perfil"}') - 'papel'), 'campo_obrigatorio papel', 'B12 conteúdo íntimo sem dizer quem avisa');
select is(pg_temp.recusa(1, pg_temp.pessoa(11, '{"conteudo": "foto_perfil", "papel": "amigo"}')), 'campo_invalido papel', 'B13 papel fora da lista');
select is(pg_temp.recusa(1, pg_temp.pessoa(11, '{"conteudo": "foto_perfil", "papel": "representante"}')), 'campo_obrigatorio representacao', 'B14 representante sem dizer como representa');
select is(pg_temp.recusa(1, pg_temp.pessoa(11, '{"conteudo": "foto_perfil", "papel": "representante", "representacao": "primo"}')), 'campo_invalido representacao', 'B15 representação fora da lista');
select is(pg_temp.recusa(1, pg_temp.pessoa(11, '{"conteudo": "foto_perfil", "representacao": "advogado"}')), 'campo_invalido representacao', 'B16 representação sem ser representante');
select is(pg_temp.recusa(1, pg_temp.pessoa(11, jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(52)))), 'campo_invalido midia_id', 'B17 foto que não é do alvo');
select is((select count(*)::int from privado.denuncia_detalhe), 0, 'B18 nenhuma recusa grava');

-- ── C. Desligada: aceita, não esconde, avisa na hora ──────────────────────────
select ok(not (select ligada from privado.denuncia_urgente_chave), 'C1 nasce desligada');
insert into g select 'des_intimo', pg_temp.denunciar(1, pg_temp.pessoa(11, '{"conteudo": "foto_perfil", "papel": "representante", "representacao": "advogado"}'));
insert into g select 'des_violencia', pg_temp.denunciar(12, pg_temp.casa21(jsonb_build_object('conteudo', 'recado_chamada', 'chamada_id', pg_temp.id(41))));
insert into g select 'des_nome', pg_temp.denunciar(12, pg_temp.casa21('{"conteudo": "nome"}'));
insert into g select 'des_nenhum', pg_temp.denunciar(12, pg_temp.casa21('{"conteudo": "nenhum"}'));
select is((select v ->> 'conteudo_oculto' from g where k = 'des_intimo'), 'false', 'C2 a resposta diz que não escondeu');
select is((select (v ->> 'decidir_ate')::timestamptz from g where k = 'des_intimo'), '2027-01-11 14:00+00', 'C3 conteúdo íntimo: 2 horas');
select is((select (v ->> 'decidir_ate')::timestamptz from g where k = 'des_violencia'), '2027-01-11 18:00+00', 'C4 violência: 6 horas');
select is((select (v ->> 'decidir_ate')::timestamptz from g where k = 'des_nenhum'), '2027-01-12 12:00+00', 'C5 nada publicado no Frila: 24 horas');
select is((select v ->> 'prazo_resposta_ate' from g where k = 'des_intimo'), '2027-01-11', 'C6 a data da resposta é a do prazo curto');
select is(pg_temp.tudo(), (select t from antes), 'C7 ninguém deixou de ver nada');
select is(pg_temp.avisos('denuncia\_urgente\_________'), 3, 'C8 um aviso por denúncia com conteúdo no ar, sem o teto de um por hora');
select is(pg_temp.avisos('denuncia\_urgente\_' || lower(left((select v ->> 'ocorrencia_id' from g where k = 'des_intimo'), 8))), 1, 'C9 e o código traz o protocolo curto');
select is((select (tratar_ate, vencida)::text from privado.moderacao_pendente() where ocorrencia_id = (select (v ->> 'ocorrencia_id')::uuid from g where k = 'des_intimo')),
  (('2027-01-11 14:00+00'::timestamptz, false))::text, 'C10 a fila mostra o prazo de 2 horas');
select pg_temp.agora('2027-01-11 14:00:01');
select is((select array_agg(motivo::text order by motivo) from privado.moderacao_pendente() where vencida), array['conteudo_intimo'], 'C11 vencida um segundo depois das 2 horas, e só ela');
delete from pgmq.q_email;
select privado.verificar_saude();
select is(array[pg_temp.avisos('moderacao\_vencida'), pg_temp.avisos('denuncia\_urgente\_aberta')], array[1, 1], 'C12 o vigia avisa a vencida e as três com o conteúdo no ar');
select is((select (message ->> 'valor')::int from pgmq.q_email where message ->> 'codigo' = 'denuncia_urgente_aberta'), 3, 'C13 com a conta certa');
select is((select row(d.papel, d.representacao, d.conteudo)::text from privado.denuncia_detalhe d where d.ocorrencia_id = (select (v ->> 'ocorrencia_id')::uuid from g where k = 'des_intimo')), '(representante,advogado,foto_perfil)', 'C14 quem avisa fica registrado');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'analisada' where tipo = 'denuncia';

-- ── D. Ligada: cada conteúdo some de toda leitura, e volta igual ──────────────
select throws_ok('select privado.mudar_denuncia_urgente(true, null)', '22023', null, 'D1 ligar pede o motivo');
select throws_ok($$ select privado.mudar_denuncia_urgente(true, 'Teste sintético') $$, '55000', 'condicoes_em_falta', 'D1b com condição por cumprir, não liga');
select ok(privado.falta_para_ligar_denuncia_urgente() @> array['codigo_da_foto', 'decisao', 'reenvio'], 'D1c e diz quais faltam');
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select array['reenvio'] $$;
select throws_ok($$ select privado.mudar_denuncia_urgente(true, 'Teste sintético') $$, '55000', 'condicoes_em_falta', 'D1d basta uma');
select ok(not privado.mudar_denuncia_urgente(false, 'Teste sintético'), 'D1e desligar não depende delas');
-- As condições para ligar têm o teste 1031. Aqui interessa o que acontece com a chave ligada.
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select '{}'::text[] $$;
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select ok((select ligada from privado.denuncia_urgente_chave), 'D2 com todas, liga');
select pg_temp.agora('2027-01-11 15:00:00');
delete from pgmq.q_email;
create temp table link as select substring(pg_temp.perfil(1, 111) ->> 'foto_url' from 'token=([0-9a-f]{64})$') as t;
select isnt(privado.resolver_link_leitura_midia(pg_temp.id(51), (select t from link)), null, 'D3 partida: o link da foto abre');

insert into g select 'foto', pg_temp.denunciar(1, pg_temp.pessoa(11, jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(51))));
select is((select v ->> 'conteudo_oculto' from g where k = 'foto'), 'true', 'D4 uma denúncia só, e a resposta diz que escondeu');
select is((select (v ->> 'decidir_ate')::timestamptz from g where k = 'foto'), '2027-01-12 15:00+00', 'D5 escondido, a equipe tem 24 horas');
select ok(not pg_temp.perfil(1, 111) ? 'foto_id', 'D6 o perfil não traz a foto');
select is(privado.resolver_link_leitura_midia(pg_temp.id(51), (select t from link)), null, 'D7 e o link antigo não abre');
insert into g select 'foto_casa', pg_temp.denunciar(11, pg_temp.casa21('{"conteudo": "foto_perfil"}'));
select ok((select v ->> 'conteudo_oculto' = 'true' from g where k = 'foto_casa') and not pg_temp.perfil(11, 21) ? 'foto_id', 'D8 foto da casa, sem o app dizer qual: some também');

insert into g select 'perfil', pg_temp.denunciar(2, pg_temp.pessoa(11, '{"conteudo": "texto_perfil"}'));
select ok(pg_temp.perfil(1, 111)::text not like all (array['%Sobre mim sintético%', '%Lugares sintéticos%', '%Curso %', '%Pacote sintético%', '%Inclui sintético%']), 'D9 os cinco textos do perfil somem');
insert into g select 'vaga', pg_temp.denunciar(14, pg_temp.casa21(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(31))));
select ok(pg_temp.vaga(11)::text not like all (array['%Recebe Sintético%', '%Traje sintético%', '%Observação sintética%', '%Evento sintético%']), 'D10 o texto da vaga some para quem está confirmado');
select is((select nome from public.evento where id = pg_temp.id(61)), 'Nome do evento não disponível', 'D11 com o nome do evento');
select is((select estado::text from public.posicao where id = pg_temp.id(311)), 'confirmada', 'D12 e o turno segue');
insert into g select 'recado', pg_temp.denunciar(12, pg_temp.casa21(jsonb_build_object('conteudo', 'recado_chamada', 'chamada_id', pg_temp.id(41))));
select ok(pg_temp.chamada() ->> 'estado' = 'aberta' and pg_temp.chamada() ->> 'recado' is null, 'D13 o recado some, e a chamada segue aberta');
insert into g select 'motivo', pg_temp.denunciar(1, pg_temp.pessoa(13, jsonb_build_object('conteudo', 'motivo_cancelamento', 'turno_id', pg_temp.id(413))));
select ok(pg_temp.painel() not like '%Motivo sintético%' and pg_temp.painel() like '%Texto não disponível%', 'D14 o motivo do cancelamento some do painel da casa');
select throws_ok(format('update public.ocorrencia set motivo = %L where id = %L', 'x', (select v ->> 'ocorrencia_id' from g where k = 'motivo')), '23001', null, 'D15 e a ocorrência volta a ser imutável');
select is((select count(*)::int from privado.conteudo_escondido where devolvido_em is null), 6, 'D16 seis conteúdos, seis registros');
select is(pg_temp.avisos('denuncia\_urgente\_%'), 0, 'D17 escondido, sem aviso de urgência: basta o e-mail da denúncia');
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'denuncia'), 6, 'D18 que sai para as seis, só com o id');
select ok((select bool_and((select array_agg(k order by k) from jsonb_object_keys(message) k) = array['ocorrencia_id', 'tipo']) from pgmq.q_email where message ->> 'tipo' = 'denuncia'), 'D19 e nada do conteúdo vai para a fila');

-- Quem publicou não fica sabendo quem avisou, nem em que papel.
select ok(pg_temp.como(11, 'select public.situacao_da_conta()')::text !~ 'outra_pessoa|vitima|representante|conteudo_intimo', 'D20 a situação da conta não conta da denúncia');
select ok(privado.meus_dados(pg_temp.id(11))::text !~ 'outra_pessoa|vitima|conteudo_intimo|Relato sintético', 'D21 nem a exportação dos dados de quem foi denunciado');

-- ── E. Repetir, somar e contestar pelo avesso ─────────────────────────────────
insert into g select 'segunda', pg_temp.denunciar(2, pg_temp.pessoa(11, '{"conteudo": "foto_perfil", "papel": "vitima"}'));
select is((select v ->> 'conteudo_oculto' from g where k = 'segunda'), 'true', 'E1 outra pessoa denuncia a foto já escondida: também é atendida');
select is((select count(distinct d.escondido_id)::int from privado.denuncia_detalhe d where d.ocorrencia_id in (select (v ->> 'ocorrencia_id')::uuid from g where k in ('foto', 'segunda'))), 1, 'E2 com o mesmo registro');
select is((select r1 = r2 from (select pg_temp.denunciar(14, c) as r1, pg_temp.denunciar(14, c) as r2 from (select pg_temp.casa21(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(31), 'chave', pg_temp.id(71))) as c) x) y), true, 'E3 repetir com a mesma chave devolve a mesma resposta');
select is((select count(*)::int from public.ocorrencia where chave_cliente = pg_temp.id(71)), 1, 'E4 e uma denúncia só');
update public.profissional set apresentacao = 'Texto novo sintético' where id = pg_temp.id(111);

select is((select array_agg(privado.devolver_conteudo(e.id)) from privado.conteudo_escondido e), array_fill(true, array[6]), 'E5 os seis voltam');
select ok(pg_temp.perfil(1, 111)::text like '%Texto novo sintético%', 'E6 o que a pessoa escreveu depois não se perde');
update public.profissional set apresentacao = 'Sobre mim sintético' where id = pg_temp.id(111);
select is(pg_temp.tudo(), (select t from antes), 'E7 e o resto do que os outros leem volta idêntico');
select is((select nome from public.evento where id = pg_temp.id(61)), 'Evento sintético', 'E8 com o nome do evento');
select ok((select bool_and(original = '{}' and devolvido_em is not null) from privado.conteudo_escondido), 'E9 devolvido, não fica cópia');
select ok(not privado.devolver_conteudo((select id from privado.conteudo_escondido limit 1)), 'E10 devolver de novo não faz nada');

-- Bloquear quem se denuncia não tira o efeito da denúncia.
insert into public.bloqueio (autor_id, bloqueado_id) values (pg_temp.id(15), pg_temp.id(1));
insert into g select 'bloqueou', pg_temp.denunciar(15, pg_temp.casa21(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(31))));
select is((select v ->> 'conteudo_oculto' from g where k = 'bloqueou'), 'true', 'E11 quem bloqueou a casa denuncia, e o texto sai do ar');

-- Muitas da mesma conta: avisa, e nenhuma deixa de valer.
delete from pgmq.q_email;
select pg_temp.denunciar(15, pg_temp.casa21('{"conteudo": "nenhum"}')) from generate_series(1, 4);
select is(pg_temp.avisos('denuncias\_urgentes\_em\_volume'), 0, 'E12 cinco no dia: sem aviso');
insert into g select 'sexta', pg_temp.denunciar(15, pg_temp.casa21('{"conteudo": "foto_perfil"}'));
select is(pg_temp.avisos('denuncias\_urgentes\_em\_volume'), 1, 'E13 a sexta avisa a equipe');
select is((select v ->> 'conteudo_oculto' from g where k = 'sexta'), 'true', 'E14 e esconde do mesmo jeito');

-- ── F. Falhar ao esconder não perde a denúncia ─────────────────────────────────
create function pg_temp.quebra() returns trigger language plpgsql as $$ begin raise exception 'falha sintética'; end $$;
create trigger quebra_979 before update on public.chamada for each row execute function pg_temp.quebra();
delete from pgmq.q_email;
insert into g select 'falha', pg_temp.denunciar(12, pg_temp.casa21(jsonb_build_object('conteudo', 'recado_chamada', 'chamada_id', pg_temp.id(41))));
drop trigger quebra_979 on public.chamada;
select ok((select v ? 'ocorrencia_id' and v ->> 'conteudo_oculto' = 'false' from g where k = 'falha'), 'F1 a denúncia fica, e a resposta não diz que escondeu');
select is((select (v ->> 'decidir_ate')::timestamptz from g where k = 'falha'), '2027-01-11 21:00+00', 'F2 com o prazo curto');
select is(array[pg_temp.avisos('denuncia\_urgente\_%'), (select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'denuncia')], array[1, 1], 'F3 e os dois avisos saem');
-- Sem conteúdo para esconder: a pessoa 14 não tem foto.
insert into g select 'vazio', pg_temp.denunciar(1, pg_temp.pessoa(14, '{"conteudo": "foto_perfil"}'));
select is((select v ->> 'conteudo_oculto' from g where k = 'vazio'), 'false', 'F4 sem foto no ar, a denúncia segue com o prazo curto');

-- ── G. Conta excluída e as regras vizinhas ────────────────────────────────────
insert into g select 'exclui', pg_temp.denunciar(1, pg_temp.pessoa(11, '{"conteudo": "texto_perfil"}'));
select isnt((select original from privado.conteudo_escondido where conteudo = 'texto_perfil' and devolvido_em is null), '{}'::jsonb, 'G1 partida: há texto guardado');
create temp table fora as select id from privado.conteudo_escondido where conteudo = 'texto_perfil' and devolvido_em is null;
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora(), nome = 'Conta encerrada', email = null where id = pg_temp.id(11);
select ok(privado.devolver_conteudo((select id from fora)), 'G2 a decisão se registra');
select is((select row(p.apresentacao, p.onde_trabalhei, p.cursos)::text from public.profissional p where p.id = pg_temp.id(111)), '(,,)', 'G3 mas nada volta para a conta excluída');
select is((select original from privado.conteudo_escondido where id = (select id from fora)), '{}'::jsonb, 'G4 e a cópia sai');

select pg_temp.agora('2027-01-12 10:00:00');
select pg_temp.denunciar(14, pg_temp.casa21(jsonb_build_object('conteudo', 'nenhum', 'turno_id', pg_temp.id(414))));
select is(pg_temp.como(14, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(314), 'Motivo sintético')) ->> 'falta', 'true', 'G5 14 denuncia violência e desiste no dia');
select ok(privado.falta_suspensa(pg_temp.id(314)), 'G6 a falta fica suspensa, como no assédio');

-- ── H. Quem pode o quê ────────────────────────────────────────────────────────
select ok(not bool_or(has_table_privilege(r, t, 'select,insert,update,delete')), 'H1 nenhum papel lê nem escreve as quatro tabelas')
  from unnest(array['anon', 'authenticated', 'service_role']) r, unnest(array['privado.denuncia_urgente_chave', 'privado.denuncia_urgente_condicao', 'privado.conteudo_escondido', 'privado.denuncia_detalhe']) t;
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'H2 o app não executa as funções internas')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.mudar_denuncia_urgente(boolean,text)', 'privado.motivo_urgente(text)', 'privado.esconder_conteudo(uuid)', 'privado.devolver_conteudo(uuid)',
                    'privado.denuncia_decidir_ate(uuid,interval)', 'privado.protocolo_da_denuncia(uuid)',
                    'privado.denuncia_esconde(uuid)', 'privado.falta_para_ligar_denuncia_urgente()']) f;
select ok(has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'), 'H3 denunciar: só com login')
  from (select 'public.denunciar(text,uuid,text,text,uuid,uuid,uuid,uuid,text,uuid,text,text,text)' as f) x;
select is((select count(*)::int from pg_proc where proname = 'denunciar' and pronamespace = 'public'::regnamespace), 1, 'H4 uma função só, sem a assinatura antiga ao lado');
select is((select count(*)::int from pg_class where oid in ('privado.denuncia_urgente_chave'::regclass, 'privado.denuncia_urgente_condicao'::regclass, 'privado.conteudo_escondido'::regclass, 'privado.denuncia_detalhe'::regclass)
             and relrowsecurity), 4, 'H5 RLS ligada nas quatro');
select throws_ok($$ insert into privado.conteudo_escondido (conteudo, referencia, original) values ('nenhum', gen_random_uuid(), '{}') $$, '23514', null, 'H6 conteudo_escondido_tipo');
select throws_ok(format($$ insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, papel, representacao) values (%L, %L, %L, %L) $$, (select v ->> 'ocorrencia_id' from g where k = 'comum'), x.c, x.p, x.r), '23514', null, 'H7 ' || x.nome)
  from (values ('denuncia_detalhe_conteudo', 'video', null, null), ('denuncia_detalhe_papel', 'nome', 'amigo', null),
               ('denuncia_detalhe_representacao', 'nome', 'representante', 'primo'), ('denuncia_detalhe_representante', 'nome', 'vitima', 'advogado')) x (nome, c, p, r);
select throws_ok($$ insert into privado.denuncia_urgente_chave (unica) values (false) $$, '23514', null, 'H8 denuncia_urgente_chave_unica');
select throws_ok($$ insert into privado.denuncia_urgente_chave default values $$, '23505', null, 'H9 uma linha só');

-- ── I. O que já estava fora do ar, o que mudou no meio, e de quem é cada coisa ─
-- Pessoa 12 (fotos 53 e 54) e casa 22 (vagas 32, publicada por 2, e 33, publicada por 3).
create function pg_temp.escondido(k text) returns uuid language sql as
  $$ select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = (select (v ->> 'ocorrencia_id')::uuid from g where g.k = escondido.k) $$;
create function pg_temp.email(k text) returns jsonb language sql as $$ select privado.dados_do_email((select (v ->> 'ocorrencia_id')::uuid from g where g.k = email.k)) $$;
create function pg_temp.casa22(vaga int) returns jsonb language sql as
  $$ select pg_temp.casa21(jsonb_build_object('alvo_id', pg_temp.id(22), 'conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(vaga))) $$;
create function pg_temp.texto(vaga int) returns text language sql as
  $$ select concat_ws('|', v.responsavel_local, v.traje, v.observacoes) from public.vaga v where v.id = pg_temp.id(vaga) $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(3), 'contratante', 'Pessoa Sintética 3', 'c979-3@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(3), pg_temp.id(22), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(33), v.estabelecimento_id, v.funcao_id, v.inicio_em, v.fim_em, v.local, v.ponto, v.regiao_administrativa, v.valor_centavos, v.posicoes, v.inclui_refeicao,
       v.inclui_transporte, v.exige_material_proprio, v.responsavel_local, v.traje, v.observacoes, v.modo, gen_random_uuid(), pg_temp.id(3), v.publicado_em, v.estado
  from public.vaga v where v.id = pg_temp.id(32);
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(53), pg_temp.id(12), 'profissional', 'foto_perfil', 'perfil/979-53.jpg', 'image/jpeg', 1000, 'aprovada');
insert into public.equipe_confianca (estabelecimento_id, profissional_id) values (pg_temp.id(21), pg_temp.id(112));
-- A foto que duas denúncias comuns ocultaram, com a chave desligada: a urgente assume, e a devolução a põe no ar.
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
select pg_temp.denunciar(c, pg_temp.pessoa(12, jsonb_build_object('motivo', 'assedio', 'midia_id', pg_temp.id(53))) - 'papel') from unnest(array[1, 2]) c;
select is((select estado from privado.midia where id = pg_temp.id(53)), 'ocultada', 'I1 partida: duas denúncias comuns ocultaram a foto');
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
insert into g select 'oculta', pg_temp.denunciar(1, pg_temp.pessoa(12, jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(53), 'chave', pg_temp.id(72))));
select is((select v ->> 'conteudo_oculto' from g where k = 'oculta'), 'true', 'I2 a denúncia urgente diz que está fora do ar');
select is((select array_agg(k order by k) from jsonb_object_keys(pg_temp.email('oculta')) k where k in ('decidir_ate', 'conteudo_oculto')), array['conteudo_oculto', 'decidir_ate'], 'I3 o e-mail recebe o prazo e a situação');
select is((select row((e ->> 'decidir_ate')::timestamptz, e ->> 'conteudo_oculto', e ->> 'prazo_resposta_ate')::text from pg_temp.email('oculta') e), row('2027-01-13 10:00+00'::timestamptz, 'true', '2027-01-13')::text, 'I4 fora do ar: 24 horas');
select ok(privado.devolver_conteudo(pg_temp.escondido('oculta')) and pg_temp.perfil(1, 112) ->> 'foto_id' = pg_temp.id(53)::text, 'I5 devolvida, a foto volta ao perfil');
select is((select row(r ->> 'conteudo_oculto', (r ->> 'decidir_ate')::timestamptz)::text
             from pg_temp.denunciar(1, pg_temp.pessoa(12, jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(53), 'chave', pg_temp.id(72)))) r),
          row('false', '2027-01-12 12:00+00'::timestamptz)::text, 'I6 com a denúncia aberta, a mesma chave responde que está no ar, com o prazo curto');
select is((select row((e ->> 'decidir_ate')::timestamptz, e ->> 'conteudo_oculto')::text from pg_temp.email('oculta') e), row('2027-01-12 12:00+00'::timestamptz, 'false')::text, 'I7 e o e-mail também');
select ok(not (pg_temp.email('comum') ?| array['decidir_ate', 'conteudo_oculto']) and pg_temp.email('comum') ->> 'prazo_resposta_ate' = '2027-01-18', 'I8 motivo comum: o e-mail de sempre');

-- A foto da casa que a pessoa enviou não é a foto dela.
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado, atualizado_em)
values (pg_temp.id(55), pg_temp.id(12), pg_temp.id(22), 'estabelecimento', 'foto_perfil', 'perfil/979-55.jpg', 'image/jpeg', 1000, 'aprovada', privado.agora() + interval '1 minute');
insert into g select 'pessoal', pg_temp.denunciar(1, pg_temp.pessoa(12, '{"conteudo": "foto_perfil"}'));
select is((select array_agg(estado order by id) from privado.midia where id in (pg_temp.id(53), pg_temp.id(55))), array['ocultada', 'aprovada'], 'I9 sem dizer qual, some a foto da pessoa, e a da casa fica');

-- Devolver com outra foto já no ar: a nova fica, a antiga sai como em qualquer troca.
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(54), pg_temp.id(12), 'profissional', 'foto_perfil', 'perfil/979-54.jpg', 'image/jpeg', 1000, 'aprovada');
delete from pgmq.q_expurgo_midia;
select ok(privado.devolver_conteudo(pg_temp.escondido('pessoal')), 'I10 a decisão se registra');
select is((select array_agg(estado order by id) from privado.midia where id in (pg_temp.id(53), pg_temp.id(54))), array['removida', 'aprovada'], 'I11 a foto nova fica no ar, a antiga não volta');
select is((select array_agg(message -> 'caminhos') from pgmq.q_expurgo_midia where vt <= clock_timestamp()), array['["perfil/979-53.jpg", "perfil/979-53_thumb.jpg"]'::jsonb], 'I12 e o arquivo antigo vai para o expurgo');

-- O texto que a equipe ocultou continua oculto.
create temp table texto as select pg_temp.texto(32) as t;
-- O operador das ações abaixo é da lista da equipe (20261225230000).
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(15)) on conflict do nothing;
select privado.operacao_moderar_texto(pg_temp.id(32), 'ocultar', 'Teste sintético', pg_temp.id(15));
insert into g select 'equipe', pg_temp.denunciar(14, pg_temp.casa22(32));
select is((select v ->> 'conteudo_oculto' from g where k = 'equipe'), 'true', 'I13 texto que a equipe já ocultou: a resposta diz que está fora do ar');
select ok(privado.devolver_conteudo(pg_temp.escondido('equipe')) and pg_temp.texto(32) = 'Texto não disponível' and privado.texto_da_vaga_oculto(pg_temp.id(32)), 'I14 devolver não desfaz a decisão da equipe');
select privado.operacao_moderar_texto(pg_temp.id(32), 'reexibir', 'Teste sintético', pg_temp.id(15));
select is(pg_temp.texto(32), (select t from texto), 'I15 e a equipe ainda consegue reexibir');

-- O texto da vaga é da casa: volta mesmo que quem publicou tenha saído.
insert into g select 'saiu', pg_temp.denunciar(14, pg_temp.casa22(33));
select is(pg_temp.texto(33), 'Texto não disponível', 'I16 partida: o texto saiu do ar');
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora(), nome = 'Conta encerrada', email = null where id = pg_temp.id(3);
select ok(privado.devolver_conteudo(pg_temp.escondido('saiu')), 'I17 quem publicou encerrou a conta');
select is(pg_temp.texto(33), (select t from texto), 'I18 e o texto volta para a casa');
-- O que a exclusão ou a limpeza apagou enquanto estava escondido não volta, e sai da guarda.
insert into g select 'apagado', pg_temp.denunciar(14, pg_temp.casa22(33));
update public.vaga set responsavel_local = '[removido por exclusão de conta]' where id = pg_temp.id(33);
select ok(privado.devolver_conteudo(pg_temp.escondido('apagado')) and pg_temp.texto(33) = '[removido por exclusão de conta]', 'I19 texto apagado no meio não volta');
select ok(not exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = pg_temp.id(33)), 'I20 e a cópia sai da guarda');

-- O motivo que a própria pessoa escreveu não é conteúdo da casa que ela denuncia.
insert into g select 'proprio', pg_temp.denunciar(13, pg_temp.casa21(jsonb_build_object('conteudo', 'motivo_cancelamento', 'turno_id', pg_temp.id(413))));
select is((select v ->> 'conteudo_oculto' from g where k = 'proprio'), 'false', 'I21 motivo escrito por quem denuncia: nada a esconder');
select is((select c.motivo from public.ocorrencia c where c.tipo = 'cancelamento' and c.posicao_id = pg_temp.id(313)), 'Motivo sintético da desistência', 'I22 e o texto fica');

-- O vigia conta a denúncia aberta com o conteúdo no ar: a que não escondeu e a que já foi devolvida. Encerrada, não.
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'analisada'
 where tipo = 'denuncia' and resolvido_em is null and not privado.denuncia_espera_decisao(id) and id not in (select (v ->> 'ocorrencia_id')::uuid from g where k in ('proprio', 'oculta'));
delete from pgmq.q_email;
select privado.verificar_saude();
select is((select array_agg((message ->> 'valor')::int) from pgmq.q_email where message ->> 'codigo' = 'denuncia_urgente_aberta'), array[2], 'I23 o vigia conta a que não escondeu e a devolvida, e não as encerradas nem as escondidas');

-- O dia do volume é o de Brasília: 3 às 23h e 3 à 0h30 são dias diferentes, no mesmo dia em UTC.
delete from pgmq.q_email;
select pg_temp.agora('2027-01-20 02:00:00');
select pg_temp.denunciar(12, pg_temp.casa21('{"conteudo": "nenhum"}')) from generate_series(1, 3);
select pg_temp.agora('2027-01-20 03:30:00');
select pg_temp.denunciar(12, pg_temp.casa21('{"conteudo": "nenhum"}')) from generate_series(1, 3);
select is(pg_temp.avisos('denuncias\_urgentes\_em\_volume'), 0, 'I24 a meia-noite de Brasília zera a conta');
select pg_temp.denunciar(12, pg_temp.casa21('{"conteudo": "nenhum"}')) from generate_series(1, 3);
select is(pg_temp.avisos('denuncias\_urgentes\_em\_volume'), 1, 'I25 e a sexta do mesmo dia avisa');

-- Duas denúncias juntas: a trava não pode ser mais forte que a da chave estrangeira. A disputa em si está em scripts/corrida-denuncia-urgente.sh.
select ok(pg_get_functiondef('privado.esconder_conteudo(uuid)'::regprocedure) !~* 'for\s+update', 'I26 esconder não pede trava que espere outra denúncia');
select ok(pg_get_functiondef('privado.devolver_conteudo(uuid)'::regprocedure) !~* 'for\s+update', 'I27 nem devolver');

select * from finish();
rollback;
