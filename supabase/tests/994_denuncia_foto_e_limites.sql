-- 994_denuncia_foto_e_limites.sql
--
-- Denúncia de foto de perfil (20261224310000): com a chave ligada, some na 1ª, por qualquer motivo, com limite do dia e má-fé reconhecida só
-- por uma pessoa da equipe.
--   Contas: 1 administra a casa 21; 2 é da casa 22; 8 e 9 são da equipe; 11 a 15 são profissionais; 31 a 60 só têm foto (a de n é 500 + n).
--   Fotos: 51 da pessoa 11, 52 da casa 21.
-- `correio` faz o papel da Edge Function. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-994';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(171);
alter table public.ocorrencia alter column criada_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('99400000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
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
       'c994-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 8, 9, 11, 12, 13, 14, 15] || array(select generate_series(31, 60))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8)), (pg_temp.id(9));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa Sintética ' || n, '994000000001' || n, 'food_service', 'Rua Sintética 994', 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from unnest(array[21, 22]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15] || array(select generate_series(31, 60))) n;
update public.profissional set apresentacao = 'Sobre mim sintético' where id = pg_temp.id(111);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(31), pg_temp.id(21), f.id, '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'Rua Sintética 994', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
       'Recebe Sintético', 'urgencia', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00', 'publicada' from public.funcao f where f.nome = 'garçom';
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(311), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(111), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(411), pg_temp.id(311), 15000, 'pendente');
insert into public.equipe_confianca (estabelecimento_id, profissional_id) values (pg_temp.id(21), pg_temp.id(111));
update privado.recurso set ligado = true where chave in ('busca_profissionais', 'perfil_rico');
update privado.configuracao_app set foto_de_perfil = true;
delete from vault.secrets where name in ('storage_jwt_secret', 'ler_midia_function_url');
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(m), pg_temp.id(dono), casa, case when casa is null then 'profissional' else 'estabelecimento' end, 'foto_perfil', 'perfil/994-' || m || '.jpg', 'image/jpeg', 1000, 'aprovada'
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
-- Liberar um caso separado pede a escolha na mesma transação (20261224321000).
-- Desde 20261225372500, o "liberar" só solta caso separado que alguém marcou.
create function pg_temp.olhar(oc uuid) returns void language sql as $$
  insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
  select c.id, 'nao_menor', pg_temp.id(8), privado.agora(), 'Olhada por uma pessoa, caso sintético'
    from privado.casos_do_conteudo(oc) c (id) join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
   where d.separada_em is not null
  on conflict on constraint guarda_menor_pkey do update set marcado_em = excluded.marcado_em $$;
create function pg_temp.liberar(oc uuid, just text, op uuid) returns jsonb language sql as $$
  select pg_temp.olhar(oc);
  select privado.operacao_liberar_com_regra(oc, just, op, coalesce(
    (select coalesce(nullif(t.classificacao, 'pendente'), 'termos') from privado.retiradas() t where t.retirada in (select privado.retiradas_ligadas(oc)) limit 1),
    'sem-retirada')) $$;
create function pg_temp.separar(k text, sim boolean) returns text language sql as
  $$ select pg_temp.tenta(case when sim then format('select privado.operacao_separar_denuncia(%L, %L, %L, true)', pg_temp.oc(k), 'Olhada por uma pessoa, caso sintético', pg_temp.id(8))
                               else format('select pg_temp.liberar(%L, %L, %L)', pg_temp.oc(k), 'Olhada por uma pessoa, caso sintético', pg_temp.id(8)) end) $$;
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
        insert into carta (tipo, para, dados) values (d ->> 'modelo', (regexp_match(d ->> 'para', '^c994-(\d+)@frila.test$'))[1]::int, d);
        perform privado.registrar_email_da_decisao(q.message ->> 'tipo', coalesce(q.message ->> 'escondido_id', q.message ->> 'ocorrencia_id')::uuid);
      end if;
    end if;
    perform pgmq.delete('email', q.msg_id);
  end loop;
  return coalesce((select string_agg(tipo || '>' || para, ' ' order by tipo, para) from carta where n > de_onde), 'nada');
end $$;
create function pg_temp.email(k text) returns jsonb language sql as $$ select privado.dados_do_email(pg_temp.oc(k)) $$;
-- O que a casa 21 lê do perfil da pessoa 11, e a pessoa 11 lê da casa 21, sem o token que muda a cada leitura.
create function pg_temp.leituras() returns text language sql as $$
  select regexp_replace(pg_temp.como(1, format('select public.perfil_publico(%L)', pg_temp.id(111)))::text || pg_temp.como(11, format('select public.perfil_publico(%L)', pg_temp.id(21)))::text,
                        'token=[0-9a-f]{64}', '', 'g') $$;
create temp table antes as select pg_temp.leituras() as t;
select ok((select t from antes) like all (array['%"foto_id": "' || pg_temp.id(51) || '"%', '%"foto_id": "' || pg_temp.id(52) || '"%']), 'partida: as duas fotos aparecem');

