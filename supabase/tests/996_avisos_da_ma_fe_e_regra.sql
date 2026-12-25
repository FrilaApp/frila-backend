-- 996_avisos_da_ma_fe_e_regra.sql
--
-- O aviso da má-fé desfeita, a ordem das frases no arquivo dos dados e a regra de crianças e adolescentes fora da decisão (20261224321000).
--   Contas: 1 administra a casa 21; 2 é da casa 22; 8 e 9 são da equipe; 11 a 15 são profissionais; 31 a 60 só têm foto (a de n é 500 + n).
-- `correio` faz o papel da Edge Function. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-996';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(129);
alter table public.ocorrencia alter column criada_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('99600000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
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
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta ' || translate(n::text, '0123456789', 'abcdefghij') || 'zq',
       'c996-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 8, 9, 11, 12, 13, 14, 15] || array(select generate_series(31, 60))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8)), (pg_temp.id(9));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa Sintética ' || n, '996000000001' || n, 'food_service', 'Rua Sintética 996', 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from unnest(array[21, 22]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15] || array(select generate_series(31, 60))) n;
update public.profissional set apresentacao = 'Sobre mim sintético' where id = pg_temp.id(111);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(31), pg_temp.id(21), f.id, '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'Rua Sintética 996', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
       'Recebe Sintético', 'urgencia', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00', 'publicada' from public.funcao f where f.nome = 'garçom';
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(311), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(111), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(411), pg_temp.id(311), 15000, 'pendente');
insert into public.equipe_confianca (estabelecimento_id, profissional_id) values (pg_temp.id(21), pg_temp.id(111));
update privado.recurso set ligado = true where chave in ('busca_profissionais', 'perfil_rico');
update privado.configuracao_app set foto_de_perfil = true;
delete from vault.secrets where name in ('storage_jwt_secret', 'ler_midia_function_url');
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(m), pg_temp.id(dono), casa, case when casa is null then 'profissional' else 'estabelecimento' end, 'foto_perfil', 'perfil/996-' || m || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from (select 51 as m, 11 as dono, null::uuid as casa union all select 52, 1, pg_temp.id(21) union all select 500 + n, n, null from generate_series(31, 60) n) x;

create temp table g (k text primary key, v jsonb);
create function pg_temp.denunciar(chave text, conta int, corpo jsonb) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  r := pg_temp.como(conta, 'select public.denunciar(' ||
    (select string_agg(format('%I => %L', k, v), ', ')
       from jsonb_each_text(jsonb_build_object('relato', 'Relato sintético de teste', 'chave', gen_random_uuid(), 'motivo', 'outro') || corpo) e (k, v)) || ')');
  insert into g values (denunciar.chave, r);
  return r;
end $$;
create function pg_temp.pessoa(n int, extra jsonb default '{}') returns jsonb language sql as
  $$ select jsonb_build_object('alvo_tipo', 'profissional', 'alvo_id', pg_temp.id(100 + n)) || extra $$;
create function pg_temp.casa(extra jsonb default '{}') returns jsonb language sql as
  $$ select jsonb_build_object('alvo_tipo', 'estabelecimento', 'alvo_id', pg_temp.id(21)) || extra $$;
create function pg_temp.oc(k text) returns uuid language sql as $$ select (v ->> 'ocorrencia_id')::uuid from g where g.k = oc.k $$;
create function pg_temp.det(k text) returns privado.denuncia_detalhe language sql as $$ select d from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.esc(k text) returns privado.conteudo_escondido language sql as
  $$ select e from privado.conteudo_escondido e where e.id = (pg_temp.det(k)).escondido_id $$;
create function pg_temp.foto(m int) returns text language sql as $$ select estado from privado.midia where id = pg_temp.id(m) $$;
-- Denuncia a foto da pessoa n (ou 11, a 51) e diz o que o servidor fez e como ela ficou.
create function pg_temp.f(chave text, conta int, n int, extra jsonb default '{}') returns text language plpgsql as $$
declare m int := case n when 11 then 51 else 500 + n end;
begin
  perform pg_temp.denunciar(chave, conta, pg_temp.pessoa(n, jsonb_build_object('midia_id', pg_temp.id(m), 'parece_menor', 'nao') || extra));
  return coalesce((pg_temp.det(chave)).automatico, '-') || ' ' || pg_temp.foto(m);
end $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  execute sql into r;
  return r::text;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
create function pg_temp.decidir(k text, decisao text, regra text default 'ofensa', outras text[] default '{}', op int default 8) returns text language plpgsql as $$
declare
  c text := format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, %L, %%L, false, %L)', pg_temp.oc(k), decisao, 'A foto mostra o salão vazio', pg_temp.id(op),
                   (select coalesce(array_agg(pg_temp.oc(x)), '{}') from unnest(outras) x), case decisao when 'retirar' then regra end);
  v text := pg_temp.tenta(format(c, null));
begin
  if v like '{%' and v::jsonb ? 'confirmacao' then v := pg_temp.tenta(format(c, v::jsonb ->> 'confirmacao')); end if;
  return case when v like '{%' then concat_ws(' ', v::jsonb ->> 'decisao', v::jsonb ->> 'confirmada', v::jsonb ->> 'conteudo_no_ar') else v end;
end $$;
-- Como quem opera faz: pede, lê o e-mail e confirma com o código dele. `ma_fe_previa` é só o primeiro passo.
create function pg_temp.ma_fe_previa(k text, sim boolean default true, op int default 8, motivo text default 'O relato descreve um fato que não aconteceu', codigo text default null) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_reconhecer_ma_fe(%L, %L, %L, %L, %L)', pg_temp.oc(k), motivo, pg_temp.id(op), sim, codigo)) $$;
create function pg_temp.ma_fe(k text, sim boolean default true, op int default 8, motivo text default 'O relato descreve um fato que não aconteceu') returns text language plpgsql as $$
declare v text := pg_temp.ma_fe_previa(k, sim, op, motivo);
begin
  if v like '{%' and v::jsonb ? 'confirmacao' then v := pg_temp.ma_fe_previa(k, sim, op, motivo, v::jsonb ->> 'confirmacao'); end if;
  return v;
