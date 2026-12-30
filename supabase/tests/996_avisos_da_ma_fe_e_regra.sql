-- 996_avisos_da_ma_fe_e_regra.sql
--
-- O aviso da má-fé desfeita, a ordem das frases no arquivo dos dados e a regra de crianças e adolescentes fora da decisão (20261224321000).
--   Contas: 1 administra a casa 21; 2 é da casa 22; 8 e 9 são da equipe; 11 a 15 são profissionais; 31 a 60 só têm foto (a de n é 500 + n).
-- `correio` faz o papel da Edge Function. Só dados sintéticos.
begin;
-- A resposta sobre o endereço, que a retirada de texto de vaga exige (20261225376000).
set local frila.problema_no_endereco = 'nao';
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-996';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(145);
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
-- Desde 20261225372500, o "liberar" só solta caso separado que alguém marcou.
create function pg_temp.olhar(oc uuid, r text) returns void language sql as $$
  insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, aviso_decisao, aviso_decidido_em, aviso_decidido_por)
  select c.id, case when r = 'crianca' then 'sem_indicio' else 'nao_menor' end, pg_temp.id(8), privado.agora(), 'Olhada por uma pessoa, caso sintético',
         case when r = 'crianca' then 'nao_comunicar' end, case when r = 'crianca' then privado.agora() end, case when r = 'crianca' then pg_temp.id(8) end
    from privado.casos_do_conteudo(oc) c (id) join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
   where d.separada_em is not null
  on conflict on constraint guarda_menor_pkey do update set marca = excluded.marca, marcado_em = excluded.marcado_em,
    aviso_decisao = excluded.aviso_decisao, aviso_decidido_em = excluded.aviso_decidido_em, aviso_decidido_por = excluded.aviso_decidido_por $$;
create function pg_temp.liberar(k text, r text) returns text language sql as
  $$ select pg_temp.olhar(pg_temp.oc(k), r);
     select pg_temp.tenta(format('select privado.operacao_liberar_com_regra(%L, %L, %L, %L)', pg_temp.oc(k), 'Olhada por uma pessoa, caso sintético', pg_temp.id(8), r)) $$;
select is(pg_temp.separar('antiga', false), 'falta_a_regra regra', 'A9 a foto já saiu: liberar sem dizer a regra é recusado');
select is(array[privado.denuncia_separada(pg_temp.oc('antiga'))::text, pg_temp.arquivo(31)], array['true', '[]'], 'A9b o caso segue separado, e nada vai ao arquivo');
select is(array[pg_temp.liberar('antiga', 'inventada'), pg_temp.liberar('antiga', ''), privado.denuncia_separada(pg_temp.oc('antiga'))::text],
          array['campo_invalido regra', 'campo_obrigatorio regra', 'true'], 'A9c regra recusada desfaz a liberação junto');
select ok(pg_temp.liberar('antiga', 'crianca') like '%"mudou": true%', 'A9d uma pessoa olhou, liberou e disse a regra, na mesma transação');
select is((select count(*)::int from public.ocorrencia o where o.autor_id = pg_temp.id(8) and o.motivo like 'Caso visto%' || pg_temp.oc('antiga') || '%'), 1, 'A10 e ficou registrado quem foi');
select is(array[pg_temp.foto(531), pg_temp.correio()], array['recusada', 'nada'], 'A11 a foto não volta ao ar, e ninguém recebe e-mail');
select is((select classificacao from privado.decisao_da_foto where midia_id = pg_temp.id(531) and situacao = 'retirado'), 'crianca', 'A12 a classificação ficou na linha da retirada');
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
-- ── C. Má-fé desfeita: o que mudou ────────────────────────────────────────────
-- As condições para ligar têm o teste 1031. Aqui interessa o que acontece com a chave ligada.
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select '{}'::text[] $$;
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

-- ── T. Uma classificação por retirada: a tabela T1 a T12 ──────────────────────
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
create function pg_temp.classe(m int) returns text language sql as
  $$ select coalesce((select string_agg(t.classificacao || case when t.fora then ' fora' else '' end, ',' order by t.em, t.classificacao)
                        from privado.retiradas() t where t.conteudo = 'foto_perfil' and t.referencia = pg_temp.id(m)), '-') $$;
create function pg_temp.ret(m int, k int default 1) returns uuid language sql as
  $$ select retirada_id from privado.decisao_da_foto where midia_id = pg_temp.id(m) and situacao = 'retirado' order by id offset k - 1 limit 1 $$;
create function pg_temp.muda(m int, novo text) returns void language sql as
  $$ update privado.midia set estado = novo, atualizado_em = privado.agora() where id = pg_temp.id(m) $$;
-- Retira a foto (que volta antes, se já tinha saído), na data dada.
create function pg_temp.retirar(m int, em text) returns void language plpgsql as $$
begin
  perform pg_temp.agora(em);
  if (select estado from privado.midia where id = pg_temp.id(m)) = 'recusada' then perform pg_temp.muda(m, 'aprovada'); end if;
  perform pg_temp.muda(m, 'ocultada');
  perform pg_temp.muda(m, 'recusada');
end $$;
create function pg_temp.classificar(alvo uuid, r text) returns text language sql as
  $$ select pg_temp.tenta(format('select to_jsonb(privado.operacao_classificar_retirada(%L, %L, %L))', alvo, r, pg_temp.id(8))) $$;
create function pg_temp.linhas(conta int) returns text[] language sql as
  $$ select coalesce(array_agg(replace(x, ' Você pode contestar.', '') order by n), '{}') from jsonb_array_elements_text(pg_temp.arquivo(conta)::jsonb) with ordinality e (x, n) $$;
create function pg_temp.denuncia_de_foto(k text, m int) returns void language plpgsql as $$
declare alvo uuid;
begin
  insert into public.ocorrencia (tipo, autor_id, usuario_id, midia_id, motivo, relato)
  values ('denuncia', pg_temp.id(12), (select dono_usuario_id from privado.midia where id = pg_temp.id(m)), pg_temp.id(m), 'outro', 'Relato sintético') returning id into alvo;
  insert into g values (k, jsonb_build_object('ocorrencia_id', alvo));