-- ── A. Chave desligada: nada muda ─────────────────────────────────────────────
select is(pg_temp.f('des1', 14, 11, '{"parece_menor": null}'), '- aprovada', 'A1 desligada, a 1ª denúncia não esconde a foto');
select is((select count(*)::int from privado.denuncia_detalhe), 0, 'A2 nem grava detalhe');
select is((select array_agg(k order by k) from jsonb_object_keys((select v from g where k = 'des1')) k), array['criada_em', 'ocorrencia_id', 'prazo_resposta_ate', 'tipo'], 'A3 a resposta tem as quatro chaves de sempre');
select ok(not (pg_temp.email('des1') ?| array['decidir_ate', 'conteudo_oculto', 'freio']), 'A4 e o e-mail é o de sempre');
select is(pg_temp.decidir('des1', 'retirar'), 'campo_invalido ocorrencia_id', 'A5 não há decisão a tomar');
select is(pg_temp.f('des_nova', 13, 11, '{"conteudo": "foto_perfil"}'), '- ocultada', 'A6 a 2ª, de outra pessoa, oculta, como antes');
select is((select count(*)::int from pgmq.q_moderacao_midia where message @> jsonb_build_object('midia_id', pg_temp.id(51), 'reanalise', true)), 1, 'A7 com o pedido de reanálise');
select is((select count(*)::int from privado.conteudo_escondido), 0, 'A8 e sem registro para decidir');
select pg_temp.denunciar('des_outro', 13, pg_temp.pessoa(32, '{"conteudo": "foto_perfil"}'));
select is(privado.denuncia_decidir_ate(pg_temp.oc('des_outro')) > privado.agora() + interval '3 days', true, 'A9 o prazo de "outro" sem dizer qual foto continua o de 5 dias úteis');
select is(pg_temp.avisos('denuncia%'), 0, 'A10 nenhum alerta de denúncia');
select is(pg_temp.correio(), 'nada', 'A11 e nenhum e-mail novo');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'analisada' where id in (pg_temp.oc('des_nova'), pg_temp.oc('des_outro'));
select is(pg_temp.ma_fe('des_nova'), 'denuncia_urgente_desligada -', 'A12 nem má-fé a reconhecer: o aviso falaria de um efeito que não existe');
update privado.midia set estado = 'aprovada' where id = pg_temp.id(51);
delete from pgmq.q_moderacao_midia;

-- As condições para ligar têm o teste 1031. Aqui interessa o que acontece com a chave ligada.
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select '{}'::text[] $$;
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select pg_temp.agora('2027-01-11 13:00:00');

-- ── B. Ligada: a foto some na 1ª, por qualquer motivo ─────────────────────────
create temp table link as select substring(pg_temp.como(1, format('select public.perfil_publico(%L)', pg_temp.id(111))) ->> 'foto_url' from 'token=([0-9a-f]{64})$') as t;
select isnt(privado.resolver_link_leitura_midia(pg_temp.id(51), (select t from link)), null, 'B1 partida: o link da foto abre');
-- O app antigo: só o motivo e a foto.
select is(pg_temp.f('antigo', 1, 11, '{"parece_menor": null}'), 'escondeu ocultada', 'B2 uma denúncia do app antigo basta');
select ok(pg_temp.leituras() not like '%' || pg_temp.id(51) || '%', 'B3 ninguém mais vê a foto');
select is(privado.resolver_link_leitura_midia(pg_temp.id(51), (select t from link)), null, 'B4 e o link antigo não abre');
select is((select array_agg(k order by k) from jsonb_object_keys((select v from g where k = 'antigo')) k), array['criada_em', 'ocorrencia_id', 'prazo_resposta_ate', 'tipo'], 'B5 a resposta ao app não muda');
select is((select row(e.conteudo, e.referencia, e.regra, e.original)::text from (select (pg_temp.esc('antigo')).*) e), row('foto_perfil', pg_temp.id(51), 'outro'::public.motivo_denuncia, '{}'::jsonb)::text, 'B6 fica o registro, com o motivo do caso');
select is((select tratar_ate from privado.moderacao_pendente() where ocorrencia_id = pg_temp.oc('antigo')), '2027-01-12 13:00+00'::timestamptz, 'B7 e a equipe tem 24 horas');
select is(pg_temp.email('antigo') @> '{"conteudo_oculto": true, "aviso_segurado": true}' and (pg_temp.email('antigo') ->> 'decidir_ate')::timestamptz = '2027-01-12 13:00+00', true, 'B8 o recebimento diz que saiu do ar, e a equipe lê que o aviso está segurado');
select is(pg_temp.correio(), 'nada', 'B9 sem a resposta sobre a idade, o aviso a quem publicou espera alguém olhar');
select ok(pg_temp.separar('antigo', false) like '%"conteudo_oculto": true%', 'B10 alguém olha e libera: a foto continua à espera da decisão');
select is(pg_temp.correio(), 'escondido>11', 'B11 e o aviso sai');
select is((select dados from carta where tipo = 'escondido'), '{"modelo": "escondido", "para": "c994-11@frila.test", "conteudo": "foto_perfil", "regra": "outro", "inicio_em": null}'::jsonb, 'B12 sem protocolo, sem relato e sem quem denunciou');
-- A segunda pessoa não gera outro registro, nem a reanálise.
select is(pg_temp.f('antigo2', 14, 11), 'ja_escondido ocultada', 'B13 a 2ª denúncia encontra a foto já fora do ar');
select is((pg_temp.esc('antigo2')).id, (pg_temp.esc('antigo')).id, 'B14 e entra no mesmo registro');
select is((select count(*)::int from pgmq.q_moderacao_midia), 0, 'B15 sem pedido de reanálise: quem decide é uma pessoa');
select is(pg_temp.encerrar('antigo'), 'conteudo_sem_decisao ocorrencia_id', 'B16 encerrar sem decidir é recusado');
select is(pg_temp.decidir('antigo', 'fora_do_frila', outras => '{}'), 'campo_invalido ocorrencia_id', 'B17 "não está no Frila" é só dos motivos com prazo em lei');
select is(pg_temp.decidir('antigo', 'manter'), 'outras_denuncias_abertas ' || pg_temp.oc('antigo2'), 'B18 a outra denúncia da foto também precisa ser lida');
select is(pg_temp.decidir('antigo', 'manter', outras => array['antigo2']), 'manter true true', 'B19 não se confirmou: volta');
select is(pg_temp.leituras(), (select t from antes), 'B20 e o que os outros leem volta idêntico');
select is(pg_temp.correio(), 'denuncia_mantido>1 denuncia_mantido>14 voltou>11', 'B21 um e-mail por lado');
-- Os quatro motivos, a foto da casa, e o app novo que não diz qual é a foto.
select is(array(select pg_temp.f('m_' || m, 12, n, jsonb_build_object('motivo', m)) from (values (31, 'assedio'), (32, 'discriminacao'), (33, 'risco_seguranca'), (34, 'outro')) x (n, m) order by n),
  array_fill('escondeu ocultada'::text, array[4]), 'B22 cada um dos quatro motivos');