end $$;
create function pg_temp.separar(k text, sim boolean) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_separar_denuncia(%L, %L, %L, %L)', pg_temp.oc(k), 'Olhada por uma pessoa, caso sintético', pg_temp.id(8), sim)) $$;
create function pg_temp.encerrar(k text) returns text language sql as
  $$ select left(pg_temp.tenta(format('select privado.operacao_encerrar_denuncia(%L, %L, %L)', pg_temp.oc(k), 'Analisada, caso sintético', pg_temp.id(8))), 40) $$;
create function pg_temp.avisos(codigo text) returns int language sql as
  $$ select count(*)::int from pgmq.q_email q where q.message ->> 'tipo' = 'alerta' and q.message ->> 'codigo' like codigo $$;
create temp table carta (n serial, tipo text, para int, dados jsonb);
create function pg_temp.correio() returns text language plpgsql as $$
declare q record; d jsonb; de_onde int := coalesce((select max(n) from carta), 0);
begin
  for q in select msg_id, message from pgmq.q_email order by msg_id loop
    if q.message ->> 'tipo' in ('conteudo_escondido', 'decisao_conteudo', 'decisao_denuncia', 'ma_fe') then
      d := privado.dados_do_email_da_decisao(q.message ->> 'tipo', coalesce(q.message ->> 'escondido_id', q.message ->> 'ocorrencia_id')::uuid);
      if d ? 'aguardar' then continue; end if;
      if d is not null then
        insert into carta (tipo, para, dados) values (d ->> 'modelo', (regexp_match(d ->> 'para', '^c996-(\d+)@frila.test$'))[1]::int, d);
        perform privado.registrar_email_da_decisao(q.message ->> 'tipo', coalesce(q.message ->> 'escondido_id', q.message ->> 'ocorrencia_id')::uuid);
      end if;
    end if;
    perform pgmq.delete('email', q.msg_id);
  end loop;
  return coalesce((select string_agg(tipo || '>' || para, ' ' order by tipo, para) from carta where n > de_onde), 'nada');
end $$;
create function pg_temp.email(k text) returns jsonb language sql as $$ select privado.dados_do_email(pg_temp.oc(k)) $$;
create function pg_temp.regra(oc uuid, r text) returns text language sql as
  $$ select pg_temp.tenta(format('select to_jsonb(privado.operacao_gravar_regra(%L, %L, %L))', oc, r, pg_temp.id(8))) $$;
create function pg_temp.arquivo(n int) returns text language sql as $$ select privado.meus_dados(pg_temp.id(n)) ->> 'decisoes' $$;
-- A foto que duas denúncias comuns ocultaram com a chave desligada, e que a reanálise depois recusou.
create function pg_temp.caminho_antigo(k text, n int) returns text language plpgsql as $$
begin
  perform pg_temp.f(k, 12, n), pg_temp.f(k || '_b', 13, n);
  if pg_temp.foto(500 + n) <> 'ocultada' then return 'não ocultou'; end if;
  update privado.midia set estado = 'recusada' where id = pg_temp.id(500 + n);
  delete from pgmq.q_moderacao_midia;
  return pg_temp.foto(500 + n) || ' ' || coalesce((pg_temp.det(k)).escondido_id::text, 'sem registro');
end $$;

-- ── A. A regra na foto retirada com a chave desligada ─────────────────────────
select is(pg_temp.caminho_antigo('antiga', 31), 'recusada sem registro', 'A1 partida: duas denúncias e a reanálise, sem decisão de denúncia urgente');
select is(pg_temp.arquivo(31), '[]', 'A2 sem classificação, a retirada fica fora do arquivo: nem a seção 8');
select ok(privado.retiradas_sem_classificar() >= 1, 'A2b e conta como esperando classificação');
select is(pg_temp.regra(pg_temp.oc('antiga'), 'crianca'), 'falta_liberar_o_caso regra', 'A3 ninguém olhou: recusa');
select ok(pg_temp.separar('antiga', false) like '%"mudou": false%', 'A4 liberar sem ter separado não muda nada');
select is(pg_temp.regra(pg_temp.oc('antiga'), 'crianca'), 'falta_liberar_o_caso regra', 'A5 nem vale como ter olhado');
select ok(pg_temp.separar('antiga', true) like '%"separada": true%', 'A6 separa');
select is(pg_temp.regra(pg_temp.oc('antiga'), 'crianca'), 'falta_liberar_o_caso regra', 'A7 separado: recusa');
select is(pg_temp.arquivo(31), '[]', 'A8 e, enquanto está separado, o arquivo não traz a retirada');
create function pg_temp.liberar(k text, r text) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_liberar_com_regra(%L, %L, %L, %L)', pg_temp.oc(k), 'Olhada por uma pessoa, caso sintético', pg_temp.id(8), r)) $$;
select is(pg_temp.separar('antiga', false), 'falta_a_regra regra', 'A9 a foto já saiu: liberar sem dizer a regra é recusado');
select is(array[privado.denuncia_separada(pg_temp.oc('antiga'))::text, pg_temp.arquivo(31)], array['true', '[]'], 'A9b o caso segue separado, e nada vai ao arquivo');
select is(array[pg_temp.liberar('antiga', 'inventada'), pg_temp.liberar('antiga', ''), privado.denuncia_separada(pg_temp.oc('antiga'))::text],
          array['campo_invalido regra', 'campo_obrigatorio regra', 'true'], 'A9c regra recusada desfaz a liberação junto');
