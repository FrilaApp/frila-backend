-- 995_denuncia_reenvio.sql
--
-- O conteúdo que a equipe retirou não entra de novo, por qualquer conta (20261224320000).
--   Contas: 1 administra a casa 21; 2, a casa 22; 8 e 9 são da equipe; 11 a 15 são profissionais; 31 a 45 só têm foto (a de n é 500 + n).
-- `funcao` faz o papel da Edge Function moderar-midia: lê a fila, tira ou compara o código e tenta aprovar. O arquivo de cada foto é um texto
-- sintético em `arquivo`, e a marca dela também. A leitura de verdade está em supabase/functions/moderar-midia/index_test.ts.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-995';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(119);
alter table public.ocorrencia alter column criada_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('99500000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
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
       'c995-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 8, 9, 11, 12, 13, 14, 15] || array(select generate_series(31, 45))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8)), (pg_temp.id(9));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa Sintética ' || n, '995000000001' || n, 'food_service', 'Rua Sintética 995', 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from unnest(array[21, 22]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15] || array(select generate_series(31, 45))) n;
update public.profissional set apresentacao = 'Sobre mim sintético' where id = pg_temp.id(111);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(31), pg_temp.id(21), f.id, '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'Rua Sintética 995', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
       'Recebe Sintético', 'urgencia', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00', 'publicada' from public.funcao f where f.nome = 'garçom';
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(311), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(111), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(411), pg_temp.id(311), 15000, 'pendente');
insert into public.equipe_confianca (estabelecimento_id, profissional_id) values (pg_temp.id(21), pg_temp.id(111));
update privado.recurso set ligado = true where chave in ('busca_profissionais', 'perfil_rico');
update privado.configuracao_app set foto_de_perfil = true;
delete from vault.secrets where name in ('storage_jwt_secret', 'ler_midia_function_url');
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(m), pg_temp.id(dono), casa, case when casa is null then 'profissional' else 'estabelecimento' end, 'foto_perfil', 'perfil/995-' || m || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from (select 51 as m, 11 as dono, null::uuid as casa union all select 52, 1, pg_temp.id(21) union all select 500 + n, n, null from generate_series(31, 45) n) x;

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
create function pg_temp.separar(k text, sim boolean) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_separar_denuncia(%L, %L, %L, %L)', pg_temp.oc(k), 'Olhada por uma pessoa, caso sintético', pg_temp.id(8), sim)) $$;

create function pg_temp.avisos(codigo text) returns int language sql as
  $$ select count(*)::int from pgmq.q_email q where q.message ->> 'tipo' = 'alerta' and q.message ->> 'codigo' like codigo $$;
create temp table arquivo (midia uuid primary key, bytes text, marca text);
insert into arquivo select m.id, 'foto ' || m.id, substr(md5(m.id::text), 1, 16) from privado.midia m where m.id::text like '995%';
create function pg_temp.sha(t text) returns text language sql as $$ select encode(sha256(convert_to(t, 'UTF8')), 'hex') $$;
create function pg_temp.funcao() returns text language plpgsql as $$
declare q record; a arquivo; m privado.midia; saida text := '';
begin
  for q in select msg_id, message from pgmq.q_moderacao_midia where message ->> 'midia_id' like '995%' order by msg_id loop
    select * into a from arquivo x where x.midia = (q.message ->> 'midia_id')::uuid;
    select * into m from privado.midia x where x.id = (q.message ->> 'midia_id')::uuid;
    if q.message ->> 'marcar' = 'true' then
      perform privado.guardar_codigo_da_foto((q.message ->> 'midia_id')::uuid, pg_temp.sha(a.bytes), a.marca);
      saida := saida || ' marcou';
    elsif m.estado <> 'em_analise' then
      saida := saida || ' ignorou';
    elsif privado.foto_ja_retirada(m.id, array[pg_temp.sha(a.bytes)], a.marca) then
      update privado.midia set estado = 'recusada', motivo_codigo = 'conteudo_retirado', motivo_recusa = 'foto_inadequada', atualizado_em = privado.agora() where id = m.id;
      saida := saida || ' barrou';
    else
      update privado.midia x set estado = 'removida' where x.estado = 'aprovada' and x.dono_tipo = m.dono_tipo and coalesce(x.estabelecimento_id, x.dono_usuario_id) = coalesce(m.estabelecimento_id, m.dono_usuario_id);
      update privado.midia set estado = 'aprovada' where id = m.id and estado = 'em_analise';
      saida := saida || case when found then ' aprovou' else ' segurou' end;
    end if;
    perform pgmq.delete('moderacao_midia', q.msg_id);
  end loop;
  return coalesce(nullif(btrim(saida), ''), 'nada');