select is(pg_temp.correio(), 'escondido>31 escondido>32 escondido>33 escondido>34', 'B23 com a pessoa adulta, o aviso sai na hora');
select pg_temp.denunciar('casa', 13, pg_temp.casa('{"conteudo": "foto_perfil"}'));
select is(pg_temp.foto(52), 'ocultada', 'B24 a foto da casa, sem dizer qual');
select is((select tratar_ate from privado.moderacao_pendente() where ocorrencia_id = pg_temp.oc('casa')), '2027-01-12 13:00+00'::timestamptz, 'B25 também em 24 horas');
select is(pg_temp.decidir('casa', 'retirar', 'dado_de_terceiro'), 'retirar true false', 'B26 confirmada, a foto fica fora do ar');
select is(pg_temp.foto(52), 'ocultada', 'B27 de verdade');
select is(pg_temp.correio(), 'denuncia_retirado>13 retirado>1', 'B28 e os dois lados recebem a decisão');
-- O que não é sobre a foto não a esconde.
select pg_temp.denunciar('geral', 13, pg_temp.pessoa(35));
select is(pg_temp.f('texto', 13, 35, '{"conteudo": "texto_perfil"}'), '- aprovada', 'B29 denúncia do texto, com a foto citada: a foto fica');
select is(array[(select v ? 'ocorrencia_id' from g where k = 'geral'), (pg_temp.det('geral')).ocorrencia_id is null], array[true, true], 'B30 e a denúncia sem foto nem conteúdo segue como sempre');
insert into public.bloqueio (autor_id, bloqueado_id) values (pg_temp.id(13), pg_temp.id(35));
select is(pg_temp.f('bloqueou', 13, 35), 'escondeu ocultada', 'B31 quem bloqueou a pessoa também é ouvido');
-- Falhar ao esconder não perde a denúncia.
create function pg_temp.quebra() returns trigger language plpgsql as $$ begin raise exception 'falha sintética'; end $$;
create trigger quebra_994 before update of estado on privado.midia for each row when (new.estado = 'ocultada' and old.estado = 'aprovada') execute function pg_temp.quebra();
select is(pg_temp.f('falha', 13, 36), 'falhou aprovada', 'B32 falhou: a denúncia fica');
drop trigger quebra_994 on privado.midia;
select ok(pg_temp.email('falha') ->> 'conteudo_oculto' = 'false' and exists (select 1 from privado.moderacao_pendente() where ocorrencia_id = pg_temp.oc('falha') and tratar_ate = '2027-01-12 13:00+00'), 'B33 com 24 horas, e a equipe lê que nada saiu do ar');
select is(pg_temp.avisos('denuncia\_urgente\_%'), 0, 'B34 sem o alerta das 2 e 6 horas');
select is(pg_temp.decidir('falha', 'retirar'), 'retirar true false', 'B35 e a equipe ainda pode retirar');
select is(pg_temp.foto(536), 'ocultada', 'B36 que tira do ar na hora');
-- A foto trocada no meio: a denunciada já não está no ar, e a nova não paga por ela.
update privado.midia set estado = 'removida' where id = pg_temp.id(537);
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado) values (pg_temp.id(637), pg_temp.id(37), 'profissional', 'foto_perfil', 'perfil/994-637.jpg', 'image/jpeg', 1000, 'aprovada');
select is(pg_temp.f('trocada', 13, 37), 'falhou removida', 'B37 a foto denunciada já saiu');
select is(pg_temp.foto(637), 'aprovada', 'B38 e a nova continua no ar');

-- ── C. A denúncia de antes de ligar, e a chave desligada depois ───────────────
select is(pg_temp.decidir('des1', 'retirar'), 'retirar true false', 'C1 a foto denunciada com a chave desligada também se decide');
select is((pg_temp.det('des1')).automatico, null, 'C2 e nada diz que ela saiu do ar sozinha');
select pg_temp.correio();
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
select is(pg_temp.decidir('m_outro', 'manter'), 'manter true true', 'C3 desligada, o que já estava escondido ainda se decide');
select is((select tratar_ate from privado.moderacao_pendente() where ocorrencia_id = pg_temp.oc('m_assedio')), '2027-01-12 13:00+00'::timestamptz, 'C4 no mesmo prazo');
select pg_temp.separar('m_assedio', true);
select pg_temp.separar('m_assedio', false);
select is(pg_temp.foto(531), 'ocultada', 'C5 separar e liberar não passa na frente da decisão');
select is(pg_temp.f('desligou', 13, 34), '- aprovada', 'C6 e denúncia nova volta a não esconder');
select privado.mudar_denuncia_urgente(true, 'Teste sintético');