select ok(pg_temp.liberar('antiga', 'crianca') like '%"mudou": true%', 'A9d uma pessoa olhou, liberou e disse a regra, na mesma transação');
select is((select count(*)::int from public.ocorrencia o where o.autor_id = pg_temp.id(8) and o.motivo like 'Caso visto%' || pg_temp.oc('antiga') || '%'), 1, 'A10 e ficou registrado quem foi');
select is(array[pg_temp.foto(531), pg_temp.correio()], array['recusada', 'nada'], 'A11 a foto não volta ao ar, e ninguém recebe e-mail');
select is((select regra from privado.classificacao_da_retirada where referencia = pg_temp.id(531)), 'crianca', 'A12 a classificação ficou na retirada da foto');
select is(pg_temp.arquivo(31), '["Conteúdo retirado em 11/01/2027, porque as Regras da Comunidade proíbem publicar qualquer conteúdo envolvendo crianças e adolescentes. Você pode contestar."]', 'A13 e o arquivo diz a frase do J38, sem a seção 8');
select pg_temp.separar('antiga', true);
select is(array[pg_temp.regra(pg_temp.oc('antiga'), 'crianca'), pg_temp.arquivo(31)], array['falta_liberar_o_caso regra', '[]'], 'A14 separado de novo, volta a recusar e sai do arquivo');
select is(pg_temp.caminho_antigo('outra', 32), 'recusada sem registro', 'A15 partida: outra foto');
select is(array[pg_temp.regra(pg_temp.oc('outra'), 'ofensa'), pg_temp.regra(pg_temp.oc('outra'), 'inventada')], array['true', 'campo_invalido regra'], 'A16 as outras regras seguem sem essa exigência, e a desconhecida é recusada');

-- ── B. Vaga e texto, sem denúncia ─────────────────────────────────────────────
insert into g select 'texto', privado.operacao_moderar_texto(pg_temp.id(31), 'ocultar', 'Teste sintético', pg_temp.id(8));
insert into g select 'vaga', privado.operacao_moderar_conteudo(pg_temp.id(31), 'ocultar', 'Teste sintético', pg_temp.id(8));
select is(pg_temp.arquivo(1), '[]', 'B1 antes da classificação, as duas retiradas ficam fora do arquivo');
delete from privado.alerta_emitido where codigo = 'retirada_sem_classificar';
delete from pgmq.q_email;
select privado.verificar_saude();
select is((select (message ->> 'valor')::int from pgmq.q_email where message ->> 'codigo' = 'retirada_sem_classificar'), privado.retiradas_sem_classificar(), 'B1b o vigia chama a equipe, com a contagem');
select privado.verificar_saude();
select is(pg_temp.avisos('retirada_sem_classificar'), 1, 'B1c uma vez por dia');
delete from pgmq.q_email;

select is(array(select pg_temp.regra(pg_temp.oc(k), 'crianca') from unnest(array['texto', 'vaga']) k), array['campo_invalido regra', 'campo_invalido regra'], 'B2 sem denúncia, a regra é recusada');
select throws_like(format('select privado.operacao_gravar_regra(%L, %L, %L)', pg_temp.oc('texto'), 'crianca', pg_temp.id(8)), '%tirar-do-arquivo <ocorrencia> <operador>%', 'B3 e a mensagem diz o que fazer');
-- A foto de outra pessoa, retirada com a chave desligada, classificada como `termos`: a seção 8, por escolha.
select pg_temp.regra(pg_temp.oc('vaga'), 'termos');
select is(jsonb_array_length(pg_temp.arquivo(1)::jsonb), 1, 'B4 classificada, só ela entra');
select ok(pg_temp.arquivo(1) like '%com base na seção 8 dos Termos de Uso%', 'B4b com a frase da seção 8');
select privado.operacao_tirar_do_arquivo(pg_temp.oc('texto'), pg_temp.id(8));
select privado.operacao_tirar_do_arquivo(pg_temp.oc('vaga'), pg_temp.id(8));
select is(pg_temp.arquivo(1), '[]', 'B5 e, tiradas as duas, nem a seção 8 nem frase nenhuma delas');
select ok(privado.meus_dados(pg_temp.id(1))::text not like all (array['%seção 8%', '%Conteúdo retirado%', '%crianças e adolescentes%']), 'B6 em nenhuma parte do arquivo');
-- ── H. A classificação mora na retirada ───────────────────────────────────────
create function pg_temp.classe(m int) returns text language sql as
  $$ select coalesce((select regra || case when fora then ' fora' else '' end from privado.classificacao_da_retirada where referencia = pg_temp.id(m)), '-') $$;
create function pg_temp.muda(m int, novo text) returns void language sql as
  $$ update privado.midia set estado = novo, atualizado_em = privado.agora() where id = pg_temp.id(m) $$;
create function pg_temp.foto_op(m int, r text) returns text language sql as
  $$ select pg_temp.tenta(format('select to_jsonb(privado.operacao_classificar_foto(%L, %L, %L))', pg_temp.id(m), r, pg_temp.id(8))) $$;
create function pg_temp.encerrar_as_duas(k text) returns void language sql as $$ select pg_temp.encerrar(k), pg_temp.encerrar(k || '_b') $$;

-- H(a): duas denúncias da mesma foto. Com uma separada, nada se classifica por nenhuma delas.
select pg_temp.caminho_antigo('duas', 33);
select pg_temp.separar('duas', true);
select is(pg_temp.regra(pg_temp.oc('duas_b'), 'termos'), 'falta_liberar_o_caso regra', 'H1 cena (a): a outra denúncia da mesma foto não classifica');
select is(array[pg_temp.separar('duas', false), pg_temp.regra(pg_temp.oc('duas'), 'termos'), pg_temp.foto_op(533, 'termos')],
          array['falta_a_regra regra', 'falta_liberar_o_caso regra', 'falta_liberar_o_caso regra'], 'H2 nem a separada, nem pela foto, nem se libera sem escolha');
select is(array[pg_temp.classe(533), pg_temp.arquivo(33)], array['pendente', '[]'], 'H3 e segue fora do arquivo');
select is(pg_temp.liberar('duas', 'sem-retirada'), 'ha_retirada regra', 'H4 com a foto retirada, sem-retirada é recusado');
select is(privado.denuncia_separada(pg_temp.oc('duas')), true, 'H4b e a recusa desfaz a liberação');
select ok(pg_temp.liberar('duas', 'ofensa') like '%"mudou": true%', 'H5 liberado com a classificação');
select is(pg_temp.classe(533), 'ofensa', 'H6 ela fica na retirada');
-- A liberação real de outra denúncia da mesma foto troca a classificação, e a anterior fica registrada.
select pg_temp.separar('duas_b', true);
select pg_temp.liberar('duas_b', 'violencia');
select is(array[pg_temp.classe(533), (select count(*)::text from public.ocorrencia where autor_id = pg_temp.id(8)
                                        and motivo like 'Classificação substituída na liberação, de ofensa para violencia, conteúdo ' || pg_temp.id(533) || ':%')],
          array['violencia', '1'], 'H7 a liberação seguinte troca e registra');