end $$;
create function pg_temp.encerrar_as_duas(k text) returns void language sql as $$ select pg_temp.encerrar(k), pg_temp.encerrar(k || '_b') $$;

-- T1: uma retirada, nenhuma denúncia.
select pg_temp.retirar(537, '2027-03-01 12:00:00');
select is(array[pg_temp.classe(537), pg_temp.arquivo(37)], array['pendente', '[]'], 'T1 sem classificação, nada');
select is(pg_temp.classificar(pg_temp.ret(537), 'crianca'), 'campo_invalido regra', 'T1b sem denúncia liberada, crianca é recusada');
select is(pg_temp.classificar(pg_temp.ret(537), 'contato'), 'true', 'T1c classifica');
select ok(pg_temp.arquivo(37) like '%dados de contato%', 'T1d e sai a frase dela');

-- T2: uma retirada, duas denúncias: uma classificação, e a outra denúncia não a troca.
select pg_temp.caminho_antigo('duas', 33);
select is(array[pg_temp.regra(pg_temp.oc('duas'), 'ofensa'), pg_temp.regra(pg_temp.oc('duas_b'), 'violencia'), pg_temp.classe(533)],
          array['true', 'so_por_correcao regra', 'ofensa'], 'T2 a segunda denúncia não troca');
select pg_temp.separar('duas_b', true);
select pg_temp.liberar('duas_b', 'violencia');
select is(array[pg_temp.classe(533), (select count(*)::text from public.ocorrencia where autor_id = pg_temp.id(8)
                  and motivo like 'Classificação substituída na liberação, de ofensa para violencia, retirada ' || pg_temp.ret(533) || ':%')],
          array['violencia', '1'], 'T2b a liberação real troca e registra');

-- T3: duas retiradas, cada uma com a sua.
select pg_temp.retirar(558, '2027-01-11 12:00:00');
select pg_temp.classificar(pg_temp.ret(558), 'violencia');
select pg_temp.agora('2027-02-18 12:00:00');
select pg_temp.muda(558, 'aprovada');
select pg_temp.retirar(558, '2027-02-19 12:00:00');
select is(array[pg_temp.classe(558), array_to_string(pg_temp.linhas(58), '|')],
          array['violencia,pendente', 'Conteúdo retirado em 11/01/2027, porque as Regras da Comunidade proíbem publicar atos de violência.|Conteúdo voltou a aparecer em 18/02/2027.'],
          'T3 a segunda, pendente, esconde só a si mesma (T6: a volta acompanha a anterior)');
select pg_temp.classificar(pg_temp.ret(558, 2), 'termos');
select is(array_to_string(pg_temp.linhas(58), '|'),
          'Conteúdo retirado em 11/01/2027, porque as Regras da Comunidade proíbem publicar atos de violência.|Conteúdo voltou a aparecer em 18/02/2027.|Conteúdo retirado em 19/02/2027, com base na seção 8 dos Termos de Uso (regras de conduta).',
          'T3b classificada a segunda, as duas frases, cada uma a sua');
-- T6: se a retirada anterior não aparece, a volta dela também não.
select pg_temp.retirar(559, '2027-02-20 12:00:00');
select pg_temp.agora('2027-02-21 12:00:00');
select pg_temp.muda(559, 'aprovada');
select is(pg_temp.arquivo(59), '[]', 'T6 volta de retirada pendente não aparece');
select is(array[pg_temp.classificar(pg_temp.ret(559), 'termos'), cardinality(pg_temp.linhas(59))::text], array['true', '2'], 'T6b classificada, aparecem a retirada e a volta');

-- T4: separada antes de haver retirada: fora; liberada com sem-retirada; a de depois nasce pendente.
select pg_temp.agora('2027-03-02 12:00:00');
select is(pg_temp.f('solta', 12, 39), '- aprovada', 'T4 partida: uma denúncia, e a foto no ar');
select pg_temp.separar('solta', true);
select is(array[pg_temp.liberar('solta', 'termos'), privado.denuncia_separada(pg_temp.oc('solta'))::text], array['sem_retirada regra', 'true'], 'T4b não há o que classificar');
select ok(pg_temp.liberar('solta', 'sem-retirada') like '%"separada": false%', 'T4c libera com sem-retirada');
select pg_temp.retirar(539, '2027-03-03 12:00:00');
select is(pg_temp.classe(539), 'pendente', 'T4d a retirada de depois nasce pendente');

-- T5 e T10: duas retiradas, cada uma com a sua denúncia separada, liberadas na ordem inversa.
select pg_temp.retirar(549, '2027-01-11 12:00:00');
select pg_temp.denuncia_de_foto('e1', 549);
select pg_temp.classificar(pg_temp.ret(549), 'violencia');
select pg_temp.agora('2027-01-12 12:00:00');
select pg_temp.muda(549, 'aprovada');
select pg_temp.retirar(549, '2027-01-20 12:00:00');
select pg_temp.denuncia_de_foto('e2', 549);
select pg_temp.classificar(pg_temp.ret(549, 2), 'contato');
create temp table antes_t5 as select pg_temp.linhas(49) as l;
select pg_temp.separar('e2', true);
select is(pg_temp.linhas(49), (select l[1:2] from antes_t5), 'T5 separada a segunda, só ela sai: a antiga continua como estava');
select pg_temp.separar('e1', true);
select is(pg_temp.arquivo(49), '[]', 'T10 separadas as duas, as duas fora');
select is(pg_temp.liberar('e2', 'golpe') like '%"separada": false%', true, 'T10b libera a segunda primeiro');
select is(pg_temp.classe(549), 'violencia,golpe', 'T10c só a ligada muda');
select pg_temp.liberar('e1', 'ofensa');
select is(pg_temp.classe(549), 'ofensa,golpe', 'T10d e depois a primeira, só a dela');