-- ── D. O limite do dia, por conta ─────────────────────────────────────────────
delete from pgmq.q_email;
delete from privado.alerta_emitido;
select pg_temp.agora('2027-01-13 02:59:00');
create temp table d as select n, pg_temp.f('d' || n, 15, n) as r from generate_series(41, 47) n;
select is((select array_agg(r order by n) from d), array_fill('escondeu ocultada'::text, array[5]) || array_fill('limite aprovada'::text, array[2]), 'D1 cinco fotos somem, a 6ª e a 7ª não');
select is(pg_temp.avisos('denuncias\_de\_foto\_em\_volume'), 1, 'D2 a equipe é avisada uma vez por hora');
select is((select (message ->> 'valor')::int from pgmq.q_email where message ->> 'codigo' = 'denuncias_de_foto_em_volume'), 6, 'D3 com a conta da 6ª');
select is(array[pg_temp.email('d46') ->> 'conteudo_oculto', pg_temp.email('d46') ->> 'freio', pg_temp.email('d45') ->> 'freio'], array['false', 'limite', null], 'D4 o e-mail da equipe diz por que a foto ficou');
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'denuncia' and message ->> 'ocorrencia_id' in (pg_temp.oc('d46')::text, pg_temp.oc('d47')::text)), 2, 'D5 e as duas denúncias valem');
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'conteudo_escondido'), 5, 'D6 sem aviso a quem não teve a foto escondida');
select is((pg_temp.esc('d46')).id, null, 'D7 nem registro');
select is((select tratar_ate from privado.moderacao_pendente() where ocorrencia_id = pg_temp.oc('d46')), '2027-01-14 02:59+00'::timestamptz, 'D8 a equipe a lê em 24 horas');
select is(array[pg_temp.f('d_jafora', 15, 41, '{"motivo": "assedio"}'), pg_temp.f('d_outra', 14, 46)], array['ja_escondido ocultada', 'escondeu ocultada'], 'D9 foto já fora do ar entra no registro dela, e o limite é de cada conta');
-- Os dois motivos com prazo em lei: esconde, e avisa.
select is(pg_temp.f('d_intimo', 15, 47, '{"conteudo": "foto_perfil", "motivo": "conteudo_intimo", "papel": "outra_pessoa"}'), 'escondeu ocultada', 'D10 passou do limite, e o conteúdo íntimo some mesmo assim');
select is(pg_temp.avisos('denuncias\_urgentes\_em\_volume'), 1, 'D11 com o aviso à equipe');
select is(pg_temp.f('d_violencia', 15, 48, '{"conteudo": "foto_perfil", "motivo": "violencia_mulher"}'), 'escondeu ocultada', 'D12 violência contra a mulher também');
select is(pg_temp.f('d_menor', 15, 49, '{"parece_menor": "sim"}'), 'escondeu ocultada', 'D13 e o caso separado sempre esconde');
-- A virada do dia é a de Brasília: 23h59min59 ainda é hoje, e o segundo seguinte não.
select pg_temp.agora('2027-01-13 02:59:59');
select is(pg_temp.f('d_2359', 15, 50), 'limite aprovada', 'D14 às 23h59min59 de Brasília, ainda no limite');
select pg_temp.agora('2027-01-13 03:00:00');
select is(pg_temp.f('d_0000', 15, 50), 'escondeu ocultada', 'D15 à meia-noite de Brasília, a conta recomeça');
select pg_temp.agora('2027-01-13 23:30:00');
select is(array(select pg_temp.f('v' || n, 15, n) from generate_series(51, 54) n), array_fill('escondeu ocultada'::text, array[4]), 'D16 às 20h30, até a 5ª do dia');
select pg_temp.agora('2027-01-14 00:30:00');
select is(pg_temp.f('v55', 15, 55), 'limite aprovada', 'D17 às 21h30 já é outro dia em UTC, e continua o mesmo em Brasília');
-- O que não escondeu nada não gasta o limite: a repetida e a que falhou.
select is(array(select (pg_temp.det(k)).automatico from unnest(array['falha', 'antigo2', 'd46']) k), array['falhou', 'ja_escondido', 'limite'], 'D18 partida: três denúncias que não esconderam');
select pg_temp.agora('2027-01-15 12:00:00');
select pg_temp.f('n_falha' || i, 14, 37) from generate_series(1, 6) i;
select is(pg_temp.f('n_boa', 14, 55), 'escondeu ocultada', 'D19 seis que não esconderam, e a 7ª ainda esconde');
-- Repetir o envio com a mesma chave não conta duas vezes.
select is((select count(distinct pg_temp.denunciar('mesma' || i, 14, pg_temp.pessoa(56, jsonb_build_object('midia_id', pg_temp.id(556), 'chave', pg_temp.id(71)))) ->> 'ocorrencia_id')::int from generate_series(1, 3) i), 1, 'D20 a mesma chave é uma denúncia só');
select is((select count(*)::int from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id where o.autor_id = pg_temp.id(14) and o.criada_em = privado.agora() and d.automatico = 'escondeu'), 2, 'D21 e conta uma vez');
-- Em massa, de uma conta só: cinco fotos fora do ar, e um aviso por hora.
delete from pgmq.q_email;
delete from privado.alerta_emitido;
update privado.midia set estado = 'aprovada' where estado = 'ocultada' and id in (select pg_temp.id(500 + n) from generate_series(31, 60) n);
update privado.conteudo_escondido set devolvido_em = privado.agora() where devolvido_em is null;
select pg_temp.agora('2027-01-16 12:00:00');
create temp table massa as select i, pg_temp.f('massa' || i, 13, 31 + i % 30, '{"motivo": "risco_seguranca"}') as r from generate_series(1, 60) i;
select is((select array_agg(distinct pg_temp.foto(500 + n) || ' ' || x.fotos) from generate_series(31, 60) n cross join lateral (select count(*) as fotos from privado.midia m where m.estado = 'ocultada' and m.id in (select pg_temp.id(500 + y) from generate_series(31, 60) y)) x
            where pg_temp.foto(500 + n) = 'ocultada'), array['ocultada 5'], 'D22 sessenta denúncias em massa tiram só cinco fotos do ar');
select is(pg_temp.avisos('denuncias\_de\_foto\_em\_volume'), 1, 'D23 com um aviso à equipe por hora');
select is((select count(*)::int from public.ocorrencia where tipo = 'denuncia' and autor_id = pg_temp.id(13) and criada_em = privado.agora()), 60, 'D24 e nenhuma denúncia se perde');
select is(pg_temp.decidir('massa9', 'retirar'), 'retirar true false', 'D25 a equipe pode retirar a que ficou no ar pelo limite');
select is((select estado::text from public.usuario where id = pg_temp.id(13)), 'ativa', 'D26 e o servidor não suspende ninguém');
select pg_temp.correio();

-- ── E. O limite por IP, de quem não tem conta ─────────────────────────────────
-- A rota sem login ainda não existe: aqui se grava a denúncia como ela vai gravar, e se chama a mesma função.
create function pg_temp.sem_conta(chave text, conta int, n int, ip inet, motivo text default 'outro') returns text language plpgsql as $$
declare v uuid;
begin
  insert into public.ocorrencia (tipo, autor_id, usuario_id, motivo, relato, criada_em) values ('denuncia', pg_temp.id(conta), pg_temp.id(n), motivo, 'Relato sintético de teste', privado.agora()) returning id into v;
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, papel, ip) values (v, 'foto_perfil', 'outra_pessoa', ip);
  insert into g values (chave, jsonb_build_object('ocorrencia_id', v));
  return privado.esconder_pela_denuncia(v);