-- H(b) e H(c): duas denúncias encerradas, a foto volta e é recusada de novo dias depois.
select pg_temp.caminho_antigo('cen_b', 34), pg_temp.caminho_antigo('cen_c', 35);
select pg_temp.agora('2027-01-12 12:00:00');
select pg_temp.muda(534, 'aprovada'), pg_temp.muda(535, 'aprovada');
select pg_temp.agora('2027-02-10 12:00:00');
select pg_temp.muda(534, 'ocultada'), pg_temp.muda(535, 'ocultada');
select pg_temp.muda(534, 'recusada'), pg_temp.muda(535, 'recusada');
select pg_temp.separar('cen_b', true);
select pg_temp.liberar('cen_b', 'crianca');
select pg_temp.encerrar_as_duas('cen_b'), pg_temp.encerrar_as_duas('cen_c');
select is(array[pg_temp.classe(534), pg_temp.classe(535)], array['crianca', 'pendente'], 'H8 partida: uma classificada crianca e a outra sem classificação');
create temp table antes_da_limpeza as select n, pg_temp.arquivo(n)::jsonb as j from unnest(array[34, 35]) n;
select pg_temp.agora('2032-01-15 12:00:00');
select privado.apagar_ocorrencias_vencidas(5000), privado.apagar_decisoes_da_foto_vencidas(5000);
select is(array[(select count(*) from public.ocorrencia where id in (pg_temp.oc('cen_b'), pg_temp.oc('cen_b_b'), pg_temp.oc('cen_c'), pg_temp.oc('cen_c_b')))::int,
                (select count(*) from privado.decisao_da_foto where midia_id in (pg_temp.id(534), pg_temp.id(535)))::int], array[0, 2],
  'H9 partida: as duas limpezas levaram as denúncias e a primeira retirada');
select is((select x from jsonb_array_elements_text(pg_temp.arquivo(34)::jsonb) x where x like '%em 10/02/2027%'),
          (select replace(x, ' Você pode contestar.', '') from antes_da_limpeza a, jsonb_array_elements_text(a.j) x where a.n = 34 and x like '%em 10/02/2027%'),
          'H10 cena (b): a frase da crianca não muda (só o prazo de contestar passou)');
select ok(pg_temp.arquivo(34) like '%crianças e adolescentes%' and pg_temp.arquivo(34) not like '%seção 8%', 'H10b e nunca vira seção 8');
select is(array[pg_temp.arquivo(35), pg_temp.classe(535)], array['[]', 'pendente'], 'H11 cena (c): sem classificação continua fora');
select ok(privado.retiradas_sem_classificar() >= 1 and privado.ha_retirada('foto_perfil', pg_temp.id(535)), 'H11b e contada');
select pg_temp.agora('2027-02-12 12:00:00');

-- ── I. O que é retirada, o que se escolhe e o que já existia ──────────────────
-- A recusa da conferência no envio não é retirada: nunca esteve no ar.
create temp table contagem as select privado.retiradas_sem_classificar() as n;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(636), pg_temp.id(36), 'profissional', 'foto_perfil', 'perfil/996-636.jpg', 'image/jpeg', 1000, 'em_analise');
select pg_temp.muda(636, 'recusada');
select is(array[pg_temp.classe(636), (privado.retiradas_sem_classificar() - (select n from contagem))::text], array['-', '0'], 'I1 recusada no envio: nem pendente, nem no alerta');
select is(array[pg_temp.foto_op(636, 'crianca'), pg_temp.foto_op(636, 'termos')], array['sem_retirada midia_id', 'sem_retirada midia_id'], 'I2 e não se classifica');

-- A foto retirada sem denúncia: pendente, sem seção 8 automática; crianca não entra, e a saída é fora.
select pg_temp.muda(537, 'ocultada');
select pg_temp.muda(537, 'recusada');
select is(array[pg_temp.classe(537), pg_temp.arquivo(37)], array['pendente', '[]'], 'I3 retirada sem denúncia: pendente e fora do arquivo');
select is(pg_temp.foto_op(537, 'crianca'), 'campo_invalido regra', 'I4 crianca é recusada sem denúncia liberada');
select is(array[pg_temp.foto_op(537, 'fora'), pg_temp.classe(537)], array['true', 'pendente fora'], 'I5 a saída é fora');
select pg_temp.muda(537, 'aprovada'), pg_temp.muda(537, 'ocultada');
select pg_temp.muda(537, 'recusada');
select is(array[pg_temp.classe(537), pg_temp.arquivo(37), (privado.retiradas_sem_classificar() - (select n from contagem))::text],
          array['pendente fora', '[]', '0'], 'I6 a retirada seguinte não reaparece nem conta');

-- A retirada nova volta a pendente; crianca fica.
select pg_temp.muda(538, 'ocultada');
select pg_temp.muda(538, 'recusada');
select pg_temp.foto_op(538, 'termos');
select pg_temp.muda(538, 'aprovada'), pg_temp.muda(538, 'ocultada');
select pg_temp.muda(538, 'recusada');
select is(array[pg_temp.classe(538), pg_temp.arquivo(38)], array['pendente', '[]'], 'I7 retirada de novo depois de voltar: pendente');
select pg_temp.muda(534, 'aprovada'), pg_temp.muda(534, 'ocultada');
select pg_temp.muda(534, 'recusada');
select is(pg_temp.classe(534), 'crianca', 'I8 crianca não volta a pendente');

-- crianca só sai por correção, com motivo e registro.
select is(pg_temp.foto_op(534, 'ofensa'), 'so_por_correcao regra', 'I9 classificar por cima é recusado');
select throws_like(format('select privado.operacao_corrigir_classificacao(%L, %L, %L, %L)', pg_temp.id(534), 'ofensa', 'curto', pg_temp.id(8)), '%justificativa_insuficiente%', 'I10 sem motivo não corrige');
select ok(privado.operacao_corrigir_classificacao(pg_temp.id(534), 'ofensa', 'Engano na leitura, caso sintético', pg_temp.id(8)), 'I11 a correção troca');
select is(array[pg_temp.classe(534), (select count(*)::text from public.ocorrencia where autor_id = pg_temp.id(8)
                                        and motivo like 'Classificação corrigida de crianca para ofensa%' || pg_temp.id(534) || '%')], array['ofensa', '1'], 'I12 e deixa registro');