-- (a) `crianca` numa retirada: `termos` é recusado nas outras da mesma foto, e o já gravado volta a pendente.
select pg_temp.retirar(550, '2027-01-11 12:00:00');
select pg_temp.classificar(pg_temp.ret(550), 'termos');
select pg_temp.agora('2027-01-12 12:00:00');
select pg_temp.muda(550, 'aprovada');
select pg_temp.retirar(550, '2027-01-20 12:00:00');
select pg_temp.denuncia_de_foto('c2', 550);
select pg_temp.separar('c2', true);
select pg_temp.liberar('c2', 'crianca');
select is(array[pg_temp.classe(550), (pg_temp.arquivo(50) like '%seção 8%')::text], array['pendente,crianca', 'false'], 'Ta a gravada antes volta a pendente, e a seção 8 some');
select is((select count(*)::int from public.ocorrencia where autor_id = pg_temp.id(8) and motivo like 'Classificação voltou a pendente%' || pg_temp.ret(550)), 1, 'Ta2 com registro');
select is(array[pg_temp.classificar(pg_temp.ret(550), 'termos'), pg_temp.classificar(pg_temp.ret(550), 'ofensa')], array['foto_com_crianca regra', 'true'],
          'Ta3 termos é recusado; outra regra, não');
select is(array[pg_temp.classificar(pg_temp.ret(550, 2), 'ofensa'), pg_temp.classificar(pg_temp.ret(550, 2), 'fora')], array['so_por_correcao regra', 'true'], 'Ta4 crianca não se troca');
select throws_like(format('update privado.decisao_da_foto set classificacao = %L where retirada_id = %L', 'ofensa', pg_temp.ret(550, 2)), '%so_por_correcao%', 'Ta5 nem na tabela');
select throws_like(format('select privado.operacao_corrigir_classificacao(%L, %L, %L, %L)', pg_temp.ret(550, 2), 'ofensa', 'curto', pg_temp.id(8)), '%justificativa_insuficiente%', 'Ta6 a correção pede motivo');
-- Quem sai de uma classificação pede duas pessoas (20261225424000).
select privado.operacao_corrigir_classificacao(pg_temp.ret(550, 2), 'violencia', 'Engano na leitura, caso sintético', pg_temp.id(8)) \g /dev/null
select ok(privado.operacao_corrigir_classificacao(pg_temp.ret(550, 2), 'violencia', 'Engano na leitura, caso sintético', pg_temp.id(9)), 'Ta7 a correção daquela retirada troca');
select is((select count(*)::int from public.ocorrencia where tipo = 'suporte'
            and motivo like 'Classificação corrigida de % para violencia, retirada ' || pg_temp.ret(550, 2) || ': Engano na leitura, caso sintético'), 1, 'Ta8 e deixa registro');

-- (c) "Tirar do arquivo" antes de haver retirada: a marca espera a próxima, uma vez, e a equipe a vê.
select pg_temp.agora('2027-03-04 12:00:00');
select is(pg_temp.f('antes', 12, 51), '- aprovada', 'Tc partida: denúncia com a foto no ar');
select privado.operacao_tirar_do_arquivo(pg_temp.oc('antes'), pg_temp.id(8));
select is((select situacao from privado.retiradas_para_a_equipe() where referencia = pg_temp.id(551)), 'fora na próxima retirada', 'Tc2 a marca aparece na lista');
select pg_temp.retirar(551, '2027-03-05 12:00:00');
select is(array[pg_temp.classe(551), (select count(*)::text from privado.marca_da_proxima_retirada where referencia = pg_temp.id(551))], array['pendente fora', '0'], 'Tc3 a próxima a leva');
select pg_temp.agora('2027-03-06 12:00:00');
select pg_temp.muda(551, 'aprovada');
select pg_temp.retirar(551, '2027-03-07 12:00:00');
select is(pg_temp.classe(551), 'pendente fora,pendente', 'Tc4 só a próxima: a seguinte não');

-- O que não é retirada.
create temp table contagem as select privado.retiradas_sem_classificar() as n;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(636), pg_temp.id(36), 'profissional', 'foto_perfil', 'perfil/996-636.jpg', 'image/jpeg', 1000, 'em_analise');
select pg_temp.muda(636, 'recusada');
select is(array[pg_temp.classe(636), (privado.retiradas_sem_classificar() - (select n from contagem))::text], array['-', '0'], 'Tr recusada no envio: nem pendente, nem no alerta');

-- T7: a denúncia apagada pela limpeza não leva a classificação; a separada apagada deixa a retirada fora para sempre.
select pg_temp.agora('2027-01-11 12:00:00');
select pg_temp.caminho_antigo('cen_b', 34), pg_temp.caminho_antigo('cen_c', 35), pg_temp.caminho_antigo('some', 40);
select pg_temp.separar('cen_b', true);
select pg_temp.liberar('cen_b', 'crianca');
select pg_temp.encerrar_as_duas('cen_b'), pg_temp.encerrar_as_duas('cen_c');
select pg_temp.classificar(pg_temp.ret(540), 'termos');
select pg_temp.separar('some', true);
select set_config('privado.retencao', 'on', true);
delete from public.ocorrencia where id in (pg_temp.oc('some'), pg_temp.oc('some_b'));
select set_config('privado.retencao', 'off', true);
select is(array[pg_temp.classe(540), pg_temp.arquivo(40)], array['termos fora', '[]'], 'T7 separada e apagada: fora');
-- T11: a limpeza de 5 anos apaga a primeira retirada, e a segunda não muda.
select pg_temp.agora('2027-01-12 12:00:00');
select pg_temp.muda(534, 'aprovada');
select pg_temp.retirar(534, '2027-02-10 12:00:00');
select pg_temp.muda(535, 'aprovada');
select pg_temp.retirar(535, '2027-02-10 12:00:00');
select pg_temp.classificar(pg_temp.ret(534, 2), 'contato');
create temp table antes_t11 as select pg_temp.linhas(34) as l;
-- A classificação da foto é corrigida antes da limpeza (20261225422000).
select privado.operacao_corrigir_classificacao(f.retirada_id, 'contato', 'Correção sintética do teste', pg_temp.id(8))
  from privado.decisao_da_foto f where f.midia_id = pg_temp.id(534) and f.situacao = 'retirado' and f.classificacao = 'crianca' \g /dev/null