end $$;
update privado.midia set estado = 'aprovada' where estado = 'ocultada' and id in (select pg_temp.id(500 + n) from generate_series(31, 60) n);
update privado.conteudo_escondido set devolvido_em = privado.agora() where devolvido_em is null;
select pg_temp.agora('2027-01-18 12:00:00');
select is(array(select pg_temp.sem_conta('ip' || n, 12, n, '203.0.113.7') from generate_series(41, 45) n), array['escondeu', 'escondeu', 'escondeu', 'limite', 'limite'], 'E1 três por IP');
select is(array[pg_temp.sem_conta('ip_outro', 12, 44, '203.0.113.8'), pg_temp.sem_conta('ip_intimo', 12, 45, '203.0.113.7', 'conteudo_intimo')], array['escondeu', 'escondeu'], 'E2 outro IP tem o seu, e o conteúdo íntimo some mesmo acima do limite');
select is(pg_temp.f('ip_conta', 12, 36), 'escondeu ocultada', 'E3 quem tem conta segue pela conta, e não pelo IP');

-- ── F. Já analisado e mantido: só com fato novo ───────────────────────────────
update privado.midia set estado = 'aprovada' where estado = 'ocultada' and id in (select pg_temp.id(500 + n) from generate_series(31, 60) n);
update privado.conteudo_escondido set devolvido_em = privado.agora() where devolvido_em is null;
delete from pgmq.q_email;
select pg_temp.agora('2027-01-20 12:00:00');
select is(pg_temp.f('k1', 12, 57, '{"motivo": "assedio"}'), 'escondeu ocultada', 'F1 a primeira esconde');
select is(pg_temp.decidir('k1', 'manter'), 'manter true true', 'F2 a equipe mantém');
select pg_temp.agora('2027-01-20 13:00:00');
select is(array[pg_temp.f('k2', 12, 57, '{"motivo": "assedio"}'), pg_temp.f('k3', 14, 57, '{"motivo": "assedio"}')], array_fill('ja_mantido aprovada'::text, array[2]), 'F3 a mesma denúncia, da mesma conta ou de outra, não esconde');
select is(array[pg_temp.email('k3') ->> 'mantido_antes', pg_temp.email('k3') ->> 'conteudo_oculto'], array['true', 'false'], 'F4 e o e-mail da equipe diz que já foi mantida');
select ok(exists (select 1 from privado.moderacao_pendente() where ocorrencia_id = pg_temp.oc('k3') and tratar_ate = '2027-01-21 13:00+00'), 'F5 uma pessoa a lê em 24 horas');
select is(pg_temp.f('k4', 14, 57, '{"motivo": "discriminacao"}'), 'escondeu ocultada', 'F6 outro motivo é fato novo');
select is(pg_temp.decidir('k4', 'manter'), 'manter true true', 'F7 mantida de novo');
select pg_temp.agora('2027-01-20 14:00:00');
select is(pg_temp.f('k5', 15, 57, '{"motivo": "assedio", "papel": "vitima"}'), 'escondeu ocultada', 'F8 a pessoa exposta avisa pela primeira vez: esconde');
select is(pg_temp.decidir('k5', 'manter'), 'manter true true', 'F9 mantida outra vez');
select pg_temp.agora('2027-01-20 15:00:00');
select is(pg_temp.f('k6', 15, 57, '{"motivo": "assedio", "papel": "vitima"}'), 'ja_mantido aprovada', 'F10 a mesma pessoa repete: não esconde');
update privado.midia set estado = 'removida' where id = pg_temp.id(557);
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado) values (pg_temp.id(657), pg_temp.id(57), 'profissional', 'foto_perfil', 'perfil/994-657.jpg', 'image/jpeg', 1000, 'aprovada');
select pg_temp.denunciar('k7', 12, pg_temp.pessoa(57, '{"motivo": "assedio", "conteudo": "foto_perfil"}'));
select is(pg_temp.foto(657), 'ocultada', 'F11 a foto mudou: a denúncia igual esconde a nova');

-- ── G. Má-fé: só uma pessoa da equipe a reconhece ─────────────────────────────
select pg_temp.agora('2027-02-01 12:00:00');
select is(array(select pg_temp.f('nc' || n, 1, n) || ' ' || pg_temp.decidir('nc' || n, 'manter') from generate_series(41, 45) n), array_fill('escondeu ocultada manter true true'::text, array[5]), 'G1 cinco denúncias que não se confirmam');
select pg_temp.agora('2027-02-02 12:00:00');
select is(pg_temp.f('g_aberta', 1, 46), 'escondeu ocultada', 'G2 não confirmada não é má-fé: a conta continua a esconder');
select is(array[pg_temp.ma_fe('nc41', op => 14), pg_temp.ma_fe('nc41', op => 1), pg_temp.ma_fe('nc41', op => 99)], array['sem_permissao operador_id', 'sem_permissao operador_id', 'campo_invalido operador_id'], 'G3 só alguém da equipe');
select is(array[pg_temp.ma_fe('nc41', motivo => ' '), pg_temp.ma_fe('nc41', motivo => 'Curto'), pg_temp.ma_fe('g_aberta')], array['campo_obrigatorio motivo', 'justificativa_insuficiente -', 'denuncia_aberta -'], 'G4 com motivo, e só depois de analisada');
select is(array(select pg_temp.ma_fe('nc41', motivo => m) from unnest(array['Fale com a@frila.test sobre isso', 'A pessoa Conta ebzq não fez isso', repeat('fato ', 101)]) m), array['motivo_revela contato', 'motivo_revela nome', 'campo_invalido motivo'], 'G4b o motivo vai à pessoa: sem contato, sem o nome de quem foi denunciado');
select is(pg_temp.decidir('g_aberta', 'retirar'), 'retirar true false', 'G5 partida: esta se confirmou');
select is(pg_temp.ma_fe('g_aberta'), 'denuncia_confirmada -', 'G6 e a confirmada nunca é má-fé');
delete from pgmq.q_email;
create temp table previa as select pg_temp.ma_fe_previa('nc41')::jsonb as v;
select is((select v - 'confirmacao' from previa), jsonb_build_object('ocorrencia_id', pg_temp.oc('nc41'), 'ma_fe', true, 'mudou', true, 'em_90_dias', 1, 'sem_automatico_ate', null, 'confirmada', false,
  'emails', jsonb_build_array(jsonb_build_object('lado', 'quem_denunciou', 'modelo', 'ma_fe', 'protocolo', pg_temp.oc('nc41'), 'motivo', 'O relato descreve um fato que não aconteceu'))), 'G7 antes de valer, a resposta mostra o e-mail, sem endereço');