-- Sem nada retirado: a escolha é sem-retirada, e uma regra seria falsa. Retirado depois, nasce pendente.
select is(pg_temp.f('solta', 12, 39), '- aprovada', 'I13 partida: uma denúncia, e a foto segue no ar');
select pg_temp.separar('solta', true);
select is(array[pg_temp.liberar('solta', 'termos'), privado.denuncia_separada(pg_temp.oc('solta'))::text], array['sem_retirada regra', 'true'], 'I14 não há o que classificar');
select ok(pg_temp.liberar('solta', 'sem-retirada') like '%"separada": false%', 'I15 libera com sem-retirada');
select is(pg_temp.classe(539), '-', 'I16 sem gravar classificação');
select pg_temp.muda(539, 'ocultada');
select pg_temp.muda(539, 'recusada');
select is(pg_temp.classe(539), 'pendente', 'I17 retirada depois, nasce pendente');

-- O caso separado que sai do banco deixa o conteúdo fora do arquivo, também para a retirada que vier depois.
select pg_temp.caminho_antigo('some', 40);
select pg_temp.foto_op(540, 'termos');
select pg_temp.separar('some', true);
select set_config('privado.retencao', 'on', true);
delete from public.ocorrencia where id in (pg_temp.oc('some'), pg_temp.oc('some_b'));
select pg_temp.muda(540, 'aprovada'), pg_temp.muda(540, 'ocultada');
select pg_temp.muda(540, 'recusada');
select is(array[pg_temp.arquivo(40), (pg_temp.classe(540) like '% fora')::text], array['[]', 'true'], 'I18 separada e apagada: não reaparece');

-- O que já existia quando a migração entrou: linhas criadas sem os gatilhos.
alter table privado.decisao_da_foto disable trigger decisao_da_foto_classificacao;
alter table public.ocorrencia disable trigger ocorrencia_retirada_pendente;
insert into privado.decisao_da_foto (midia_id, situacao, em) select pg_temp.id(n), 'retirado', '2027-01-11' from unnest(array[554, 555, 556]) n;
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo) select pg_temp.id(900 + n), 'denuncia', pg_temp.id(12), pg_temp.id(n - 500), pg_temp.id(n), 'outro' from unnest(array[554, 555]) n;
insert into privado.regra_da_decisao (ocorrencia_id, regra, gravada_por) values (pg_temp.id(1454), 'contato', pg_temp.id(8)), (pg_temp.id(1455), 'golpe', pg_temp.id(8));
delete from public.ocorrencia where id = pg_temp.id(1455);
select set_config('privado.retencao', 'off', true);
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, estabelecimento_id, motivo, resultado, criada_em, resolvido_em)
values (pg_temp.id(1457), 'suporte', pg_temp.id(8), pg_temp.id(2), pg_temp.id(22), 'Moderação Diretriz 1.2: sintético', 'Vaga ocultada em até 24h pela Equipe Frila, caso sintético', privado.agora(), privado.agora());
alter table privado.decisao_da_foto enable trigger decisao_da_foto_classificacao;
alter table public.ocorrencia enable trigger ocorrencia_retirada_pendente;
select is(array[pg_temp.classe(554), pg_temp.classe(555), pg_temp.classe(556)], array['-', '-', '-'], 'I19 partida: retiradas sem registro de classificação');
select privado.classificar_o_que_ja_existe();
select is(array[pg_temp.classe(554), pg_temp.classe(555), pg_temp.classe(556), (select regra from privado.regra_da_decisao where ocorrencia_id = pg_temp.id(1457))],
          array['contato', 'pendente', 'pendente', 'pendente'], 'I20 a que tinha fica com ela; a da denúncia apagada e as outras, pendentes');
select privado.classificar_o_que_ja_existe();
select is(array[pg_temp.classe(554), pg_temp.classe(555)], array['contato', 'pendente'], 'I21 repetir não muda nada');

-- ── C. Má-fé desfeita: o que mudou ────────────────────────────────────────────
update privado.denuncia_urgente_condicao set cumprida_em = privado.agora();
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select is(array(select pg_temp.f('c' || n, 2, n) || ' ' || left(pg_temp.decidir('c' || n, 'manter'), 6) from generate_series(41, 45) n), array_fill('escondeu ocultada manter'::text, array[5]), 'C1 partida: cinco denúncias não confirmadas');
delete from pgmq.q_email;
select pg_temp.ma_fe('c41');
select is(pg_temp.correio(), 'ma_fe>2', 'C2 a primeira');
select ok(pg_temp.ma_fe('c41', false) like '%"modelo": "ma_fe_desfeita"%', 'C3 desfeita sem nunca ter perdido o efeito: a prévia não fala dele');
select is(pg_temp.correio(), 'ma_fe_desfeita>2', 'C4 nem o e-mail');
select is((select row(ma_fe_desfeita, ma_fe_desfeita_ate)::text from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc('c41')), '(nenhum,)', 'C5 e fica gravado que nada mudou');

select pg_temp.agora('2027-01-20 12:00:00');
select pg_temp.ma_fe('c41');
select is((select row(ma_fe_desfeita, ma_fe_desfeita_ate)::text from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc('c41')), '(,)', 'C6 reconhecida de novo, o que se gravou ao desfazer sai');
select pg_temp.agora('2027-02-01 12:00:00');
select pg_temp.ma_fe('c42');
select pg_temp.correio();
select ok(pg_temp.ma_fe('c42', false) like '%"efeito": "voltou"%', 'C7 eram duas e ficou uma: a prévia já diz que voltou');
-- Outra decisão antes de o e-mail sair não muda o que esta fez.
select pg_temp.ma_fe('c43');
select ok(privado.sem_automatico_ate(pg_temp.id(2)) is not null, 'C8 partida: outra decisão tirou o efeito de novo');
select is(pg_temp.correio(), 'ma_fe_desfeita>2 ma_fe_sem_automatico>2', 'C9 o e-mail da desfeita diz o que ela fez, e o da outra, o que a outra fez');
select is((select dados ->> 'efeito' from carta where tipo = 'ma_fe_desfeita' order by n desc limit 1), 'voltou', 'C9b com o efeito que a decisão dela teve');