select privado.operacao_corrigir_classificacao(f.retirada_id, 'contato', 'Correção sintética do teste', pg_temp.id(9))
  from privado.decisao_da_foto f where f.midia_id = pg_temp.id(534) and f.situacao = 'retirado' and f.classificacao = 'crianca' \g /dev/null
-- O aviso de apagamento, confirmado (20261225422000).
select privado.vigiar_guarda_do_classificado() \g /dev/null
select privado.confirmar_aviso_de_apagamento(message ->> 'codigo') from pgmq.q_email where message ->> 'codigo' like 'apagamento_em_7_dias_guarda_%' \g /dev/null
select pg_temp.agora('2032-01-15 12:00:00');
select privado.apagar_ocorrencias_vencidas(5000), privado.apagar_decisoes_da_foto_vencidas(5000);
select is(array[(select count(*) from public.ocorrencia where id in (pg_temp.oc('cen_b'), pg_temp.oc('cen_b_b'), pg_temp.oc('cen_c'), pg_temp.oc('cen_c_b')))::int,
                (select count(*) from privado.decisao_da_foto where midia_id = pg_temp.id(534) and situacao = 'retirado')::int], array[0, 1],
          'T7b partida: as duas limpezas levaram as denúncias e a primeira retirada');
select is(array_to_string(pg_temp.linhas(34), '|'), (select l[array_length(l, 1)] from antes_t11), 'T11 a segunda não muda');
select is(array[pg_temp.classe(535), pg_temp.arquivo(35)], array['pendente', '[]'], 'T7c sem classificação continua fora depois da limpeza');
select ok(privado.retiradas_sem_classificar() >= 1, 'T7d e contada');

-- T8: conta excluída: nada muda nas linhas.
select pg_temp.agora('2027-03-08 12:00:00');
create temp table antes_t8 as select pg_temp.classe(558) as c, pg_temp.arquivo(58) as a;
select privado.excluir_conta(pg_temp.id(58));
select set_config('privado.retencao', 'off', true);
select is(array[pg_temp.classe(558), pg_temp.arquivo(58)], (select array[c, a] from antes_t8), 'T8 excluída a conta, classificação e arquivo iguais');

-- T9: o que existia antes da migração (linhas criadas sem os gatilhos).
alter table privado.decisao_da_foto disable trigger decisao_da_foto_nasce;
alter table public.ocorrencia disable trigger ocorrencia_retirada_pendente;
insert into privado.decisao_da_foto (midia_id, situacao, em) select pg_temp.id(n), 'retirado', '2027-01-11' from unnest(array[554, 555, 556]) n;
insert into privado.decisao_da_foto (midia_id, situacao, em) values (pg_temp.id(556), 'voltou', '2027-01-12'), (pg_temp.id(556), 'retirado', '2027-01-20');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo, criada_em)
select pg_temp.id(900 + n), 'denuncia', pg_temp.id(12), pg_temp.id(n - 500), pg_temp.id(n), 'outro', '2027-01-10' from unnest(array[554, 555, 556]) n;
insert into privado.regra_da_decisao (ocorrencia_id, regra, gravada_por) select pg_temp.id(900 + n), r, pg_temp.id(8) from (values (554, 'contato'), (555, 'golpe'), (556, 'ofensa')) x (n, r);
insert into privado.decisao_da_foto (midia_id, situacao, em) select pg_temp.id(n), 'retirado', '2027-01-11' from unnest(array[541, 542]) n;
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo, criada_em)
select pg_temp.id(k), 'denuncia', pg_temp.id(autor), pg_temp.id(m - 500), pg_temp.id(m), 'outro', '2027-01-10'
  from (values (941, 12, 541), (943, 13, 541), (942, 12, 542), (944, 13, 542)) x (k, autor, m);
insert into privado.regra_da_decisao (ocorrencia_id, regra, gravada_por) select pg_temp.id(k), r, pg_temp.id(8)
  from (values (941, 'contato'), (943, 'golpe'), (942, 'ofensa'), (944, 'ofensa')) x (k, r);
select set_config('privado.retencao', 'on', true);
delete from public.ocorrencia where id = pg_temp.id(1455);
select set_config('privado.retencao', 'off', true);
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, estabelecimento_id, motivo, resultado, criada_em, resolvido_em)
values (pg_temp.id(1457), 'suporte', pg_temp.id(8), pg_temp.id(2), pg_temp.id(22), 'Moderação Diretriz 1.2: sintético', 'Vaga ocultada em até 24h pela Equipe Frila, caso sintético', privado.agora(), privado.agora());
alter table privado.decisao_da_foto enable trigger decisao_da_foto_nasce;
alter table public.ocorrencia enable trigger ocorrencia_retirada_pendente;
select privado.classificar_o_que_ja_existe();
select is(array[pg_temp.classe(554), pg_temp.classe(555), pg_temp.classe(556), (select regra from privado.regra_da_decisao where ocorrencia_id = pg_temp.id(1457))],
          array['contato', 'pendente', 'pendente,pendente', 'pendente'], 'T9 a regra da denúncia do episódio; denúncia apagada, ou duas retiradas e uma regra: pendente');