select is(array[(pg_temp.det('nc41')).ma_fe_em is null, not exists (select 1 from pgmq.q_email), not exists (select 1 from public.ocorrencia where motivo like 'Má-fé%')], array[true, true, true], 'G7b e nada mudou');
select is(pg_temp.ma_fe_previa('nc41', motivo => 'Outro motivo, também verdadeiro', codigo => (select v ->> 'confirmacao' from previa))::jsonb ->> 'confirmada', 'false', 'G7c o código de um texto não confirma outro');
select ok(pg_temp.ma_fe('nc41')::jsonb @> '{"confirmada": true, "em_90_dias": 1}', 'G7d confirmada, a primeira vale');
select is(pg_temp.correio(), 'ma_fe>1', 'G7e e quem denunciou recebe o aviso');
select is(privado.dados_do_email_da_ma_fe(pg_temp.oc('nc41')), null, 'G7f uma vez só');
select ok(pg_temp.ma_fe('nc41')::jsonb @> '{"mudou": false}' and privado.denuncias_de_ma_fe(pg_temp.id(1)) = 1, 'G8 repetir não soma');
select is(pg_temp.f('g_uma', 1, 47), 'escondeu ocultada', 'G9 com uma, a foto denunciada ainda some');
select pg_temp.agora('2027-02-05 12:00:00');
delete from pgmq.q_email;
select ok(pg_temp.ma_fe('nc42', op => 9)::jsonb @> '{"confirmada": true, "em_90_dias": 2}', 'G10 a segunda, três dias depois');
select is(pg_temp.correio(), 'ma_fe_sem_automatico>1', 'G10b o aviso agora é outro');
select is((select dados from carta where tipo = 'ma_fe_sem_automatico'), jsonb_build_object('modelo', 'ma_fe_sem_automatico', 'para', 'c994-1@frila.test', 'protocolo', pg_temp.oc('nc42'), 'motivo', 'O relato descreve um fato que não aconteceu', 'vezes', 2, 'ate', '2027-05-03 12:00+00'::timestamptz),
  'G10c e diz até quando: 90 dias depois da mais antiga das duas');
select is(pg_temp.f('g_duas', 1, 48), 'ma_fe aprovada', 'G11 com duas, a foto por outro motivo não sai do ar sozinha');
select is(array[pg_temp.email('g_duas') ->> 'freio', pg_temp.email('g_duas') ->> 'conteudo_oculto'], array['ma_fe', 'false'], 'G12 e a equipe lê por quê');
select is(array[pg_temp.f('g_int', 1, 49, '{"conteudo": "foto_perfil", "motivo": "conteudo_intimo", "papel": "vitima"}'), pg_temp.f('g_vio', 1, 50, '{"conteudo": "foto_perfil", "motivo": "violencia_mulher"}')], array_fill('escondeu ocultada'::text, array[2]), 'G13 nos dois motivos com prazo em lei, nada muda');
select is(array[(select estado::text from public.usuario where id = pg_temp.id(1)), (select count(*)::text from public.ocorrencia where tipo = 'suspensao' and usuario_id = pg_temp.id(1))], array['ativa', '0'], 'G14 e a conta não é suspensa');
select is((select array_agg(row(o.autor_id, o.motivo)::text order by o.criada_em) from public.ocorrencia o where o.motivo like 'Má-fé%'),
  array[row(pg_temp.id(8), 'Má-fé reconhecida, denúncia ' || pg_temp.oc('nc41') || ': O relato descreve um fato que não aconteceu')::text, row(pg_temp.id(9), 'Má-fé reconhecida, denúncia ' || pg_temp.oc('nc42') || ': O relato descreve um fato que não aconteceu')::text], 'G15 fica quem reconheceu e por quê');