-- Três: a data conta das duas mais novas.
select pg_temp.agora('2027-02-10 12:00:00');
select pg_temp.ma_fe('c44');
select pg_temp.correio();
select is((select row(dados ->> 'vezes', (dados ->> 'ate')::timestamptz)::text from carta order by n desc limit 1), row('3', timestamptz '2027-05-02 12:00+00')::text, 'C10 a terceira: três vezes, até 90 dias depois da mais antiga das duas mais novas');
select ok(pg_temp.ma_fe('c43', false) like '%"efeito": "continua"%', 'C11 desfeita uma das três: continua sem o efeito');
select pg_temp.agora('2027-02-11 12:00:00');
select is(pg_temp.correio(), 'ma_fe_desfeita>2', 'C12 e o e-mail diz isso');
select is((select dados ->> 'efeito' from carta order by n desc limit 1), 'continua', 'C12b e continua');
select is((select (dados ->> 'ate')::timestamptz from carta order by n desc limit 1), timestamptz '2027-04-20 12:00+00', 'C13 com a data recalculada: 90 dias depois da de 20/01, que agora é a mais antiga das duas');
select is(pg_temp.f('c_ainda', 2, 46), 'ma_fe aprovada', 'C14 e a foto que ela denuncia fica mesmo no ar');
select pg_temp.ma_fe('c45');
select pg_temp.correio();
select is((select dados ->> 'vezes' from carta order by n desc limit 1), '3', 'C15 a desfeita não conta: a seguinte é a terceira, e não a quarta');
-- Com a chave desligada, nenhuma foto sai do ar sozinha: não há o que dizer que volta.
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
select is(position('"efeito"' in pg_temp.ma_fe('c45', false)), 0, 'C16 com a chave desligada, só diz que a decisão mudou');
select is(pg_temp.correio(), 'ma_fe_desfeita>2', 'C17 e o e-mail também');
select ok(pg_temp.arquivo(2) like '%má-fé%' and pg_temp.arquivo(2) not like '%Até %', 'C18 com a chave desligada, o arquivo também não diz "Até"');
select privado.mudar_denuncia_urgente(true, 'Teste sintético');

-- ── D. A ordem das frases no arquivo ──────────────────────────────────────────
select is(array(select left(x, 17) from jsonb_array_elements_text(pg_temp.arquivo(2)::jsonb) with ordinality e (x, n) order by n), array['Em 20/01/2027, a ', 'Em 10/02/2027, a ', 'Até 20/04/2027, a'], 'D1 "Até" vem depois da frase que a causou');
select pg_temp.f('d1', 11, 47), left(pg_temp.decidir('d1', 'manter'), 6), pg_temp.f('d2', 11, 48), left(pg_temp.decidir('d2', 'manter'), 6);
select pg_temp.ma_fe('d1'), pg_temp.ma_fe('d2');
select is(array(select left(x, 17) from jsonb_array_elements_text(pg_temp.arquivo(11)::jsonb) with ordinality e (x, n) order by n), array['Em 11/02/2027, a ', 'Em 11/02/2027, a ', 'Até 12/05/2027, a'], 'D2 também quando tudo é do mesmo dia e da mesma hora');
-- Uma retirada depois da má-fé vem depois de "Até": ela é de outro assunto e mais nova.
select pg_temp.agora('2027-02-15 12:00:00');
select pg_temp.f('d3', 12, 11), left(pg_temp.decidir('d3', 'retirar'), 7);
select is(array(select left(x, 17) from jsonb_array_elements_text(pg_temp.arquivo(11)::jsonb) with ordinality e (x, n) order by n), array['Em 11/02/2027, a ', 'Em 11/02/2027, a ', 'Até 12/05/2027, a', 'Conteúdo retirado'], 'D3 e fica junto dela, com outra decisão depois');

-- ── E. A denúncia que levou a anular a falta ──────────────────────────────────
update public.posicao set estado = 'cancelada', falta = true where id = pg_temp.id(311);
select pg_temp.denunciar('falta', 11, pg_temp.casa(jsonb_build_object('motivo', 'assedio', 'turno_id', pg_temp.id(411))));
select ok(privado.anular_falta(pg_temp.id(311), 'A casa cancelou, caso sintético', pg_temp.id(8), pg_temp.oc('falta')) @> '{"falta_anulada": true}', 'E1 partida: a equipe anula a falta');
select ok((select resolvido_em is not null from public.ocorrencia where id = pg_temp.oc('falta')), 'E2 partida: e isso encerra a denúncia');
select is(pg_temp.ma_fe('falta'), 'denuncia_confirmada -', 'E3 ela se confirmou: não vira má-fé');

-- ── J. Nada troca o que está gravado ──────────────────────────────────────────
select pg_temp.agora('2027-02-16 12:00:00');
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
select pg_temp.caminho_antigo('fixa', 49), pg_temp.caminho_antigo('trocada', 50), pg_temp.caminho_antigo('contestada', 57);
select pg_temp.separar(k, true), pg_temp.liberar(k, 'crianca') from unnest(array['fixa', 'trocada', 'contestada']) k;
create function pg_temp.como_esta(m int, conta int) returns text[] language sql as $$ select array[pg_temp.classe(m), pg_temp.arquivo(conta)] $$;
create temp table antes as select pg_temp.como_esta(549, 49) as j;
create function pg_temp.igual_a_antes() returns boolean language sql as $$ select pg_temp.como_esta(549, 49) = j from antes $$;
select ok((select j[1] = 'crianca' and j[2] like '%crianças e adolescentes%' from antes), 'J1 partida: classificada crianca e no arquivo');