end $$;
-- A pessoa (ou a casa 21) envia uma foto: o mesmo arquivo de outra, a marca com `muda` bits trocados, ou uma nova.
create function pg_temp.envia(m int, conta int, casa boolean default false, igual_a int default null, muda int default null) returns void language plpgsql as $$
declare o arquivo;
begin
  insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
  values (pg_temp.id(m), pg_temp.id(conta), case when casa then pg_temp.id(21) end, case when casa then 'estabelecimento' else 'profissional' end, 'foto_perfil', 'perfil/995-' || m || '.jpg', 'image/jpeg', 1000, 'em_analise');
  select * into o from arquivo where midia = pg_temp.id(igual_a);
  insert into arquivo values (pg_temp.id(m), case when igual_a is not null and muda is null then o.bytes else 'foto nova ' || m end,
    case when igual_a is null then substr(md5('nova ' || m), 1, 16) else to_hex((('x' || o.marca)::bit(64) # (((2::numeric ^ coalesce(muda, 0)) - 1)::bigint)::bit(64))::bigint) end);
  update arquivo set marca = lpad(marca, 16, '0') where midia = pg_temp.id(m);
  perform pgmq.send('moderacao_midia', jsonb_build_object('midia_id', pg_temp.id(m)));
end $$;
create function pg_temp.f(chave text, conta int, m int, extra jsonb default '{}') returns text language plpgsql as $$
declare v privado.midia := (select x from privado.midia x where x.id = pg_temp.id(m));
begin
  perform pg_temp.denunciar(chave, conta, case when v.estabelecimento_id is null then jsonb_build_object('alvo_tipo', 'profissional', 'alvo_id', (select p.id from public.profissional p where p.usuario_id = v.dono_usuario_id))
                                               else pg_temp.casa() end || jsonb_build_object('midia_id', pg_temp.id(m), 'parece_menor', 'nao') || extra);
  return pg_temp.foto(m);
end $$;
create function pg_temp.codigos(k text) returns int language sql as $$ select count(*)::int from privado.codigo_de_reenvio c where c.escondido_id = (pg_temp.esc(k)).id $$;
create function pg_temp.perfil(conta int, campo text, valor text) returns text language sql as
  $$ select coalesce(r ->> 'code' || ' ' || (r ->> 'details'), 'aceito') from pg_temp.como(conta, format('select public.atualizar_apresentacao_profissional(%L)', jsonb_build_object(campo, valor))) r $$;
delete from pgmq.q_moderacao_midia;

-- ── A. Chave desligada: nada se guarda, nada se recusa, nada espera ───────────
select ok('reenvio' = any (privado.falta_para_ligar_denuncia_urgente()), 'A1 sem a função que tira o código, a condição não se cumpre');
create temp table falta_antes as select privado.falta_para_ligar_denuncia_urgente() as f;
select privado.confirmar_codigo_das_fotos();
select ok(not 'reenvio' = any (privado.falta_para_ligar_denuncia_urgente()), 'A2 quando ela roda, sim');
select is(privado.falta_para_ligar_denuncia_urgente(), (select array_remove(f, 'reenvio') from falta_antes), 'A3 e só ela');
select pg_temp.denunciar('sepdes', 14, pg_temp.pessoa(31, jsonb_build_object('midia_id', pg_temp.id(531))));
select pg_temp.separar('sepdes', true);
select is(pg_temp.foto(531), 'ocultada', 'A4 partida: separar esconde também com a chave desligada');
select pg_temp.envia(701, 31);
select pg_temp.envia(702, 32, igual_a => 531);
select is(pg_temp.funcao(), 'aprovou aprovou', 'A5 a foto nova da pessoa entra, e a igual de outra conta também');
select is(array[(select count(*) from privado.codigo_de_reenvio), (select count(*) from privado.foto_barrada), (select count(*) from pgmq.q_moderacao_midia where message ? 'marcar')], array[0, 0, 0]::bigint[], 'A6 sem código, sem pedido e sem foto barrada');
insert into privado.codigo_de_reenvio (tipo, exato) values ('texto', privado.codigo_do_texto('Um texto sintético que foi retirado antes'));
select is(pg_temp.perfil(12, 'apresentacao', 'Um texto sintético que foi retirado antes'), 'aceito', 'A7 nem com um código guardado o texto é recusado');
delete from privado.codigo_de_reenvio;
update public.profissional set apresentacao = null where id = pg_temp.id(112);
update privado.midia set estado = 'removida' where id in (pg_temp.id(701), pg_temp.id(702));

update privado.denuncia_urgente_condicao set cumprida_em = privado.agora();
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select is((select count(*)::int from pgmq.q_moderacao_midia where message = jsonb_build_object('midia_id', pg_temp.id(531), 'marcar', true)), 1, 'A8 ao ligar, o que já estava escondido pede o seu código');
select is(pg_temp.funcao(), 'marcou', 'A9 que a função tira');

-- ── B. Durante a análise: a foto nova espera ──────────────────────────────────
select is(pg_temp.f('b1', 14, 51), 'ocultada', 'B1 partida: a foto sai do ar');
select pg_temp.envia(711, 11);
select is(pg_temp.funcao(), 'marcou segurou', 'B2 a escondida ganha o código, e a foto nova da mesma pessoa não entra no ar');
select is((select v ->> 'estado' from pg_temp.como(11, 'select public.minhas_midias()') r, jsonb_array_elements(case when jsonb_typeof(r) = 'array' then r else r -> 'midias' end) v where v ->> 'id' = pg_temp.id(711)::text), 'em_analise', 'B3 e a pessoa a vê em análise');
select is(privado.codigo_vale((pg_temp.esc('b1')).id), false, 'B4 sem decisão, o código ainda não vale');
select pg_temp.envia(712, 33, igual_a => 51);
update privado.midia set estado = 'removida' where id = pg_temp.id(533);
select is(pg_temp.funcao(), 'aprovou', 'B5 a mesma foto em outra conta só é barrada depois da decisão');
update privado.midia set estado = 'removida' where id = pg_temp.id(712);
select is(pg_temp.decidir('b1', 'manter'), 'manter true true', 'B6 a equipe mantém');
select is(pg_temp.foto(51), 'aprovada', 'B7 a antiga volta');
select is(pg_temp.codigos('b1'), 0, 'B8 e o código sai');
select is(pg_temp.funcao(), 'aprovou', 'B9 a foto nova segue sozinha');
select is(array[pg_temp.foto(51), pg_temp.foto(711)], array['removida', 'aprovada'], 'B10 e troca a antiga, como em qualquer troca');
-- A casa também; e quem não é o dono não espera.
select is(pg_temp.f('b2', 14, 52), 'ocultada', 'B11 a foto da casa sai do ar');
select pg_temp.envia(713, 1, casa => true);
select pg_temp.envia(714, 1);
select is(pg_temp.funcao(), 'marcou segurou aprovou', 'B12 a foto nova da casa espera, e a foto pessoal de quem a administra não');

-- ── C. Retirada: não volta, por qualquer conta ────────────────────────────────
select is(pg_temp.decidir('b2', 'retirar'), 'retirar true false', 'C1 a equipe retira');
select ok(privado.codigo_vale((pg_temp.esc('b2')).id), 'C2 e o código passa a valer');
select is(pg_temp.funcao(), 'aprovou', 'C3 a foto nova da casa, que é outra, entra');
select pg_temp.envia(721, 1, casa => true, igual_a => 52);
select pg_temp.envia(722, 34, igual_a => 52);
select is(pg_temp.funcao(), 'barrou barrou', 'C4 a mesma foto é recusada, na casa e em outra conta');
select is((select row(motivo_recusa, motivo_codigo)::text from privado.midia where id = pg_temp.id(722)), '(foto_inadequada,conteudo_retirado)', 'C5 com o motivo que o app já conhece');
select pg_temp.envia(723, 35, igual_a => 52, muda => 4);
select pg_temp.envia(724, 36, igual_a => 52, muda => 5);
select is(pg_temp.funcao(), 'barrou aprovou', 'C6 até 4 marcas de diferença é a mesma foto; com 5, não');
insert into arquivo select pg_temp.id(725), 'foto lisa', null;
select ok(not privado.foto_ja_retirada(pg_temp.id(724), array[pg_temp.sha('foto lisa')], null), 'C7 foto sem marca só é comparada pelo arquivo');
select ok(privado.foto_ja_retirada(pg_temp.id(545), array['outro', pg_temp.sha((select bytes from arquivo where midia = pg_temp.id(52)))], null), 'C7b e o mesmo arquivo basta');
-- O código não se liga a ninguém, e sobrevive ao registro.
select is((select array_agg(column_name::text order by column_name) from information_schema.columns where table_schema = 'privado' and table_name = 'codigo_de_reenvio'), array['criado_em', 'escondido_id', 'exato', 'id', 'marca', 'revisto_em', 'tipo'], 'C8 no código não há nome, conta, motivo nem protocolo');
create temp table avulso as select c.id from privado.codigo_de_reenvio c where c.escondido_id = (pg_temp.esc('b2')).id;
create temp table guardado as select * from privado.conteudo_escondido where id = (pg_temp.esc('b2')).id;
delete from privado.conteudo_escondido where id = (select id from guardado);
select is((select escondido_id from privado.codigo_de_reenvio where id = (select id from avulso)), null, 'C9 apagado o registro da decisão, o código fica sozinho');
update privado.midia set estado = 'removida' where id = pg_temp.id(724);
select pg_temp.envia(726, 36, igual_a => 52);
select is(pg_temp.funcao(), 'barrou', 'C10 e continua valendo');

-- ── D. Barrado por engano: uma pessoa confere ─────────────────────────────────
select pg_temp.agora('2027-01-11 13:00:00');
delete from pgmq.q_email;
delete from privado.alerta_emitido;
create function pg_temp.nova(conta int, m int) returns text language sql as
  $$ select coalesce(r ->> 'code', r ->> 'estado') from pg_temp.como(conta, format('select public.pedir_nova_analise_midia(%L)', pg_temp.id(m))) r $$;
create function pg_temp.rever(m int, liberar boolean, op int default 8, motivo text default 'É outra pessoa, em outro lugar') returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_rever_foto_barrada(%L, %L, %L, %L)', pg_temp.id(m), liberar, motivo, pg_temp.id(op))) $$;
select is(pg_temp.rever(723, true), 'sem_revisao_pedida midia_id', 'D1 ninguém pediu, ninguém revê');
select is(pg_temp.nova(35, 723), 'em_analise', 'D2 o dono pede nova análise');
select is((select count(*)::int from pgmq.q_moderacao_midia), 0, 'D3 que não volta para a máquina');
select is(pg_temp.avisos('fotos\_para\_rever'), 1, 'D4 vai para uma pessoa, avisada na hora');
select privado.soltar_fotos_que_esperam();
select is((select count(*)::int from pgmq.q_moderacao_midia), 0, 'D5 e nada a devolve à fila antes dela');
select is(array[pg_temp.rever(723, true, 14), pg_temp.rever(723, true, 35), pg_temp.rever(723, true, motivo => 'Curto'), pg_temp.rever(531, true), pg_temp.rever(723, null)],
  array['sem_permissao operador_id', 'sem_permissao operador_id', 'justificativa_insuficiente -', 'nao_encontrado midia_id', 'campo_obrigatorio liberar'], 'D6 só alguém da equipe, com motivo');
select is(pg_temp.rever(723, true)::jsonb, jsonb_build_object('midia_id', pg_temp.id(723), 'liberada', true, 'mudou', true), 'D7 era engano: liberada');
select is(pg_temp.funcao(), 'aprovou', 'D8 segue pela análise de sempre e entra');
select ok(pg_temp.rever(723, false)::jsonb @> '{"liberada": true, "mudou": false}', 'D9 repetir não muda nada');
select is(pg_temp.nova(34, 722), 'em_analise', 'D10 outra pessoa pede');
select ok(pg_temp.rever(722, false, motivo => 'É a mesma foto retirada') like '%"liberada": false%', 'D11 era a mesma: recusada');
select is(pg_temp.foto(722), 'recusada', 'D12 de verdade');
select is(pg_temp.nova(34, 722), 'recusada', 'D13 e pedir de novo devolve a mesma resposta');
select is((select array_agg(o.motivo order by o.motivo) from public.ocorrencia o where o.motivo like 'Foto barrada%'),
  array['Foto barrada e liberada, mídia ' || pg_temp.id(723) || ': É outra pessoa, em outro lugar', 'Foto barrada e recusada, mídia ' || pg_temp.id(722) || ': É a mesma foto retirada'], 'D14 fica quem conferiu e por quê');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(36));
select pg_temp.nova(36, 726);
select is(pg_temp.rever(726, true, 36), 'sem_permissao operador_id', 'D15 e ninguém confere a própria foto');

-- ── E. Texto igual ────────────────────────────────────────────────────────────
create temp table t as select 'Vou te esperar na saída, moça bonita!' as ruim;
select is(pg_temp.perfil(11, 'apresentacao', (select ruim from t)), 'aceito', 'E1 partida: o texto entra');
select is(pg_temp.perfil(11, 'onde_trabalhei', 'Bar Azul'), 'aceito', 'E2 com outro, curto');
select pg_temp.denunciar('e1', 14, pg_temp.pessoa(11, '{"motivo": "violencia_mulher", "conteudo": "texto_perfil", "parece_menor": "nao"}'));
select is(pg_temp.codigos('e1'), 1, 'E3 o texto escondido ganha um código; o de duas palavras, não');
select is(pg_temp.perfil(12, 'apresentacao', (select ruim from t)), 'aceito', 'E4 antes da decisão, ninguém é barrado');
update public.profissional set apresentacao = null where id = pg_temp.id(112);
select is(pg_temp.decidir('e1', 'retirar'), 'retirar true false', 'E5 a equipe retira');
select is(array[pg_temp.perfil(11, 'apresentacao', (select ruim from t)), pg_temp.perfil(12, 'onde_trabalhei', 'VOU  te esperar: na saida... moca bonita')], array['campo_invalido apresentacao', 'campo_invalido onde_trabalhei'], 'E6 não volta, nem em outra conta, nem com outra pontuação, acento ou maiúscula');
select is(pg_temp.como(12, format('select public.atualizar_apresentacao_profissional(%L)', jsonb_build_object('apresentacao', (select ruim from t)))) ->> 'hint', 'Este texto não pode ser publicado. Se você acha que é um engano, escreva para suporte@frilabr.com, e uma pessoa da equipe confere.', 'E7 a recusa diz o caminho, sem falar em denúncia');
select is(array[pg_temp.perfil(12, 'apresentacao', 'Vou te esperar na saída do metrô, moça'), pg_temp.perfil(12, 'onde_trabalhei', 'Bar Azul')], array['aceito', 'aceito'], 'E8 texto diferente, ou curto, entra');
-- Todo caminho que publica texto, direto na tabela.
create function pg_temp.grava(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return 'aceito';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || (sqlerrm::jsonb ->> 'details');
end $$;
create function pg_temp.vaga(n int, traje text, obs text) returns text language sql as $$
  select pg_temp.grava(format($q$insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
    select %L, %L, f.id, '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'Rua Sintética 995', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
           'Recebe Sintético', %L, %L, 'urgencia', gen_random_uuid(), %L, '2027-01-10 12:00+00', 'publicada' from public.funcao f where f.nome = 'garçom'$q$, pg_temp.id(n), pg_temp.id(22), traje, obs, pg_temp.id(2))) $$;
select is(array[pg_temp.vaga(81, 'Roupa preta', (select ruim from t)), pg_temp.vaga(82, 'Roupa preta', 'Chegar cedo')], array['campo_invalido observacoes', 'aceito'], 'E9 observações da vaga');
select is(pg_temp.grava(format('update public.vaga set observacoes = %L where id = %L', (select ruim from t), pg_temp.id(82))), 'campo_invalido observacoes', 'E10 também ao mudar uma que já existe');
select is(pg_temp.grava(format('insert into public.evento (estabelecimento_id, nome, data, local) values (%L, %L, ''2027-01-12'', ''Rua Sintética'')', pg_temp.id(22), (select ruim from t))), 'campo_invalido nome', 'E11 nome do evento');
select is(pg_temp.grava(format('insert into public.chamada (vaga_id, profissional_id, estabelecimento_id, criada_por, estado, recado, expira_em, chave) values (%L, %L, %L, %L, ''aberta'', %L, ''2027-01-12 12:00+00'', gen_random_uuid())', pg_temp.id(82), pg_temp.id(112), pg_temp.id(22), pg_temp.id(2), (select ruim from t))), 'campo_invalido recado', 'E12 recado da chamada');
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(112), f.id from public.funcao f where f.nome = 'garçom';
select is(pg_temp.grava(format('insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, inclui) select %L, f.id, ''hora'', 5000, %L from public.funcao f where f.nome = ''garçom''', pg_temp.id(112), (select ruim from t))), 'campo_invalido inclui', 'E13 descrição do serviço');
select is(pg_temp.grava(format('insert into public.ocorrencia (tipo, autor_id, motivo) values (''cancelamento'', %L, %L)', pg_temp.id(12), (select ruim from t))), 'campo_invalido motivo', 'E14 motivo do cancelamento');
select is(pg_temp.grava(format('update public.profissional set cursos = array[%L, %L] where id = %L', 'Vou te esperar na saída', 'moça bonita', pg_temp.id(112))), 'campo_invalido cursos', 'E15 e os cursos, lidos juntos');
select is(pg_temp.grava(format('insert into public.ocorrencia (tipo, autor_id, motivo, relato) values (''contestacao'', %L, ''Contestação'', %L)', pg_temp.id(12), (select ruim from t))), 'aceito', 'E16 citar o texto num relato para a equipe continua possível');
select is(pg_temp.tenta(format('select to_jsonb(privado.exigir_texto_aceitavel(%L)::text)', jsonb_build_object('vagas.0.observacoes', (select ruim from t)))), 'campo_invalido vagas.0.observacoes', 'E17 na escala, a recusa diz o caminho do campo');
select lives_ok(format('select privado.exigir_texto_aceitavel(%L)', jsonb_build_object('relato', (select ruim from t))), 'E18 e o relato não passa por aqui');
-- O traje de sempre não vira código; o conjunto da vaga, sim.
select is(pg_temp.vaga(83, 'Calça preta e camisa branca lisa', 'Bem apertada'), 'aceito', 'E19 partida: uma vaga com traje comum');
select pg_temp.denunciar('e2', 14, jsonb_build_object('alvo_tipo', 'estabelecimento', 'alvo_id', pg_temp.id(22), 'motivo', 'violencia_mulher', 'conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(83), 'parece_menor', 'nao'));
select pg_temp.decidir('e2', 'retirar');
select is(array[pg_temp.vaga(84, 'Calça preta e camisa branca lisa', null), pg_temp.vaga(85, 'Calça preta e camisa branca lisa', 'Bem apertada')], array['aceito', 'campo_invalido observacoes'], 'E20 só o traje e as observações juntos são recusados');
select is(privado.codigo_do_texto('Recebe Sintético'), null, 'E21 e o nome de quem recebe não ganha código');
select is((select count(*)::int from privado.codigo_de_reenvio c where c.escondido_id = (pg_temp.esc('e2')).id), 1, 'E22 um código só');

-- ── F. Decisão desfeita: o código sai ─────────────────────────────────────────
update privado.conteudo_escondido set decisao = 'manter', regra_aplicada = null where id = (pg_temp.esc('e1')).id;
select is(array[pg_temp.codigos('e1')::text, pg_temp.perfil(12, 'apresentacao', (select ruim from t))], array['0', 'aceito'], 'F1 a decisão mudou: o texto pode entrar');
select is(pg_temp.f('f1', 14, 537), 'ocultada', 'F2 outra foto sai do ar');
select pg_temp.funcao();
select pg_temp.decidir('f1', 'retirar');
update privado.conteudo_escondido set devolvido_em = privado.agora() where id = (pg_temp.esc('f1')).id;
select pg_temp.envia(731, 38, igual_a => 537);
update privado.midia set estado = 'removida' where id = pg_temp.id(538);
select is(array[pg_temp.codigos('f1')::text, pg_temp.funcao()], array['0', 'aprovou'], 'F3 devolvida, a foto pode entrar');

-- ── G. O caso separado guarda só o código ─────────────────────────────────────
delete from pgmq.q_email;
delete from privado.alerta_emitido;
select is(pg_temp.f('g1', 14, 539, '{"parece_menor": "sim"}'), 'ocultada', 'G1 partida: o caso nasce separado');
select is(pg_temp.funcao(), 'marcou', 'G2 e ganha o código');
select is((select row(e.original, e.decisao, e.regra_aplicada)::text from (select (pg_temp.esc('g1')).*) e), row('{}'::jsonb, null::text, null::text)::text, 'G3 sem cópia da foto nem decisão');
delete from pgmq.q_email;
delete from privado.alerta_emitido;
select pg_temp.envia(741, 40, igual_a => 539);
update privado.midia set estado = 'removida' where id = pg_temp.id(540);
select is(pg_temp.funcao(), 'barrou', 'G4 a mesma foto não entra, sem esperar decisão');
select is(pg_temp.avisos('caso\_separado\_' || left(pg_temp.oc('g1')::text, 8)), 1, 'G5 e a equipe sabe na hora que ela reapareceu');
select is((select motivo_recusa from privado.midia where id = pg_temp.id(741)), 'foto_inadequada', 'G6 quem enviou lê o motivo de sempre');
select pg_temp.separar('g1', false);
select is(privado.codigo_vale((pg_temp.esc('g1')).id), false, 'G7 liberado, volta a depender da decisão');
select pg_temp.decidir('g1', 'manter');
select is(pg_temp.codigos('g1'), 0, 'G8 e mantido, o código sai');

-- ── H. Sem código, a equipe sabe; e o arquivo espera ser lido ─────────────────
delete from pgmq.q_moderacao_midia;
select is(pg_temp.f('h1', 15, 541), 'ocultada', 'H1 partida: outra foto sai do ar');
select pg_temp.como(41, format('select public.remover_midia(%L)', pg_temp.id(541)));
select ok(not privado.validar_expurgo_midia_perfil(pg_temp.id(541), 'midia-perfil'), 'H2 o dono apagou: o arquivo só sai depois de lido');
select pg_temp.decidir('h1', 'retirar');
select pg_temp.envia(751, 41);
select is(privado.foto_espera_decisao(pg_temp.id(751)), true, 'H3 retirada e ainda sem código, a foto nova do dono espera: pode ser a mesma');
delete from pgmq.q_email;
select pg_temp.agora('2027-01-11 14:00:00');
select privado.vigiar_reenvio();
select is(pg_temp.avisos('reenvio\_sem\_codigo'), 0, 'H4 até uma hora, silêncio');
select pg_temp.agora('2027-01-11 14:00:01');
select privado.vigiar_reenvio();
select is(pg_temp.avisos('reenvio\_sem\_codigo'), 1, 'H5 depois, a equipe é avisada');
delete from pgmq.q_moderacao_midia where message ->> 'midia_id' = pg_temp.id(751)::text;
select is(pg_temp.funcao(), 'marcou', 'H6 a função lê o arquivo');
select is(pg_temp.funcao(), 'aprovou', 'H7 e a foto nova volta à fila sozinha');
select ok(privado.validar_expurgo_midia_perfil(pg_temp.id(541), 'midia-perfil'), 'H8 e o arquivo já pode sair');
select is(pg_temp.f('h2', 15, 542), 'ocultada', 'H9 partida: mais uma');
select privado.guardar_codigo_da_foto(pg_temp.id(542), null, null);
select is(array[pg_temp.codigos('h2')::text, ((pg_temp.esc('h2')).codigo_em is not null)::text], array['0', 'true'], 'H10 sem arquivo para ler, nada fica esperando para sempre');

-- ── I. Uma vez por ano, e o código que sai ────────────────────────────────────
delete from privado.alerta_emitido;
delete from pgmq.q_email;
create temp table anual as select id, criado_em from privado.codigo_de_reenvio order by criado_em limit 1;
select pg_temp.agora(to_char((select criado_em from anual) at time zone 'UTC' + interval '1 year' - interval '1 second', 'YYYY-MM-DD HH24:MI:SS'));
select privado.vigiar_reenvio();
select is(pg_temp.avisos('codigos\_de\_reenvio\_para\_rever'), 0, 'I1 antes de um ano, nada a rever');
select pg_temp.agora(to_char(privado.agora() at time zone 'UTC' + interval '1 second', 'YYYY-MM-DD HH24:MI:SS'));
select privado.vigiar_reenvio();
select is(pg_temp.avisos('codigos\_de\_reenvio\_para\_rever'), 1, 'I2 com um ano, a equipe é chamada');
select pg_temp.agora(to_char(privado.agora() at time zone 'UTC' + interval '23 hours', 'YYYY-MM-DD HH24:MI:SS'));
select privado.vigiar_reenvio();
select is(pg_temp.avisos('codigos\_de\_reenvio\_para\_rever'), 1, 'I3 uma vez por dia, e não por hora');
create function pg_temp.codigo(manter boolean, op int default 8, motivo text default 'Ainda é preciso impedir o reenvio') returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_rever_codigos(array(select id from privado.codigo_de_reenvio where tipo = ''texto'' or %L), %L, %L, %L)', manter, manter, motivo, pg_temp.id(op))) $$;
select is(array[pg_temp.codigo(true, 14), pg_temp.codigo(true, motivo => 'Sim'), pg_temp.codigo(null)], array['sem_permissao operador_id', 'justificativa_insuficiente -', 'campo_obrigatorio manter'], 'I4 só alguém da equipe, com motivo');
select ok(pg_temp.codigo(true) like '%"apagados": 0%', 'I5 mantidos');
select is((select count(*)::int from privado.codigo_de_reenvio where revisto_em is distinct from privado.agora()), 0, 'I6 com a data da revisão');
delete from privado.alerta_emitido;
delete from pgmq.q_email;
select privado.vigiar_reenvio();
select is(pg_temp.avisos('codigos\_de\_reenvio\_para\_rever'), 0, 'I7 e por mais um ano');
select ok(pg_temp.codigo(false) like '%"mantidos": 0%', 'I8 o que não é mais preciso se apaga');
select is(pg_temp.vaga(86, 'Calça preta e camisa branca lisa', 'Bem apertada'), 'aceito', 'I9 e aquele texto volta a poder entrar');
select is((select count(*)::int from public.ocorrencia where motivo like 'Códigos de reenvio%'), 2, 'I10 com uma linha de auditoria cada');

-- ── J. Desligar solta quem esperava ───────────────────────────────────────────
delete from pgmq.q_moderacao_midia;
select is(pg_temp.f('j1', 13, 543), 'ocultada', 'J1 partida: a foto sai do ar');
select pg_temp.envia(761, 43);
select is(pg_temp.funcao(), 'marcou segurou', 'J2 e a nova espera');
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
select pg_temp.funcao();
select is(pg_temp.foto(761), 'aprovada', 'J3 desligada a chave, ela segue');

-- ── K. Sigilo e permissões ────────────────────────────────────────────────────
select ok((select string_agg(privado.meus_dados(pg_temp.id(n))::text || pg_temp.como(n, 'select public.minhas_midias()')::text, ' ') from unnest(array[34, 40, 11, 12]) n) not like all (array['%conteudo_retirado%', '%barrada%', '%reenvio%', '%retirad%']), 'K1 quem foi barrado não lê por quê');
select ok(not bool_or(has_table_privilege(r, t, 'select,insert,update,delete')), 'K2 nenhum papel lê as tabelas novas')
  from unnest(array['anon', 'authenticated', 'service_role']) r, unnest(array['privado.codigo_de_reenvio', 'privado.foto_barrada']) t;
select is((select count(*)::int from pg_class where oid in ('privado.codigo_de_reenvio'::regclass, 'privado.foto_barrada'::regclass) and relrowsecurity), 2, 'K3 com RLS ligada');
select ok(not bool_or(has_function_privilege(r, p.oid, 'execute')), 'K4 o app não executa nenhuma função nova')
  from unnest(array['anon', 'authenticated']) r, pg_proc p
 where p.pronamespace = 'privado'::regnamespace
   and p.proname in ('reenvio_ligado', 'codigo_vale', 'codigo_do_texto', 'texto_retirado', 'foto_espera_decisao', 'tirar_codigo', 'guardar_codigo_da_foto', 'confirmar_codigo_das_fotos', 'foto_ja_retirada', 'segurar_foto_nova',
                     'soltar_fotos_que_esperam', 'recusar_texto_retirado', 'conferir_texto_retirado', 'acompanhar_escondido', 'exigir_equipe', 'exigir_motivo_da_equipe', 'operacao_rever_foto_barrada', 'operacao_rever_codigos', 'vigiar_reenvio');
select ok(bool_and(has_function_privilege('service_role', f, 'execute')), 'K5 a função e a equipe, só com a conta de serviço')
  from unnest(array['privado.guardar_codigo_da_foto(uuid,text,text)', 'privado.confirmar_codigo_das_fotos()', 'privado.foto_ja_retirada(uuid,text[],text)', 'privado.operacao_rever_foto_barrada(uuid,boolean,text,uuid)', 'privado.operacao_rever_codigos(uuid[],boolean,text,uuid)']) f;
select throws_ok(sql, codigo, case codigo when '23514' then format('new row for relation "%s" violates check constraint "%s"', tabela, nome)
                                          when '23505' then format('duplicate key value violates unique constraint "%s"', nome)
                                          else format('insert or update on table "%s" violates foreign key constraint "%s"', tabela, nome) end, 'K6 ' || nome)
  from (values ('codigo_de_reenvio', 'codigo_de_reenvio_tipo', '23514', 'insert into privado.codigo_de_reenvio (tipo, exato) values (''video'', repeat(''0'', 64))'),
               ('codigo_de_reenvio', 'codigo_de_reenvio_exato', '23514', 'insert into privado.codigo_de_reenvio (tipo, exato) values (''texto'', ''Um texto por extenso'')'),
               ('codigo_de_reenvio', 'codigo_de_reenvio_marca', '23514', 'insert into privado.codigo_de_reenvio (tipo, exato, marca) values (''texto'', repeat(''0'', 64), 0::bit(64))'),
               ('codigo_de_reenvio', 'codigo_de_reenvio_pkey', '23505', 'insert into privado.codigo_de_reenvio (id, tipo, exato) select pg_temp.id(9901), ''texto'', repeat(''0'', 64) from generate_series(1, 2)'),
               ('codigo_de_reenvio', 'codigo_de_reenvio_escondido_id_fkey', '23503', 'insert into privado.codigo_de_reenvio (tipo, exato, escondido_id) values (''texto'', repeat(''0'', 64), pg_temp.id(9902))'),
               ('foto_barrada', 'foto_barrada_revista', '23514', 'insert into privado.foto_barrada (midia_id, liberada) values (pg_temp.id(544), true)'),
               ('foto_barrada', 'foto_barrada_pkey', '23505', 'insert into privado.foto_barrada (midia_id) select pg_temp.id(544) from generate_series(1, 2)'),
               ('foto_barrada', 'foto_barrada_midia_id_fkey', '23503', 'insert into privado.foto_barrada (midia_id) values (pg_temp.id(9902))'),
               ('foto_barrada', 'foto_barrada_codigo_id_fkey', '23503', 'insert into privado.foto_barrada (midia_id, codigo_id) values (pg_temp.id(544), pg_temp.id(9902))'),
               ('foto_barrada', 'foto_barrada_revista_por_fkey', '23503', 'insert into privado.foto_barrada (midia_id, revista_por) values (pg_temp.id(544), pg_temp.id(9902))')) x (tabela, nome, codigo, sql);
select ok(pg_get_functiondef('privado.guardar_codigo_da_foto(uuid,text,text)'::regprocedure) !~* 'for\s+update', 'K7 guardar o código não pede trava que espere uma denúncia');

select * from finish();
rollback;