-- Quem perdeu o automático não descobre pela resposta: ela é igual à de quem não perdeu.
select is(pg_temp.f('g_igual', 2, 48, '{"motivo": "assedio"}'), 'escondeu ocultada', 'G15b partida: outra conta, a mesma foto, e ela some');
select pg_temp.f('g_perdeu', 1, 52, '{"motivo": "assedio"}');
select is((select v - 'ocorrencia_id' from g where k = 'g_perdeu'), (select v - 'ocorrencia_id' from g where k = 'g_igual'), 'G15c e as duas respostas são iguais, chave por chave');
select is(pg_temp.f('g_outra', 2, 51), 'escondeu ocultada', 'G16 só aquela conta perde');
select pg_temp.correio();
select ok(pg_temp.ma_fe('nc42', false, motivo => 'A pessoa contestou e tinha razão')::jsonb @> '{"ma_fe": false, "confirmada": true, "em_90_dias": 1, "sem_automatico_ate": null}', 'G17 a equipe volta atrás');
select is(pg_temp.correio(), 'ma_fe_desfeita>1', 'G17b e avisa');
select ok(pg_temp.ma_fe('nc42', false)::jsonb @> '{"mudou": false}', 'G18 uma vez');
select is(pg_temp.f('g_voltou', 1, 52), 'escondeu ocultada', 'G19 e a foto denunciada volta a sumir');
select pg_temp.correio();
select pg_temp.ma_fe('nc43');
select pg_temp.ma_fe('nc43', false);
select is(pg_temp.correio(), 'nada', 'G19b desfeita antes de o aviso sair: nem um e-mail nem o outro');
select pg_temp.ma_fe('nc43');
select pg_temp.agora('2027-05-03 11:59:59');
select is(pg_temp.f('g_89', 1, 53), 'ma_fe aprovada', 'G20 a um segundo dos 90 dias, ainda vale');
select pg_temp.agora('2027-05-03 12:00:00');
select is(pg_temp.f('g_90', 1, 53), 'escondeu ocultada', 'G21 passados os 90 dias, não');
select pg_temp.separar('nc44', true);
select is(pg_temp.ma_fe('nc44'), 'caso_separado -', 'G22 o caso separado não entra nisto');
select pg_temp.separar('nc44', false);
-- Com três, valem as duas mais novas: o prazo é o da segunda mais nova.
select is(privado.sem_automatico_ate(pg_temp.id(1)), null, 'G23 partida: a primeira passou dos 90 dias');
select is(pg_temp.ma_fe('nc44')::jsonb ->> 'em_90_dias', '2', 'G23b com mais uma são duas em 90 dias, e não três');
select is(privado.sem_automatico_ate(pg_temp.id(1)), '2027-05-06 12:00+00'::timestamptz, 'G24 a de fevereiro e a de hoje: até 90 dias depois da de fevereiro');
select pg_temp.agora('2027-05-04 12:00:00');
select is((pg_temp.ma_fe('nc45')::jsonb ->> 'sem_automatico_ate')::timestamptz, '2027-08-01 12:00+00'::timestamptz, 'G25 a terceira estica o prazo');
-- Denúncia que levou a equipe a agir se confirmou, seja como for.
select pg_temp.denunciar('g_vaga', 11, pg_temp.casa(jsonb_build_object('motivo', 'assedio', 'turno_id', pg_temp.id(411))));
select privado.operacao_moderar_conteudo(pg_temp.id(31), 'ocultar', 'Teste sintético', pg_temp.id(8));
select ok((select resolvido_em is null from public.ocorrencia where id = pg_temp.oc('g_vaga')), 'G26 ocultar a vaga não encerra a denúncia dela');
select pg_temp.encerrar('g_vaga');
select is(pg_temp.ma_fe('g_vaga'), 'denuncia_confirmada vaga_oculta', 'G27 e mesmo encerrada ela não vira má-fé, com a vaga oculta');
select pg_temp.denunciar('g_nada', 11, pg_temp.casa());
select pg_temp.encerrar('g_nada');
select ok(pg_temp.ma_fe('g_nada') like '%"confirmada": true%', 'G28 a que a equipe só encerrou pode');
-- A limpeza da conta leva o motivo.
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora(), nome = 'Conta encerrada', email = null where id = pg_temp.id(11);
select pg_temp.agora('2027-05-25 12:00:00');
select privado.executar_retencao_diaria();
select is((pg_temp.det('g_nada')).ma_fe_motivo, '[removido por exclusão de conta]', 'G29 quem denunciou excluiu a conta: o motivo escrito para ela sai');

-- ── M. Muitas contas, cada uma dentro do seu limite ───────────────────────────
update privado.midia set estado = 'aprovada' where estado = 'ocultada' and id in (select pg_temp.id(500 + n) from generate_series(31, 60) n);
update privado.conteudo_escondido set devolvido_em = privado.agora() where devolvido_em is null;
delete from privado.alerta_emitido;
delete from pgmq.q_email;
select pg_temp.agora('2027-05-28 03:00:00');
select is((select count(*)::int from (select pg_temp.f('m9_' || n, case when n < 36 then 12 else 13 end, n, '{"motivo": "risco_seguranca", "papel": "vitima"}') as r from unnest(array[31, 32, 33, 34, 35, 36, 38, 39, 40]) n) x where r = 'escondeu ocultada'), 9, 'M1 duas contas escondem nove fotos no dia');
select is(pg_temp.avisos('denuncias\_em\_massa'), 0, 'M2 até a 9ª, sem alerta');
select is(pg_temp.f('m10', 14, 42, '{"motivo": "risco_seguranca", "papel": "vitima"}'), 'escondeu ocultada', 'M3 a 10ª também some');
select is((select array_agg((message ->> 'valor')::int) from pgmq.q_email where message ->> 'codigo' = 'denuncias_em_massa'), array[10], 'M4 e chama a equipe');
select is(pg_temp.avisos('denuncias\_de\_foto\_em\_volume'), 0, 'M5 sem que nenhuma conta passe do limite dela');

-- ── H. A regra das crianças e adolescentes ────────────────────────────────────
select pg_temp.agora('2027-06-01 12:00:00');
select is(pg_temp.f('h1', 12, 58), 'escondeu ocultada', 'H1 partida: uma foto comum');
select is(pg_temp.decidir('h1', 'retirar', 'crianca'), 'falta_liberar_o_caso regra', 'H2 a regra só vale depois que alguém olhou e liberou');
select is((select count(*)::int from public.ocorrencia where id = pg_temp.oc('h1') and resolvido_em is null), 1, 'H3 e a recusa não decide nada');
select pg_temp.separar('h1', true);
select is(pg_temp.decidir('h1', 'retirar', 'crianca'), 'caso_separado -', 'H4 separado, o caso não passa por aqui');
select pg_temp.separar('h1', false);
delete from pgmq.q_email;
select is(pg_temp.decidir('h1', 'retirar', 'crianca'), 'retirar true false', 'H5 liberado, sim');
select is(pg_temp.correio(), 'denuncia_retirado>12 retirado>58', 'H6 com um e-mail por lado');
select is((select dados ->> 'regra' from carta where para = 58 and tipo = 'retirado'), 'crianca', 'H7 e quem publicou lê essa regra');
select pg_temp.f('h8', 14, 59);
select is(array(select left(pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, regra => %L)', pg_temp.oc('h8'), 'retirar', 'A foto mostra o salão vazio', pg_temp.id(8), r)), 1)
                  from unnest(array['ofensa', 'discriminacao', 'conteudo_intimo', 'violencia', 'contato', 'golpe', 'dado_de_terceiro']) r), array_fill('{'::text, array[7]), 'H8 as outras sete continuam');