select is(array[pg_temp.liberar('fixa', 'termos'), pg_temp.igual_a_antes()::text], array['caso_nao_separado ocorrencia_id', 'true'], 'J2 repetir liberar com outra regra não muda nada');
select is(array[pg_temp.liberar('fixa_b', 'termos'), pg_temp.igual_a_antes()::text], array['caso_nao_separado ocorrencia_id', 'true'], 'J3 nem liberar a outra denúncia da foto');
select pg_temp.encerrar_as_duas('fixa');
select is(array[pg_temp.liberar('fixa_b', 'ofensa'), pg_temp.liberar('fixa', 'sem-retirada'), pg_temp.igual_a_antes()::text],
          array['caso_nao_separado ocorrencia_id', 'caso_nao_separado ocorrencia_id', 'true'], 'J4 nem com as denúncias encerradas');
select pg_temp.separar('fixa', true);
select is(array[pg_temp.liberar('fixa', 'termos'), privado.denuncia_separada(pg_temp.oc('fixa'))::text, pg_temp.classe(549)],
          array['so_por_correcao regra', 'true', 'crianca'], 'J5 separada de novo, liberar com termos é recusado e nada muda');
select ok(pg_temp.liberar('fixa', 'crianca') like '%"separada": false%', 'J6 com a mesma, libera');
select ok(pg_temp.igual_a_antes(), 'J6b e o arquivo volta a ser o de antes');
select is(array[pg_temp.regra(pg_temp.oc('fixa'), 'termos'), pg_temp.regra(pg_temp.oc('fixa_b'), 'ofensa'), pg_temp.foto_op(549, 'termos'), pg_temp.foto_op(549, 'violencia'),
                pg_temp.igual_a_antes()::text],
          array['so_por_correcao regra', 'so_por_correcao regra', 'so_por_correcao regra', 'so_por_correcao regra', 'true'], 'J7 nem regra, nem classificar-foto');
select throws_like(format('update privado.classificacao_da_retirada set regra = %L where referencia = %L', 'termos', pg_temp.id(549)), '%so_por_correcao%', 'J8 nem escrevendo na tabela');
-- Na junção, o tipo do conteúdo conta: uma classificação de outro tipo com o mesmo identificador não entra.
insert into privado.classificacao_da_retirada (conteudo, referencia, regra) values ('texto_perfil', pg_temp.id(549), 'golpe');
select ok(pg_temp.arquivo(49) = (select j[2] from antes), 'J9 outro tipo, mesmo identificador: o arquivo não muda');
delete from privado.classificacao_da_retirada where conteudo = 'texto_perfil' and referencia = pg_temp.id(549);

-- A decisão da denúncia sobre a mesma foto, de volta ao ar, também não troca.
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select pg_temp.muda(549, 'aprovada');
select is(pg_temp.f('nova', 14, 49), 'escondeu ocultada', 'J10 partida: a foto volta e é denunciada de novo');
select is(pg_temp.decidir('nova', 'retirar'), 'retirar true false', 'J11 a equipe a retira, escolhendo ofensa');
select ok(pg_temp.classe(549) = 'crianca' and pg_temp.arquivo(49) not like '%ofender%' and pg_temp.arquivo(49) not like '%seção 8%', 'J12 a classificação continua crianca, e o arquivo não diz outra');
select privado.operacao_tirar_do_arquivo(pg_temp.oc('fixa'), pg_temp.id(8));
select ok(pg_temp.classe(549) = 'crianca fora' and pg_temp.arquivo(49) not like '%Conteúdo retirado%', 'J13 tirar-do-arquivo some com a frase, sem trocar a classificação');

-- Foto trocada por outra: a antiga continua como estava.
create temp table antes_troca as select pg_temp.como_esta(550, 50) as j;
select pg_temp.muda(550, 'removida');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(650), pg_temp.id(50), 'profissional', 'foto_perfil', 'perfil/996-650.jpg', 'image/jpeg', 1000, 'aprovada');
select ok(pg_temp.como_esta(550, 50) = (select j from antes_troca), 'J14 trocada por outra, classificação e arquivo iguais');
select pg_temp.muda(650, 'ocultada');
select pg_temp.muda(650, 'recusada');
select ok(pg_temp.classe(650) = 'pendente' and pg_temp.como_esta(550, 50) = (select j from antes_troca), 'J15 a retirada da nova nasce pendente, à parte');
-- Conta excluída: nada troca.
create temp table antes_exclusao as select pg_temp.como_esta(550, 50) as j;
select privado.excluir_conta(pg_temp.id(50));
select set_config('privado.retencao', 'off', true);
select ok(pg_temp.como_esta(550, 50) = (select j from antes_exclusao), 'J16 excluída a conta, classificação e arquivo iguais');

-- Contestação aceita: o conteúdo volta, e a classificação da retirada fica.
create temp table antes_contestacao as select pg_temp.como_esta(557, 57) as j;
select pg_temp.muda(557, 'aprovada');
select ok(pg_temp.classe(557) = 'crianca' and pg_temp.arquivo(57) like '%voltou a aparecer%'
          and (select bool_and(pg_temp.arquivo(57) like '%' || replace(x, ' Você pode contestar.', '') || '%') from antes_contestacao a, jsonb_array_elements_text(a.j[2]::jsonb) x),
          'J17 a foto de volta: a frase da retirada continua, mais a da volta');
select privado.operacao_moderar_conteudo(pg_temp.id(31), 'reexibir', 'Teste sintético', pg_temp.id(8));
insert into g select 'vaga_c', privado.operacao_moderar_conteudo(pg_temp.id(31), 'ocultar', 'Teste sintético', pg_temp.id(8));
select pg_temp.regra(pg_temp.oc('vaga_c'), 'termos');
select privado.operacao_moderar_conteudo(pg_temp.id(31), 'reexibir', 'Contestação aceita, teste sintético', pg_temp.id(8));
select is(array[pg_temp.regra(pg_temp.oc('vaga_c'), 'contato'), (select regra from privado.regra_da_decisao where ocorrencia_id = pg_temp.oc('vaga_c'))],
          array['so_por_correcao regra', 'termos'], 'J18 a vaga de volta: a classificação não troca');
select ok(privado.operacao_corrigir_classificacao(pg_temp.oc('vaga_c'), 'contato', 'Engano na leitura, caso sintético', pg_temp.id(8)), 'J19 a da vaga também se corrige, com motivo');
select is((select regra from privado.regra_da_decisao where ocorrencia_id = pg_temp.oc('vaga_c')), 'contato', 'J20 e a correção vale');