select is(array[pg_temp.classe(541), pg_temp.classe(542)], array['pendente', 'ofensa'], 'T9c duas denúncias da mesma retirada: regras diferentes, pendente; iguais, a regra');
select privado.classificar_o_que_ja_existe();
select is(array[pg_temp.classe(554), pg_temp.classe(556)], array['contato', 'pendente,pendente'], 'T9b repetir não muda nada');

-- T13: a foto trocada por outra não muda a retirada antiga, e a da nova nasce pendente, à parte.
select pg_temp.retirar(557, '2027-03-08 13:00:00');
select pg_temp.classificar(pg_temp.ret(557), 'contato');
create temp table antes_t13 as select pg_temp.classe(557) as c, pg_temp.arquivo(57) as a;
select pg_temp.muda(557, 'removida');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(657), pg_temp.id(57), 'profissional', 'foto_perfil', 'perfil/996-657.jpg', 'image/jpeg', 1000, 'aprovada');
select is(array[pg_temp.classe(557), pg_temp.arquivo(57)], (select array[c, a] from antes_t13), 'T13 trocada por outra, classificação e arquivo iguais');
select pg_temp.agora('2027-03-08 14:00:00');
select pg_temp.muda(657, 'ocultada');
select pg_temp.muda(657, 'recusada');
select is(array[pg_temp.classe(657), pg_temp.classe(557), pg_temp.arquivo(57)], (select array['pendente', c, a] from antes_t13), 'T13b a retirada da nova nasce pendente, à parte');

-- T14: "tirar do arquivo" numa retirada já classificada some com a frase e não troca a classificação.
select pg_temp.caminho_antigo('tirar', 36);
select pg_temp.regra(pg_temp.oc('tirar'), 'ofensa');
select ok(pg_temp.arquivo(36) like '%Conteúdo retirado%', 'T14 partida: a frase está no arquivo');
select privado.operacao_tirar_do_arquivo(pg_temp.oc('tirar'), pg_temp.id(8));
select ok(pg_temp.classe(536) = 'ofensa fora' and pg_temp.arquivo(36) not like '%Conteúdo retirado%', 'T14b some a frase, e a classificação fica');

-- T12: a vaga, por episódio. Separada a denúncia do texto, só a retirada do episódio dela sai.
create temp table vagas (k text primary key, id uuid);
create function pg_temp.texto(k text, acao text, em text) returns void language plpgsql as $$
begin
  perform pg_temp.agora(em);
  insert into vagas values (k, (privado.operacao_moderar_texto(pg_temp.id(31), acao, 'Teste sintético', pg_temp.id(8)) ->> 'ocorrencia_id')::uuid);
end $$;
create function pg_temp.denuncia_do_texto(k text, em text) returns void language plpgsql as $$
declare alvo uuid;
begin
  perform pg_temp.agora(em);
  insert into public.ocorrencia (tipo, autor_id, estabelecimento_id, motivo, relato) values ('denuncia', pg_temp.id(12), pg_temp.id(21), 'outro', 'Relato sintético') returning id into alvo;
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id) values (alvo, 'texto_vaga', pg_temp.id(31));
  insert into g values (k, jsonb_build_object('ocorrencia_id', alvo));
end $$;
select pg_temp.texto('volta0', 'reexibir', '2027-03-09 12:00:00');
select privado.operacao_moderar_conteudo(pg_temp.id(31), 'reexibir', 'Teste sintético', pg_temp.id(8));
select pg_temp.denuncia_do_texto('t1', '2027-03-10 12:00:00');
select pg_temp.texto('r1', 'ocultar', '2027-03-10 13:00:00');
select pg_temp.regra((select id from vagas where k = 'r1'), 'termos');
select pg_temp.texto('v1', 'reexibir', '2027-03-11 12:00:00');
select pg_temp.denuncia_do_texto('t2', '2027-03-12 12:00:00');
select pg_temp.texto('r2', 'ocultar', '2027-03-12 13:00:00');
select pg_temp.regra((select id from vagas where k = 'r2'), 'contato');
create temp table antes_t12 as select pg_temp.linhas(1) as l;
select pg_temp.separar('t2', true);
select is(pg_temp.linhas(1), (select array(select x from unnest(l) with ordinality u (x, n) where x not like '%dados de contato%' order by n) from antes_t12),
          'T12 separada a do segundo episódio, só a retirada dele sai: nenhuma linha antiga some');
select pg_temp.liberar('t2', 'ofensa');
select is(array[(select regra from privado.regra_da_decisao where ocorrencia_id = (select id from vagas where k = 'r2')),
                (select regra from privado.regra_da_decisao where ocorrencia_id = (select id from vagas where k = 'r1'))],
          array['ofensa', 'termos'], 'T12b liberada, a escolha vale só para a ligada');
-- V1: com a denúncia separada, ocultar de novo a vaga não desfaz a ligação dela.
select pg_temp.separar('t2', true);
create temp table antes_v1 as select pg_temp.linhas(1) as l;
select pg_temp.agora('2027-03-12 14:00:00');
insert into vagas values ('r3', (privado.operacao_moderar_conteudo(pg_temp.id(31), 'ocultar', 'Teste sintético', pg_temp.id(8)) ->> 'ocorrencia_id')::uuid);
select is(pg_temp.linhas(1), (select l from antes_v1), 'V1 ocultar de novo não traz de volta a frase separada');
select is(array(select retirada from privado.retirada_ligada_a_denuncia where ocorrencia_id = pg_temp.oc('t2')), array[(select id from vagas where k = 'r2')],
          'V1b a ligação gravada segue a mesma');
select pg_temp.liberar('t2', 'violencia');
select is(array[(select regra from privado.regra_da_decisao where ocorrencia_id = (select id from vagas where k = 'r2')),
                (select regra from privado.regra_da_decisao where ocorrencia_id = (select id from vagas where k = 'r3'))],
          array['violencia', 'pendente'], 'V1c e liberar vale para ela, sem episódio incerto');