select is(privado.regra_da_comunidade('crianca'), 'proíbem publicar qualquer conteúdo envolvendo crianças e adolescentes', 'H9 o arquivo dos dados diz a mesma frase');
select ok(privado.decisoes_sobre_conteudo(pg_temp.id(58))::text like '%porque as Regras da Comunidade proíbem publicar qualquer conteúdo envolvendo crianças e adolescentes.%', 'H9b e ela chega a quem publicou');
select is(pg_temp.tenta(format('select to_jsonb(privado.operacao_gravar_regra(%L, %L, %L))', pg_temp.oc('h1'), r, pg_temp.id(8))), quer, 'H9c gravada à parte, a regra ' || r || ': ' || quer)
  from (values ('crianca', 'true'), ('ofensa', 'so_por_correcao regra')) x (r, quer);

select pg_temp.agora('2027-05-10 12:00:00');
select is((select array_agg(x order by n) from jsonb_array_elements_text(privado.decisoes_sobre_conteudo(pg_temp.id(1))) with ordinality e (x, n) where x like '%má-fé%' or x like 'Até %'),
  array(select format('Em %s, a equipe concluiu que a sua denúncia de protocolo %s foi feita de má-fé. Motivo: O relato descreve um fato que não aconteceu.', dia, upper(left(pg_temp.oc(k)::text, 8)))
          from (values (1, '02/02/2027', 'nc41'), (2, '05/02/2027', 'nc43'), (3, '03/05/2027', 'nc44'), (4, '04/05/2027', 'nc45')) x (n, dia, k) order by n)
  || 'Até 01/08/2027, as fotos que você denunciar por motivo comum esperam a análise da equipe antes de sair do ar.'::text, 'H10 o arquivo dos dados de quem denunciou diz a decisão e até quando; a desfeita não aparece');
select is((select count(*)::int from jsonb_array_elements_text(privado.decisoes_sobre_conteudo(pg_temp.id(12))) x where x like '%má-fé%'), 0, 'H11 e o de quem não teve má-fé, nada');

-- ── I. Sigilo e permissões ────────────────────────────────────────────────────
select ok((select string_agg(privado.meus_dados(pg_temp.id(n))::text || pg_temp.como(n, 'select public.situacao_da_conta()')::text || pg_temp.como(n, 'select public.minhas_midias()')::text, ' ') from unnest(array[11, 31, 46, 58]) n)
  not like all (array['%c994-1@%', '%c994-12@%', '%Conta bzq%', '%Conta bczq%', '%Relato sintético%', '%ma_fe%', '%Má-fé%', '%limite%', '%escondeu%']), 'I1 quem publicou não lê quem denunciou, nem o que a equipe anotou');
select ok((select string_agg(dados::text, ' ') from carta where tipo not like 'denuncia%' and tipo not like 'ma_fe%') not like all (array['%protocolo%', '%relato%', '%c994-12@%', '%Conta bzq%']) and (select count(*) from carta where tipo in ('escondido', 'retirado', 'voltou')) > 10, 'I2 nem nos e-mails');
select ok((select string_agg(dados::text, ' ') from carta where tipo like 'ma_fe%') !~ 'c994-(11|4[0-9])@|Conta |Casa ', 'I2b e o e-mail da má-fé não diz quem foi denunciado');
select ok((select string_agg(v::text, ' ') from g) !~ 'limite|ma_fe|escondeu|automatico', 'I3 e a resposta a quem denunciou não diz o que o servidor fez');
select ok(pg_temp.como(1, 'select public.situacao_da_conta()')::text !~ 'ma_fe|[Mm]á-fé|automatico', 'I4 e a tela da conta não fala da má-fé: quem fala são o e-mail e o arquivo dos dados');
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'I5 o app não executa nenhuma função nova')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.denuncia_se_decide(uuid)', 'privado.denuncias_de_ma_fe(uuid)', 'privado.esconder_pela_denuncia(uuid)', 'privado.operacao_reconhecer_ma_fe(uuid,text,uuid,boolean,text)', 'privado.sem_automatico_ate(uuid)', 'privado.conferir_motivo_da_ma_fe(text,uuid)',
                    'privado.dados_do_email_da_ma_fe(uuid)', 'privado.aplicar_ma_fe(uuid,text,uuid,boolean)', 'privado.ma_fe_no_arquivo(uuid)', 'privado.limpar_motivo_da_ma_fe()']) f;
select ok(has_function_privilege('service_role', 'privado.operacao_reconhecer_ma_fe(uuid,text,uuid,boolean,text)', 'execute'), 'I6 a operação, só com a conta de serviço');
select ok(not bool_or(has_table_privilege(r, 'privado.denuncia_detalhe', 'select,insert,update,delete')), 'I7 e ninguém lê o detalhe') from unnest(array['anon', 'authenticated', 'service_role']) r;
select throws_ok(sql, '23514', 'new row for relation "' || tabela || '" violates check constraint "' || nome || '"', 'I8 ' || nome)
  from (values ('denuncia_detalhe', 'denuncia_detalhe_automatico', format('insert into privado.denuncia_detalhe (ocorrencia_id, automatico) values (%L, ''talvez'')', pg_temp.oc('geral'))),
               ('denuncia_detalhe', 'denuncia_detalhe_ma_fe_avisada', format('insert into privado.denuncia_detalhe (ocorrencia_id, ma_fe_avisada) values (%L, ''talvez'')', pg_temp.oc('geral'))),
               ('denuncia_detalhe', 'denuncia_detalhe_ma_fe_com_motivo', format('insert into privado.denuncia_detalhe (ocorrencia_id, ma_fe_em) values (%L, privado.agora())', pg_temp.oc('geral'))),
               ('conteudo_escondido', 'conteudo_escondido_regra_aplicada', 'insert into privado.conteudo_escondido (conteudo, referencia, original, regra_aplicada) values (''foto_perfil'', gen_random_uuid(), ''{}'', ''violencia_mulher'')')) x (tabela, nome, sql);
select ok(pg_get_functiondef('privado.esconder_pela_denuncia(uuid)'::regprocedure) !~* 'for\s+update', 'I9 esconder não pede trava que espere outra denúncia. A disputa em si está em scripts/corrida-denuncia-urgente.sh');

select * from finish();
rollback;