-- ── K. A liberação real vale sobre o que estava gravado, menos crianca ─────────
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
select pg_temp.agora('2027-02-17 12:00:00');
-- `termos` gravado pela denúncia B; a A separada; a liberação de A com outra classificação troca numa transação só.
select pg_temp.caminho_antigo(k, n) from (values ('k_termos', 51), ('k_ofensa', 52)) x (k, n);
select pg_temp.regra(pg_temp.oc('k_termos_b'), 'termos'), pg_temp.regra(pg_temp.oc('k_ofensa_b'), 'ofensa');
select ok(pg_temp.arquivo(51) like '%seção 8%' and pg_temp.arquivo(52) like '%ofender%', 'K1 partida: as duas no arquivo');
select pg_temp.separar('k_termos', true), pg_temp.separar('k_ofensa', true);
select is(array[pg_temp.arquivo(51), pg_temp.arquivo(52)], array['[]', '[]'], 'K2 separadas, fora do arquivo');
select pg_temp.liberar('k_termos', 'crianca'), pg_temp.liberar('k_ofensa', 'crianca');
select ok(pg_temp.arquivo(51) like '%crianças e adolescentes%' and pg_temp.arquivo(51) not like '%seção 8%', 'K3 liberada como crianca: nunca a seção 8');
select ok(pg_temp.arquivo(52) like '%crianças e adolescentes%' and pg_temp.arquivo(52) not like '%ofender%', 'K4 e o mesmo sobre outra regra');
select is((select count(*)::int from public.ocorrencia where autor_id = pg_temp.id(8) and motivo like 'Classificação substituída na liberação, de % para crianca%'
             and (motivo like '%' || pg_temp.id(551) || '%' or motivo like '%' || pg_temp.id(552) || '%')), 2, 'K5 com a anterior registrada');
-- `crianca` gravada não sai nem na liberação real; repetir a liberação é recusado.
create temp table antes_k as select pg_temp.como_esta(551, 51) as j;
select is(array[pg_temp.liberar('k_termos', 'termos'), pg_temp.liberar('k_termos_b', 'crianca')], array['caso_nao_separado ocorrencia_id', 'caso_nao_separado ocorrencia_id'],
          'K6 repetir a liberação é recusado');
select pg_temp.separar('k_termos_b', true);
select is(array[pg_temp.liberar('k_termos_b', 'termos'), privado.denuncia_separada(pg_temp.oc('k_termos_b'))::text, pg_temp.classe(551)],
          array['so_por_correcao regra', 'true', 'crianca'], 'K7 crianca gravada: liberar com termos é recusado e nada muda');
select ok(pg_temp.liberar('k_termos_b', 'crianca') like '%"separada": false%', 'K8 com crianca, libera');
select ok(pg_temp.como_esta(551, 51) = (select j from antes_k), 'K8b e tudo fica como antes');
select privado.mudar_denuncia_urgente(true, 'Teste sintético');

-- ── G. O aviso fixo sai igual, haja o que houver ──────────────────────────────
-- A conta 60 não tem nada; a 32 teve uma foto retirada que volta a ficar sem classificação; a 31 está com o caso separado.
-- O preparo desfaz a classificação como a correção faz: sem declarar, a tabela recusa.
select set_config('frila.troca_de_classificacao', 'correcao', true);
update privado.classificacao_da_retirada set regra = 'pendente' where referencia = pg_temp.id(532);
select set_config('frila.troca_de_classificacao', '', true);
select pg_temp.separar('antiga', true);
select is(array[(select regra from privado.classificacao_da_retirada where referencia = pg_temp.id(532)), privado.denuncia_separada(pg_temp.oc('antiga'))::text],
          array['pendente', 'true'], 'G1 partida: uma retirada sem classificação e um caso separado');
select is(privado.meus_dados(pg_temp.id(n)) ->> 'aviso', 'Este arquivo não traz tudo o que o Frila guarda. Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. Para proteger outras pessoas, ele não diz se houve denúncia sobre você, quem denunciou nem se um conteúdo seu ficou escondido durante uma análise. Isso vale para todas as contas. Para pedir mais, escreva para suporte@frilabr.com.', 'G2 o mesmo aviso, letra por letra: ' || o)
  from (values (60, 'conta sem nada'), (32, 'retirada não classificada'), (31, 'caso separado')) x (n, o);

-- ── F. Restrições e permissões ────────────────────────────────────────────────
select throws_ok(sql, '23514', 'new row for relation "denuncia_detalhe" violates check constraint "' || nome || '"', 'F1 ' || nome)
  from (values ('denuncia_detalhe_ma_fe_desfeita', format('insert into privado.denuncia_detalhe (ocorrencia_id, ma_fe_desfeita) values (%L, ''talvez'')', pg_temp.oc('d1'))),
               ('denuncia_detalhe_ma_fe_desfeita_ate', format('insert into privado.denuncia_detalhe (ocorrencia_id, ma_fe_desfeita) values (%L, ''continua'')', pg_temp.oc('d1')))) x (nome, sql);
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'F2 o app não executa as funções novas')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.recusar_regra_sem_denuncia()', 'privado.ha_retirada(text,uuid)', 'privado.retiradas_sem_classificar()', 'privado.operacao_liberar_com_regra(uuid,text,uuid,text)',
                    'privado.operacao_classificar_foto(uuid,text,uuid)', 'privado.operacao_corrigir_classificacao(uuid,text,text,uuid)', 'privado.classificar_o_que_ja_existe()']) f;
select throws_ok(format('insert into privado.classificacao_da_retirada (conteudo, referencia, regra) values (%L, %L, %L)', 'foto_perfil', pg_temp.id(599), 'inventada'), '23514',
  'new row for relation "classificacao_da_retirada" violates check constraint "classificacao_da_retirada_regra"', 'F3 classificacao_da_retirada_regra');
select throws_ok(format('insert into privado.classificacao_da_retirada (conteudo, referencia) values (%L, %L)', 'outro', pg_temp.id(599)), '23514',
  'new row for relation "classificacao_da_retirada" violates check constraint "classificacao_da_retirada_conteudo"', 'F4 classificacao_da_retirada_conteudo');

select * from finish();
rollback;