select is(pg_temp.regra(pg_temp.oc('t2'), 'violencia'), 'true', 'V1d a regra pela denúncia vai para a ligada');
-- Outra denúncia chega com duas retiradas no episódio: não se sabe qual é. Nenhuma se liga, e nada some.
select pg_temp.denuncia_do_texto('t3', '2027-03-12 14:30:00');
create temp table antes_t12c as select pg_temp.linhas(1) as l;
select pg_temp.separar('t3', true);
select is(pg_temp.linhas(1), (select l from antes_t12c), 'T12c episódio incerto: nenhuma linha some');
create temp table inc as select (select id::text from vagas where k = 'r2') || ', ' || (select id::text from vagas where k = 'r3') as numeros;
select is(pg_temp.liberar('t3', 'golpe'), (select 'retirada_incerta ' || numeros from inc), 'T12d liberar com regra é recusado, com os números');
select is(pg_temp.regra(pg_temp.oc('t3'), 'golpe'), 'falta_liberar_o_caso regra', 'T12d2 separado, a regra pela denúncia também não');
create temp table resp as select pg_temp.liberar('t3', 'sem-retirada')::jsonb as j;
select is(array[(j ->> 'separada'), (j -> 'retiradas_pendentes')::text, (j ->> 'ATENCAO' like '%não classificou nenhuma%')::text],
          array['false', (select jsonb_build_array(id)::text from vagas where k = 'r3'), 'true'], 'T12d3 a liberação diz quais ficaram sem classificação') from resp;
select is(pg_temp.regra(pg_temp.oc('t3'), 'golpe'), (select 'retirada_incerta ' || numeros from inc), 'T12d4 e a regra pela denúncia diz os números');
select is((select regra from privado.regra_da_decisao where ocorrencia_id = (select id from vagas where k = 'r3')), 'pendente', 'T12e a incerta segue pendente');
create temp table antes_t12f as select pg_temp.linhas(1) as l;
select is(pg_temp.tenta(format('select to_jsonb(privado.operacao_tirar_do_arquivo(%L, %L))', pg_temp.oc('t3'), pg_temp.id(8))),
          (select 'retirada_incerta ' || numeros from inc), 'T12f episódio incerto: tirar do arquivo é recusado, com os números');
select is(array[array_to_string(pg_temp.linhas(1), '|'), (select count(*)::text from privado.marca_da_proxima_retirada where referencia = pg_temp.id(31)),
                (select count(*)::text from privado.ocorrencia_fora_do_arquivo where ocorrencia_id = pg_temp.oc('t3'))],
          (select array[array_to_string(l, '|'), '0', '0'] from antes_t12f), 'T12g e nada fica marcado');
-- Repetir ou errar o número: diz, e não grava.
select is(pg_temp.tenta(format('select to_jsonb(privado.operacao_tirar_do_arquivo(%L, %L))',
            (select id from public.ocorrencia where tipo = 'suporte' and resultado = 'Registro interno da Equipe Frila.' order by criada_em, id limit 1), pg_temp.id(8))),
          'sem_efeito ocorrencia_id', 'T12h ocorrência que não entra no arquivo é recusada');
create temp table antes_rep as
  select (select count(*) from public.ocorrencia) as oc, (select gravada_em from privado.regra_da_decisao where ocorrencia_id = (select id from vagas where k = 'r2')) as em;
select pg_temp.agora('2027-03-12 15:00:00');
select is(array[pg_temp.classificar((select id from vagas where k = 'r2'), 'violencia'), pg_temp.regra((select id from vagas where k = 'r2'), 'violencia'),
                privado.operacao_corrigir_classificacao((select id from vagas where k = 'r2'), 'violencia', 'Repetição, caso sintético', pg_temp.id(8))::text],
          array['true', 'true', 'true'], 'T12i repetir a mesma classificação responde');
select is(array[(select count(*) from public.ocorrencia)::text, (select gravada_em::text from privado.regra_da_decisao where ocorrencia_id = (select id from vagas where k = 'r2'))],
          (select array[oc::text, em::text] from antes_rep), 'T12j e não grava nada');
-- T15 e T16: a vaga que voltou mantém a classificação da retirada, e ela se corrige como a da foto.
select is(array[pg_temp.regra((select id from vagas where k = 'r1'), 'violencia'), (select regra from privado.regra_da_decisao where ocorrencia_id = (select id from vagas where k = 'r1'))],
          array['so_por_correcao regra', 'termos'], 'T15 a vaga de volta: a classificação não troca');
select ok(privado.operacao_corrigir_classificacao((select id from vagas where k = 'r1'), 'violencia', 'Engano na leitura, caso sintético', pg_temp.id(8)), 'T16 a da vaga também se corrige');
select is((select regra from privado.regra_da_decisao where ocorrencia_id = (select id from vagas where k = 'r1')), 'violencia', 'T16b e a correção vale');

-- V2: separada antes de haver retirada, a denúncia se liga à que nasce, e só a ela. Vaga e foto.
select pg_temp.agora('2027-03-13 09:00:00');
select privado.operacao_moderar_conteudo(pg_temp.id(31), 'reexibir', 'Teste sintético', pg_temp.id(8));
select pg_temp.texto('v2', 'reexibir', '2027-03-13 10:00:00');
select pg_temp.denuncia_do_texto('t4', '2027-03-13 12:00:00');
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('t4');
select pg_temp.texto('r4', 'ocultar', '2027-03-13 13:00:00');
select pg_temp.agora('2027-03-13 14:00:00');
insert into vagas values ('r5', (privado.operacao_moderar_conteudo(pg_temp.id(31), 'ocultar', 'Teste sintético', pg_temp.id(8)) ->> 'ocorrencia_id')::uuid);
select is(array(select retirada from privado.retirada_ligada_a_denuncia where ocorrencia_id = pg_temp.oc('t4')), array[(select id from vagas where k = 'r4')],
          'V2 a denúncia separada se liga à retirada que nasce, e não à seguinte');
select is(array[privado.retirada_separada((select id from vagas where k = 'r4')), privado.retirada_separada((select id from vagas where k = 'r5'))],
          array[true, false], 'V2b só a dela sai');
select pg_temp.agora('2027-03-13 15:00:00');
select pg_temp.denuncia_de_foto('f543', 543);
insert into privado.denuncia_detalhe (ocorrencia_id, separada_em) values (pg_temp.oc('f543'), privado.agora());
select pg_temp.retirar(543, '2027-03-13 16:00:00');
select is(array(select retirada from privado.retirada_ligada_a_denuncia where ocorrencia_id = pg_temp.oc('f543')), array[pg_temp.ret(543)],
          'V2c na foto também');

-- V3: termos e crianca na mesma foto, escritos por fora do gatilho que recusa: a tabela não deixa.
select pg_temp.retirar(544, '2027-03-14 12:00:00');
select pg_temp.retirar(544, '2027-03-15 12:00:00');
select set_config('frila.troca_de_classificacao', 'correcao', true);
update privado.decisao_da_foto set classificacao = 'crianca' where retirada_id = pg_temp.ret(544, 2);
select set_config('frila.troca_de_classificacao', '', true);
alter table privado.decisao_da_foto disable trigger decisao_da_foto_fixa;
select throws_ok(format($t$do $d$ begin
  update privado.decisao_da_foto set classificacao = 'termos' where retirada_id = %L;
  set constraints privado.termos_nao_convive_com_crianca immediate;
end $d$$t$, pg_temp.ret(544, 1)), '23P01', null, 'V3 a restrição recusa termos junto de crianca');
alter table privado.decisao_da_foto enable trigger decisao_da_foto_fixa;
select is(pg_temp.classe(544), 'pendente,crianca', 'V3b e nada ficou');
select privado.mudar_denuncia_urgente(true, 'Teste sintético');

-- ── G. O aviso fixo sai igual, haja o que houver ──────────────────────────────
-- A conta 60 não tem nada; a 32 teve uma foto retirada que volta a ficar sem classificação; a 31 está com o caso separado.
-- O preparo desfaz a classificação como a correção faz: sem declarar, a tabela recusa.
select set_config('frila.troca_de_classificacao', 'correcao', true);
update privado.decisao_da_foto set classificacao = 'pendente' where midia_id = pg_temp.id(532);
select set_config('frila.troca_de_classificacao', '', true);
select pg_temp.separar('antiga', true);
select is(array[(select classificacao from privado.decisao_da_foto where midia_id = pg_temp.id(532) and situacao = 'retirado'), privado.denuncia_separada(pg_temp.oc('antiga'))::text],
          array['pendente', 'true'], 'G1 partida: uma retirada sem classificação e um caso separado');
select is(privado.meus_dados(pg_temp.id(n)) ->> 'aviso', 'Este arquivo não traz tudo o que o Frila guarda. Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. Para proteger outras pessoas, ele não diz se houve denúncia sobre você, quem denunciou nem se um conteúdo seu ficou escondido durante uma análise. Isso vale para todas as contas. Para pedir mais, escreva para suporte@frilabr.com.', 'G2 o mesmo aviso, letra por letra: ' || o)
  from (values (60, 'conta sem nada'), (32, 'retirada não classificada'), (31, 'caso separado')) x (n, o);

-- ── M. As regras que sustentam a classificação, uma a uma ─────────────────────
-- O bloco T desliga a chave; decidir a foto denunciada por motivo comum pede ela ligada.
select privado.mudar_denuncia_urgente(true, 'Teste sintético') \g /dev/null
-- M1. "Tirar do arquivo" pedido antes de haver retirada: a vaga que a equipe tirar depois já nasce fora.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(32), v.estabelecimento_id, v.funcao_id, '2027-04-01 21:00+00', '2027-04-02 02:00+00', v.local, v.ponto, v.regiao_administrativa, v.valor_centavos, 1, true, false, false,
       v.responsavel_local, v.modo, gen_random_uuid(), v.publicado_por, '2027-03-20 12:00+00', 'publicada' from public.vaga v where v.id = pg_temp.id(31);
select pg_temp.agora('2027-03-25 12:00:00');
select pg_temp.denunciar('m_vaga', 12, pg_temp.casa(jsonb_build_object('vaga_id', pg_temp.id(32), 'conteudo', 'texto_vaga'))) \g /dev/null
create temp table m1 as select pg_temp.arquivo(1) as antes;
select privado.operacao_tirar_do_arquivo(pg_temp.oc('m_vaga'), pg_temp.id(8)) \g /dev/null
insert into g select 'm_tirada', privado.operacao_moderar_conteudo(pg_temp.id(32), 'ocultar', 'Teste sintético', pg_temp.id(8));
select is(array[(select count(*)::text from privado.marca_da_proxima_retirada where conteudo = 'texto_vaga' and referencia = pg_temp.id(32)),
                (select count(*)::text from privado.ocorrencia_fora_do_arquivo where ocorrencia_id = pg_temp.oc('m_tirada'))],
          array['0', '1'], 'M1 a marca pedida antes passa para a retirada da vaga, uma vez');
select pg_temp.classificar(pg_temp.oc('m_tirada'), 'termos') \g /dev/null
select is(pg_temp.arquivo(1), (select antes from m1), 'M1b e a retirada, mesmo classificada, não entra no arquivo');

-- M2. `crianca` gravada depois na retirada da decisão urgente, na liberação: o `termos` de outra retirada da foto volta a pendente.
select pg_temp.retirar(546, '2027-04-01 12:00:00');
select pg_temp.classificar(pg_temp.ret(546), 'termos') \g /dev/null
select pg_temp.muda(546, 'aprovada');
select pg_temp.agora('2027-04-03 12:00:00');
select pg_temp.denuncia_de_foto('m_corrige', 546);
select pg_temp.separar('m_corrige', true) \g /dev/null
select pg_temp.liberar('m_corrige', 'sem-retirada') \g /dev/null
select pg_temp.decidir('m_corrige', 'retirar', 'ofensa') \g /dev/null
select is(pg_temp.classe(546), 'termos,ofensa', 'M2 preparo: duas retiradas, cada uma com a sua');
select pg_temp.separar('m_corrige', true) \g /dev/null
select pg_temp.liberar('m_corrige', 'crianca') \g /dev/null
select is(pg_temp.classe(546), 'pendente,crianca', 'M2b gravada crianca na liberação, o termos da outra volta a pendente');

-- M3. Escrito por fora dos gatilhos, `termos` na foto que tem `crianca` na decisão urgente: a tabela recusa.
create function pg_temp.escrever_por_fora(m int) returns void language plpgsql as $$
begin
  -- Uma segunda retirada da mesma foto, gravada já classificada: os gatilhos de correção só olham a troca, e esta nasce assim.
  insert into privado.conteudo_escondido (conteudo, referencia, original, decisao, decisao_motivo, decidido_em, regra_aplicada, classificacao)
  values ('foto_perfil', pg_temp.id(m), '{}', 'retirar', 'Escrito por fora, caso sintético', privado.agora(), 'ofensa', 'termos');
  set constraints privado.termos_nao_convive_com_crianca immediate;
end $$;
select throws_ok('select pg_temp.escrever_por_fora(546)', '23P01', null, 'M3 a tabela não deixa as duas na mesma foto, também quando a crianca vem da decisão urgente');
set constraints privado.termos_nao_convive_com_crianca deferred;

-- M4. A decisão urgente que já nasce `crianca` revê o `termos` das outras.
select pg_temp.retirar(545, '2027-04-04 12:00:00');
select pg_temp.classificar(pg_temp.ret(545), 'termos') \g /dev/null
select pg_temp.muda(545, 'aprovada');
select pg_temp.agora('2027-04-06 12:00:00');
select pg_temp.denuncia_de_foto('m_decide', 545);
select pg_temp.separar('m_decide', true) \g /dev/null
select pg_temp.liberar('m_decide', 'sem-retirada') \g /dev/null
select is(array[pg_temp.classe(545), split_part(pg_temp.decidir('m_decide', 'retirar', 'crianca'), ' ', 1)], array['termos', 'retirar'], 'M4 preparo: decide com a regra de crianças');
select is(pg_temp.classe(545), 'pendente,crianca', 'M4b e o termos da retirada anterior volta a pendente');

-- M5. O registro do caso separado que sai do banco deixa a retirada fora do arquivo.
select pg_temp.denuncia_de_foto('m_separada', 547);
select pg_temp.separar('m_separada', true) \g /dev/null
create temp table m5 as select (pg_temp.det('m_separada')).escondido_id as id;
delete from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc('m_separada');
select is((select fora_do_arquivo from privado.conteudo_escondido where id = (select id from m5)), true, 'M5 apagado o registro do caso, o conteúdo continua fora do arquivo');

-- M6. Cada retirada tem o seu número, e só ela: é por ele que a equipe classifica.
select throws_ok(format('update privado.decisao_da_foto set retirada_id = %L where midia_id = %L and situacao = ''retirado''', pg_temp.ret(546), pg_temp.id(545)),
  '23505', null, 'M6 duas retiradas não ficam com o mesmo número');
-- M7. A cópia que sustenta a regra acima só guarda as duas classes que não convivem.
select throws_ok(format('insert into privado.retirada_de_foto_sensivel (retirada, midia_id, classe) values (gen_random_uuid(), %L, %L)', pg_temp.id(548), 'ofensa'),
  '23514', null, 'M7 uma terceira classe é recusada');

-- ── F. Restrições e permissões ────────────────────────────────────────────────
select throws_ok(sql, '23514', 'new row for relation "denuncia_detalhe" violates check constraint "' || nome || '"', 'F1 ' || nome)
  from (values ('denuncia_detalhe_ma_fe_desfeita', format('insert into privado.denuncia_detalhe (ocorrencia_id, ma_fe_desfeita) values (%L, ''talvez'')', pg_temp.oc('d1'))),
               ('denuncia_detalhe_ma_fe_desfeita_ate', format('insert into privado.denuncia_detalhe (ocorrencia_id, ma_fe_desfeita) values (%L, ''continua'')', pg_temp.oc('d1')))) x (nome, sql);
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'F2 o app não executa as funções novas')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.recusar_regra_sem_denuncia()', 'privado.retiradas()', 'privado.retiradas_sem_classificar()', 'privado.operacao_liberar_com_regra(uuid,text,uuid,text)',
                    'privado.operacao_classificar_retirada(uuid,text,uuid)', 'privado.operacao_corrigir_classificacao(uuid,text,text,uuid)', 'privado.retiradas_incertas(uuid)', 'privado.ligar_denuncia(uuid)', 'privado.ligar_as_separadas(text,uuid)', 'privado.travar_conteudo_de(uuid)', 'privado.recusar_retirada_incerta(text,text)', 'privado.classificar_o_que_ja_existe()',
                    'privado.retiradas_para_a_equipe()', 'privado.gravar_classificacao(uuid,text,uuid)']) f;
select throws_ok(format('update privado.decisao_da_foto set classificacao = %L where midia_id = %L', 'inventada', pg_temp.id(532)), '23514', null, 'F3 decisao_da_foto_classificacao');
select throws_ok(format('insert into privado.conteudo_escondido (conteudo, referencia, original, classificacao) values (%L, %L, %L, %L)', 'foto_perfil', pg_temp.id(599), '{}', 'inventada'),
  '23514', null, 'F4 conteudo_escondido_classificacao');
select throws_ok(format('insert into privado.marca_da_proxima_retirada (conteudo, referencia) values (%L, %L)', 'outro', pg_temp.id(599)), '23514', null, 'F5 marca_da_proxima_retirada_conteudo');

select * from finish();
rollback;
